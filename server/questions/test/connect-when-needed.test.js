'use strict';
// docs/specs/connect-when-needed.md: next validation (CW1), the state carries it (CW2), the result pages go back (CW3), admin-blocked pages (CW8).
const test = require('node:test');
const assert = require('node:assert/strict');
const { makeAuth } = require('../appsail/auth');
const { makeWorkDrive } = require('../appsail/workdrive');
const { makeYouTube } = require('../appsail/youtube');
const R = require('../appsail/workdrive-rules');
const YR = require('../appsail/youtube-rules');
const CR = require('../appsail/connect-rules');
const { fakeLib } = require('./helpers-lib');

const ADA = { user_id: 1, email_id: 'ada@x.org', first_name: 'Ada' };
const PAGE = { 'x-greenroom': '1', host: 'app.example.in' };
const ENV = { ZOHO_CLIENT_ID: '1000.ID', ZOHO_CLIENT_SECRET: 'top-secret-value' };
const NOW = 1_700_000_000_000;
const jres = (json, status = 200) => ({ ok: status < 400, status, json: async () => json });

function wdSetup(fetchImpl) {
  const { lib } = fakeLib();
  const auth = makeAuth({ lookup: async (req) => req.user || null, libFor: () => lib });
  const wd = makeWorkDrive({ auth, libFor: () => lib, fetch: async (u, o) => (fetchImpl ? fetchImpl(String(u), o) : jres({})), env: ENV, clock: () => NOW });
  const call = (user, method, path, o = {}) => wd.handle({ method, path, req: { user, headers: PAGE }, headers: PAGE, query: o.query || {}, body: o.body || {} });
  return { call, lib };
}

