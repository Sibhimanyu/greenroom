'use strict';
// Live safety (2026-12-22, LS1 to LS10): each with its failure injected. The Mac half of LS1, LS2, LS4, LS6 and LS7 is in Tests/*.swift.
const test = require('node:test');
const assert = require('node:assert');
const crypto = require('node:crypto');
const { handle } = require('../appsail/core');
const { makeCohost } = require('../appsail/cohost');
const { makeLiveCache, makeMemoryCache } = require('../appsail/live-cache');
const { makeFakeSegment } = require('./fake-cache');
const Present = require('../../short-link/site/present/rules.js');
const Console = require('../../short-link/site/cohost/rules.js');

// A Data Store with the session row, the ledger rows (every version) and the questions.
function fakeStore() {
  let rowid = 0;
  const s = { sessions: {}, qs: [], events: [], down: false };
  return Object.assign(s, {
    async getSession(c) { return s.sessions[c] || null; },
    async getSessionByTeamCode(c) { return Object.values(s.sessions).find((x) => x.team_code === c) || null; },
    async createSession(x) { s.sessions[x.code] = { ...x, id: String(7000000 + Object.keys(s.sessions).length) }; },
    async insertSessionEvent(key, ev) { if (s.down) throw new Error('store down'); const seq = String(++rowid); s.events.push({ ...JSON.parse(JSON.stringify(ev)), seq, key }); return { seq }; },
    async listSessionEvents(key) { if (s.down) throw new Error('store down'); return s.events.filter((e) => e.key === key).map((e) => JSON.parse(JSON.stringify(e))); },
    async listQuestions() { return s.qs.map((q, i) => ({ ...q, id: String(i + 1) })); },
    async countRecentQuestions() { return 0; },
    async insertQuestion(q) { s.qs.push(q); return String(s.qs.length); },
    async upsertSessionState() { return true; },
    async listSessionState() { return []; },
  });
}
const noTimers = () => ({ unref() {} });
let n = 0;
const rnd = (len) => Buffer.alloc(len, 0).map((_, i) => (++n * 31 + i * 7) % 251);
let T = 100000;
const make = (extra = {}) => makeCohost({ legacyKnock: true, liveTruth: true, randomBytes: crypto.randomBytes, setInterval: noTimers, startSeq: 0, clock: () => T, ...extra });

async function setup(extra = {}) {
  T = 100000;
  const store = fakeStore();
  const created = await handle({ method: 'POST', path: '/api/questions/session', body: { title: 't', teamCode: true }, store, now: 1000, randomBytes: rnd });
  const { teamCode: code, hostKey, code: audience } = created.body;
  store.sessions[audience].is_open = true;
  const cohost = make(extra);
  const host = { 'x-host-key': hostKey };
  const call = (method, path, o = {}) => cohost.handle({ method, path: '/api/cohost' + path, headers: o.headers || {}, query: o.query || {}, body: o.body, store, now: o.now ?? T, ip: '1.1.1.1', limits: null });
  await call('POST', `/${code}/open`, { headers: host, body: {} });
  const mac = (body, now) => call('POST', `/${code}/event`, { headers: host, body, now });
  const ping = (body, now) => call('POST', `/${code}/ping`, { headers: host, body, now });
  const asked = (text, now, device = 'dev1234567', via = cohost) => handle({ method: 'POST', path: `/api/questions/session/${audience}/question`, body: { text, deviceId: device }, store, now, gate: via.questionGate, randomBytes: rnd });
  return { store, cohost, call, code, audience, host, mac, ping, asked };
}
const rows = (c, kind) => c.store.events.filter((e) => e.kind === kind);
const state = (c) => c.cohost.roomStateFor(c.code);
// The Mac records, goes quiet and the service closes the take for it.
async function gap(c) {
  await c.mac({ cid: 'r1', kind: 'rec.start' }, T);
  await c.ping(undefined, T + 1000);
  T += 30000;
  await c.cohost.sweep(T);
  await new Promise((r) => setImmediate(r));
  assert.strictEqual(state(c).recording, 'off');
}

