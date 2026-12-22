'use strict';
// AS2: who approved is checked before a WorkDrive or YouTube connection is stored.
const test = require('node:test');
const assert = require('node:assert/strict');
const { makeAuth } = require('../appsail/auth');
const { makeWorkDrive } = require('../appsail/workdrive');
const { makeYouTube } = require('../appsail/youtube');
const { makeConfirm } = require('../appsail/connect-confirm');
const R = require('../appsail/workdrive-rules');
const YR = require('../appsail/youtube-rules');
const CR = require('../appsail/connect-rules');
const { fakeLib } = require('./helpers-lib');

const ADA = { user_id: 1, email_id: 'ada@x.org', first_name: 'Ada' };
const WES = { user_id: 2, email_id: 'wes@x.org', first_name: 'Wes' };
const PAGE = { 'x-greenroom': '1', host: 'app.example.in' };
const WENV = { ZOHO_CLIENT_ID: '1000.ID', ZOHO_CLIENT_SECRET: 'top-secret-value' };
const YENV = { CONNECTIONS_KEY: Buffer.alloc(32, 7).toString('base64'), GOOGLE_CLIENT_ID: 'gid-123456', GOOGLE_CLIENT_SECRET: 'gsecret', PUBLIC_ORIGIN: 'https://gr.example' };
const NOW = 1_700_000_000_000;
const jres = (json, status = 200) => ({ ok: status < 400, status, json: async () => json });
const sealedOf = (html) => (/data-sealed="([^"]+)"/.exec(html) || [])[1];
const WHO = { name: 'Ada <Lovelace>', email: 'ada@x.org' };

function wd({ zohoEmail = '' } = {}) {
  const { lib, backend } = fakeLib();
  const auth = makeAuth({ lookup: async (req) => req.user || null, libFor: () => lib });
  const calls = [], state = { now: NOW };
  const fetch = async (u) => {
    calls.push(String(u));
    if (u.endsWith('/oauth/v2/token')) return jres({ access_token: 'AT-SECRET', refresh_token: 'RT-SECRET', api_domain: 'https://www.zohoapis.in', expires_in_sec: 3600 });
    if (u.endsWith('/users/me')) return zohoEmail ? jres({ data: { id: 'Z1', attributes: { email_id: zohoEmail } } }) : jres({});
    return jres({});
  };
  const api = makeWorkDrive({ auth, libFor: () => lib, fetch, env: WENV, clock: () => state.now });
  const call = (user, method, path, o = {}) => api.handle({ method, path, req: { user, headers: o.headers || PAGE }, headers: o.headers || PAGE, query: o.query || {}, body: o.body || {} });
  const callback = (user) => call(user, 'GET', '/api/workdrive/callback', { query: { code: 'C', state: R.signTicket(CR.withCtx('1', { who: WHO }), WENV, state.now), 'accounts-server': 'https://accounts.zoho.in' } });
  const press = (value, extra = {}, headers) => call(null, 'POST', '/api/workdrive/confirm', { body: { value, ...extra }, headers });
  const links = () => (backend.tables.WorkDriveLink || []).length;
  return { callback, press, links, calls, state };
}