test('CW1 next: only a same-origin path survives; every open-redirect shape is refused', () => {
  for (const ok of ['/app/session/?id=5', '/app/account/#connections', '/app/', '/app/planned/']) assert.equal(CR.cleanNext(ok), ok, ok);
  for (const bad of ['//evil.example', '///evil', '/\\evil.example', '\\\\evil', 'https://evil.example', 'http://x', 'javascript:alert(1)', 'evil.example/app', '', ' ', '/app//x', '/app/x?u=https://evil.example', '/a\nb', '/a\u0000b', '/api/library/sessions', '/' + 'a'.repeat(400), null, undefined, 5, {}, ['/app/']]) {
    assert.equal(CR.cleanNext(bad), '', JSON.stringify(bad));
  }
});
test('CW2 the context rides in the state and comes back checked; junk is dropped', () => {
  const id = CR.withCtx('42~m', { next: '/app/session/?id=9', tab: true });
  assert.deepEqual(CR.splitState(id).id, '42~m');
  assert.deepEqual([CR.splitState(id).next, CR.splitState(id).tab], ['/app/session/?id=9', true]);
  assert.equal(CR.withCtx('42', {}), '42', 'no context, the old shape');
  assert.equal(CR.withCtx('42', { next: '//evil.example' }), '42', 'a bad next is not even packed');
  const forged = '42^' + Buffer.from(JSON.stringify({ n: '//evil.example', t: 1 })).toString('base64url');
  assert.deepEqual(CR.splitState(forged), { id: '42', next: '', tab: true }, 'checked again on the way out');
  assert.deepEqual(CR.splitState('42^%%%'), { id: '42', next: '', tab: false });
  assert.deepEqual(R.stateId(R.verifyTicket(R.signTicket(CR.withCtx('42~m', { next: '/app/account/' }), ENV, NOW), ENV, NOW)), { userId: '42', mail: true, blocked: false, next: '/app/account/', tab: false });
  assert.deepEqual(CR.ctxFromRequest({ next: '/a/', tab: '1' }, null), { next: '/a/', tab: true });
  assert.deepEqual(CR.ctxFromRequest({ next: '//x' }, { next: '/ok/', tab: false }), { next: '/ok/', tab: false });
});
test('CW2 WorkDrive connect: the signed ticket and the OAuth state both carry next', async () => {
  const s = wdSetup();
  const r = await s.call(ADA, 'POST', '/api/workdrive/connect', { body: { next: '/app/session/?id=7', tab: true } });
  const url = new URL(r.body.url);
  const go = await s.call(null, 'GET', '/api/workdrive/connect', { query: { t: url.searchParams.get('t') } });
  const st = R.stateId(R.verifyTicket(new URL(go.redirect).searchParams.get('state'), ENV, NOW));
  assert.deepEqual([st.userId, st.next, st.tab], ['1', '/app/session/?id=7', true]);
  const bad = await s.call(ADA, 'POST', '/api/workdrive/connect', { body: { next: '//evil.example' } });
  const go2 = await s.call(null, 'GET', '/api/workdrive/connect', { query: { t: new URL(bad.body.url).searchParams.get('t') } });
  assert.equal(R.stateId(R.verifyTicket(new URL(go2.redirect).searchParams.get('state'), ENV, NOW)).next, undefined, 'the bad next never reaches the state');
  const web = await s.call(ADA, 'GET', '/api/workdrive/connect', { query: { next: '/app/account/', mail: '1' } });
  assert.match(web.redirect, /^https:\/\/accounts\.zoho\.com/);
  const st3 = R.stateId(R.verifyTicket(new URL(web.redirect).searchParams.get('state'), ENV, NOW));
  assert.deepEqual([st3.mail, st3.next], [true, '/app/account/']);
});
test('CW3 WorkDrive result page: same tab goes back by itself; a tab Greenroom opened tells its opener and closes; no next keeps the old page', async () => {
  const s = wdSetup((url) => (url.endsWith('/oauth/v2/token') ? jres({ access_token: 'AT1', refresh_token: 'RT1', api_domain: 'https://www.zohoapis.in', expires_in_sec: 3600 }) : jres({})));
  const cb = (ctx) => s.call(ADA, 'GET', '/api/workdrive/callback', { query: { code: 'C', state: R.signTicket(CR.withCtx('1', ctx), ENV, NOW), 'accounts-server': 'https://accounts.zoho.in', location: 'in' } });
  const same = await cb({ next: '/app/session/?id=7' });
  assert.equal(same.status, 200); assert.match(same.html, /http-equiv="refresh" content="1;url=\/app\/session\/\?id=7"/); assert.match(same.html, /Back to the session/);
  const tab = await cb({ next: '/app/session/?id=7', tab: true });
  assert.match(tab.html, /data-done="workdrive"/); assert.match(tab.html, /\/shared\/connect-done\.js/); assert.ok(!/http-equiv="refresh"/.test(tab.html));
  const none = await cb({});
  assert.match(none.html, /Go to your sessions/); assert.ok(!/refresh/.test(none.html));
  const evil = await s.call(ADA, 'GET', '/api/workdrive/callback', { query: { code: 'C', state: R.signTicket('1^' + Buffer.from(JSON.stringify({ n: 'https://evil.example', t: 0 })).toString('base64url'), ENV, NOW), 'accounts-server': 'https://accounts.zoho.in' } });
  assert.ok(!/evil/.test(evil.html), 'a forged next is never written to the page');
});
test('CW8 admin-blocked: says what still works, goes back, and has a note to copy that names the app and scopes', async () => {
  const s = wdSetup();
  const r = await s.call(ADA, 'GET', '/api/workdrive/callback', { query: { state: R.signTicket(CR.withCtx('1', { next: '/app/session/?id=7' }), ENV, NOW), error: 'access_denied', error_description: 'Access restricted by your administrator' } });
  assert.match(r.html, /What still works/); assert.match(r.html, /invites sent from Greenroom&#39;s address/); assert.match(r.html, /Back to the session/);
  assert.match(r.html, /Copy a note for your IT admin/); assert.match(r.html, /data-copy="[^"]*1000\.ID/); assert.match(r.html, /WorkDrive\.files\.ALL/);
});
test('CW8 the status line carries the admin note once Mail is refused', async () => {
  const s = wdSetup();
  await s.lib.insert('WorkDriveLink', { user_id: '1', dc: 'in', refresh_token: R.encryptToken('RT', ENV), scopes: R.scopesFor(false, true), email: 'ada@x.org', zoho_email: 'a@z.in', zuid: '9', created: 1, updated: 1 });
  const st = await s.call(ADA, 'GET', '/api/workdrive/status');
  assert.equal(st.body.mailState, 'blocked'); assert.match(st.body.adminNote, /ZohoMail\.messages\.CREATE/); assert.match(st.body.adminNote, /Greenroom/);
});
test('CW2/CW3 YouTube: next rides ticket and state; the result page goes back', async () => {
  const KEY = Buffer.alloc(32, 7).toString('base64');
  const YENV = { CONNECTIONS_KEY: KEY, GOOGLE_CLIENT_ID: 'gid-123456', GOOGLE_CLIENT_SECRET: 'gsecret', PUBLIC_ORIGIN: 'https://gr.example' };
  const { lib } = fakeLib();
  const auth = makeAuth({ lookup: async (req) => req.user || null, libFor: () => lib });
  const fetch = async (u, o = {}) => {
    if (u === YR.TOKEN_ENDPOINT) { const f = new URLSearchParams(o.body); return f.get('refresh_token') === 'probe' ? { ok: false, status: 400, json: async () => ({ error: 'invalid_grant' }) } : { ok: true, status: 200, json: async () => ({ access_token: 'AT', refresh_token: 'RT', expires_in: 3600 }) }; }
    return { ok: true, status: 200, json: async () => ({ items: [{ id: 'UC1', snippet: { title: 'Chan', thumbnails: {} } }] }) };
  };
  const yt = makeYouTube({ auth, libFor: () => lib, fetch, env: YENV, clock: () => NOW });
  const call = (user, method, path, o = {}) => yt.handle({ method, path, req: { user, headers: PAGE }, headers: PAGE, query: o.query || {}, body: o.body || {} });
  const r = await call(ADA, 'POST', '/api/connections/youtube/connect', { body: { next: '/app/session/?id=7', tab: true } });
  assert.equal(r.status, 200, JSON.stringify(r.body));
  const go = await call(null, 'GET', '/api/connections/youtube/connect', { query: { t: new URL(r.body.url).searchParams.get('t') } });
  const st = CR.splitState(YR.verifyTicket('s', new URL(go.redirect).searchParams.get('state'), YENV, NOW));
  assert.deepEqual([st.id, st.next, st.tab], ['1', '/app/session/?id=7', true]);
  const done = await call(ADA, 'GET', '/api/connections/youtube/callback', { query: { code: 'abc', state: new URL(go.redirect).searchParams.get('state') } });
  assert.match(done.html, /data-done="youtube"/);
  const back = await call(ADA, 'GET', '/api/connections/youtube/callback', { query: { code: 'abc', state: YR.signTicket('s', CR.withCtx('1', { next: '/app/session/?id=7' }), YENV, NOW) } });
  assert.match(back.html, /http-equiv="refresh" content="1;url=\/app\/session\/\?id=7"/);
});
test('CW5 the owner mail: once per 24 h by rule; plain words, the subject asked for, a link to the connections', () => {
  assert.equal(CR.nudgeDue(0, NOW), true);
  assert.equal(CR.nudgeDue(NOW - 23 * 3600e3, NOW), false);
  assert.equal(CR.nudgeDue(NOW - 24 * 3600e3, NOW), true);
  const m = CR.nudgeMail({ ownerName: 'Ada', requesterName: 'Meera', title: 'Optics <3>', link: 'https://gr.example/app/account/#connections' });
  assert.equal(m.subject, 'Reconnect WorkDrive for Greenroom'); assert.match(m.text, /Meera/); assert.match(m.text, /#connections/); assert.ok(!m.html.includes('<3>'), 'escaped in the html');
});
test('CW1 no page opens a window after an await: the tab opens inside the click (Shell.connect.open), everything else navigates', () => {
  const fs = require('node:fs'), path = require('node:path');
  const site = path.join(__dirname, '../../short-link/site');
  for (const f of ['app/account/connections.js', 'app/session/youtube-publish.js', 'app/session/session.js', 'app/share-dialog.js', 'app/lab/session/session.js', 'shared/people-field.js']) {
    assert.ok(!/window\.open\(/.test(fs.readFileSync(path.join(site, f), 'utf8')), f + ' has no window.open of its own');
  }
  const shell = fs.readFileSync(path.join(site, 'app/shell.js'), 'utf8');
  const at = shell.indexOf('async open(kind, opts)'), openAt = shell.indexOf('window.open("", "_blank")', at), awaitAt = shell.indexOf('await ', at);
  assert.ok(at > 0 && openAt > at && openAt < awaitAt, 'the blank window opens before the first await');
});
test('CW3 the result pages may run our own script only (the copy and the tell-the-opener script)', () => {
  const fs = require('node:fs'), path = require('node:path');
  assert.match(fs.readFileSync(path.join(__dirname, '../appsail/server-app.js'), 'utf8'), /default-src 'none'; script-src 'self'; style-src 'unsafe-inline'/);
  const js = fs.readFileSync(path.join(__dirname, '../../short-link/site/shared/connect-done.js'), 'utf8');
  assert.match(js, /BroadcastChannel\("greenroom-connect"\)/); assert.ok(!/innerHTML|eval\(/.test(js));
});

test('the way back to the old Scheduled addresses says Sessions', () => {
  for (const p of ['/app/planned/', '/app/scheduled/?id=1']) assert.equal(CR.backLabel(p), 'Back to Sessions', p);
});
