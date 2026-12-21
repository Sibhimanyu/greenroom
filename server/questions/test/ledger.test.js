'use strict';
// The session ledger (docs/specs/session-ledger.md): seq order, idempotent cid, versions, private visibility, catch-up with overlap, live state
// pushed with its value, heartbeat, the relay between instances (fake channel) and the Data Streams adapter (fake sdk). Never the real services.
const test = require('node:test');
const assert = require('node:assert');
const { EventEmitter } = require('node:events');
const crypto = require('node:crypto');
const L = require('../appsail/ledger-rules');
const { makeLedger } = require('../appsail/ledger');
const { makeLocalFanout, makeRelayFanout } = require('../appsail/fanout');
const { makeDataStreamsChannel, enabledFromEnv } = require('../appsail/datastreams-channel');
const { makeBus } = require('../appsail/bus');
const { makeCohost } = require('../appsail/cohost');
const { handle } = require('../appsail/core');

// Real-size ROWIDs (Development gives about 5.3e16, past 2^53): the cursor is a decimal string, S(n) is the n-th row's.
const BASE = 53069000530566406n;
const S = (n) => String(BASE + BigInt(n));

// A shared "Data Store": several ledgers (instances) can use the same one. ROWID order = insert order.
function sharedStore() {
  const s = { events: [], states: [], rowid: 0, failState: false, lateHold: [] };
  return Object.assign(s, {
    async insertSessionEvent(key, ev) { const seq = S(++s.rowid); s.events.push({ ...JSON.parse(JSON.stringify(ev)), seq, key }); return { seq }; },
    async listSessionEvents(key, { after = '0', overlap = 0 } = {}) {
      const mine = s.events.filter((e) => e.key === key);
      const list = after && after !== '0' ? mine.filter((e) => L.seqGt(e.seq, after)).concat(overlap ? mine.slice(-overlap) : []) : mine;
      return [...new Map(list.map((e) => [e.seq, JSON.parse(JSON.stringify(e))])).values()].sort((a, b) => L.seqCmp(a.seq, b.seq));
    },
    async listSessionEventVersions(key, eid) { return s.events.filter((e) => e.key === key && e.eid === eid).map((e) => JSON.parse(JSON.stringify(e))); },
    async upsertSessionState(key, k, value, seq, updated) { if (s.failState) throw new Error('store down'); s.states = s.states.filter((x) => !(x.code === key && x.key === k)); s.states.push({ code: key, key: k, value, seq, updated }); return true; },
    async listSessionState(key) { return s.states.filter((x) => x.code === key).map((x) => JSON.parse(JSON.stringify(x))); },
  });
}
const who = (id, role = 'operator') => ({ id, name: id.toUpperCase(), role });
const note = (id, text, by = who('ana'), extra = {}) => ({ eid: id, kind: 'note', cid: extra.cid || 'c-' + id, by, to: '', at: 1000, take_ms: null, end_ms: null, take_no: null, data: { author: by, text, editedAt: null, reactions: {} }, deleted: false, ...extra });
const msg = (id, from, to, text) => ({ eid: id, kind: 'message', cid: 'c-' + id, by: from, to, at: 1000, take_ms: null, end_ms: null, take_no: null, data: { text }, deleted: false });
const KEY = 'abc1';

test('seq is the row id: it grows with every version, in the order they were stored', async () => {
  const store = sharedStore();
  const led = makeLedger();
  const a = await led.append(KEY, store, note('n1', 'one'));
  const b = await led.append(KEY, store, note('n2', 'two'));
  const c = await led.append(KEY, store, { ...note('n1', 'one, fixed', who('ana'), { cid: 'edit-1' }) });
  assert.deepStrictEqual([a.event.seq, b.event.seq, c.event.seq], [S(1), S(2), S(3)]);
  assert.deepStrictEqual([a.event.ver, b.event.ver, c.event.ver], [1, 1, 2], 'a change is a new version of the same eid');
  assert.deepStrictEqual(led.since(KEY, '0', { isHost: true }).map((e) => [e.eid, e.ver]), [['n2', 1], ['n1', 2]], 'readers get the latest version of each eid');
});

test('the same cid from the same person is the same write; another person with that cid is another write', async () => {
  const store = sharedStore();
  const led = makeLedger();
  const first = await led.append(KEY, store, note('n1', 'one', who('ana'), { cid: 'x' }));
  const again = await led.append(KEY, store, note('n9', 'one again', who('ana'), { cid: 'x' }));
  assert.strictEqual(again.duplicate, true);
  assert.strictEqual(again.event.eid, 'n1');
  assert.strictEqual(store.events.length, 1);
  const other = await led.append(KEY, store, note('n2', 'bo', who('bo'), { cid: 'x' }));
  assert.ok(!other.duplicate);
  assert.ok(other.event.seq > first.event.seq);
});

