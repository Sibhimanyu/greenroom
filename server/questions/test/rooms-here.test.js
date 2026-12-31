'use strict';
// The rooms web app, part B (appsail/rooms-here.js): an open room is told by the Mac, Control this room asks it to connect.
// A made-up Mac (a real device token from the real link flow) against the real service on the fake Data Store.
const test = require('node:test');
const assert = require('node:assert');
const http = require('node:http');
const { makeFakeDatastore } = require('./fake-datastore');
const { makeTables } = require('../appsail/tables');
const { makeStore } = require('../appsail/store');
const { makeApp } = require('../appsail/server-app');
const { makeAuth } = require('../appsail/auth');
const { makeMemoryCache } = require('../appsail/live-cache');
const H = require('../appsail/rooms-here');
const R = require('../../short-link/site/rooms/rules.js');

const IDS = { 'ada@x.org': '1001', 'bo@x.org': '1003' };
const ROOM = 'opening-aaaaaaaa-0001';
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));

async function service(t, { holdMs = 300, stepMs = 50 } = {}) {
  const fake = makeFakeDatastore({});
  const store = makeStore(makeTables({ zcql: fake.zcql, ds: fake.ds, warn: () => {} }));
  const h = {};
  let skew = 0;
  const clock = () => Date.now() + skew;
  const lookup = async (req) => { const e = req.headers['x-test-user']; return IDS[e] ? { user_id: IDS[e], email_id: e, first_name: e.split('@')[0] } : null; };
  const auth = makeAuth({ lookup, libFor: (req) => h.app.libFor(req), clock });
  h.app = makeApp({ storeFor: () => store, auth, clock, env: { MAIL_FROM: '', PUBLIC_ORIGIN: 'http://greenroom.test' }, roomsOptions: { holdMs, stepMs } });
  const server = http.createServer((req, res) => h.app.handler(req, res));
  await new Promise((r) => server.listen(0, '127.0.0.1', r));
  t.after(() => { h.app.stop(); server.closeAllConnections(); server.close(); });
  const base = 'http://127.0.0.1:' + server.address().port;
  const call = async (method, p, { as = '', body, headers = {} } = {}) => {
    const res = await fetch(base + p, { method, headers: { 'content-type': 'application/json', ...(as ? { 'x-test-user': as, 'x-greenroom': '1' } : {}), ...headers }, body: body === undefined ? undefined : JSON.stringify(body) });
    return { status: res.status, body: await res.json().catch(() => ({})) };
  };
  const ok = (r) => { assert.ok(r.status < 300, r.status + ' ' + JSON.stringify(r.body)); return r; };
  // A Mac signed in as `email`: linked the way the app links.
  const mac = async (email, room = ROOM) => {
    const dc = ok(await call('POST', '/api/account/link', { body: { name: 'A Mac' } })).body.deviceCode;
    ok(await call('POST', `/api/account/link/${dc}/approve`, { as: email, body: {} }));
    const token = ok(await call('GET', `/api/account/link/${dc}`)).body.token;
    const headers = { authorization: 'Bearer ' + token, 'x-greenroom-version': '9.0.0' };
    let seq = 0;
    const m = {
      headers,
      here: (o = {}) => call('POST', '/api/rooms/here', { headers, body: { room, seq: ++seq, name: 'Design weekly', since: 1000, recording: 'off', recordingMs: 0, people: 3, ...o } }),
      close: () => call('POST', '/api/rooms/here', { headers, body: { room, closed: true } }),
      // What Control this room starts on the Mac: a questions session, then the library row (the path an invite takes).
      makeSession: async () => {
        const made = ok(await call('POST', '/api/questions/session', { body: { title: 'Design weekly', teamCode: true } })).body;
        const host = { ...headers, 'x-host-key': made.hostKey };
        return String(ok(await call('POST', '/api/library/sessions', { headers: host, body: { code: made.code, title: 'Design weekly', started: Date.now() - 1000 } })).body.id);
      },
      save: async (extra) => {
        const made = ok(await call('POST', '/api/questions/session', { body: { title: extra.title, teamCode: true } })).body;
        const host = { ...headers, 'x-host-key': made.hostKey };
        return String(ok(await call('POST', '/api/library/sessions', { headers: host, body: { code: made.code, started: Date.now() - 60000, ended: Date.now() - 1000, ...extra } })).body.id);
      },
    };
    return m;
  };
  const open = async (as = 'ada@x.org', q = '') => ok(await call('GET', '/api/rooms/open' + q, { as })).body;
  const control = (body = {}, as = 'ada@x.org', room = ROOM) => call('POST', `/api/rooms/${room}/control`, { as, body });
  return { call, ok, mac, open, control, app: h.app, later: (ms) => { skew += ms; } };
}

