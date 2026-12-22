'use strict';
// One YouTube connection per account (docs/specs/youtube-server.md): the client probe, the problem, the token route, the connect refusal, needsReconnect.
const test = require('node:test');
const assert = require('node:assert/strict');
const { makeAuth } = require('../appsail/auth');
const { makeYouTube } = require('../appsail/youtube');
const R = require('../appsail/youtube-rules');
const C = require('../appsail/connections-rules');
const { fakeLib } = require('./helpers-lib');

const KEY = Buffer.alloc(32, 7).toString('base64');
const ENV = { CONNECTIONS_KEY: KEY, GOOGLE_CLIENT_ID: 'gid-123456', GOOGLE_CLIENT_SECRET: 'gsecret', PUBLIC_ORIGIN: 'https://gr.example' };
const ADA = { user_id: 1, email_id: 'ada@x.org', first_name: 'Ada' };
const T0 = 1_700_000_000_000;
const MAC = { authorization: 'Bearer mac-token' };
const PAGE = { 'x-greenroom': '1' };

// Google: token endpoint answers by client id (bad ids = invalid_client) and by refresh token (REVOKED = invalid_grant).
function setup({ bad = [], down = false, ownApp = null } = {}) {
  const { lib } = fakeLib();
  const st = { now: T0, probes: 0, refreshes: 0, down, bad: [...bad] };
  const fetch = async (url, o = {}) => {
    if (url === R.TOKEN_ENDPOINT) {
      if (st.down) throw new Error('offline');
      const f = new URLSearchParams(o.body);
      if (f.get('refresh_token') === 'probe') st.probes++; else st.refreshes++;
      if (st.bad.includes(f.get('client_id'))) return { ok: false, status: 401, json: async () => ({ error: 'invalid_client' }) };
      if (f.get('refresh_token') === 'probe' || /REVOKED/.test(f.get('refresh_token'))) return { ok: false, status: 400, json: async () => ({ error: 'invalid_grant' }) };
      return { ok: true, status: 200, json: async () => ({ access_token: 'AT' + st.refreshes, expires_in: 3600 }) };
    }
    return { ok: true, status: 200, json: async () => ({}) };
  };
  const auth = makeAuth({ lookup: async (req) => req.user || null, libFor: () => lib });
  // a device token for the Mac: auth reads DeviceLink; stand in with userFor
  auth.userFor = async (req) => (req.user ? { userId: String(req.user.user_id), email: req.user.email_id, ...(req.mac ? { deviceId: 'd1' } : {}) } : null);
  const yt = makeYouTube({ auth, libFor: () => lib, fetch, env: ENV, clock: () => st.now });
  const call = (method, path, { body, mac = false, user = ADA, query } = {}) => yt.handle({ method, path, req: { user, mac, headers: mac ? MAC : PAGE }, headers: mac ? MAC : PAGE, query: query || {}, body: body || {} });
  const saveOwn = async (clientId, clientSecret) => lib.insert('ConnectionVault', { user_id: '1', service: 'youtube', creds: C.encryptFields({ clientId, clientSecret }, '1', 'youtube', ENV), created: 1, updated: 1, last_used: 0 });
  const connect = (channelId, app, token = 'REFRESH-' + channelId) => lib.insert('ConnectionToken', { user_id: '1', service: 'youtube', account_id: channelId, label: 'Chan', avatar: '', app, token: R.sealToken(token, '1', channelId, ENV), created: T0, updated: T0 });
  return { lib, st, call, saveOwn, connect };
}
const greenroomApp = () => R.issuerOf(R.greenroomClient(ENV));

test('rules: probe verdicts and problems', () => {
  assert.equal(R.probeVerdict({ error: 'invalid_client' }), 'broken');
  assert.equal(R.probeVerdict({ error: 'invalid_grant' }), 'ok');
  assert.equal(R.probeVerdict({ error: 'deleted_client' }), 'broken');
  assert.equal(R.probeVerdict({ error: 'temporarily_unavailable' }), 'unknown');
  assert.equal(R.probeVerdict(null), 'unknown');
  assert.equal(R.problemFor({ app: 'own' }, 'broken'), 'own_app_broken');
  assert.equal(R.problemFor({ app: 'greenroom' }, 'broken'), 'greenroom_app_broken');
  assert.equal(R.problemFor({ app: 'own' }, 'ok'), null);
  assert.equal(R.problemFor({ app: 'own' }, 'unknown'), null);
  assert.equal(R.problemFor(null, 'broken'), null);
  assert.equal(R.idTail('abcdef123456.apps.googleusercontent.com'), '…nt.com');
});