test('two instances that both insert the same write: the reader keeps the earlier row and hides the later one', async () => {
  const store = sharedStore();
  const a = makeLedger(), b = makeLedger();
  await b.load(KEY, store);   // b has read the (empty) ledger already
  await a.append(KEY, store, note('nA', 'one', who('ana'), { cid: 'same' }));
  await b.append(KEY, store, note('nB', 'one', who('ana'), { cid: 'same' }));   // b had not read a's row yet: the rare duplicate the spec accepts
  assert.strictEqual(store.events.length, 2);
  const fresh = makeLedger();
  await fresh.load(KEY, store);
  assert.deepStrictEqual(fresh.since(KEY, 0, { isHost: true }).map((e) => e.eid), ['nA']);
});

test('versions are rows, never updates: the highest ver wins, ties go to the later row', async () => {
  const store = sharedStore();
  const led = makeLedger();
  await led.append(KEY, store, note('n1', 'v1'));
  await led.append(KEY, store, note('n1', 'v2', who('ana'), { cid: 'e2' }));
  // another instance wrote a version 2 as well (it did not know about ours)
  store.events.push({ ...note('n1', 'v2 elsewhere', who('ana'), { cid: 'e3' }), ver: 2, seq: S(++store.rowid), key: KEY });
  const fresh = makeLedger();
  await fresh.load(KEY, store);
  assert.strictEqual(fresh.latest(KEY, 'n1').data.text, 'v2 elsewhere');
  assert.strictEqual(store.events.length, 3, 'nothing was updated in place');
});

test('private messages are visible to their two people and the host; other kinds to everyone; a page asks for page kinds only', async () => {
  const store = sharedStore();
  const led = makeLedger();
  await led.append(KEY, store, note('n1', 'public'));
  await led.append(KEY, store, msg('m1', who('ana'), 'bo', 'psst'));
  await led.append(KEY, store, { eid: 'e1', kind: 'rec.start', cid: 'r1', by: { id: 'mac', name: 'Host', role: 'host' }, to: '', at: 5, take_ms: 0, end_ms: null, take_no: 1, data: {}, deleted: false });
  const ids = (p) => led.since(KEY, 0, p).map((e) => e.eid);
  assert.deepStrictEqual(ids({ personId: 'ana', pageOnly: true }), ['n1', 'm1']);
  assert.deepStrictEqual(ids({ personId: 'bo', pageOnly: true }), ['n1', 'm1']);
  assert.deepStrictEqual(ids({ personId: 'cy', pageOnly: true }), ['n1'], 'a third person never sees the message');
  assert.deepStrictEqual(ids({ personId: 'cy' }), ['n1', 'e1'], 'a rec event is public');
  assert.deepStrictEqual(ids({ isHost: true }), ['n1', 'm1', 'e1']);
});

test('catch-up: after=<seq> brings what is newer AND the overlap, and a refresh finds rows another instance wrote (below the cursor too)', async () => {
  const store = sharedStore();
  const mine = makeLedger({ refreshMs: 0 });
  const seen = [];
  const other = makeLedger({ onEvent: (k, ev, o) => seen.push([ev.eid, !!(o && o.foreign)]), refreshMs: 0 });
  for (let i = 1; i <= 5; i++) await mine.append(KEY, store, note('n' + i, 'x' + i));
  await other.load(KEY, store);
  // a row that committed LATE: it got a row id below a cursor the reader already holds (simulate: lower seq pushed after seq 6)
  await mine.append(KEY, store, note('n6', 'six'));
  store.events.push({ ...note('late', 'late one'), ver: 1, seq: S(0), key: KEY });   // a ROWID below every row the reader holds, but it arrives after 6
  await other.refresh(KEY, store, { force: true });
  assert.deepStrictEqual(seen.map((x) => x[0]).sort(), ['late', 'n6'], 'found by the refresh, announced to this process only (foreign)');
  assert.ok(seen.every((x) => x[1]));
  const after = other.since(KEY, S(6), { isHost: true });
  assert.ok(after.some((e) => e.eid === 'late'), 'the overlap hands the late row to a reader whose cursor is past it');
  assert.strictEqual(other.last(KEY), S(6));
});

test('live state: the push carries the value at once, saving comes after and a failed save never blocks or undoes the push', async () => {
  const store = sharedStore();
  const pushes = [];
  const logs = [];
  const led = makeLedger({ onState: (k, key, value, seq, at) => pushes.push({ key, value, at, saved: store.states.length }), log: (m) => logs.push(m) });
  const r = led.setState(KEY, store, 'joinCard', { on: true, by: who('ana'), at: 50 }, 50);
  assert.strictEqual(r.changed, true);
  assert.deepStrictEqual(pushes.map((p) => [p.key, p.value.on, p.saved]), [['joinCard', true, 0]], 'pushed before anything was saved');
  await led.flush(KEY);
  assert.strictEqual(store.states.length, 1);
  assert.strictEqual(led.setState(KEY, store, 'joinCard', { on: true, by: who('ana'), at: 60 }, 60).changed, false, 'the same value says nothing new');
  assert.strictEqual(led.setState(KEY, store, 'joinCard', { on: false, by: who('bo'), at: 40 }, 40).changed, false, 'an older write loses (last write wins by time)');
  store.failState = true;
  assert.strictEqual(led.setState(KEY, store, 'question', { id: '123456', text: 'Why?', by: who('ana'), at: 70 }, 70).changed, true);
  await led.flush(KEY);
  assert.strictEqual(pushes.length, 2);
  assert.ok(logs.some((m) => /could not save state question/.test(m)));
  assert.deepStrictEqual(Object.keys(led.states(KEY)).sort(), ['joinCard', 'question']);
  assert.strictEqual(led.setState(KEY, store, 'nonsense', { a: 1 }).invalid, true);
});