test('only a linked Mac can say a room is open, and what it says is checked', async (t) => {
  const s = await service(t);
  const good = { room: ROOM, seq: 1, name: 'A', since: 1, recording: 'off', recordingMs: 0, people: 0 };
  assert.strictEqual((await s.call('POST', '/api/rooms/here', { body: good })).status, 401);
  assert.strictEqual((await s.call('POST', '/api/rooms/here', { as: 'ada@x.org', body: good })).status, 403, 'a browser is not a Mac');
  assert.strictEqual((await s.call('GET', '/api/rooms/here')).status, 405);
  const mac = await s.mac('ada@x.org');
  for (const bad of [{ room: 'short' }, { room: '/Users/x/rooms/a.room-folder' }, { recording: 'yes' }, { people: -1 }, { people: 2000 }, { since: 'now' }, { recordingMs: 1.5 }, { session: 'abc' }, { name: 7 }]) {
    assert.strictEqual((await mac.here(bad)).status, 400, JSON.stringify(bad));
  }
  assert.deepStrictEqual((await mac.here()).body, { ok: true });
});

test('an open room is in Open now for its owner only, and goes when closed', async (t) => {
  const s = await service(t);
  const mac = await s.mac('ada@x.org');
  assert.deepStrictEqual((await mac.here()).body, { ok: true }, 'a room told for the first time is answered at once');
  const held = mac.here({ recording: 'on', recordingMs: 724000 });
  await sleep(60);
  const [r] = (await s.open()).open;
  assert.deepStrictEqual([r.id, r.here, r.title, r.people, r.room.recording], ['', ROOM, 'Design weekly', 3, 'on']);
  assert.ok(r.room.now - r.room.startedAt >= 724000);
  assert.deepStrictEqual((await s.open('ada@x.org', '?light=1')).open.map((x) => x.here), [ROOM]);
  assert.deepStrictEqual((await s.open('bo@x.org')).open, []);
  assert.deepStrictEqual((await s.open()).recordings, [], 'a room only opened makes no recordings entry');
  assert.strictEqual((await mac.close()).body.closed, true);
  assert.strictEqual((await held).body.closed, true, 'the held call ends with the room');
  assert.deepStrictEqual((await s.open()).open, []);
  assert.strictEqual((await mac.here()).body.closed, true, 'a late message does not bring it back');
  assert.deepStrictEqual((await s.open()).open, []);
});

test('which saved room it is: passed on when it is a capital UUID, left out otherwise, never an error', async (t) => {
  const s = await service(t, { holdMs: 10 });
  const mac = await s.mac('ada@x.org');
  const SAVED = 'AAAAAAAA-0000-4000-8000-000000000001';
  const listed = async () => [(await s.open()).open[0], (await s.open('ada@x.org', '?light=1')).open[0]].map((r) => r.saved);
  assert.strictEqual((await mac.here({ saved: SAVED })).status, 200);
  assert.deepStrictEqual(await listed(), [SAVED, SAVED]);
  for (const saved of [SAVED.toLowerCase(), 'abc', SAVED + '0', 7, null, { a: 1 }, ['x']]) {
    assert.strictEqual((await mac.here({ saved })).status, 200, JSON.stringify(saved));
    assert.deepStrictEqual(await listed(), [undefined, undefined], JSON.stringify(saved));
  }
});

