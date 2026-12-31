'use strict';
// Rooms on the web (appsail/rooms-cards.js): cards, their deletion and the share link, a made-up Mac and browser against the real service.
const test = require('node:test');
const assert = require('node:assert');
const http = require('node:http');
const { makeFakeDatastore } = require('./fake-datastore');
const { makeTables } = require('../appsail/tables');
const { makeStore } = require('../appsail/store');
const { makeApp } = require('../appsail/server-app');
const { makeAuth } = require('../appsail/auth');
const { SCHEMA } = require('../appsail/schema');

const IDS = { 'ada@x.org': '1001', 'bo@x.org': '1003' };
const A = 'AAAAAAAA-0000-4000-8000-000000000001', B = 'BBBBBBBB-0000-4000-8000-000000000002';
const DAY = 86400000;

async function service(t, { missing = [], env = {} } = {}) {
  const fake = makeFakeDatastore({ missing });
  const store = makeStore(makeTables({ zcql: fake.zcql, ds: fake.ds, warn: () => {} }));
  const h = {};
  let skew = 0;
  const clock = () => Date.now() + skew;
  const lookup = async (req) => { const e = req.headers['x-test-user']; return IDS[e] ? { user_id: IDS[e], email_id: e, first_name: e.split('@')[0] } : null; };
  const auth = makeAuth({ lookup, libFor: (req) => h.app.libFor(req), clock });
  h.app = makeApp({ storeFor: () => store, auth, clock, env: { MAIL_FROM: '', PUBLIC_ORIGIN: 'http://greenroom.test', ...env } });
  const server = http.createServer((req, res) => h.app.handler(req, res));
  await new Promise((r) => server.listen(0, '127.0.0.1', r));
  t.after(() => { h.app.stop(); server.closeAllConnections(); server.close(); });
  const base = 'http://127.0.0.1:' + server.address().port;
  const call = async (method, p, { as = '', body, headers = {}, raw } = {}) => {
    const res = await fetch(base + p, { method, headers: { 'content-type': 'application/json', ...(as ? { 'x-test-user': as, 'x-greenroom': '1' } : {}), ...headers }, body: raw !== undefined ? raw : body === undefined ? undefined : JSON.stringify(body) });
    return { status: res.status, body: await res.json().catch(() => ({})), headers: res.headers };
  };
  const ok = (r) => { assert.ok(r.status < 300, r.status + ' ' + JSON.stringify(r.body)); return r.body; };
  const mac = async (email) => {
    const dc = ok(await call('POST', '/api/account/link', { body: { name: 'A Mac' } })).deviceCode;
    ok(await call('POST', `/api/account/link/${dc}/approve`, { as: email, body: {} }));
    const token = ok(await call('GET', `/api/account/link/${dc}`)).token;
    return { headers: { authorization: 'Bearer ' + token, 'x-greenroom-version': '9.0.0' } };
  };
  const web = (as = 'ada@x.org') => ({ as });
  const post = (who, p, body) => call('POST', p, { ...who, body });
  const list = async (who = web()) => ok(await call('GET', '/api/rooms/cards', who));
  const save = (who, room, o = {}) => post(who, '/api/rooms/cards', { room, base: 0, set: {}, name: 'Design weekly', ...o });
  const share = async (who, room, on = true) => post(who, '/api/rooms/share', { room, on });
  const tokenOf = async (who, room) => ok(await share(who, room)).link.split('#')[1];
  return { call, ok, mac, web, post, list, save, share, tokenOf, fake, app: h.app, later: (ms) => { skew += ms; } };
}

test('only the signed-in owner, on our page or a linked Mac', async (t) => {
  const s = await service(t);
  assert.strictEqual((await s.call('GET', '/api/rooms/cards')).status, 401);
  assert.strictEqual((await s.call('GET', '/api/rooms/cards', { headers: { 'x-test-user': 'ada@x.org' } })).status, 403, 'another site');
  assert.strictEqual((await s.call('PUT', '/api/rooms/cards', s.web())).status, 405);
  assert.strictEqual((await s.call('POST', '/api/rooms/cards', { ...s.web(), raw: '{nonsense' })).status, 400);
  assert.strictEqual((await s.post(s.web(), '/api/rooms/cards/delete', { room: A })).status, 403, 'deleting is the Mac only');
  assert.deepStrictEqual(await s.list(), { cards: [], gone: [] });
  assert.strictEqual((await s.call('GET', '/api/rooms/cards', s.web())).headers.get('access-control-allow-origin'), null);
});

