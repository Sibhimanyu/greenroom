'use strict';
// Live truth on the server (docs/specs/live-truth.md): heartbeat, host lost, synthetic stop and its replacement, the gate, take stamps, auto sections,
// the ended room, the stage state and reactions.
const test = require('node:test');
const assert = require('node:assert');
const { EventEmitter } = require('node:events');
const crypto = require('node:crypto');
const { handle } = require('../appsail/core');
const { makeCohost } = require('../appsail/cohost');
const SR = require('../appsail/section-rules');
const { makeStage } = require('../appsail/stage');
const { makeReactions } = require('../appsail/reactions');

// A fake Data Store: sessions as in cohost.test.js, plus the session ledger methods (rows kept in an array, every version, ROWID = the cursor).
// `rows` is the old view of the same data ({code, item: {record, cid, cidBy}}) so the K2 to K4 assertions below read as they did.
const LR = require('../appsail/ledger-rules');
// Real-size ROWIDs (Development gives about 5.3e16, past 2^53): the cursor is a decimal string, and S(n) is the n-th row's.
const BASE = 53069000530566406n;
const S = (n) => String(BASE + BigInt(n));
function fakeStore() {
  let rowid = 0;
  const s = { sessions: {}, qs: [], events: [], states: [], deleted: [], failInsert: false, inserts: 0, missing: false };
  Object.defineProperty(s, 'rows', { get: () => s.events.map((e) => ({ code: e.key, item: { record: LR.recordFromEvent(e), cid: e.cid, cidBy: e.by.id } })) });
  return Object.assign(s, {
    async getSession(c) { return s.sessions[c] || null; },
    async getSessionByTeamCode(c) { return Object.values(s.sessions).find((x) => x.team_code === c) || null; },
    async endSession(c, now) { s.sessions[c].expires_at = now; },
    async closeSession(c) { s.sessions[c].is_open = false; },
    async createSession(x) { s.sessions[x.code] = { ...x, id: String(7000000 + Object.keys(s.sessions).length) }; },
    async insertSessionEvent(key, ev) {
      if (s.failInsert) throw new Error('store down');
      if (s.missing) return false;
      s.inserts++;
      const seq = S(++rowid);
      s.events.push({ ...JSON.parse(JSON.stringify(ev)), seq, key });
      return { seq };
    },
    async listSessionEvents(key, { after = '0', overlap = 0 } = {}) {
      const mine = s.events.filter((e) => e.key === key);
      const list = after && after !== '0' ? mine.filter((e) => LR.seqGt(e.seq, after)).concat(overlap ? mine.slice(-overlap) : []) : mine;
      return [...new Map(list.map((e) => [e.seq, JSON.parse(JSON.stringify(e))])).values()].sort((a, b) => LR.seqCmp(a.seq, b.seq));
    },
    async countRecentQuestions() { return 0; },
    async insertQuestion(q) { s.qs.push(q); return String(s.qs.length); },
    async upsertSessionState(key, k, value, seq, updated) { s.states = s.states.filter((x) => !(x.key === k && x.code === key)); s.states.push({ code: key, key: k, value, seq, updated }); return true; },
    async listSessionState(key) { return s.states.filter((x) => x.code === key); },
    async deleteSessionLedger(key) { s.deleted.push(key); s.events = s.events.filter((e) => e.key !== key); },
  });
}
function fakeRes() {
  const r = new EventEmitter();
  r.chunks = []; r.ended = false;
  r.write = (c) => { r.chunks.push(c); return true; };
  r.end = () => { if (!r.ended) { r.ended = true; r.emit('close'); } };
  r.text = () => r.chunks.join('');
  return r;
}
const noTimers = () => ({ unref() {} });
let n = 0;
const rnd = (len) => Buffer.alloc(len, 0).map((_, i) => (++n * 31 + i * 7) % 251);


