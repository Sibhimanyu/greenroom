'use strict';
// A moderator or operator asks to join a room with its helper code (appsail/rooms-helpers.js, day-26-helper-code.md).
// This decides who may control somebody's room, so most of it is attacks. A made-up Mac against the real service.
const test = require('node:test');
const assert = require('node:assert');
const http = require('node:http');
const { makeFakeDatastore } = require('./fake-datastore');
const { makeTables } = require('../appsail/tables');
const { makeStore } = require('../appsail/store');
const { makeApp } = require('../appsail/server-app');
const { makeAuth } = require('../appsail/auth');
const { makeMemoryCache } = require('../appsail/live-cache');
const H = require('../appsail/rooms-helpers');

const IDS = { 'ada@x.org': '1001', 'asha@x.org': '2001', 'bo@x.org': '2002', 'cy@x.org': '2003', 'di@x.org': '2004' };
for (let i = 0; i < 14; i++) IDS['p' + i + '@x.org'] = String(3000 + i);
const ROOM = 'opening-aaaaaaaa-0001';
const ROOM2 = 'opening-aaaaaaaa-0002';

// `servers` apps over one Data Store and one live cache, as AppSail instances are.
async function service(t, { servers = 1, holdMs = 30, stepMs = 10 } = {}) {
  const fake = makeFakeDatastore({});
  const store = makeStore(makeTables({ zcql: fake.zcql, ds: fake.ds, warn: () => {} }));
  let skew = 0;
  const clock = () => Date.now() + skew;
  const shared = makeMemoryCache({ clock });
  const libs = require('../appsail/libstore');
  const memory = libs.makeMemory();
  const libFor = () => libs.makeLib({ backend: store.lib, memory, strict: false, onNotReady: () => {} });
  const lookup = async (req) => { const e = req.headers['x-test-user']; return IDS[e] ? { user_id: IDS[e], email_id: e, first_name: e.split('@')[0] } : null; };
  const bases = [], apps = [];
  for (let i = 0; i < servers; i++) {
    const h = {};
    const auth = makeAuth({ lookup, libFor: (req) => h.app.libFor(req), clock, liveCache: shared });
    h.app = makeApp({ storeFor: () => store, libFor, liveCache: shared, auth, clock, instanceId: 'i' + i, env: { MAIL_FROM: '', PUBLIC_ORIGIN: 'http://greenroom.test' }, roomsOptions: { holdMs, stepMs } });
    const server = http.createServer((req, res) => h.app.handler(req, res));
    await new Promise((r) => server.listen(0, '127.0.0.1', r));
    t.after(() => { h.app.stop(); server.closeAllConnections(); server.close(); });
    bases.push('http://127.0.0.1:' + server.address().port);
    apps.push(h.app);
  }
  const call = async (method, p, { as = '', body, headers = {}, on = 0 } = {}) => {
    const res = await fetch(bases[on] + p, { method, headers: { 'content-type': 'application/json', ...(as ? { 'x-test-user': as, 'x-greenroom': '1' } : {}), ...headers }, body: body === undefined ? undefined : JSON.stringify(body) });
    return { status: res.status, body: await res.json().catch(() => ({})) };
  };
  const ok = (r) => { assert.ok(r.status < 300, r.status + ' ' + JSON.stringify(r.body)); return r; };
  const later = (ms) => { skew += ms; };

  // A Mac signed in as `email` with a room open.
  const mac = async (email = 'ada@x.org', room = ROOM) => {
    const dc = ok(await call('POST', '/api/account/link', { body: { name: 'A Mac' } })).body.deviceCode;
    ok(await call('POST', `/api/account/link/${dc}/approve`, { as: email, body: {} }));
    const token = ok(await call('GET', `/api/account/link/${dc}`)).body.token;
    const headers = { authorization: 'Bearer ' + token, 'x-greenroom-version': '9.0.0' };
    let seq = 0, session = '';
    const m = { headers, room };
    m.here = (o = {}, on = 0) => call('POST', '/api/rooms/here', { on, headers, body: { room: m.room, seq: ++seq, name: 'Design weekly', since: 1000, recording: 'off', recordingMs: 0, people: 3, session, ...o } });
    m.close = () => call('POST', '/api/rooms/here', { headers, body: { room: m.room, closed: true } });
    m.helpers = (o = {}, on = 0) => call('POST', '/api/rooms/helpers', { on, headers, body: { room: m.room, ...o } });
    // What Control this room does: a questions session, its library row, the cohost room, then `session` in here.
    m.connect = async () => {
      const made = ok(await call('POST', '/api/questions/session', { body: { title: 'Design weekly', teamCode: true } })).body;
      const host = { ...headers, 'x-host-key': made.hostKey };
      const started = Date.now() - 60000;
      const id = String(ok(await call('POST', '/api/library/sessions', { headers: host, body: { code: made.code, title: 'Design weekly', started } })).body.id);
      // End session: the take is saved, and the service seeds who may open it from its own crew list.
      m.save = async () => ok(await call('POST', '/api/library/sessions', { headers: host, body: { code: made.code, title: 'Design weekly', started, ended: Date.now(), crew: [{ name: 'asha', role: 'operator' }] } }));
      m.id = id;
      m.code = made.teamCode; m.audience = made.code; m.host = host;
      ok(await call('POST', `/api/cohost/${m.code}/open`, { headers: host, body: {} }));
      session = id;
      ok(await m.here());
    };
    m.remove = (id, on = 0) => call('POST', `/api/cohost/${m.code}/remove`, { on, headers: m.host, body: { id } });
    m.crew = async (on = 0) => ok(await call('GET', `/api/cohost/${m.code}/cohosts`, { on, headers: m.host })).body.cohosts;
    m.admit = async (who, role = 'moderator', on = 0) => {
      const a = ok(await m.helpers()).body.asks.find((x) => x.email === who);
      assert.ok(a, who + ' is not at the door');
      return m.helpers({ answer: { person: a.person, ask: a.ask, role } }, on);
    };
    ok(await m.here());
    return m;
  };
  const codeFor = async (m, o) => ok(await m.helpers(o)).body.code;
  const look = (code, on = 0) => call('GET', `/api/rooms/helper/${code}`, { on });
  const post = (code, as, body = {}, on = 0) => call('POST', `/api/rooms/helper/${code}`, { as, body, on });
  const ask = (code, as = 'asha@x.org', extra = {}, on = 0) => post(code, as, { ask: true, ...extra }, on);
  const sit = (code, as = 'asha@x.org', on = 0) => post(code, as, { sit: true }, on);
  return { base: (i) => bases[i], call, ok, mac, codeFor, look, post, ask, sit, later, apps, shared, store };
}
const NOPE = { error: 'That code is not valid.' };
const state = (r) => r.body.state;

test('the code opens nothing by itself: a name before signing in, and no more', async (t) => {
  const s = await service(t);
  const m = await s.mac();
  const first = s.ok(await m.helpers()).body;
  assert.match(first.code, /^[0-9]{6}$/);
  assert.strictEqual(first.link, 'http://greenroom.test/rooms/control/#helper=' + first.code);
  assert.strictEqual(await s.codeFor(m), first.code, 'the same code until it is replaced');
  assert.deepStrictEqual((await s.look(first.code)).body, { name: 'Design weekly' });
  assert.strictEqual((await s.post(first.code, '', { ask: true })).status, 401);
  assert.strictEqual((await s.post(first.code, '', { sit: true })).status, 401);
  // Signed in, not yet asked: still only the name.
  assert.deepStrictEqual((await s.post(first.code, 'asha@x.org')).body, { state: 'none', name: 'Design weekly' });
  assert.deepStrictEqual((await s.sit(first.code)).body, { state: 'none', name: 'Design weekly' });
  assert.deepStrictEqual(s.ok(await m.helpers()).body.asks, []);
});

test('a wrong, presenter’s, audience’s or closed room’s code all get one answer', async (t) => {
  const s = await service(t);
  const m = await s.mac();
  const code = await s.codeFor(m);
  await m.connect();
  const wrong = String((Number(code) + 1) % 1000000).padStart(6, '0');
  for (const c of [wrong, m.code, m.audience, 'abc', '12345', code + '0']) {
    for (const r of [await s.look(c), await s.ask(c)]) assert.deepStrictEqual([r.status, r.body], [404, NOPE], c);
  }
  await m.close();
  for (const r of [await s.look(code), await s.ask(code), await s.sit(code)]) assert.deepStrictEqual([r.status, r.body], [404, NOPE], 'closed');
  assert.strictEqual((await m.helpers()).status, 404, 'no new code for a closed room');
});

test('the helper code is nobody else’s code: it gets nothing from the everyday lookups', async (t) => {
  const s = await service(t);
  const m = await s.mac();
  const code = await s.codeFor(m);
  assert.strictEqual((await s.call('GET', `/api/questions/code/${code}`)).status, 404);
  assert.strictEqual((await s.call('GET', `/api/stage/${code}/mode`)).status, 404);
  const j = await s.call('POST', '/api/cohost/join', { body: { code } });
  assert.deepStrictEqual([j.status, j.body.code], [410, 'invite_only'], 'the crew answer is what it was');
});

test('only the host answers: not the asker, not another account, not a helper who is in, not a forged role', async (t) => {
  const s = await service(t);
  const m = await s.mac();
  await m.connect();
  const code = await s.codeFor(m);
  s.ok(await s.ask(code, 'asha@x.org', { role: 'operator', state: 'allowed', as: 'owner' }));
  const [a] = s.ok(await m.helpers()).body.asks;
  assert.deepStrictEqual([a.name, a.email, a.want], ['asha', 'asha@x.org', ''], 'the account’s name and email; nothing else she sent');
  assert.strictEqual(state(await s.sit(code)), 'waiting');
  const answer = { answer: { person: a.person, ask: a.ask, role: 'operator' } };
  const at = (who, headers) => s.call('POST', '/api/rooms/helpers', { as: who, headers, body: { room: ROOM, ...answer } });
  assert.strictEqual((await at('', undefined)).status, 401);
  assert.strictEqual((await at('asha@x.org')).status, 404, 'not her room');
  assert.strictEqual((await at('bo@x.org')).status, 404, 'another account');
  const bo = await s.mac('bo@x.org', ROOM2);
  assert.strictEqual((await bo.helpers({ room: ROOM, ...answer })).status, 404, 'another account’s Mac');
  assert.strictEqual((await bo.helpers(answer)).status, 409, 'that person did not ask in his room');
  // The owner’s cookie without the page’s own header (another site posting).
  assert.strictEqual((await s.call('POST', '/api/rooms/helpers', { headers: { 'x-test-user': 'ada@x.org' }, body: { room: ROOM, ...answer } })).status, 403);
  assert.strictEqual(state(await s.sit(code)), 'waiting');
  // A role that does not exist.
  assert.strictEqual((await m.helpers({ answer: { person: a.person, ask: a.ask, role: 'owner' } })).status, 400);
  // In as moderator, she still cannot answer for the next one or change her own role.
  s.ok(await m.admit('asha@x.org'));
  const seat = (await s.sit(code)).body.seat;
  assert.strictEqual(seat.role, 'moderator');
  s.ok(await s.ask(code, 'bo@x.org'));
  const b = s.ok(await m.helpers()).body.asks[0];
  const forged = await s.call('POST', '/api/rooms/helpers', { as: 'asha@x.org', headers: { 'x-cohost-token': seat.cohostToken }, body: { room: ROOM, answer: { person: b.person, ask: b.ask, role: 'operator' } } });
  assert.strictEqual(forged.status, 404);
  assert.strictEqual(state(await s.post(code, 'bo@x.org')), 'waiting');
  assert.strictEqual((await s.ask(code, 'asha@x.org', { as: 'operator' })).body.state, 'allowed');
  assert.strictEqual((await s.sit(code)).body.seat.role, 'moderator');
});

