'use strict';
// Colleague look-up for email boxes (TEST, Development): GET /api/directory/search?q=<text>
// Searches the signed-in person's Zoho org through Zoho Cliq's Users API (GET /api/v2/users?search=, scope ZohoCliq.Users.READ),
// with the token of their Zoho connection (the same server-side client as WorkDrive; workdrive.js tokenFor). The scope is asked for on
// the WorkDrive connect, so a person connected before it was added must reconnect once (answer: needsReconnect).
// Answer: {people:[{email,name}], source:'cliq'} or {people:[], error, needsReconnect?, status?} (never throws to the page).

const CLIQ = { us: 'https://cliq.zoho.com', eu: 'https://cliq.zoho.eu', in: 'https://cliq.zoho.in', au: 'https://cliq.zoho.com.au', jp: 'https://cliq.zoho.jp', ca: 'https://cliq.zohocloud.ca', cn: 'https://cliq.zoho.com.cn', sa: 'https://cliq.zoho.sa' };
const SCOPE = 'ZohoCliq.Users.READ';
const out = (status, body) => ({ status, body });

function makeDirectory({ auth, workdrive, fetchFn = (...a) => fetch(...a) }) {
  async function search({ req, query }) {
    const me = await auth.userFor(req);
    if (!me) return out(401, { error: 'Sign in first.' });
    const q = String(query.q || '').trim().slice(0, 60);
    if (q.length < 2) return out(200, { people: [] });
    let t;
    try { t = await workdrive.tokenFor(me.userId, req); } catch (e) { return out(200, { people: [], error: 'Connect Zoho (WorkDrive) first.', needsConnect: true }); }
    if (t.scopes && !String(t.scopes).split(',').includes(SCOPE)) return out(200, { people: [], error: 'Reconnect WorkDrive once to allow colleague look-up.', needsReconnect: true });
    const base = CLIQ[t.dc] || CLIQ.us;
    const lim = Math.min(100, Math.max(1, Number(query.limit) || 10));
    const u = `${base}/api/v2/users?search=${encodeURIComponent(q)}&limit=${lim}&status=active&ignore_guests=true&user_type=org_user`;
    let r, text;
    try {
      r = await fetchFn(u, { headers: { Authorization: `Zoho-oauthtoken ${t.accessToken}` } });
      text = await r.text();
    } catch (e) { return out(200, { people: [], error: 'Zoho did not answer.' }); }
    let j = null; try { j = JSON.parse(text); } catch (_) { /* not json */ }
    if (!r.ok) return out(200, { people: [], error: 'Zoho refused the look-up.', status: r.status, zoho: j && (j.code || j.message) ? { code: j.code, message: j.message } : String(text).slice(0, 200) });
    const people = (j && Array.isArray(j.data) ? j.data : [])
      .map((x) => ({ email: String(x.email_id || '').toLowerCase(), name: String(x.display_name || x.name || ''), zuid: String(x.zuid || '') }))
      .filter((x) => x.email && x.email !== String(me.email || '').toLowerCase());
    return out(200, { count: people.length, hasMore: !!(j && j.has_more), people, source: 'cliq' });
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
    const urls = { 1: `https://profile.${sfx}/file?fs=thumb&ID=${zuid}`, 2: `https://contacts.${sfx}/file?fs=thumb&ID=${zuid}`, 3: `${CLIQ[t.dc] || CLIQ.us}/api/v2/users/${zuid}/photo` };
    if (query.try === 'all') {
      const rep = {};
      for (const k of ['1', '2', '3']) {
        try { const r = await fetchFn(urls[k], { headers: { Authorization: `Zoho-oauthtoken ${t.accessToken}` }, redirect: 'follow' }); const b = Buffer.from(await r.arrayBuffer()); rep[k] = { status: r.status, type: r.headers.get('content-type'), bytes: b.length, sha: require('node:crypto').createHash('sha1').update(b).digest('hex').slice(0, 10), host: new URL(r.url).host }; }
        catch (e) { rep[k] = { error: String(e && e.message || e).slice(0, 80) }; }
      }
      return { status: 200, type: 'application/json', body: Buffer.from(JSON.stringify(rep)) };
    }
    const u = urls[query.try] || urls[1];
    try {
      const r = await fetchFn(u, { headers: { Authorization: `Zoho-oauthtoken ${t.accessToken}` }, redirect: 'follow' });
      const buf = Buffer.from(await r.arrayBuffer());
      return { status: r.status, type: r.headers.get('content-type') || 'application/octet-stream', body: buf, finalUrl: r.url };
    } catch (e) { return { status: 502, type: 'application/json', body: Buffer.from('{"error":"zoho did not answer"}') }; }
  }
  return { search, photo, SCOPE };
}

module.exports = { makeDirectory, CLIQ, SCOPE };
