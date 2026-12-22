'use strict';
// Connections routes: the list, WorkDrive's state in it, own-app credentials (write, merge, remove), who may read secrets (the Mac only).
const test = require('node:test');
const assert = require('node:assert/strict');
const { makeAuth, sha } = require('../appsail/auth');
const { makeConnections } = require('../appsail/connections');
const { fakeLib } = require('./helpers-lib');

const ENV = { CONNECTIONS_KEY: Buffer.alloc(32, 9).toString('base64'), ZOHO_CLIENT_ID: 'i', ZOHO_CLIENT_SECRET: 's' };
const ADA = { user_id: 1, email_id: 'ada@x.org', first_name: 'Ada' };
const BOB = { user_id: 2, email_id: 'bob@x.org', first_name: 'Bob' };
const PAGE = { 'x-greenroom': '1' };
const TOKEN = 'a'.repeat(64), BOB_TOKEN = 'b'.repeat(64);

async function setup(env = ENV) {
  const { lib, backend } = fakeLib();
  const auth = makeAuth({ lookup: async (req) => req.user || null, libFor: () => lib });
  await lib.insert('DeviceLink', { user_id: '1', email: 'ada@x.org', user_name: 'Ada', token_hash: sha(TOKEN), name: 'Ada Mac', created: 1, last_seen: Date.now() });
  await lib.insert('DeviceLink', { user_id: '2', email: 'bob@x.org', user_name: 'Bob', token_hash: sha(BOB_TOKEN), name: 'Bob Mac', created: 1, last_seen: Date.now() });
  const state = { now: 1_700_000_000_000 };
  const c = makeConnections({ auth, libFor: () => lib, env, clock: () => state.now });
  const web = (user, method, path, body, headers = {}) => c.handle({ method, path, req: { user, headers }, headers, body: body || {} });
  const mac = (token, method, path, body) => { const headers = { authorization: 'Bearer ' + token }; return c.handle({ method, path, req: { headers }, headers, body: body || {} }); };
  return { web, mac, lib, backend, state };
}
const P = '/api/account/connections';

test('signed out is 401 everywhere', async () => {
  const s = await setup();
  for (const [m, p] of [['GET', P], ['GET', P + '/own-app'], ['PUT', P + '/zoom/own-app'], ['DELETE', P + '/zoom/own-app']]) assert.equal((await s.web(null, m, p, {}, PAGE)).status, 401);
  assert.equal((await s.mac('c'.repeat(64), 'GET', P)).status, 401);
});

test('list: three services, workdrive state, zoom and youtube coming soon', async () => {
  const s = await setup();
  let r = await s.web(ADA, 'GET', P);
  assert.equal(r.status, 200); assert.equal(r.body.vaultReady, true);
  assert.deepEqual(r.body.services.map((x) => x.id), ['zoom', 'youtube', 'workdrive']);
  const wd = () => r.body.services[2];
  assert.equal(wd().connected, false); assert.equal(wd().comingSoon, false);
  assert.equal(r.body.services[0].comingSoon, true); assert.equal(r.body.services[0].ownApp.set, false);
  await s.lib.insert('WorkDriveLink', { user_id: '1', dc: 'in', refresh_token: 'RT-SECRET-BLOB', created: 5, updated: 5 });
  r = await s.web(ADA, 'GET', P);
  assert.equal(wd().connected, true); assert.equal(wd().since, 5); assert.match(wd().label, /IN/);
  assert.ok(!JSON.stringify(r.body).includes('RT-SECRET'));
  assert.equal(wd().mail, false);
  await s.lib.update('WorkDriveLink', (await s.lib.select('WorkDriveLink', {}))[0].id, { scopes: 'WorkDrive.files.ALL,ZohoMail.accounts.READ,ZohoMail.messages.CREATE' });
  r = await s.web(ADA, 'GET', P);
  assert.equal(wd().mail, true);
  r = await s.web(BOB, 'GET', P);
  assert.equal(r.body.services[2].connected, false);
});

