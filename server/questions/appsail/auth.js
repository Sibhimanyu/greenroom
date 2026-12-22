'use strict';
// Who is signed in (docs/specs/accounts.md A1 to A3). The ONLY sources are the request itself: the Catalyst session cookie that the
// gateway and zcatalyst-sdk-node read from it (the web), or `Authorization: Bearer <device token>` (a linked Mac). Nothing the page
// sends (an id, an email, a name) is ever believed.
//   userFor(req)  -> {userId, email, name, deviceId?, deviceName?} | null   (null = signed out, a Catalyst admin/collaborator, or a revoked token; deviceId is set only for a device token.
//                    A lookup that FAILED is not "signed out": it throws {status: 503, code: 'unavailable'}, marks the request (store-trouble.js) and is not remembered)
//   handle({method, path, req, headers, query, body, ip, limits, now}) -> {status, body} | null
//     GET  /api/account/me                      -> {signedIn, userId?, email?, name?, device?}
//     POST /api/account/link {name?}            -> {deviceCode, userCode, url, expiresIn, interval}   (the Mac starts a link)
//     GET  /api/account/link/<deviceCode>       -> {state: 'pending', name, userCode} | {state: 'approved', token} (once) | 404 {state: 'expired'}   (?peek=1 never hands out the token: the page uses it)
//     POST /api/account/link/<deviceCode>/approve   (signed in on the web) -> {ok, name}: makes the device token, keeps only its SHA-256
//     GET  /api/account/devices                 -> {devices: [{id, name, created, lastSeen, current}]}
//     POST /api/account/devices/<id|current>/revoke -> {ok}
// The lookup is injectable so tests need no Catalyst: makeAuth({ lookup: async (req) => ({ user_id, email_id, first_name, last_name }), libFor: (req) => lib }).
const crypto = require('node:crypto');
const { makeMemoryCache } = require('./live-cache');
const T = require('./store-trouble');

// The Catalyst user (user scope): catalyst.initialize(req) reads the session from the request; getCurrentUser() is null for a project
// collaborator (not an app user). The SDK is required here, not at the top, so tests and tools can load this file without it.
async function catalystLookup(req) {
  const catalyst = require('zcatalyst-sdk-node');
  const app = catalyst.initialize(req);
  return app.userManagement().getCurrentUser();
}

// The service being down or busy, as opposed to Catalyst answering "nobody is signed in" (a 401 and the like).
const isOutage = (e) => !!e && (Number(e.statusCode) >= 500 || Number(e.statusCode) === 429 || e.code === 'api/request_failure' || /^E[A-Z_]{3,}$/.test(String(e.code || '')) || /timed? ?out|ECONN|EAI_AGAIN|socket hang up|network/i.test(String(e.message || '')));
function lookupFailed(req) {
  T.mark(req, 'unavailable');
  return Object.assign(new Error('sign-in lookup failed'), { status: 503, code: 'unavailable' });
}
const isLookupFailure = (e) => !!e && e.code === 'unavailable' && e.status === 503;
const DOWN = () => ({ status: 503, body: { error: T.WORDS.unavailable, code: 'unavailable' } });

const clean = (v, max) => (typeof v === 'string' ? v.replace(/[\u0000-\u001f\u007f]/g, '').trim().slice(0, max) : '');

// Catalyst's user record (snake_case from the API, sometimes camelCase from the SDK) -> ours, or null when it has no id.
function normalizeUser(u) {
  if (!u || typeof u !== 'object') return null;
  const id = u.user_id !== undefined ? u.user_id : u.userId !== undefined ? u.userId : u.zuid;
  if (id === undefined || id === null || String(id) === '') return null;
  const email = clean(u.email_id || u.emailId || u.email, 254);
  const first = clean(u.first_name || u.firstName, 80), last = clean(u.last_name || u.lastName, 80);
  const name = [first, last].filter(Boolean).join(' ') || email.split('@')[0] || '';
  return { userId: String(id), email, name };
}