test('rules: recording time from rec.* events, the stored data always fits 10,000 characters, the key fits varchar16', () => {
  const ev = (kind, at, seq) => ({ kind, at, seq });
  const evs = [ev('rec.start', 1000, 1), ev('rec.pause', 6000, 2), ev('rec.resume', 9000, 3), ev('rec.stop', 12000, 4)];
  assert.strictEqual(L.takeMsAt(evs, 500), null, 'nothing started yet');
  assert.strictEqual(L.takeMsAt(evs, 4000), 3000);
  assert.strictEqual(L.takeMsAt(evs, 7000), 5000, 'paused: the clock stands still');
  assert.strictEqual(L.takeMsAt(evs, 10000), 6000);
  assert.strictEqual(L.takeMsAt(evs, 99999), 8000, 'stopped');
  const big = { author: who('a'), text: 'x'.repeat(2000), editedAt: null, reactions: { '+1': Array.from({ length: 300 }, (_, i) => ({ id: 'p' + i, name: 'Person number ' + i })) } };
  const fit = L.fitData(big);
  assert.ok(fit.length <= L.DATA_MAX);
  assert.strictEqual(JSON.parse(fit).text.length, 2000, 'the words are kept whole while reactions can go');
  const huge = L.fitData({ text: 'y'.repeat(30000) });
  assert.ok(huge.length <= L.DATA_MAX);
  assert.strictEqual(JSON.parse(huge).truncated, true, 'cut text says so');
  assert.ok(L.sessionKey({ id: '9223372036854775807' }).length <= 16);
  assert.strictEqual(L.sessionKey({ id: '36', code: '123456' }), '10');
  assert.strictEqual(L.sessionKey({ code: '123456' }), '123456');
  assert.deepStrictEqual(L.publicState('question', { id: '1', text: 'Why?', by: who('ana'), at: 5 }), { id: '1', text: 'Why?', at: 5 }, 'the audience never gets the crew names');
});

// ---- the crew path on top of it: a real cohost room, a fake store
function fakeRes() { const r = new EventEmitter(); r.chunks = []; r.write = (c) => { r.chunks.push(c); return true; }; r.end = () => r.emit('close'); r.text = () => r.chunks.join(''); return r; }
const frames = (res, name) => [...res.text().matchAll(new RegExp('event: ' + name + '\\ndata: (.*)\\n\\n', 'g'))].map((m) => JSON.parse(m[1]));
let T = 5000;
async function room(extra = {}) {
  const store = Object.assign(sharedStore(), {
    sessions: {},
    async getSession(c) { return store.sessions[c] || null; },
    async getSessionByTeamCode(c) { return Object.values(store.sessions).find((x) => x.team_code === c) || null; },
    async createSession(x) { store.sessions[x.code] = { ...x, id: '8100' + Object.keys(store.sessions).length }; },
    async endSession() {}, async closeSession() {},
    ...(extra.store || {}),
  });
  let n = 0;
  const created = await handle({ method: 'POST', path: '/api/questions/session', body: { title: 't', teamCode: true }, store, now: 1000, randomBytes: (len) => Buffer.alloc(len, 0).map((_, i) => (++n * 31 + i * 7) % 251) });
  const { teamCode: code, hostKey } = created.body;
  const lives = [];
  const cohost = makeCohost({ legacyKnock: true, randomBytes: crypto.randomBytes, setInterval: () => ({ unref() {} }), startSeq: 0, clock: () => T, onLive: (aud, key, value, at) => lives.push({ aud, key, value, at }), ...(extra.cohost || {}) });
  let clock = 2000;
  const call = (method, path, o = {}) => cohost.handle({ method, path: '/api/cohost' + path, headers: o.headers || {}, query: o.query || {}, body: o.body, store, now: o.now || (clock += 10), ip: '1.1.1.1', limits: null });
  const host = { 'x-host-key': hostKey };
  await call('POST', `/${code}/open`, { headers: host, body: {} });
  const j = await call('POST', '/join', { body: { code, name: 'Ana' } });
  await call('POST', `/${code}/admit`, { headers: host, body: { id: j.body.knockId, allow: true, role: 'operator' } });
  const ana = { t: j.body.cohostToken }, anaId = j.body.knockId;
  const stream = async () => { const res = fakeRes(); const r = await call('GET', `/${code}/stream`, { query: ana }); cohost.subscribe(res, r.stream, { ip: '1.1.1.1', now: T }); return res; };
  return { store, cohost, call, code, host, ana, anaId, stream, lives, aud: created.body.code };
}