test('LS1: a section the service had already made keeps the Mac\u2019s eid, so its rename lands', async () => {
  const c = await setup();
  await c.mac({ cid: 'r1', kind: 'rec.start' }, T);
  const opened = await c.mac({ cid: 's1', kind: 'section.start', eid: 's0000abcd', take_ms: 0, take_no: 1, data: { name: 'Welcome', source: 'auto' } }, T + 100);
  assert.notStrictEqual(opened.body.event.id, 's0000abcd', 'the Mac is told the eid to use');
  const renamed = await c.mac({ cid: 's2', kind: 'section.edit', eid: 's0000abcd', data: { name: 'Intro' } }, T + 200);
  assert.strictEqual(renamed.status, 201);
  assert.strictEqual(renamed.body.event.id, opened.body.event.id);
});

test('LS3: the Mac still recording after a gap opens the take and its section again', async () => {
  const c = await setup();
  await gap(c);
  const back = await c.ping({ recording: 'on', takeNo: 1 }, T);
  assert.deepStrictEqual([back.body.recording, back.body.takeNo], ['on', 1]);
  assert.strictEqual(rows(c, 'rec.void').length, 1);
  assert.strictEqual(rows(c, 'section.edit').pop().end_ms, null);
  assert.strictEqual((await c.asked('Still there?', T + 10)).status, 201);
  await c.ping({ recording: 'on', takeNo: 1 }, T + 5000);
  assert.strictEqual(rows(c, 'rec.void').length, 1, 'once');
});

test('LS3: an old Mac\u2019s ping, another take number or a real stop reopens nothing', async () => {
  const c = await setup();
  await gap(c);
  for (const body of [{}, undefined, { recording: 'off' }, { recording: 'on', takeNo: 2 }]) await c.ping(body, T);
  assert.strictEqual(state(c).recording, 'off');
  const d = await setup();
  await d.mac({ cid: 'r1', kind: 'rec.start' }, T);
  await d.mac({ cid: 'r2', kind: 'rec.stop', take_no: 1 }, T + 2000);
  await d.ping({ recording: 'on', takeNo: 1 }, T + 3000);
  assert.strictEqual(state(d).recording, 'off');
  assert.strictEqual(rows(d, 'rec.void').length, 0);
});

test('LS4: the same id again (`again`) repeats the answer and queues nothing new', async () => {
  const c = await setup();
  await c.mac({ cid: 'r1', kind: 'rec.start' }, T);
  const j = await c.call('POST', '/join', { body: { code: c.code, name: 'Ana' } });
  await c.call('POST', `/${c.code}/admit`, { headers: c.host, body: { id: j.body.knockId, allow: true, role: 'operator' } });
  const q = { t: j.body.cohostToken };
  const act = (extra = {}) => c.call('POST', `/${c.code}/action`, { query: q, body: { id: 'a1', rev: 1, type: 'clip', minutes: 2, ...extra } });
  const poll = async () => (await c.call('GET', `/${c.code}/poll`, { query: { ...q, ack: '0' } })).body.acks;
  const queued = async () => (await c.call('GET', `/${c.code}/host/actions`, { headers: c.host, query: { after: '0' } })).body.events.filter((e) => e.type === 'action').length;
  await act();
  await c.call('POST', `/${c.code}/ack`, { headers: c.host, body: { id: 'a1', ok: true, message: 'Clipped.' } });
  const before = (await poll()).length;
  const again = await act({ again: true });   // the page never saw the ack
  assert.strictEqual(again.body.duplicate, true);
  assert.deepStrictEqual((await poll()).slice(before).map((a) => [a.id, a.message]), [['a1', 'Clipped.']]);
  assert.strictEqual(await queued(), 1, 'the Mac is not asked again when the answer is kept');
});

