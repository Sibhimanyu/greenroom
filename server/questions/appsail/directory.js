'use strict';
// Live email suggestions (docs/specs/people-picker.md P1 to P12), for every email box on the web and in the Mac app.
//   GET /api/directory/search?q=<text> -> {people:[{email,name,source:'recent'|'org'}], org:'ok'|'needs_connect'|'needs_reconnect'|'refused'|'unavailable'}
//   (a person also has `zuid` when it is known: the Zoho user id, for the photo)
//   GET /api/directory/photo?zuid=&try=1|2|3 -> the profile photo bytes (TEST route; the drop-down's picture)
//   GET /api/directory/recent          -> {people:[{email,name,source:'recent'}]}   up to 8
// Recent people come from the Data Store (sessions, access, invites, plans); the organisation is searched through Zoho Cliq's Users API
// (GET /api/v2/users?search=, scope ZohoCliq.Users.READ) with the token of the account's WorkDrive connection (workdrive.js tokenFor).
// An org problem never fails the call. q is never logged. Answers are cached 60 s per account and q; 30 calls an account a minute.
const D = require('./directory-rules');

const CLIQ = { us: 'https://cliq.zoho.com', eu: 'https://cliq.zoho.eu', in: 'https://cliq.zoho.in', au: 'https://cliq.zoho.com.au', jp: 'https://cliq.zoho.jp', ca: 'https://cliq.zohocloud.ca', cn: 'https://cliq.zoho.com.cn', sa: 'https://cliq.zoho.sa' };
const SCOPE = 'ZohoCliq.Users.READ';
const CACHE_MS = 60 * 1000, CACHE_MAX = 2000, RATE = 30, RATE_MS = 60 * 1000, LOOK_BACK = 40;
const out = (status, body) => ({ status, body });
const parseCrew = (v) => { try { const a = JSON.parse(v || '[]'); return Array.isArray(a) ? a : []; } catch (_) { return []; } };

