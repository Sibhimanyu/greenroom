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