test('two open rooms of one name are told apart by the saved room each says', async (t) => {
  const s = await service(t, { holdMs: 10 });
  const one = await s.mac('ada@x.org'), two = await s.mac('ada@x.org', 'opening-bbbbbbbb-0002');
  const A = 'AAAAAAAA-0000-4000-8000-000000000001', B = 'BBBBBBBB-0000-4000-8000-000000000002';
  await one.here({ saved: A });
  await two.here({ saved: B, since: 2000 });
  assert.deepStrictEqual((await s.open()).open.map((r) => [r.title, r.saved]), [['Design weekly', B], ['Design weekly', A]]);
});

test('no word for 40 seconds: gone; the next word brings it back', async (t) => {
  const s = await service(t, { holdMs: 10 });
  const mac = await s.mac('ada@x.org');
  await mac.here();
  s.later(H.GONE_MS - 2000);
  assert.strictEqual((await s.open()).open.length, 1);
  s.later(3000);
  assert.strictEqual((await s.open()).open.length, 0);
  assert.strictEqual((await s.control({ again: true })).status, 404);
  await mac.here();
  assert.strictEqual((await s.open()).open.length, 1);
});

test('Control this room: the held call is answered, the Mac connects, and one session is made', async (t) => {
  const s = await service(t, { holdMs: 3000 });
  const mac = await s.mac('ada@x.org');
  await mac.here();
  const held = mac.here();
  await sleep(60);
  assert.strictEqual((await s.control({ again: true }, 'bo@x.org')).status, 404, 'somebody else’s room is not there');
  assert.strictEqual((await s.call('POST', `/api/rooms/${ROOM}/control`, { body: { again: true } })).status, 401);
  const a = s.control({ again: true }), b = s.control({ again: true });   // two pages
  assert.deepStrictEqual((await a).body, { state: 'connecting' });
  assert.deepStrictEqual((await b).body, { state: 'connecting' });
  assert.deepStrictEqual((await held).body, { ok: true, control: true });
  // While it connects it says so, and is not asked again.
  const busy = mac.here({ connecting: true });
  await sleep(60);
  await s.control({ again: true });
  const id = await mac.makeSession();
  const next = mac.here({ session: id });
  assert.deepStrictEqual((await busy).body, { ok: true, superseded: true });
  await sleep(60);
  assert.deepStrictEqual((await s.control({})).body, { state: 'ready', session: id });
  assert.deepStrictEqual((await s.control({ again: true })).body, { state: 'ready', session: id }, 'a later press makes no second one');
  const open = (await s.open()).open;
  assert.strictEqual(open.length, 1, 'one room, not one for the session and one for the Mac');
  assert.strictEqual(open[0].id, id);
  await mac.close();
  assert.strictEqual((await next).body.closed, true);
});

test('a Mac that keeps calling without saying it is connecting is not told in a tight loop', async (t) => {
  const s = await service(t, { holdMs: 120, stepMs: 30 });
  const mac = await s.mac('ada@x.org');
  await mac.here();
  await s.control({ again: true });
  assert.strictEqual((await mac.here()).body.control, true);
  assert.strictEqual((await mac.here()).body.control, undefined);
  s.later(H.TELL_EVERY_MS + 100);
  assert.strictEqual((await mac.here()).body.control, true, 'told again if it did nothing');
  s.later(H.ASK_MS);
  assert.strictEqual((await mac.here()).body.control, undefined, 'a press does not stand for ever');
});