test('write from a page: needs the header; secrets are write-only in every answer', async () => {
  const s = await setup();
  const body = { fields: { clientId: 'gid', clientSecret: 'GSECRET' } };
  assert.equal((await s.web(ADA, 'PUT', P + '/youtube/own-app', body)).status, 403);
  const w = await s.web(ADA, 'PUT', P + '/youtube/own-app', body, PAGE);
  assert.equal(w.status, 200);
  assert.equal(w.body.ownApp.fields.clientId.value, 'gid');
  assert.deepEqual(w.body.ownApp.fields.clientSecret, { secret: true, set: true });
  const l = await s.web(ADA, 'GET', P);
  assert.equal(l.body.services[1].ownApp.set, true);
  assert.ok(!JSON.stringify(w.body).includes('GSECRET') && !JSON.stringify(l.body).includes('GSECRET'));
  assert.ok(!JSON.stringify(s.backend.tables).includes('GSECRET'), 'stored encrypted');
  assert.ok(!JSON.stringify(s.backend.tables).includes('gid'), 'even the id is inside the blob');
});

test('a page (cookie) can never read the secrets; the Mac can, and only its own', async () => {
  const s = await setup();
  await s.web(ADA, 'PUT', P + '/zoom/own-app', { fields: { sdkClientId: 'sid', sdkClientSecret: 'ZSECRET', s2sAccountId: 'acc' } }, PAGE);
  await s.web(BOB, 'PUT', P + '/zoom/own-app', { fields: { sdkClientId: 'bobs' } }, PAGE);
  const denied = await s.web(ADA, 'GET', P + '/own-app', null, PAGE);
  assert.equal(denied.status, 403); assert.equal(denied.body.code, 'mac_only');
  assert.ok(!JSON.stringify(denied.body).includes('ZSECRET'));
  // a forged "device" in the page's request cannot help: only the bearer token's row counts
  const forged = await s.web({ ...ADA, deviceId: '1' }, 'GET', P + '/own-app', null, PAGE);
  assert.equal(forged.status, 403);
  const m = await s.mac(TOKEN, 'GET', P + '/own-app');
  assert.equal(m.status, 200);
  assert.equal(m.body.ownApps.zoom.fields.sdkClientSecret, 'ZSECRET');
  assert.equal(m.body.ownApps.zoom.fields.sdkClientId, 'sid');
  assert.equal(m.body.ownApps.zoom.fields.s2sClientId, '');
  assert.deepEqual(m.body.ownApps.youtube.fields, { clientId: '', clientSecret: '' });
  assert.equal((await s.mac(BOB_TOKEN, 'GET', P + '/own-app')).body.ownApps.zoom.fields.sdkClientId, 'bobs');
  assert.ok(!JSON.stringify((await s.mac(BOB_TOKEN, 'GET', P + '/own-app')).body).includes('ZSECRET'));
});

test('the Mac writes with its token (no header needed); empty clears one field; the last clear leaves a tombstone', async () => {
  const s = await setup();
  let r = await s.mac(TOKEN, 'POST', P + '/youtube/own-app', { fields: { clientId: 'a', clientSecret: 'b' } });
  assert.equal(r.status, 200);
  r = await s.mac(TOKEN, 'PUT', P + '/youtube/own-app', { fields: { clientSecret: '' } });
  assert.deepEqual(r.body.ownApp.fields.clientSecret, { secret: true, set: false });
  assert.equal(r.body.ownApp.fields.clientId.value, 'a');
  r = await s.mac(TOKEN, 'PUT', P + '/youtube/own-app', { fields: { clientId: '' } });
  assert.equal(r.body.ownApp.set, false);
  assert.equal((s.backend.tables.ConnectionVault || []).length, 1);
  assert.equal((await s.mac(TOKEN, 'GET', P + '/own-app')).body.ownApps.youtube.removed, true);
});

