'use strict';
// A room's own link (appsail/rooms-names.js, room-names.js): the name rule, who gets a name, and where it leads.
const test = require('node:test');
const assert = require('node:assert');
const fs = require('node:fs');
const path = require('node:path');
const http = require('node:http');
const { makeFakeDatastore } = require('./fake-datastore');
const { makeTables } = require('../appsail/tables');
const { makeStore } = require('../appsail/store');
const { makeApp } = require('../appsail/server-app');
const { makeAuth } = require('../appsail/auth');
const N = require('../appsail/room-names');
const { cases } = require('./room-names.json');

const IDS = { 'ada@x.org': '1001', 'bo@x.org': '1003' };
const A = 'AAAAAAAA-0000-4000-8000-000000000001', B = 'BBBBBBBB-0000-4000-8000-000000000002';
const CALL = 'https://us02web.zoom.us/j/123?pwd=abc';

test('the name rule, as the shared table has it', () => {
  for (const c of cases) assert.deepStrictEqual([N.typed(c.text), N.nameOf(c.text), N.why(N.nameOf(c.text))], [c.typed, c.name, c.why], JSON.stringify(c.text));
});

test('every folder and page of the site and the old forwarder is reserved', () => {
  for (const site of ['site', 'redirect-site']) {
    for (const d of fs.readdirSync(path.join(__dirname, '../../short-link', site), { withFileTypes: true })) {
      const name = d.isDirectory() ? d.name : d.name.replace(/\.html$/, '');
      if (name.includes('.') || name === 'index' || N.why(name)) continue;
      assert.fail(`"${name}" (${site}) must be in room-names.js RESERVED`);
    }
  }
});

async function service(t, { missing = [], unique } = {}) {
  const fake = makeFakeDatastore({ missing, ...(unique ? { unique } : {}) });
  const store = makeStore(makeTables({ zcql: fake.zcql, ds: fake.ds, warn: () => {} }));
  const h = {};
  let skew = 0;
  const clock = () => Date.now() + skew;
  const lookup = async (req) => { const e = req.headers['x-test-user']; return IDS[e] ? { user_id: IDS[e], email_id: e, first_name: e.split('@')[0] } : null; };
  const auth = makeAuth({ lookup, libFor: (req) => h.app.libFor(req), clock });
  h.app = makeApp({ storeFor: () => store, auth, clock, env: { MAIL_FROM: '', PUBLIC_ORIGIN: 'http://greenroom.test' }, roomsOptions: { holdMs: 30, stepMs: 10 } });
  const server = http.createServer((req, res) => h.app.handler(req, res));
  await new Promise((r) => server.listen(0, '127.0.0.1', r));
  t.after(() => { h.app.stop(); server.closeAllConnections(); server.close(); });
  const base = 'http://127.0.0.1:' + server.address().port;
  const call = async (method, p, { as = '', body, headers = {} } = {}) => {
    const res = await fetch(base + p, { method, headers: { 'content-type': 'application/json', ...(as ? { 'x-test-user': as, 'x-greenroom': '1' } : {}), ...headers }, body: body === undefined ? undefined : JSON.stringify(body) });
    return { status: res.status, body: await res.json().catch(() => ({})) };
  };
  const ok = (r) => { assert.ok(r.status < 300, r.status + ' ' + JSON.stringify(r.body)); return r.body; };
  const take = (name, room = A, as = 'ada@x.org') => call('POST', '/api/rooms/names', { as, body: { name, room, title: 'Book reading' } });
  const check = async (name, room = A, as = 'ada@x.org') => ok(await call('POST', '/api/rooms/names/check', { as, body: { name, room } }));
  const names = async () => ok(await call('GET', '/api/rooms/names', { as: 'ada@x.org' }));
  const drop = (name, as) => call('POST', '/api/rooms/names/remove', { as, body: { name } });
  const go = (name) => call('GET', '/api/go', { headers: { 'x-room-name': name } });
  const join = (name) => call('POST', '/api/go/join', { headers: { 'x-room-name': name } });
  const mac = async (email) => {
    const dc = ok(await call('POST', '/api/account/link', { body: { name: 'A Mac' } })).deviceCode;
    ok(await call('POST', `/api/account/link/${dc}/approve`, { as: email, body: {} }));
    const token = ok(await call('GET', `/api/account/link/${dc}`)).token;
    const headers = { authorization: 'Bearer ' + token, 'x-greenroom-version': '9.0.0' };
    let seq = 0;
    const room = 'opening-aaaaaaaa-0001';
    return {
      here: (o = {}) => call('POST', '/api/rooms/here', { headers, body: { room, seq: ++seq, name: 'Morning reading', since: 1000, recording: 'off', recordingMs: 0, people: 1, saved: A, ...o } }),
      close: () => call('POST', '/api/rooms/here', { headers, body: { room, closed: true } }),
    };
  };
  return { call, ok, take, check, names, drop, go, join, mac, fake, later: (ms) => { skew += ms; } };
}