test('the owner’s own control page answers; the owner does not ask', async (t) => {
  const s = await service(t);
  const m = await s.mac();
  const code = await s.codeFor(m);
  assert.strictEqual(state(await s.ask(code, 'ada@x.org')), 'own');
  s.ok(await s.ask(code));
  const [a] = s.ok(await m.helpers()).body.asks;
  s.ok(await s.call('POST', '/api/rooms/helpers', { as: 'ada@x.org', body: { room: ROOM, answer: { person: a.person, ask: a.ask, role: 'moderator' } } }));
  assert.strictEqual(state(await s.post(code, 'asha@x.org')), 'allowed');
});

test('asking twice, a second tab and a reload are one ask', async (t) => {
  const s = await service(t, { servers: 2 });
  const m = await s.mac();
  const code = await s.codeFor(m);
  await Promise.all([s.ask(code, 'asha@x.org', {}, 0), s.ask(code, 'asha@x.org', {}, 1)]);
  const [a] = s.ok(await m.helpers()).body.asks;
  s.later(30000); await m.here();
  await s.ask(code, 'asha@x.org', { as: 'operator' });
  const asks = s.ok(await m.helpers()).body.asks;
  assert.deepStrictEqual(asks.map((x) => [x.ask, x.at]), [[a.ask, a.at]]);
});

test('yes: the seat comes with the Mac’s connection, and is remembered while the room is open', async (t) => {
  const s = await service(t);
  const m = await s.mac();
  const code = await s.codeFor(m);
  s.ok(await s.ask(code, 'asha@x.org', { as: 'operator' }));
  assert.strictEqual(s.ok(await m.helpers()).body.asks[0].want, 'operator');
  s.ok(await m.admit('asha@x.org', 'operator'));
  assert.strictEqual(state(await s.sit(code)), 'connecting', 'the Mac has not connected yet');
  await m.connect();
  const r = (await s.sit(code)).body;
  assert.deepStrictEqual([r.state, r.seat.role, r.seat.needsSignIn], ['in', 'operator', false]);
  const got = await s.call('GET', `/api/cohost/${r.seat.code}/knock?t=${r.seat.cohostToken}`);
  assert.strictEqual(got.body.state, 'allowed');
  // Again: the same person in the same seat.
  const again = (await s.sit(code)).body.seat;
  assert.strictEqual(again.id, r.seat.id);
  assert.strictEqual((await m.crew()).length, 1);
});

test('new code: the old one is dead at once, who is in stays in, who was waiting is gone', async (t) => {
  const s = await service(t);
  const m = await s.mac();
  await m.connect();
  const old = await s.codeFor(m);
  s.ok(await s.ask(old, 'asha@x.org'));
  s.ok(await m.admit('asha@x.org'));
  assert.strictEqual(state(await s.sit(old, 'asha@x.org')), 'in');
  s.ok(await s.ask(old, 'bo@x.org'));
  const [waiting] = s.ok(await m.helpers()).body.asks;
  const next = await s.codeFor(m, { newCode: true });
  assert.notStrictEqual(next, old);
  assert.deepStrictEqual((await s.look(old)).body, NOPE);
  for (const who of ['bo@x.org', 'cy@x.org']) {
    for (const r of [await s.post(old, who), await s.ask(old, who), await s.sit(old, who)]) assert.deepStrictEqual([r.status, r.body], [404, NOPE], who);
  }
  assert.deepStrictEqual(s.ok(await m.helpers()).body.asks, []);
  assert.strictEqual((await m.helpers({ answer: { person: waiting.person, ask: waiting.ask, role: 'operator' } })).status, 409, 'a card left from the old code admits nobody');
  // Who is in comes back, by the old address of her page or the new code.
  assert.strictEqual(state(await s.sit(old, 'asha@x.org')), 'in');
  assert.strictEqual(state(await s.sit(next, 'asha@x.org')), 'in');
});

test('removed: the seat goes, asking again is refused until the host lets them', async (t) => {
  const s = await service(t, { servers: 2 });
  const m = await s.mac();
  await m.connect();
  let code = await s.codeFor(m);
  s.ok(await s.ask(code));
  s.ok(await m.admit('asha@x.org', 'operator'));
  const seat = (await s.sit(code)).body.seat;
  s.ok(await m.remove(seat.id));
  for (const on of [0, 1]) {
    assert.strictEqual((await s.call('GET', `/api/cohost/${seat.code}/knock?t=${seat.cohostToken}`, { on })).status >= 400 || false, true, 'the token is dead');
    for (const r of [await s.sit(code, 'asha@x.org', on), await s.ask(code, 'asha@x.org', {}, on), await s.post(code, 'asha@x.org', {}, on)]) {
      assert.deepStrictEqual([r.status, state(r), r.body.seat], [200, 'removed', undefined]);
    }
  }
  assert.deepStrictEqual(s.ok(await m.helpers()).body.asks, []);
  const [gone] = s.ok(await m.helpers()).body.removed;
  assert.strictEqual(gone.email, 'asha@x.org');
  // Let back (Add people).
  s.ok(await m.helpers({ letBack: gone.person }));
  assert.strictEqual(state(await s.ask(code)), 'waiting');
  s.ok(await m.admit('asha@x.org'));
  const two = (await s.sit(code)).body;
  assert.strictEqual(two.state, 'in');
  // Removed again; this time a new code is what lets them ask.
  s.ok(await m.remove(two.seat.id));
  assert.strictEqual(state(await s.ask(code)), 'removed');
  const old = code;
  code = await s.codeFor(m, { newCode: true });
  assert.deepStrictEqual((await s.ask(old)).body, NOPE);
  assert.strictEqual(state(await s.ask(code)), 'waiting', 'asks, and is not let in by it');
  assert.strictEqual(state(await s.sit(code)), 'waiting');
});

test('a page that asks for its seat while it is being removed gets none', async (t) => {
  const s = await service(t);
  const m = await s.mac();
  await m.connect();
  const code = await s.codeFor(m);
  s.ok(await s.ask(code));
  s.ok(await m.admit('asha@x.org'));
  const seat = (await s.sit(code)).body.seat;
  const [, ...tries] = await Promise.all([m.remove(seat.id), s.sit(code), s.sit(code), s.sit(code)]);
  for (const r of tries) if (r.body.seat) assert.notStrictEqual((await s.call('GET', `/api/cohost/${seat.code}/knock?t=${r.body.seat.cohostToken}`)).body.state, 'allowed');
  assert.strictEqual(state(await s.sit(code)), 'removed');
  assert.strictEqual((await m.crew()).length, 0);
});

test('not now: told plainly, once more after a minute, then not until the room is opened again', async (t) => {
  const s = await service(t);
  const m = await s.mac();
  let code = await s.codeFor(m);
  s.ok(await s.ask(code));
  const [a] = s.ok(await m.helpers()).body.asks;
  s.ok(await m.admit('asha@x.org', 'no'));
  let r = (await s.ask(code)).body;
  assert.strictEqual(r.state, 'declined');
  assert.ok(r.retryInMs > 50000 && r.retryInMs <= 60000);
  assert.deepStrictEqual(s.ok(await m.helpers()).body.asks, []);
  s.later(H.AGAIN_MS + 1000); await m.here();
  assert.strictEqual(state(await s.post(code, 'asha@x.org')), 'declined', 'looking is not asking');
  assert.strictEqual(state(await s.ask(code)), 'waiting');
  assert.strictEqual((await m.helpers({ answer: { person: a.person, ask: a.ask, role: 'moderator' } })).status, 409, 'the first card answers nothing now');
  s.ok(await m.admit('asha@x.org', 'no'));
  s.later(H.AGAIN_MS * 3); await m.here();
  assert.strictEqual(state(await s.ask(code)), 'barred');
  code = await s.codeFor(m, { newCode: true });
  assert.strictEqual(state(await s.ask(code)), 'barred', 'a new code does not reset a not-now');
  await m.close();
  m.room = ROOM2; await m.here();
  code = await s.codeFor(m);
  assert.strictEqual(state(await s.ask(code)), 'waiting');
});

test('nobody answering: 10 minutes, then it says so, and the card is gone', async (t) => {
  const s = await service(t);
  const m = await s.mac();
  const code = await s.codeFor(m);
  s.ok(await s.ask(code));
  const [a] = s.ok(await m.helpers()).body.asks;
  s.later(H.WAIT_MS + 1000); await m.here();
  assert.strictEqual(state(await s.post(code, 'asha@x.org')), 'expired');
  assert.deepStrictEqual(s.ok(await m.helpers()).body.asks, []);
  assert.strictEqual((await m.helpers({ answer: { person: a.person, ask: a.ask, role: 'operator' } })).status, 409);
  assert.strictEqual(state(await s.ask(code)), 'waiting');
});

test('after the room closed: no seat, no answer, and the next opening knows nobody', async (t) => {
  const s = await service(t);
  const m = await s.mac();
  const code = await s.codeFor(m);
  s.ok(await s.ask(code));
  s.ok(await m.admit('asha@x.org'));
  s.ok(await s.ask(code, 'bo@x.org'));
  const [b] = s.ok(await m.helpers()).body.asks;
  await m.close();
  assert.deepStrictEqual((await s.sit(code)).body, NOPE);
  assert.strictEqual((await m.helpers({ answer: { person: b.person, ask: b.ask, role: 'moderator' } })).status, 404);
  m.room = ROOM2; await m.here();
  const next = await s.codeFor(m);
  assert.strictEqual(state(await s.sit(next)), 'none');
  assert.deepStrictEqual((await s.sit(code)).body, NOPE);
  // An old link does not get anybody to wait at a door nobody watches.
  assert.deepStrictEqual((await s.ask(code, 'cy@x.org')).body, NOPE);
});

test('two places for operators, the host’s to give', async (t) => {
  const s = await service(t, { servers: 2 });
  const m = await s.mac();
  await m.connect();
  const code = await s.codeFor(m);
  for (const who of ['asha@x.org', 'bo@x.org', 'cy@x.org']) s.ok(await s.ask(code, who, { as: 'operator' }));
  assert.strictEqual(s.ok(await m.helpers()).body.operatorFree, true);
  s.ok(await m.admit('asha@x.org', 'operator'));
  s.ok(await m.admit('bo@x.org', 'operator'));
  assert.strictEqual(s.ok(await m.helpers()).body.operatorFree, false, 'given counts, before they sit');
  assert.strictEqual((await m.admit('cy@x.org', 'operator')).status, 409);
  s.ok(await m.admit('cy@x.org', 'moderator'));
  const seats = await Promise.all([s.sit(code, 'asha@x.org', 0), s.sit(code, 'bo@x.org', 1), s.sit(code, 'cy@x.org', 1)]);
  assert.deepStrictEqual(seats.map((r) => r.body.seat.role), ['operator', 'operator', 'moderator']);
});

