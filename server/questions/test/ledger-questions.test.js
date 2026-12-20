'use strict';
// Session ledger phase 2 (docs/specs/session-ledger.md): questions asked, shown, hidden and answered are ledger events, written by the server where the
// action happens (the audience page, the Mac's host key, the crew), stamped with the take time from the recording clock (L4), idempotent, on any instance.
const test = require('node:test');
const assert = require('node:assert');
const crypto = require('node:crypto');
const { handle } = require('../appsail/core');
const { makeCohost } = require('../appsail/cohost');
const L = require('../appsail/ledger-rules');
const TL = require('../appsail/timeline-rules');

const BASE = 53069000530566406n;
function sharedStore() {
  const s = { sessions: {}, qs: {}, n: 700000, events: [], states: [], rowid: 0, memoryOnly: false, calls: { insert: 0 } };
  return Object.assign(s, {
    async getSession(c) { return s.sessions[c] || null; },
    async getSessionByTeamCode(c) { return Object.values(s.sessions).find((x) => x.team_code === c) || null; },
    async createSession(x) { s.sessions[x.code] = { ...x, id: '81000' + Object.keys(s.sessions).length }; },
    async closeSession() {}, async endSession() {},
    async getQuestion(id) { return s.qs[id] || null; },
    async listQuestions(c, since) { return Object.values(s.qs).filter((q) => q.session_code === c && (since == null || q.created > since)).sort((a, b) => b.created - a.created); },
    async insertQuestion(q) { const id = String(++s.n); s.qs[id] = { ...q, id, reply: '' }; return id; },
    async setStatus(id, st) { s.qs[id].status = st; },
    async countRecentQuestions() { return 0; },
    async countSessionQuestions(c) { return Object.values(s.qs).filter((q) => q.session_code === c).length; },
    async listFeatured(c) { return Object.values(s.qs).filter((q) => q.session_code === c && q.status === 'shown'); },
    async insertSessionEvent(key, ev) {
      s.calls.insert++;
      if (s.memoryOnly) return false;
      const seq = String(BASE + BigInt(++s.rowid));
      s.events.push({ ...JSON.parse(JSON.stringify(ev)), seq, key });
      return { seq };
    },
    async listSessionEvents(key, { after = '0', overlap = 0 } = {}) {
      const mine = s.events.filter((e) => e.key === key);
      const list = after && after !== '0' ? mine.filter((e) => L.seqGt(e.seq, after)).concat(overlap ? mine.slice(-overlap) : []) : mine;
      return [...new Map(list.map((e) => [e.seq, JSON.parse(JSON.stringify(e))])).values()].sort((a, b) => L.seqCmp(a.seq, b.seq));
    },
    async listSessionEventVersions(key, eid) { return s.events.filter((e) => e.key === key && e.eid === eid).map((e) => JSON.parse(JSON.stringify(e))); },
    async upsertSessionState() { return true; },
    async listSessionState() { return []; },
  });
}
let n = 0;
const rnd = (len) => Buffer.alloc(len, 0).map((_, i) => (++n * 31 + i * 7) % 251);
let T = 1_000_000;
const newCohost = () => makeCohost({ legacyKnock: true, randomBytes: crypto.randomBytes, setInterval: () => ({ unref() {} }), startSeq: 0, clock: () => T, refreshMs: 0 });

// Two instances over ONE store: `a` owns the room (the Mac's host calls), `b` has no room (an audience request may land on it).
async function world() {
  const store = sharedStore();
  const created = await handle({ method: 'POST', path: '/api/questions/session', body: { title: 't', teamCode: true }, store, now: 1000, randomBytes: rnd });
  const { code: aud, teamCode: code, hostKey } = created.body;
  store.sessions[aud].is_open = true; store.sessions[aud].everyone_sees = false;
  const a = newCohost(), b = newCohost();
  const host = { 'x-host-key': hostKey };
  const cohostCall = (inst, method, path, o = {}) => inst.handle({ method, path: '/api/cohost' + path, headers: o.headers || {}, query: o.query || {}, body: o.body, store, now: o.now, ip: '1.1.1.1', limits: null });
  await cohostCall(a, 'POST', `/${code}/open`, { headers: host, body: {}, now: 2000 });
  const core = (inst, method, path, o = {}) => handle({ method, path: '/api/questions' + path, headers: o.headers || {}, body: o.body, store, now: o.now, randomBytes: rnd, onQuestion: inst.recordQuestionEvent });
  const rec = (kind, now, extra = {}) => cohostCall(a, 'POST', `/${code}/event`, { headers: host, now, body: { cid: 'r-' + kind + '-' + now, kind, take_no: 1, ...extra } });
  const ask = (inst, text, now) => core(inst, 'POST', `/session/${aud}/question`, { now, body: { text, name: 'Sam', deviceId: 'dev-' + crypto.randomBytes(8).toString('hex') } });
  const status = (inst, id, st, now, headers = host) => core(inst, 'POST', `/question/${id}/status`, { now, headers, body: { status: st } });
  const events = (kind) => store.events.filter((e) => !kind || e.kind === kind);
  const settle = () => new Promise((r) => setImmediate(r));
  return { store, a, b, code, aud, host, hostKey, cohostCall, core, rec, ask, status, events, settle };
}
const takes = (w, kind) => w.events(kind).map((e) => [e.kind, e.data.qid, e.take_ms, e.take_no]);

