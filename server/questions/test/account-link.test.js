'use strict';
// accounts.md A3: the Mac's device link (code, approve on the web, token once), the device token as a way to be signed in, devices and revoke.
const test = require('node:test');
const assert = require('node:assert/strict');
const crypto = require('node:crypto');
const { makeAuth, bearerOf, sha } = require('../appsail/auth');
const { makeLimits } = require('../appsail/limits');
const { fakeLib } = require('./helpers-lib');

const ADA = { user_id: 42, email_id: 'ada@x.org', first_name: 'Ada', last_name: 'L' };
const PAGE = { 'x-greenroom': '1' };

function setup({ user = ADA, missing = [] } = {}) {
  const { lib, backend } = fakeLib({ missing });
  let t = 1_000_000;
  const clock = () => t;
  let n = 0;
  const randomBytes = (len) => Buffer.alloc(len).map((_, i) => (++n * 31 + i * 7) % 256);
  const cookieUsers = new WeakMap();
  // the cookie user of a request: req.cookieUser (a test's stand-in for the Catalyst session)
  const lookup = async (req) => (req.cookieUser === undefined ? user : req.cookieUser);
  const auth = makeAuth({ lookup, libFor: () => lib, clock, randomBytes });
  const limits = makeLimits();
  const call = (method, path, o = {}) => auth.handle({ method, path, req: { headers: o.headers || {}, cookieUser: o.cookieUser }, headers: o.headers || {}, query: o.query || {}, body: o.body || {}, ip: o.ip || '1.1.1.1', limits, now: (t += o.advance === undefined ? 2000 : o.advance) });
  return { auth, call, lib, backend, tick: (ms) => { t += ms; }, now: () => t };
}

async function link(s, name = 'Ada’s MacBook') {
  const made = await s.call('POST', '/api/account/link', { body: { name } });
  assert.equal(made.status, 200);
  return made.body;
}

test('the whole link: start, pending, approve on the web, the Mac gets the token once and is signed in with it', async () => {
  const s = setup();
  const made = await link(s);
  assert.match(made.deviceCode, /^[0-9a-f]{40}$/);
  assert.match(made.userCode, /^[A-Z0-9]{4}-[A-Z0-9]{4}$/);
  assert.equal(made.url, '/app/link?d=' + made.deviceCode);
  assert.equal(made.expiresIn, 600);
  const dc = made.deviceCode;
  const pending = await s.call('GET', '/api/account/link/' + dc);
  assert.deepEqual(pending.body, { state: 'pending', name: 'Ada’s MacBook', userCode: made.userCode, expiresIn: pending.body.expiresIn });
  const ok = await s.call('POST', `/api/account/link/${dc}/approve`, { headers: PAGE });
  assert.equal(ok.status, 200);
  assert.equal(ok.body.ok, true);
  const peek = await s.call('GET', '/api/account/link/' + dc, { query: { peek: '1' } });
  assert.deepEqual(peek.body, { state: 'approved', name: 'Ada’s MacBook' }, 'the page can look without taking the token');
  const got = await s.call('GET', '/api/account/link/' + dc);
  assert.equal(got.body.state, 'approved');
  assert.match(got.body.token, /^[0-9a-f]{64}$/);
  assert.equal((await s.call('GET', '/api/account/link/' + dc)).status, 404, 'the token is handed out once');
  // Only the hash is stored.
  const rows = s.backend.tables.DeviceLink;
  assert.equal(rows.length, 1);
  assert.equal(rows[0].token_hash, sha(got.body.token));
  assert.ok(!JSON.stringify(rows).includes(got.body.token));
  assert.equal(rows[0].user_id, '42'); assert.equal(rows[0].email, 'ada@x.org'); assert.equal(rows[0].name, 'Ada’s MacBook');
  // The token is a way to be signed in, and it wins over any cookie.
  const bearer = { authorization: 'Bearer ' + got.body.token };
  const me = await s.call('GET', '/api/account/me', { headers: bearer, cookieUser: null });
  assert.deepEqual(me.body, { signedIn: true, userId: '42', email: 'ada@x.org', name: 'Ada L', device: { id: rows[0].id, name: 'Ada’s MacBook' } });
  const bad = await s.call('GET', '/api/account/me', { headers: { authorization: 'Bearer ' + 'a'.repeat(64) } });
  assert.deepEqual(bad.body, { signedIn: false }, 'an unknown token is signed out even when a cookie is present');
  assert.deepEqual((await s.call('GET', '/api/account/me', { headers: { authorization: 'Bearer nonsense' } })).body, { signedIn: false });
});

test('approving needs the page header and a web sign-in; a device token cannot approve', async () => {
  const s = setup();
  const { deviceCode: dc } = await link(s);
  assert.equal((await s.call('POST', `/api/account/link/${dc}/approve`)).status, 403, 'no header: another site could send this');
  assert.equal((await s.call('POST', `/api/account/link/${dc}/approve`, { headers: PAGE, cookieUser: null })).status, 401);
  assert.equal((await s.call('POST', `/api/account/link/${'0'.repeat(40)}/approve`, { headers: PAGE })).status, 404);
  assert.equal((await s.call('POST', `/api/account/link/nope/approve`, { headers: PAGE })).status, 404);
  assert.equal((await s.call('GET', `/api/account/link/${dc}`)).body.state, 'pending');
  assert.equal(s.backend.tables.DeviceLink, undefined, 'nothing was made');
});

