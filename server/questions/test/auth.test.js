'use strict';
const test = require('node:test');
const assert = require('node:assert/strict');
const { makeAuth, normalizeUser } = require('../appsail/auth');

test('normalizeUser: Catalyst snake_case and camelCase, name from first and last, else the email', () => {
  assert.deepEqual(normalizeUser({ user_id: 123, email_id: 'ada@x.org', first_name: 'Ada', last_name: 'Lovelace' }), { userId: '123', email: 'ada@x.org', name: 'Ada Lovelace' });
  assert.deepEqual(normalizeUser({ userId: '9', emailId: 'bo@x.org', firstName: 'Bo' }), { userId: '9', email: 'bo@x.org', name: 'Bo' });
  assert.equal(normalizeUser({ user_id: 5, email_id: 'zed@x.org' }).name, 'zed');
  assert.equal(normalizeUser({ user_id: 5, email_id: 'a@x.org', first_name: 'A\u0000B' }).name, 'AB', 'control characters are dropped');
  for (const bad of [null, undefined, 0, 'x', {}, { email_id: 'a@x.org' }, { user_id: '' }, { user_id: null }]) assert.equal(normalizeUser(bad), null);
});

test('userFor: the lookup sees the request; null, a throw and a user without an id are all signed out', async () => {
  const seen = [];
  const auth = makeAuth({ lookup: async (req) => { seen.push(req); return { user_id: 1, email_id: 'a@x.org', first_name: 'A' }; } });
  const req = { headers: {} };
  assert.deepEqual(await auth.userFor(req), { userId: '1', email: 'a@x.org', name: 'A' });
  await auth.userFor(req);
  assert.equal(seen.length, 1, 'one lookup per request');
  assert.equal(seen[0], req);
  assert.equal(await makeAuth({ lookup: async () => null }).userFor({}), null);
  assert.equal(await makeAuth({ lookup: async () => { throw new Error('401'); } }).userFor({}), null);
  assert.equal(await makeAuth({ lookup: () => { throw new Error('sync'); } }).userFor({}), null);
  assert.equal(await makeAuth({ lookup: async () => ({ email_id: 'a@x.org' }) }).userFor({}), null);
  assert.equal(await makeAuth({ lookup: async () => ({ user_id: 1 }) }).userFor(null), null);
});

test('GET /api/account/me: signed out and signed in; the lookup alone decides (headers and query that claim an id are ignored)', async () => {
  const out = makeAuth({ lookup: async () => null });
  assert.deepEqual((await out.handle({ method: 'GET', path: '/api/account/me', req: { headers: { 'x-user-id': '7' }, url: '/?userId=7' } })).body, { signedIn: false });
  const inn = makeAuth({ lookup: async () => ({ user_id: 42, email_id: 'ada@x.org', first_name: 'Ada', last_name: 'L' }) });
  const r = await inn.handle({ method: 'GET', path: '/api/account/me', req: {} });
  assert.equal(r.status, 200);
  assert.deepEqual(r.body, { signedIn: true, userId: '42', email: 'ada@x.org', name: 'Ada L' });
  assert.equal((await inn.handle({ method: 'POST', path: '/api/account/me', req: {} })).status, 405);
  assert.equal(await inn.handle({ method: 'GET', path: '/api/account/other', req: {} }), null);
});

test('the default lookup with no Catalyst session answers signed out, never an error', async () => {
  let ok = true;
  try { require.resolve('zcatalyst-sdk-node'); } catch (_) { ok = false; }
  if (!ok) return;   // the SDK is only installed in appsail/node_modules after npm ci
  const auth = makeAuth();
  assert.deepEqual((await auth.handle({ method: 'GET', path: '/api/account/me', req: { headers: {}, url: '/api/account/me' } })).body, { signedIn: false });
});

// ---- the device link across instances (resilient-cloud row 26)
test('device link: start on instance A, approve on B, poll on C, one shared cache', async () => {
  const { makeMemoryCache } = require('../appsail/live-cache');
  let now = 5_000_000;
  const clock = () => now;
  const liveCache = makeMemoryCache({ clock });
  const rows = [];
  const lib = { select: async (t, w) => rows.filter((r) => Object.keys(w || {}).every((k) => String(r[k]) === String(w[k]))), insert: async (t, r) => { const row = { id: String(rows.length + 1), ...r }; rows.push(row); return row; }, update: async () => {}, remove: async () => {} };
  const mk = () => makeAuth({ lookup: async () => ({ user_id: 7, email_id: 'a@x.org', first_name: 'A' }), libFor: () => lib, clock, liveCache });
  const A = mk(), B = mk(), C = mk();
  const started = await A.handle({ method: 'POST', path: '/api/account/link', req: {}, body: { name: 'Studio Mac' }, now });
  assert.equal(started.status, 200);
  const dc = started.body.deviceCode;
  assert.ok(await liveCache.get('dl:' + dc));
  assert.equal(await liveCache.get('du:' + started.body.userCode), dc);
  const p1 = await C.handle({ method: 'GET', path: '/api/account/link/' + dc, req: {}, now });
  assert.deepEqual([p1.body.state, p1.body.name, p1.body.userCode], ['pending', 'Studio Mac', started.body.userCode]);
  const ok = await B.handle({ method: 'POST', path: '/api/account/link/' + dc + '/approve', req: {}, headers: { 'x-greenroom': '1' }, now });
  assert.equal(ok.status, 200);
  now += 3000;
  const got = await C.handle({ method: 'GET', path: '/api/account/link/' + dc, req: {}, now });
  assert.equal(got.body.state, 'approved');
  assert.match(got.body.token, /^[0-9a-f]{64}$/);
  assert.equal(await liveCache.get('dl:' + dc), null, 'the token is gone once handed out');
  assert.equal(await liveCache.get('du:' + started.body.userCode), null);
  now += 3000;
  assert.equal((await A.handle({ method: 'GET', path: '/api/account/link/' + dc, req: {}, now })).status, 404);
  // the token works on any instance
  assert.equal((await A.userFor({ headers: { authorization: 'Bearer ' + got.body.token } })).userId, '7');
});

test('device link: expires inside the value even when the cache still holds it', async () => {
  const { makeMemoryCache } = require('../appsail/live-cache');
  let now = 5_000_000;
  const liveCache = makeMemoryCache({ clock: () => now });
  const a = makeAuth({ lookup: async () => null, clock: () => now, liveCache });
  const s = await a.handle({ method: 'POST', path: '/api/account/link', req: {}, now });
  now += 11 * 60 * 1000;
  const r = await makeAuth({ lookup: async () => null, clock: () => now, liveCache }).handle({ method: 'GET', path: '/api/account/link/' + s.body.deviceCode, req: {}, now });
  assert.equal(r.status, 404);
  assert.equal(r.body.state, 'expired');
});