let T = 100000;
async function setup(extra = {}) {
  const store = fakeStore();
  const created = await handle({ method: 'POST', path: '/api/questions/session', body: { title: 't', teamCode: true }, store, now: 1000, randomBytes: rnd });
  const { teamCode: code, hostKey, code: audience } = created.body;
  const roomStates = [], ended = [];
  const stage = makeStage({ randomBytes: crypto.randomBytes, setInterval: noTimers, startSeq: 0, roomState: (c) => cohost.roomStateFor(c) });
  const cohost = makeCohost({
    legacyKnock: true, liveTruth: true, randomBytes: crypto.randomBytes, setInterval: noTimers, startSeq: 0, clock: () => T,
    onRoomState: (c, st) => { roomStates.push(st); stage.pushRoom(c, st); }, onEnded: async (o) => { ended.push(o); }, ...extra,
  });
  await store.openForAsk?.();
  store.sessions[audience].is_open = true;
  const call = (method, path, o = {}) => cohost.handle({ method, path: '/api/cohost' + path, headers: o.headers || {}, query: o.query || {}, body: o.body, store, now: o.now ?? T, ip: '1.1.1.1', limits: null });
  const host = { 'x-host-key': hostKey };
  await call('POST', `/${code}/open`, { headers: host, body: {} });
  return { store, cohost, stage, call, code, audience, host, hostKey, roomStates, ended };
}
const mac = (c, body, now) => c.call('POST', `/${c.code}/event`, { headers: c.host, body, now });
const ping = (c, now) => c.call('POST', `/${c.code}/ping`, { headers: c.host, now });
async function joined(c, name, role = 'operator') {
  const j = await c.call('POST', '/join', { body: { code: c.code, name } });
  await c.call('POST', `/${c.code}/admit`, { headers: c.host, body: { id: j.body.knockId, allow: true, role } });
  return { q: { t: j.body.cohostToken } };
}
const noteOf = (c, who, cid, text, now) => c.call('POST', `/${c.code}/note`, { query: who.q, body: { cid, text }, now });
const asked = (c, text, now) => handle({ method: 'POST', path: `/api/questions/session/${c.audience}/question`, body: { text, deviceId: 'dev1234567' }, store: c.store, now, gate: c.cohost.questionGate, onQuestion: c.cohost.recordQuestionEvent, randomBytes: rnd });
const events = (c, kind) => c.store.events.filter((e) => e.kind === kind);

test('LT1: ping answers the room state and counts as a host call; the room is live while it comes', async () => {
  T = 100000;
  const c = await setup();
  const r = await ping(c, T);
  assert.strictEqual(r.status, 200);
  assert.deepStrictEqual([r.body.host, r.body.ended, r.body.recording, r.body.takeNo], ['live', false, 'off', null]);
  assert.strictEqual((await c.call('POST', `/${c.code}/ping`, { headers: {}, now: T })).status, 403);
  for (let i = 1; i <= 6; i++) { T += 5000; await ping(c, T); await c.cohost.sweep(T); }
  assert.strictEqual(c.cohost.roomStateFor(c.code).host, 'live');
});

test('LT2: 20 s without a host call: lost, with a synthetic rec.stop at the last call; any host call brings it back', async () => {
  T = 100000;   // before the room opens: the shared host liveness only moves forward
  const c = await setup();
  const st = await mac(c, { cid: 'r1', kind: 'rec.start' }, T);
  assert.strictEqual(st.body.takeNo, 1);
  await ping(c, T + 5000);
  const last = T + 5000;
  await c.cohost.sweep(last + 20000);
  assert.strictEqual(c.cohost.roomStateFor(c.code).host, 'live');
  await c.cohost.sweep(last + 20001);
  await new Promise((r) => setImmediate(r));
  const lost = c.cohost.roomStateFor(c.code);
  assert.strictEqual(lost.host, 'lost');
  const stops = events(c, 'rec.stop');
  assert.strictEqual(stops.length, 1);
  assert.deepStrictEqual([stops[0].data.synth, stops[0].at, stops[0].take_no, stops[0].take_ms], [true, last, 1, 5000]);
  assert.strictEqual(lost.recording, 'off');
  assert.ok(c.roomStates.some((s) => s.host === 'lost'), 'pushed');
  // the host is back
  T = last + 30000;
  await ping(c, T);
  assert.strictEqual(c.cohost.roomStateFor(c.code).host, 'live');
});