const sha = (s) => crypto.createHash('sha256').update(String(s)).digest('hex');
const LINK_TTL_MS = 10 * 60 * 1000;
const POLL_MIN_MS = 1000;
const MAX_PENDING = 500;
const MAX_DEVICES = 20;
const SEEN_EVERY_MS = 10 * 60 * 1000;
const CACHE_MS = 60 * 1000;
const CODE_ALPHABET = 'ABCDEFGHJKMNPQRSTUVWXYZ23456789';
const DEVICE_CODE_RE = /^[0-9a-f]{40}$/;
const TOKEN_RE = /^[0-9a-f]{64}$/;
const ID_RE = /^m?[0-9]{1,24}$/;
const cleanName = (v) => clean(v, 60).replace(/\s+/g, ' ');
const bearerOf = (headers) => {
  const h = headers && typeof headers.authorization === 'string' ? headers.authorization : '';
  const m = /^Bearer ([^\s]{1,200})$/i.exec(h.trim());
  return m ? m[1] : null;
};
const out = (status, body) => ({ status, body });
// A state-changing call made with the browser's cookie must come from our own pages: a custom header cannot be sent cross-site
// without a preflight, and these routes answer no CORS. A device token is not ambient, so it needs no such header.
const fromOurPage = (headers) => !!headers && headers['x-greenroom'] === '1';