test('a cap on people waiting, and limits on guessing', async (t) => {
  const s = await service(t);
  const m = await s.mac();
  const code = await s.codeFor(m);
  for (let i = 0; i < H.MAX_WAITING; i++) s.ok(await s.ask(code, 'p' + i + '@x.org'));
  const full = await s.ask(code, 'p12@x.org');
  assert.deepStrictEqual([full.status, state(full)], [200, 'busy']);
  assert.strictEqual(s.ok(await m.helpers()).body.asks.length, H.MAX_WAITING);
  // Guessing: after 15 wrong codes in a minute, not even the right one.
  const wrong = String((Number(code) + 1) % 1000000).padStart(6, '0');
  for (let i = 0; i < 15; i++) assert.strictEqual((await s.look(wrong)).status, 404);
  assert.strictEqual((await s.look(code)).status, 429);
  assert.strictEqual((await s.ask(code, 'asha@x.org')).status, 429);
  // And one person across addresses.
  s.later(61 * 60000); await m.here();
  for (let i = 0; i < 15; i++) await s.call('POST', `/api/rooms/helper/${wrong}`, { as: 'di@x.org', body: {}, headers: { 'x-forwarded-for': '10.0.0.' + i } });
  assert.strictEqual((await s.call('POST', `/api/rooms/helper/${code}`, { as: 'di@x.org', body: {}, headers: { 'x-forwarded-for': '10.9.9.9' } })).status, 429);
});

test('a waiting host call is answered when somebody asks, on the other server', async (t) => {
  const s = await service(t, { servers: 2, holdMs: 3000, stepMs: 20 });
  const m = await s.mac();
  const first = s.ok(await m.helpers()).body;
  const held = m.helpers({ seen: first.seen }, 0);
  await new Promise((r) => setTimeout(r, 40));
  const t0 = Date.now();
  s.ok(await s.ask(first.code, 'asha@x.org', {}, 1));
  assert.strictEqual(s.ok(await held).body.asks.length, 1);
  assert.ok(Date.now() - t0 < 1500);
});

// ---------- the pages' own decisions
test('the asking page: only the name before the yes, one button, plain words', () => {
  const { view } = require('../../short-link/site/rooms/helper.js');
  const R = require('../../short-link/site/rooms/rules.js');
  const Home = require('../../short-link/site/home/rules.js');
  const me = { name: 'Asha Rao', email: 'asha@example.com' };
  assert.deepStrictEqual(view({ name: 'Design weekly', me: null }).signin, true);
  assert.strictEqual(view({ name: 'Design weekly', me, state: 'none' }).press, 'Ask to join');
  assert.strictEqual(view({ name: 'Design weekly', me, state: 'declined', retryInMs: 1000 }).press, '');
  assert.strictEqual(view({ name: 'Design weekly', me, state: 'declined', retryInMs: 0 }).press, 'Ask again');
  for (const state of ['barred', 'removed', 'waiting']) assert.ok(!view({ name: 'D', me, state }).press, state);
  assert.strictEqual(view({ bad: true }).title, 'That code isn’t valid');
  for (const state of ['none', 'waiting', 'expired', 'declined', 'barred', 'removed', 'busy', 'full', 'allowed', 'own']) {
    assert.doesNotMatch(JSON.stringify(view({ name: 'D', me, state })), /operator|moderator|crew|session/i, state);
  }
  assert.deepStrictEqual(R.target('#helper=123456&as=operator'), { kind: 'ask', id: '123456', as: 'operator' });
  assert.deepStrictEqual(R.target('#h=123456'), { kind: 'helper', id: '123456' });
  for (const bad of ['#helper=12345', '#helper=123456&as=owner', '#h=abc123']) assert.strictEqual(R.target(bad), null, bad);
  const app = 'greenroom.catalystappsail.in';
  assert.strictEqual(Home.helperScan('https://' + app + '/rooms/control/#helper=123456'), '/rooms/control/#helper=123456');
  for (const bad of ['https://evil.example/rooms/control/#helper=123456', 'https://' + app + '/present/#helper=123456', 'javascript:alert(1)#helper=123456', '123456']) assert.strictEqual(Home.helperScan(bad), '', bad);
});

test('the asking page with no account: a name and Ask to join, or sign in instead', () => {
  const { view } = require('../../short-link/site/rooms/helper.js');
  const first = view({ name: 'Design weekly', me: null, guest: true });
  assert.deepStrictEqual([first.title, first.text, first.press, first.nameField, first.signinInstead], ['Design weekly', 'Type your name and ask. The host lets you in.', 'Ask to join', true, true]);
  for (const state of ['waiting', 'declined', 'barred', 'removed', 'allowed']) {
    const v = view({ name: 'Design weekly', me: null, guest: true, state });
    assert.ok(!v.nameField && !v.signin, state);
  }
});

test('owner’s page: somebody with no account can be let in as either role, and is said to be not signed in', () => {
  const [card] = page({ door: door({ asks: [{ person: 'g_1', name: 'Asha', ask: 'a1', want: 'moderator', guest: true }] }) }).panel.wanting;
  assert.strictEqual(card.email, 'Not signed in');
  assert.deepStrictEqual(card.presses.map((x) => x.label), ['Moderator', 'Operator', 'Not now']);
});

// ---------- private messages with no account (day-27-one-chat)
test('private messages: a guest moderator sends, receives and reads again after a reload; other helpers and the recording page get nothing; a removed one cannot', async (t) => {
  const s = await service(t);
  const m = await s.mac();
  await m.connect();
  const code = await s.codeFor(m);
  const secret = (c) => c.repeat(64);
  const guest = async (name, c) => {
    const as = { as: 'moderator', name, guest: secret(c) };
    const call = (body) => s.call('POST', `/api/rooms/helper/${code}`, { headers: { 'x-greenroom': '1' }, body: { ...as, ...body } });
    s.ok(await call({ ask: true }));
    const a = s.ok(await m.helpers()).body.asks.find((x) => x.name === name);
    s.ok(await m.helpers({ answer: { person: a.person, ask: a.ask, role: 'moderator' } }));
    const sit = async () => s.ok(await call({ sit: true })).body.seat;
    return { seat: await sit(), sit };
  };
  const [sam, lee, kim] = [await guest('Sam', 'a'), await guest('Lee', 'b'), await guest('Kim', 'c')];
  const url = (seat, path, more = '') => `/api/cohost/${seat.code}/${path}?t=${seat.cohostToken}${more}`;
  const send = (seat, cid, to, text) => s.call('POST', url(seat, 'message'), { body: { cid, to, text } });
  const read = async (seat) => s.ok(await s.call('GET', url(seat, 'records', '&after=0'))).body.records.filter((r) => r.kind === 'message').map((r) => r.text);
  s.ok(await send(sam.seat, 'c1', 'host', 'sam to the host'));
  s.ok(await s.call('POST', `/api/cohost/${m.code}/message`, { headers: m.host, body: { cid: 'h1', to: sam.seat.id, text: 'the host to sam' } }));
  s.ok(await send(sam.seat, 'c2', lee.seat.id, 'sam to lee'));
  s.ok(await send(sam.seat, 'c2', lee.seat.id, 'sam to lee'));   // the same cid never makes two
  const mine = ['sam to the host', 'the host to sam', 'sam to lee'];
  assert.deepStrictEqual(await read(sam.seat), mine);
  assert.deepStrictEqual(await read(await sam.sit()), mine, 'after a reload');
  assert.deepStrictEqual(await read(lee.seat), ['sam to lee']);
  assert.deepStrictEqual(await read(kim.seat), []);
  // Nothing of it in the picture every page is sent, nor in the saved session for anybody who was not in it.
  s.later(2000);
  s.ok(await s.call('POST', `/api/cohost/${m.code}/state`, { headers: m.host, body: { rev: 1, state: { room: true, recording: false, can: ['chat'], chat: [{ id: 'x', name: 'Sam', text: 'sam to lee', at: 1, private: true }, { id: 'y', name: 'Maya', text: 'hello all', at: 2 }] } } }));
  const poll = s.ok(await s.call('GET', url(kim.seat, 'poll', '&rev=-1'))).body;
  assert.ok(!JSON.stringify(poll).includes('sam to'), 'the snapshot and poll');
  await m.save();
  const owner = s.ok(await s.call('GET', `/api/library/sessions/${m.id}`, { as: 'ada@x.org' })).body;
  assert.ok(!JSON.stringify(owner).includes('sam to lee'), 'two helpers’ lines are not the host’s');
  s.ok(await m.remove(lee.seat.id));
  assert.strictEqual((await send(lee.seat, 'c3', 'host', 'late')).status, 403);
  assert.strictEqual((await s.call('GET', url(lee.seat, 'records', '&after=0'))).status, 403);
  assert.strictEqual((await send(sam.seat, 'c4', lee.seat.id, 'late')).status, 404, 'nor be written to');
});

// Removal is remembered twice over; each memory is proved without the other.
async function seated(t) {
  const s = await service(t);
  const m = await s.mac();
  await m.connect();
  const code = await s.codeFor(m);
  s.ok(await s.ask(code));
  s.ok(await m.admit('asha@x.org'));
  const key = require('../appsail/ledger-rules').sessionKey(await s.store.getSession(m.audience));
  return { s, m, code, key, cohost: s.apps[0].modules.cohost };
}

test('removal remembered after the room’s roster is gone (the server’s room was made again)', async (t) => {
  const { s, m, code, key, cohost } = await seated(t);
  const seat = (await s.sit(code)).body.seat;
  s.ok(await m.remove(seat.id));
  await cohost.crewStore.purge(key);
  assert.strictEqual(state(await s.sit(code)), 'removed');
});

test('removal noticed even when nobody was told of it', async (t) => {
  const { s, m, code, key } = await seated(t);
  const seat = (await s.sit(code)).body.seat;
  await s.shared.del('hk:' + key);
  s.ok(await m.remove(seat.id));
  assert.strictEqual(state(await s.sit(code)), 'removed');
});

test('removed between the check and the seat: no token is handed out', async (t) => {
  const { s, m, code, cohost } = await seated(t);
  const real = cohost.joinInvited;
  cohost.joinInvited = async (o) => { const got = await real(o); s.ok(await m.remove(got.id)); return got; };
  const r = (await s.sit(code)).body;
  cohost.joinInvited = real;
  assert.deepStrictEqual([r.state, r.seat], ['removed', undefined]);
  assert.strictEqual((await m.crew()).length, 0);
});

// ---------- a yes at the door is LIVE control only: never the saved session or its recordings