test('remove leaves a tombstone: GET own-app says removed with the time; a later save clears it; a no-op clear makes none', async () => {
  const s = await setup();
  assert.equal((await s.mac(TOKEN, 'PUT', P + '/zoom/own-app', { fields: { sdkClientId: '' } })).status, 200);
  assert.equal((s.backend.tables.ConnectionVault || []).length, 0);
  await s.mac(TOKEN, 'PUT', P + '/youtube/own-app', { fields: { clientId: 'a' } });
  s.state.now += 5;
  assert.equal((await s.web(ADA, 'POST', P + '/youtube/own-app/remove', {}, PAGE)).status, 200);
  const p = await s.mac(TOKEN, 'GET', P + '/own-app');
  assert.deepEqual([p.body.ownApps.youtube.removed, p.body.ownApps.youtube.at], [true, s.state.now]);
  assert.deepEqual(p.body.ownApps.youtube.fields, { clientId: '', clientSecret: '' });
  assert.equal(p.body.ownApps.zoom.removed, undefined);
  const l = await s.web(ADA, 'GET', P, null);
  assert.equal(l.body.services[1].ownApp.set, false); assert.equal(l.body.services[1].ownApp.broken, false);
  await s.mac(TOKEN, 'DELETE', P + '/youtube/own-app');
  assert.equal((s.backend.tables.ConnectionVault || []).length, 1);
  await s.mac(TOKEN, 'PUT', P + '/youtube/own-app', { fields: { clientId: 'again' } });
  const q = await s.mac(TOKEN, 'GET', P + '/own-app');
  assert.equal(q.body.ownApps.youtube.removed, undefined); assert.equal(q.body.ownApps.youtube.fields.clientId, 'again');
});

test('a write merges: sending one field keeps the others', async () => {
  const s = await setup();
  await s.mac(TOKEN, 'PUT', P + '/zoom/own-app', { fields: { s2sAccountId: 'a', s2sClientId: 'b', s2sClientSecret: 'c' } });
  await s.mac(TOKEN, 'PUT', P + '/zoom/own-app', { fields: { s2sClientId: 'b2' } });
  const m = await s.mac(TOKEN, 'GET', P + '/own-app');
  assert.deepEqual([m.body.ownApps.zoom.fields.s2sAccountId, m.body.ownApps.zoom.fields.s2sClientId, m.body.ownApps.zoom.fields.s2sClientSecret], ['a', 'b2', 'c']);
  assert.equal(s.backend.tables.ConnectionVault.length, 1);
});

test('remove: DELETE and the POST alias; from a page needs the header; never touches another account', async () => {
  const s = await setup();
  await s.mac(TOKEN, 'PUT', P + '/youtube/own-app', { fields: { clientId: 'a' } });
  await s.mac(BOB_TOKEN, 'PUT', P + '/youtube/own-app', { fields: { clientId: 'bob' } });
  assert.equal((await s.web(ADA, 'DELETE', P + '/youtube/own-app')).status, 403);
  assert.equal((await s.web(ADA, 'DELETE', P + '/youtube/own-app', null, PAGE)).status, 200);
  assert.equal((await s.mac(TOKEN, 'GET', P + '/own-app')).body.ownApps.youtube.fields.clientId, '');
  assert.equal((await s.mac(BOB_TOKEN, 'GET', P + '/own-app')).body.ownApps.youtube.fields.clientId, 'bob');
  assert.equal((await s.mac(BOB_TOKEN, 'POST', P + '/youtube/own-app/remove')).status, 200);
  assert.equal((s.backend.tables.ConnectionVault || []).length, 2);
});

