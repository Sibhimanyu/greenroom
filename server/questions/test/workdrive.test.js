'use strict';
// The WorkDrive connection: status, connect, callback, token (cache, single flight, refused refresh), disconnect.
const test = require('node:test');
const assert = require('node:assert/strict');
const { makeAuth } = require('../appsail/auth');
const { makeWorkDrive } = require('../appsail/workdrive');
const R = require('../appsail/workdrive-rules');
const { fakeLib } = require('./helpers-lib');

const ADA = { user_id: 1, email_id: 'ada@x.org', first_name: 'Ada' };
const PAGE = { 'x-greenroom': '1', host: 'app.example.in' };
const ENV = { ZOHO_CLIENT_ID: '1000.ID', ZOHO_CLIENT_SECRET: 'top-secret-value' };
const jres = (json, status = 200) => ({ ok: status < 400, status, json: async () => json });

function setup({ env = ENV, fetchImpl } = {}) {
  const { lib, backend } = fakeLib();
  const auth = makeAuth({ lookup: async (req) => req.user || null, libFor: () => lib });
  const calls = [];
  const state = { now: 1_700_000_000_000 };
  const fetch = async (url, opts = {}) => { calls.push({ url: String(url), opts }); return fetchImpl ? fetchImpl(String(url), opts, calls) : jres({}); };
  const wd = makeWorkDrive({ auth, libFor: () => lib, fetch, env, clock: () => state.now });
  const call = (user, method, path, o = {}) => wd.handle({ method, path, req: { user, headers: o.headers || {} }, headers: o.headers || { host: 'app.example.in' }, query: o.query || {}, body: o.body || {} });
  // The Mac: a linked device (DeviceLink row, bearer token) of user 1. Only a device token may read a WorkDrive token (W167).
  const TOKEN = 'ab'.repeat(32);
  let linked = null;
  const mac = async (method, path, o = {}) => {
    if (!linked) linked = (async () => { await lib.insert('DeviceLink', { user_id: '1', email: 'ada@x.org', user_name: 'Ada', token_hash: require('node:crypto').createHash('sha256').update(TOKEN).digest('hex'), name: 'Mac', created: 1, last_seen: 1 }); })();
    await linked;
    const headers = { authorization: 'Bearer ' + TOKEN, host: 'app.example.in' };
    return wd.handle({ method, path, req: { headers }, headers, query: o.query || {}, body: o.body || {} });
  };
  return { wd, call, mac, calls, backend, lib, state };
}
const tokenAnswer = (extra = {}) => (url) => (url.endsWith('/oauth/v2/token') ? jres({ access_token: 'AT1', refresh_token: 'RT1', api_domain: 'https://www.zohoapis.in', expires_in_sec: 3600, ...extra }) : jres({}));

test('status: signed out is 401; signed in says configured and connected', async () => {
  const s = setup();
  assert.equal((await s.call(null, 'GET', '/api/workdrive/status')).status, 401);
  assert.deepEqual((await s.call(ADA, 'GET', '/api/workdrive/status')).body, { configured: true, connected: false });
  assert.equal((await setup({ env: {} }).call(ADA, 'GET', '/api/workdrive/status')).body.configured, false);
});

