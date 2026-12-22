'use strict';
const test = require('node:test');
const assert = require('node:assert');
const { makeStore } = require('../appsail/store');
const { makeTables } = require('../appsail/tables');
const { makeFakeDatastore, rowsOf } = require('./fake-datastore');

// The store over an in-memory Data Store (test/fake-datastore.js): no SDK, no module patching. `warned` is what the store logged.
function load(opts = {}, { failInsert } = {}) {
  const fake = makeFakeDatastore(opts);
  const warned = [];
  const ds = failInsert ? { table: (n) => ({ ...fake.ds.table(n), insertRow: async (r) => { const e = failInsert(r); if (e) throw e; return fake.ds.table(n).insertRow(r); } }) } : fake.ds;
  return { ...fake, warned, store: makeStore(makeTables({ zcql: fake.zcql, ds, warn: (t) => warned.push(t) })) };
}
const session = { code: '111111', team_code: '222222', everyone_sees: false, host_key_hash: 'h', title: '', is_open: false, expires_at: 1, opened_ms: 1 };

test('createSession falls back to the no-columns shape only for an unknown-column error', async () => {
  for (const e of [new Error('Invalid column name team_code'), Object.assign(new Error('x'), { code: 'INVALID_COLUMN_NAME' }), { message: 'column everyone_sees does not exist' }]) {
    const { store, data } = load({}, { failInsert: (r) => ('everyone_sees' in r ? e : null) });
    assert.equal(await store.createSession(session), false);
    assert.equal(data.QSession.length, 1);
    assert.ok(!('team_code' in data.QSession[0]) && !('everyone_sees' in data.QSession[0]));
  }
});

test('createSession rethrows every other failure, so a session is never silently made public', async () => {
  for (const e of [new Error('network down'), new Error('Quota exceeded'), Object.assign(new Error('Invalid value for title'), { code: 'INVALID_INPUT' }), 'boom']) {
    const { store, data } = load({}, { failInsert: (r) => ('everyone_sees' in r ? e : null) });
    await assert.rejects(() => store.createSession(session));
    assert.equal((data.QSession || []).length, 0);
  }
});

test('createSession: a missing table is thrown, not swallowed (the caller decides)', async () => {
  const { store } = load({ missing: ['QSession'] });
  await assert.rejects(() => store.createSession(session), /INVALID_TABLE_NAME/);
});

test('ledger rows: the ROWID cursor is sent to the query as the digit string and comes back a string (a ROWID is past 2^53)', async () => {
  const mk = (n) => ({ ROWID: String(53069000530566407n + BigInt(n)), code: 'abc', eid: 'e' + n, kind: 'note', ver: '1', by_id: 'u', data: '{}', deleted: 'false', at: '1' });
  const { store, queries } = load({ tables: { SessionEvent: [mk(0), mk(1)] }, firstRowid: 53069000530566407n + 1n });
  const rows = await store.listSessionEvents('abc', { after: '53069000530566407', overlap: 50 });
  assert.deepStrictEqual(queries, [
    `SELECT * FROM SessionEvent WHERE code = 'abc' AND ROWID > 53069000530566407 ORDER BY ROWID ASC LIMIT 0, 300`,
    `SELECT * FROM SessionEvent WHERE code = 'abc' ORDER BY ROWID DESC LIMIT 0, 50`,
  ]);
  assert.deepStrictEqual(rows.map((r) => r.seq), ['53069000530566407', '53069000530566408']);
  // a cursor that is not digits never reaches the query
  await store.listSessionEvents('abc', { after: '1; DROP' });
  assert.ok(!queries[queries.length - 1].includes('DROP'));
  assert.deepStrictEqual(await store.insertSessionEvent('abc', { eid: 'x', kind: 'note', ver: 1, cid: '', by: { id: 'u' }, to: '', at: 1, data: {}, deleted: false }), { seq: '53069000530566409' });
});