test('the Mac could not: the page is told why, and a new press asks again', async (t) => {
  const s = await service(t, { holdMs: 100 });
  const mac = await s.mac('ada@x.org');
  await mac.here();
  await s.control({ again: true });
  await mac.here({ failed: 'Greenroom could not reach the service.' });
  assert.deepStrictEqual((await s.control({})).body, { state: 'failed', error: 'Greenroom could not reach the service.' });
  await mac.here();   // the next heartbeat does not say it again, and it is not lost
  assert.strictEqual((await s.control({})).body.state, 'failed');
  assert.strictEqual((await s.control({ again: true })).body.state, 'connecting');
  s.later(H.TELL_EVERY_MS + 100);
  assert.strictEqual((await mac.here()).body.control, true);
});

test('a session that is not this person’s, or has ended, is not taken', async (t) => {
  const s = await service(t, { holdMs: 60 });
  const ada = await s.mac('ada@x.org'), bo = await s.mac('bo@x.org', 'opening-bbbbbbbb-0002');
  const theirs = await bo.makeSession();
  assert.strictEqual((await ada.here({ session: theirs })).body.badSession, true);
  assert.strictEqual((await s.open()).open[0].id, '');
  const ended = await ada.save({ title: 'Old' });
  assert.strictEqual((await ada.here({ session: ended })).body.badSession, true);
});

test('calls are limited per person', async (t) => {
  const s = await service(t, { holdMs: 1 });
  const mac = await s.mac('ada@x.org');
  let last;
  for (let i = 0; i < 61; i++) last = await mac.here();
  assert.strictEqual(last.status, 429);
  assert.ok(last.body.retryMs > 0);
});

test('a stopping service answers every held call at once', async (t) => {
  const s = await service(t, { holdMs: 20000, stepMs: 20000 });
  const mac = await s.mac('ada@x.org');
  const held = mac.here();
  await sleep(100);
  const before = Date.now();
  s.app.stop();
  assert.deepStrictEqual((await held).body, { ok: true });
  assert.ok(Date.now() - before < 2000);
});

test('two instances: a press on one is heard by the call held on the other, through the shared cache', async () => {
  const liveCache = makeMemoryCache();
  const auth = { userFor: async (req) => req.user };
  const libFor = () => ({ select: async () => [] });
  const make = () => H.makeRoomsHere({ auth, libFor, liveCache, holdMs: 2000, stepMs: 40 });
  const a = make(), b = make();
  const body = { room: ROOM, seq: 1, name: 'A', since: 1, recording: 'off', recordingMs: 0, people: 0 };
  await a.here({ req: { user: { userId: '1', deviceId: 'd' } }, body: { ...body, seq: 0 } });
  const held = a.here({ req: { user: { userId: '1', deviceId: 'd' } }, body });
  await sleep(60);
  const web = { user: { userId: '1' }, headers: { 'x-greenroom': '1' } };
  assert.strictEqual((await b.control({ req: web, room: ROOM, body: { again: true } })).body.state, 'connecting');
  assert.deepStrictEqual((await held).body, { ok: true, control: true });
  assert.strictEqual((await b.list('1')).length, 1);
});

test('Recordings on /rooms/ lists only what the Mac marked as a room’s recording; the everyday answer is as before', async (t) => {
  const s = await service(t);
  const mac = await s.mac('ada@x.org');
  await mac.save({ title: 'A lesson' });
  const marked = await mac.save({ title: 'Design weekly', roomRecording: true });
  await mac.makeSession();   // a room somebody was invited to and never recorded
  assert.deepStrictEqual((await s.open()).recordings.map((r) => r.id), [marked]);
  const everyday = s.ok(await s.call('GET', '/api/library/sessions', { as: 'ada@x.org' })).body.sessions;
  assert.strictEqual(everyday.length, 3);
  assert.doesNotMatch(JSON.stringify(everyday), /room_rec|roomRecording/);
});

