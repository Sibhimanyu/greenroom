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

function fakeDb(now, { sessions, questions, votes, crew = {}, ledger = {}, missing = [], lib = null }) {
  const db = { ledger: { SessionEvent: [...(ledger.SessionEvent || [])], SessionState: [...(ledger.SessionState || [])] }, sessions: [...sessions], questions: [...questions], votes: [...votes], crew: { CrewNote: [...(crew.CrewNote || [])], CrewMessage: [...(crew.CrewMessage || [])], QReaction: [...(crew.QReaction || [])] }, deletes: [] };
  const cut = R.cutoffMs(now);
  db.run = async (q) => {
    let m;
    if (/FROM LibSession/.test(q)) {
      if (!lib) throw new Error('INVALID_TABLE: no such table LibSession');
      return lib.filter((x) => q.includes(`'${x.code}'`)).map((x) => ({ LibSession: { ROWID: x.ROWID } }));
    }
    if (/FROM QSession/.test(q)) return db.sessions.filter((s) => s.expires_at > 0 && s.expires_at < cut).slice(Number(/LIMIT (\d+),/.exec(q)[1]), Number(/LIMIT (\d+),/.exec(q)[1]) + 300).map((s) => ({ QSession: { ROWID: s.ROWID, code: s.code } }));
    if ((m = q.match(/FROM Question WHERE session_code = '(\d+)'/))) return db.questions.filter((x) => x.session_code === m[1]).slice(0, 300).map((x) => ({ Question: { ROWID: x.ROWID } }));
    if ((m = q.match(/FROM (SessionEvent|SessionState) WHERE code = '([0-9a-z]+)'/))) {
      if (missing.includes(m[1])) throw new Error('INVALID_TABLE: no such table ' + m[1]);
      return db.ledger[m[1]].filter((x) => x.code === m[2]).slice(0, 300).map((x) => ({ [m[1]]: { ROWID: x.ROWID } }));
    }
    if ((m = q.match(/FROM (CrewNote|CrewMessage|QReaction) WHERE code = '(\d+)'/))) {
      if (missing.includes(m[1])) throw new Error('INVALID_TABLE: no such table ' + m[1]);
      return db.crew[m[1]].filter((x) => x.code === m[2]).slice(0, 300).map((x) => ({ [m[1]]: { ROWID: x.ROWID } }));
    }
    if (/FROM QVote/.test(q)) { const ids = [...q.matchAll(/'(\d+)'/g)].map((x) => x[1]); return db.votes.filter((v) => ids.includes(v.question_id)).slice(0, 300).map((v) => ({ QVote: { ROWID: v.ROWID } })); }
    throw new Error('unexpected ' + q);
  };
  db.del = async (table, ids) => {
    db.deletes.push([table, ids.length]);
    const gone = new Set(ids);
    if (table === 'QSession') db.sessions = db.sessions.filter((x) => !gone.has(x.ROWID));
    if (table === 'Question') db.questions = db.questions.filter((x) => !gone.has(x.ROWID));
    if (db.ledger[table]) db.ledger[table] = db.ledger[table].filter((x) => !gone.has(x.ROWID));
    if (db.crew[table]) db.crew[table] = db.crew[table].filter((x) => !gone.has(x.ROWID));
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
    crew: {
      CrewNote: [{ ROWID: 'n1', code: '111111' }, { ROWID: 'n2', code: '111111' }, { ROWID: 'n3', code: '333333' }],
      CrewMessage: [{ ROWID: 'm1', code: '222222' }, { ROWID: 'm2', code: '444444' }],
    },
    // The session ledger is keyed by the session key (QSession ROWID in base 36): sessions 1 and 2 go, 3 stays.
    ledger: { SessionEvent: [{ ROWID: 'e1', code: '1' }, { ROWID: 'e2', code: '2' }, { ROWID: 'e3', code: '3' }], SessionState: [{ ROWID: 's1', code: '1' }] },
  });
  const r = await sweep({ run: db.run, del: db.del, now });
  assert.deepEqual(r, { sessions: 2, questions: 651, votes: 701, crewNotes: 2, crewMessages: 1, reactions: 0, ledgerRows: 3, stopped: false });
  assert.deepEqual(db.ledger.SessionEvent.map((x) => x.ROWID), ['e3']);
  assert.equal(db.ledger.SessionState.length, 0);
  assert.deepEqual(db.crew.CrewNote.map((x) => x.ROWID), ['n3']);
  assert.deepEqual(db.crew.CrewMessage.map((x) => x.ROWID), ['m2']);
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