test('LT5: the real rec.stop of that take replaces the synthetic one: the same event, the real time wins', async () => {
  T = 100000;
  const c = await setup();
  await mac(c, { cid: 'r1', kind: 'rec.start' }, T);
  await ping(c, T + 1000);
  await c.cohost.sweep(T + 30000);
  await new Promise((r) => setImmediate(r));
  assert.strictEqual(events(c, 'rec.stop').length, 1);
  const real = await mac(c, { cid: 'r2', kind: 'rec.stop', take_no: 1, at: T + 50000 }, T + 60000);
  assert.strictEqual(real.status, 201);
  const rows = events(c, 'rec.stop');
  assert.strictEqual(rows.length, 2, 'the synthetic row stays as version 1');
  assert.deepStrictEqual(rows.map((e) => e.ver), [1, 2]);
  assert.strictEqual(rows[1].eid, rows[0].eid);
  assert.strictEqual(rows[1].at, T + 50000);
  assert.strictEqual(rows[1].data.synth, undefined);
  assert.strictEqual(rows[1].take_ms, 50000);
  // it is recording again: a new take
  const again = await mac(c, { cid: 'r3', kind: 'rec.start' }, T + 70000);
  assert.strictEqual(again.body.takeNo, 2);
});

test('LT2: ten minutes without the host: the server ends the session at its last call and closes the room', async () => {
  T = 100000;
  const c = await setup();
  await ping(c, T);
  const a = await joined(c, 'Ana');
  await c.cohost.sweep(T + 600001);
  await new Promise((r) => setImmediate(r));
  assert.strictEqual(c.ended.length, 1);
  assert.deepStrictEqual([c.ended[0].at, c.ended[0].unexpected, c.ended[0].audienceCode], [T, true, c.audience]);
  const gone = await c.call('GET', `/${c.code}/poll`, { query: a.q, now: T + 600002 });
  assert.strictEqual(gone.status, 410);
  assert.strictEqual(gone.body.ended, true);
  const st = await c.stage.handle({ method: 'GET', path: `/api/stage/${c.code}/state`, headers: {}, query: {}, store: c.store, now: T + 600002, ip: '2.2.2.2' });
  assert.strictEqual(st.status, 200);
  assert.strictEqual(st.body.ended, true);
});

