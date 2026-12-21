'use strict';
// Sections on the crew side (docs/specs/sections.md SC2, SC7, SC8, SC20): POST /section for the host and operators, the Mac's section.* events,
// held sections, and the live record frames.
const test = require('node:test');
const assert = require('node:assert');
const { EventEmitter } = require('node:events');
const crypto = require('node:crypto');
const { handle } = require('../appsail/core');
const { makeCohost } = require('../appsail/cohost');
const SR = require('../appsail/section-rules');

// A fake Data Store: sessions as in cohost.test.js, plus the session ledger methods (rows kept in an array, every version, ROWID = the cursor).
// `rows` is the old view of the same data ({code, item: {record, cid, cidBy}}) so the K2 to K4 assertions below read as they did.
const LR = require('../appsail/ledger-rules');
// Real-size ROWIDs (Development gives about 5.3e16, past 2^53): the cursor is a decimal string, and S(n) is the n-th row's.
const BASE = 53069000530566406n;
const S = (n) => String(BASE + BigInt(n));
function fakeStore() {
  let rowid = 0;
  const s = { sessions: {}, events: [], states: [], deleted: [], failInsert: false, inserts: 0, missing: false };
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

let T = 5000;   // the test clock the server reads for the Mac's last-seen
async function setup(store = fakeStore(), { reuse = null } = {}) {
  let code, hostKey;
  if (reuse) ({ code, hostKey } = reuse);
  else {
    const created = await handle({ method: 'POST', path: '/api/questions/session', body: { title: 't', teamCode: true }, store, now: 1000, randomBytes: rnd });
    ({ teamCode: code, hostKey } = created.body);
  }
  const cohost = makeCohost({ legacyKnock: true, randomBytes: crypto.randomBytes, setInterval: noTimers, startSeq: 0, clock: () => T });
  let clock = 2000;
  const call = (method, path, o = {}) => cohost.handle({
    method, path: '/api/cohost' + path, headers: o.headers || {}, query: o.query || {}, body: o.body, raw: o.raw || null,
    store, now: o.now || (clock += 10), ip: o.ip || '1.1.1.1', limits: null,
  });
  const host = { 'x-host-key': hostKey };
  await call('POST', `/${code}/open`, { headers: host, body: {} });
  const ctx = { store, cohost, call, code, hostKey, host };
  return ctx;
}
async function joined(ctx, name, role = 'operator') {
  const j = await ctx.call('POST', '/join', { body: { code: ctx.code, name } });
  const admit = await ctx.call('POST', `/${ctx.code}/admit`, { headers: ctx.host, body: { id: j.body.knockId, allow: true, role } });
  return { q: { t: j.body.cohostToken }, id: j.body.knockId, name, admit };
}
const note = (ctx, who, cid, text, o = {}) => ctx.call('POST', `/${ctx.code}/note`, { query: who ? who.q : {}, headers: who ? {} : ctx.host, body: { cid, text }, now: o.now });
const change = (ctx, who, id, body) => ctx.call('POST', `/${ctx.code}/note/${id}`, { query: who ? who.q : {}, headers: who ? {} : ctx.host, body });
const message = (ctx, who, cid, to, text) => ctx.call('POST', `/${ctx.code}/message`, { query: who ? who.q : {}, headers: who ? {} : ctx.host, body: { cid, to, text } });
const records = (ctx, who, after = '0') => ctx.call('GET', `/${ctx.code}/records`, { query: who ? { ...who.q, after: String(after) } : { after: String(after) }, headers: who ? {} : ctx.host });
async function crewStream(ctx, who, extra = {}, o = {}) {
  const res = fakeRes();
  const r = await ctx.call('GET', `/${ctx.code}/stream`, { query: { ...who.q, ...extra }, now: o.now });
  assert.ok(ctx.cohost.subscribe(res, r.stream, { ip: '1.1.1.1', now: o.now || T }));
  return res;
}
async function hostStream(ctx, extra = {}, o = {}) {
  const res = fakeRes();
  const r = await ctx.call('GET', `/${ctx.code}/host/stream`, { headers: ctx.host, query: extra, now: o.now });
  assert.ok(ctx.cohost.subscribe(res, r.stream, { now: o.now || T }));
  return res;
}
// The host stream gets a nudge per record (a `host` frame of type "record", no SSE id, so the Mac's action seq never moves); the Mac then GETs records.
const hostNudges = (res) => [...res.text().matchAll(/event: host\ndata: (.*)\n\n/g)].map((m) => JSON.parse(m[1])).filter((d) => d.type === 'record').map((d) => d.data);
const recordFrames = (res) => [...res.text().matchAll(/id: (\d+)\nevent: record\ndata: (.*)\n\n/g)].map((m) => ({ id: m[1], record: JSON.parse(m[2]).record }));
const macFrames = (res) => [...res.text().matchAll(/event: mac\ndata: (.*)\n\n/g)].map((m) => JSON.parse(m[1]));


const section = (ctx, who, body, o = {}) => ctx.call('POST', `/${ctx.code}/section`, { query: who ? who.q : {}, headers: who ? {} : ctx.host, body, now: o.now });
const macEvent = (ctx, body, o = {}) => ctx.call('POST', `/${ctx.code}/event`, { headers: ctx.host, body, now: o.now });
const stored = (ctx) => ctx.store.events.map((e) => ({ ...e }));
const resolved = (ctx, len = null) => { const ev = stored(ctx); return SR.resolveSections(ev, ev.filter((e) => e.kind.startsWith('rec.')), len); };

test('SC7: an operator or the host starts a section while recording; it is stamped from the recording clock', async () => {
  const c = await setup();
  const op = await joined(c, 'Ana');
  assert.strictEqual((await macEvent(c, { cid: 'r1', kind: 'rec.start', take_no: 1 }, { now: 10000 })).status, 201);
  const a = await section(c, op, { cid: 's1', name: 'Asha  talk', slot: 2 }, { now: 15000 });
  assert.strictEqual(a.status, 201);
  assert.strictEqual(a.body.held, undefined);
  assert.strictEqual(a.body.section.kind, 'section');
  assert.strictEqual(a.body.section.name, 'Asha talk');
  assert.strictEqual(a.body.section.startMs, 5000);
  assert.strictEqual(a.body.section.takeNo, 1);
  assert.strictEqual(a.body.section.slot, 2);
  assert.strictEqual(a.body.section.source, 'manual');
  assert.deepStrictEqual(a.body.section.by, { id: op.id, name: 'Ana', role: 'operator' });
  assert.match(a.body.section.id, /^s[0-9a-f]{8}$/);
  const h = await section(c, null, { cid: 'h1' }, { now: 25000 });
  assert.strictEqual(h.status, 201);
  assert.strictEqual(h.body.section.name, 'Section 2', 'the default name counts the sections');
  assert.strictEqual(h.body.section.startMs, 15000);
  await macEvent(c, { cid: 'r2', kind: 'rec.stop' }, { now: 40000 });
  assert.deepStrictEqual(resolved(c).map((s) => [s.name, s.startMs, s.endMs]), [['Asha talk', 5000, 15000], ['Section 2', 15000, 30000]]);
});

test('SC7: a moderator cannot, nobody unknown can, a bad body is refused, a retry is the same section', async () => {
  const c = await setup();
  const mod = await joined(c, 'Mo', 'moderator');
  const op = await joined(c, 'Ana');
  await macEvent(c, { cid: 'r1', kind: 'rec.start', take_no: 1 }, { now: 10000 });
  const no = await section(c, mod, { cid: 's1' }, { now: 11000 });
  assert.strictEqual(no.status, 403);
  assert.strictEqual((await section(c, { q: { t: 'nope' } }, { cid: 's1' })).status, 403);
  assert.strictEqual((await section(c, op, { name: 'x' }, { now: 12000 })).status, 400, 'no cid');
  assert.strictEqual((await section(c, op, { cid: 's2', slot: 9 }, { now: 12001 })).status, 400);
  assert.strictEqual((await c.call('GET', `/${c.code}/section`, { query: op.q })).status, 404);
  const one = await section(c, op, { cid: 's3', name: 'Once' }, { now: 13000 });
  const two = await section(c, op, { cid: 's3', name: 'Once' }, { now: 14000 });
  assert.strictEqual(two.status, 200);
  assert.strictEqual(two.body.duplicate, true);
  assert.strictEqual(two.body.section.id, one.body.section.id);
  assert.strictEqual(stored(c).filter((e) => e.kind === 'section.start').length, 1);
});

test('SC26: a section started while nothing records is queued (held), not refused; the crew and the Mac see the same record', async () => {
  const c = await setup();
  const op = await joined(c, 'Ana');
  const r = await section(c, op, { cid: 's1', name: 'Warm up' }, { now: 5000 });
  assert.strictEqual(r.status, 201);
  assert.strictEqual(r.body.held, true);
  assert.strictEqual(r.body.section.held, true);
  assert.strictEqual(r.body.section.name, 'Warm up');
  assert.strictEqual(r.body.section.startMs, null);
  assert.strictEqual(r.body.section.source, 'manual');
  assert.deepStrictEqual(resolved(c), [], 'no time yet: not a resolved section');
  assert.strictEqual(SR.pendingQueued(stored(c)).eid, r.body.section.id);
  // the Mac asks the same way (its own button before recording) and replaces the web's queue
  const m = await macEvent(c, { cid: 'm1', kind: 'section.start', data: { name: 'From the Mac', source: 'manual' } }, { now: 6000 });
  assert.strictEqual(m.status, 201);
  assert.strictEqual(m.body.event.id, r.body.section.id, 'the same section, a newer version');
  assert.strictEqual(m.body.event.ver, 2);
  assert.strictEqual(m.body.event.held, true);
  assert.strictEqual(SR.pendingQueued(stored(c)).data.name, 'From the Mac');
  assert.strictEqual(stored(c).filter((e) => e.kind.startsWith('section') && e.ver === 1).length, 1, 'one queue, never two');
});

test('SC26: a queue made by retry is not made twice, and an automatic section is still refused with nothing recording', async () => {
  const c = await setup();
  const op = await joined(c, 'Ana');
  await section(c, op, { cid: 's1', name: 'Once' }, { now: 5000 });
  const again = await section(c, op, { cid: 's1', name: 'Once' }, { now: 5100 });
  assert.strictEqual(again.status, 200);
  assert.strictEqual(again.body.duplicate, true);
  const auto = await macEvent(c, { cid: 'a1', kind: 'section.start', data: { name: 'Asha', source: 'auto' } }, { now: 5200 });
  assert.strictEqual(auto.status, 409);
  assert.strictEqual(auto.body.error, 'not_recording');
});

test('SC26: the queued section becomes the first section of the take the moment recording starts (take_ms 0), and the opening is not doubled', async () => {
  const c = await setup();
  const op = await joined(c, 'Ana');
  const q = await section(c, op, { cid: 's1', name: 'Welcome', slot: 2 }, { now: 5000 });
  assert.strictEqual((await macEvent(c, { cid: 'r1', kind: 'rec.start', take_no: 1 }, { now: 10000 })).status, 201);
  const ev = stored(c).filter((e) => e.eid === q.body.section.id).sort((x, y) => x.ver - y.ver);
  assert.strictEqual(ev.length, 2);
  assert.strictEqual(ev[1].take_ms, 0);
  assert.strictEqual(ev[1].take_no, 1);
  assert.strictEqual(ev[1].data.held, false);
  assert.strictEqual(ev[1].data.name, 'Welcome');
  assert.strictEqual(SR.pendingQueued(stored(c)), null, 'the queue is empty again');
  // the Mac's own opening of the take (auto, at 0) loses to the person's section
  await macEvent(c, { cid: 'm1', kind: 'section.start', take_ms: 0, take_no: 1, data: { name: 'Part 1', source: 'auto' } }, { now: 10100 });
  const r = resolved(c, 60000);
  assert.deepStrictEqual(r.map((x) => [x.name, x.takeNo, x.startMs, x.source]), [['Welcome', 1, 0, 'manual']]);
});

test('SC26: between takes a queue opens the next take; with no take after it, it never becomes a section (the session ended unrecorded)', async () => {
  const c = await setup();
  const op = await joined(c, 'Ana');
  await macEvent(c, { cid: 'r1', kind: 'rec.start', take_no: 1 }, { now: 10000 });
  await macEvent(c, { cid: 'r2', kind: 'rec.stop', take_no: 1, take_ms: 20000 }, { now: 30000 });
  const q = await section(c, op, { cid: 's1', name: 'Q and A' }, { now: 31000 });
  assert.strictEqual(q.body.held, true);
  assert.deepStrictEqual(resolved(c, 20000).map((x) => x.name), [], 'unrecorded: nothing');
  await macEvent(c, { cid: 'r3', kind: 'rec.start', take_no: 2 }, { now: 40000 });
  assert.deepStrictEqual(resolved(c, 20000).map((x) => [x.name, x.takeNo, x.startMs]), [['Q and A', 2, 0]]);
});

test('SC2: the Mac sends section.start, edit and assign; fields left out keep their value; a bad one is refused', async () => {
  const c = await setup();
  await macEvent(c, { cid: 'r1', kind: 'rec.start', take_no: 1 }, { now: 10000 });
  const s = await macEvent(c, { cid: 'm1', kind: 'section.start', take_ms: 0, take_no: 1, data: { name: 'Opening', source: 'auto' } }, { now: 10100 });
  assert.strictEqual(s.status, 201);
  const id = s.body.event.id;
  assert.strictEqual(s.body.event.source, 'auto');
  assert.deepStrictEqual(s.body.event.by, { id: 'mac', name: 'Host', role: 'host' });
  assert.strictEqual((await macEvent(c, { cid: 'm1', kind: 'section.start', take_ms: 0, take_no: 1, data: { name: 'Opening' } }, { now: 10200 })).body.duplicate, true);
  const ren = await macEvent(c, { cid: 'm2', kind: 'section.edit', eid: id, data: { name: 'Welcome' } }, { now: 12000 });
  assert.strictEqual(ren.status, 201);
  assert.strictEqual(ren.body.event.ver, 2);
  assert.strictEqual(ren.body.event.name, 'Welcome');
  assert.strictEqual(ren.body.event.source, 'auto');
  assert.strictEqual(ren.body.event.startMs, 0);
  assert.strictEqual(ren.body.event.takeNo, 1);
  const as = await macEvent(c, { cid: 'm3', kind: 'section.assign', eid: id, data: { assignee: { email: 'Asha@x.org', name: 'Asha' } } }, { now: 13000 });
  assert.deepStrictEqual(as.body.event.assignee, { email: 'asha@x.org', name: 'Asha' });
  assert.strictEqual(as.body.event.name, 'Welcome');
  const mv = await macEvent(c, { cid: 'm4', kind: 'section.edit', eid: id, take_ms: 2000, end_ms: 9000 }, { now: 14000 });
  assert.strictEqual(mv.body.event.startMs, 2000); assert.strictEqual(mv.body.event.endMs, 9000); assert.strictEqual(mv.body.event.assignee.email, 'asha@x.org');
  const clr = await macEvent(c, { cid: 'm5', kind: 'section.edit', eid: id, end_ms: null }, { now: 15000 });
  assert.strictEqual(clr.body.event.endMs, null);
  assert.strictEqual((await macEvent(c, { cid: 'm6', kind: 'section.edit', eid: 's00000000', data: { name: 'x' } })).status, 404);
  assert.strictEqual((await macEvent(c, { cid: 'm7', kind: 'section.edit', data: { name: 'x' } })).status, 400);
  assert.strictEqual((await macEvent(c, { cid: 'm8', kind: 'section.start', data: { slot: 7 } })).status, 400);
  assert.strictEqual((await c.call('POST', `/${c.code}/event`, { headers: {}, body: { cid: 'm9', kind: 'section.start' } })).status, 403, 'the host key only');
  const gone = await macEvent(c, { cid: 'm10', kind: 'section.edit', eid: id, deleted: true }, { now: 16000 });
  assert.strictEqual(gone.body.event.deleted, true);
  assert.strictEqual((await macEvent(c, { cid: 'm11', kind: 'section.edit', eid: id, data: { name: 'back' } })).status, 404, 'a removed section stays removed');
  assert.deepStrictEqual(resolved(c), []);
});

test('SC20: crew pages get a section record frame, the host gets a nudge, and GET records carries sections', async () => {
  const c = await setup();
  const op = await joined(c, 'Ana'); const mod = await joined(c, 'Mo', 'moderator');
  const opS = await crewStream(c, op); const modS = await crewStream(c, mod); const hostS = await hostStream(c);
  await macEvent(c, { cid: 'r1', kind: 'rec.start', take_no: 1 }, { now: 10000 });
  await section(c, op, { cid: 's1', name: 'Live one' }, { now: 11000 });
  for (const res of [opS, modS]) {
    const f = recordFrames(res).filter((x) => x.record.kind === 'section');
    assert.strictEqual(f.length, 1);
    assert.strictEqual(f[0].record.name, 'Live one');
  }
  assert.ok(hostNudges(hostS).some((n) => n.kind === 'section'));
  const rec = (await records(c, mod)).body.records.filter((r) => r.kind === 'section');
  assert.strictEqual(rec.length, 1);
  assert.strictEqual(rec[0].startMs, 1000);
});

test('sections are capped at 100 a session', async () => {
  const c = await setup();
  await macEvent(c, { cid: 'r1', kind: 'rec.start', take_no: 1 }, { now: 10000 });
  let last;
  for (let i = 0; i < 101; i++) last = await macEvent(c, { cid: 'x' + i, kind: 'section.start', take_ms: i, take_no: 1, data: { name: 'S' + i } }, { now: 10100 + i });
  assert.strictEqual(last.status, 413);
  assert.strictEqual(stored(c).filter((e) => e.kind === 'section.start').length, 100);
});

test('appendSectionEvent (the library): writes any saved session by key, and refuses what is not a section event', async () => {
  const c = await setup();
  const ev = SR.newEvent({ eid: 's0000000a', kind: 'section.start', cid: 'k', by: { id: 'u1', name: 'Ada', role: 'owner' }, at: 5, take_ms: 0, take_no: 1, data: { name: 'Edited later', source: 'manual' } });
  const done = await c.cohost.appendSectionEvent({ key: 'xabc', store: c.store, ev });
  assert.strictEqual(done.event.seq.length > 0, true);
  assert.strictEqual(c.store.events.filter((e) => e.key === 'xabc').length, 1);
  assert.strictEqual((await c.cohost.appendSectionEvent({ key: 'xabc', store: c.store, ev })).duplicate, true);
  await assert.rejects(() => c.cohost.appendSectionEvent({ key: 'xabc', store: c.store, ev: { ...ev, kind: 'note' } }));
  await assert.rejects(() => c.cohost.appendSectionEvent({ key: 'bad key', store: c.store, ev }));
});