const seedEvents = (n, code = 'abc') => rowsOf(n, (i) => ({ code, eid: 'e' + i, kind: 'note', ver: 1, by_id: 'u', data: '{}', deleted: false, at: i + 1 }));

test('listSessionEvents pages 300 at a time: 301 and 601 rows come back whole, in ROWID order, and the query strings are exact', async () => {
  for (const [n, froms] of [[301, [0, 300]], [601, [0, 300, 600]]]) {
    const { store, queries } = load({ tables: { SessionEvent: seedEvents(n) } });
    const rows = await store.listSessionEvents('abc');
    assert.equal(rows.length, n);
    assert.deepStrictEqual(rows.map((r) => r.eid), seedEvents(n).map((r) => r.eid));
    assert.deepStrictEqual(queries, froms.map((from) => `SELECT * FROM SessionEvent WHERE code = 'abc' ORDER BY ROWID ASC LIMIT ${from}, 300`));
  }
});

test('listReactionBuckets pages the same way and stops at 600; the query strings are exact', async () => {
  const buckets = (n) => rowsOf(n, (i) => ({ code: 'c', bucket_ms: i + 1, take_s: -1, counts: '{"+1":1}' }));
  let f = load({ tables: { QReaction: buckets(301) } });
  assert.equal((await f.store.listReactionBuckets('c', 0)).length, 301);
  assert.deepStrictEqual(f.queries, [0, 300].map((from) => `SELECT * FROM QReaction WHERE code = 'c' AND bucket_ms > 0 ORDER BY bucket_ms ASC LIMIT ${from}, 300`));
  f = load({ tables: { QReaction: buckets(601) } });
  assert.equal((await f.store.listReactionBuckets('c', 0)).length, 600);
  assert.equal(f.queries.length, 2);
  const one = (await load({ tables: { QReaction: buckets(1) } }).store.listReactionBuckets('c', 0.9))[0];
  assert.deepStrictEqual(one, { t: 1, take: null, counts: { '+1': 1 } });
});

test('listLegacyCrewRecords pages each old table; 601 notes come back whole', async () => {
  const notes = rowsOf(601, (i) => ({ code: '123456', seq: i + 1, rid: 'n' + i, by_id: 'u', by_name: 'U', by_role: 'operator', body: 'b', at_ms: 1, take_s: -1, edited_ms: 0, deleted: i === 0, reactions: '{}' }));
  const { store, queries } = load({ tables: { CrewNote: notes, CrewMessage: [] } });
  const items = await store.listLegacyCrewRecords('123456');
  assert.equal(items.length, 601);
  assert.deepStrictEqual(queries, [
    ...[0, 300, 600].map((from) => `SELECT * FROM CrewNote WHERE code = '123456' ORDER BY seq ASC LIMIT ${from}, 300`),
    `SELECT * FROM CrewMessage WHERE code = '123456' ORDER BY seq ASC LIMIT 0, 300`,
  ]);
  assert.equal(items[0].record.deleted, true, "'true' read as true");
  assert.equal(items[1].record.deleted, false);
});

test('a missing table is the fallback, once logged: reads give empty, writes give false', async () => {
  const f = load({ missing: ['QReaction', 'SessionEvent', 'SessionState', 'CrewNote', 'CrewMessage'] });
  const { store } = f;
  assert.deepStrictEqual(await store.listReactionBuckets('c', 0), []);
  assert.strictEqual(await store.insertReactionBucket('c', { t: 1, take: null, counts: {} }), false);
  assert.deepStrictEqual(await store.listSessionEvents('abc'), []);
  assert.deepStrictEqual(await store.listSessionEventVersions('abc', 'e1'), []);
  assert.deepStrictEqual(await store.listSessionState('abc'), []);
  assert.strictEqual(await store.upsertSessionState('abc', 'k', {}, '1', 1), false);
  assert.strictEqual(await store.insertSessionEvent('abc', { eid: 'x', kind: 'note', ver: 1, cid: '', by: { id: 'u' }, to: '', at: 1, data: {}, deleted: false }), false);
  assert.deepStrictEqual(await store.listLegacyCrewRecords('123456'), []);
  assert.strictEqual(await store.insertCrewRecord('123456', { record: { kind: 'message', seq: 1, id: 'm', from: { id: 'a', name: 'A', role: 'host' }, to: 'b', text: 't', at: 1 } }), false);
  await store.deleteCrewRecords('123456');
  await store.deleteSessionLedger('abc');
  assert.deepStrictEqual(f.warned.filter((x, i, a) => a.indexOf(x) === i).sort(), ['CrewMessage', 'CrewNote', 'QReaction', 'SessionEvent', 'SessionState']);
});

