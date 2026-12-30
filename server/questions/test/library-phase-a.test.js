'use strict';
// one-truth.md Phase A: every session has a row with its mode; a roomless session (Meeting, Record) takes ledger events from its Mac (public Zoom chat,
// Zoom reactions counted per second, clips for every take); the session page reads them back, no longer only the first take's snapshot.
const test = require('node:test');
const assert = require('node:assert/strict');
const { makeAuth } = require('../appsail/auth');
const { makeLibrary } = require('../appsail/library');
const { makeLedger } = require('../appsail/ledger');
const L = require('../appsail/ledger-rules');
const TL = require('../appsail/timeline-rules');
const { fakeLib } = require('./helpers-lib');

const ADA = { user_id: 1, email_id: 'Ada@X.org', first_name: 'Ada', last_name: 'L' };
const BO = { user_id: 2, email_id: 'bo@x.org', first_name: 'Bo' };
const PAGE = { 'x-greenroom': '1' };
const T0 = 1_700_000_000_000;

function setup() {
  const { lib, backend } = fakeLib();
  const auth = makeAuth({ lookup: async (req) => req.user || null, libFor: () => lib });
  const rows = [];   // the SessionEvent table
  const store = {
    async insertSessionEvent(key, ev) { rows.push({ key, ev: { ...ev } }); return { seq: String(1000 + rows.length) }; },
    async listSessionEvents(key) { return rows.filter((r) => r.key === key).map((r, i) => ({ ...r.ev, seq: String(1001 + rows.indexOf(r)) })); },
    async listQuestions() { return []; },
  };
  const ledger = makeLedger({ clock: () => T0 + 60_000 });
  const library = makeLibrary({ ledger, auth, libFor: () => lib });
  const call = (user, method, path, o = {}) => library.handle({ method, path, req: { user, headers: o.headers || PAGE }, headers: o.headers || PAGE, body: o.body || {}, store, now: o.now || T0 + 3_600_000 });
  const start = (user, over = {}) => call(user, 'POST', '/api/library/sessions', { body: { key: '2026-12-20-meet', title: 'Standup', started: T0, mode: 'meeting', ...over } });
  const send = (user, id, body) => call(user, 'POST', `/api/library/sessions/${id}/event`, { body });
  return { call, start, send, backend, rows };
}

test('mode: a Meeting and a Record session are rows from their start, idempotent by key, with their mode in the list; a room is Stage', async () => {
  const s = setup();
  const a = await s.start(ADA);
  assert.equal(a.status, 200); assert.equal(a.body.open, true);
  const again = await s.start(ADA, { ended: T0 + 600_000 });
  assert.equal(again.body.id, a.body.id);
  assert.equal(s.backend.tables.LibSession.length, 1);
  assert.equal(s.backend.tables.LibSession[0].mode, 'meeting');
  const rec = await s.start(ADA, { key: 'solo', mode: undefined, title: 'Solo' });
  assert.equal(s.backend.tables.LibSession.find((r) => r.id === rec.body.id).mode, 'record', 'no mode said: a roomless session is a recording');
  const noisy = await s.start(ADA, { key: 'odd', mode: 'bogus' });
  assert.equal(s.backend.tables.LibSession.find((r) => r.id === noisy.body.id).mode, 'record');
  const list = (await s.call(ADA, 'GET', '/api/library/sessions')).body.sessions;
  assert.deepEqual(list.map((r) => [r.title, r.mode]).sort(), [['Solo', 'record'], ['Standup', 'meeting'], ['Standup', 'record']]);
  // A later save with no mode never takes the mode back.
  await s.start(ADA, { mode: undefined, ended: T0 + 700_000 });
  assert.equal(s.backend.tables.LibSession[0].mode, 'meeting');
});