// Device-link flows live in the live cache (resilient-cloud row 26) so start on instance A, approve on B and poll on C all agree:
//   dl:<deviceCode> {state, userCode, name, expires, token? (only after approval, handed out once, at most 10 min)}   du:<userCode> -> deviceCode   TTL 1 h
const LINK_TTL_HOURS = 1;
function makeAuth({ lookup = catalystLookup, libFor = null, clock = Date.now, randomBytes = crypto.randomBytes, liveCache = null } = {}) {
  const cache = liveCache || makeMemoryCache({ clock });
  const seen = new WeakMap();   // one lookup per request, even when a route asks twice
  const cookies = new WeakMap();
  const devices = new Map();    // token hash -> {user, rowId, until, seenAt}: a minute of memory, so a Mac's calls do not each read the table
  const started = new Map();    // deviceCode -> expires: the links THIS instance started, for the 500 cap (the cache holds the truth)
  const polled = new Map();     // deviceCode -> last poll ms on this instance (one poll a second)

  function cookieUser(req) {
    if (!req || typeof req !== 'object') return Promise.resolve(null);
    if (!cookies.has(req)) cookies.set(req, Promise.resolve().then(() => lookup(req)).then(normalizeUser, (e) => { if (isOutage(e)) throw lookupFailed(req); return null; }));
    return cookies.get(req);
  }
  async function deviceUser(req, token) {
    if (!libFor || !TOKEN_RE.test(token)) return null;
    const hash = sha(token), now = clock();
    const hit = devices.get(hash);
    if (hit && hit.until > now) return hit.user;
    try {
      const lib = libFor(req);
      const rows = await lib.select('DeviceLink', { token_hash: hash });
      const row = rows[0];
      if (!row) { devices.delete(hash); return null; }
      const user = { userId: String(row.user_id), email: row.email || '', name: row.user_name || '', deviceId: row.id, deviceName: row.name || '' };
      let seenAt = Number(row.last_seen) || 0;
      // Best effort, on a copy of the request: its failure is not this answer's.
      if (now - seenAt > SEEN_EVERY_MS) { seenAt = now; libFor({ headers: req.headers }).update('DeviceLink', row.id, { last_seen: now }).catch(() => {}); }
      devices.set(hash, { user, rowId: row.id, until: now + CACHE_MS, seenAt });
      return user;
    } catch (_) { throw lookupFailed(req); }
  }
  function userFor(req) {
    if (!req || typeof req !== 'object') return Promise.resolve(null);
    if (!seen.has(req)) {
      const token = bearerOf(req.headers);
      // A bearer token that is not good is NOT a reason to look at a cookie: the Mac must learn that its link is gone.
      seen.set(req, token ? deviceUser(req, token) : cookieUser(req));
    }
    return seen.get(req);
  }

  const userCodeNew = () => { const b = randomBytes(8); let s = ''; for (let i = 0; i < 8; i++) s += CODE_ALPHABET[b[i] % CODE_ALPHABET.length]; return s.slice(0, 4) + '-' + s.slice(4); };
  function sweep(now) { for (const [k, v] of started) if (v <= now) { started.delete(k); polled.delete(k); } }
  const dlKey = (dc) => 'dl:' + dc;
  const putLink = (dc, p) => cache.put(dlKey(dc), p, { ttlHours: LINK_TTL_HOURS });
  const dropLink = async (dc, p) => { started.delete(dc); polled.delete(dc); await cache.del(dlKey(dc)); if (p && p.userCode) await cache.del('du:' + p.userCode); };
  async function getLink(dc, now) {
    const p = await cache.get(dlKey(dc));
    if (!p || !(p.expires > now)) { if (p) await dropLink(dc, p); return null; }
    return p;
  }

  async function link({ method, parts, req, headers, query, body, ip, limits, now }) {
    if (parts.length === 0) {
      if (method !== 'POST') return out(405, { error: 'method not allowed' });
      if (limits && !limits.allow('devlink', ip, now)) return out(429, { error: 'Slow down a little, then try again.' });
      sweep(now);
      if (started.size >= MAX_PENDING) return out(503, { error: 'Too many sign-ins at once. Try again in a minute.' });
      const deviceCode = randomBytes(20).toString('hex');
      const p = { userCode: userCodeNew(), name: cleanName(body && body.name) || 'A Mac', expires: now + LINK_TTL_MS, state: 'pending' };
      await putLink(deviceCode, p);
      await cache.put('du:' + p.userCode, deviceCode, { ttlHours: LINK_TTL_HOURS });
      started.set(deviceCode, p.expires);
      return out(200, { deviceCode, userCode: p.userCode, url: '/app/link?d=' + deviceCode, expiresIn: Math.floor(LINK_TTL_MS / 1000), interval: 3 });
    }
    const dc = parts[0];
    if (!DEVICE_CODE_RE.test(dc)) return out(404, { error: 'not found' });
    if (parts.length === 1) {
      if (method !== 'GET') return out(405, { error: 'method not allowed' });
      if (limits && !limits.allow('devpoll', ip, now)) return out(429, { error: 'Slow down a little, then try again.' });
      const p = await getLink(dc, now);
      if (!p) return out(404, { state: 'expired' });
      const peek = query && query.peek === '1';
      if (!peek) {
        if (now - (polled.get(dc) || 0) < POLL_MIN_MS) return out(429, { error: 'slow_down' });
        polled.set(dc, now);
      }
      if (p.state === 'approved') {
        if (peek) return out(200, { state: 'approved', name: p.name });
        await dropLink(dc, p);
        return out(200, { state: 'approved', token: p.token });
      }
      return out(200, { state: 'pending', name: p.name, userCode: p.userCode, expiresIn: Math.floor((p.expires - now) / 1000) });
    }
    if (parts.length === 2 && parts[1] === 'approve') {
      if (method !== 'POST') return out(405, { error: 'method not allowed' });
      if (!fromOurPage(headers)) return out(403, { error: 'forbidden' });
      const me = await cookieUser(req);
      if (!me) return out(401, { error: 'Sign in first.' });
      const p = await getLink(dc, now);
      if (!p) return out(404, { state: 'expired' });
      if (p.state === 'approved') return out(200, { ok: true, name: p.name });
      if (!libFor) return out(503, { error: 'Linking is not available.' });
      const lib = libFor(req);
      try {
        const mine = await lib.select('DeviceLink', { user_id: me.userId });
        if (mine.length >= MAX_DEVICES) return out(409, { error: 'This account has ' + MAX_DEVICES + ' linked devices. Remove one first.' });
        const token = randomBytes(32).toString('hex');
        const row = await lib.insert('DeviceLink', { user_id: me.userId, email: me.email, user_name: me.name, token_hash: sha(token), name: p.name, created: now, last_seen: now });
        // The token lives in the cache only until the Mac collects it, and never past the link's own ten minutes.
        await putLink(dc, { ...p, state: 'approved', token, rowId: row.id });
        return out(200, Object.assign({ ok: true, name: p.name }, row.stored === 'memory' ? { stored: 'memory' } : {}));
      } catch (_) { return out(503, { error: 'That could not be saved. Try again.' }); }
    }
    return out(404, { error: 'not found' });
  }

  async function devicesRoute({ method, parts, req, headers, now }) {
    const me = await userFor(req);
    if (!me) return out(401, { error: 'Sign in first.' });
    if (!libFor) return out(503, { error: 'Devices are not available.' });
    const lib = libFor(req);
    if (parts.length === 0) {
      if (method !== 'GET') return out(405, { error: 'method not allowed' });
      try {
        const rows = await lib.select('DeviceLink', { user_id: me.userId });
        rows.sort((a, b) => (Number(b.created) || 0) - (Number(a.created) || 0));
        return out(200, { devices: rows.map((r) => ({ id: r.id, name: r.name || 'A Mac', created: Number(r.created) || 0, lastSeen: Number(r.last_seen) || 0, current: r.id === me.deviceId })) });
      } catch (_) { return out(503, { error: 'Could not read the devices. Try again.' }); }
    }
    if (parts.length === 2 && parts[1] === 'revoke') {
      if (method !== 'POST') return out(405, { error: 'method not allowed' });
      if (!me.deviceId && !fromOurPage(headers)) return out(403, { error: 'forbidden' });
      const id = parts[0] === 'current' ? me.deviceId : parts[0];
      if (!id || !ID_RE.test(String(id))) return out(404, { error: 'not found' });
      try {
        const row = (await lib.select('DeviceLink', { id }))[0];
        if (!row || String(row.user_id) !== me.userId) return out(404, { error: 'not found' });
        await lib.remove('DeviceLink', row.id);
        for (const [h, v] of devices) if (v.rowId === row.id) devices.delete(h);
        return out(200, { ok: true });
      } catch (_) { return out(503, { error: 'That could not be removed. Try again.' }); }
    }
    return out(404, { error: 'not found' });
  }

  async function handle(args) {
    try { return await route(args); } catch (e) { if (isLookupFailure(e)) return DOWN(); throw e; }
  }
  async function route({ method, path, req, headers = (req && req.headers) || {}, query = {}, body = {}, ip = 'unknown', limits = null, now = clock() }) {
    const m = /^\/api\/account\/(.*?)\/?$/.exec(path || '');
    if (!m) return null;
    const parts = m[1].split('/').filter(Boolean);
    if (parts[0] === 'me' && parts.length === 1) {
      if (method !== 'GET' && method !== 'HEAD') return out(405, { error: 'method not allowed' });
      const u = await userFor(req);
      return out(200, u ? Object.assign({ signedIn: true, userId: u.userId, email: u.email, name: u.name }, u.deviceId ? { device: { id: u.deviceId, name: u.deviceName } } : {}) : { signedIn: false });
    }
    if (parts[0] === 'link') return link({ method, parts: parts.slice(1), req, headers, query, body: body || {}, ip, limits, now });
    if (parts[0] === 'devices') return devicesRoute({ method, parts: parts.slice(1), req, headers, now });
    return null;
  }
  return { userFor, cookieUser, handle };
}

module.exports = { makeAuth, normalizeUser, catalystLookup, bearerOf, sha, fromOurPage };