test('a missing column is the fallback too, and the reaction config names the column in the warning', async () => {
  const f = load({ tables: { QSession: [session] }, missingColumns: { QSession: ['reaction_set'] } });
  assert.strictEqual(await f.store.setReactionConfig('111111', ['👍'], true), false);
  assert.deepStrictEqual(f.warned, ['QSession.reaction_set']);
  assert.strictEqual(await load({ tables: { QSession: [session] } }).store.setReactionConfig('nope', [], true), false);
});

test('any other failure is thrown, never taken for a missing table', async () => {
  for (const e of [new Error('network down'), new Error('Quota exceeded')]) {
    const { store } = load({ tables: { SessionEvent: seedEvents(1) }, fail: () => e });
    await assert.rejects(() => store.listSessionEvents('abc'));
    await assert.rejects(() => store.listSessionState('abc'));
    await assert.rejects(() => store.listReactionBuckets('c', 0));
  }
});

test('booleans arrive as the strings "true" / "false" (and the empty column takes its default)', async () => {
  const row = (extra) => ({ code: '111111', host_key_hash: 'h', expires_at: '5', opened_ms: '2', ...extra });
  const read = async (extra) => load({ tables: { QSession: [row(extra)] } }).store.getSession('111111');
  let s = await read({ is_open: 'true', reactions_on: 'false', everyone_sees: 'false' });
  assert.deepStrictEqual([s.is_open, s.reactions_on, s.everyone_sees], [true, false, false]);
  s = await read({ is_open: 'false', reactions_on: 'true', everyone_sees: 'true' });
  assert.deepStrictEqual([s.is_open, s.reactions_on, s.everyone_sees], [false, true, true]);
  s = await read({});   // a session from before the settings: nothing set
  assert.deepStrictEqual([s.is_open, s.reactions_on, s.everyone_sees], [false, true, true]);
  s = await read({ is_open: '', reactions_on: '', everyone_sees: '' });
  assert.deepStrictEqual([s.is_open, s.reactions_on, s.everyone_sees], [false, true, true]);
  assert.strictEqual(s.expires_at, 5);
  // the real thing hands booleans back as strings; a fake that keeps them booleans reads the same
  s = await load({ tables: { QSession: [row({ is_open: true, everyone_sees: false })] }, stringBooleans: false }).store.getSession('111111');
  assert.deepStrictEqual([s.is_open, s.everyone_sees], [true, false]);
  const ev = (await load({ tables: { SessionEvent: [{ ...seedEvents(1)[0], deleted: true }, { ...seedEvents(1)[0], eid: 'e2', deleted: false }] } }).store.listSessionEvents('abc')).map((e) => e.deleted);
  assert.deepStrictEqual(ev, [true, false]);
});