test('connect: not configured says so; configured gives a ticket link; a change from a page needs the header', async () => {
  const off = setup({ env: {} });
  const r0 = await off.call(ADA, 'POST', '/api/workdrive/connect', { headers: PAGE });
  assert.equal(r0.status, 503); assert.equal(r0.body.code, 'not_configured'); assert.equal(r0.body.error, "WorkDrive isn't set up on the server yet.");
  const g0 = await off.call(null, 'GET', '/api/workdrive/connect');
  assert.match(g0.html, /isn&#39;t set up|isn't set up/);
  const s = setup();
  assert.equal((await s.call(ADA, 'POST', '/api/workdrive/connect')).status, 403);
  assert.equal((await s.call(null, 'POST', '/api/workdrive/connect', { headers: PAGE })).status, 401);
  const r = await s.call(ADA, 'POST', '/api/workdrive/connect', { headers: PAGE });
  assert.equal(r.status, 200);
  const url = new URL(r.body.url);
  assert.equal(url.origin, 'https://app.example.in'); assert.equal(url.pathname, '/api/workdrive/connect');
  const go = await s.call(null, 'GET', '/api/workdrive/connect', { query: { t: url.searchParams.get('t') } });
  assert.equal(go.status, 302);
  const z = new URL(go.redirect);
  assert.equal(z.origin, 'https://accounts.zoho.com'); assert.equal(z.searchParams.get('client_id'), '1000.ID');
  assert.equal(z.searchParams.get('redirect_uri'), 'https://app.example.in/api/workdrive/callback');
  assert.equal(R.stateId(R.verifyTicket(z.searchParams.get('state'), ENV, s.state.now)).userId, '1');
  assert.ok(!go.redirect.includes('top-secret-value'));
  assert.match((await s.call(null, 'GET', '/api/workdrive/connect', { query: { t: 'bad.ticket.x.y' } })).html, /ran out/);
  const web = await s.call(ADA, 'GET', '/api/workdrive/connect');
  assert.equal(web.status, 302); assert.match(web.redirect, /^https:\/\/accounts\.zoho\.com\//, 'a web sign-in needs no ticket');
  const out = await s.call(null, 'GET', '/api/workdrive/connect');
  assert.equal(out.status, 302); assert.match(out.redirect, /^\/app\/signin\/\?next=/);
});

async function connected(s) {
  const t = R.signTicket('1', ENV, s.state.now);
  return s.call(ADA, 'GET', '/api/workdrive/callback', { query: { code: 'CODE1', state: t, 'accounts-server': 'https://accounts.zoho.in', location: 'in' } });
}

test('callback: exchanges the code with the secret, stores the refresh token ENCRYPTED, and shows the connected page', async () => {
  const s = setup({ fetchImpl: tokenAnswer() });
  const r = await connected(s);
  assert.equal(r.status, 200); assert.match(r.html, /WorkDrive is connected/); assert.match(r.html, /Go to your sessions/);
  const call = s.calls[0];
  assert.equal(call.url, 'https://accounts.zoho.in/oauth/v2/token');
  const sent = new URLSearchParams(call.opts.body);
  assert.equal(sent.get('grant_type'), 'authorization_code'); assert.equal(sent.get('client_secret'), 'top-secret-value');
  assert.equal(sent.get('redirect_uri'), 'https://app.example.in/api/workdrive/callback'); assert.equal(sent.get('code'), 'CODE1');
  const row = s.backend.tables.WorkDriveLink[0];
  assert.equal(row.user_id, '1'); assert.equal(row.dc, 'in'); assert.ok(row.refresh_token.startsWith('v1.')); assert.ok(!row.refresh_token.includes('RT1'));
  assert.equal(R.decryptToken(row.refresh_token, ENV), 'RT1');
  assert.ok(!r.html.includes('RT1') && !r.html.includes('AT1') && !r.html.includes('top-secret-value'));
  // Connecting again updates the one row.
  await connected(s);
  assert.equal(s.backend.tables.WorkDriveLink.length, 1);
  assert.deepEqual((await s.call(ADA, 'GET', '/api/workdrive/status')).body, { configured: true, connected: true, dc: 'in', since: s.backend.tables.WorkDriveLink[0].created, mail: false, mailState: 'off' });
});

test('callback failures are plain: bad or old state, a host we do not know, admin block, cancel, refused code, not configured', async () => {
  const s = setup({ fetchImpl: () => jres({ error: 'invalid_code' }) });
  assert.equal(s.calls.length, 0);
  assert.match((await s.call(ADA, 'GET', '/api/workdrive/callback', { query: { code: 'c', state: 'nope' } })).html, /ran out/);
  const t = R.signTicket('1', ENV, s.state.now);
  assert.match((await s.call(ADA, 'GET', '/api/workdrive/callback', { query: { code: 'c', state: t, 'accounts-server': 'https://evil.example.com' } })).html, /does not know/);
  assert.equal(s.calls.length, 0, 'the code is never sent to an unknown host');
  const admin = await s.call(ADA, 'GET', '/api/workdrive/callback', { query: { state: t, error: 'access_denied', error_description: 'Access restricted by your administrator' } });
  assert.match(admin.html, /Your Zoho admin hasn&#39;t allowed Greenroom yet\.|Your Zoho admin hasn't allowed Greenroom yet\./);
  assert.match((await s.call(ADA, 'GET', '/api/workdrive/callback', { query: { state: t, error: 'access_denied' } })).html, /chose not to connect/);
  assert.match((await s.call(ADA, 'GET', '/api/workdrive/callback', { query: { code: 'c', state: t } })).html, /refused/);
  assert.equal(s.backend.tables.WorkDriveLink, undefined);
  assert.match((await setup({ env: {} }).call(null, 'GET', '/api/workdrive/callback', { query: { code: 'c', state: t } })).html, /set up/);
});

test('token: not connected, then connected; cached until two minutes before expiry; one refresh at a time', async () => {
  let refreshes = 0;
  const s = setup({ fetchImpl: (url) => { if (url.endsWith('/oauth/v2/token')) { refreshes++; return new Promise((r) => setTimeout(() => r(jres({ access_token: 'AT' + refreshes, refresh_token: 'RT1', expires_in_sec: 3600 })), 10)); } return jres({}); } });
  const none = await s.mac('GET', '/api/workdrive/token');
  assert.equal(none.status, 409); assert.equal(none.body.code, 'not_connected');
  assert.equal((await s.call(null, 'GET', '/api/workdrive/token')).status, 401);
  await connected(s); refreshes = 0;
  const [a, b, c] = await Promise.all([1, 2, 3].map(() => s.mac('GET', '/api/workdrive/token')));
  assert.equal(refreshes, 1, 'single flight');
  assert.equal(a.body.accessToken, 'AT1'); assert.equal(c.body.accessToken, 'AT1'); assert.equal(a.body.dc, 'in');
  assert.ok(a.body.expiresIn > 3000 && a.body.expiresIn <= 3600);
  const refreshForm = new URLSearchParams(s.calls[s.calls.length - 1].opts.body);
  assert.equal(refreshForm.get('grant_type'), 'refresh_token'); assert.equal(refreshForm.get('refresh_token'), 'RT1');
  s.state.now += 55 * 60 * 1000;
  assert.equal((await s.mac('GET', '/api/workdrive/token')).body.accessToken, 'AT1', 'still cached 5 minutes before expiry');
  s.state.now += 4 * 60 * 1000;
  assert.equal((await s.mac('GET', '/api/workdrive/token')).body.accessToken, 'AT2', 'a new one inside the last two minutes');
  assert.ok(!JSON.stringify(a.body).includes('top-secret-value') && !JSON.stringify(a.body).includes('RT1'));
});

test('token: a refused refresh deletes the link and asks for a reconnect; trouble is 502 and keeps the link; not configured is 503', async () => {
  let mode = 'ok';
  const s = setup({ fetchImpl: (url) => { if (mode === 'down') throw new Error('network'); return mode === 'refused' ? jres({ error: 'invalid_grant' }) : jres({ access_token: 'AT', refresh_token: 'RT1', expires_in_sec: 3600 }); } });
  await connected(s);
  mode = 'down';
  const down = await s.mac('GET', '/api/workdrive/token');
  assert.equal(down.status, 502); assert.equal(s.backend.tables.WorkDriveLink.length, 1);
  mode = 'refused';
  const r = await s.mac('GET', '/api/workdrive/token');
  assert.equal(r.status, 409); assert.equal(r.body.code, 'reconnect'); assert.equal(s.backend.tables.WorkDriveLink.length, 0);
  assert.equal((await setup({ env: {} }).mac('GET', '/api/workdrive/token')).status, 503);
});

test('disconnect: revokes at Zoho (best effort), deletes the row, forgets the cached token', async () => {
  const s = setup({ fetchImpl: tokenAnswer() });
  await connected(s);
  await s.mac('GET', '/api/workdrive/token');
  assert.equal((await s.call(ADA, 'POST', '/api/workdrive/disconnect')).status, 403);
  const r = await s.call(ADA, 'POST', '/api/workdrive/disconnect', { headers: PAGE });
  assert.deepEqual(r.body, { ok: true });
  assert.ok(s.calls.some((c) => c.url.startsWith('https://accounts.zoho.in/oauth/v2/token/revoke?token=RT1')));
  assert.equal(s.backend.tables.WorkDriveLink.length, 0);
  assert.equal((await s.mac('GET', '/api/workdrive/token')).body.code, 'not_connected');
  assert.deepEqual((await s.call(ADA, 'POST', '/api/workdrive/disconnect', { headers: PAGE })).body, { ok: true }, 'again is fine');
});

test('tokenFor gives the server-side hosts and refuses with a WdError when not connected', async () => {
  const s = setup({ fetchImpl: tokenAnswer() });
  await assert.rejects(() => s.wd.tokenFor('1', { headers: {} }), (e) => e.code === 'not_connected' && e.status === 409);
  await connected(s);
  const t = await s.wd.tokenFor('1', { headers: {} });
  assert.equal(t.accessToken, 'AT1'); assert.equal(t.api, 'https://www.zohoapis.in'); assert.equal(t.upload, 'https://upload.zoho.in'); assert.equal(t.download, 'https://download.zoho.in');
});

// crew-invites.md I12 (owner decision 2026-12-20): Mail always rides with WorkDrive; Zoho refusing it retries WorkDrive only and remembers.
const scopeOf = (redirect) => new URL(redirect).searchParams.get('scope');
const stateOf = (redirect) => { const s = R.stateId(R.verifyTicket(new URL(redirect).searchParams.get('state'), ENV, 1_700_000_000_000)); return { userId: s.userId, mail: s.mail, blocked: s.blocked }; };
const WITH_MAIL = R.SCOPES + ',' + R.MAIL_SCOPES;
test('a plain connect asks WorkDrive only; connect?mail=1 (Allow Zoho Mail) adds the Mail scopes; a held Mail is kept; a refusal is remembered', async () => {
  const s = setup({ fetchImpl: tokenAnswer() });
  const plain = await s.call(ADA, 'GET', '/api/workdrive/connect');
  assert.equal(scopeOf(plain.redirect), R.SCOPES); assert.deepEqual(stateOf(plain.redirect), { userId: '1', mail: false, blocked: false });
  const mail = await s.call(ADA, 'GET', '/api/workdrive/connect', { query: { mail: '1' } });
  assert.equal(scopeOf(mail.redirect), WITH_MAIL); assert.deepEqual(stateOf(mail.redirect), { userId: '1', mail: true, blocked: false });
  const out = await s.call(null, 'GET', '/api/workdrive/connect', { query: { mail: '1' } });
  assert.equal(decodeURIComponent(out.redirect), '/app/signin/?next=/api/workdrive/connect?mail=1');
  const post = await s.call(ADA, 'POST', '/api/workdrive/connect', { headers: PAGE, query: { mail: '1' } });
  const u = new URL(post.body.url); assert.equal(u.searchParams.get('mail'), '1');
  const go = await s.call(null, 'GET', '/api/workdrive/connect', { query: { t: u.searchParams.get('t'), mail: '1' } });
  assert.equal(scopeOf(go.redirect), WITH_MAIL);
  await s.lib.insert('WorkDriveLink', { user_id: '1', dc: 'in', refresh_token: 'x', scopes: R.scopesFor(true), created: 1, updated: 1 });
  assert.equal(scopeOf((await s.call(ADA, 'GET', '/api/workdrive/connect')).redirect), WITH_MAIL, 'a reconnect keeps Mail');
});
test('the callback saves the Mail scopes; status says on', async () => {
  const s = setup({ fetchImpl: tokenAnswer() });
  const t = R.signTicket('1' + R.MAIL_MARK, ENV, s.state.now);
  const r = await s.call(ADA, 'GET', '/api/workdrive/callback', { query: { code: 'C2', state: t, 'accounts-server': 'https://accounts.zoho.in' } });
  assert.match(r.html, /your own Zoho Mail/);
  assert.equal(s.backend.tables.WorkDriveLink[0].scopes, R.scopesFor(true));
  const st = (await s.call(ADA, 'GET', '/api/workdrive/status')).body;
  assert.equal(st.mail, true); assert.equal(st.mailState, 'on');
});
test('Zoho refusing the Mail scopes (callback error) retries WorkDrive only, then saves "mail not allowed" and does not ask Mail again', async () => {
  const s = setup({ fetchImpl: tokenAnswer() });
  const t = R.signTicket('1' + R.MAIL_MARK, ENV, s.state.now);
  const refused = await s.call(ADA, 'GET', '/api/workdrive/callback', { query: { error: 'access_denied_by_admin', error_description: 'Your administrator has restricted ZohoMail.messages.CREATE', state: t } });
  assert.equal(refused.status, 302); assert.match(refused.redirect, /^\/api\/workdrive\/connect\?t=.*&nomail=1$/);
  const q = new URL('https://x' + refused.redirect).searchParams;
  const go = await s.call(null, 'GET', '/api/workdrive/connect', { query: { t: q.get('t'), nomail: '1' } });
  assert.equal(scopeOf(go.redirect), R.SCOPES); assert.deepEqual(stateOf(go.redirect), { userId: '1', mail: false, blocked: true });
  const done = await s.call(ADA, 'GET', '/api/workdrive/callback', { query: { code: 'C3', state: new URL(go.redirect).searchParams.get('state'), 'accounts-server': 'https://accounts.zoho.in' } });
  assert.match(done.html, /WorkDrive is connected/);
  assert.equal(s.backend.tables.WorkDriveLink[0].scopes, R.scopesFor(false, true));
  const st = (await s.call(ADA, 'GET', '/api/workdrive/status')).body;
  assert.equal(st.mail, false); assert.equal(st.mailState, 'blocked'); assert.equal(st.needsReconnect, undefined);
  const again = await s.call(ADA, 'GET', '/api/workdrive/connect');
  assert.equal(scopeOf(again.redirect), R.SCOPES, 'remembered: not asked again'); assert.equal(stateOf(again.redirect).blocked, true);
});
test('Zoho refusing the Mail scopes at the token call also retries; a refusal of the retry, or a plain "no", does not loop', async () => {
  const s = setup({ fetchImpl: (url) => (url.endsWith('/oauth/v2/token') ? jres({ error: 'invalid_scope' }) : jres({})) });
  const t = R.signTicket('1' + R.MAIL_MARK, ENV, s.state.now);
  const r = await s.call(ADA, 'GET', '/api/workdrive/callback', { query: { code: 'C', state: t } });
  assert.equal(r.status, 302); assert.match(r.redirect, /nomail=1/);
  const t2 = R.signTicket('1' + R.NOMAIL_MARK, ENV, s.state.now);
  const r2 = await s.call(ADA, 'GET', '/api/workdrive/callback', { query: { code: 'C', state: t2 } });
  assert.equal(r2.status, 400); assert.match(r2.html, /Not connected/);
  const no = await s.call(ADA, 'GET', '/api/workdrive/callback', { query: { error: 'access_denied', state: t } });
  assert.equal(no.status, 400); assert.match(no.html, /chose not to connect/);
  assert.equal((s.backend.tables.WorkDriveLink || []).length, 0, 'WorkDrive is never saved by a refused attempt');
});
test('a WorkDrive-only link says mailState off', async () => {
  const s = setup({ fetchImpl: tokenAnswer() });
  await connected(s);
  assert.equal(s.backend.tables.WorkDriveLink[0].scopes, R.SCOPES);
  const st = (await s.call(ADA, 'GET', '/api/workdrive/status')).body;
  assert.equal(st.mail, false); assert.equal(st.mailState, 'off');
});
test('status carries MAIL_FROM so the page can say where invites come from', async () => {
  const s = setup({ env: { ...ENV, MAIL_FROM: 'invites@greenroom.example' }, fetchImpl: tokenAnswer() });
  assert.equal((await s.call(ADA, 'GET', '/api/workdrive/status')).body.mailFrom, 'invites@greenroom.example');
});