test('a card is made, changed field by field, and read by its owner alone', async (t) => {
  const s = await service(t);
  const mac = await s.mac('ada@x.org');
  const made = s.ok(await s.save(mac, A, { set: { questions: true, countdown: 3, fromTheFuture: { z: 1, a: [2] } } }));
  assert.strictEqual(made.rev, 1);
  assert.strictEqual(JSON.stringify(made.card), '{"fields":{"countdown":3,"fromTheFuture":{"a":[2],"z":1},"questions":true},"name":"Design weekly","v":1}');
  // The web changes one thing, the Mac another from an old base: both stay.
  assert.strictEqual(s.ok(await s.post(s.web(), '/api/rooms/cards', { room: A, base: 1, set: { guests: true } })).rev, 2);
  const late = s.ok(await s.post(mac, '/api/rooms/cards', { room: A, base: 1, set: { countdown: null, questions: false }, name: 'Weekly' }));
  assert.strictEqual(late.rev, 3);
  assert.deepStrictEqual(late.card, { v: 1, name: 'Weekly', fields: { fromTheFuture: { z: 1, a: [2] }, guests: true, questions: false } });
  assert.strictEqual(s.ok(await s.post(mac, '/api/rooms/cards', { room: A, base: 3, set: { guests: true } })).rev, 3, 'nothing new');
  const [c] = (await s.list()).cards;
  assert.deepStrictEqual([c.room, c.rev, c.madeOn, c.shared, typeof c.updated, c.card.name], [A, 3, 'mac', false, 'number', 'Weekly']);
  assert.deepStrictEqual((await s.list(mac)).cards.length, 1);
  assert.deepStrictEqual((await s.list(s.web('bo@x.org'))).cards, []);
  // The same id under another person is their own room.
  s.ok(await s.save(s.web('bo@x.org'), A, { name: 'Mine' }));
  assert.strictEqual((await s.list()).cards[0].card.name, 'Weekly');
  assert.strictEqual((await s.list(s.web('bo@x.org'))).cards[0].madeOn, 'web');
});

test('what is sent is checked', async (t) => {
  const s = await service(t);
  for (const o of [{ room: 'aaaaaaaa-0000-4000-8000-000000000001' }, { base: -1 }, { base: 1.5 }, { set: [] }, { name: '' }, { name: 'x'.repeat(81) }, { name: 7 }, { name: undefined },
    { set: { questions: 'yes' } }, { set: { countdown: -1 } }, { set: { background: 7 } }, { set: { audienceParts: 'chat' } }, { set: { ownLayouts: [{ id: 'a' }] } },
    { set: { ownLayouts: [{ id: 'a', name: 'n', parts: [{ id: 'p', role: 'me', rect: { x: 0, y: 0, w: 1 } }] }] } }, { set: { name: 'x' } }, { set: { 'a b': 1 } }, { set: { __x: 1 } },
    { set: { odd: [[[[[[[[[[[1]]]]]]]]]]] } }]) {
    assert.strictEqual((await s.save(s.web(), A, o)).status, 400, JSON.stringify(o));
  }
  assert.strictEqual((await s.save(s.web(), A, { base: 4 })).status, 404, 'a room nobody made');
  assert.strictEqual((await s.save(s.web(), A, { set: { big: 'x'.repeat(9000) } })).status, 413);
  assert.deepStrictEqual((await s.list()).cards, []);
  const parts = [{ id: 'p1', role: 'screen', rect: { x: 0, y: 0, w: 1, h: 1 }, shape: 'rounded', whole: true }];
  const set = { ownLayouts: [{ id: 'L1', name: 'Mine', parts }], recordingLayout: 'own:L1', audienceLayout: 'parts:chat', audienceParts: ['chat'], secondPieces: ['everyone'], background: 'blur', callCameras: 'corner', includeMe: false };
  assert.deepStrictEqual(s.ok(await s.save(s.web(), A, { set })).card.fields, set);
  assert.strictEqual((await s.save(s.web(), A, { base: 1, set: { a: 'x'.repeat(9500) } })).status, 413);
});

test('a deleted room answers 410, is told for 60 days, and its link ends', async (t) => {
  const s = await service(t);
  const mac = await s.mac('ada@x.org');
  s.ok(await s.save(mac, A)); s.ok(await s.save(mac, B));
  const token = await s.tokenOf(mac, A);
  s.ok(await s.post(mac, '/api/rooms/cards/delete', { room: A }));
  s.ok(await s.post(mac, '/api/rooms/cards/delete', { room: A }));
  const l = await s.list();
  assert.deepStrictEqual([l.cards.map((c) => c.room), l.gone], [[B], [A]]);
  assert.strictEqual((await s.save(s.web(), A)).status, 410);
  assert.strictEqual((await s.save(mac, A, { base: 1 })).status, 410);
  assert.strictEqual((await s.share(s.web(), A)).status, 410);
  assert.strictEqual((await s.call('GET', '/api/rooms/shared/' + token)).status, 404);
  assert.strictEqual(s.fake.data.RoomShare.length, 0);
  assert.strictEqual(s.fake.data.RoomCard.find((r) => r.room_id === A).card, '', 'nothing of it is kept');
  s.later(61 * DAY);
  assert.deepStrictEqual((await s.list()).gone, []);
});