test('mode: rows with no mode column value read by their shape; the column missing never stops a save', async () => {
  const s = setup();
  s.backend.tables.LibSession = [{ id: '9', owner_id: '1', code: '123456', started: T0, ended: T0 + 1, title: 'Old room' }, { id: '8', owner_id: '1', code: '', started: T0, ended: T0 + 1, title: 'Old pkg' }];
  const list = (await s.call(ADA, 'GET', '/api/library/sessions')).body.sessions;
  assert.equal(list.find((r) => r.id === '9').mode, 'stage');
  assert.equal(list.find((r) => r.id === '8').mode, 'record');
  const upd = s.backend.update;
  s.backend.update = async (t, id, patch) => { if ('mode' in patch) throw Object.assign(new Error('INVALID_COLUMN mode'), { missingTable: true }); return upd(t, id, patch); };
  assert.equal((await s.start(ADA)).status, 200);
});

test('L12: the owner\'s Mac writes public Zoom chat to a roomless session, with `at` always and the take while recording; a retry never duplicates', async () => {
  const s = setup();
  const { body: { id } } = await s.start(ADA);
  const chat = { cid: 'c1', kind: 'chat', at: T0 + 5000, take_no: 1, take_ms: 4200, data: { from: 'Sam', text: 'Hello all' } };
  const r = await s.send(ADA, id, chat);
  assert.equal(r.status, 201);
  assert.equal((await s.send(ADA, id, chat)).body.duplicate, true);
  await s.send(ADA, id, { cid: 'c2', kind: 'chat', at: T0 + 9000, data: { from: 'Kim', text: 'Before we record' } });
  assert.equal(s.rows.length, 2);
  assert.match(s.rows[0].key, /^x[0-9a-z]+$/, 'a roomless session\'s ledger key is x + its id in base 36 (SC22)');
  const d = (await s.call(ADA, 'GET', '/api/library/sessions/' + id)).body;
  assert.deepEqual(d.chat.map((c) => [c.from, c.text, c.at, c.takeNo, c.take]), [['Sam', 'Hello all', T0 + 5000, 1, 4], ['Kim', 'Before we record', T0 + 9000, null, null]]);
  assert.equal(d.session.mode, 'meeting');
});

test('L12: only the owner writes; a private-looking or empty chat, a bad kind and bad clocks are refused', async () => {
  const s = setup();
  const { body: { id } } = await s.start(ADA);
  assert.equal((await s.send(BO, id, { cid: 'x', kind: 'chat', data: { from: 'a', text: 'b' } })).status, 404);
  assert.equal((await s.send(ADA, id, { cid: 'x', kind: 'chat', data: { from: 'a', text: '   ' } })).status, 400);
  assert.equal((await s.send(ADA, id, { cid: 'x', kind: 'rec.start' })).status, 400, 'rec.* belongs to the room door');
  assert.equal((await s.send(ADA, id, { cid: 'x', kind: 'note', data: {} })).status, 400);
  assert.equal((await s.send(ADA, id, { kind: 'chat', data: { from: 'a', text: 'b' } })).status, 400);
  assert.equal((await s.call(ADA, 'POST', `/api/library/sessions/${id}/event`, { headers: {}, body: { cid: 'x', kind: 'chat', data: { from: 'a', text: 'b' } } })).status, 403);
  // An `at` from the future (a wrong clock) is not trusted: the server's now stands.
  await s.send(ADA, id, { cid: 'f', kind: 'chat', at: T0 + 99 * 3600_000, data: { from: 'a', text: 'later' } });
  assert.equal(s.rows[0].ev.at, T0 + 3_600_000);
});