test('the Mac as a producer: rec.* events are idempotent by cid, get the take time, and a page cannot send them', async () => {
  const c = await room();
  const send = (body, headers = c.host) => c.call('POST', `/${c.code}/event`, { headers, body });
  const a = await send({ cid: 'r-1', kind: 'rec.start', take_no: 1 });
  assert.strictEqual(a.status, 201);
  assert.strictEqual(a.body.event.kind, 'rec.start');
  assert.strictEqual(a.body.event.take, 0);
  const dup = await send({ cid: 'r-1', kind: 'rec.start', take_no: 1 });
  assert.strictEqual(dup.status, 200);
  assert.strictEqual(dup.body.duplicate, true);
  assert.strictEqual(c.store.events.length, 1, 'a retry never duplicates');
  assert.strictEqual((await send({ cid: 'r-2', kind: 'rec.bogus' })).status, 400);
  assert.strictEqual((await send({ cid: 'r-3', kind: 'rec.pause' }, c.ana ? { 'x-cohost-token': c.ana.t } : {})).status, 403);
  // the host's pull sees it; the crew's page-facing answer does not (a page only knows notes and messages)
  assert.deepStrictEqual((await c.call('GET', `/${c.code}/records`, { headers: c.host, query: { after: '0' } })).body.records.map((r) => r.kind), ['rec.start']);
  assert.deepStrictEqual((await c.call('GET', `/${c.code}/records`, { query: { ...c.ana, after: '0' } })).body.records, []);
});

test('the ledger key is the session, not the room code: rows are written under the session key', async () => {
  const c = await room();
  await c.call('POST', `/${c.code}/note`, { query: c.ana, body: { cid: 'n1', text: 'hi' } });
  const keys = new Set(c.store.events.map((e) => e.key));
  assert.strictEqual(keys.size, 1);
  const key = [...keys][0];
  assert.notStrictEqual(key, c.code);
  assert.match(key, /^[0-9a-z]{1,16}$/);
});

test('live state through a room: the crew stream and the audience hook get the VALUE at once; a second connection starts with the values', async () => {
  const c = await room();
  const s1 = await c.stream();
  // the Mac's snapshot: recording started, the join card on, a question on screen
  const snap = { sessionName: 'Class 4', recording: true, takeStartedAt: 1000, macNow: 4000, pausedAt: null, showJoinCard: true, shownQuestion: { id: '555555', text: 'What is a stream?', name: 'Dee' }, questions: [] };
  const r = await c.call('POST', `/${c.code}/state`, { headers: c.host, body: { rev: 1, state: snap } });
  assert.strictEqual(r.status, 200);
  const live = Object.fromEntries(frames(s1, 'live').map((f) => [f.key, f.value]));
  assert.strictEqual(live.recording.state, 'on');
  assert.strictEqual(live.recording.takeStartedAt, 1000);
  assert.strictEqual(live.joinCard.on, true);
  assert.strictEqual(live.question.id, '555555');
  assert.strictEqual(live.question.text, 'What is a stream?', 'the question travels with its words: nothing to fetch');
  assert.strictEqual(live.title.title, 'Class 4');
  // the audience: values only, never who did it
  const aud = Object.fromEntries(c.lives.map((l) => [l.key, l.value]));
  assert.deepStrictEqual(aud.question, { id: '555555', text: 'What is a stream?', at: aud.question.at });
  assert.ok(!('by' in aud.joinCard));
  // a pause is a new value, pushed once; the same snapshot again says nothing
  const before = frames(s1, 'live').length;
  await c.call('POST', `/${c.code}/state`, { headers: c.host, body: { rev: 2, state: { ...snap, macNow: 4200 } }, now: 9000 });
  assert.strictEqual(frames(s1, 'live').length, before, 'nothing changed: nothing pushed');
  await c.call('POST', `/${c.code}/state`, { headers: c.host, body: { rev: 3, state: { ...snap, macNow: 5000, pausedAt: 4800 } }, now: 9100 });
  const last = frames(s1, 'live').pop();
  assert.deepStrictEqual([last.key, last.value.state, last.value.pausedAt], ['recording', 'paused', 4800]);
  // a page that connects later starts with every value
  const s2 = await c.stream();
  assert.deepStrictEqual(frames(s2, 'live').map((f) => f.key).sort(), ['joinCard', 'question', 'recording', 'title']);
  // catch-up answers carry the values too
  const rec = await c.call('GET', `/${c.code}/records`, { query: { ...c.ana, after: '0' } });
  assert.strictEqual(rec.body.state.recording.value.state, 'paused');
});