// Every way into the saved session, asked as `who`: [name, status] each. A door helper must get what a stranger gets.
async function savedSession(s, m, who) {
  const u = '/api/library/sessions/' + m.id;
  const tries = [
    ['GET', u], ['PATCH', u, { title: 'mine now' }], ['POST', u + '/console', {}], ['GET', u + '/sections'], ['POST', u + '/share', { email: 'di@x.org', mode: 'edit' }],
    ['GET', u + '/invites'], ['POST', u + '/invites', { email: 'di@x.org', role: 'operator', send: false }],
    ['GET', u + '/package'], ['GET', u + '/package/direct'], ['POST', u + '/package/access', {}], ['GET', u + '/package/versions'], ['POST', u + '/package/versions', { doc: '{}' }],
    ['GET', u + '/package/renders'], ['POST', u + '/trash', {}], ['DELETE', u],
  ];
  const got = [];
  for (const [method, p, body] of tries) { const r = await s.call(method, p, { as: who, body }); got.push([method + ' ' + p, r.status]); }
  const list = (await s.call('GET', '/api/library/sessions', { as: who })).body.sessions;
  got.push(['listed', list.filter((x) => String(x.id) === m.id).length]);
  return got;
}
const strangerLike = async (s, m, when) => assert.deepStrictEqual(await savedSession(s, m, 'asha@x.org'), await savedSession(s, m, 'di@x.org'), when);
const people = async (s, m) => Object.fromEntries((await s.call('GET', '/api/library/sessions/' + m.id, { as: 'ada@x.org' })).body.people.map((p) => [p.email, p.role]));
const invite = async (s, m, role) => s.ok(await s.call('POST', `/api/library/sessions/${m.id}/invites`, { as: 'ada@x.org', body: { email: 'asha@x.org', role, send: false } })).body.invite.id;
const joinInvite = (s, id) => s.call('POST', `/api/invites/${id}/join`, { as: 'asha@x.org', body: {} });
const alive = async (s, seat) => (await s.call('GET', `/api/cohost/${seat.code}/knock?t=${seat.cohostToken}`)).body.state === 'allowed';
async function atTheDoor(s, m, role) {
  const code = await s.codeFor(m);
  s.ok(await s.ask(code));
  s.ok(await m.admit('asha@x.org', role));
  return { code, seat: (await s.sit(code)).body.seat };
}

test('a code operator cannot read, edit or download the saved session, while the room is open or after', async (t) => {
  const s = await service(t);
  const m = await s.mac();
  await m.connect();
  const { seat } = await atTheDoor(s, m, 'operator');
  assert.strictEqual(seat.role, 'operator');
  await strangerLike(s, m, 'while open');
  s.ok(await s.call('POST', `/api/cohost/${seat.code}/action?t=${seat.cohostToken}`, { body: { id: 'r1', rev: 0, type: 'record' } }));
  await m.save();
  await strangerLike(s, m, 'after End session saved the take');
  assert.deepStrictEqual(await people(s, m), { 'ada@x.org': 'owner' });
  await m.close();
  await m.save();
  await strangerLike(s, m, 'after the room closed');
  assert.deepStrictEqual(await people(s, m), { 'ada@x.org': 'owner' });
});

test('the seat dies with the room’s closing, even while the Mac’s session stays up, and does not come back with a new opening', async (t) => {
  const s = await service(t, { servers: 2 });
  const m = await s.mac();
  await m.connect();
  const { seat } = await atTheDoor(s, m, 'operator');
  assert.ok(await alive(s, seat));
  await m.close();
  assert.ok(!(await alive(s, seat)));
  assert.strictEqual((await s.call('POST', `/api/cohost/${seat.code}/action?t=${seat.cohostToken}`, { on: 1, body: { id: 'r2', rev: 0, type: 'record' } })).status, 403);
  assert.strictEqual((await m.crew()).length, 0);
  m.room = ROOM2; await m.here();
  assert.ok(!(await alive(s, seat)));
});

test('a Mac that vanished without closing: the door seat dies after two minutes', async (t) => {
  const s = await service(t);
  const m = await s.mac();
  await m.connect();
  const { seat } = await atTheDoor(s, m, 'moderator');
  assert.strictEqual(H.QUIET_MS, 120000);
  s.later(80000); await m.crew();
  assert.ok(await alive(s, seat), 'the longest a healthy Mac is silent: a 40 s call and a 30 s wait');
  s.later(60000); await m.crew();
  assert.ok(!(await alive(s, seat)));
});

test('an unused email invite keeps what it gives, after the door seat is removed', async (t) => {
  const s = await service(t);
  const m = await s.mac();
  await m.connect();
  const id = await invite(s, m, 'moderator');
  const { seat } = await atTheDoor(s, m, 'operator');
  await strangerLike(s, m, 'the invite is not joined yet');
  s.ok(await m.remove(seat.id));
  s.ok(await joinInvite(s, id));
  assert.strictEqual((await people(s, m))['asha@x.org'], 'crew');
});

test('a door seat, then the email invite: the saved session is the invite’s, not the door’s', async (t) => {
  for (const [invited, door, access] of [['moderator', 'operator', 'crew'], ['operator', 'moderator', 'editor']]) {
    const s = await service(t);
    const m = await s.mac();
    await m.connect();
    const id = await invite(s, m, invited);
    const { seat } = await atTheDoor(s, m, door);
    const joined = s.ok(await joinInvite(s, id)).body;
    assert.strictEqual(joined.id, seat.id);
    assert.strictEqual('keeps' in joined, false, 'the invite answer is as it was');
    assert.strictEqual((await people(s, m))['asha@x.org'], access, invited);
    await m.save();
    assert.strictEqual((await people(s, m))['asha@x.org'], access, invited + ', after End');
    await m.close();
    assert.strictEqual((await people(s, m))['asha@x.org'], undefined, invited + ', after close: joining gives nothing that lasts');
    assert.ok(await alive(s, { code: seat.code, cohostToken: joined.cohostToken }), 'an invite’s seat does not die with the door');
  }
});

test('the email invite first, then the door: nothing the invite gave changes', async (t) => {
  const s = await service(t);
  const m = await s.mac();
  await m.connect();
  const joined = s.ok(await joinInvite(s, await invite(s, m, 'moderator'))).body;
  const before = await savedSession(s, m, 'asha@x.org');
  const { seat } = await atTheDoor(s, m, 'operator');
  assert.deepStrictEqual([seat.id, seat.role], [joined.id, 'operator'], 'the host’s pick at the door, for this visit');
  assert.deepStrictEqual(await savedSession(s, m, 'asha@x.org'), before);
  await m.close();
  assert.strictEqual((await people(s, m))['asha@x.org'], undefined, 'the room is over: what joining made is gone');
  assert.ok(await alive(s, seat));
});

test('an open stream of a door seat is ended when its Mac has been gone too long', async (t) => {
  const s = await service(t);
  const m = await s.mac();
  await m.connect();
  const { seat } = await atTheDoor(s, m, 'operator');
  const port = s.base(0);
  const res = await fetch(`${port}/api/cohost/${seat.code}/stream?t=${seat.cohostToken}`);
  assert.strictEqual(res.status, 200);
  const reader = res.body.getReader();
  let text = '';
  const read = (async () => { for (;;) { const { done, value } = await reader.read(); if (done) return true; text += Buffer.from(value).toString(); } })();
  s.later(H.QUIET_MS + 60000); await m.crew();
  await s.apps[0].tick();
  assert.strictEqual(await Promise.race([read, new Promise((ok) => setTimeout(ok, 2000, false))]), true);
  assert.match(text, /event: bye/);
});

test('a Mac that goes quiet altogether is out of reach, not closed: nobody is told the room closed or that they were removed', async (t) => {
  const s = await service(t);
  const m = await s.mac();
  await m.connect();
  const code = s.ok(await m.helpers()).body.code;
  const { seat } = await atTheDoor(s, m, 'operator');
  const res = await fetch(`${s.base(0)}/api/cohost/${seat.code}/stream?t=${seat.cohostToken}`);
  const reader = res.body.getReader();
  let text = '';
  const read = (async () => { for (;;) { const { done, value } = await reader.read(); if (done) return true; text += Buffer.from(value).toString(); } })();
  s.later(H.QUIET_MS + 30000);
  await s.apps[0].tick();
  assert.strictEqual(await Promise.race([read, new Promise((ok) => setTimeout(ok, 300, false))]), false, 'the stream stays');
  assert.doesNotMatch(text, /event: bye/);
  const press = await s.call('POST', `/api/cohost/${seat.code}/action?t=${seat.cohostToken}`, { body: { id: 'q1', rev: 0, type: 'record' } });
  assert.deepStrictEqual([press.status, press.body.away], [503, true]);
  assert.strictEqual((await s.call('GET', `/api/cohost/${seat.code}/poll?t=${seat.cohostToken}`)).status, 503);
  const look = await s.call('GET', `/api/rooms/helper/${code}`);
  assert.deepStrictEqual([look.status, look.body.away], [503, true], 'its code is not a wrong one');
  s.ok(await m.close());
  assert.strictEqual((await s.call('GET', `/api/rooms/helper/${code}`)).status, 404);
  await reader.cancel();
});

const leave = (s, seat) => s.call('POST', `/api/cohost/${seat.code}/leave?t=${seat.cohostToken}`, {});

test('Leave frees the seat, once or twice, bars nobody, and they ask again as usual', async (t) => {
  for (const servers of [1, 2]) {
    const s = await service(t, { servers });
    const m = await s.mac();
    await m.connect();
    const code = s.ok(await m.helpers()).body.code;
    const { seat } = await atTheDoor(s, m, 'operator');
    s.ok(await leave(s, seat));
    s.ok(await leave(s, seat));
    assert.strictEqual((await m.crew()).length, 0);
    assert.ok(!(await alive(s, seat)));
    const snap = s.ok(await m.helpers()).body;
    assert.deepStrictEqual([snap.removed, snap.joining, snap.operatorFree], [[], [], true]);
    assert.strictEqual(s.ok(await s.ask(code, 'asha@x.org')).body.state, 'waiting');   // asking again waits for a yes, as the first time
    const again = await atTheDoor(s, m, 'operator');
    assert.ok(await alive(s, again.seat));
  }
});

test('a tab that is shut is shown as not connected, comes back by a reload, and is freed after two minutes', async (t) => {
  const s = await service(t);
  const m = await s.mac();
  await m.connect();
  const { seat } = await atTheDoor(s, m, 'moderator');
  const open = async () => {
    const stop = new AbortController();
    const res = await fetch(`${s.base(0)}/api/cohost/${seat.code}/stream?t=${seat.cohostToken}`, { signal: stop.signal });
    assert.strictEqual(res.status, 200);
    await res.body.getReader().read();
    return async () => { stop.abort(); await new Promise((ok) => setTimeout(ok, 100)); };
  };
  let shut = await open();
  await shut();
  assert.deepStrictEqual((await m.crew()).map((c) => c.connected), [false]);
  s.later(100000); await m.here(); await s.apps[0].tick();
  shut = await open();   // a reload
  s.later(60000); await m.here(); await s.apps[0].tick();
  assert.strictEqual((await m.crew()).length, 1);
  await shut();
  s.later(125000); await m.here(); await m.crew(); await s.apps[0].tick();
  assert.strictEqual((await m.crew()).length, 0);
  assert.deepStrictEqual(s.ok(await m.helpers()).body.removed, []);
});

// Gap 1 (n4): a phone locked for two minutes. The seat may go; the host's yes does not.
async function awayFor(s, m, seat) {
  const stop = new AbortController();
  const res = await fetch(`${s.base(0)}/api/cohost/${seat.code}/stream?t=${seat.cohostToken}`, { signal: stop.signal });
  await res.body.getReader().read();
  stop.abort(); await new Promise((ok) => setTimeout(ok, 100));
  s.later(125000); await m.here(); await s.apps[0].tick();
}
test('away for two minutes: the place goes, the yes stays for the life of the room', async (t) => {
  const s = await service(t);
  const m = await s.mac();
  await m.connect();
  const { code, seat } = await atTheDoor(s, m, 'moderator');
  await awayFor(s, m, seat);
  assert.strictEqual((await m.crew()).length, 0);
  const snap = s.ok(await m.helpers()).body;
  assert.deepStrictEqual([snap.joining, snap.removed, snap.asks], [[], [], []]);
  const back = s.ok(await s.sit(code)).body;
  assert.deepStrictEqual([back.state, back.seat && back.seat.role], ['in', 'moderator']);
});