test('LT15: End session: every side is told the room ended and by whom at once, then the code answers 410', async () => {
  T = 100000;
  const c = await setup();
  const a = await joined(c, 'Ana');
  const res = fakeRes();
  const s = await c.call('GET', `/${c.code}/stream`, { query: a.q });
  c.cohost.subscribe(res, s.stream, { ip: '1.1.1.1', now: T });
  assert.match(res.text(), /event: room\ndata: \{"host":"live","ended":false/);
  c.cohost.closeRoom(c.code, T + 10, 'closed', { endedBy: 'Sam' });
  const text = res.text();
  assert.ok(/"ended":true[^\n]*"endedBy":"Sam"/.test(text), 'the ended room state comes first');
  assert.ok(text.indexOf('event: bye') > text.indexOf('"ended":true'));
  assert.strictEqual((await c.call('GET', `/${c.code}/knock`, { query: a.q })).status, 410);
  assert.strictEqual(c.cohost.roomStateFor(c.code).endedBy, 'Sam');
  assert.strictEqual(c.cohost.roomPublicFor(c.code).endedBy, undefined);
  // not a rotation: a rotation keeps the room's people and says nothing about ending
});

test('Control from the web off (Rooms): the close says why, so a page does not say the meeting ended; a plain close says nothing', async () => {
  for (const reason of ['web_off', 'closed']) {
    T = 100000;
    const c = await setup();
    const a = await joined(c, 'Ana');
    const res = fakeRes();
    const s = await c.call('GET', `/${c.code}/stream`, { query: a.q });
    c.cohost.subscribe(res, s.stream, { ip: '1.1.1.1', now: T });
    c.cohost.closeRoom(c.code, T + 10, reason);
    const why = reason === 'web_off' ? reason : undefined;
    assert.strictEqual(c.cohost.roomStateFor(c.code).reason, why);
    assert.match(res.text(), new RegExp(`event: bye\\ndata: \\{"reason":"${reason}"`));
    const after = await c.call('GET', `/${c.code}/knock`, { query: a.q });
    assert.deepStrictEqual([after.status, after.body.reason], [410, why]);
  }
});

test('LT10: notes, questions and chat are refused (a section is queued, SC26) with 409 not_recording unless a take is open and the host is there', async () => {
  T = 100000;
  const c = await setup();
  const a = await joined(c, 'Ana');
  const before = await noteOf(c, a, 'n1', 'too early', T);
  assert.deepStrictEqual([before.status, before.body], [409, { error: 'not_recording', phase: 'before' }]);
  const q0 = await asked(c, 'Early?', T);
  assert.deepStrictEqual([q0.status, q0.body.error, q0.body.phase], [409, 'not_recording', 'before']);
  assert.strictEqual((await mac(c, { cid: 'ch0', kind: 'chat', data: { from: 'X', text: 'hi' } }, T)).status, 409);
  const queuedEarly = await c.call('POST', `/${c.code}/section`, { query: a.q, body: { cid: 's0', name: 'x' }, now: T });
  assert.deepStrictEqual([queuedEarly.status, queuedEarly.body.held], [201, true], 'a section before recording is queued (SC26), the rest stay refused');
  await mac(c, { cid: 'r1', kind: 'rec.start' }, T);
  assert.strictEqual((await noteOf(c, a, 'n2', 'now', T + 1500)).body.record.take, 1.5);
  assert.strictEqual((await asked(c, 'Now?', T + 2000)).status, 201);
  assert.strictEqual((await mac(c, { cid: 'ch1', kind: 'chat', data: { from: 'X', text: 'hi' } }, T + 2100)).status, 201);
  await mac(c, { cid: 'r2', kind: 'rec.pause' }, T + 3000);
  assert.strictEqual((await noteOf(c, a, 'n3', 'paused', T + 4000)).status, 201, 'a paused take counts as open');
  // the host goes quiet: lost closes it
  await c.cohost.sweep(T + 3000 + 21000);
  await new Promise((r) => setImmediate(r));
  const lost = await asked(c, 'Lost?', T + 25000);
  assert.deepStrictEqual([lost.status, lost.body.phase], [409, 'lost']);
  await ping(c, T + 26000);
  await mac(c, { cid: 'r3', kind: 'rec.stop', take_no: 1 }, T + 26100);
  const between = await asked(c, 'Between?', T + 27000);
  assert.deepStrictEqual([between.status, between.body.phase], [409, 'between']);
  // stamps: the question keeps its take number and time (ms)
  const q = events(c, 'question')[0];
  assert.deepStrictEqual([q.take_no, q.take_ms], [1, 2000]);
});

test('LT13: every rec.start opens an auto section (Part N); a rec.stop closes the open one; a section never spans takes', async () => {
  T = 100000;
  const c = await setup();
  await mac(c, { cid: 'r1', kind: 'rec.start' }, T);
  await mac(c, { cid: 'r2', kind: 'rec.stop' }, T + 30000);
  await mac(c, { cid: 'r3', kind: 'rec.start' }, T + 60000);
  await mac(c, { cid: 'r4', kind: 'rec.stop' }, T + 80000);
  const all = c.store.events;
  const resolved = SR.resolveSections(all, all.filter((e) => e.kind.startsWith('rec.')), null);
  assert.deepStrictEqual(resolved.map((s) => [s.name, s.takeNo, s.startMs, s.endMs]), [['Part 1', 1, 0, 30000], ['Part 2', 2, 0, 20000]]);
  const closes = all.filter((e) => e.kind === 'section.edit');
  assert.deepStrictEqual(closes.map((e) => [e.take_no, e.end_ms]), [[1, 30000], [2, 20000]]);
  // a retry of the same rec.start adds nothing; the Mac's own opening of take 3 renames the server's
  await mac(c, { cid: 'r5', kind: 'rec.start' }, T + 90000);
  await mac(c, { cid: 'm1', kind: 'section.start', take_ms: 120, take_no: 3, data: { name: 'Asha', source: 'auto' } }, T + 90200);
  const now = c.store.events;
  const r2 = SR.resolveSections(now, now.filter((e) => e.kind.startsWith('rec.')), null).filter((s) => s.takeNo === 3);
  assert.deepStrictEqual(r2.map((s) => [s.name, s.startMs]), [['Asha', 0]], 'one section for take 3, named by the Mac');
});

test('SC26: with live truth on, a queued section replaces the take\'s auto opening and is closed at rec.stop like any other', async () => {
  T = 100000;
  const c = await setup();
  const a = await joined(c, 'Ana');
  await c.call('POST', `/${c.code}/section`, { query: a.q, body: { cid: 'q1', name: 'First' }, now: T });
  await c.call('POST', `/${c.code}/section`, { query: a.q, body: { cid: 'q2', name: 'Second' }, now: T + 100 });
  await mac(c, { cid: 'r1', kind: 'rec.start' }, T + 1000);
  await mac(c, { cid: 'r2', kind: 'rec.stop' }, T + 31000);
  const all = c.store.events;
  const resolved = SR.resolveSections(all, all.filter((e) => e.kind.startsWith('rec.')), null);
  assert.deepStrictEqual(resolved.map((s) => [s.name, s.takeNo, s.startMs, s.endMs, s.source]), [['Second', 1, 0, 30000, 'manual']], 'the newest queue; no "Part 1"');
  assert.strictEqual(all.filter((e) => e.kind === 'section.start').length, 1);
});

test('LT3: a rec.* retry (same cid) is the first answer with its take number', async () => {
  const c = await setup();
  const a = await mac(c, { cid: 'r1', kind: 'rec.start' }, T);
  const b = await mac(c, { cid: 'r1', kind: 'rec.start' }, T + 10);
  assert.deepStrictEqual([a.body.takeNo, b.status, b.body.duplicate, b.body.takeNo], [1, 200, true, 1]);
  assert.strictEqual(events(c, 'rec.start').length, 1);
});

test('LT8: the stage answers the room state, pushes changes on presenter streams, and forgets nothing about an ended room', async () => {
  T = 100000;
  const c = await setup();
  const sh = await c.stage.handle({ method: 'POST', path: '/api/stage/session', headers: c.host, body: { code: c.code }, store: c.store, now: T, ip: '1.1.1.1' });
  assert.strictEqual(sh.status, 200);
  const state = (code) => c.stage.handle({ method: 'GET', path: `/api/stage/${code}/state`, headers: {}, query: {}, store: c.store, now: T, ip: '3.3.3.3' });
  assert.strictEqual((await state(c.code)).body.recording, 'off');
  await mac(c, { cid: 'r1', kind: 'rec.start' }, T);
  assert.strictEqual((await state(c.code)).body.recording, 'on');
  assert.strictEqual((await state('999999')).status, 404);
  const mode = (code) => c.stage.handle({ method: 'GET', path: `/api/stage/${code}/mode`, headers: {}, query: {}, store: c.store, now: T, ip: '3.3.3.3' });
  assert.strictEqual((await mode(c.code)).status, 200);
  c.cohost.closeRoom(c.code, T + 5, 'closed', { endedBy: 'Sam' });
  c.stage.closeRoom(c.code, T + 5, 'closed');
  assert.strictEqual((await mode(c.code)).status, 404, 'a gone room: the stale-code check answers 404');
  const ended = await state(c.code);
  assert.deepStrictEqual([ended.status, ended.body.ended, ended.body.endedBy], [200, true, 'Sam']);
});

test('LT10: audience reactions only while a take runs; the bucket carries the take number and never spans two takes', async () => {
  T = 100000;
  const c = await setup();
  const reactions = makeReactions({ clock: () => T, setTimer: noTimers, clearTimer: () => {} });
  reactions.attach({ takeFor: c.cohost.takeFor, gate: c.cohost.gateFor });
  const session = c.store.sessions[c.audience];
  const tap = (now) => reactions.react({ session, body: { device: 'dev1234567', emoji: '👏' }, store: null, now });
  const closed = await tap(T);
  assert.deepStrictEqual([closed.status, closed.body.error, closed.body.phase], [409, 'not_recording', 'before']);
  await mac(c, { cid: 'r1', kind: 'rec.start' }, T);
  assert.strictEqual((await tap(T + 1000)).status, 200);
  await mac(c, { cid: 'r2', kind: 'rec.stop' }, T + 2000);
  assert.strictEqual((await tap(T + 3000)).status, 409);
  await mac(c, { cid: 'r3', kind: 'rec.start' }, T + 4000);
  assert.strictEqual((await tap(T + 5000)).status, 200);
  reactions.flush(c.audience);
  const done = await reactions.closedAfter(null, c.audience, 0);
  assert.deepStrictEqual(done.buckets.map((b) => [b.take_no, Object.keys(b.counts).length]), [[1, 1], [2, 1]]);
});
