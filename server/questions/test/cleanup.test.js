'use strict';
const test = require('node:test');
const assert = require('node:assert');
const R = require('../functions/cleanup/rules');
const { sweep } = require('../functions/cleanup/sweep');

const DAY = 24 * 3600 * 1000;

test('cleanup: cutoff is 7 days before now and the session query says so', () => {
  assert.equal(R.cutoffMs(10 * DAY), 3 * DAY);
  const q = R.expiredSessionsQuery(10 * DAY);
  assert.match(q, /expires_at < 259200000 LIMIT 0, 300/);
  assert.match(q, /expires_at > 0/);
});

test('cleanup: queries only take codes and digit ids', () => {
  assert.throws(() => R.questionsQuery("1' OR '1"));
  assert.throws(() => R.votesQuery(['1', "2'"]));
  assert.throws(() => R.votesQuery([]));
  assert.match(R.votesQuery([1, '22']), /question_id IN \('1', '22'\)/);
});

test('cleanup: chunk splits in order', () => {
  assert.deepEqual(R.chunk([1, 2, 3, 4, 5], 2), [[1, 2], [3, 4], [5]]);
  assert.deepEqual(R.chunk([], 2), []);
});

test('cleanup: stops with a minute left', () => {
  assert.equal(R.shouldContinue(61000), true);
  assert.equal(R.shouldContinue(60000), false);
});

function fakeDb(now, { sessions, questions, votes }) {
  const db = { sessions: [...sessions], questions: [...questions], votes: [...votes], deletes: [] };
  const cut = R.cutoffMs(now);
  db.run = async (q) => {
    let m;
    if (/FROM QSession/.test(q)) return db.sessions.filter((s) => s.expires_at > 0 && s.expires_at < cut).slice(0, 300).map((s) => ({ QSession: { ROWID: s.ROWID, code: s.code } }));
    if ((m = q.match(/FROM Question WHERE session_code = '(\d+)'/))) return db.questions.filter((x) => x.session_code === m[1]).slice(0, 300).map((x) => ({ Question: { ROWID: x.ROWID } }));
    if (/FROM QVote/.test(q)) { const ids = [...q.matchAll(/'(\d+)'/g)].map((x) => x[1]); return db.votes.filter((v) => ids.includes(v.question_id)).slice(0, 300).map((v) => ({ QVote: { ROWID: v.ROWID } })); }
    throw new Error('unexpected ' + q);
  };
  db.del = async (table, ids) => {
    db.deletes.push([table, ids.length]);
    const gone = new Set(ids);
    if (table === 'QSession') db.sessions = db.sessions.filter((x) => !gone.has(x.ROWID));
    if (table === 'Question') db.questions = db.questions.filter((x) => !gone.has(x.ROWID));
    if (table === 'QVote') db.votes = db.votes.filter((x) => !gone.has(x.ROWID));
  };
  return db;
}

test('cleanup: removes old sessions with their questions and votes, keeps the rest', async () => {
  const now = 30 * DAY;
  const questions = [], votes = [];
  for (let i = 0; i < 650; i++) questions.push({ ROWID: 'q' + i, session_code: '111111' });
  questions.forEach((q, i) => { q.ROWID = String(1000 + i); });
  for (let i = 0; i < 700; i++) votes.push({ ROWID: String(5000 + i), question_id: String(1000 + (i % 650)) });
  questions.push({ ROWID: '9000', session_code: '222222' }, { ROWID: '9001', session_code: '333333' });
  votes.push({ ROWID: '9500', question_id: '9000' });
  const db = fakeDb(now, {
    sessions: [
      { ROWID: '1', code: '111111', expires_at: 10 * DAY },        // 20 days expired: goes
      { ROWID: '2', code: '222222', expires_at: 22 * DAY },        // expired 8 days ago: goes
      { ROWID: '3', code: '333333', expires_at: 24 * DAY },        // expired 6 days ago: stays
      { ROWID: '4', code: '444444', expires_at: 40 * DAY },        // live: stays
    ],
    questions, votes,
  });
  const r = await sweep({ run: db.run, del: db.del, now });
  assert.deepEqual(r, { sessions: 2, questions: 651, votes: 701, stopped: false });
  assert.deepEqual(db.sessions.map((s) => s.code), ['333333', '444444']);
  assert.deepEqual(db.questions.map((q) => q.ROWID), ['9001']);
  assert.equal(db.votes.length, 0);
  assert.ok(db.deletes.every(([, n]) => n <= R.DELETE_CHUNK));
});

test('cleanup: stops early when time runs short and leaves the session for tomorrow', async () => {
  const now = 30 * DAY;
  const db = fakeDb(now, { sessions: [{ ROWID: '1', code: '111111', expires_at: 1 * DAY }], questions: [{ ROWID: '10', session_code: '111111' }], votes: [] });
  const r = await sweep({ run: db.run, del: db.del, now, remainingMs: () => 1000 });
  assert.equal(r.stopped, true);
  assert.equal(db.sessions.length, 1);
});