// The host can always take away what they gave: somebody away is listed, and Remove ends their yes.
test('away: the host sees them with their role, and Remove takes the yes for good', async (t) => {
  const s = await service(t);
  const m = await s.mac();
  await m.connect();
  const { code, seat } = await atTheDoor(s, m, 'moderator');
  assert.deepStrictEqual(s.ok(await m.helpers()).body.away, [], 'in the room is not away');
  await awayFor(s, m, seat);
  const [gone, ...more] = s.ok(await m.helpers()).body.away;
  assert.deepStrictEqual([more.length, gone.role, gone.name], [0, 'moderator', 'asha']);
  const after = s.ok(await m.helpers({ cancel: gone.person })).body;
  assert.deepStrictEqual([after.away, after.removed.length], [[], 1]);
  assert.strictEqual(s.ok(await s.sit(code)).body.state, 'removed');
  const next = s.ok(await m.helpers({ newCode: true })).body.code;
  assert.strictEqual(s.ok(await s.ask(next)).body.state, 'waiting', 'they ask again');
});

test('away, and the host had changed their role: they come back with the new one', async (t) => {
  const s = await service(t);
  const m = await s.mac();
  await m.connect();
  const { code, seat } = await atTheDoor(s, m, 'moderator');
  s.ok(await s.call('POST', `/api/cohost/${seat.code}/role`, { headers: m.host, body: { id: seat.id, role: 'operator' } }));
  await awayFor(s, m, seat);
  assert.strictEqual(s.ok(await s.sit(code)).body.seat.role, 'operator');
});

test('an away operator holds no place; when both are taken by then they come back as a moderator and are told', async (t) => {
  const s = await service(t);
  const m = await s.mac();
  await m.connect();
  const { code, seat } = await atTheDoor(s, m, 'operator');
  await awayFor(s, m, seat);
  assert.strictEqual(s.ok(await m.helpers()).body.operatorFree, true);
  for (const who of ['bo@x.org', 'cy@x.org']) {
    s.ok(await s.ask(code, who));
    s.ok(await m.admit(who, 'operator'));
    assert.strictEqual(s.ok(await s.sit(code, who)).body.seat.role, 'operator');
  }
  const back = s.ok(await s.sit(code)).body.seat;
  assert.deepStrictEqual([back.role, back.notice], ['moderator', 'Operator seats are full. You joined as a moderator.']);
});

// A new code means "nobody else": whoever is away at that moment asks again; whoever is in the room stays.
const drops = async (s, seat) => {
  const stop = new AbortController();
  const res = await fetch(`${s.base(0)}/api/cohost/${seat.code}/stream?t=${seat.cohostToken}`, { signal: stop.signal });
  await res.body.getReader().read();
  return async () => { stop.abort(); await new Promise((ok) => setTimeout(ok, 100)); };
};
for (const [when, freed] of [['their place already freed', true], ['only just gone', false]]) {
  test('a new code forgets the yes of somebody away, ' + when, async (t) => {
    const s = await service(t);
    const m = await s.mac();
    await m.connect();
    const { code, seat } = await atTheDoor(s, m, 'moderator');
    if (freed) await awayFor(s, m, seat); else await (await drops(s, seat))();
    const next = s.ok(await m.helpers({ newCode: true })).body.code;
    assert.ok(!(await alive(s, seat)));
    assert.strictEqual((await s.sit(code)).body.seat, undefined);
    assert.strictEqual((await m.crew()).length, 0);
    assert.strictEqual(s.ok(await s.ask(next)).body.state, 'waiting');
  });
}

test('a new code keeps who is in the room, and their yes through a later lock', async (t) => {
  const s = await service(t);
  const m = await s.mac();
  await m.connect();
  const { code, seat } = await atTheDoor(s, m, 'moderator');
  const shut = await drops(s, seat);
  s.ok(await m.helpers({ newCode: true }));
  assert.ok(await alive(s, seat));
  await shut();
  s.later(125000); await m.here(); await s.apps[0].tick();
  assert.strictEqual(s.ok(await s.sit(code)).body.state, 'in');
});

test('removed while away, or just before: their page coming back undoes nothing, new code or not', async (t) => {
  const s = await service(t);
  const m = await s.mac();
  await m.connect();
  const { code, seat } = await atTheDoor(s, m, 'moderator');
  await (await drops(s, seat))();
  s.ok(await m.remove(seat.id));
  s.later(125000); await m.here(); await s.apps[0].tick();
  assert.strictEqual(s.ok(await s.sit(code)).body.state, 'removed');
  assert.strictEqual((await m.crew()).length, 0);
  const next = s.ok(await m.helpers({ newCode: true })).body.code;
  assert.strictEqual((await s.sit(code)).body.seat, undefined);
  assert.strictEqual((await s.sit(next)).body.seat, undefined);
  assert.strictEqual((await m.crew()).length, 0);
});

// A locked phone and a Remove can arrive together: whatever remembers the away never writes over the removal.
test('a Remove that lands while the away is being noted holds', async (t) => {
  const s = await service(t);
  const m = await s.mac();
  await m.connect();
  const { code, seat } = await atTheDoor(s, m, 'moderator');
  const shut = await drops(s, seat);
  await shut();
  const put = s.shared.put;
  let removed = null;
  s.shared.put = async (k, v, o) => {
    if (!removed && (k.startsWith('hw:') || (k.startsWith('hd:') && v.sat))) { removed = m.remove(seat.id); await removed; }   // the noting waits while the Remove runs
    return put.call(s.shared, k, v, o);
  };
  s.later(125000); await m.here(); await s.apps[0].tick();
  s.shared.put = put;
  assert.ok(removed && (await removed).status === 200, 'the Remove went through in the middle');
  assert.strictEqual(s.ok(await s.sit(code)).body.state, 'removed');
});

test('the yes still ends: Leave, Remove and the closed room', async (t) => {
  const s = await service(t);
  const m = await s.mac();
  await m.connect();
  const { code, seat } = await atTheDoor(s, m, 'moderator');
  s.ok(await m.remove(seat.id));
  assert.strictEqual(s.ok(await s.sit(code)).body.state, 'removed');
  s.ok(await m.close());
  assert.strictEqual((await s.sit(code)).status, 404);
});

// ---------- the owner's own control page (site/rooms): the door card
const R = require('../../short-link/site/rooms/rules.js');
const page = (o = {}) => R.view({ state: { room: true, sessionName: 'Design weekly', cameras: [], presenter: {}, slideCards: [], questions: [] }, room: null, roomAt: 0, role: 'operator', own: true, owner: true, narrow: true, chatSeen: '', mac: true, live: true, cohosts: [], myId: 'me', pending: {}, heard: [], notes: {}, panel: 'people', lastCamera: '', now: 1, ...o });
const door = (o = {}) => ({ operatorFree: true, asks: [{ person: '2001', name: 'Asha Rao', email: 'asha@x.org', ask: 'a1', want: '' }], ...o });

test('owner’s page: the card says who, is counted on People, and favours neither role', () => {
  for (const [want, labels] of ['', 'moderator', 'operator'].map((w) => [w, ['Moderator', 'Operator', 'Not now']])) {
    const v = page({ door: door({ asks: [{ ...door().asks[0], want }] }) });
    const [card] = v.panel.wanting;
    assert.deepStrictEqual([card.name, card.line, card.email], ['Asha Rao', 'wants to help', 'asha@x.org']);
    assert.deepStrictEqual(card.presses.map((x) => x.label), labels, want);
    assert.deepStrictEqual(card.presses.map((x) => x.kind), ['main', 'main', 'wayOut']);
    assert.deepStrictEqual(card.presses.map((x) => [x.type, x.args.person, x.args.ask]), labels.map(() => ['helperAnswer', '2001', 'a1']));
    assert.deepStrictEqual(card.presses.map((x) => x.args.role).sort(), ['moderator', 'no', 'operator']);
    assert.strictEqual(v.tabs.find((b) => b.id === 'people').count, 1);
  }
});

test('owner’s page: no Operator when both places are taken; a waiting press cannot be pressed twice', () => {
  const full = page({ door: door({ operatorFree: false, asks: [{ ...door().asks[0], want: 'operator' }] }) });
  assert.deepStrictEqual(full.panel.wanting[0].presses.map((x) => x.label), ['Moderator', 'Not now']);
  const key = page({ door: door() }).panel.wanting[0].presses[0].key;
  const sent = page({ door: door(), pending: { x: { key } } }).panel.wanting[0].presses;
  assert.deepStrictEqual(sent.map((x) => x.disabled), [true, false, false]);
});

test('only the owner’s own page shows the card, whatever it is handed', () => {
  for (const o of [{ owner: false }, { own: false }, { own: false, owner: false, role: 'moderator' }, { owner: false, role: 'operator' }]) {
    const v = page({ ...o, door: door() });
    const people = (v.cards || [v.panel]).find((p) => p.id === 'people');
    assert.ok(!(people.wanting || []).length, JSON.stringify(o));
    assert.ok(!people.count && !v.tabs.some((b) => b.id === 'people' && b.count), JSON.stringify(o));
  }
});

test('the owner’s page looks without making a code; the asks reach it and nobody else', async (t) => {
  const s = await service(t);
  const m = await s.mac();
  await m.connect();
  const own = (body, as = 'ada@x.org') => s.call('POST', '/api/rooms/helpers', { as, body: { room: m.room, peek: true, ...body } });
  const before = s.ok(await own()).body;
  assert.deepStrictEqual([before.asks, before.code, before.link], [[], undefined, undefined], 'looking makes no code');
  const code = await s.codeFor(m);
  s.ok(await s.ask(code, 'asha@x.org', { as: 'operator' }));
  assert.strictEqual(s.ok(await own()).body.asks[0].email, 'asha@x.org');
  // A moderator and an operator who are in, and the person asking: not their room, and no name in any answer they get.
  for (const [who, role] of [['bo@x.org', 'moderator'], ['cy@x.org', 'operator']]) {
    s.ok(await s.ask(code, who));
    s.ok(await m.admit(who, role));
  }
  for (const who of ['bo@x.org', 'cy@x.org', 'asha@x.org']) {
    const r = await own({}, who);
    assert.deepStrictEqual([r.status, /asha|Asha/.test(JSON.stringify(r.body))], [404, false], who);
    const seat = (await s.sit(code, who)).body.seat;
    if (!seat) continue;
    const seen = [await s.call('GET', `/api/cohost/${m.code}/poll?t=${seat.cohostToken}&rev=-1`), await s.call('GET', `/api/cohost/${m.code}/records?t=${seat.cohostToken}&after=0`)];
    for (const x of seen) assert.ok(x.status === 200 && !JSON.stringify(x.body).includes('asha@x.org'), who + ' was told of the ask');
  }
});