test('a name is taken once, offered around, and listed for its owner', async (t) => {
  const s = await service(t);
  assert.strictEqual((await s.call('GET', '/api/rooms/names')).status, 401);
  assert.strictEqual((await s.call('GET', '/api/rooms/names', { headers: { 'x-test-user': 'ada@x.org' } })).status, 403);
  assert.deepStrictEqual(await s.names(), { base: 'http://greenroom.test/go/#', names: [] });
  assert.deepStrictEqual(await s.check('Book Reading'), { ok: true, name: 'book-reading', free: true, offers: [] });
  assert.deepStrictEqual(s.ok(await s.take('Book Reading')), { name: 'book-reading', room: A, current: true });
  assert.deepStrictEqual(await s.check('book-reading'), { ok: true, name: 'book-reading', free: true, offers: [] });
  assert.strictEqual((await s.check('book-reading', B)).from, A);
  assert.deepStrictEqual(await s.check('book reading', B, 'bo@x.org'), { ok: true, name: 'book-reading', free: false, why: 'taken', offers: ['bo-book-reading', 'book-reading-bo'] });
  const no = await s.take('book-reading', B, 'bo@x.org');
  assert.deepStrictEqual([no.status, no.body.error, no.body.offers.length], [409, 'taken', 2]);
  assert.ok(!JSON.stringify(no.body).includes('ada'));
  s.ok(await s.take('bo-book-reading', B, 'bo@x.org'));
  assert.deepStrictEqual((await s.check('book-reading', B, 'bo@x.org')).offers, ['book-reading-bo']);
  assert.strictEqual((await s.check('admin')).why, 'reserved');
  assert.strictEqual((await s.take('ab')).body.error, 'short');
  assert.strictEqual((await s.take('x'.repeat(41))).body.error, 'long');
  assert.strictEqual((await s.take('fine-name', 'nope')).status, 400);
  s.later(10);
  s.ok(await s.take('readers'));
  assert.deepStrictEqual((await s.names()).names, [{ name: 'readers', room: A, current: true }, { name: 'book-reading', room: A, current: false }]);
  // Somebody else's remove does nothing; the owner's frees it, at once.
  s.ok(await s.go('readers'));
  s.ok(await s.drop('readers', 'bo@x.org'));
  assert.strictEqual((await s.names()).names.length, 2);
  s.ok(await s.drop('readers', 'ada@x.org'));
  assert.strictEqual((await s.go('readers')).status, 404);
  s.ok(await s.take('readers', B, 'bo@x.org'));
});

test('two asking at once: one gets it, also when the table did not refuse', async (t) => {
  for (const unique of [{ RoomName: ['name'] }, {}]) {
    const s = await service(t, { unique });
    const got = await Promise.all([s.take('maths', A, 'ada@x.org'), s.take('maths', B, 'bo@x.org')]);
    assert.deepStrictEqual(got.map((r) => r.status).sort(), [200, 409], JSON.stringify(got.map((r) => r.body)));
    assert.strictEqual(s.fake.data.RoomName.length, 1);
  }
});