test('WorkDrive: the signed-in ticket user is stored at once', async () => {
  const s = wd();
  assert.match((await s.callback(ADA)).html, /WorkDrive is connected/);
  assert.equal(s.links(), 1);
});
test('WorkDrive: the Zoho email that approved is the account\'s own: stored at once', async () => {
  const s = wd({ zohoEmail: 'Ada@x.org' });
  assert.match((await s.callback(null)).html, /WorkDrive is connected/);
  assert.equal(s.links(), 1);
});
test('WorkDrive: another cookie user, or none, stores nothing and asks; the page holds no token and escapes the name', async () => {
  for (const user of [WES, null]) {
    const s = wd({ zohoEmail: 'someone@else.org' });
    const r = await s.callback(user);
    assert.equal(r.status, 200);
    assert.match(r.html, /Connect this WorkDrive to Ada &lt;Lovelace&gt;, ada@x\.org&#39;s Greenroom account\?/);
    assert.match(r.html, /Only continue if this is your account\./);
    assert.match(r.html, />Connect<\/button>/); assert.match(r.html, />Cancel<\/button>/);
    assert.ok(!r.html.includes('RT-SECRET') && !r.html.includes('AT-SECRET') && !r.html.includes('<Lovelace>'));
    assert.equal(s.links(), 0);
  }
});
test('WorkDrive: Connect stores once; a replay, a tampered or an expired value stores nothing; the page guard holds', async () => {
  const s = wd();
  const value = sealedOf((await s.callback(null)).html);
  assert.equal((await s.press(value, {}, { host: 'app.example.in' })).status, 403);
  const bad = value.slice(0, -4) + (value.endsWith('AAAA') ? 'BBBB' : 'AAAA');
  assert.equal((await s.press(bad)).status, 410);
  assert.equal((await s.press(Buffer.from('2').toString('base64url') + value.slice(value.indexOf('~')))).status, 410, 'bound to the user');
  assert.equal(s.links(), 0);
  const ok = await s.press(value);
  assert.equal(ok.status, 200); assert.equal(ok.body.ok, true); assert.match(ok.body.card, /WorkDrive is connected/); assert.equal(s.links(), 1);
  const again = await s.press(value);
  assert.equal(again.status, 410); assert.equal(again.body.code, 'expired');
  const late = wd();
  const v2 = sealedOf((await late.callback(null)).html);
  late.state.now += 10 * 60 * 1000 + 1;
  assert.equal((await late.press(v2)).status, 410);
  assert.equal(late.links(), 0);
});
test('WorkDrive: Cancel stores nothing and revokes the fresh grant', async () => {
  const s = wd();
  const value = sealedOf((await s.callback(null)).html);
  const r = await s.press(value, { cancel: true });
  assert.equal(r.body.ok, false); assert.equal(s.links(), 0);
  assert.ok(s.calls.some((u) => u.includes('/token/revoke?token=RT-SECRET')));
  assert.equal((await s.press(value)).status, 410, 'used up');
});
test('a sealed value is bound to its provider', () => {
  const key = () => Buffer.alloc(32, 3), cache = { get: async () => null, put: async () => {}, del: async () => {} };
  const a = makeConfirm({ provider: 'workdrive', keyOf: key, cache }), b = makeConfirm({ provider: 'youtube', keyOf: key, cache });
  const v = a.seal('1', { rt: 'x' });
  assert.ok(a.open(v)); assert.equal(b.open(v), null);
});

function yt() {
  const { lib, backend } = fakeLib();
  const auth = makeAuth({ lookup: async (req) => req.user || null, libFor: () => lib });
  const calls = [], state = { now: NOW };
  const fetch = async (u) => {
    calls.push(String(u));
    if (u === YR.TOKEN_ENDPOINT) return jres({ access_token: 'AT-SECRET', refresh_token: 'RT-SECRET', expires_in: 3600 });
    return jres({ items: [{ id: 'UC1', snippet: { title: 'Chan', thumbnails: {} } }] });
  };
  const api = makeYouTube({ auth, libFor: () => lib, fetch, env: YENV, clock: () => state.now });
  const call = (user, method, path, o = {}) => api.handle({ method, path, req: { user, headers: o.headers || PAGE }, headers: o.headers || PAGE, query: o.query || {}, body: o.body || {} });
  const callback = (user) => call(user, 'GET', '/api/connections/youtube/callback', { query: { code: 'C', state: YR.signTicket('s', CR.withCtx('1', { who: WHO }), YENV, state.now) } });
  const press = (value, extra = {}, headers) => call(null, 'POST', '/api/connections/youtube/confirm', { body: { value, ...extra }, headers });
  const rows = () => (backend.tables.ConnectionToken || []).length;
  return { callback, press, rows, calls, state };
}

test('YouTube: the ticket user stores at once; anyone else is asked, then Connect stores', async () => {
  const mine = yt();
  assert.match((await mine.callback(ADA)).html, /YouTube is connected/);
  assert.equal(mine.rows(), 1);
  for (const user of [WES, null]) {
    const s = yt();
    const r = await s.callback(user);
    assert.match(r.html, /Connect this YouTube channel to Ada &lt;Lovelace&gt;, ada@x\.org&#39;s Greenroom account\?/);
    assert.ok(!r.html.includes('RT-SECRET') && !r.html.includes('AT-SECRET'));
    assert.equal(s.rows(), 0);
    const value = sealedOf(r.html);
    assert.equal((await s.press(value, {}, { host: 'app.example.in' })).status, 403);
    assert.equal((await s.press(value + 'x')).status, 410);
    assert.equal((await s.press(value)).body.ok, true);
    assert.equal(s.rows(), 1);
    assert.equal((await s.press(value)).status, 410);
  }
});
test('YouTube: Cancel and an expired value store nothing; Cancel revokes', async () => {
  const s = yt();
  const value = sealedOf((await s.callback(null)).html);
  assert.equal((await s.press(value, { cancel: true })).body.ok, false);
  assert.ok(s.calls.includes(YR.REVOKE_ENDPOINT));
  const late = yt();
  const v2 = sealedOf((await late.callback(null)).html);
  late.state.now += 10 * 60 * 1000 + 1;
  assert.equal((await late.press(v2)).status, 410);
  assert.equal(s.rows() + late.rows(), 0);
});