function makeDirectory({ auth, workdrive, libFor, clock = Date.now, fetchFn = (...a) => fetch(...a) }) {
  const cache = new Map();   // 'user\nq' -> {at, body}
  const pools = new Map();   // user -> {at, list}
  const hits = new Map();    // user -> [ms]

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
    const mine = (await safe(() => lib.select('LibSession', { owner_id: me.userId }))).sort((a, b) => (Number(b.started) || 0) - (Number(a.started) || 0)).slice(0, LOOK_BACK);
    for (const s of mine) {
      const at = Number(s.started) || 0;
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
    const plans = (await safe(() => lib.select('CrewPlan', { owner_id: me.userId }))).sort((a, b) => (Number(b.updated || b.plannedAt) || 0) - (Number(a.updated || a.plannedAt) || 0)).slice(0, LOOK_BACK);
    for (const p of plans) {
      const at = Number(p.updated) || Number(p.plannedAt) || 0;
      if (p.host_email) pool.add(p.host_email, p.host_name, at);
      for (const i of await safe(() => lib.select('CrewInvite', { plan: String(p.id) }))) if (i.state !== 'revoked') pool.add(i.email, '', at);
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
    const photoHost = 'contacts.' + (({ us: 'zoho.com', eu: 'zoho.eu', in: 'zoho.in', au: 'zoho.com.au', jp: 'zoho.jp', ca: 'zohocloud.ca', cn: 'zoho.com.cn', sa: 'zoho.sa' })[t.dc] || 'zoho.com');
    if (!askCliq) return { org: 'ok', people: [], photoHost };
    const base = CLIQ[t.dc] || CLIQ.us;
    const u = `${base}/api/v2/users?search=${encodeURIComponent(q)}&limit=10&status=active&ignore_guests=true&user_type=org_user`;
    let r, text;
    try {
      r = await fetchFn(u, { headers: { Authorization: `Zoho-oauthtoken ${t.accessToken}` } });
      text = await r.text();
    } catch (_) { return { org: 'unavailable', people: [] }; }
    if (!r.ok) return { org: D.orgOfStatus(r.status), people: [] };
    let j = null; try { j = JSON.parse(text); } catch (_) { return { org: 'unavailable', people: [] }; }
    const people = (j && Array.isArray(j.data) ? j.data : []).map((x) => ({ email: x && x.email_id, name: x && (x.display_name || x.name), zuid: x && x.zuid, source: 'org' }));
    return { org: 'ok', people, photoHost };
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

  // TEST: a colleague's profile photo, proxied with the asker's Zoho token (GET /api/directory/photo?zuid=&try=1|2|3).
  // try 1: profile.zoho.<dc>/file?fs=thumb&ID=, 2: contacts.zoho.<dc>/file?fs=thumb&ID=, 3: cliq <base>/api/v2/users/<zuid>/photo
  async function photo({ req, query }) {
    const me = await auth.userFor(req);
    if (!me) return { status: 401, type: 'application/json', body: Buffer.from('{"error":"Sign in first."}') };
    const zuid = String(query.zuid || '');
    if (!/^[0-9]{3,24}$/.test(zuid)) return { status: 400, type: 'application/json', body: Buffer.from('{"error":"bad zuid"}') };
    let t; try { t = await workdrive.tokenFor(me.userId, req); } catch (e) { return { status: 409, type: 'application/json', body: Buffer.from('{"error":"connect"}') }; }
    const sfx = { us: 'zoho.com', eu: 'zoho.eu', in: 'zoho.in', au: 'zoho.com.au', jp: 'zoho.jp', ca: 'zohocloud.ca', cn: 'zoho.com.cn', sa: 'zoho.sa' }[t.dc] || 'zoho.com';
    const urls = { 1: `https://profile.${sfx}/file?fs=thumb&ID=${zuid}`, 2: `https://contacts.${sfx}/file?fs=thumb&ID=${zuid}`, 3: `${CLIQ[t.dc] || CLIQ.us}/api/v2/users/${zuid}/photo`, 4: `https://profile.${sfx}/api/v1/user/${zuid}/photo`, 5: `https://contacts.${sfx}/file?fs=original&ID=${zuid}`, 6: `https://contacts.${sfx}/file?t=user&ID=${zuid}&fs=thumb&nps=404` };
    if (query.try === 'wd') {
      // Does WorkDrive (scopes we already have) give a photo link? My own user record, then my team's member record for <zuid>.
      const api = { us: 'https://www.zohoapis.com', eu: 'https://www.zohoapis.eu', in: 'https://www.zohoapis.in', au: 'https://www.zohoapis.com.au', jp: 'https://www.zohoapis.jp', ca: 'https://www.zohoapis.ca', cn: 'https://www.zohoapis.com.cn', sa: 'https://www.zohoapis.sa' }[t.dc] || 'https://www.zohoapis.com';
      const get = async (path) => { const r = await fetchFn(api + path, { headers: { Authorization: `Zoho-oauthtoken ${t.accessToken}`, Accept: 'application/vnd.api+json' } }); let j = null; try { j = JSON.parse(await r.text()); } catch (_) {} return { status: r.status, j }; };
      const photoish = (o) => { const out = {}; const walk = (x, pre) => { if (!x || typeof x !== 'object') return; for (const [k, v] of Object.entries(x)) { if (/photo|image|avatar|pic|thumb/i.test(k)) out[pre + k] = typeof v === 'string' ? v.slice(0, 240) : v; else if (v && typeof v === 'object' && pre.split('.').length < 4) walk(v, pre + k + '.'); } }; walk(o, ''); return out; };
      const me1 = await get('/workdrive/api/v1/users/me');
      const team = me1.j && me1.j.data && me1.j.data.attributes && (me1.j.data.attributes.preferred_team_id || '');
      let mem = null;
      if (team) mem = await get(`/workdrive/api/v1/teams/${team}/users?filter%5Bsearch%5D=${encodeURIComponent(String(query.email || ''))}&page%5Blimit%5D=3`);
      return { status: 200, type: 'application/json', body: Buffer.from(JSON.stringify({ me: { status: me1.status, keys: me1.j && me1.j.data && me1.j.data.attributes ? Object.keys(me1.j.data.attributes) : me1.j, photo: photoish(me1.j) }, team: !!team, members: mem && { status: mem.status, n: mem.j && Array.isArray(mem.j.data) ? mem.j.data.length : null, keys: mem.j && Array.isArray(mem.j.data) && mem.j.data[0] ? Object.keys(mem.j.data[0].attributes || {}) : mem.j, photo: photoish(mem.j) } })) };
    }
    if (query.try === 'keys') {
      // Which fields does Cliq give for one person? Names of the keys only, plus the values of any photo-like key (no phone numbers).
      const r = await fetchFn(`${CLIQ[t.dc] || CLIQ.us}/api/v2/users/${zuid}?fields=all`, { headers: { Authorization: `Zoho-oauthtoken ${t.accessToken}` } });
      let j = null; try { j = JSON.parse(await r.text()); } catch (_) {}
      const d = (j && j.data) || {};
      const pick = {}; for (const [k, v] of Object.entries(d)) if (/photo|image|avatar|pic|thumb/i.test(k)) pick[k] = typeof v === 'string' ? v.slice(0, 200) : v;
      return { status: 200, type: 'application/json', body: Buffer.from(JSON.stringify({ status: r.status, keys: Object.keys(d), photoish: pick, err: j && !j.data ? j : undefined })) };
    }
    if (query.try === 'all') {
      const rep = {};
      for (const k of ['1', '2', '3', '4', '5', '6']) {
        try { const r = await fetchFn(urls[k], { headers: { Authorization: `Zoho-oauthtoken ${t.accessToken}` }, redirect: 'follow' }); const b = Buffer.from(await r.arrayBuffer()); rep[k] = { status: r.status, type: r.headers.get('content-type'), bytes: b.length, sha: require('node:crypto').createHash('sha1').update(b).digest('hex').slice(0, 10), host: new URL(r.url).host }; }
        catch (e) { rep[k] = { error: String(e && e.message || e).slice(0, 80) }; }
      }
      return { status: 200, type: 'application/json', body: Buffer.from(JSON.stringify(rep)) };
    }
    // Until a source is proven to give real photos (not Zoho's grey default), the plain route answers 404 so the initials stay.
    const pick = query.try || process.env.DIRECTORY_PHOTO_TRY || '';
    if (!urls[pick]) return { status: 404, type: 'application/json', body: Buffer.from('{"error":"no photo"}') };
    const u = urls[pick];
    try {
      const r = await fetchFn(u, { headers: { Authorization: `Zoho-oauthtoken ${t.accessToken}` }, redirect: 'follow' });
      const buf = Buffer.from(await r.arrayBuffer());
      return { status: r.status, type: r.headers.get('content-type') || 'application/octet-stream', body: buf, finalUrl: r.url };
    } catch (e) { return { status: 502, type: 'application/json', body: Buffer.from('{"error":"zoho did not answer"}') }; }
  }
  return { search, recent, photo, SCOPE };
}

module.exports = { makeDirectory, CLIQ, SCOPE };