test('a crew member turning the join card on pushes it before the Mac has said anything', async () => {
  const c = await room();
  const s1 = await c.stream();
  await c.call('POST', `/${c.code}/action`, { query: c.ana, body: { id: 'a1', rev: 0, type: 'setJoinCard', on: true } });
  const f = frames(s1, 'live').find((x) => x.key === 'joinCard');
  assert.strictEqual(f.value.on, true);
  assert.strictEqual(f.value.by.name, 'Ana');
});

test('heartbeat: the crew stream and the audience stream both send a named ping (a browser cannot see a comment); the Mac keeps the comment', async () => {
  const intervals = [];
  const c = await room({ cohost: { setInterval: (fn) => { intervals.push(fn); return { unref() {} }; } } });
  const s1 = await c.stream();
  intervals.forEach((fn) => fn());
  assert.ok(frames(s1, 'ping').length >= 1);
  assert.ok(/"t":\d+/.test(s1.text()));
  const bus = makeBus({ heartbeatMs: 5, payload: () => ({ live: { joinCard: { value: { on: true }, at: 9 } } }) });
  const aud = fakeRes(), mac = fakeRes();
  assert.ok(bus.subscribe('111111', aud, { ip: '9.9.9.9' }));
  assert.ok(bus.subscribe('111111', mac, { host: true }));
  assert.deepStrictEqual(frames(aud, 'live'), [{ key: 'joinCard', value: { on: true }, at: 9 }], 'a page that connects starts with the values');
  await new Promise((r) => setTimeout(r, 30));
  assert.ok(frames(aud, 'ping').length >= 1);
  assert.ok(!/event: ping/.test(mac.text()) && /: keep-alive/.test(mac.text()));
  bus.push('111111', 'live', { key: 'question', value: { id: '1' }, at: 10 });
  assert.deepStrictEqual(frames(aud, 'live').pop(), { key: 'question', value: { id: '1' }, at: 10 });
  assert.ok(!/event: live/.test(mac.text()), 'the Mac stream is not sent live frames');
  aud.end(); mac.end();
});

// ---- between instances
function fakeChannel() {
  const net = fakeChannel.net || (fakeChannel.net = { subs: [] });
  let handler = () => {}, reconnect = () => {};
  const ch = { published: [], publish: async (t) => { ch.published.push(t); for (const s of net.subs) s(t); }, onMessage: (fn) => { handler = fn; net.subs.push((t) => handler(t)); }, onReconnect: (fn) => { reconnect = fn; }, start() {}, stop() {}, fireReconnect: () => reconnect() };
  return ch;
}
test('relay: every instance publishes once, every other instance delivers it to its own streams; an instance skips its own messages', async () => {
  fakeChannel.net = { subs: [] };
  const chA = fakeChannel(), chB = fakeChannel();
  const gotA = [], gotB = [];
  const A = makeRelayFanout({ channel: chA, instanceId: 'A' });
  const B = makeRelayFanout({ channel: chB, instanceId: 'B' });
  A.subscribe((k, m, meta) => gotA.push([k, m.type, meta.remote]));
  B.subscribe((k, m, meta) => gotB.push([k, m.type, meta.remote]));
  A.publish('s1', { type: 'live', key: 'question', value: { id: '1' }, at: 5 });
  await new Promise((r) => setImmediate(r));
  assert.deepStrictEqual(gotA, [['s1', 'live', false]], 'A told its own streams once, did not hear itself again');
  assert.deepStrictEqual(gotB, [['s1', 'live', true]]);
  assert.strictEqual(chA.published.length, 1);
  const env = JSON.parse(chA.published[0]);
  assert.deepStrictEqual([env.s, env.i, env.m.type], ['s1', 'A', 'live']);
});

test('relay: a message too big for one hop becomes a poke; a reconnect asks the instance to reload from the store', async () => {
  fakeChannel.net = { subs: [] };
  const ch = fakeChannel();
  let resynced = 0;
  const A = makeRelayFanout({ channel: ch, instanceId: 'A', maxBytes: 200, onResync: () => { resynced++; } });
  A.publish('s1', { type: 'record', event: { seq: 77, eid: 'n1', data: { text: 'z'.repeat(500) } } });
  await new Promise((r) => setImmediate(r));
  assert.deepStrictEqual(JSON.parse(ch.published[0]).m, { type: 'poke', seq: 77 });
  ch.fireReconnect();
  assert.strictEqual(resynced, 1);
});