test('the page’s words while it waits', () => {
  const at = (body, ms = 0, status = 200) => R.waiting({ status, body }, ms);
  assert.strictEqual(R.waiting(null, 0).title, 'Connecting to your Mac\u2026');
  assert.strictEqual(at({ state: 'connecting' }, 19000).view, 'wait');
  assert.deepStrictEqual([at({ state: 'connecting' }, R.WAIT_MS).view, at({ state: 'connecting' }, R.WAIT_MS).retry], ['stop', true]);
  assert.deepStrictEqual(at({ state: 'ready', session: '41' }, 99999), { view: 'ready', session: '41' });
  assert.strictEqual(at({ state: 'failed', error: 'No network.' }).text, 'No network.');
  assert.strictEqual(at({}, 0, 404).title, 'This room isn\u2019t open');
  assert.strictEqual(at({}, 0, 401).view, 'signin');
  assert.strictEqual(at({}, 0, 0).view, 'wait', 'a dropped request is tried again');
});

test('a room not connected yet leads to the waiting page, and its people are counted', () => {
  const v = R.homeView({ open: [{ id: '', here: ROOM, title: 'A', room: null, people: 1 }], helping: [] }, [], 0, 0);
  assert.strictEqual(v.open[0].href, '/rooms/control/#w=' + ROOM);
  assert.strictEqual(v.open[0].line, 'On your Mac. 1 person in the room.');
  assert.deepStrictEqual(R.target('#w=' + ROOM), { kind: 'wait', id: ROOM });
  assert.notStrictEqual(R.openSig([{ here: ROOM, id: '', room: { recording: 'off' } }]), R.openSig([{ here: ROOM, id: '', room: { recording: 'on' } }]));
});

test('the microphone choice is offered only by a Mac that keeps it to the room', () => {
  const model = (safe) => ({ state: { room: true, microphones: [{ id: '', name: 'Same as the Mac' }, { id: 'm1', name: 'Desk' }], micSelection: '', ...(safe ? { roomMicSafe: true } : {}) }, room: null, role: 'operator', own: true, mac: true, live: true, pending: {}, heard: [], notes: {}, panel: 'controls', narrow: true, now: 0 });
  assert.deepStrictEqual(R.view(model(false)).panel.groups, []);
  assert.deepStrictEqual(R.view(model(true)).panel.groups.map((g) => g.head), ['Microphone']);
});

test('a Data Store without the room_rec column still saves the recording: the save is not answered as "not ready"', async () => {
  const { makeLibrary } = require('../appsail/library');
  const { makeLib } = require('../appsail/libstore');
  const { fakeLib } = require('./helpers-lib');
  const { backend } = fakeLib();
  const gap = { ...backend, update: async (table, id, patch) => { if ('room_rec' in patch) throw Object.assign(new Error('Unknown column room_rec'), { missingTable: true }); return backend.update(table, id, patch); } };
  const libFor = (req) => makeLib({ backend: gap, strict: true, warn: () => {}, onNotReady: () => { req.marked = true; } });
  const library = makeLibrary({ auth: { userFor: async () => ({ userId: '1', email: 'ada@x.org', name: 'Ada', deviceId: 'd' }) }, libFor });
  const req = { headers: {} };
  const started = Date.now() - 60000;
  const r = await library.handle({ method: 'POST', path: '/api/library/sessions', req, body: { key: 'room-key-000000000001', title: 'Design weekly', started, ended: started + 1000, roomRecording: true }, store: null });
  assert.strictEqual(r.status, 200);
  assert.strictEqual(req.marked, undefined);
});

// ---------------------------------------------------------------- review V12, findings 4 and 5

