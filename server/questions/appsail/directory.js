'use strict';
// Live email suggestions (docs/specs/people-picker.md P1 to P12), for every email box on the web and in the Mac app.
//   GET /api/directory/search?q=<text> -> {people:[{email,name,source:'recent'|'org'}], org:'ok'|'needs_connect'|'needs_reconnect'|'refused'|'unavailable'}
//   (a person also has `zuid` when it is known: the Zoho user id, for the photo)
//   GET /api/directory/people?emails=a@x.org,b@y.org -> {photoHost?, people:{<email>:{zuid,name}}}   email -> Zoho user id, for photos (shared cache)
//   GET /api/directory/recent          -> {people:[{email,name,source:'recent'}]}   up to 8
// Recent people come from the Data Store (sessions run or scheduled, access, invites); the organisation is searched through Zoho Cliq's Users API
// (GET /api/v2/users?search=, scope ZohoCliq.Users.READ) with the token of the account's WorkDrive connection (workdrive.js tokenFor).
// An org problem never fails the call. q is never logged. Answers are cached 60 s per account and q; 30 calls an account a minute.
const D = require('./directory-rules');

const CLIQ = { us: 'https://cliq.zoho.com', eu: 'https://cliq.zoho.eu', in: 'https://cliq.zoho.in', au: 'https://cliq.zoho.com.au', jp: 'https://cliq.zoho.jp', ca: 'https://cliq.zohocloud.ca', cn: 'https://cliq.zoho.com.cn', sa: 'https://cliq.zoho.sa' };
const SCOPE = 'ZohoCliq.Users.READ';
const CACHE_MS = 60 * 1000, CACHE_MAX = 2000, PEOPLE_MAX = 5000, RATE = 30, RATE_MS = 60 * 1000, LOOK_BACK = 40;
const out = (status, body) => ({ status, body });
const parseCrew = (v) => { try { const a = JSON.parse(v || '[]'); return Array.isArray(a) ? a : []; } catch (_) { return []; } };

