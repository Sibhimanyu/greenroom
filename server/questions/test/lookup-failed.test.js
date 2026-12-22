'use strict';
// AS3: a device or session lookup that FAILED is not "signed out": 503 {code: 'unavailable'}, never 401 or signedIn: false, and not remembered.
const test = require('node:test');
const assert = require('node:assert/strict');
const { makeAuth } = require('../appsail/auth');
const { start } = require('./scenarios/harness');
const { fakeLib } = require('./helpers-lib');

const TOKEN = 'ab'.repeat(32);
const sha = (s) => require('node:crypto').createHash('sha256').update(s).digest('hex');

test('a failing device select throws, is not remembered, and the next try signs in', async () => {
  const { lib } = fakeLib();
  await lib.insert('DeviceLink', { user_id: '1', email: 'a@x.org', user_name: 'A', token_hash: sha(TOKEN), name: 'Mac', created: 1, last_seen: 1 });
  let down = true;
  const auth = makeAuth({ libFor: () => ({ ...lib, select: async (...a) => { if (down) throw new Error('ECONNRESET'); return lib.select(...a); } }) });
  const req = () => ({ headers: { authorization: 'Bearer ' + TOKEN } });
  await assert.rejects(auth.userFor(req()), { status: 503, code: 'unavailable' });
  const me = await auth.handle({ method: 'GET', path: '/api/account/me', req: req() });
  assert.equal(me.status, 503); assert.equal(me.body.code, 'unavailable');
  down = false;
  assert.equal((await auth.userFor(req())).userId, '1');
});

test('the session lookup: an outage throws, a 401 from Catalyst is signed out', async () => {
  const outage = (e) => makeAuth({ lookup: async () => { throw e; } }).userFor({});
  await assert.rejects(outage({ statusCode: 502, message: 'bad gateway' }), { code: 'unavailable' });
  await assert.rejects(outage(Object.assign(new Error('socket hang up'), { code: 'api/request_failure' })), { code: 'unavailable' });
  assert.equal(await outage({ statusCode: 401, message: 'Unauthorized' }), null);
});

test('over HTTP: every route that needs the sign-in answers 503 unavailable while the device table cannot be read', async () => {
  const h = await start();
  try {
    const mac = h.mac('ada@x.org');
    assert.equal((await mac.get('/api/account/me')).body.signedIn, true);
    h.advance(2 * 60 * 1000);   // past the minute a device is remembered
    const select = h.store.lib.select;
    h.store.lib.select = async (t, w) => { if (t === 'DeviceLink') throw new Error('ECONNRESET'); return select(t, w); };
    for (const path of ['/api/account/me', '/api/account/devices', '/api/account/changes', '/api/account/connections', '/api/library/sessions', '/api/workdrive/status', '/api/connections/youtube/channels', '/api/schedule/upcoming', '/api/directory/recent']) {
      const r = await mac.get(path);
      assert.equal(r.status, 503, path + ' ' + r.text); assert.equal(r.body.code, 'unavailable', path);
    }
    const post = await mac.post('/api/library/sessions', { key: 'k1', title: 't', started: h.now() });
    assert.equal(post.status, 503); assert.equal(post.body.code, 'unavailable');
    h.store.lib.select = select;
    assert.equal((await mac.get('/api/account/me')).body.signedIn, true);
  } finally { await h.stop(); }
});
