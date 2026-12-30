'use strict';
// The host makes somebody in the call a Moderator or an Operator (appsail/rooms-picks.js, day-27-make-a-helper.md): a link for one person.
// It decides who may control somebody's room, so most of it is who must not get in.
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
async function service(t, { servers = 1, holdMs = 30, stepMs = 10, env = {} } = {}) {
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
    h.app = makeApp({ storeFor: () => store, libFor, liveCache: shared, auth, clock, instanceId: 'i' + i, env: { MAIL_FROM: '', PUBLIC_ORIGIN: 'http://greenroom.test', ...env }, roomsOptions: { holdMs, stepMs } });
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

const linkOf = (r) => /^http:\/\/greenroom\.test\/rooms\/helper\/#in=([0-9a-f]{32})$/.exec(r.body.picked.link)[1];
const SURESH = 'a'.repeat(64), OTHER = 'b'.repeat(64);
async function setup(t, { connect = true, ...o } = {}) {
  const s = await service(t, o);
  const m = await s.mac();
  if (connect) await m.connect();
  const pick = async (ref = 'p-1', role = 'moderator', name = 'Suresh') => s.ok(await m.helpers({ pick: { ref, role, name } }));
  const picks = async () => s.ok(await m.helpers()).body.picks;
  // A browser at the link: {guest} a browser with no account, {as} a signed-in one.
  const at = (link, { guest, as = '', join, ip } = {}) => s.call('POST', '/api/rooms/pick', { as, headers: { 'x-greenroom': '1', ...(ip ? { 'x-forwarded-for': ip } : {}) }, body: { link, ...(guest ? { guest } : {}), ...(join ? { join: true } : {}) } });
  const join = async (link, who = { guest: SURESH }) => s.ok(await at(link, { ...who, join: true })).body;
  const seatCall = (seat, p = '/records?t=') => s.call('GET', `/api/cohost/${seat.code}${p}${seat.cohostToken}`);
  return { ...s, m, pick, picks, at, join, seatCall };
}

test('a pick: a link after the #, only its hash kept, and the page says who it is for before anything is pressed', async (t) => {
  const s = await setup(t);
  const link = linkOf(await s.pick());
  assert.deepStrictEqual(await s.picks(), [{ ref: 'p-1', name: 'Suresh', role: 'moderator', state: 'sent' }]);
  assert.ok(![...Object.values(s.ok(await s.m.helpers()).body)].some((v) => JSON.stringify(v).includes(link)), 'the listing never carries the link');
  const first = await s.at(link);
  assert.deepStrictEqual(first.body, { state: 'ready', room: 'Design weekly', host: 'ada', name: 'Suresh', role: 'moderator' });
  // A look, however often and by whom, uses nothing up.
  await s.at(link, { guest: OTHER });
  assert.strictEqual((await s.at(link, { guest: SURESH })).body.state, 'ready');
});

test('a made-up link is a 404, as a wrong code is, and guessing is stopped; our own page only', async (t) => {
  const s = await setup(t);
  assert.strictEqual((await s.at('0'.repeat(32), { ip: '10.0.0.9' })).status, 404);
  let last;
  for (let i = 0; i < 70; i++) last = await s.at(String(i).padStart(32, '0'), { ip: '10.0.0.9' });
  assert.strictEqual(last.status, 429);
  const link = linkOf(await s.pick());
  assert.strictEqual((await s.call('POST', '/api/rooms/pick', { body: { link } })).status, 403);
  assert.strictEqual((await s.call('GET', '/api/rooms/pick')).status, 405);
  // Only the owner of the room picks: somebody else's Mac has no such room.
  const other = await s.mac('bo@x.org', ROOM2);
  assert.strictEqual((await other.helpers({ room: ROOM, pick: { ref: 'x', name: 'Me', role: 'operator' } })).status, 404);
  for (const bad of [{ ref: 'a b', name: 'A', role: 'moderator' }, { ref: 'a', name: ' ', role: 'moderator' }, { ref: 'a', name: 'A', role: 'host' }, null]) {
    assert.strictEqual((await s.m.helpers({ pick: bad })).status, 400, JSON.stringify(bad));
  }
});

test('the first browser to press Join owns it, takes the name from the pick, and comes straight back; any other is told it is used', async (t) => {
  const s = await setup(t);
  const link = linkOf(await s.pick());
  const got = await s.join(link);
  assert.strictEqual(got.state, 'in');
  assert.strictEqual(got.seat.role, 'moderator');
  assert.strictEqual(got.seat.signedIn, false);
  const crew = await s.m.crew();
  assert.deepStrictEqual(crew.map((c) => [c.name, c.role]), [['Suresh', 'moderator']]);
  assert.deepStrictEqual(await s.picks(), [{ ref: 'p-1', name: 'Suresh', role: 'moderator', state: 'in', crewId: crew[0].id }]);
  const listing = s.ok(await s.m.helpers()).body;
  assert.deepStrictEqual([listing.asks, listing.joining, listing.removed], [[], [], []], 'a picked person is not also asking or joining');
  assert.strictEqual((await s.at(link, { guest: SURESH })).body.state, 'in');
  assert.strictEqual((await s.join(link)).seat.id, got.seat.id, 'one person, one seat');
  for (const who of [{}, { guest: OTHER }, { as: 'bo@x.org' }]) {
    assert.deepStrictEqual((await s.at(link, who)).body, { state: 'used' });
    if (who.guest || who.as) assert.deepStrictEqual(await s.join(link, who), { state: 'used' });
  }
  assert.strictEqual((await s.m.crew()).length, 1);
  assert.strictEqual((await s.seatCall(got.seat)).status, 200);
});

test('two browsers pressing at once: one seat', async (t) => {
  const s = await setup(t);
  const link = linkOf(await s.pick());
  const both = await Promise.all([s.join(link, { guest: SURESH }), s.join(link, { guest: OTHER })]);
  assert.deepStrictEqual(both.map((b) => b.state).sort(), ['in', 'used']);
  assert.strictEqual((await s.m.crew()).length, 1);
});

test('signed in, the account owns it (and signing in later keeps it); the seat is still named by the pick and is live only', async (t) => {
  const s = await setup(t);
  const link = linkOf(await s.pick('p-1', 'operator'));
  const got = await s.join(link, { as: 'asha@x.org' });
  assert.strictEqual(got.seat.role, 'operator');
  assert.deepStrictEqual((await s.m.crew()).map((c) => c.name), ['Suresh']);
  assert.strictEqual((await s.at(link, { as: 'bo@x.org' })).body.state, 'used');
  assert.strictEqual((await s.at(link, { as: 'ada@x.org' })).body.state, 'own', 'the host trying it uses nothing');
  await s.m.save();
  const saved = await s.call('GET', '/api/library/sessions', { as: 'asha@x.org' });
  assert.ok(!(saved.body.sessions || []).some((x) => String(x.id) === s.m.id), 'no recording comes with the seat');
  const g = linkOf(await s.pick('p-2', 'moderator', 'Maya'));
  await s.join(g, { guest: OTHER });
  assert.strictEqual((await s.join(g, { guest: OTHER, as: 'bo@x.org' })).state, 'in');
});

test('before the Mac has connected the room: the press holds the link, and the seat comes when it can', async (t) => {
  const s = await setup(t, { connect: false });
  const link = linkOf(await s.pick());
  assert.strictEqual((await s.join(link)).state, 'connecting');
  assert.strictEqual((await s.at(link, { guest: OTHER })).body.state, 'used');
  assert.deepStrictEqual((await s.picks()).map((p) => p.state), ['sent']);
  await s.m.connect();
  assert.strictEqual((await s.join(link)).state, 'in');
});

test('take it back ends the seat at once, and the link stops; the same ref again is a new link and the old one stops', async (t) => {
  const s = await setup(t);
  const link = linkOf(await s.pick());
  const got = await s.join(link);
  s.ok(await s.m.helpers({ unpick: 'p-1' }));
  assert.strictEqual((await s.seatCall(got.seat)).status, 403);
  assert.deepStrictEqual(await s.m.crew(), []);
  assert.deepStrictEqual(await s.picks(), []);
  assert.deepStrictEqual((await s.at(link, { guest: SURESH })).body, { state: 'gone' });
  assert.deepStrictEqual(await s.join(link), { state: 'gone' });
  const first = linkOf(await s.pick());
  const second = linkOf(await s.pick('p-1', 'operator'));
  assert.strictEqual((await s.at(first)).body.state, 'gone');
  assert.strictEqual((await s.join(second)).seat.role, 'operator', 'and a person taken back is let in by a new link');
});

test('Remove from the room stops the link; a new one lets them in again', async (t) => {
  const s = await setup(t);
  const link = linkOf(await s.pick());
  const got = await s.join(link);
  s.ok(await s.m.remove(got.seat.id));
  assert.strictEqual((await s.at(link, { guest: SURESH })).body.state, 'gone');
  assert.deepStrictEqual(await s.join(link), { state: 'gone' });
  assert.deepStrictEqual(await s.picks(), []);
  assert.deepStrictEqual(s.ok(await s.m.helpers()).body.removed, []);
  assert.strictEqual((await s.join(linkOf(await s.pick()))).state, 'in');
});

test('leaving is not removal: the link still works for that browser, with the role the host gave since', async (t) => {
  const s = await setup(t);
  const link = linkOf(await s.pick());
  const got = await s.join(link);
  s.ok(await s.call('POST', `/api/cohost/${s.m.code}/role`, { headers: s.m.host, body: { id: got.seat.id, role: 'operator' } }));
  assert.deepStrictEqual((await s.picks()).map((p) => [p.state, p.role]), [['in', 'operator']]);
  s.ok(await s.call('POST', `/api/cohost/${s.m.code}/leave?t=${got.seat.cohostToken}`, { body: {} }));
  assert.deepStrictEqual((await s.picks()).map((p) => p.state), ['sent']);
  assert.strictEqual((await s.at(link, { guest: SURESH })).body.state, 'in');
  assert.strictEqual((await s.join(link)).seat.role, 'operator');
});

test('away for two minutes: the same link brings them back with the role the host gave, also under a new code', async (t) => {
  const s = await setup(t);
  const link = linkOf(await s.pick());
  const got = await s.join(link);
  s.ok(await s.call('POST', `/api/cohost/${s.m.code}/role`, { headers: s.m.host, body: { id: got.seat.id, role: 'operator' } }));
  const stop = new AbortController();
  const res = await fetch(`${s.base(0)}/api/cohost/${got.seat.code}/stream?t=${got.seat.cohostToken}`, { signal: stop.signal });
  await res.body.getReader().read();
  stop.abort(); await new Promise((ok) => setTimeout(ok, 100));
  s.later(125000); await s.m.here(); await s.apps[0].tick();
  s.ok(await s.m.helpers({ newCode: true }));
  assert.deepStrictEqual((await s.picks()).map((p) => [p.state, p.role]), [['sent', 'operator']]);
  const back = await s.join(link);
  assert.deepStrictEqual([back.state, back.seat && back.seat.role], ['in', 'operator']);
});

test('a new helper code stops an unused link and keeps who is in; closing the room stops everything', async (t) => {
  const s = await setup(t);
  const used = linkOf(await s.pick());
  const got = await s.join(used);
  const unused = linkOf(await s.pick('p-2', 'moderator', 'Maya'));
  s.ok(await s.m.helpers({ newCode: true }));
  assert.strictEqual((await s.at(unused)).body.state, 'gone');
  assert.deepStrictEqual((await s.picks()).map((p) => p.ref), ['p-1']);
  assert.strictEqual((await s.at(used, { guest: SURESH })).body.state, 'in');
  s.ok(await s.m.close());
  assert.strictEqual((await s.at(used, { guest: SURESH })).body.state, 'gone');
  assert.notStrictEqual((await s.seatCall(got.seat)).status, 200);
});

test('both Operator places taken at the press: in as a Moderator, and told', async (t) => {
  const s = await setup(t);
  const links = [];
  for (const [i, name] of ['A', 'B', 'C'].entries()) links.push(linkOf(await s.pick('p' + i, 'operator', name)));
  const seats = [];
  for (const [i, link] of links.entries()) seats.push((await s.join(link, { guest: String(i + 1).repeat(64) })).seat);
  assert.deepStrictEqual(seats.map((x) => x.role), ['operator', 'operator', 'moderator']);
  assert.match(seats[2].notice, /seats are full/);
});

test('at most 30 links waiting; sending one again is not another', async (t) => {
  const s = await setup(t, { connect: false });
  for (let i = 0; i < 30; i++) { await s.pick('p' + i); if (i % 20 === 19) s.later(61000); await s.m.here(); }
  assert.strictEqual((await s.m.helpers({ pick: { ref: 'more', name: 'A', role: 'moderator' } })).status, 409);
  await s.pick('p3');
  s.ok(await s.m.helpers({ unpick: 'p4' }));
  await s.pick('more');
});

test('two instances over one cache: picked on one, joined on the other', async (t) => {
  const s = await setup(t, { servers: 2 });
  const link = linkOf(await s.pick());
  const got = s.ok(await s.call('POST', '/api/rooms/pick', { on: 1, headers: { 'x-greenroom': '1' }, body: { link, guest: SURESH, join: true } })).body;
  assert.strictEqual(got.state, 'in');
  assert.deepStrictEqual((await s.picks()).map((p) => p.state), ['in']);
});

test('the page’s words', () => {
  const { pickView } = require('../../short-link/site/rooms/helper.js');
  const at = (state, more) => pickView({ state, room: 'Book reading', host: 'Ada', name: 'Suresh', role: 'moderator', ...more });
  assert.deepStrictEqual(at('ready'), { title: 'Help in Book reading', text: 'Ada made you a Moderator.', who: 'This link is for Suresh.', press: 'Join as Moderator' });
  assert.strictEqual(at('ready', { role: 'operator' }).text, 'Ada made you an Operator.');
  assert.strictEqual(at('used').title, 'This link has been used');
  assert.strictEqual(at('gone').title, 'This link has stopped working');
  assert.strictEqual(at('used').text, 'Ask the host for a new one.');
});

test('the address: /rooms/helper/ shows the room page, and #in= is the link', () => {
  const R = require('../../short-link/site/rooms/rules.js');
  assert.deepStrictEqual(R.target('#in=' + 'a'.repeat(32)), { kind: 'pick', id: 'a'.repeat(32) });
  assert.strictEqual(R.target('#in=abc'), null);
  assert.strictEqual(require('../appsail/static-rules').resolve('/rooms/helper/').file, 'rooms/helper/index.html');
});

test('a wait or a dead end says what to do next', () => {
  const { view, pickView } = require('../../short-link/site/rooms/helper.js');
  const me = { name: 'Asha Rao', email: 'asha@example.com' };
  const at = (state, more) => view({ name: 'Book reading', me, state, ...more });
  assert.strictEqual(at('declined', { retryInMs: 1000 }).text, 'The host said not now. You can ask again in a moment.');
  assert.strictEqual(at('declined', { retryInMs: 0 }).text, 'The host said not now.');
  assert.strictEqual(at('full').text, 'The room is full. This page tries again by itself.');
  assert.strictEqual(at('own').yours, true);
  assert.strictEqual(pickView({ state: 'full', room: 'Book reading', host: 'Ada', name: 'S', role: 'moderator' }).note, 'The room is full. This page tries again by itself.');
});

// ---------- is their page on screen (crew-view.js, day-29-where-a-line-goes)

const view = (s, seat, shown, on = 0) => s.call('POST', `/api/cohost/${seat.code}/view?t=${seat.cohostToken}`, { on, body: { shown } });
const inView = async (s) => (await s.m.crew()).map((c) => c.inView);
const BEAT_MISSED = 16000;

test('a page says whether it is on screen; silence is not on screen; a page that never says has no answer', async (t) => {
  const s = await setup(t);
  const { seat } = await s.join(linkOf(await s.pick()));
  assert.deepStrictEqual(await inView(s), [undefined], 'an older page says nothing');
  assert.strictEqual((await view(s, seat, true)).status, 200);
  assert.deepStrictEqual(await inView(s), [true]);
  await view(s, seat, false);
  assert.deepStrictEqual(await inView(s), [false]);
  await view(s, seat, true);
  s.later(BEAT_MISSED);
  assert.deepStrictEqual(await inView(s), [false], 'a locked phone stops without a word');
  await view(s, seat, true);
  assert.deepStrictEqual(await inView(s), [true]);
  assert.strictEqual((await s.call('POST', `/api/cohost/${seat.code}/view?t=nope`, { body: { shown: true } })).status, 403);
});

test('what one instance heard, the others answer', async (t) => {
  const s = await setup(t, { servers: 2, env: { LIVE_CACHE_SEGMENT: 'live' } });
  const { seat } = await s.join(linkOf(await s.pick()));
  await view(s, seat, true);
  await view(s, seat, false, 1);
  assert.deepStrictEqual(await inView(s), [false]);
});

test('the host\u2019s line that also went by the call says so to their page, and nobody else can say it', async (t) => {
  const s = await setup(t);
  const { seat } = await s.join(linkOf(await s.pick()));
  const mine = s.ok(await s.call('POST', `/api/cohost/${s.m.code}/message`, { headers: s.m.host, body: { cid: 'line-0001', to: seat.id, text: 'Ready?', inZoom: true } })).body.record;
  assert.strictEqual(mine.inZoom, true);
  const theirs = s.ok(await s.call('POST', `/api/cohost/${seat.code}/message?t=${seat.cohostToken}`, { body: { cid: 'line-0002', to: 'host', text: 'Yes', inZoom: true } })).body.record;
  assert.strictEqual(theirs.inZoom, undefined);
  const records = s.ok(await s.seatCall(seat)).body.records.filter((r) => r.kind === 'message');
  assert.deepStrictEqual(records.map((r) => [r.text, r.inZoom === true]), [['Ready?', true], ['Yes', false]]);
});