test('L12: Zoom reactions are counted per second per emoji (each send a newer version of one item), summed into the page\'s reactions', async () => {
  const s = setup();
  const { body: { id } } = await s.start(ADA);
  const sec = Math.floor((T0 + 12_000) / 1000);
  const z = (n, extra = {}) => s.send(ADA, id, { cid: `z${sec}-${n}`, kind: 'zreaction', take_no: 1, take_ms: 3000, data: { emoji: '👍', sec, n }, ...extra });
  await z(1); await z(2); await z(3);
  await s.send(ADA, id, { cid: 'h1', kind: 'zreaction', data: { emoji: '❤️', sec: sec + 30, n: 4 } });
  assert.equal(new Set(s.rows.map((r) => r.ev.eid)).size, 2, 'one item per second per emoji');
  assert.equal((await z(3)).body.duplicate, true);
  const d = (await s.call(ADA, 'GET', '/api/library/sessions/' + id)).body;
  assert.deepEqual(d.reactions.byEmoji, { '👍': 3, '❤️': 4 });
  assert.equal(d.reactions.total, 7);
  assert.equal(d.reactions.buckets.length, 2);
  assert.equal(d.reactions.buckets[0].take, 3);
  assert.equal((await s.send(ADA, id, { cid: 'bad', kind: 'zreaction', data: { emoji: 'two words', sec, n: 1 } })).status, 400);
});

test('L12: clips are events for every take; the page gets each take\'s clips, and the first take\'s as `recording.clips` with no snapshot', async () => {
  const s = setup();
  const { body: { id } } = await s.start(ADA);
  const clip = (cid, cl, take, a, b) => s.send(ADA, id, { cid, kind: 'clip', take_no: take, take_ms: a, end_ms: b, data: { id: cl, at: T0 + 1000 } });
  assert.equal((await clip('k1', 'c1', 1, 1000, 4000)).status, 201);
  await clip('k2', 'c2', 2, 2000, 7500);
  assert.equal((await s.send(ADA, id, { cid: 'k3', kind: 'clip', take_no: 1, take_ms: 5000, end_ms: 4000, data: { id: 'bad' } })).status, 400);
  const d = (await s.call(ADA, 'GET', '/api/library/sessions/' + id)).body;
  assert.deepEqual(d.recording.clips, [{ id: 'c1', start: 1, end: 4, at: T0 + 1000 }]);
  assert.deepEqual(d.takes.map((t) => [t.no, t.clips.map((c) => c.id)]), [[1, ['c1']], [2, ['c2']]]);
});

test('question timing for every take: questionsFromEvents can read one take, and takesFromEvents tells each', () => {
  const ev = (seq, kind, take_no, take_ms) => ({ seq: String(seq), eid: 'e' + seq, kind, at: T0 + seq, take_ms, take_no, data: { qid: 'q' + take_no }, by: { id: 'host' } });
  const events = [ev(1, 'question', 1, 1000), ev(2, 'question.shown', 1, 2000), ev(3, 'question.answered', 1, 5000), ev(4, 'question', 2, 800), ev(5, 'question.shown', 2, 900)];
  const takes = TL.takesFromEvents(events);
  assert.deepEqual(takes.map((t) => t.no), [1, 2]);
  assert.deepEqual(takes[1].questions, [{ id: 'q2', asked: 0.8, shows: [[0.9, null]], answered: null }]);
  assert.deepEqual(TL.questionsFromEvents(events).map((q) => q.id), ['q1'], 'the default is still the first take');
});

test('L12: the same events go through a room\'s own door too (validateProducerEvent takes chat, zreaction and clip with `at`, eid and end_ms)', () => {
  const v = L.validateProducerEvent({ cid: 'a', kind: 'clip', take_no: 1, take_ms: 10, end_ms: 20, data: { id: 'k' } });
  assert.equal(v.ok, true); assert.equal(v.eid, 'ck'); assert.equal(v.end_ms, 20);
  assert.equal(L.macAt({ at: 5 }, 10_000_000_000), 10_000_000_000, 'an `at` older than two days is the server\'s now');
  assert.equal(L.validateProducerEvent({ cid: 'a', kind: 'chat', data: { from: 'x', text: 'hi' } }).ok, true);
});