test('relay into a room: an event made on another instance reaches this instance\'s crew stream and its ledger memory', async () => {
  fakeChannel.net = { subs: [] };
  const chA = fakeChannel(), chB = fakeChannel();
  const fanA = makeRelayFanout({ channel: chA, instanceId: 'A' });
  const fanB = makeRelayFanout({ channel: chB, instanceId: 'B' });
  const store = sharedStore();
  Object.assign(store, { sessions: {}, async getSession(c) { return store.sessions[c] || null; }, async getSessionByTeamCode(c) { return Object.values(store.sessions).find((x) => x.team_code === c) || null; }, async createSession(x) { store.sessions[x.code] = { ...x, id: '8200' }; }, async endSession() {}, async closeSession() {} });
  let n = 0;
  const created = await handle({ method: 'POST', path: '/api/questions/session', body: { title: 't', teamCode: true }, store, now: 1000, randomBytes: (len) => Buffer.alloc(len, 0).map((_, i) => (++n * 31 + i * 7) % 251) });
  const { teamCode: code, hostKey } = created.body;
  const mk = (fanout) => makeCohost({ legacyKnock: true, randomBytes: crypto.randomBytes, setInterval: () => ({ unref() {} }), startSeq: 0, clock: () => T, fanout, refreshMs: 0 });
  const A = mk(fanA), B = mk(fanB);
  let clock = 2000;
  const at = (ch) => (m, p, o = {}) => ch.handle({ method: m, path: '/api/cohost' + p, headers: o.headers || {}, query: o.query || {}, body: o.body, store, now: o.now || (clock += 10), ip: '1.1.1.1', limits: null });
  const a = at(A), b = at(B);
  const host = { 'x-host-key': hostKey };
  await a('POST', `/${code}/open`, { headers: host, body: {} });
  await b('POST', `/${code}/open`, { headers: host, body: {} });
  // Ana joins through B (her stream is on B); the Mac talks to A
  const j = await b('POST', '/join', { body: { code, name: 'Ana' } });
  await b('POST', `/${code}/admit`, { headers: host, body: { id: j.body.knockId, allow: true, role: 'operator' } });
  const anaB = { t: j.body.cohostToken };
  const res = fakeRes();
  const st = await b('GET', `/${code}/stream`, { query: anaB });
  B.subscribe(res, st.stream, { ip: '1.1.1.1', now: T });
  const ev = await a('POST', `/${code}/event`, { headers: host, body: { cid: 'r1', kind: 'rec.start', take_no: 1 } });
  assert.strictEqual(ev.status, 201);
  await a('POST', `/${code}/state`, { headers: host, body: { rev: 1, state: { sessionName: 'Over there', showJoinCard: true } } });
  await new Promise((r) => setImmediate(r));
  assert.ok(frames(res, 'live').some((f) => f.key === 'joinCard' && f.value.on === true), 'a live value made on instance A arrives on B\'s stream');
  assert.ok(B.ledger.all(L.sessionKey(store.sessions[created.body.code])).some((e) => e.kind === 'rec.start'), 'and in B\'s ledger memory');
});

// ---- the Data Streams adapter, with a fake sdk
test('Data Streams adapter: subscribes after open, acks every message, reconnects with a fresh token and tells the caller to reload', async () => {
  const log = [];
  const sockets = [];
  let tokens = 0;
  class FakeSocket extends EventEmitter {
    constructor(opts) { super(); this.opts = opts; this.acks = 0; this.subs = []; sockets.push(this); }
    on(e, f) { return super.on(e, f); }
    subscribe(t) { this.subs.push(t); }
    unsubscribe() { log.push('unsubscribe'); }
    close() { log.push('close'); }
    sendAck() { this.acks++; }
    isConnected() { return false; }
  }
  class FakeStreams {
    async publishData(ch, text) { log.push(['publish', ch, text]); return true; }
    async getTokenPair(ch, who) { tokens++; return { 'wss-id': 'sub_' + who.userId + '_' + tokens, key: 'k' + tokens, url: 'host.example', 'channel-id': ch }; }
  }
  const timers = [];
  const got = [];
  let resynced = 0;
  const ch = makeDataStreamsChannel({ channelId: 'C1', userId: 'U1', getApp: async () => ({}), sdk: () => ({ DataStreams: FakeStreams, DataStreamsWebSocket: FakeSocket }), setTimer: (fn, ms) => { timers.push({ fn, ms }); return timers.length; }, clearTimer: () => {}, log: () => {} });
  ch.onMessage((t) => got.push(t));
  ch.onReconnect(() => { resynced++; });
  await ch.start();
  assert.strictEqual(sockets[0].opts.zuid, 'sub_U1_1', 'the token key is hyphenated: wss-id');
  assert.deepStrictEqual(sockets[0].subs, [], 'never subscribed before open');
  sockets[0].emit('open');
  assert.deepStrictEqual(sockets[0].subs, ['0'], 'live only: never -2');
  sockets[0].emit('message', { data: '{"a":1}', streamingId: '9' });
  assert.deepStrictEqual(got, ['{"a":1}']);
  assert.strictEqual(sockets[0].acks, 1);
  await ch.publish('hello');
  assert.deepStrictEqual(log.find((x) => Array.isArray(x)), ['publish', 'C1', 'hello']);
  // a real error: old session released, a fresh token, reload from the store once it is open again
  sockets[0].emit('error', { code: 3000, message: 'auth' });
  assert.strictEqual(sockets.length, 1, 'an error alone never tears the socket down: the client may come back by itself');
  timers.pop().fn();                    // the watchdog: still down after WATCH_MS, so reconnect (after the backoff)
  await timers.pop().fn();
  assert.strictEqual(sockets.length, 2);
  assert.ok(log.includes('unsubscribe'));
  assert.strictEqual(sockets[1].opts.zuid, 'sub_U1_2');
  sockets[1].emit('open');
  assert.deepStrictEqual(sockets[1].subs, ['0']);
  assert.strictEqual(resynced, 1);
  // the expected error after our own unsubscribe changes nothing
  const n = sockets.length;
  sockets[1].emit('error', { code: 1000 });
  assert.strictEqual(sockets.length, n);
  assert.deepStrictEqual(enabledFromEnv({ DATASTREAMS_CHANNEL_ID: ' 123 ', DATASTREAMS_USER_ID: '9' }), { channelId: '123', userId: '9' });
  assert.strictEqual(enabledFromEnv({ DATASTREAMS_CHANNEL_ID: '123' }), null, 'unset: this process only');
});