test('a link expires after ten minutes and polling is limited', async () => {
  const s = setup();
  const { deviceCode: dc } = await link(s);
  assert.equal((await s.call('GET', '/api/account/link/' + dc, { advance: 9 * 60 * 1000 })).status, 200);
  assert.equal((await s.call('GET', '/api/account/link/' + dc, { advance: 2 * 60 * 1000 })).status, 404);
  assert.equal((await s.call('POST', `/api/account/link/${dc}/approve`, { headers: PAGE })).status, 404);
  const { deviceCode: d2 } = await link(s);
  await s.call('GET', '/api/account/link/' + d2, { advance: 0 });
  const quick = await s.call('GET', '/api/account/link/' + d2, { advance: 100 });
  assert.equal(quick.status, 429, 'twice within a second');
  assert.equal((await s.call('GET', '/api/account/link/' + d2, { advance: 1500 })).status, 200);
  // Per IP: 10 new links a minute.
  const s2 = setup();
  let last;
  for (let i = 0; i < 11; i++) last = await s2.call('POST', '/api/account/link', { advance: 100 });
  assert.equal(last.status, 429);
});

test('devices: the list, revoke by id, sign out of this one; nobody touches another account’s device', async () => {
  const s = setup();
  const tokens = [];
  for (const name of ['Mac one', 'Mac two']) {
    const { deviceCode } = await link(s, name);
    await s.call('POST', `/api/account/link/${deviceCode}/approve`, { headers: PAGE });
    tokens.push((await s.call('GET', '/api/account/link/' + deviceCode)).body.token);
  }
  const bearer = (i) => ({ authorization: 'Bearer ' + tokens[i] });
  const list = await s.call('GET', '/api/account/devices', { headers: bearer(1) });
  assert.deepEqual(list.body.devices.map((d) => [d.name, d.current]), [['Mac two', true], ['Mac one', false]]);
  assert.equal((await s.call('GET', '/api/account/devices', { cookieUser: null })).status, 401);
  // Someone else cannot remove it.
  const other = setup({ user: { user_id: 7, email_id: 'bo@x.org' } });
  other.backend.tables.DeviceLink = s.backend.tables.DeviceLink;
  assert.equal((await other.call('POST', `/api/account/devices/${list.body.devices[0].id}/revoke`, { headers: PAGE })).status, 404);
  // From the web: needs the header.
  const id1 = list.body.devices[1].id;
  assert.equal((await s.call('POST', `/api/account/devices/${id1}/revoke`)).status, 403);
  assert.equal((await s.call('POST', `/api/account/devices/${id1}/revoke`, { headers: PAGE })).status, 200);
  assert.equal((await s.call('GET', '/api/account/me', { headers: bearer(0) })).body.signedIn, false, 'revoked: gone at once, even from the one-minute memory');
  // The Mac signs itself out.
  assert.equal((await s.call('POST', '/api/account/devices/current/revoke', { headers: bearer(1) })).status, 200);
  assert.equal(s.backend.tables.DeviceLink.length, 0);
  assert.equal((await s.call('GET', '/api/account/me', { headers: bearer(1) })).body.signedIn, false);
});

test('a token read keeps last_seen fresh but only writes now and then', async () => {
  const s = setup();
  const { deviceCode } = await link(s);
  await s.call('POST', `/api/account/link/${deviceCode}/approve`, { headers: PAGE });
  const token = (await s.call('GET', '/api/account/link/' + deviceCode)).body.token;
  const h = { authorization: 'Bearer ' + token };
  const first = s.backend.tables.DeviceLink[0].last_seen;
  await s.call('GET', '/api/account/me', { headers: h });
  assert.equal(s.backend.tables.DeviceLink[0].last_seen, first, 'seen a moment ago: no write');
  s.tick(11 * 60 * 1000);
  await s.call('GET', '/api/account/me', { headers: h });
  await new Promise((r) => setImmediate(r));
  assert.ok(s.backend.tables.DeviceLink[0].last_seen > first);
});

test('before the DeviceLink table exists the link still works, in memory, and says so', async () => {
  const s = setup({ missing: ['DeviceLink'] });
  const { deviceCode } = await link(s);
  const ok = await s.call('POST', `/api/account/link/${deviceCode}/approve`, { headers: PAGE });
  assert.equal(ok.body.stored, 'memory');
  const token = (await s.call('GET', '/api/account/link/' + deviceCode)).body.token;
  assert.equal((await s.call('GET', '/api/account/me', { headers: { authorization: 'Bearer ' + token } })).body.signedIn, true);
});

test('twenty devices at most; the bearer header is read strictly', async () => {
  const s = setup();
  for (let i = 0; i < 20; i++) await s.backend.insert('DeviceLink', { user_id: '42', token_hash: 'h' + i, name: 'd', created: i, last_seen: i });
  const { deviceCode } = await link(s);
  assert.equal((await s.call('POST', `/api/account/link/${deviceCode}/approve`, { headers: PAGE })).status, 409);
  assert.equal(bearerOf({ authorization: 'Bearer abc' }), 'abc');
  assert.equal(bearerOf({ authorization: 'Basic abc' }), null);
  assert.equal(bearerOf({}), null);
  assert.equal(bearerOf({ authorization: 'Bearer a b' }), null);
});

test('the device name is cleaned', async () => {
  const s = setup();
  const made = await s.call('POST', '/api/account/link', { body: { name: '  Ada\u0000 \n  Mac  ' + 'x'.repeat(100) } });
  const info = await s.call('GET', '/api/account/link/' + made.body.deviceCode);
  assert.ok(info.body.name.startsWith('Ada Mac'));
  assert.ok(info.body.name.length <= 60);
  const none = await s.call('POST', '/api/account/link', { body: {} });
  assert.equal((await s.call('GET', '/api/account/link/' + none.body.deviceCode)).body.name, 'A Mac');
});