test('asked, shown, hidden, answered: each is an event with the take time on the recording clock, across pause and resume and a stop', async () => {
  const w = await world();
  await w.rec('rec.start', 10_000);
  const q1 = (await w.ask(w.a, 'Why blue?', 12_000)).body.id;        // 2 s into the take
  await w.settle();
  await w.status(w.a, q1, 'shown', 13_000);                           // 3 s
  await w.rec('rec.pause', 14_000);                                   // 4 s, then the clock stands still
  const q2 = (await w.ask(w.a, 'Asked while paused', 16_000)).body.id; // still 4 s
  await w.settle();
  await w.rec('rec.resume', 20_000);
  await w.status(w.a, q1, 'new', 21_000);                             // 4 + 1 = 5 s: hidden from screen
  await w.status(w.a, q1, 'answered', 22_000);                        // 6 s
  await w.rec('rec.stop', 30_000);
  const q3 = (await w.ask(w.a, 'After the stop', 31_000)).body.id;    // nothing was recording
  await w.settle();
  const got = w.events().filter((e) => e.kind.startsWith('question')).map((e) => [e.kind, e.data.qid, e.take_ms, e.take_no]);
  assert.deepStrictEqual(got, [
    ['question', q1, 2000, 1], ['question.shown', q1, 3000, 1], ['question', q2, 4000, 1],
    ['question.hidden', q1, 5000, 1], ['question.answered', q1, 6000, 1], ['question', q3, null, null],
  ]);
  const shown = w.events('question.shown')[0];
  assert.strictEqual(shown.at, 13_000, 'the wall clock is the server\'s');
  assert.deepStrictEqual([shown.by.id, shown.data.from, shown.data.to, shown.data.text], ['host', 'new', 'shown', 'Why blue?']);
  assert.strictEqual(w.events('question')[0].by.role, 'audience');
  assert.strictEqual(w.events('question')[0].data.name, 'Sam');
  // The existing table keeps its behaviour: the status is still what the Question row says.
  assert.strictEqual(w.store.qs[q1].status, 'answered');
});

test('what the question was is kept: deleting one is question.hidden with removed, going from answered back to new says nothing', async () => {
  const w = await world();
  const id = (await w.ask(w.a, 'Hmm', 5000)).body.id;
  await w.settle();
  await w.status(w.a, id, 'answered', 6000);
  await w.status(w.a, id, 'new', 7000);                // reopen: no event
  await w.status(w.a, id, 'hidden', 8000);             // deleted
  await w.status(w.a, id, 'new', 9000);                // restored: no event
  assert.deepStrictEqual(w.events().map((e) => e.kind), ['question', 'question.answered', 'question.hidden']);
  assert.strictEqual(w.events('question.hidden')[0].data.removed, true);
  assert.strictEqual(w.events('question.hidden')[0].take_ms, null, 'nothing was recording');
});

test('a retry is idempotent: a status that already holds writes nothing, and the same cid is the same write', async () => {
  const w = await world();
  const id = (await w.ask(w.a, 'Once', 5000)).body.id;
  await w.settle();
  await w.status(w.a, id, 'shown', 6000);
  const again = await w.status(w.a, id, 'shown', 6100);   // the Mac retried: status already shown
  assert.strictEqual(again.status, 200);
  assert.strictEqual(w.events('question.shown').length, 1);
  // The same client id through the hook (a retried hook call, or two instances racing on the same write) never doubles it.
  const q = w.store.qs[id];
  const session = w.store.sessions[w.aud];
  const call = () => w.a.recordQuestionEvent({ session, store: w.store, now: 7000, kind: 'question.answered', qid: id, text: q.text, from: 'shown', to: 'answered', by: { id: 'host', name: 'Host', role: 'host' }, cid: 'fixed-cid' });
  const first = await call(), second = await call();
  assert.strictEqual(first.eid, second.eid);
  assert.strictEqual(w.events('question.answered').length, 1);
  assert.strictEqual(w.events('question').length, 1, 'asking writes one event per question (cid qa:<id>)');
});