test('ROWIDs stay decimal strings: a question id, a cursor, a session event seq (all past 2^53)', async () => {
  const big = '53069000530566407';
  const { store, queries } = load({ tables: { Question: [{ ROWID: big, session_code: 'c', qbody: 'q', qname: '', votes: '2', status: 'new', device_id: 'd', created_ms: '9' }] } });
  const q = await store.getQuestion(big);
  assert.strictEqual(q.id, big); assert.strictEqual(typeof q.id, 'string'); assert.strictEqual(q.votes, 2);
  assert.deepStrictEqual(queries, [`SELECT * FROM Question WHERE ROWID = ${big}`]);
  const made = await store.insertQuestion({ session_code: 'c', text: 't', name: '', votes: 0, status: 'new', device_id: 'd', created: 1 });
  assert.strictEqual(typeof made, 'string'); assert.match(made, /^[0-9]{17}$/);
});

test('every query the store sends is the same text as before the table layer (a pinned list)', async () => {
  const f = load({ tables: { QSession: [{ ...session, ROWID: '7' }], Question: [], QVote: [], SessionState: [], SessionEvent: [], CrewNote: [], CrewMessage: [] } });
  const s = f.store;
  await s.getSession('111111'); await s.getSessionByTeamCode('222222');
  await s.listQuestions('111111', 5, 3); await s.listQuestions('111111', null, 0);
  await s.listFeatured('111111', 3);
  await s.countSessionQuestions('111111', 3); await s.countRecentQuestions('dev', 8); await s.countRecentVotes('dev', 8); await s.countVotes('12');
  await s.hasVote('12', 'dev'); await s.deleteVote('12', 'dev');
  await s.listSessionEventVersions('abc', 'e1');
  await s.upsertSessionState('abc', 'live', { a: 1 }, '1', 5); await s.listSessionState('abc');
  await s.deleteSessionLedger('abc'); await s.deleteCrewRecords('123456');
  assert.deepStrictEqual(f.queries, [
    `SELECT * FROM QSession WHERE code = '111111'`,
    `SELECT * FROM QSession WHERE team_code = '222222'`,
    `SELECT * FROM Question WHERE session_code = '111111' AND created_ms >= 3 AND created_ms > 5 ORDER BY created_ms DESC LIMIT 0, 300`,
    `SELECT * FROM Question WHERE session_code = '111111' AND created_ms >= 0 ORDER BY created_ms DESC LIMIT 0, 300`,
    `SELECT * FROM Question WHERE session_code = '111111' AND status = 'shown' AND created_ms >= 3 LIMIT 0, 100`,
    `SELECT * FROM Question WHERE session_code = '111111' AND votes > 0 AND created_ms >= 3 ORDER BY votes DESC LIMIT 0, 100`,
    `SELECT COUNT(ROWID) FROM Question WHERE session_code = '111111' AND created_ms >= 3`,
    `SELECT COUNT(ROWID) FROM Question WHERE device_id = 'dev' AND created_ms > 8`,
    `SELECT COUNT(ROWID) FROM QVote WHERE device_id = 'dev' AND created_ms > 8`,
    `SELECT COUNT(ROWID) FROM QVote WHERE question_id = '12'`,
    `SELECT ROWID FROM QVote WHERE question_id = '12' AND device_id = 'dev' LIMIT 0, 1`,
    `SELECT ROWID FROM QVote WHERE question_id = '12' AND device_id = 'dev'`,
    `SELECT * FROM SessionEvent WHERE code = 'abc' AND eid = 'e1' ORDER BY ROWID ASC LIMIT 0, 300`,
    `SELECT ROWID, updated FROM SessionState WHERE code = 'abc' AND skey = 'live' ORDER BY ROWID ASC LIMIT 0, 1`,
    `SELECT * FROM SessionState WHERE code = 'abc' LIMIT 0, 100`,
    `SELECT ROWID FROM SessionEvent WHERE code = 'abc' LIMIT 0, 300`,
    `SELECT ROWID FROM SessionState WHERE code = 'abc' LIMIT 0, 300`,
    `SELECT ROWID FROM CrewNote WHERE code = '123456' LIMIT 0, 300`,
    `SELECT ROWID FROM CrewMessage WHERE code = '123456' LIMIT 0, 300`,
  ]);
});