test('L12: an empty roomless session takes its row back; one with events, a room, or another owner stays', async () => {
  const s = setup();
  const empty = (await s.start(ADA, { key: 'empty' })).body.id;
  const busy = (await s.start(ADA, { key: 'busy' })).body.id;
  await s.send(ADA, busy, { cid: 'c', kind: 'chat', data: { from: 'a', text: 'hi' } });
  assert.equal((await s.call(BO, 'POST', `/api/library/sessions/${empty}/discard`, { body: {} })).status, 404);
  assert.equal((await s.call(ADA, 'POST', `/api/library/sessions/${busy}/discard`, { body: {} })).status, 409);
  assert.equal((await s.call(ADA, 'POST', `/api/library/sessions/${empty}/discard`, { body: {} })).status, 200);
  assert.deepEqual(s.backend.tables.LibSession.map((r) => r.id), [busy]);
  assert.equal(s.backend.tables.LibAccess.filter((a) => a.session === empty).length, 0);
  assert.equal((await s.call(ADA, 'POST', `/api/library/sessions/${empty}/discard`, { body: {} })).status, 404);
});

// ---- day 28: a room recording's reactions over time are its owner's alone
const sum = (s, id, take, rev, part, steps, at = T0 + 1000) => s.send(ADA, id, { cid: `rg-${take}-${part}-${rev}`, kind: 'reactsum', take_no: take, at, data: { rev, part, steps } });

test('the reactions graph: the owner of a room recording gets the counts, a later upload stands for the take, and only the owner', async () => {
  const s = setup();
  const { body: { id } } = await s.start(ADA);
  s.backend.tables.LibSession[0].room_rec = 1;
  const detail = async (who) => (await s.call(who, 'GET', '/api/library/sessions/' + id)).body;
  assert.equal((await detail(ADA)).reactionGraph, undefined, 'none: no field');
  assert.equal((await sum(s, id, 1, 5, 0, [[0, { '👏': 3 }]])).status, 201);
  assert.equal((await sum(s, id, 1, 5, 1, [[720, { '❤️': 2 }]])).status, 201);
  assert.deepEqual((await detail(ADA)).reactionGraph, { step: 10, total: 5, steps: [{ takeNo: 1, take: 0, counts: { '👏': 3 } }, { takeNo: 1, take: 720, counts: { '❤️': 2 } }] });
  await sum(s, id, 1, 9, 0, [[10, { '👏': 4 }]]);
  assert.deepEqual((await detail(ADA)).reactionGraph, { step: 10, total: 4, steps: [{ takeNo: 1, take: 10, counts: { '👏': 4 } }] });
  assert.equal((await sum(s, id, 1, 9, 2, [[0, { 'not one': 1 }]])).status, 201);
  assert.equal((await detail(ADA)).reactionGraph.total, 4, 'what is not an emoji is left out');
  assert.equal((await s.send(ADA, id, { cid: 'x', kind: 'reactsum', data: { rev: 1, part: 0, steps: [] } })).status, 400, 'no take');
});

test('somebody a room recording was sent to is sent no reaction numbers at all', async () => {
  const s = setup();
  const { body: { id } } = await s.start(ADA);
  s.backend.tables.LibSession[0].room_rec = 1;
  await sum(s, id, 1, 5, 0, [[0, { '👏': 3 }]]);
  await s.send(ADA, id, { cid: 'z1', kind: 'zreaction', take_no: 1, take_ms: 3000, data: { emoji: '👍', sec: Math.floor(T0 / 1000) + 3, n: 2 } });
  assert.equal((await s.call(ADA, 'POST', `/api/library/sessions/${id}/share`, { body: { email: BO.email_id, role: 'view' } })).status, 200);
  const theirs = await s.call(BO, 'GET', '/api/library/sessions/' + id);
  assert.equal(theirs.status, 200);
  assert.equal(theirs.body.reactionGraph, undefined);
  assert.deepEqual(theirs.body.reactions, { total: 0, byEmoji: {}, buckets: [] });
  assert.ok(!JSON.stringify(theirs.body).includes('👏'));
  // A recording that is not a room's answers as it did.
  s.backend.tables.LibSession[0].room_rec = 0;
  assert.equal((await s.call(BO, 'GET', '/api/library/sessions/' + id)).body.reactions.total, 2);
  assert.equal((await s.call(ADA, 'GET', '/api/library/sessions/' + id)).body.reactionGraph, undefined);
});