test('cleanup: crew tables that do not exist yet are skipped, other failures stop the run', async () => {
  const now = 30 * DAY;
  const base = { sessions: [{ ROWID: '1', code: '111111', expires_at: 1 * DAY }], questions: [{ ROWID: '10', session_code: '111111' }], votes: [] };
  const db = fakeDb(now, { ...base, missing: ['CrewNote', 'CrewMessage'] });
  const r = await sweep({ run: db.run, del: db.del, now });
  assert.equal(r.sessions, 1);
  assert.equal(db.sessions.length, 0);
  const bad = fakeDb(now, base);
  const run = async (q) => { if (/FROM CrewNote/.test(q)) throw new Error('network down'); return bad.run(q); };
  await assert.rejects(() => sweep({ run, del: bad.del, now }), /network down/);
  assert.equal(bad.sessions.length, 1);   // the session stays until its crew rows could be removed
});

test('cleanup: a session saved in a library keeps its rows, and the sessions after it are still swept', async () => {
  const now = 30 * DAY;
  const db = fakeDb(now, {
    sessions: [{ ROWID: '1', code: '111111', expires_at: 1 * DAY }, { ROWID: '2', code: '222222', expires_at: 2 * DAY }, { ROWID: '3', code: '333333', expires_at: 3 * DAY }],
    questions: [{ ROWID: '10', session_code: '111111' }, { ROWID: '11', session_code: '222222' }, { ROWID: '12', session_code: '333333' }], votes: [],
    crew: { CrewNote: [{ ROWID: 'n1', code: '111111' }] },
    lib: [{ ROWID: 'L1', code: '111111' }],
  });
  const r = await sweep({ run: db.run, del: db.del, now });
  assert.equal(r.sessions, 2);
  assert.deepEqual(db.sessions.map((s) => s.code), ['111111']);
  assert.deepEqual(db.questions.map((q) => q.ROWID), ['10']);
  assert.deepEqual(db.crew.CrewNote.map((x) => x.ROWID), ['n1']);
});

test('cleanup: the reaction buckets of an expired room go with it, a kept room keeps them', async () => {
  const now = 30 * DAY;
  const db = fakeDb(now, {
    sessions: [{ ROWID: '1', code: '111111', expires_at: 1 * DAY }, { ROWID: '2', code: '222222', expires_at: 2 * DAY }],
    questions: [], votes: [], crew: { QReaction: [{ ROWID: 'r1', code: '111111' }, { ROWID: 'r2', code: '222222' }] },
    lib: [{ ROWID: 'L1', code: '111111' }],
  });
  const r = await sweep({ run: db.run, del: db.del, now });
  assert.equal(r.reactions, 1);
  assert.deepEqual(db.crew.QReaction.map((x) => x.ROWID), ['r1']);
});

test('cleanup: only a code can be looked up in the library', () => {
  assert.match(R.keptQuery('123456'), /FROM LibSession WHERE code = '123456'/);
  assert.throws(() => R.keptQuery("1' OR '1"));
});

test('cleanup live: objects under live/ older than 24 h go, newer stay, no bucket is skipped', async () => {
  const { sweepLive } = require('../functions/cleanup/sweep');
  const now = Date.parse('2026-12-22T12:00:00Z');
  const objs = new Map([
    ['live/a/preview.jpg', '2026-12-20T12:00:00Z'], ['live/a/up/1/0', '2026-12-22T11:00:00Z'], ['live/b/thumb/x.jpg', '2026-12-21T01:00:00Z'], ['live/c/', '2026-12-01T00:00:00Z'],
  ]);
  const bucket = {
    async listPagedObjects() { return { contents: [...objs].map(([key, last_modified]) => ({ key, last_modified })), truncated: 'false' }; },
    async deleteObjects(list) { for (const o of list) objs.delete(o.key); },
  };
  assert.deepEqual(await sweepLive({ bucket, now }), { deleted: 2 });
  assert.deepEqual([...objs.keys()].sort(), ['live/a/up/1/0', 'live/c/']);
  assert.deepEqual(await sweepLive({ bucket: null, now }), { skipped: true, deleted: 0 });
});