test('store: a 429 from the Data Store is retried with a pause, other errors are thrown at once', async () => {
  const { withRetry } = require('../appsail/store');
  let tries = 0; const pauses = [];
  const v = await withRetry(async () => { if (++tries < 3) throw Object.assign(new Error('429 Too Many Requests'), { statusCode: 429 }); return 'ok'; }, { pause: async (ms) => pauses.push(ms) });
  assert.strictEqual(v, 'ok');
  assert.strictEqual(tries, 3);
  assert.strictEqual(pauses.length, 2);
  assert.ok(pauses[1] > pauses[0]);
  tries = 0;
  await assert.rejects(() => withRetry(async () => { tries++; throw new Error('boom'); }, { pause: async () => {} }), /boom/);
  assert.strictEqual(tries, 1);
});

// ---- the pages' pure rules
test('crew page: live values are applied from the value alone, the newest wins, the overlap never counts as news', () => {
  const R = require('../../short-link/site/cohost/rules.js');
  let m = R.liveMerge({}, 'question', { id: '1' }, 100);
  assert.strictEqual(R.liveMerge(m, 'question', { id: '0' }, 90), m, 'an older value changes nothing');
  assert.strictEqual(R.liveMerge(m, 'question', { id: '2' }, 110).question.value.id, '2');
  const slot = R.liveToSlot(null, 'question', { id: '7', by: { id: 'k', name: 'Ana' }, at: 5 }, 5);
  assert.deepStrictEqual([slot.question.value, slot.question.by.name], ['7', 'Ana']);
  assert.strictEqual(R.liveToSlot(slot, 'joinCard', { on: true, by: null, at: 6 }, 6).joinCard.value, true);
  const st = { recording: false, showJoinCard: false, sessionName: 'A', questions: [{ id: '7', status: 'new' }, { id: '8', status: 'shown' }] };
  const rec = R.liveToState(st, 'recording', { state: 'paused', takeStartedAt: 1000, pausedAt: 4000, pausedTotalMs: 0 });
  assert.deepStrictEqual([rec.recording, rec.paused, rec.takeStartedAt, rec.pausedAt], [true, true, 1000, 4000]);
  const off = R.liveToState(rec, 'recording', { state: 'off' });
  assert.deepStrictEqual([off.recording, off.paused, off.takeStartedAt], [false, false, null]);
  const q = R.liveToState(st, 'question', { id: '7', text: 'Hi' });
  assert.deepStrictEqual(q.questions.map((x) => x.status), ['shown', 'new']);
  assert.strictEqual(q.shownQuestion.text, 'Hi');
  assert.strictEqual(R.liveToState(st, 'title', { title: 'B' }).sessionName, 'B');
  assert.strictEqual(R.newRecords([{ seq: 7 }, { seq: 8 }, { seq: 9 }], 9).length, 0);
  assert.strictEqual(R.newRecords([{ seq: 8 }, { seq: 12 }], 9).length, 1);
});

test('ask page: a dead stream is one that has been silent for 45 s; backoff grows to 15 s; the question on screen is applied without a fetch', () => {
  const G = require('../../short-link/site/ask/qrparse.js');
  assert.strictEqual(G.streamStale(1000, 1000 + 44000), false);
  assert.strictEqual(G.streamStale(1000, 1000 + 46000), true);
  assert.strictEqual(G.streamStale(1000, 1000 + 26000, 25000), true, 'after the phone wakes the limit is shorter');
  assert.strictEqual(G.streamStale(0, 5), true, 'never heard anything');
  assert.deepStrictEqual([0, 1, 2, 3, 4, 9].map((a) => G.backoff(a, 0.5)), [1000, 2000, 5000, 10000, 15000, 15000]);
  const list = [{ id: '1', status: 'shown' }, { id: '2', status: 'new' }];
  const r = G.liveShown(list, { id: '2', text: 'x' });
  assert.deepStrictEqual(r.list.map((q) => q.status), ['new', 'shown']);
  assert.strictEqual(r.known, true);
  assert.strictEqual(G.liveShown(list, { id: '9' }).known, false, 'a question the page has not read yet: read the list once');
  assert.deepStrictEqual(G.liveShown(list, { id: null }).list.map((q) => q.status), ['new', 'new']);
  assert.strictEqual(G.liveShown(list, { id: null }).known, true);
});