test('LS4: the console retries a press that must happen once with the same id', () => {
  const memory = new Map();
  const sig = Console.onceSig('clip', { minutes: 2 });
  assert.ok(sig);
  const first = Console.pressId(memory, sig, 'id1', 1000);
  Console.unanswered(memory, sig, first.id, 1000);
  assert.deepStrictEqual(Console.pressId(memory, sig, 'id2', 2000), { id: 'id1', again: true });
  Console.answered(memory, 'id1');
  assert.deepStrictEqual(Console.pressId(memory, sig, 'id3', 3000), { id: 'id3', again: false });
});

test('LS5: the same question from one device within two minutes adds nothing, also after a restart', async () => {
  const c = await setup();
  await c.mac({ cid: 'r1', kind: 'rec.start' }, T);
  const one = await c.asked('Why is the sky blue?', T + 10);
  const two = await c.asked('  Why is the sky   blue? ', T + 5000, 'dev1234567', make());
  assert.deepStrictEqual([two.status, two.body.id], [201, one.body.id]);
  assert.strictEqual(c.store.qs.length, 1);
  await c.asked('Why is the sky blue?', T + 6000, 'other123456');
  await c.asked('Why is the sky blue?', T + 130000);
  assert.strictEqual(c.store.qs.length, 3);
});

test('LS8: a room rebuilt from the shared cache reads its ledger before it says anything about recording', async () => {
  const liveCache = makeMemoryCache({ clock: () => T, log: () => {} });
  const c = await setup({ liveCache });
  await c.mac({ cid: 'r1', kind: 'rec.start' }, T);
  const restarted = make({ liveCache });
  await restarted.warm(c.audience, c.store, T);
  assert.strictEqual(restarted.roomStateFor(c.audience).recording, 'on');
  const blind = make({ liveCache });
  c.store.down = true;
  await blind.warm(c.audience, c.store, T);
  assert.strictEqual(blind.roomStateFor(c.audience), null, 'unknown, not "off"');
});

test('LS9: a cache that does not answer is "try again", not "no such room"', async () => {
  const seg = makeFakeSegment({ clock: () => T });
  const liveCache = makeLiveCache({ segment: 's', clock: () => T, timeoutMs: 20, sdkFor: () => ({ cache: () => ({ segment: () => seg }) }), log: () => {} });
  const c = await setup({ liveCache });
  const other = make({ liveCache: makeLiveCache({ segment: 's', clock: () => T, timeoutMs: 20, sdkFor: () => ({ cache: () => ({ segment: () => seg }) }), log: () => {} }) });
  seg.hang = true;
  const res = await other.handle({ method: 'POST', path: `/api/cohost/${c.code}/ping`, headers: c.host, query: {}, body: {}, store: c.store, now: T, ip: '1.1.1.1', limits: null });
  assert.strictEqual(res.status, 503);
});

test('LS9: the presenter page gives up only after three 404s over three seconds', () => {
  let s = null;
  s = Present.goneStep(s, 404, 0); s = Present.goneStep(s, 404, 100); s = Present.goneStep(s, 404, 200);
  assert.strictEqual(s.gone, false, 'three in a fifth of a second');
  s = Present.goneStep(s, 503, 1000); s = Present.goneStep(s, 0, 2000);
  assert.strictEqual(Present.goneStep(s, 404, 3100).gone, true);
  assert.strictEqual(Present.goneStep(s, 200, 3100), null, 'an answer starts again');
});

test('LS10: a ledger that was never read and cannot be is "try again", not "not recording"', async () => {
  const c = await setup();
  await c.mac({ cid: 'r1', kind: 'rec.start' }, T);
  c.store.down = true;
  const res = await c.asked('Hello?', T + 10, 'dev1234567', make());
  assert.deepStrictEqual([res.status, res.body.error], [503, 'Try again in a moment.']);
});