// ---------- review n2-V13
const press = (s, m, seat, personId, id) => s.call('POST', `/api/cohost/${seat.code}/action?t=${seat.cohostToken}`, { body: { id, rev: ++rev, type: 'removePerson', personId } });
let rev = 100;
const roomWith = async (s, m, ...seats) => {
  s.later(2000);
  s.ok(await s.call('POST', `/api/cohost/${m.code}/state`, { headers: m.host, body: { rev: ++rev, state: { room: true, recording: false, can: ['remove'], people: seats.map(([x, role]) => ({ id: 'crew:' + x.id, name: 'x', role, remove: true })) } } }));
};
const invited = async (s, m, email, role) => s.ok(await s.call('POST', `/api/library/sessions/${m.id}/invites`, { as: 'ada@x.org', body: { email, role, send: false } })).body.invite.id;
const join = (s, id, email) => s.call('POST', `/api/invites/${id}/join`, { as: email, body: {} });
const inviteStates = async (s, m) => Object.fromEntries(s.ok(await s.call('GET', `/api/library/sessions/${m.id}/invites`, { as: 'ada@x.org' })).body.invites.map((i) => [i.email, i.state]));
const tickAll = async (s) => { await new Promise((r) => setTimeout(r, 30)); for (const a of s.apps) await a.tick(); };

test('5: once closed, the room reads closed, and a door seat stops even when the list of seats lost it', async (t) => {
  const s = await service(t);
  const m = await s.mac();
  await m.connect();
  const { seat } = await atTheDoor(s, m, 'operator');
  await s.shared.del('hi:1001:' + m.room);
  s.ok(await m.close());
  assert.ok(!(await alive(s, seat)));
});

// Two invited people in the room: bo presses Remove on cy.
const boRemovesCy = async (s, boRole, cyRole = 'moderator') => {
  const m = await s.mac();
  await m.connect();
  const ids = { bo: await invited(s, m, 'bo@x.org', boRole), cy: await invited(s, m, 'cy@x.org', cyRole) };
  const bo = s.ok(await join(s, ids.bo, 'bo@x.org')).body, cy = s.ok(await join(s, ids.cy, 'cy@x.org')).body;
  await roomWith(s, m, [cy, cyRole]);
  return { m, ids, bo, cy };
};

test('4: a moderator or operator who removes an invited helper does not revoke the invite; the helper stays out', async (t) => {
  for (const role of ['moderator', 'operator']) {
    const s = await service(t);
    const { m, ids, bo, cy } = await boRemovesCy(s, role);
    s.ok(await press(s, m, bo, 'crew:' + cy.id, 'a1'));
    s.ok(await m.remove(cy.id));
    await tickAll(s);
    assert.strictEqual((await inviteStates(s, m))['cy@x.org'], 'joined', role);
    assert.strictEqual((await people(s, m))['cy@x.org'], 'crew', 'what the invite gave stays');
    const again = await join(s, ids.cy, 'cy@x.org');
    assert.deepStrictEqual([again.status, /removed you/.test(again.body.error)], [403, true], role);
  }
});

test('4: the owner lets them in again: by a helper code yes, by “let back”, or by inviting again', async (t) => {
  for (const way of ['code', 'letBack', 'invite']) {
    const s = await service(t);
    const { m, ids, bo, cy } = await boRemovesCy(s, 'moderator');
    const code = await s.codeFor(m);
    s.ok(await press(s, m, bo, 'crew:' + cy.id, 'a1'));
    s.ok(await m.remove(cy.id));
    let id = ids.cy;
    if (way === 'code') {
      const next = await s.codeFor(m, { newCode: true });
      s.ok(await s.ask(next, 'cy@x.org'));
      s.ok(await m.admit('cy@x.org', 'moderator'));
      assert.strictEqual(state(await s.sit(next, 'cy@x.org')), 'in');
    } else if (way === 'letBack') {
      assert.ok(s.ok(await m.helpers()).body.removed.some((x) => x.email === 'cy@x.org'));
      s.ok(await m.helpers({ letBack: '2003' }));
    } else id = await invited(s, m, 'cy@x.org', 'moderator');
    s.ok(await join(s, id, 'cy@x.org'));
    assert.ok(code);
  }
});

test('4: the owner’s Remove still revokes: on the Mac, and on their own page', async (t) => {
  for (const way of ['mac', 'page', 'after a refused press']) {
    const s = await service(t);
    const { m, ids, bo, cy } = await boRemovesCy(s, 'moderator');
    if (way === 'page') {
      const own = s.ok(await s.call('POST', `/api/library/sessions/${m.id}/console`, { as: 'ada@x.org', body: {} })).body;
      s.ok(await press(s, m, bo, 'crew:' + cy.id, 'a1'));
      s.ok(await press(s, m, own, 'crew:' + cy.id, 'a2'));
    } else if (way === 'after a refused press') {
      s.ok(await press(s, m, bo, 'crew:' + cy.id, 'a1'));
      s.ok(await s.call('POST', `/api/cohost/${m.code}/ack`, { headers: m.host, body: { id: 'a1', ok: false, error: 'no' } }));
    }
    s.ok(await m.remove(cy.id));
    await tickAll(s);
    assert.strictEqual((await inviteStates(s, m))['cy@x.org'], undefined, way + ': revoked invites are not listed');
    assert.strictEqual((await join(s, ids.cy, 'cy@x.org')).body.cohostToken, undefined, way);
  }
});

test('4: a code helper a moderator removes stays out until let back', async (t) => {
  const s = await service(t);
  const m = await s.mac();
  await m.connect();
  const bo = s.ok(await join(s, await invited(s, m, 'bo@x.org', 'moderator'), 'bo@x.org')).body;
  const { code, seat } = await atTheDoor(s, m, 'moderator');
  await roomWith(s, m, [seat, 'moderator']);
  s.ok(await press(s, m, bo, 'crew:' + seat.id, 'a1'));
  s.ok(await m.remove(seat.id));
  assert.strictEqual(state(await s.ask(code)), 'removed');
  assert.ok(!(await alive(s, seat)));
});

test('6a: an invited person who asks by code takes the role picked at the door; the invite keeps its own', async (t) => {
  for (const [asInvited, picked, access] of [['moderator', 'operator', 'crew'], ['operator', 'moderator', 'editor']]) {
    const s = await service(t);
    const m = await s.mac();
    await m.connect();
    const id = await invited(s, m, 'asha@x.org', asInvited);
    s.ok(await join(s, id, 'asha@x.org'));
    const { seat, code } = await atTheDoor(s, m, picked);
    assert.strictEqual(seat.role, picked);
    assert.strictEqual(s.ok(await join(s, id, 'asha@x.org')).body.role, picked, 'for this visit');
    await m.save();
    assert.strictEqual((await people(s, m))['asha@x.org'], access);
    assert.strictEqual(s.ok(await s.call('GET', `/api/library/sessions/${m.id}/invites`, { as: 'ada@x.org' })).body.invites[0].role, asInvited);
    // The host changes the role later: a reload keeps the host’s latest.
    s.ok(await s.call('POST', `/api/cohost/${m.code}/role`, { headers: m.host, body: { id: seat.id, role: asInvited } }));
    assert.strictEqual((await s.sit(code)).body.seat.role, asInvited);
  }
});

test('6a: the two operator places hold', async (t) => {
  const s = await service(t);
  const m = await s.mac();
  await m.connect();
  const id = await invited(s, m, 'asha@x.org', 'moderator');
  s.ok(await join(s, id, 'asha@x.org'));
  for (const e of ['bo@x.org', 'cy@x.org']) s.ok(await join(s, await invited(s, m, e, 'operator'), e));
  const code = await s.codeFor(m);
  s.ok(await s.ask(code));
  const r = s.ok(await m.helpers()).body;
  assert.strictEqual(r.operatorFree, false);
  assert.strictEqual((await m.helpers({ answer: { person: r.asks[0].person, ask: r.asks[0].ask, role: 'operator' } })).status, 409);
});

// ---------- 2: Control from the web switched off while the room stays open
const openList = async (s) => {
  const full = s.ok(await s.call('GET', '/api/rooms/open', { as: 'ada@x.org' })).body.open;
  const light = s.ok(await s.call('GET', '/api/rooms/open?light=1', { as: 'ada@x.org' })).body.open;
  return [full.length, light.length];
};
const off = (m, s) => s.call('POST', '/api/rooms/here', { headers: m.headers, body: { room: m.room, closed: true, off: true } });
const notAllow = (m, s, allow = false) => s.call('POST', `/api/cohost/${m.code}/owner-control`, { headers: m.host, body: { allow } });
const console_ = (m, s) => s.call('POST', `/api/library/sessions/${m.id}/console`, { as: 'ada@x.org', body: {} });
const control = (m, s) => s.call('POST', `/api/rooms/${m.room}/control`, { as: 'ada@x.org', body: {} });
const OFF = 'The Mac turned off control from the web for this session.';
const connected = async (t) => {
  const s = await service(t);
  const m = await s.mac();
  await m.connect();
  s.ok(await s.call('POST', `/api/cohost/${m.code}/state`, { headers: m.host, body: { rev: 1, state: { room: true, recording: false } } }));
  assert.deepStrictEqual(await openList(s), [1, 1]);
  return { s, m };
};

test('2: switched off, whichever message arrives: the room leaves Open now and an old card gets a plain sentence', async (t) => {
  for (const sent of [['today', async (m, s) => { await m.close(); await notAllow(m, s); }], ['off only', off], ['owner-control only', async (m, s) => { await notAllow(m, s); s.later(41000); }]]) {
    const { s, m } = await connected(t);
    await sent[1](m, s);
    assert.deepStrictEqual(await openList(s), [0, 0], sent[0]);
    const c = await console_(m, s);
    assert.deepStrictEqual([c.status, c.body.error], [403, OFF], sent[0]);
  }
  const { s, m } = await connected(t);
  const own = s.ok(await console_(m, s)).body;
  await off(m, s);
  assert.ok((await s.call('GET', `/api/cohost/${m.code}/poll?t=${own.cohostToken}&rev=-1`)).status >= 400, 'the owner’s open page is ended even if only this arrives');
  const c = await control(m, s);
  assert.deepStrictEqual([c.status, c.body.error], [403, OFF]);
  const other = await s.call('POST', `/api/rooms/${m.room}/control`, { as: 'bo@x.org', body: {} });
  assert.strictEqual(other.status, 404);
});

test('2: switched on again, and a room simply closed, are as before', async (t) => {
  const { s, m } = await connected(t);
  await off(m, s);
  await notAllow(m, s);
  m.room = ROOM2;
  await notAllow(m, s, true);
  s.ok(await m.here({ session: m.id }));
  assert.deepStrictEqual(await openList(s), [1, 1]);
  s.ok(await console_(m, s));
  await m.close();
  s.ok(await console_(m, s));
  assert.strictEqual((await openList(s))[0], 1, 'a connected session stays listed after a plain close, as before');
});

test('2: the control page’s words for it', () => {
  const w = R.waiting({ status: 403, body: { error: OFF } }, 0);
  assert.deepStrictEqual([w.view, w.title, w.text], ['stop', 'Control from the web is off', 'It was turned off on the Mac.']);
});