test('the crew\'s show and hide go through the same door, so they are on the ledger under the crew member\'s name; showing another one hides the first', async () => {
  const w = await world();
  const j = await w.cohostCall(w.a, 'POST', '/join', { body: { code: w.code, name: 'Ana' }, now: 3000 });
  await w.cohostCall(w.a, 'POST', `/${w.code}/admit`, { headers: w.host, body: { id: j.body.knockId, allow: true, role: 'moderator' }, now: 3001 });
  const ana = { t: j.body.cohostToken };
  const q1 = (await w.ask(w.a, 'First', 4000)).body.id, q2 = (await w.ask(w.a, 'Second', 4001)).body.id;
  await w.settle();
  await w.rec('rec.start', 5000);
  const qcall = (body, now) => w.cohostCall(w.a, 'POST', `/${w.code}/question`, { query: ana, body, now });
  assert.strictEqual((await qcall({ cid: 'k1', action: 'show', questionId: q1 }, 6000)).body.status, 'shown');
  assert.strictEqual((await qcall({ cid: 'k2', action: 'show', questionId: q2, force: true }, 7000)).body.status, 'shown');
  const again = await qcall({ cid: 'k2', action: 'show', questionId: q2 }, 7100);   // the page's retry of the same press
  assert.strictEqual(again.status, 200);
  const flow = w.events().filter((e) => e.kind.startsWith('question.')).map((e) => [e.kind, e.data.qid === q1 ? 'q1' : 'q2', e.by.name, e.take_ms]);
  assert.deepStrictEqual(flow, [['question.shown', 'q1', 'Ana', 1000], ['question.hidden', 'q1', 'Ana', 2000], ['question.shown', 'q2', 'Ana', 2000]]);
  await qcall({ cid: 'k3', action: 'answered', questionId: q2 }, 8000);
  assert.strictEqual(w.events('question.answered')[0].by.role, 'moderator');
});

test('any instance writes it: the audience lands on an instance with no room, the take time comes from rec.* events another instance wrote, and the room sees it', async () => {
  const w = await world();
  await w.rec('rec.start', 10_000);                      // through instance a (the Mac)
  const id = (await w.ask(w.b, 'Via b', 15_000)).body.id;   // b has no room and has never seen the ledger
  await w.settle();
  await w.status(w.b, id, 'shown', 16_000);
  assert.deepStrictEqual(takes(w, ).filter((x) => x[0].startsWith('question')), [['question', id, 5000, 1], ['question.shown', id, 6000, 1]]);
  const keys = new Set(w.events().map((e) => e.key));
  assert.strictEqual(keys.size, 1, 'one session key for the Mac\'s events and the audience\'s');
  assert.notStrictEqual([...keys][0], w.aud, 'keyed by the session, not the room code');
  // The Mac pulls through instance a: it finds what b wrote.
  const pulled = await w.cohostCall(w.a, 'GET', `/${w.code}/records`, { headers: w.host, query: { after: '0' }, now: 17_000 });
  assert.deepStrictEqual(pulled.body.records.map((r) => r.kind), ['rec.start', 'question', 'question.shown']);
  assert.strictEqual(pulled.body.records[2].take, 6, 'the generic record carries the take in seconds');
});

test('with no rec.* events the Mac\'s fresh snapshot gives the take time; a stale one does not', async () => {
  const w = await world();
  const snap = (rev, now) => w.cohostCall(w.a, 'POST', `/${w.code}/state`, { headers: w.host, now, body: { rev, state: { recording: true, takeStartedAt: 1_000_000, macNow: 1_000_000 + (now - 100_000), pausedTotalMs: 0 } } });
  assert.strictEqual((await snap(1, 100_000)).status, 200);
  const id = (await w.ask(w.a, 'Snap', 105_000)).body.id;
  await w.settle();
  assert.strictEqual(w.events('question')[0].take_ms, 5000, 'floor to the second, as notes do');
  await w.status(w.a, id, 'shown', 100_000 + 31_000);   // the snapshot is 31 s old: not trusted
  assert.strictEqual(w.events('question.shown')[0].take_ms, null);
});