test('real-size cursors: a ROWID past 2^53 is a decimal string and is compared as a number-free string', async () => {
  // two ids a Number cannot tell apart
  assert.strictEqual(Number('53069000530566407'), Number('53069000530566408'));
  assert.strictEqual(L.toSeq('53069000530566407'), '53069000530566407');
  assert.strictEqual(L.toSeq(53069000530566407), null, 'a Number past 2^53 has lost digits already: refused, never guessed');
  assert.strictEqual(L.toSeq(53069000530566407n), '53069000530566407');
  assert.strictEqual(L.toSeq('007'), '7');
  assert.strictEqual(L.toSeq('12x'), null);
  assert.strictEqual(L.seqCmp('53069000530566407', '53069000530566408'), -1);
  assert.strictEqual(L.seqCmp('53069000530566408', '53069000530566407'), 1);
  assert.strictEqual(L.seqCmp('53069000530566407', '53069000530566407'), 0);
  assert.strictEqual(L.seqCmp('999999999999999', '1000000000000000'), -1, 'by length first');
  assert.strictEqual(L.seqCmp('0', '5'), -1);
  assert.strictEqual(L.seqMax('53069000530566407', '53069000530566408'), '53069000530566408');
  assert.strictEqual(L.cursorOf('53069000530566407'), '53069000530566407');
  assert.strictEqual(L.cursorOf(undefined), '0');
  assert.strictEqual(L.cursorOf('x'), '0');
  assert.strictEqual(L.cursorOf(53069000530566407), '0', 'a lossy Number is not a cursor');
  assert.strictEqual(L.seqNext('53069000530566407'), '53069000530566408');
  assert.deepStrictEqual(L.eventFromRow({ ROWID: '53069000530566407', eid: 'a', kind: 'note', ver: '1', by_id: 'x', data: '{}', deleted: 'false' }).seq, '53069000530566407');
  // the ledger: the cursor distinguishes row +1, and catch-up from the first row returns only the second
  const store = sharedStore();
  store.rowid = 0;
  const led = makeLedger();
  const a = await led.append(KEY, store, note('n1', 'one'));
  const b = await led.append(KEY, store, note('n2', 'two'));
  assert.deepStrictEqual([a.event.seq, b.event.seq], ['53069000530566407', '53069000530566408']);
  assert.strictEqual(led.last(KEY), '53069000530566408');
  assert.deepStrictEqual(led.since(KEY, a.event.seq, { isHost: true, overlap: false }).map((e) => e.eid), ['n2']);
  assert.deepStrictEqual(led.since(KEY, b.event.seq, { isHost: true, overlap: false }), []);
  // a record carries the string, JSON keeps it a string
  const rec = L.recordFromEvent(b.event);
  assert.strictEqual(JSON.parse(JSON.stringify(rec)).seq, '53069000530566408');
  // the memory fallback (a store with no ROWIDs) counts in strings too
  const mem = makeLedger();
  const m1 = await mem.append(KEY, {}, note('n1', 'one'));
  const m2 = await mem.append(KEY, {}, note('n2', 'two'));
  assert.deepStrictEqual([typeof m1.event.seq, L.seqCmp(m2.event.seq, m1.event.seq)], ['string', 1]);
});

test('crew page: real-size cursors stay strings; +1 on a ROWID a Number cannot tell apart is still news', () => {
  const R = require('../../short-link/site/cohost/rules.js');
  const a = '53069000530566407', b = '53069000530566408';
  assert.strictEqual(R.seqCmp(a, b), -1);
  assert.strictEqual(R.seqGt(b, a), true);
  assert.strictEqual(R.seqGt(a, a), false);
  assert.strictEqual(R.seqCmp('999999999999999', '1000000000000000'), -1);
  assert.strictEqual(R.seqMax(a, b), b);
  assert.strictEqual(R.isSeq(53069000530566407), false, 'a Number past 2^53 has lost digits');
  assert.deepStrictEqual(R.newRecords([{ seq: a }, { seq: b }], a).map((x) => x.seq), [b]);
  assert.strictEqual(R.newRecords([{ seq: a }, { seq: b }], b).length, 0);
  let s = R.recStore();
  assert.strictEqual(s.last, '0');
  const rec = (seq, text) => ({ kind: 'note', id: 'n1', seq, text, at: 1, by: { id: 'u' }, deleted: false });
  s = R.recIngest(s, rec(a, 'one'));
  assert.strictEqual(s.last, a);
  s = R.recIngest(s, rec(b, 'two'));
  assert.deepStrictEqual([s.last, s.notes.n1.text], [b, 'two']);
  assert.strictEqual(R.recIngest(s, rec(a, 'stale')).notes.n1.text, 'two', 'the older ROWID never overwrites, though a Number could not tell them apart');
});