test('rules: needsReconnect compares kind and issuing client; old rows compare kind only', () => {
  const g = R.greenroomClient(ENV), own = { clientId: 'own-1', clientSecret: 's', app: 'own' }, own2 = { clientId: 'own-2', clientSecret: 's', app: 'own' };
  assert.equal(R.needsReconnect(R.issuerOf(g), g), false);
  assert.equal(R.needsReconnect('greenroom', g), false);
  assert.equal(R.needsReconnect('greenroom', own), true);
  assert.equal(R.needsReconnect(R.issuerOf(own), own), false);
  assert.equal(R.needsReconnect(R.issuerOf(own), own2), true);
  assert.equal(R.needsReconnect('own', own2), false);
  assert.equal(R.needsReconnect(R.issuerOf(own), g), true);
  assert.equal(R.needsReconnect('own', null), false);
});

test('channels: contract fields, Greenroom app, healthy', async () => {
  const s = setup(); await s.connect('UC1', greenroomApp());
  const r = await s.call('GET', '/api/connections/youtube/channels');
  assert.equal(r.status, 200);
  assert.equal(r.body.configured, true);
  assert.deepEqual(r.body.app, { own: false, clientIdTail: '…123456' });
  assert.equal(r.body.problem, null);
  assert.equal(r.body.channels[0].id, 'UC1'); assert.equal(r.body.channels[0].needsReconnect, false);
});

test('channels: a deleted own app is own_app_broken, probe cached 10 minutes, then asked again', async () => {
  const s = setup({ bad: ['own-id-ABCDEF'] }); await s.saveOwn('own-id-ABCDEF', 'sec');
  let r = await s.call('GET', '/api/connections/youtube/channels');
  assert.equal(r.body.problem, 'own_app_broken'); assert.deepEqual(r.body.app, { own: true, clientIdTail: '…ABCDEF' });
  await s.call('GET', '/api/connections/youtube/channels');
  assert.equal(s.st.probes, 1);
  s.st.now += 10 * 60 * 1000 + 1;
  s.st.bad = [];
  r = await s.call('GET', '/api/connections/youtube/channels');
  assert.equal(s.st.probes, 2); assert.equal(r.body.problem, null);
});

test('channels: Greenroom app broken; network failure reports no problem', async () => {
  const a = setup({ bad: ['gid-123456'] });
  assert.equal((await a.call('GET', '/api/connections/youtube/channels')).body.problem, 'greenroom_app_broken');
  const b = setup({ down: true });
  const r = await b.call('GET', '/api/connections/youtube/channels');
  assert.equal(r.body.problem, null); assert.equal(r.status, 200);
});

test('probe sends no real token and the answer never carries a secret', async () => {
  const s = setup({ bad: ['gid-123456'] });
  const r = await s.call('GET', '/api/connections/youtube/channels');
  assert.ok(!JSON.stringify(r.body).includes('gsecret'));
});

test('connect: refused with 409 own_app_broken and 503 greenroom_app_broken, plain words; fine otherwise', async () => {
  const a = setup({ bad: ['own-x'] }); await a.saveOwn('own-x', 'sec');
  let r = await a.call('POST', '/api/connections/youtube/connect', { mac: true });
  assert.equal(r.status, 409); assert.equal(r.body.error, 'own_app_broken');
  assert.equal(r.body.message, "Your own Google app no longer works (it was deleted or its secret changed). Remove it to use Greenroom's, or fix it.");
  const b = setup({ bad: ['gid-123456'] });
  r = await b.call('POST', '/api/connections/youtube/connect', { mac: true });
  assert.equal(r.status, 503); assert.equal(r.body.error, 'greenroom_app_broken'); assert.ok(r.body.message);
  const c = setup();
  r = await c.call('POST', '/api/connections/youtube/connect', { mac: true });
  assert.equal(r.status, 200); assert.match(r.body.url, /^https:\/\/gr\.example\/api\/connections\/youtube\/connect\?t=/);
  const page = await c.call('GET', '/api/connections/youtube/connect', { query: { t: R.signTicket('t', '1', ENV, T0) } });
  assert.equal(page.status, 302);
  const gone = await a.call('GET', '/api/connections/youtube/connect', { query: { t: R.signTicket('t', '1', ENV, T0) } });
  assert.equal(gone.status, 400);
});