test('a yes without a seat is listed as joining, and New code cancels it and frees the operator place', async (t) => {
  const s = await service(t);
  const m = await s.mac();
  await m.connect();
  const code = await s.codeFor(m);
  for (const who of ['asha@x.org', 'bo@x.org']) { await s.ask(code, who); s.ok(await m.admit(who, 'operator')); }
  let l = s.ok(await m.helpers()).body;
  assert.deepStrictEqual(l.joining.map((j) => [j.person, j.email, j.role]).sort(), [['2001', 'asha@x.org', 'operator'], ['2002', 'bo@x.org', 'operator']]);
  assert.strictEqual(l.operatorFree, false);
  assert.strictEqual(state(await s.sit(code, 'bo@x.org')), 'in');
  l = s.ok(await m.helpers()).body;
  assert.deepStrictEqual(l.joining.map((j) => j.person), ['2001'], 'seated, no longer joining');
  const next = s.ok(await m.helpers({ newCode: true })).body;
  assert.deepStrictEqual([next.joining, next.operatorFree], [[], true]);
  assert.deepStrictEqual((await s.sit(code, 'asha@x.org')).body, NOPE, 'the old code seats nobody who was not in');
  assert.strictEqual(state(await s.sit(next.code, 'asha@x.org')), 'none');
  assert.strictEqual(state(await s.sit(code, 'bo@x.org')), 'in', 'who is in stays in');
});

test('cancel takes back a yes, seated or not, and they can be let ask again', async (t) => {
  const s = await service(t);
  const m = await s.mac();
  await m.connect();
  const code = await s.codeFor(m);
  await s.ask(code); s.ok(await m.admit('asha@x.org', 'operator'));
  let l = s.ok(await m.helpers({ cancel: '2001' })).body;
  assert.deepStrictEqual([l.joining, l.operatorFree, l.removed.map((r) => r.person)], [[], true, ['2001']]);
  assert.strictEqual(state(await s.sit(code)), 'removed');
  assert.strictEqual((await m.crew()).length, 0);
  s.ok(await m.helpers({ letBack: '2001' }));
  await s.ask(code); s.ok(await m.admit('asha@x.org'));
  const seat = (await s.sit(code)).body.seat;
  l = s.ok(await m.helpers({ cancel: '2001' })).body;
  assert.strictEqual(state(await s.sit(code)), 'removed', 'a seat made just before the press goes too');
  assert.notStrictEqual((await s.call('GET', `/api/cohost/${seat.code}/knock?t=${seat.cohostToken}`)).body.state, 'allowed');
  assert.strictEqual((await m.crew()).length, 0);
});

test('a yes not yet seated can be answered again, and the helper can ask again', async (t) => {
  const s = await service(t);
  const m = await s.mac();
  const code = await s.codeFor(m);
  await s.ask(code);
  const [a] = s.ok(await m.helpers()).body.asks;
  s.ok(await m.helpers({ answer: { person: a.person, ask: a.ask, role: 'moderator' } }));
  s.ok(await m.helpers({ answer: { person: a.person, ask: a.ask, role: 'moderator' } }));
  let l = s.ok(await m.helpers({ answer: { person: a.person, ask: a.ask, role: 'operator' } })).body;
  assert.strictEqual(l.joining[0].role, 'operator');
  l = s.ok(await m.helpers({ answer: { person: a.person, ask: a.ask, role: 'no' } })).body;
  assert.deepStrictEqual(l.joining, []);
  assert.strictEqual(state(await s.sit(code)), 'declined');
  await s.ask(code, 'bo@x.org'); s.ok(await m.admit('bo@x.org'));
  assert.strictEqual(state(await s.ask(code, 'bo@x.org')), 'allowed', 'a plain ask does not undo a yes');
  assert.strictEqual(state(await s.ask(code, 'bo@x.org', { again: true })), 'waiting');
  l = s.ok(await m.helpers()).body;
  assert.deepStrictEqual([l.joining, l.asks.map((x) => x.email)], [[], ['bo@x.org']]);
});

test('the helper’s page does not wait for ever for the Mac', () => {
  const { view } = require('../../short-link/site/rooms/helper.js');
  const s = { name: 'Design weekly', me: { email: 'asha@x.org' }, state: 'allowed', ready: false };
  assert.match(view(s).text, /Opening the room/);
  assert.ok(!view(s).press);
  const slow = view({ ...s, slow: true });
  assert.match(slow.text, /couldn’t let you in yet/);
  assert.deepStrictEqual([slow.press, slow.again], ['Ask again', true]);
});

// ---------- night 3, L2 finding 4: a room's helper invited by email lands on the rooms page, which takes the seat again by the invite's id