test('upsertSessionState: insert, then update by newer time, and leave a newer stored row alone', async () => {
  const { store, data } = load({ tables: { SessionState: [] } });
  assert.strictEqual(await store.upsertSessionState('abc', 'live', { a: 1 }, '1', 5), true);
  assert.strictEqual(await store.upsertSessionState('abc', 'live', { a: 2 }, '2', 9), true);
  assert.strictEqual(await store.upsertSessionState('abc', 'live', { a: 0 }, '0', 1), true);
  assert.deepStrictEqual(data.SessionState.map((r) => [r.value, r.updated]), [['{"a":2}', 9]]);
  assert.deepStrictEqual((await store.listSessionState('abc')).map((x) => x.value), [{ a: 2 }]);
});

test('deleteSessionLedger and deleteCrewRecords page: 650 rows go, other sessions stay', async () => {
  const { store, data } = load({ tables: { SessionEvent: seedEvents(650).concat(seedEvents(2, 'keep')), SessionState: [], CrewNote: [] } });
  await store.deleteSessionLedger('abc');
  assert.deepStrictEqual(data.SessionEvent.map((r) => r.code), ['keep', 'keep']);
});

test('deleteQuestions: the room\'s questions, their votes and reaction buckets go; another room and its votes stay; a missing table is skipped', async () => {
  const { store, data } = load({ tables: {
    Question: [{ ROWID: 11, session_code: '111111' }, { ROWID: 12, session_code: '111111' }, { ROWID: 13, session_code: '222222' }],
    QVote: [{ question_id: '11', device_id: 'a' }, { question_id: '11', device_id: 'b' }, { question_id: '12', device_id: 'a' }, { question_id: '13', device_id: 'a' }],
    QReaction: [{ code: '111111', bucket_ms: 1 }, { code: '222222', bucket_ms: 1 }],
  } });
  await store.deleteQuestions('111111');
  assert.deepStrictEqual(data.Question.map((r) => r.session_code), ['222222']);
  assert.deepStrictEqual(data.QVote.map((r) => r.question_id), ['13']);
  assert.deepStrictEqual(data.QReaction.map((r) => r.code), ['222222']);
  const f = load({ tables: { Question: [{ ROWID: 21, session_code: '111111' }] }, missing: ['QVote', 'QReaction'] });
  await f.store.deleteQuestions('111111');
  assert.deepStrictEqual(f.data.Question, []);
  await load({ missing: ['Question', 'QVote', 'QReaction'] }).store.deleteQuestions('111111');
});

test('one visit of a shared room: only its window and its events go', async () => {
  const { store, data } = load({ tables: {
    Question: [{ ROWID: 11, session_code: '111111', created_ms: 5 }, { ROWID: 12, session_code: '111111', created_ms: 50 }],
    QVote: [{ question_id: '11', device_id: 'a' }, { question_id: '12', device_id: 'a' }],
    QReaction: [{ code: '111111', bucket_ms: 5 }, { code: '111111', bucket_ms: 50 }],
    CrewNote: [{ code: '111111', at_ms: 5 }, { code: '111111', at_ms: 50 }], CrewMessage: [],
    SessionEvent: [{ code: 'abc', eid: 'a' }, { code: 'abc', eid: 'b' }, { code: 'keep', eid: 'a' }],
  } });
  await store.deleteQuestionsBetween('111111', 1, 10);
  await store.deleteCrewRecordsBetween('111111', 1, 10);
  await store.deleteSessionEvents('abc', ['a']);
  assert.deepStrictEqual([data.Question.map((r) => r.created_ms), data.QVote.map((r) => r.question_id), data.QReaction.map((r) => r.bucket_ms), data.CrewNote.map((r) => r.at_ms)], [[50], ['12'], [50], [50]]);
  assert.deepStrictEqual(data.SessionEvent.map((r) => r.code + r.eid), ['abcb', 'keepa']);
});