// The session lookup held up until let go, on two instances sharing one cache.
function slowPair() {
  const liveCache = makeMemoryCache();
  const auth = { userFor: async (req) => req.user };
  const gates = [];
  const libFor = () => ({ select: () => new Promise((resolve) => gates.push(() => resolve([{ owner_id: '1', ended: 0 }]))) });
  const make = () => H.makeRoomsHere({ auth, libFor, liveCache, holdMs: 40, stepMs: 20 });
  const mac = { userId: '1', deviceId: 'd' };
  const say = (server, seq, extra) => server.here({ req: { user: mac }, body: { room: ROOM, seq, name: 'A', since: 1, recording: 'off', recordingMs: 0, people: 0, ...extra } });
  const asked = async () => { for (let i = 0; i < 100 && !gates.length; i++) await sleep(5); return gates.splice(0, 1)[0]; };
  return { a: make(), b: make(), say, asked };
}

test('a call still looking its session up cannot bring back a room closed meanwhile, on either server', async () => {
  for (const same of [true, false]) {
    const s = slowPair(), closer = same ? s.a : s.b;
    const late = s.say(s.a, 1, { session: '41' });
    const go = await s.asked();
    await closer.here({ req: { user: { userId: '1', deviceId: 'd' } }, body: { room: ROOM, closed: true } });
    go();
    assert.strictEqual((await late).body.closed, true, 'the late call is told it is closed');
    assert.deepStrictEqual(await s.b.list('1'), []);
    assert.deepStrictEqual(await s.a.list('1'), []);
    assert.strictEqual((await s.say(s.b, 2)).body.closed, true, 'and it stays closed');
  }
});

test('a call still looking its session up does not write over a newer one', async () => {
  const s = slowPair();
  const old = s.say(s.a, 1, { session: '41' });
  const go = await s.asked();
  await s.say(s.b, 2, { recording: 'on' });
  go();
  assert.strictEqual((await old).body.superseded, true);
  assert.strictEqual((await s.a.list('1'))[0].recording, 'on');
});

test('the session ended while the room stays open: Control this room asks the Mac for a new one', async (t) => {
  const s = await service(t, { holdMs: 2000, stepMs: 40 });
  const mac = await s.mac('ada@x.org');
  const first = await mac.makeSession();
  await mac.here({ session: first });
  const connected = mac.here({ session: first });
  await sleep(60);
  assert.deepStrictEqual((await s.control({ again: true })).body, { state: 'ready', session: first });
  s.ok(await s.call('POST', `/api/library/sessions/${first}/trash`, { as: 'ada@x.org', body: {} }));
  assert.strictEqual((await s.control({ again: true })).body.state, 'connecting');
  assert.deepStrictEqual((await connected).body, { ok: true, badSession: true }, 'the held call is told its session is no good');
  // A Mac that sends the old one once more is told again, and is asked to connect.
  assert.deepStrictEqual((await mac.here({ session: first })).body, { ok: true, badSession: true, control: true });
  const second = await mac.makeSession();
  const after = mac.here({ session: second });
  await sleep(60);
  assert.deepStrictEqual((await s.control({})).body, { state: 'ready', session: second });
  await mac.close();
  await after;
});

test('a look alone, with no press, also has the Mac check an ended session', async (t) => {
  const s = await service(t, { holdMs: 150, stepMs: 40 });
  const mac = await s.mac('ada@x.org');
  const first = await mac.makeSession();
  await mac.here({ session: first });
  s.ok(await s.call('POST', `/api/library/sessions/${first}/trash`, { as: 'ada@x.org', body: {} }));
  assert.strictEqual((await s.control({})).body.state, 'connecting');
  assert.deepStrictEqual((await mac.here({ session: first })).body, { ok: true, badSession: true }, 'told, but no press was made for it');
  assert.strictEqual((await s.open()).open[0].id, '');
});

test('an open room in the list leads to the page that asks the Mac, whatever session it last named', () => {
  const v = R.homeView({ open: [{ id: '41', here: ROOM, title: 'A', room: null }, { id: '7', title: 'B', room: null }], helping: [] }, [], 0, 0);
  assert.deepStrictEqual(v.open.map((r) => r.href), ['/rooms/control/#w=' + ROOM, '/rooms/control/#r=7']);
});