test('remove leaves a tombstone: GET own-app says removed with the time; a later save clears it; a no-op clear makes none', async () => {
  const s = await setup();
  assert.equal((await s.mac(TOKEN, 'PUT', P + '/zoom/own-app', { fields: { sdkClientId: '' } })).status, 200);
  assert.equal((s.backend.tables.ConnectionVault || []).length, 0);
  await s.mac(TOKEN, 'PUT', P + '/youtube/own-app', { fields: { clientId: 'a' } });
  s.state.now += 5;
  assert.equal((await s.web(ADA, 'POST', P + '/youtube/own-app/remove', {}, PAGE)).status, 200);
  const p = await s.mac(TOKEN, 'GET', P + '/own-app');
  assert.deepEqual([p.body.ownApps.youtube.removed, p.body.ownApps.youtube.at], [true, s.state.now]);
  assert.deepEqual(p.body.ownApps.youtube.fields, { clientId: '', clientSecret: '' });
  assert.equal(p.body.ownApps.zoom.removed, undefined);
  const l = await s.web(ADA, 'GET', P, null);
  assert.equal(l.body.services[1].ownApp.set, false); assert.equal(l.body.services[1].ownApp.broken, false);
  await s.mac(TOKEN, 'DELETE', P + '/youtube/own-app');
  assert.equal((s.backend.tables.ConnectionVault || []).length, 1);
  await s.mac(TOKEN, 'PUT', P + '/youtube/own-app', { fields: { clientId: 'again' } });
  const q = await s.mac(TOKEN, 'GET', P + '/own-app');
  assert.equal(q.body.ownApps.youtube.removed, undefined); assert.equal(q.body.ownApps.youtube.fields.clientId, 'again');
});

test('bad input and unknown routes', async () => {
  const s = await setup();
  assert.equal((await s.mac(TOKEN, 'PUT', P + '/workdrive/own-app', { fields: { a: 'b' } })).status, 404);
  assert.equal((await s.mac(TOKEN, 'PUT', P + '/mail/own-app', { fields: { a: 'b' } })).status, 404);
  assert.equal((await s.mac(TOKEN, 'PUT', P + '/zoom/own-app', { fields: { bogus: 'b' } })).status, 400);
  assert.equal((await s.mac(TOKEN, 'PUT', P + '/zoom/own-app', {})).status, 400);
  assert.equal((await s.mac(TOKEN, 'GET', P + '/zoom/own-app')).status, 405);
  assert.equal((await s.mac(TOKEN, 'POST', P)).status, 405);
  assert.equal((await s.mac(TOKEN, 'GET', P + '/nothing')).status, 404);
  assert.equal(await s.mac(TOKEN, 'GET', '/api/account/me'), null);
});

test('no CONNECTIONS_KEY: the list works, writes say not configured', async () => {
  const s = await setup({});
  assert.equal((await s.web(ADA, 'GET', P)).body.vaultReady, false);
  const r = await s.mac(TOKEN, 'PUT', P + '/youtube/own-app', { fields: { clientId: 'a' } });
  assert.equal(r.status, 503); assert.equal(r.body.code, 'not_configured');
});

test('a row that cannot be read (key changed) shows as broken and a write replaces it', async () => {
  const s = await setup();
  await s.mac(TOKEN, 'PUT', P + '/youtube/own-app', { fields: { clientId: 'a' } });
  s.backend.tables.ConnectionVault[0].creds = 'v1.x.y.z';
  const l = await s.web(ADA, 'GET', P);
  assert.equal(l.body.services[1].ownApp.broken, true); assert.equal(l.body.services[1].ownApp.set, false);
  const m = await s.mac(TOKEN, 'GET', P + '/own-app');
  assert.equal(m.body.ownApps.youtube.broken, true);
  await s.mac(TOKEN, 'PUT', P + '/youtube/own-app', { fields: { clientId: 'z' } });
  assert.equal((await s.mac(TOKEN, 'GET', P + '/own-app')).body.ownApps.youtube.fields.clientId, 'z');
  assert.equal(s.backend.tables.ConnectionVault.length, 1);
});