test('five names a room, fifty an account', async (t) => {
  const s = await service(t);
  for (let i = 0; i < 5; i++) s.ok(await s.take('name-' + i));
  const sixth = await s.take('name-5');
  assert.deepStrictEqual([sixth.status, sixth.body.error, sixth.body.limit], [409, 'full', 'room']);
  s.ok(await s.take('name-0'));
  for (let i = 5; i < 50; i++) s.ok(await s.take('name-' + i, `CCCCCCCC-0000-4000-8000-${String(i).padStart(12, '0')}`));
  const more = await s.take('one-more', B);
  assert.deepStrictEqual([more.status, more.body.limit], [409, 'account']);
});

test('the link leads to the call only while people can join', async (t) => {
  const s = await service(t);
  const mac = await s.mac('ada@x.org');
  s.ok(await s.take('book-reading'));
  assert.strictEqual((await s.go('nobody-has-this')).status, 404);
  assert.strictEqual((await s.go('Not A Name')).status, 404);
  assert.deepStrictEqual(s.ok(await s.go('book-reading')), { open: false, title: 'Book reading' });
  assert.strictEqual((await s.join('book-reading')).status, 409);
  s.ok(await mac.here({ join: 'https://evil.example/j/1' }));
  assert.deepStrictEqual(s.ok(await s.go('book-reading')), { open: false, title: 'Morning reading' });
  s.ok(await mac.here({ join: CALL }));
  assert.deepStrictEqual(s.ok(await s.go('book-reading')), { open: true, title: 'Morning reading' });
  assert.deepStrictEqual(s.ok(await s.join('book-reading')), { url: CALL });
  const open = s.ok(await s.call('GET', '/api/rooms/open?light=1', { as: 'ada@x.org' }));
  assert.strictEqual(open.open.length, 1);
  assert.ok(!JSON.stringify(open).includes('zoom.us') && !JSON.stringify(s.fake.data).includes('zoom.us'), 'kept in the live entry only');
  s.ok(await mac.close());
  assert.strictEqual((await s.go('book-reading')).body.open, false);
  assert.strictEqual((await s.join('book-reading')).status, 409);
});

test('a room told for its link alone is not in Open now and cannot be controlled; silence closes it', async (t) => {
  const s = await service(t);
  const mac = await s.mac('ada@x.org');
  s.ok(await s.take('book-reading'));
  s.ok(await mac.here({ join: CALL, linkOnly: true }));
  assert.strictEqual(s.ok(await s.join('book-reading')).url, CALL);
  assert.deepStrictEqual(s.ok(await s.call('GET', '/api/rooms/open?light=1', { as: 'ada@x.org' })).open, []);
  assert.strictEqual((await s.call('POST', '/api/rooms/opening-aaaaaaaa-0001/control', { as: 'ada@x.org', body: {} })).status, 404);
  s.later(41000);
  assert.strictEqual((await s.join('book-reading')).status, 409);
});

test('the limits fit a class behind one address, and end somewhere', async (t) => {
  const s = await service(t);
  s.ok(await s.take('book-reading'));
  let last;
  for (let i = 0; i < 400; i++) last = (await s.go('book-reading')).status;
  assert.strictEqual(last, 200);
  for (let i = 0; i < 201; i++) last = (await s.join('book-reading')).status;
  assert.strictEqual(last, 429);
});

test('without the table every route says 503', async (t) => {
  const s = await service(t, { missing: ['RoomName'] });
  for (const r of [await s.take('book-reading'), await s.call('GET', '/api/rooms/names', { as: 'ada@x.org' }), await s.go('book-reading'), await s.join('book-reading')]) {
    assert.strictEqual(r.status, 503, JSON.stringify(r.body));
    assert.strictEqual(r.body.error, 'not_ready');
  }
});
