'use strict';
// GET /api/schedule/upcoming (docs/specs/upcoming.md U1 to U12): the account's Greenroom sessions and its own Zoom meetings, one list.
//   -> {items:[...], zoom:{status:'ok'|'not_set_up'|'broken', message?}}   signed in: the web cookie, or the Mac's device token.
// The server reads Zoom itself with the person's own Server-to-Server app (ConnectionVault, service zoom), so the list is fresh with the Mac off.
// Cached per user for 2 minutes; the Zoom token until it runs out. Nothing secret is logged or answered (no keys, no token, no start_url).
const R = require('./upcoming-rules');
const C = require('./connections-rules');

const out = (status, body) => ({ status, body });
const CACHE_MS = 2 * 60 * 1000, DETAIL_CAP = 10;

function makeUpcoming({ auth, libFor, sessions, env = process.env, clock = Date.now, fetchFn = (...a) => fetch(...a) } = {}) {
  const zoomCache = new Map();    // userId -> {at, zoom, rows}
  const tokens = new Map();       // userId -> {token, until, key}

  async function readKeys(lib, me) {
    const row = (await lib.select('ConnectionVault', { user_id: String(me.userId), service: 'zoom' }))[0];
    if (!row || C.tombstoneAt(row.creds)) return { none: true };
    if (!C.keyOf(env)) return { problem: 'server' };
    const f = C.decryptFields(row.creds, me.userId, 'zoom', env);
    if (!f) return { problem: 'unreadable' };
    const s = { account: String(f.s2sAccountId || '').trim(), id: String(f.s2sClientId || '').trim(), secret: String(f.s2sClientSecret || '').trim() };
    return s.account && s.id && s.secret ? { keys: s } : { none: true };
  }
  async function tokenFor(me, k, now) {
    const key = k.account + '|' + k.id;
    const have = tokens.get(String(me.userId));
    if (have && have.key === key && have.until > now) return have.token;
    const r = await fetchFn('https://zoom.us/oauth/token?grant_type=account_credentials&account_id=' + encodeURIComponent(k.account), { method: 'POST', headers: { Authorization: 'Basic ' + Buffer.from(k.id + ':' + k.secret).toString('base64') } });
    if (r.status === 400 || r.status === 401) throw Object.assign(new Error('keys'), { kind: 'keys' });
    if (!r.ok) throw Object.assign(new Error('down'), { kind: 'down', status: r.status, step: 'token' });
    const j = await r.json();
    if (!j || !j.access_token) throw Object.assign(new Error('keys'), { kind: 'keys' });
    tokens.set(String(me.userId), { token: j.access_token, until: now + Math.max(0, (Number(j.expires_in) || 3600) - 60) * 1000, key });
    return j.access_token;
  }
  async function zget(me, token, path) {
    const r = await fetchFn('https://api.zoom.us/v2' + path, { headers: { Authorization: 'Bearer ' + token } });
    if (r.status === 401) tokens.delete(String(me.userId));
    if (r.status === 401 || r.status === 400 && path.startsWith('/users')) { const j = await r.json().catch(() => ({})); throw Object.assign(new Error('scope'), { kind: Number(j && j.code) === 124 ? 'keys' : 'scope' }); }
    if (r.status === 403) throw Object.assign(new Error('scope'), { kind: 'scope' });
    if (!r.ok) throw Object.assign(new Error('down'), { kind: 'down', status: r.status, step: 'meetings' });
    return r.json();
  }
  async function zoomFor(lib, me, now) {
    const hit = zoomCache.get(String(me.userId));
    if (hit && now - hit.at < CACHE_MS) return hit;
    let res;
    try {
      const o = await readKeys(lib, me);
      if (o.none) res = { zoom: R.NOT_SET_UP, rows: [] };
      else if (o.problem) res = { zoom: R.zoomProblem(o.problem), rows: [] };
      else {
        const token = await tokenFor(me, o.keys, now);
        const list = await zget(me, token, '/users/me/meetings?type=upcoming&page_size=100');
        let meetings = Array.isArray(list && list.meetings) ? list.meetings : [];
        const rec = meetings.filter((m) => Number(m.type) === 8).slice(0, DETAIL_CAP);   // the list has no occurrences: ask each recurring one for its own
        const full = await Promise.all(rec.map((m) => zget(me, token, '/meetings/' + encodeURIComponent(String(m.id))).catch(() => m)));
        meetings = meetings.map((m) => full[rec.indexOf(m)] || m);
        res = { zoom: { status: 'ok' }, rows: R.zoomRows(meetings, now) };
      }
    } catch (e) {
      res = { zoom: R.zoomProblem(e && e.kind || 'down'), rows: [] };
      console.error('upcoming zoom', e && e.kind ? e.kind : 'down', e && e.status ? e.step + ' HTTP ' + e.status : e && !e.kind ? 'no answer ' + String((e.cause && e.cause.code) || e.name || '') : '');   // never the message: it could hold an address
    }
    const entry = { at: now, ...res };
    zoomCache.set(String(me.userId), entry);
    if (zoomCache.size > 2000) zoomCache.delete(zoomCache.keys().next().value);
    return entry;
  }

  async function handle({ method, path, req, now = clock() }) {
    if (!/^\/api\/schedule\/upcoming\/?$/.test(path || '')) return null;
    if (method !== 'GET' && method !== 'HEAD') return out(405, { error: 'method not allowed' });
    const me = await auth.userFor(req);
    if (!me) return out(401, { error: 'Sign in first.' });
    const lib = libFor(req);
    try {
      const p = await sessions.upcomingFor({ lib, me, now });
      const z = await zoomFor(lib, me, now);
      return out(200, { items: R.merge(R.sessionRows(p), z.rows), zoom: z.zoom });
    } catch (e) {
      console.error('upcoming error', e && e.message ? e.message : String(e));
      return out(503, { error: 'That did not work. Try again.' });
    }
  }
  return { handle, zoomFor };
}
module.exports = { makeUpcoming };