test('last use is stamped when the Mac pulls', async () => {
  const s = await setup();
  await s.mac(TOKEN, 'PUT', P + '/youtube/own-app', { fields: { clientId: 'a' } });
  s.state.now += 5000;
  await s.mac(TOKEN, 'GET', P + '/own-app');
  await new Promise((r) => setImmediate(r));
  assert.equal((await s.web(ADA, 'GET', P)).body.services[1].ownApp.lastUsed, s.state.now);
});

// CM1 to CM3: the Mac says whether Zoom is signed in on it and whether its own Zoom app keys work.
test('CM1 zoom presence: device token only; the web list shows what the Mac said', async () => {
  const s = await setup();
  const body = { connected: true, name: 'Ada Lovelace', at: s.state.now - 60000 };
  assert.equal((await s.web(ADA, 'POST', P + '/zoom/presence', body, PAGE)).status, 403, 'a page is not a Mac');
  assert.equal((await s.mac('c'.repeat(64), 'POST', P + '/zoom/presence', body)).status, 401);
  assert.equal((await s.web(ADA, 'GET', P)).body.services[0].mac, null);
  assert.equal((await s.mac(TOKEN, 'POST', P + '/zoom/presence', body)).status, 200);
  let z = (await s.web(ADA, 'GET', P)).body.services[0];
  assert.deepEqual(z.mac, { connected: true, name: 'Ada Lovelace', at: s.state.now - 60000 });
  assert.equal(z.problem, null);
  assert.equal((await s.web(BOB, 'GET', P)).body.services[0].mac, null, 'not another account\'s');
  await s.mac(TOKEN, 'POST', P + '/zoom/presence', { connected: false, at: s.state.now });
  z = (await s.web(ADA, 'GET', P)).body.services[0];
  assert.deepEqual(z.mac, { connected: false, name: '', at: s.state.now });
  assert.equal(s.backend.tables.ConnectionVault.filter((r) => r.service === 'zoom-mac').length, 1, 'one row, updated in place');
  assert.ok(!JSON.stringify(s.backend.tables.ConnectionVault).includes('secret'));
});

test('CM1 a future time is cut to now; a long name is cut; junk is not connected', async () => {
  const s = await setup();
  await s.mac(TOKEN, 'POST', P + '/zoom/presence', { connected: true, name: 'x'.repeat(300), at: s.state.now + 1e9 });
  const z = (await s.web(ADA, 'GET', P)).body.services[0];
  assert.equal(z.mac.at, s.state.now); assert.equal(z.mac.name.length, 80);
  await s.mac(TOKEN, 'POST', P + '/zoom/presence', 'nonsense');
  assert.equal((await s.web(ADA, 'GET', P)).body.services[0].mac.connected, false);
});

test('CM2 own_app_broken for zoom shows only while the own app is saved; Remove clears it; new keys clear it', async () => {
  const s = await setup();
  await s.mac(TOKEN, 'POST', P + '/zoom/presence', { connected: false, ownAppBroken: true, at: s.state.now });
  assert.equal((await s.web(ADA, 'GET', P)).body.services[0].problem, null, 'nothing saved: nothing to blame');
  await s.web(ADA, 'POST', P + '/zoom/own-app', { fields: { sdkClientId: 'a', sdkClientSecret: 'b' } }, PAGE);
  // Saving new keys clears an earlier verdict on the old ones.
  assert.equal((await s.web(ADA, 'GET', P)).body.services[0].problem, null);
  await s.mac(TOKEN, 'POST', P + '/zoom/presence', { connected: false, ownAppBroken: true, at: s.state.now });
  assert.equal((await s.web(ADA, 'GET', P)).body.services[0].problem, 'own_app_broken');
  assert.equal((await s.web(ADA, 'POST', P + '/zoom/own-app/remove', {}, PAGE)).status, 200);
  const z = (await s.web(ADA, 'GET', P)).body.services[0];
  assert.equal(z.problem, null); assert.equal(z.ownApp.removed, true);
});