test('a ledger that cannot be written never costs the question or the status change (tables.js convention: memory, a log line, no failure)', async () => {
  const w = await world();
  w.store.memoryOnly = true;                    // the SessionEvent table is not made yet
  const id = (await w.ask(w.a, 'No table', 5000)).body.id;
  await w.settle();
  const r = await w.status(w.a, id, 'shown', 6000);
  assert.strictEqual(r.status, 200);
  assert.strictEqual(w.store.qs[id].status, 'shown');
  assert.strictEqual(w.store.events.length, 0);
  assert.deepStrictEqual(w.a.ledger.all(L.sessionKey(w.store.sessions[w.aud])).map((e) => e.kind), ['question', 'question.shown'], 'kept in memory for the live session');
  // A throwing store is survived too.
  w.store.insertSessionEvent = async () => { throw new Error('store down'); };
  const origErr = console.error; console.error = () => {};
  try { assert.strictEqual((await w.status(w.a, id, 'answered', 7000)).status, 200); } finally { console.error = origErr; }
  assert.strictEqual(w.store.qs[id].status, 'answered');
});

test('rules: takeAt is null before the first take and after a stop, frozen while paused; a new take starts again', () => {
  const ev = (kind, at, seq, take_no = 1) => ({ kind, at, seq: String(seq), take_no });
  const events = [ev('rec.start', 1000, 1), ev('rec.pause', 3000, 2), ev('rec.resume', 5000, 3), ev('rec.stop', 6000, 4), ev('rec.start', 9000, 5, 2)];
  assert.strictEqual(L.takeAt(events, 500), null);
  assert.deepStrictEqual(L.takeAt(events, 2000), { take_ms: 1000, take_no: 1 });
  assert.deepStrictEqual(L.takeAt(events, 4000), { take_ms: 2000, take_no: 1 });
  assert.deepStrictEqual(L.takeAt(events, 5500), { take_ms: 2500, take_no: 1 });
  assert.strictEqual(L.takeAt(events, 7000), null);
  assert.deepStrictEqual(L.takeAt(events, 9500), { take_ms: 500, take_no: 2 });
  assert.strictEqual(L.questionKindFor('new', 'shown'), 'question.shown');
  assert.strictEqual(L.questionKindFor('shown', 'new'), 'question.hidden');
  assert.strictEqual(L.questionKindFor('answered', 'new'), null);
  assert.strictEqual(L.questionKindFor('shown', 'shown'), null);
});

test('rules: the ledger\'s question events become the recording\'s question spans (asked, shown stretches, answered), first take only', () => {
  const e = (seq, kind, qid, take_ms, at = seq * 1000, take_no = 1) => ({ seq: String(seq), kind, at, take_ms, take_no, data: { qid } });
  const events = [
    e(1, 'question', 'q1', 2000), e(2, 'question.shown', 'q1', 3000), e(3, 'question.hidden', 'q1', 5000), e(4, 'question.shown', 'q1', 8000), e(5, 'question.answered', 'q1', 9500),
    e(6, 'question', 'q2', 4000), e(7, 'question.shown', 'q2', 10000),          // still up when the recording ended: an open end
    e(8, 'question', 'q3', null),                                              // asked when nothing recorded: no place, so left out
    e(9, 'question', 'q4', 500, 9000, 2),                                       // second take: not told
    e(10, 'question', 'q5', 1000, 10000, 1), e(11, 'question.shown', 'q5', null, 11000, null), // shown with no take time: no place
  ];
  assert.deepStrictEqual(TL.questionsFromEvents(events), [
    { id: 'q1', asked: 2, shows: [[3, 5], [8, 9.5]], answered: 9.5 },
    { id: 'q2', asked: 4, shows: [[10, null]], answered: null },
    { id: 'q5', asked: 1, shows: [], answered: null },
  ]);
  assert.deepStrictEqual(TL.questionsFromEvents([]), []);
  const snapshot = { v: 1, startedAt: 5000, length: 60, clips: [{ id: 'c1', start: 1, end: 2 }], questions: [{ id: 'old', asked: 1, shows: [], answered: null }] };
  assert.strictEqual(TL.withLedgerQuestions(snapshot, []), snapshot, 'no ledger events: the old snapshot stands');
  const merged = TL.withLedgerQuestions(snapshot, events);
  assert.deepStrictEqual(merged.clips, snapshot.clips);
  assert.strictEqual(merged.questions[0].id, 'q1');
  assert.deepStrictEqual(TL.withLedgerQuestions(null, events, 5000).startedAt, 5000);
  assert.strictEqual(TL.withLedgerQuestions(null, [], 5000), null);
});