function makeDirectory({ auth, workdrive, libFor, clock = Date.now, fetchFn = (...a) => fetch(...a) }) {
  const cache = new Map();   // 'user\nq' -> {at, body}
  const pools = new Map();   // user -> {at, list}
  const hits = new Map();    // user -> [ms]
  const people = new Map();  // 'dc\nemail' -> {at, dc, zuid, name}: email -> Zoho user id, shared by every account
  const emailDc = new Map(); // email -> the dc it was last seen in (for askers with no Cliq access)

  function allowed(userId, now) {
    const arr = (hits.get(userId) || []).filter((t) => now - t < RATE_MS);
    if (arr.length >= RATE) { hits.set(userId, arr); return false; }
    arr.push(now); hits.set(userId, arr);
    if (hits.size > 20000) for (const [k, v] of hits) if (!v.some((t) => now - t < RATE_MS)) hits.delete(k);
    return true;
  }

  // P2. Every read is best effort: a table that fails leaves its people out.
  async function gather(me, req) {
    const pool = D.makePool(me.email);
    let lib = null;
    try { lib = libFor ? libFor(req) : null; } catch (_) { lib = null; }
    if (!lib) return pool.list();
    const safe = async (fn) => { try { return await fn(); } catch (_) { return []; } };
    // My sessions, run or scheduled: the ones I own and the ones I planned (someone else may have run it).
    const recency = (s) => Number(s.started) || Number(s.updated) || Number(s.planned_at) || 0;
    const byId = new Map();
    for (const col of ['owner_id', 'planner_id']) for (const s of await safe(() => lib.select('LibSession', { [col]: String(me.userId) }))) byId.set(String(s.id), s);
    const mine = [...byId.values()].sort((a, b) => recency(b) - recency(a)).slice(0, LOOK_BACK);
    for (const s of mine) {
      const at = recency(s);
      if (s.host_email) pool.add(s.host_email, s.host_name, at);
      for (const i of await safe(() => lib.select('CrewInvite', { session: String(s.id) }))) if (i.state !== 'revoked') pool.add(i.email, '', at);
      const crew = parseCrew(s.crew);
      for (const c of crew) if (c && c.email) pool.add(c.email, c.name, at);
      for (const a of await safe(() => lib.select('LibAccess', { session: s.id }))) {
        if (a.role === 'owner') continue;
        const c = crew.find((x) => x && D.norm(x.email) === D.norm(a.email));
        pool.add(a.email, c ? c.name : '', at);
      }
    }
    const myEmail = D.norm(me.email);
    if (myEmail) {
      const given = (await safe(() => lib.select('LibAccess', { email: myEmail }))).filter((g) => g.role !== 'owner').slice(0, LOOK_BACK);
      for (const g of given) {
        const s = (await safe(() => lib.select('LibSession', { id: g.session })))[0];
        if (s && s.owner_email) pool.add(s.owner_email, s.owner_name, Number(s.started) || 0);
      }
    }
    return pool.list();
  }
  async function poolFor(me, req, now) {
    const hit = pools.get(String(me.userId));
    if (hit && now - hit.at < CACHE_MS) return hit.list;
    const list = await gather(me, req);
    pools.set(String(me.userId), { at: now, list });
    if (pools.size > CACHE_MAX) pools.delete(pools.keys().next().value);
    return list;
  }

  // P6 to P8: the token, then Cliq. -> {org, people}
  async function organisation(me, req, q, askCliq) {
    let t;
    try { t = await workdrive.tokenFor(me.userId, req); } catch (e) { return { org: D.orgOfWorkDriveError(e), people: [] }; }
    if (t.scopes && !String(t.scopes).split(',').includes(SCOPE)) return { org: 'needs_reconnect', people: [] };
    // The photo comes from Zoho in the reader's own browser (their Zoho sign-in); our token only gets Zoho's grey default. nps=404: no photo, no picture.
    const photoHost = D.contactsHost(t.dc);
    if (!askCliq) return { org: 'ok', people: [], photoHost };
    const base = CLIQ[t.dc] || CLIQ.us;
    const u = `${base}/api/v2/users?search=${encodeURIComponent(q)}&limit=${D.ORG_FETCH}&status=active&ignore_guests=true&user_type=org_user`;
    let r, text;
    try {
      r = await fetchFn(u, { headers: { Authorization: `Zoho-oauthtoken ${t.accessToken}` } });
      text = await r.text();
    } catch (_) { return { org: 'unavailable', people: [] }; }
    if (!r.ok) return { org: D.orgOfStatus(r.status), people: [] };
    let j = null; try { j = JSON.parse(text); } catch (_) { return { org: 'unavailable', people: [] }; }
    const found = (j && Array.isArray(j.data) ? j.data : []).map((x) => ({ email: x && x.email_id, name: x && (x.display_name || x.name), zuid: x && x.zuid, source: 'org' }));
    const now = clock();
    for (const x of found) if (x.zuid) remember(t.dc, x.email, x.zuid, x.name, now);
    return { org: 'ok', people: D.rankOrg(found, q), photoHost };
  }

  async function search({ req, query }) {
    const me = await auth.userFor(req);
    if (!me) return out(401, { error: 'Sign in first.' });
    const now = clock();
    if (!allowed(String(me.userId), now)) return out(429, { error: 'Slow down a little, then try again.' });
    const q = String((query && query.q) || '').trim().slice(0, 60);
    const key = me.userId + '\n' + q.toLowerCase();
    const hit = cache.get(key);
    if (hit && now - hit.at < CACHE_MS) return out(200, hit.body);
    const pool = await poolFor(me, req, now);
    const short = q.length < D.MIN_Q;
    const org = await organisation(me, req, q, !short);
    const recent = D.rankRecent(pool, short ? '' : q, short ? D.ALL_MAX : D.RECENT_MAX);
    const body = { people: D.merge(recent, org.people, me.email, D.ALL_MAX), org: org.org, ...(org.photoHost ? { photoHost: org.photoHost } : {}) };
    cache.set(key, { at: now, body });
    if (cache.size > CACHE_MAX) { for (const [k, v] of cache) if (now - v.at >= CACHE_MS) cache.delete(k); if (cache.size > CACHE_MAX) cache.clear(); }
    return out(200, body);
  }

  // P12
  async function recent({ req }) {
    const me = await auth.userFor(req);
    if (!me) return out(401, { error: 'Sign in first.' });
    const now = clock();
    if (!allowed(String(me.userId), now)) return out(429, { error: 'Slow down a little, then try again.' });
    return out(200, { people: D.rankRecent(await poolFor(me, req, now), '', D.ALL_MAX) });
  }

  // Photos P1 (docs/specs/photos-everywhere.md): email -> Zoho user id, so the reader's own browser can load the picture.
  // Shared by every account, keyed dc + email. A hit lives 24 h, a miss 1 h. Search answers fill it for free.
  function remember(dc, email, zuid, name, now) {
    const e = D.norm(email);
    if (!dc || !D.emailOk(e)) return;
    const k = dc + '\n' + e;
    people.delete(k);
    people.set(k, { at: now, dc, zuid: D.zuidOf(zuid), name: D.cleanName(name) });
    emailDc.set(e, dc);
    if (people.size > PEOPLE_MAX) {
      for (const [kk, v] of people) { if (!D.entryFresh(v, now)) people.delete(kk); if (people.size <= PEOPLE_MAX) break; }
      while (people.size > PEOPLE_MAX) people.delete(people.keys().next().value);
    }
  }
  const known = (dc, email, now) => { const v = dc ? people.get(dc + '\n' + email) : null; return v && D.entryFresh(v, now) ? v : null; };
  async function cliqLookup(t, email, now) {
    try {
      const r = await fetchFn(`${CLIQ[t.dc] || CLIQ.us}/api/v2/users?search=${encodeURIComponent(email)}&limit=5&status=active&ignore_guests=true&user_type=org_user`, { headers: { Authorization: `Zoho-oauthtoken ${t.accessToken}` } });
      if (!r.ok) return;   // not cached: ask again next time
      const j = JSON.parse(await r.text());
      const row = (j && Array.isArray(j.data) ? j.data : []).find((x) => x && D.norm(x.email_id) === email);
      remember(t.dc, email, row && row.zuid, row && (row.display_name || row.name), now);
    } catch (_) { /* best effort */ }
  }

  async function lookup({ req, query }) {
    const me = await auth.userFor(req);
    if (!me) return out(401, { error: 'Sign in first.' });
    const now = clock();
    if (!allowed(String(me.userId), now)) return out(429, { error: 'Slow down a little, then try again.' });
    const emails = D.parseEmails(query && query.emails, D.LOOKUP_MAX);
    let t = null;
    try { t = await workdrive.tokenFor(me.userId, req); } catch (_) { t = null; }
    if (t && t.scopes && !String(t.scopes).split(',').includes(SCOPE)) t = null;   // cache only
    if (t) {
      const todo = emails.filter((e) => !known(t.dc, e, now)).slice(0, D.LOOKUP_NEW_MAX);
      let next = 0;
      const worker = async () => { while (next < todo.length) await cliqLookup(t, todo[next++], now); };
      await Promise.all(Array.from({ length: Math.min(D.LOOKUP_PARALLEL, todo.length) }, worker));
    }
    const found = {};
    let host = '';
    for (const e of emails) {
      const v = known(t ? t.dc : emailDc.get(e), e, now);
      if (!v || !v.zuid) continue;
      found[e] = { zuid: v.zuid, name: v.name };
      if (!host) host = D.contactsHost(v.dc);
    }
    if (t) host = D.contactsHost(t.dc);
    return out(200, { ...(host ? { photoHost: host } : {}), people: found });
  }

  // memguard's soft limit: the caches shrink to nothing (they refill on use).
  const shrink = () => { cache.clear(); pools.clear(); people.clear(); emailDc.clear(); };
  return { search, recent, lookup, shrink, SCOPE };
}

module.exports = { makeDirectory, CLIQ, SCOPE };
