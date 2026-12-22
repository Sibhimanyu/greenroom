'use strict';
// Crew records, roles and "is the Mac there" (docs/specs/crew-catalyst-sync.md K2 to K5, stage-cohost.md C10). Built locally, not deployed.
const test = require('node:test');
const assert = require('node:assert');
const Module = require('node:module');
const { EventEmitter } = require('node:events');
const crypto = require('node:crypto');
const { handle } = require('../appsail/core');
const { makeCohost } = require('../appsail/cohost');
const C = require('../appsail/cohost-rules');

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

test('seq only grows, one counter per session; edit, delete and restore are new versions of the same id', async () => {
  const c = await setup();
  const a = await joined(c, 'Ana'); const b = await joined(c, 'Ben', 'moderator');
  const n1 = await note(c, a, 'c1', 'first');
  assert.strictEqual(n1.status, 201);
  assert.strictEqual(n1.body.record.seq, S(1));
  assert.deepStrictEqual(n1.body.record.by, { id: a.id, name: 'Ana', role: 'operator' });
  assert.strictEqual(n1.body.record.deleted, false);
  assert.strictEqual(n1.body.record.editedAt, null);
  const m1 = await message(c, b, 'c2', a.id, 'hi');
  assert.strictEqual(m1.body.record.seq, S(2));
  assert.strictEqual((await note(c, b, 'c3', 'second')).body.record.seq, S(3));
  const id = n1.body.record.id;
  const ed = await change(c, a, id, { cid: 'e1', text: 'first, fixed' });
  assert.strictEqual(ed.status, 200);
  assert.strictEqual(ed.body.record.seq, S(4));
  assert.strictEqual(ed.body.record.id, id);
  assert.strictEqual(ed.body.record.text, 'first, fixed');
  assert.ok(ed.body.record.editedAt > 0);
  assert.strictEqual(ed.body.record.at, n1.body.record.at);
  const del = await change(c, a, id, { cid: 'e2', deleted: true });
  assert.strictEqual(del.body.record.deleted, true);
  assert.strictEqual(del.body.record.seq, S(5));
  assert.strictEqual((await change(c, a, id, { cid: 'e3', deleted: false })).body.record.deleted, false);
  // a reader upserts by id: only the latest form of each record, in seq order
  const all = (await records(c, null)).body;
  assert.deepStrictEqual(all.records.map((r) => [r.id, r.seq]), [[m1.body.record.id, S(2)], [all.records[1].id, S(3)], [id, S(6)]]);
  assert.strictEqual(all.last, S(6));
  // newer than the cursor, PLUS the overlap (the newest rows again, because an insert that committed late sits below the cursor): readers dedupe by id and seq
  const after3 = (await records(c, null, S(3))).body;
  assert.deepStrictEqual(after3.records.filter((r) => LR.seqGt(r.seq, S(3))).map((r) => r.seq), [S(6)]);
  assert.deepStrictEqual(after3.records.map((r) => r.seq), [S(2), S(3), S(6)]);
  const after6 = (await records(c, null, S(6))).body;
  assert.strictEqual(after6.last, S(6));
  assert.deepStrictEqual(after6.records.filter((r) => LR.seqGt(r.seq, S(6))), []);
  // a +1 that a Number would collapse still moves the cursor on: the row after S(6) is found, the one before is not past it
  assert.strictEqual(String(Number(S(6))), String(Number(S(7))), 'these two collapse as Numbers');
  await note(c, a, 'c9', 'seventh');
  const after6b = (await records(c, null, S(6))).body;
  assert.deepStrictEqual(after6b.records.filter((r) => LR.seqGt(r.seq, S(6))).map((r) => r.seq), [S(7)]);
  assert.strictEqual(after6b.last, S(7));
  // every version is in the store
  assert.deepStrictEqual(c.store.rows.map((r) => r.item.record.seq).slice(0, 6), [1, 2, 3, 4, 5, 6].map(S));
});