test('token: Mac only, owner only, refreshed from the stored token, no-store data shape', async () => {
  const s = setup(); await s.connect('UC1', greenroomApp());
  assert.equal((await s.call('POST', '/api/connections/youtube/token', { body: { channelId: 'UC1' } })).status, 403);   // a page
  const r = await s.call('POST', '/api/connections/youtube/token', { mac: true, body: { channelId: 'UC1' } });
  assert.equal(r.status, 200); assert.match(r.body.accessToken, /^AT/); assert.equal(r.body.expiresAt, T0 + 3600 * 1000);
  assert.equal(s.st.refreshes, 1);
  await s.call('POST', '/api/connections/youtube/token', { mac: true, body: { channelId: 'UC1' } });
  assert.equal(s.st.refreshes, 1);   // cached
  const other = await s.call('POST', '/api/connections/youtube/token', { mac: true, user: { user_id: 2, email_id: 'b@x.org' }, body: { channelId: 'UC1' } });
  assert.equal(other.status, 404);   // not their connection
  assert.equal((await s.call('POST', '/api/connections/youtube/token', { mac: true, body: { channelId: 'nope' } })).status, 404);
});

test('token: revoked at Google (invalid_grant) deletes the row and answers 410 reconnect', async () => {
  const s = setup(); await s.connect('UC1', greenroomApp(), 'REVOKED-1');
  const r = await s.call('POST', '/api/connections/youtube/token', { mac: true, body: { channelId: 'UC1' } });
  assert.equal(r.status, 410); assert.deepEqual(r.body, { error: 'reconnect' });
  assert.equal((await s.lib.select('ConnectionToken', { user_id: '1' })).length, 0);
});

test('token: 30 a minute per person', async () => {
  const s = setup(); await s.connect('UC1', greenroomApp());
  let last;
  for (let i = 0; i < 31; i++) last = await s.call('POST', '/api/connections/youtube/token', { mac: true, body: { channelId: 'UC1' } });
  assert.equal(last.status, 429);
  s.st.now += 61000;
  assert.equal((await s.call('POST', '/api/connections/youtube/token', { mac: true, body: { channelId: 'UC1' } })).status, 200);
});

test('needsReconnect: saving an own app flags Greenroom-issued channels, keeps the row, and the token route says 410', async () => {
  const s = setup(); await s.connect('UC1', greenroomApp()); await s.saveOwn('own-ok-123456', 'sec');
  const r = await s.call('GET', '/api/connections/youtube/channels');
  assert.equal(r.body.channels[0].needsReconnect, true);
  const t = await s.call('POST', '/api/connections/youtube/token', { mac: true, body: { channelId: 'UC1' } });
  assert.equal(t.status, 410);
  assert.equal((await s.lib.select('ConnectionToken', { user_id: '1' })).length, 1);   // not deleted
});

test('web card words: own app line with the tail, problems in plain words, reconnect flags', () => {
  const W = require('../../short-link/site/app/rules.js');
  const v = W.youtubeView({ configured: true, app: { own: true, clientIdTail: '…ABCDEF' }, problem: 'own_app_broken', channels: [{ id: 'UC1', name: 'A', needsReconnect: true }, { id: 'UC2', name: 'B' }] });
  assert.equal(v.appLine, 'Using your own Google app (…ABCDEF)');
  assert.equal(v.removeIsPrimary, true); assert.equal(v.canRemoveOwn, true);
  assert.match(v.problem, /no longer works/); assert.equal(v.blocked, true);
  assert.deepEqual(v.channels.map((c) => c.reconnect), [true, false]);
  const g = W.youtubeView({ app: { own: false, clientIdTail: '…1' }, problem: null, channels: [] });
  assert.equal(g.appLine, 'Using Greenroom\u2019s Google app'); assert.equal(g.canRemoveOwn, false); assert.equal(g.removeIsPrimary, false); assert.equal(g.problem, ''); assert.equal(g.blocked, false);
});