test('L2-4: the seat from the email link is taken over by the rooms page: same seat, one helper; wrong account, revoked and closed get none', async (t) => {
  const J = require('../../short-link/site/join/rules.js');
  const R = require('../../short-link/site/rooms/rules.js');
  for (const role of ['moderator', 'operator']) {
    const s = await service(t);
    const m = await s.mac();
    await m.connect();
    const made = async (email) => s.ok(await s.call('POST', `/api/library/sessions/${m.id}/invites`, { as: 'ada@x.org', body: { email, role, send: false, room: true } })).body.invite;
    const inv = await made('asha@x.org');
    assert.match(inv.link, /#i=[0-9a-f]{64}&room=1$/);
    const token = J.parseHash(inv.link.slice(inv.link.indexOf('#')));
    const first = s.ok(await s.call('POST', `/api/invite/${token}/join`, { as: 'asha@x.org', body: { room: true } })).body;
    const href = J.helperPage(true, first.invite);
    assert.strictEqual(href, '/rooms/control/#i=' + first.invite);
    const target = R.target(href.slice(href.indexOf('#')));
    assert.deepStrictEqual(target, { kind: 'help', id: String(inv.id) });
    // What net.seat sends for that page, and again after a reload.
    for (let i = 0; i < 2; i++) {
      const seat = s.ok(await s.call('POST', `/api/invites/${target.id}/join`, { as: 'asha@x.org', body: {} })).body;
      assert.deepStrictEqual([seat.id, seat.role, seat.code], [first.id, role, first.code]);
      assert.ok(await alive(s, seat));
    }
    assert.strictEqual((await m.crew()).length, 1);
    // Signed out, and another account with the forwarded page address.
    assert.strictEqual((await s.call('POST', `/api/invites/${target.id}/join`, { body: {} })).status, 401);
    const wrong = await s.call('POST', `/api/invites/${target.id}/join`, { as: 'bo@x.org', body: {} });
    assert.deepStrictEqual([wrong.status, wrong.body.cohostToken], [404, undefined]);
    // Withdrawn before they joined.
    const gone = await made('cy@x.org');
    s.ok(await s.call('POST', `/api/library/sessions/${m.id}/invites/${gone.id}/revoke`, { as: 'ada@x.org', body: {} }));
    const revoked = await s.call('POST', `/api/invites/${gone.id}/join`, { as: 'cy@x.org', body: {} });
    assert.deepStrictEqual([revoked.status, revoked.body.cohostToken], [409, undefined]);
    // Removed by the host.
    s.ok(await m.remove(first.id));
    await tickAll(s);
    assert.strictEqual((await s.call('POST', `/api/invites/${target.id}/join`, { as: 'asha@x.org', body: {} })).body.cohostToken, undefined);
    // The room closed: its session is ended.
    const later = await made('di@x.org');
    await m.save();
    const closed = await s.call('POST', `/api/invites/${later.id}/join`, { as: 'di@x.org', body: {} });
    assert.deepStrictEqual([closed.status, closed.body.cohostToken], [409, undefined]);
    assert.strictEqual(R.refusal(closed.status, closed.body, false).title, 'This room isn\u2019t open');
  }
});

// ---------- night 3, L2 finding 8: an ended room's code is said without "session"

test('L2-8: an ended code says it was a room’s; an everyday session’s answer is as before', async (t) => {
  const s = await service(t);
  for (const room of [true, false]) {
    const made = s.ok(await s.call('POST', '/api/questions/session', { body: { title: 'Design weekly', teamCode: true } })).body;
    const host = { 'x-host-key': made.hostKey, 'x-greenroom-version': '9.0.0' };
    s.ok(await s.call('POST', `/api/questions/session/${made.code}/open`, { headers: host, body: room ? { anytime: true, questions: true } : {} }));
    s.ok(await s.call('POST', `/api/questions/session/${made.code}/close`, { headers: host, body: { end: true } }));
    for (const p of [`/api/questions/code/${made.code}`, `/api/questions/code/${made.teamCode}`, `/api/questions/session/${made.code}`]) {
      const r = await s.call('GET', p);
      assert.deepStrictEqual([r.status, r.body], [404, { error: 'This session has ended.', ended: true, ...(room ? { room: true } : {}) }], p);
    }
  }
});

test('the team: a door person is offered to the owner alone, and the send is Can view', async (t) => {
  const s = await service(t);
  const m = await s.mac();
  await m.connect();
  await atTheDoor(s, m, 'operator');
  const team = async (as = 'ada@x.org') => s.call('GET', `/api/library/sessions/${m.id}/team`, { as });
  const offered = [{ email: 'asha@x.org', name: 'asha', role: 'operator', has: false }];
  assert.deepStrictEqual(s.ok(await team()).body.team, offered, 'while the room is open');
  assert.strictEqual((await team('asha@x.org')).status, 404);
  await m.save();
  await m.close();
  assert.deepStrictEqual(s.ok(await team()).body.team, offered, 'after it');
  s.ok(await s.call('POST', `/api/library/sessions/${m.id}/share`, { as: 'ada@x.org', body: { email: 'asha@x.org', mode: 'view', send: false } }));
  assert.strictEqual(s.ok(await team()).body.team[0].has, true);
});

// ---------- a Moderator or Operator with no account (day-27-helpers-again)
const SECRET = (c) => c.repeat(64);
const PAGE = { 'x-greenroom': '1' };
const guestPost = (s, code, body, from = '10.1.1.1') => s.call('POST', `/api/rooms/helper/${code}`, { headers: { ...PAGE, 'x-forwarded-for': from }, body: { as: 'moderator', ...body } });
const guestAsk = (s, code, c, name = 'Sam', from) => guestPost(s, code, { ask: true, guest: SECRET(c), name }, from);
const guestSit = (s, code, c, from) => guestPost(s, code, { sit: true, guest: SECRET(c) }, from);
const answerGuest = async (m, role, name = 'Sam') => {
  const a = (await m.helpers()).body.asks.find((x) => x.guest && x.name === name);
  assert.ok(a, name + ' is not at the door');
  return m.helpers({ answer: { person: a.person, ask: a.ask, role } });
};
async function guestRoom(t) {
  const s = await service(t);
  const m = await s.mac();
  await m.connect();
  return { s, m, code: await s.codeFor(m) };
}

test('a guest moderator: asks with a name, is let in by hand, comes back after a reload, and leaves nothing lasting', async (t) => {
  const { s, m, code } = await guestRoom(t);
  assert.strictEqual((await guestPost(s, code, { ask: true, guest: SECRET('a') })).status, 400, 'no name');
  assert.strictEqual((await guestAsk(s, code, 'a', 'x'.repeat(41))).status, 400);
  assert.strictEqual(state(s.ok(await guestAsk(s, code, 'a', '  Sam  '))), 'waiting');
  const [a] = s.ok(await m.helpers()).body.asks;
  assert.deepStrictEqual([a.name, a.email, a.guest], ['Sam', '', true]);
  assert.match(a.person, /^g_[0-9a-f]{32}$/);
  s.ok(await answerGuest(m, 'moderator'));
  const seat = s.ok(await guestSit(s, code, 'a')).body.seat;
  assert.deepStrictEqual([seat.role, seat.signedIn, seat.needsSignIn], ['moderator', false, false]);
  const again = s.ok(await guestSit(s, code, 'a')).body.seat;
  assert.strictEqual(again.id, seat.id, 'the same seat');
  assert.ok(await alive(s, again));
  const [c] = await m.crew();
  assert.deepStrictEqual([c.name, c.signedIn], ['Sam', false]);
  const raised = s.ok(await s.call('POST', `/api/cohost/${m.code}/role`, { headers: m.host, body: { id: seat.id, role: 'operator' } })).body;
  assert.strictEqual(raised.needsSignIn, false);
  await m.save();
  assert.deepStrictEqual(await people(s, m), { 'ada@x.org': 'owner' });
  assert.deepStrictEqual(s.ok(await s.call('GET', `/api/library/sessions/${m.id}/team`, { as: 'ada@x.org' })).body.team, []);
  await m.close();
  assert.ok(!(await alive(s, seat)), 'the seat dies with the room');
  assert.strictEqual((await guestSit(s, code, 'a')).status, 404);
});

test('without an account: no door without the page’s header, and an account wins over a secret', async (t) => {
  const { s, code } = await guestRoom(t);
  assert.strictEqual((await s.call('POST', `/api/rooms/helper/${code}`, { body: { ask: true, guest: SECRET('a'), name: 'Sam' } })).status, 403);
  assert.strictEqual((await guestPost(s, code, { ask: true, guest: 'short', name: 'Sam' })).status, 401);
  s.ok(await s.ask(code, 'asha@x.org', { guest: SECRET('a'), name: 'Not me' }));
  s.ok(await guestAsk(s, code, 'a', 'Not me'));
  const asks = s.ok(await s.call('GET', `/api/rooms/helper/${code}`)).body;
  assert.ok(asks.name);
});

test('“Not now” holds for the address, whatever secret comes next; two guests may share a name; one address cannot fill the door', async (t) => {
  const { s, m, code } = await guestRoom(t);
  s.ok(await guestAsk(s, code, 'a', 'Sam', '10.2.2.2'));
  s.ok(await answerGuest(m, 'no'));
  const next = s.ok(await guestAsk(s, code, 'b', 'Sam', '10.2.2.2')).body;
  assert.strictEqual(next.state, 'declined');
  assert.ok(next.retryInMs > 0);
  assert.strictEqual(state(s.ok(await guestAsk(s, code, 'c', 'Sam', '10.3.3.3'))), 'waiting', 'another address');
  s.later(61000); await m.here();
  assert.strictEqual(state(s.ok(await guestAsk(s, code, 'b', 'Sam', '10.2.2.2'))), 'waiting');
  s.ok(await m.here());
  const asks = s.ok(await m.helpers()).body.asks;
  assert.deepStrictEqual(asks.map((a) => a.name), ['Sam', 'Sam']);
  assert.notStrictEqual(asks[0].person, asks[1].person);
  s.ok(await m.helpers({ answer: { person: asks[1].person, ask: asks[1].ask, role: 'no' } }));
  assert.strictEqual(state(s.ok(await guestAsk(s, code, 'd', 'Sam', '10.2.2.2'))), 'barred', 'twice');
  for (const c of ['1', '2', '3']) assert.strictEqual(state(s.ok(await guestAsk(s, code, c, 'Kim', '10.4.4.4'))), 'waiting');
  assert.strictEqual(state(s.ok(await guestAsk(s, code, '4', 'Kim', '10.4.4.4'))), 'busy');
});

test('a guest the host removes is out, and can be let back', async (t) => {
  const { s, m, code } = await guestRoom(t);
  s.ok(await guestAsk(s, code, 'a'));
  s.ok(await answerGuest(m, 'moderator'));
  const seat = s.ok(await guestSit(s, code, 'a')).body.seat;
  s.ok(await m.remove(seat.id));
  assert.ok(!(await alive(s, seat)));
  assert.strictEqual(state(s.ok(await guestAsk(s, code, 'a'))), 'removed');
  const [gone] = s.ok(await m.helpers()).body.removed;
  assert.deepStrictEqual([gone.name, gone.guest], ['Sam', true]);
  s.ok(await m.helpers({ letBack: gone.person }));
  assert.strictEqual(state(s.ok(await guestAsk(s, code, 'a'))), 'waiting');
  s.ok(await answerGuest(m, 'moderator'));
  assert.ok(await alive(s, s.ok(await guestSit(s, code, 'a')).body.seat));
});

test('a guest who signs in later gets no saved session, and Remove then holds both ways', async (t) => {
  const { s, m, code } = await guestRoom(t);
  s.ok(await guestAsk(s, code, 'a'));
  s.ok(await answerGuest(m, 'moderator'));
  const seat = s.ok(await guestSit(s, code, 'a')).body.seat;
  const at = `/api/cohost/${seat.code}`;
  assert.strictEqual((await s.call('GET', `${at}/preview?t=${seat.cohostToken}`)).status, 403, 'the picture is an operator’s');
  s.ok(await s.call('POST', `/api/cohost/${m.code}/role`, { headers: m.host, body: { id: seat.id, role: 'operator' } }));
  const signed = s.ok(await s.call('POST', `${at}/signin?t=${seat.cohostToken}`, { as: 'asha@x.org', body: {} })).body;
  assert.deepStrictEqual([signed.role, signed.signedIn, signed.needsSignIn], ['operator', true, false]);
  assert.deepStrictEqual(await people(s, m), { 'ada@x.org': 'owner' });
  s.ok(await m.remove(seat.id));
  assert.strictEqual(state(s.ok(await guestAsk(s, code, 'a'))), 'removed');
  assert.strictEqual(state(s.ok(await s.ask(code, 'asha@x.org'))), 'removed');
});

// A room that says it can do everything a helper may press.
const roomCan = (s, m) => s.call('POST', `/api/cohost/${m.code}/state`, { headers: m.host, body: { rev: ++rev, state: { room: true, recording: false, can: ['questions', 'muteEveryone', 'mark', 'chat'], chat: [] } } });
const act = (s, seat, type, args) => s.call('POST', `/api/cohost/${seat.code}/action?t=${seat.cohostToken}`, { body: { id: 'x' + ++rev, rev: 0, type, ...args } });
const sw = (s, seat) => Promise.all([
  act(s, seat, 'setQuestions', { on: false }), act(s, seat, 'muteEveryone'), act(s, seat, 'setJoinCard', { on: true }), act(s, seat, 'setEveryoneSees', { on: true }),
  s.call('POST', `/api/cohost/${seat.code}/question?t=${seat.cohostToken}`, { body: { action: 'everyoneSees', on: true } }),
  s.call('POST', `/api/cohost/${seat.code}/reaction-set?t=${seat.cohostToken}`, { body: { enabled: false } }),
]).then((all) => all.map((r) => r.status));

test('a guest operator is a full operator, never told to sign in; the host changes the role both ways and removes them', async (t) => {
  const { s, m, code } = await guestRoom(t);
  s.ok(await guestPost(s, code, { ask: true, as: 'operator', guest: SECRET('a'), name: 'Sam' }));
  assert.strictEqual(s.ok(await m.helpers()).body.asks[0].want, 'operator');
  s.ok(await answerGuest(m, 'operator'));
  const seat = s.ok(await guestSit(s, code, 'a')).body.seat;
  assert.deepStrictEqual([seat.role, seat.signedIn, seat.needsSignIn], ['operator', false, false]);
  const [c] = await m.crew();
  assert.deepStrictEqual([c.role, c.signedIn, c.needsSignIn], ['operator', false, false]);
  assert.strictEqual(s.ok(await m.helpers()).body.operatorFree, true, 'a seated guest is counted once');
  s.ok(await roomCan(s, m));
  s.ok(await act(s, seat, 'roomMark'));
  assert.ok(!(await sw(s, seat)).includes(403));
  assert.notStrictEqual((await s.call('GET', `/api/cohost/${seat.code}/preview?t=${seat.cohostToken}`)).status, 403);
  const role = async (to) => s.ok(await s.call('POST', `/api/cohost/${m.code}/role`, { headers: m.host, body: { id: seat.id, role: to } })).body;
  assert.strictEqual((await role('moderator')).needsSignIn, false);
  assert.strictEqual((await act(s, seat, 'roomMark')).status, 403);
  assert.strictEqual((await role('operator')).needsSignIn, false);
  s.ok(await act(s, seat, 'roomMark'));
  await m.save();
  assert.deepStrictEqual(await people(s, m), { 'ada@x.org': 'owner' });
  assert.deepStrictEqual(s.ok(await s.call('GET', `/api/library/sessions/${m.id}/team`, { as: 'ada@x.org' })).body.team, []);
  s.ok(await m.remove(seat.id));
  assert.ok(!(await alive(s, seat)));
  assert.strictEqual(state(s.ok(await guestAsk(s, code, 'a'))), 'removed');
});

test('two operator places, guests included', async (t) => {
  const { s, m, code } = await guestRoom(t);
  for (const [c, name] of [['a', 'Sam'], ['b', 'Lee'], ['c', 'Kim']]) s.ok(await guestAsk(s, code, c, name));
  s.ok(await answerGuest(m, 'operator', 'Sam'));
  s.ok(await guestSit(s, code, 'a'));
  s.ok(await answerGuest(m, 'operator', 'Lee'));
  assert.strictEqual(s.ok(await m.helpers()).body.operatorFree, false);
  assert.strictEqual((await answerGuest(m, 'operator', 'Kim')).status, 409);
});

test('a moderator in a room has one switch, the join card; questions can still be hidden and chat written', async (t) => {
  const { s, m, code } = await guestRoom(t);
  s.ok(await guestAsk(s, code, 'a'));
  s.ok(await answerGuest(m, 'moderator'));
  const seat = s.ok(await guestSit(s, code, 'a')).body.seat;
  s.ok(await roomCan(s, m));
  assert.deepStrictEqual(await sw(s, seat), [403, 403, 200, 403, 403, 403]);
  s.ok(await act(s, seat, 'setJoinCard', { on: false }));
  s.ok(await act(s, seat, 'chatSend', { text: 'Hi' }));
  s.ok(await act(s, seat, 'question', { action: 'hide', questionId: 'q1' }));
});

test('an everyday crew moderator keeps what they have', async (t) => {
  const { s, m, code } = await guestRoom(t);
  s.ok(await guestAsk(s, code, 'a'));
  s.ok(await answerGuest(m, 'moderator'));
  const seat = s.ok(await guestSit(s, code, 'a')).body.seat;
  s.ok(await act(s, seat, 'setJoinCard', { on: true }));
  s.ok(await act(s, seat, 'setEveryoneSees', { on: true }));
  s.ok(await s.call('POST', `/api/cohost/${seat.code}/reaction-set?t=${seat.cohostToken}`, { body: { enabled: false } }));
});

test('2: a helper who came by the code is told help from the web was turned off, not that the meeting ended', async (t) => {
  for (const [send, reason] of [[off, 'web_off'], [(m) => m.close(), 'closed']]) {
    const s = await service(t);
    const m = await s.mac();
    await m.connect();
    const { seat } = await atTheDoor(s, m, 'operator');
    const res = await fetch(`${s.base(0)}/api/cohost/${seat.code}/stream?t=${seat.cohostToken}`);
    const reader = res.body.getReader();
    let text = '';
    (async () => { for (;;) { const { done, value } = await reader.read(); if (done) return; text += Buffer.from(value).toString(); } })().catch(() => {});
    await send(m, s);
    s.later(11000);
    await s.apps[0].tick();
    await new Promise((ok) => setTimeout(ok, 300));
    assert.match(text, new RegExp(`event: bye\\ndata: \\{"reason":"${reason}"`));
  }
});