test('every record carries the writer cid: in the POST answer, the stream echo and GET /records; an edit carries the edit cid', async () => {
  const c = await setup();
  const a = await joined(c, 'Ana'); const b = await joined(c, 'Ben', 'moderator');
  const sa = await crewStream(c, a), sb = await crewStream(c, b), sh = await hostStream(c);
  const w = await note(c, a, 'out-1', 'hello');
  assert.strictEqual(w.body.record.cid, 'out-1');
  for (const s of [sa, sb]) assert.strictEqual(recordFrames(s)[0].record.cid, 'out-1');
  assert.strictEqual(hostNudges(sh)[0].seq, w.body.record.seq);
  assert.ok(!/id: \d+\nevent: host\ndata: \{"seq":0,"type":"record"/.test(sh.text()), 'a record nudge carries no SSE id');
  const e = await change(c, null, w.body.record.id, { cid: 'host-edit', text: 'hello!' });
  assert.strictEqual(e.body.record.cid, 'host-edit');
  assert.strictEqual(recordFrames(sa)[1].record.cid, 'host-edit');
  const m = await message(c, b, 'out-2', a.id, 'psst');
  assert.strictEqual(recordFrames(sa)[2].record.cid, 'out-2');
  assert.deepStrictEqual((await records(c, a)).body.records.map((r) => r.cid), ['host-edit', 'out-2']);
  // a retry of the first write answers with its own cid even though the note moved on
  assert.strictEqual((await note(c, a, 'out-1', 'hello')).body.record.cid, 'out-1');
  // kept in the store, and back after a restart
  assert.deepStrictEqual(c.store.rows.map((r) => r.item.record.cid), ['out-1', 'host-edit', 'out-2']);
  const c2 = await setup(c.store, { reuse: c });
  assert.deepStrictEqual((await records(c2, null)).body.records.map((r) => r.cid), ['host-edit', 'out-2']);
  void m;
});

test('cid: the same cid twice returns the first record and makes no second one', async () => {
  const c = await setup();
  const a = await joined(c, 'Ana'); const b = await joined(c, 'Ben');
  const first = await note(c, a, 'dup', 'once');
  const again = await note(c, a, 'dup', 'once');
  assert.strictEqual(again.status, 200);
  assert.strictEqual(again.body.duplicate, true);
  assert.deepStrictEqual(again.body.record, first.body.record);
  assert.strictEqual(c.store.inserts, 1);
  assert.strictEqual((await records(c, null)).body.records.length, 1);
  // another person's same cid is their own write
  assert.strictEqual((await note(c, b, 'dup', 'other')).status, 201);
  // a retried edit and a retried message too
  const id = first.body.record.id;
  const e1 = await change(c, a, id, { cid: 'ed', text: 'twice' });
  const e2 = await change(c, a, id, { cid: 'ed', text: 'twice' });
  assert.strictEqual(e2.body.duplicate, true);
  assert.strictEqual(e1.body.record.seq, e2.body.record.seq);
  const m1 = await message(c, a, 'mm', b.id, 'hey');
  assert.strictEqual((await message(c, a, 'mm', b.id, 'hey')).body.record.id, m1.body.record.id);
  assert.strictEqual(c.store.inserts, 4);
});

test('permissions: the author or the host changes a note, nobody else; a gone note is 404', async () => {
  const c = await setup();
  const a = await joined(c, 'Ana'); const b = await joined(c, 'Ben', 'moderator');
  const id = (await note(c, a, 'n1', 'mine')).body.record.id;
  const no = await change(c, b, id, { cid: 'x1', text: 'hijack' });
  assert.strictEqual(no.status, 403);
  assert.strictEqual(no.body.error, 'Only the author or the host can change this note.');
  assert.strictEqual((await change(c, b, id, { cid: 'x2', deleted: true })).status, 403);
  assert.strictEqual((await change(c, null, id, { cid: 'h1', text: 'host edit' })).status, 200);
  const del = await change(c, null, id, { cid: 'h2', deleted: true });
  assert.strictEqual(del.body.record.deleted, true);
  assert.strictEqual((await change(c, a, id, { cid: 'a2', deleted: false })).body.record.deleted, false);
  assert.strictEqual((await change(c, a, 'nope', { cid: 'z', text: 'x' })).status, 404);
  // the host's own note has by.role host; a crew member cannot change it
  const h = await note(c, null, 'hn', 'from the host');
  assert.strictEqual(h.body.record.by.role, 'host');
  assert.strictEqual(h.body.record.by.id, 'host');
  assert.strictEqual((await change(c, a, h.body.record.id, { cid: 'q', text: 'no' })).status, 403);
  // no token, no key, a wrong key
  assert.strictEqual((await note(c, { q: {} }, 'n9', 'x')).status, 403);
  assert.strictEqual((await c.call('POST', `/${c.code}/note`, { headers: { 'x-host-key': 'bad' }, body: { cid: 'n9', text: 'x' } })).status, 403);
  assert.strictEqual((await c.call('GET', `/${c.code}/records`, {})).status, 403);
  // a message is not a note
  const m = await message(c, a, 'mx', b.id, 'psst');
  assert.strictEqual((await change(c, a, m.body.record.id, { cid: 'mz', text: 'edit' })).status, 404);
  // a pending knock cannot write
  const j = await c.call('POST', '/join', { body: { code: c.code, name: 'Pending' } });
  assert.strictEqual((await note(c, { q: { t: j.body.cohostToken } }, 'p1', 'let me in')).status, 403);
});

test('message privacy: a third person never sees it, not in records and not on the stream; the host sees all', async () => {
  const c = await setup();
  const a = await joined(c, 'Ana'); const b = await joined(c, 'Ben', 'moderator'); const d = await joined(c, 'Dee', 'moderator');
  const sa = await crewStream(c, a), sb = await crewStream(c, b), sd = await crewStream(c, d), sh = await hostStream(c);
  const m = await message(c, a, 'm1', b.id, 'only for Ben');
  assert.strictEqual(m.status, 201);
  assert.deepStrictEqual(m.body.record.from, { id: a.id, name: 'Ana', role: 'operator' });
  assert.strictEqual(m.body.record.to, b.id);
  await note(c, d, 'n1', 'for everyone');
  const toHost = await message(c, d, 'm2', 'host', 'for the host');
  const fromHost = await message(c, null, 'm3', a.id, 'from the host to Ana');
  assert.strictEqual(toHost.body.record.to, 'host');
  assert.strictEqual(fromHost.body.record.from.role, 'host');
  const ids = (res) => recordFrames(res).map((f) => f.record.id);
  assert.deepStrictEqual(ids(sa), [m.body.record.id, (await records(c, null)).body.records[1].id, fromHost.body.record.id]);
  assert.deepStrictEqual(ids(sb), [m.body.record.id, (await records(c, null)).body.records[1].id]);
  assert.deepStrictEqual(recordFrames(sd).map((f) => f.record.kind + f.record.id.slice(0, 1)), ['noten', 'messagem']);
  assert.ok(!sd.text().includes('only for Ben') && !sd.text().includes('from the host to Ana'));
  assert.ok(!sb.text().includes('for the host') && !sb.text().includes('from the host to Ana'));
  assert.strictEqual(hostNudges(sh).length, 4);
  // GET records
  const got = async (who) => (await records(c, who)).body.records.map((r) => r.text);
  assert.deepStrictEqual(await got(a), ['only for Ben', 'for everyone', 'from the host to Ana']);
  assert.deepStrictEqual(await got(b), ['only for Ben', 'for everyone']);
  assert.deepStrictEqual(await got(d), ['for everyone', 'for the host']);
  assert.deepStrictEqual(await got(null), ['only for Ben', 'for everyone', 'for the host', 'from the host to Ana']);
  // SSE id is the seq
  assert.deepStrictEqual(recordFrames(sa).map((f) => f.id), recordFrames(sa).map((f) => f.record.seq));
  // a message to nobody, to yourself, to the host as the host
  assert.strictEqual((await message(c, a, 'm9', 'ghost', 'x')).status, 404);
  assert.strictEqual((await message(c, a, 'm9', 'ghost', 'x')).body.error, 'That person is not in the session.');
  assert.strictEqual((await message(c, a, 'm8', a.id, 'x')).status, 400);
  assert.strictEqual((await message(c, null, 'm7', 'host', 'x')).status, 400);
  // a removed person is not a recipient any more
  await c.call('POST', `/${c.code}/remove`, { headers: c.host, body: { id: b.id } });
  assert.strictEqual((await message(c, a, 'm6', b.id, 'x')).status, 404);
});

test('stream: ?records=<seq> replays what was missed (visible ones only); none asked, none replayed', async () => {
  const c = await setup();
  const a = await joined(c, 'Ana'); const b = await joined(c, 'Ben');
  await note(c, a, 'n1', 'one');
  await message(c, a, 'm1', 'host', 'secret');
  await note(c, b, 'n2', 'two');
  const none = await crewStream(c, b);
  assert.strictEqual(recordFrames(none).length, 0);
  const late = await crewStream(c, b, { records: S(1) });
  assert.deepStrictEqual(recordFrames(late).map((f) => f.id), [S(3)]);
  const all = await crewStream(c, b, { records: '0' });
  assert.deepStrictEqual(recordFrames(all).map((f) => f.id), [S(1), S(3)]);
  const host = await hostStream(c, { records: S(1) });
  assert.deepStrictEqual(recordFrames(host).map((f) => f.id), [S(2), S(3)]);
  assert.strictEqual(recordFrames(await hostStream(c)).length, 0);
});

test('limits: note 1..2000, message 1..1000, 600 notes, 2000 messages, 60 writes a minute per person', async () => {
  const c = await setup();
  const a = await joined(c, 'Ana'); const b = await joined(c, 'Ben');
  assert.strictEqual((await note(c, a, 'e', '   ')).status, 400);
  assert.strictEqual((await note(c, a, 'e', 5)).status, 400);
  assert.strictEqual((await note(c, a, 'bad cid!', 'x')).status, 400);
  assert.strictEqual((await note(c, a, 'ok1', 'x'.repeat(2000))).status, 201);
  const big = await note(c, a, 'big', 'x'.repeat(2001));
  assert.strictEqual(big.status, 400);
  assert.match(big.body.error, /2000/);
  assert.strictEqual((await message(c, a, 'mm1', b.id, 'y'.repeat(1000))).status, 201);
  assert.strictEqual((await message(c, a, 'mm2', b.id, 'y'.repeat(1001))).status, 400);
  assert.strictEqual((await message(c, a, 'mm3', b.id, '')).status, 400);
  assert.strictEqual((await message(c, a, 'mm4', '', 'x')).status, 400);
  assert.strictEqual((await change(c, a, 'whatever', { cid: 'c' })).status, 400);
  // the per-person rate: a minute of 60, then 429, then it opens again
  const d = await joined(c, 'Dee', 'moderator');
  for (let i = 0; i < 60; i++) assert.strictEqual((await note(c, d, 'r' + i, 'n' + i, { now: 100000 + i })).status, 201, 'write ' + i);
  assert.strictEqual((await note(c, d, 'r60', 'too many', { now: 100100 })).status, 429);
  assert.strictEqual((await note(c, d, 'r0', 'again', { now: 100100 })).status, 200, 'a retry of an earlier write is free');
  assert.strictEqual((await note(c, b, 'other', 'someone else is fine', { now: 100100 })).status, 201);
  assert.strictEqual((await note(c, d, 'r61', 'a minute later', { now: 170000 })).status, 201);
});

test('limits: 600 notes and 2000 messages per session (edits do not count)', async () => {
  const c = await setup();
  const a = await joined(c, 'Ana');
  let t = 1000;
  let last;
  for (let i = 0; i < 600; i++) { last = await c.call('POST', `/${c.code}/note`, { headers: c.host, body: { cid: 'n' + i, text: 't' }, now: (t += 2000) }); assert.strictEqual(last.status, 201); }
  const over = await c.call('POST', `/${c.code}/note`, { headers: c.host, body: { cid: 'nx', text: 't' }, now: (t += 2000) });
  assert.strictEqual(over.status, 413);
  assert.strictEqual((await change(c, null, last.body.record.id, { cid: 'ed', text: 'edit still works' })).status, 200);
  for (let i = 0; i < 2000; i++) { const r = await c.call('POST', `/${c.code}/message`, { headers: c.host, body: { cid: 'm' + i, to: a.id, text: 't' }, now: (t += 2000) }); assert.strictEqual(r.status, 201); }
  assert.strictEqual((await c.call('POST', `/${c.code}/message`, { headers: c.host, body: { cid: 'mx', to: a.id, text: 't' }, now: (t += 2000) })).status, 413);
});

test('a store that fails: the writer gets 503, nothing is published, and seq does not skip', async () => {
  const c = await setup();
  const a = await joined(c, 'Ana');
  const sh = await hostStream(c);
  c.store.failInsert = true;
  assert.strictEqual((await note(c, a, 'f1', 'lost?')).status, 503);
  assert.strictEqual(hostNudges(sh).length, 0);
  assert.strictEqual((await records(c, null)).body.records.length, 0);
  c.store.failInsert = false;
  const ok = await note(c, a, 'f1', 'now it saves');
  assert.strictEqual(ok.status, 201);
  assert.strictEqual(ok.body.record.seq, S(1));
});

const recEv = (c, body, now) => c.call('POST', `/${c.code}/event`, { headers: c.host, body, now });
test('take: the note carries the take number and time (ms) from the ledger rec events; no snapshot, no stamp', async () => {
  const c = await setup();
  const a = await joined(c, 'Ana');
  assert.strictEqual((await note(c, a, 't0', 'no state yet')).body.record.take, null);
  // a snapshot that says recording gives no stamp any more
  await c.call('POST', `/${c.code}/state`, { headers: c.host, body: { rev: 1, state: { recording: true, takeStartedAt: 900000, macNow: 1000000 } }, now: 20000 });
  assert.strictEqual((await note(c, a, 't1', 'snapshot only', { now: 21000 })).body.record.take, null);
  const st = await recEv(c, { cid: 'r1', kind: 'rec.start' }, 30000);
  assert.strictEqual(st.body.takeNo, 1);
  const n1 = (await note(c, a, 't2', 'rolling', { now: 35250 })).body.record;
  assert.strictEqual(n1.take, 5.25, 'milliseconds, no whole-second floor');
  assert.strictEqual(n1.takeNo, 1);
  // paused: the clock stands still at the pause point
  await recEv(c, { cid: 'r2', kind: 'rec.pause' }, 40000);
  assert.strictEqual((await note(c, a, 't3', 'paused', { now: 90000 })).body.record.take, 10);
  await recEv(c, { cid: 'r3', kind: 'rec.stop' }, 95000);
  assert.strictEqual((await note(c, a, 't4', 'between', { now: 96000 })).body.record.take, null);
  const st2 = await recEv(c, { cid: 'r4', kind: 'rec.start' }, 100000);
  assert.strictEqual(st2.body.takeNo, 2, 'the server counts rec.start');
  assert.strictEqual((await note(c, a, 't5', 'second', { now: 101000 })).body.record.takeNo, 2);
  assert.strictEqual(C.takeSeconds({ recording: true, takeStartedAt: 0, macNow: 100000, pausedTotalMs: 10000 }, 0, 0), 90);
  const id = (await note(c, a, 't6', 'x', { now: 102000 })).body.record;
  assert.strictEqual((await change(c, a, id.id, { cid: 'tt', text: 'y' })).body.record.take, id.take);
});

test('roles: default moderator, operator only while fewer than 2, a 200 moderator ceiling, promote and demote', async () => {
  const c = await setup();
  const j1 = await c.call('POST', '/join', { body: { code: c.code, name: 'One' } });
  const adm = await c.call('POST', `/${c.code}/admit`, { headers: c.host, body: { id: j1.body.knockId, allow: true } });
  assert.strictEqual(adm.body.role, 'moderator');
  const list = () => c.call('GET', `/${c.code}/cohosts`, { headers: c.host }).then((r) => r.body.cohosts);
  assert.strictEqual((await list())[0].role, 'moderator');
  const o1 = await joined(c, 'Op1', 'operator'), o2 = await joined(c, 'Op2', 'operator');
  assert.strictEqual(o2.admit.body.role, 'operator');
  const o3 = await c.call('POST', '/join', { body: { code: c.code, name: 'Op3' } });
  const no = await c.call('POST', `/${c.code}/admit`, { headers: c.host, body: { id: o3.body.knockId, allow: true, role: 'operator' } });
  assert.strictEqual(no.status, 409);
  assert.strictEqual(no.body.error, 'Two operators are already in.');
  assert.strictEqual((await c.call('POST', `/${c.code}/admit`, { headers: c.host, body: { id: o3.body.knockId, allow: true, role: 'boss' } })).status, 400);
  // the refused knock stays pending: as a moderator it is let in
  assert.strictEqual((await c.call('POST', `/${c.code}/admit`, { headers: c.host, body: { id: o3.body.knockId, allow: true } })).status, 200);
  // promote when full: 409; demote then promote
  const role = (who, r) => c.call('POST', `/${c.code}/role`, { headers: c.host, body: { id: who, role: r } });
  assert.strictEqual((await role(j1.body.knockId, 'operator')).status, 409);
  assert.strictEqual((await role(o1.id, 'moderator')).body.role, 'moderator');
  assert.strictEqual((await role(j1.body.knockId, 'operator')).body.role, 'operator');
  assert.strictEqual((await role(j1.body.knockId, 'operator')).status, 200, 'same role again changes nothing');
  assert.strictEqual((await role('nobody', 'operator')).status, 404);
  assert.strictEqual((await role(o1.id, 'king')).status, 400);
  assert.strictEqual((await c.call('POST', `/${c.code}/role`, { body: { id: o1.id, role: 'operator' } })).status, 403);
  assert.strictEqual((await c.call('POST', `/${c.code}/role`, { query: o2.q, body: { id: o1.id, role: 'operator' } })).status, 403, 'a crew member cannot promote');
  // moderators have no product cap, only the safety ceiling of 200 (j1 and o2 are operators; o1, o3 and the first one are moderators)
  assert.strictEqual(C.MAX_MODERATORS, 200);
  for (let i = 0; i < 198; i++) assert.strictEqual((await joined(c, 'M' + i, 'moderator')).admit.status, 200);
  const m16 = await c.call('POST', '/join', { body: { code: c.code, name: 'M16' } });
  const full = await c.call('POST', `/${c.code}/admit`, { headers: c.host, body: { id: m16.body.knockId, allow: true } });
  assert.strictEqual(full.status, 409);
  assert.strictEqual(full.body.error, 'This session is full.');
  assert.strictEqual((await role(j1.body.knockId, 'moderator')).status, 409, 'demoting into a full moderator group');
  // the knock poll and a reload tell the person their role
  assert.strictEqual((await c.call('GET', `/${c.code}/knock`, { query: o2.q })).body.role, 'operator');
  assert.strictEqual((await c.call('GET', `/${c.code}/knock`, { query: { t: m16.body.cohostToken } })).body.role, null);
  const re = await c.call('POST', '/join', { body: { code: c.code, cohostToken: o2.q.t } });
  assert.strictEqual(re.body.role, 'operator');
});

test('roles: the cohosts event and the host mailbox carry the role', async () => {
  const c = await setup();
  const a = await joined(c, 'Ana', 'operator'); const b = await joined(c, 'Ben', 'moderator');
  const res = await crewStream(c, a);
  assert.match(res.text(), /"role":"moderator"/);
  await c.call('POST', `/${c.code}/role`, { headers: c.host, body: { id: b.id, role: 'operator' } });
  const last = [...res.text().matchAll(/event: cohosts\ndata: (.*)\n\n/g)].pop();
  assert.deepStrictEqual(JSON.parse(last[1]).cohosts.map((x) => x.role), ['operator', 'operator']);
  const ev = (await c.call('GET', `/${c.code}/host/actions`, { headers: c.host })).body.events;
  assert.ok(ev.some((e) => e.type === 'joined' && e.data.role === 'moderator'));
  assert.ok(ev.some((e) => e.type === 'role' && e.data.id === b.id && e.data.role === 'operator'));
});

test('roles: a moderator is refused every operator-only action with 403 "That needs an operator."; questions and notes pass', async () => {
  const c = await setup();
  const op = await joined(c, 'Op', 'operator'); const mod = await joined(c, 'Mod', 'moderator');
  let k = 0;
  const send = (who, type, extra = {}) => c.call('POST', `/${c.code}/action`, { query: who.q, body: { id: 'a' + (++k), rev: 1, type, ...extra } });
  const opOnly = [['record'], ['togglePause'], ['stopRecording'], ['keepRecording'], ['end'], ['pickLayout', { preset: 'p1' }], ['toggleCamera', { cameraId: 'cam' }],
    ['usePresentation'], ['stopPresenting'], ['removePresenter'], ['goToSlide', { to: 1 }], ['startFresh'], ['pickMic', { micId: 'm' }],
    ['setMacSound', { on: true }], ['toggleProjector'], ['setProjector', { on: true }], ['setPaused', { on: true }], ['setCamera', { cameraId: 'cam', on: true }], ['setSlideCamera', { on: true }], ['clip', { minutes: 1 }], ['pickSlide', { slideId: 's' }], ['toggleSlideCamera'], ['removeSlide', { slideId: 's' }],
    ['allowKnock', { knockId: 'k' }], ['declineKnock', { knockId: 'k' }]];
  for (const [type, extra] of opOnly) {
    const r = await send(mod, type, extra);
    assert.strictEqual(r.status, 403, type);
    assert.strictEqual(r.body.error, 'That needs an operator.', type);
    assert.strictEqual((await send(op, type, extra)).status, 200, 'operator ' + type);
  }
  const fine = [['question', { questionId: 'q1', action: 'show' }], ['clearQuestion'], ['replyQuestion', { questionId: 'q1', text: 'ok' }], ['editQuestion', { questionId: 'q1', text: 'ok' }],
    ['addQuestion', { text: 'hi' }], ['setEveryoneSees', { on: true }], ['setJoinCard', { on: true }], ['note', { text: 'a note' }]];
  for (const [type, extra] of fine) assert.strictEqual((await send(mod, type, extra)).status, 200, 'moderator ' + type);
  assert.strictEqual((await send(mod, 'nope')).status, 400);
  // nothing the refused moderator sent reached the Mac
  const types = (await c.call('GET', `/${c.code}/host/actions`, { headers: c.host })).body.events.filter((e) => e.type === 'action' && e.data.from.id === mod.id).map((e) => e.data.type);
  assert.deepStrictEqual(types, fine.map((f) => f[0]));
  // an upload (Add slide) needs an operator too
  const up = await c.call('POST', `/${c.code}/upload`, { query: mod.q, body: { name: 'a.png', size: 100, type: 'image/png' } });
  assert.strictEqual(up.status, 403);
  assert.strictEqual(up.body.error, 'That needs an operator.');
  assert.strictEqual((await c.call('POST', `/${c.code}/upload`, { query: op.q, body: { name: 'a.png', size: 100, type: 'image/png' } })).status, 200);
  // a demoted operator is refused from then on
  await c.call('POST', `/${c.code}/role`, { headers: c.host, body: { id: op.id, role: 'moderator' } });
  assert.strictEqual((await send(op, 'record')).status, 403);
});

test('moderators never get the live feed: no preview, thumbnails or levels; watching counts operators only', async () => {
  const c = await setup();
  const op = await joined(c, 'Op', 'operator'); const mod = await joined(c, 'Mod', 'moderator');
  const jpeg = Buffer.concat([Buffer.from([0xff, 0xd8, 0xff, 0xe0]), Buffer.alloc(50, 1)]);
  const prev = (now) => c.call('POST', `/${c.code}/preview`, { headers: c.host, raw: jpeg, now });
  const lev = (now) => c.call('POST', `/${c.code}/levels`, { headers: c.host, body: { levels: { mic: 0.5 } }, now });
  const watchEvents = async () => (await c.call('GET', `/${c.code}/host/actions`, { headers: c.host })).body.events.filter((e) => e.type === 'watching').map((e) => e.data.count);
  // only a moderator connected: nobody is watching, so the Mac is told to send nothing
  const sm = await crewStream(c, mod);
  assert.deepStrictEqual(await watchEvents(), []);
  assert.deepStrictEqual((await lev(10000)).body, { ok: true, watching: 0 });
  assert.strictEqual((await prev(20000)).body.watching, 0);
  assert.strictEqual((await c.call('GET', `/${c.code}/cohosts`, { headers: c.host })).body.watching, 0);
  const so = await crewStream(c, op);
  assert.deepStrictEqual(await watchEvents(), [1]);
  assert.strictEqual((await lev(30000)).body.watching, 1);
  assert.strictEqual((await prev(40000)).body.watching, 1);
  await lev(40500); await prev(41000);
  assert.strictEqual((so.text().match(/event: levels/g) || []).length, 2);
  assert.strictEqual((so.text().match(/event: preview/g) || []).length, 3);   // the one replayed on connect, then two live
  assert.ok(!sm.text().includes('event: levels') && !sm.text().includes('event: preview'));
  // a stream a moderator opens later gets no replayed preview; an operator does
  assert.ok(!(await crewStream(c, mod)).text().includes('event: preview'));
  assert.ok((await crewStream(c, op)).text().includes('event: preview'));
  // the pictures themselves are refused (403 with words), for a moderator only
  const g = (who, path) => c.call('GET', `/${c.code}${path}`, { query: who.q });
  const tj = await c.call('POST', `/${c.code}/thumb/layout-a`, { headers: c.host, raw: jpeg });
  assert.strictEqual(tj.status, 200);
  for (const path of ['/preview', '/thumb/layout-a']) {
    const r = await g(mod, path);
    assert.strictEqual(r.status, 403, path);
    assert.strictEqual(r.body.error, 'Only operators see the live picture.');
    assert.strictEqual((await g(op, path)).status, 200, 'operator ' + path);
  }
  assert.strictEqual((await g(mod, '/poll')).body.previewN, 0);
  assert.strictEqual((await g(op, '/poll')).body.previewN, 3);
  // a moderator promoted to operator gets the feed after it
  await c.call('POST', `/${c.code}/role`, { headers: c.host, body: { id: mod.id, role: 'operator' } });
  assert.strictEqual((await g(mod, '/preview')).status, 200);
});

test('the capability table: every action type has a capability, and it matches C10', () => {
  for (const t of C.ACTION_TYPES) assert.ok(C.ACTION_CAP[t], 'no capability for ' + t);
  assert.ok(C.ACTION_CAP.addSlide);
  assert.strictEqual(C.MAX_OPERATORS, 2);
  assert.strictEqual(C.MAX_MODERATORS, 200);
  for (const cap of ['questions', 'questionShow', 'notes', 'messages', 'audience', 'joinCard']) for (const r of ['host', 'operator', 'moderator']) assert.ok(C.can(r, cap), r + ' ' + cap);
  for (const cap of ['rename', 'preview', 'record', 'layout', 'screen', 'slides', 'presenter', 'addPresenter', 'projector', 'clip', 'cameras', 'sound', 'startFresh', 'levels', 'fullPreview']) {
    assert.ok(C.can('host', cap) && C.can('operator', cap), cap);
    assert.ok(!C.can('moderator', cap), 'moderator ' + cap);
  }
  assert.ok(!C.can('nobody', 'notes'));
  assert.ok(C.actionAllowed('moderator', 'question'));
  assert.ok(!C.actionAllowed('moderator', 'record'));
  assert.ok(!C.actionAllowed('operator', 'mystery'));
  assert.strictEqual(C.seatFree([{ id: 'a', role: 'operator' }, { id: 'b', role: 'operator' }], 'operator'), 'Two operators are already in.');
  assert.strictEqual(C.seatFree([{ id: 'a', role: 'operator' }, { id: 'b', role: 'operator' }], 'operator', 'a'), null);
  assert.strictEqual(C.seatFree([], 'moderator'), null);
});

test('records rules: validation, who may change a note, visibility', () => {
  assert.strictEqual(C.validateNoteCreate({ cid: 'c', text: ' hi ' }).text, 'hi');
  assert.strictEqual(C.validateNoteCreate({ cid: 'c', text: 'a\u0000b' }).text, 'ab');
  assert.strictEqual(C.validateNoteCreate({ text: 'x' }).ok, false);
  assert.strictEqual(C.validateNoteChange({ cid: 'c', deleted: false }).deleted, false);
  assert.strictEqual(C.validateNoteChange({ cid: 'c', deleted: 'yes' }).ok, false);
  assert.strictEqual(C.validateMessage({ cid: 'c', to: 'host', text: 'x' }).to, 'host');
  assert.strictEqual(C.validateMessage({ cid: 'c', to: 'a b', text: 'x' }).ok, false);
  const n = { kind: 'note', by: { id: 'u1' } };
  assert.ok(C.canChangeNote(n, { id: 'u1', role: 'moderator' }));
  assert.ok(C.canChangeNote(n, { id: 'host', role: 'host' }));
  assert.ok(!C.canChangeNote(n, { id: 'u2', role: 'operator' }));
  const m = { kind: 'message', from: { id: 'u1' }, to: 'u2' };
  assert.ok(C.visibleTo(m, 'u1', false) && C.visibleTo(m, 'u2', false) && !C.visibleTo(m, 'u3', false) && C.visibleTo(m, 'host', true));
  assert.ok(C.visibleTo(n, 'u3', false));
  assert.strictEqual(C.parseDoneSeq({ seq: 4 }), '4');
  assert.strictEqual(C.parseDoneSeq({ seq: -1 }), null);
  assert.strictEqual(C.parseDoneSeq({ seq: '4' }), '4');
  assert.strictEqual(C.parseDoneSeq({ seq: S(1) }), S(1), 'a real-size cursor travels as a string');
  assert.strictEqual(C.parseDoneSeq({ seq: 53069000530566407 }), null, 'a Number past 2^53 has lost digits: refused');
  assert.strictEqual(C.parseDoneSeq({ seq: 'x' }), null);
});

test('mac: online while the host stream is open or a host call came within 8 s; sent on change and first on every crew stream', async () => {
  const c = await setup();
  const a = await joined(c, 'Ana');
  T = 100000;
  // the Mac's last call was long ago: offline in the first frames
  await c.cohost.sweep(T);
  const s1 = await crewStream(c, a, {}, { now: T });
  assert.deepStrictEqual(macFrames(s1), [{ online: false, seenAt: macFrames(s1)[0].seenAt }]);
  // a host call: online, pushed to the open crew stream
  await c.call('GET', `/${c.code}/cohosts`, { headers: c.host, now: T + 1000 });
  assert.deepStrictEqual(macFrames(s1).map((m) => m.online), [false, true]);
  assert.strictEqual(macFrames(s1)[1].seenAt, T + 1000);
  // a crew stream opened now starts with online
  assert.strictEqual(macFrames(await crewStream(c, a, {}, { now: T + 2000 }))[0].online, true);
  // 8 s later with no call: offline (the sweep notices), not before
  await c.cohost.sweep(T + 1000 + 7999);
  assert.deepStrictEqual(macFrames(s1).map((m) => m.online), [false, true]);
  await c.cohost.sweep(T + 1000 + 8001);
  assert.deepStrictEqual(macFrames(s1).map((m) => m.online), [false, true, false]);
  await c.cohost.sweep(T + 20000);
  assert.strictEqual(macFrames(s1).length, 3, 'no event without a change');
  // an open host stream keeps it online however long since the last call
  const hs = await hostStream(c, {}, { now: T + 30000 });
  assert.deepStrictEqual(macFrames(s1).map((m) => m.online), [false, true, false, true]);
  await c.cohost.sweep(T + 90000);
  assert.strictEqual(macFrames(s1).length, 4);
  // closed: a closed socket is not a host call (live-truth.md LT1): offline once the last call is 8 s old
  T = T + 90000;
  hs.end();
  await c.cohost.sweep(T + 5000);
  assert.deepStrictEqual(macFrames(s1).map((m) => m.online), [false, true, false, true, false]);
  // the poll fallback says it too
  assert.strictEqual((await c.call('GET', `/${c.code}/poll`, { query: a.q, now: T + 9000 })).body.mac.online, false);
  T = 5000;
});

test('restart: the room reloads its records from the store on first use; seq carries on; cid dedup survives', async () => {
  const store = fakeStore();
  const c1 = await setup(store);
  const a = await joined(c1, 'Ana'); const b = await joined(c1, 'Ben');
  const nA = (await note(c1, a, 'k1', 'before the restart')).body.record;
  await message(c1, a, 'k2', b.id, 'private');
  await change(c1, a, nA.id, { cid: 'k3', text: 'edited before the restart' });
  await change(c1, null, nA.id, { cid: 'k4', deleted: true });
  assert.strictEqual(store.rows.length, 4);
  // a new server: nothing in memory, the same store; the Mac opens the room again
  const c2 = await setup(store, { reuse: c1 });
  const all = (await records(c2, null)).body;
  assert.deepStrictEqual(all.records.map((r) => [r.seq, r.kind]), [[S(2), 'message'], [S(4), 'note']]);
  assert.strictEqual(all.records[1].text, 'edited before the restart');
  assert.strictEqual(all.records[1].deleted, true);
  assert.strictEqual(all.last, S(4));
  assert.strictEqual(all.records[1].by.name, 'Ana');
  // seq carries on from the store, and the same cid is not written twice
  const a2 = await joined(c2, 'Ana again');
  assert.strictEqual((await note(c2, null, 'k1', 'x')).status, 201, 'the host has its own cid space');
  const fresh = await note(c2, a2, 'k9', 'after');
  assert.strictEqual(fresh.body.record.seq, S(6));
  const dup = await c2.call('POST', `/${c2.code}/note/${nA.id}`, { headers: c2.host, body: { cid: 'k4', deleted: true } });
  assert.strictEqual(dup.body.duplicate, true);
  assert.strictEqual(store.rows.length, 6);
  // an edit of a note written before the restart still finds it
  assert.strictEqual((await change(c2, null, nA.id, { cid: 'k5', deleted: false })).body.record.deleted, false);
  // a stream opened first on the new server also reads the store before replaying
  const store2 = fakeStore();
  const d1 = await setup(store2); const x = await joined(d1, 'X');
  await note(d1, x, 'q1', 'persisted');
  const d2 = await setup(store2, { reuse: d1 });
  const hs = await hostStream(d2, { records: '0' });
  assert.deepStrictEqual(recordFrames(hs).map((f) => f.record.text), ['persisted']);
  // a store that cannot be read yet: 503, and the next call tries again
  const readEvents = store2.listSessionEvents;
  store2.listSessionEvents = async () => { throw new Error('down'); };
  const d3 = await setup(store2, { reuse: d1 });
  assert.strictEqual((await records(d3, null)).status, 503);
  store2.listSessionEvents = readEvents;
  assert.strictEqual((await records(d3, null)).status, 200);
});

test('records/done is remembered (never goes back); an expired room forgets its memory but never deletes the ledger rows', async () => {
  const store = fakeStore();
  const c = await setup(store);
  const a = await joined(c, 'Ana');
  await note(c, a, 'a1', 'one'); await note(c, a, 'a2', 'two');
  const done = (body, headers = c.host) => c.call('POST', `/${c.code}/records/done`, { headers, body });
  assert.strictEqual((await done({ seq: S(1) }, {})).status, 403);
  assert.strictEqual((await c.call('POST', `/${c.code}/records/done`, { query: a.q, body: { seq: S(2) } })).status, 403, 'a crew member cannot say done');
  assert.strictEqual((await done({ seq: 'x' })).status, 400);
  assert.strictEqual((await done({ seq: S(1) })).body.done, S(1));
  assert.strictEqual((await done({ seq: '0' })).body.done, S(1), 'never goes back');
  // The rows stay (the web reads them after the session; phase 4 archives them first): expiry only drops the room and its memory.
  await c.cohost.sweep(13 * 3600 * 1000);
  await new Promise((r) => setImmediate(r));
  assert.deepStrictEqual(store.deleted, []);
  assert.strictEqual(store.rows.length, 2);
  assert.strictEqual((await records(c, null, 0)).status, 404, 'the room is gone');
});

test('a store without the record methods still works (memory only)', async () => {
  const store = fakeStore();
  delete store.insertSessionEvent; delete store.listSessionEvents; delete store.upsertSessionState; delete store.listSessionState; delete store.deleteSessionLedger;
  const c = await setup(store);
  const a = await joined(c, 'Ana');
  assert.strictEqual((await note(c, a, 'm1', 'in memory')).status, 201);
  assert.strictEqual((await records(c, a)).body.records.length, 1);
});

// ---- store.js: the real Data Store code, against a stand-in for the SDK (never the real one)
function loadRealStore() {
  const tables = { CrewNote: [], CrewMessage: [] };
  let rowid = 0;
  const queries = [];
  const fake = { initialize: () => ({
    zcql: () => ({ executeZCQLQuery: async (q) => {
      queries.push(q);
      const m = q.match(/FROM (Crew\w+) WHERE code = '(\d+)'(?: ORDER BY seq ASC)? LIMIT (\d+), 300/);
      const rows = tables[m[1]].filter((r) => r.code === m[2]).sort((x, y) => x.seq - y.seq).slice(+m[3], +m[3] + 300);
      return rows.map((r) => ({ [m[1]]: r }));
    } }),
    datastore: () => ({ table: (name) => ({
      insertRow: async (r) => { const row = { ...r, ROWID: String(++rowid) }; tables[name].push(row); return row; },
      deleteRow: async (id) => { tables[name] = tables[name].filter((r) => r.ROWID !== id); },
    }) }),
  }) };
  const orig = Module._load;
  Module._load = function (request, ...rest) { return request === 'zcatalyst-sdk-node' ? fake : orig.call(this, request, ...rest); };
  delete require.cache[require.resolve('../appsail/store')];
  const { storeFor } = require('../appsail/store');
  Module._load = orig;
  return { store: storeFor({}), tables, queries };
}

test('store.js: crew records round-trip through the Data Store code (every version, all fields, paging, delete)', async () => {
  const { store, tables, queries } = loadRealStore();
  const note1 = { kind: 'note', seq: 1, id: 'nabc', by: { id: 'u1', name: 'Ana', role: 'operator' }, text: 'hello \'quoted\'', at: 1000, take: null, editedAt: null, deleted: false, reactions: { '+1': [{ id: 'u2', name: 'Ben' }] } };
  const note2 = { ...note1, seq: 3, text: 'edited', take: 61, editedAt: 2000, deleted: true };
  const msg = { kind: 'message', seq: 2, id: 'mabc', from: { id: 'host', name: 'Meera', role: 'host' }, to: 'u1', text: 'psst', at: 1500 };
  await store.insertCrewRecord('123456', { record: note1, cid: 'c1', cidBy: 'u1', keyHash: 'hh' });
  await store.insertCrewRecord('123456', { record: msg, cid: 'c2', cidBy: 'host', keyHash: 'hh' });
  await store.insertCrewRecord('123456', { record: note2, cid: 'c3', cidBy: 'u1', keyHash: 'hh' });
  await store.insertCrewRecord('654321', { record: note1, cid: 'c1', cidBy: 'u1', keyHash: 'zz' });
  assert.strictEqual(tables.CrewNote.length, 3);
  assert.strictEqual(tables.CrewNote[0].take_s, -1);
  assert.strictEqual(tables.CrewNote[0].session_key_hash, 'hh');
  const got = await store.listCrewRecords('123456');
  assert.strictEqual(got.length, 3);
  const byseq = (s) => got.find((x) => x.record.seq === s);
  assert.deepStrictEqual(byseq(1).record, { ...note1, cid: 'c1' });
  assert.deepStrictEqual(byseq(3).record, { ...note2, cid: 'c3' });
  assert.deepStrictEqual(byseq(2).record, { ...msg, cid: 'c2' });
  assert.deepStrictEqual([byseq(3).cid, byseq(3).cidBy], ['c3', 'u1']);
  assert.ok(queries.every((q) => /code = '123456'/.test(q)));
  // paging past 300 rows
  for (let i = 0; i < 305; i++) await store.insertCrewRecord('777777', { record: { ...note1, seq: 10 + i, id: 'n' + i }, cid: 'x' + i, cidBy: 'u1', keyHash: 'h' });
  assert.strictEqual((await store.listCrewRecords('777777')).length, 305);
  await store.deleteCrewRecords('777777');
  assert.strictEqual((await store.listCrewRecords('777777')).length, 0);
  assert.strictEqual((await store.listCrewRecords('123456')).length, 3, 'another session untouched');
});

test('sections: "end" makes a note end now on the take clock; only while recording; the words and editedAt stay; end false takes it back', async () => {
  const c = await setup();
  const a = await joined(c, 'Ana'); const b = await joined(c, 'Ben', 'moderator');
  const publish = (rev, state, now) => c.call('POST', `/${c.code}/state`, { headers: c.host, body: { rev, state }, now });
  // written when nothing records: no place in the video, so it cannot end
  const idle = (await note(c, a, 's0', 'before the take')).body.record;
  assert.strictEqual(idle.take, null); assert.strictEqual(idle.takeEnd, null);
  assert.strictEqual((await change(c, a, idle.id, { cid: 'se0', end: true })).status, 409);
  await recEv(c, { cid: 'sr1', kind: 'rec.start' }, 20000);
  const n = (await note(c, a, 's1', 'Demo starts', { now: 25000 })).body.record;
  assert.strictEqual(n.take, 5);
  // someone else's note cannot be changed by Ben
  assert.strictEqual((await change(c, b, n.id, { cid: 'se1', end: true })).status, 403);
  // 30 s later (server clock) the author ends it: 35 s into the take
  const ended = await c.call('POST', `/${c.code}/note/${n.id}`, { query: a.q, body: { cid: 'se2', end: true }, now: 55000 });
  assert.strictEqual(ended.status, 200);
  assert.strictEqual(ended.body.record.takeEnd, 35);
  assert.strictEqual(ended.body.record.take, 5);
  assert.strictEqual(ended.body.record.text, 'Demo starts');
  assert.strictEqual(ended.body.record.editedAt, null, 'ending a section is not an edit');
  // it persists in the store as a version with the end
  assert.strictEqual(c.store.rows[c.store.rows.length - 1].item.record.takeEnd, 35);
  // an edit keeps the end
  assert.strictEqual((await change(c, a, n.id, { cid: 'se3', text: 'Demo runs' })).body.record.takeEnd, 35);
  // not recording any more: cannot end again, but can take the end back
  await recEv(c, { cid: 'sr2', kind: 'rec.stop' }, 60000);
  assert.strictEqual((await change(c, a, n.id, { cid: 'se4', end: true })).status, 409);
  const back = await change(c, a, n.id, { cid: 'se5', end: false });
  assert.strictEqual(back.body.record.takeEnd, null);
  assert.strictEqual((await change(c, a, n.id, { cid: 'se6', end: 'yes' })).status, 400);
});