test('off takes a card away without a trace, so it can come back', async (t) => {
  const s = await service(t);
  const mac = await s.mac('ada@x.org');
  s.ok(await s.save(mac, A));
  await s.tokenOf(mac, A);
  s.ok(await s.post(mac, '/api/rooms/cards/delete', { room: A, off: true }));
  assert.deepStrictEqual(await s.list(), { cards: [], gone: [] });
  assert.strictEqual(s.fake.data.RoomCard.length + s.fake.data.RoomShare.length, 0);
  assert.strictEqual(s.ok(await s.save(mac, A)).rev, 1);
});

test('one lasting link: what it shows, a new press stops the old, stop sharing', async (t) => {
  const s = await service(t);
  s.ok(await s.save(s.web(), A, { set: { guests: true } }));
  assert.strictEqual((await s.share(s.web(), B)).status, 404);
  assert.strictEqual((await s.share(s.web('bo@x.org'), A)).status, 404, 'not theirs');
  assert.strictEqual((await s.post(s.web(), '/api/rooms/share', { room: A, on: 'yes' })).status, 400);
  const link = s.ok(await s.share(s.web(), A)).link;
  assert.match(link, /^http:\/\/greenroom\.test\/rooms\/get\/#[A-Za-z0-9_-]{22}$/);
  const token = link.split('#')[1];
  assert.ok(!JSON.stringify(s.fake.data).includes(token), 'only a hash is kept');
  assert.strictEqual((await s.list()).cards[0].shared, true);
  const seen = s.ok(await s.call('GET', '/api/rooms/shared/' + token));
  assert.deepStrictEqual(seen, { name: 'Design weekly', by: 'ada', card: { v: 1, name: 'Design weekly', fields: { guests: true } } });
  assert.ok(!JSON.stringify(seen).includes('@') && !JSON.stringify(seen).includes(A));
  const next = await s.tokenOf(s.web(), A);
  assert.notStrictEqual(next, token);
  assert.strictEqual((await s.call('GET', '/api/rooms/shared/' + token)).status, 404);
  s.ok(await s.call('GET', '/api/rooms/shared/' + next));
  s.ok(await s.share(s.web(), A, false));
  assert.strictEqual((await s.call('GET', '/api/rooms/shared/' + next)).status, 404);
  assert.strictEqual((await s.list()).cards[0].shared, false);
});

test('adding a shared room makes a copy of their own, once per press', async (t) => {
  const s = await service(t);
  s.ok(await s.save(s.web(), A, { set: { guests: true, ownLayouts: [{ id: 'L1', name: 'Mine', parts: [] }] } }));
  const token = await s.tokenOf(s.web(), A);
  const bo = s.web('bo@x.org'), path = `/api/rooms/shared/${token}/add`;
  assert.strictEqual((await s.call('POST', path, { body: {} })).status, 401);
  assert.strictEqual((await s.call('POST', path, { headers: { 'x-test-user': 'bo@x.org' }, body: {} })).status, 403);
  const [one, two] = await Promise.all([s.post(bo, path, {}), s.post(bo, path, {})]);
  const room = s.ok(one).room;
  assert.match(room, /^[0-9A-F]{8}-[0-9A-F]{4}-[0-9A-F]{4}-[0-9A-F]{4}-[0-9A-F]{12}$/);
  assert.strictEqual(s.ok(two).room, room);
  const [c] = (await s.list(bo)).cards;
  assert.deepStrictEqual([c.room, c.rev, c.madeOn, c.shared, c.card.fields.ownLayouts[0].id], [room, 1, 'web', false, 'L1']);
  // The copy is theirs: a change to either leaves the other.
  s.ok(await s.post(bo, '/api/rooms/cards', { room, base: 1, set: { guests: false } }));
  assert.strictEqual((await s.list()).cards[0].card.fields.guests, true);
  s.later(61000);
  assert.notStrictEqual(s.ok(await s.post(bo, path, {})).room, room);
  assert.strictEqual((await s.post(bo, '/api/rooms/shared/' + 'a'.repeat(22) + '/add', {})).status, 404);
});

test('200 cards a person', async (t) => {
  const s = await service(t);
  s.ok(await s.save(s.web(), A));
  const token = await s.tokenOf(s.web(), A);
  for (let i = 1; i < 200; i++) s.fake.data.RoomCard.push({ ROWID: String(900000 + i), owner_id: '1001', room_id: `CCCCCCCC-0000-4000-8000-${String(i).padStart(12, '0')}`, name: 'n', card: '{}', rev: 1, updated: 1, deleted: 0, made_on: 'web' });
  assert.strictEqual((await s.save(s.web(), B)).status, 409);
  assert.strictEqual((await s.post(s.web(), `/api/rooms/shared/${token}/add`, {})).status, 409);
  s.ok(await s.post(s.web(), '/api/rooms/cards', { room: A, base: 1, set: { guests: true } }));
});

test('guessing links is slowed', async (t) => {
  const s = await service(t);
  let last = 0;
  for (let i = 0; i < 16; i++) last = (await s.call('GET', '/api/rooms/shared/' + 'a'.repeat(22))).status;
  assert.strictEqual(last, 429);
});

for (const production of [false, true]) {
  test(`without the tables every route says so (503) and the rest answers as before (${production ? 'production' : 'development'})`, async (t) => {
    const s = await service(t, { missing: ['RoomCard', 'RoomShare'] });
    const headers = production ? { 'x-zc-environment': 'Production' } : {};
    const who = { as: 'ada@x.org', headers };
    for (const r of [await s.call('GET', '/api/rooms/cards', who), await s.save(who, A), await s.share(who, A), await s.share(who, A, false),
      await s.call('GET', '/api/rooms/shared/' + 'a'.repeat(22), { headers }), await s.post(who, `/api/rooms/shared/${'a'.repeat(22)}/add`, {})]) {
      assert.strictEqual(r.status, 503, JSON.stringify(r.body));
      assert.deepStrictEqual(Object.keys(r.body).sort(), ['error', 'retryMs']);
    }
    assert.strictEqual((await s.call('GET', '/api/rooms/open', who)).status, 200);
  });
}

test('the two tables are declared', () => {
  assert.strictEqual(SCHEMA.RoomCard.join(' '), 'owner_id room_id name card rev updated deleted made_on');
  assert.strictEqual(SCHEMA.RoomShare.join(' '), 'token_hash room_id owner_id owner_name made');
});

test('your own room: one per person, never deleted, and a copy of it is an ordinary room', async (t) => {
  const s = await service(t);
  const mac = await s.mac('ada@x.org');
  assert.strictEqual(s.ok(await s.save(mac, A, { set: { personal: true } })).card.fields.personal, true);
  // A second one is ordinary, and the rest of what was sent still lands.
  assert.deepStrictEqual(s.ok(await s.save(mac, B, { set: { personal: true, questions: true } })).card.fields, { questions: true });
  // Nothing switches it off.
  assert.strictEqual(s.ok(await s.post(mac, '/api/rooms/cards', { room: A, base: 1, set: { personal: null } })).card.fields.personal, true);
  const refused = await s.post(mac, '/api/rooms/cards/delete', { room: A });
  assert.strictEqual(refused.status, 409);
  assert.strictEqual((await s.list()).cards.length, 2);
  const token = await s.tokenOf(mac, A);
  assert.strictEqual(s.ok(await s.call('GET', '/api/rooms/shared/' + token)).card.fields.personal, undefined);
  const copy = s.ok(await s.post(s.web('bo@x.org'), `/api/rooms/shared/${token}/add`, {})).room;
  const theirs = (await s.list(s.web('bo@x.org'))).cards.find((c) => c.room === copy);
  assert.strictEqual(theirs.card.fields.personal, undefined);
  // Web control off still takes it off the web.
  s.ok(await s.post(mac, '/api/rooms/cards/delete', { room: A, off: true }));
  assert.deepStrictEqual((await s.list()).cards.map((c) => c.room), [B]);
});

test('a second own room made by mistake: a Mac can take its mark off and delete it', async (t) => {
  const s = await service(t);
  const mac = await s.mac('ada@x.org');
  s.ok(await s.save(mac, A, { set: { personal: true } }));
  // Only a Mac, and only when it says which this is.
  assert.strictEqual(s.ok(await s.post(s.web(), '/api/rooms/cards', { room: A, base: 1, set: { personal: null }, double: true })).card.fields.personal, true);
  assert.strictEqual(s.ok(await s.post(mac, '/api/rooms/cards', { room: A, base: 1, set: { personal: null }, double: true })).card.fields.personal, undefined);
  s.ok(await s.post(mac, '/api/rooms/cards', { room: A, base: 2, set: { personal: true } }));
  s.ok(await s.post(mac, '/api/rooms/cards/delete', { room: A, double: true }));
  const after = await s.list();
  assert.deepStrictEqual(after.cards, []);
  assert.deepStrictEqual(after.gone, [A]);
});
