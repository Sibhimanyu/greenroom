'use strict';
const test = require('node:test');
const assert = require('node:assert');
const { makeTables, col, PAGE } = require('../appsail/tables');
const { fakeTables, makeFakeDatastore, rowsOf } = require('./fake-datastore');

const ev = (n) => rowsOf(n, (i) => ({ code: 'k', seq: i, n: i }));
const missing = (table) => new Error(`INVALID_TABLE_NAME ${table}`);

test('scan: a short table is one query', async () => {
  const f = fakeTables({ tables: { T: ev(5) } });
  assert.strictEqual((await f.tables.scan('T', `code = 'k'`, { order: 'seq ASC' })).length, 5);
  assert.deepStrictEqual(f.queries, [`SELECT * FROM T WHERE code = 'k' ORDER BY seq ASC LIMIT 0, 300`]);
});

test('scan: 301 rows is two pages, 601 is three, and the rows come back in order, each once', async () => {
  for (const [n, pages] of [[300, 2], [301, 2], [600, 3], [601, 3]]) {
    const f = fakeTables({ tables: { T: ev(n) } });
    const rows = await f.tables.scan('T', `code = 'k'`, { order: 'seq ASC' });
    assert.deepStrictEqual(rows.map((r) => r.seq), ev(n).map((r) => r.seq), `${n} rows`);
    assert.deepStrictEqual(f.queries, [0, 300, 600].slice(0, pages).map((from) => `SELECT * FROM T WHERE code = 'k' ORDER BY seq ASC LIMIT ${from}, 300`), `${n} rows`);
  }
});

test('scan: max caps the rows and the last page asks only for what is left', async () => {
  let f = fakeTables({ tables: { T: ev(900) } });
  assert.strictEqual((await f.tables.scan('T', `code = 'k'`, { order: 'seq ASC', max: 600 })).length, 600);
  assert.deepStrictEqual(f.queries, [`SELECT * FROM T WHERE code = 'k' ORDER BY seq ASC LIMIT 0, 300`, `SELECT * FROM T WHERE code = 'k' ORDER BY seq ASC LIMIT 300, 300`]);
  f = fakeTables({ tables: { T: ev(900) } });
  assert.strictEqual((await f.tables.scan('T', `code = 'k'`, { max: 650 })).length, 650);
  assert.deepStrictEqual(f.queries.slice(-1), [`SELECT * FROM T WHERE code = 'k' LIMIT 600, 50`]);
  f = fakeTables({ tables: { T: ev(900) } });
  assert.strictEqual((await f.tables.scan('T', `code = 'k'`, { max: 50 })).length, 50);
  assert.deepStrictEqual(f.queries, [`SELECT * FROM T WHERE code = 'k' LIMIT 0, 50`]);
  f = fakeTables({ tables: { T: ev(900) } });
  assert.deepStrictEqual(await f.tables.scan('T', `code = 'k'`, { max: 0 }), []);
  assert.deepStrictEqual(f.queries, []);
});

test('scan: no where, a named select, and a table that is not there', async () => {
  const f = fakeTables({ tables: { T: ev(2) }, missing: ['Gone'] });
  assert.deepStrictEqual((await f.tables.scan('T', '', { select: 'ROWID, seq', max: 1 })).map((r) => Object.keys(r)), [['ROWID', 'seq']]);
  assert.deepStrictEqual(f.queries, ['SELECT ROWID, seq FROM T LIMIT 0, 1']);
  assert.strictEqual(await f.tables.scan('Gone', `code = 'k'`), null);
  assert.deepStrictEqual(f.warned, ['Gone']);
});

test('scan: a missing column is also "missing"; the warning can be named by `as`', async () => {
  const f = fakeTables({ tables: { T: ev(2) }, missingColumns: { T: ['extra'] } });
  assert.strictEqual(await f.tables.scan('T', `extra = 'x'`, { as: 'T.extra' }), null);
  assert.deepStrictEqual(f.warned, ['T.extra']);
});

test('scan: any other failure is thrown, not swallowed', async () => {
  for (const e of [new Error('network down'), new Error('Quota exceeded'), 'boom']) {
    const f = fakeTables({ tables: { T: ev(2) }, fail: () => e });
    await assert.rejects(() => f.tables.scan('T', `code = 'k'`));
    assert.deepStrictEqual(f.warned, []);
  }
});

test('scan: a table that goes missing after the first page hands back the rows it has', async () => {
  const f = fakeTables({ tables: { T: ev(400) }, fail: (q) => (/LIMIT 300,/.test(q) ? missing('T') : null) });
  assert.strictEqual((await f.tables.scan('T', `code = 'k'`)).length, 300);
});

test('scan: a 429 is waited out only when the call asks for retry', async () => {
  let busy = 1;
  const f = fakeTables({ tables: { T: ev(3) }, fail: () => (busy-- > 0 ? Object.assign(new Error('x'), { code: 'TOO_MANY_REQUESTS', message: 'HTTP 429' }) : null) });
  await assert.rejects(() => f.tables.scan('T', `code = 'k'`));
  busy = 1;
  assert.strictEqual((await f.tables.scan('T', `code = 'k'`, { retry: true })).length, 3);
});

test('count: the exact string, as a number', async () => {
  const f = fakeTables({ tables: { T: ev(7) } });
  assert.strictEqual(await f.tables.count('T', `code = 'k' AND seq > 3`), 3);
  assert.deepStrictEqual(f.queries, [`SELECT COUNT(ROWID) FROM T WHERE code = 'k' AND seq > 3`]);
});

test('removeWhere: 650 rows go in rounds of 300 from the front, the other rows stay', async () => {
  const f = fakeTables({ tables: { T: ev(650).concat([{ code: 'other', seq: 0 }]) } });
  await f.tables.removeWhere('T', `code = 'k'`);
  assert.deepStrictEqual(f.data.T.map((r) => r.code), ['other']);
  assert.deepStrictEqual(f.queries, Array(3).fill(`SELECT ROWID FROM T WHERE code = 'k' LIMIT 0, 300`));
});

test('removeWhere: a missing table ends quietly; other failures are thrown', async () => {
  const f = fakeTables({ missing: ['Gone'] });
  await f.tables.removeWhere('Gone', `code = 'k'`);
  assert.deepStrictEqual(f.warned, ['Gone']);
  const g = fakeTables({ tables: { T: ev(2) }, fail: () => new Error('network down') });
  await assert.rejects(() => g.tables.removeWhere('T', `code = 'k'`));
});

test('insert / update / remove: false for a missing table or column, the row or true otherwise, anything else thrown', async () => {
  const f = fakeTables({ tables: { T: [] }, missing: ['Gone'], missingColumns: { T: ['extra'] } });
  const row = await f.tables.insert('T', { code: 'k' });
  assert.strictEqual(row.code, 'k'); assert.match(row.ROWID, /^[0-9]{17}$/);
  assert.strictEqual(await f.tables.update('T', { ROWID: row.ROWID, code: 'j' }), true);
  assert.strictEqual(f.data.T[0].code, 'j');
  assert.strictEqual(await f.tables.remove('T', row.ROWID), true);
  assert.strictEqual(f.data.T.length, 0);
  assert.strictEqual(await f.tables.insert('Gone', {}), false);
  assert.strictEqual(await f.tables.update('Gone', { ROWID: '1' }), false);
  assert.strictEqual(await f.tables.remove('Gone', '1'), false);
  assert.strictEqual(await f.tables.insert('T', { extra: 1 }, { as: 'T.extra' }), false);
  assert.deepStrictEqual(f.warned, ['Gone', 'Gone', 'Gone', 'T.extra']);
  const bad = makeTables({ zcql: {}, ds: { table: () => ({ insertRow: async () => { throw new Error('network down'); } }) } });
  await assert.rejects(() => bad.insert('T', {}));
});

test('table() and query() are the SDK untouched: a missing table throws', async () => {
  const f = fakeTables({ missing: ['Gone'] });
  await assert.rejects(() => f.tables.query('SELECT * FROM Gone LIMIT 0, 1'), /INVALID_TABLE_NAME/);
  await assert.rejects(() => f.tables.table('Gone').insertRow({}), /INVALID_TABLE_NAME/);
});

test('col.bool: the strings the Data Store hands back, and the default for an empty column', () => {
  assert.strictEqual(col.bool(true, false), true);
  assert.strictEqual(col.bool('true', false), true);
  assert.strictEqual(col.bool(false, true), false);
  assert.strictEqual(col.bool('false', true), false);
  assert.strictEqual(col.bool('0', true), false);
  for (const empty of [null, undefined, '']) { assert.strictEqual(col.bool(empty, true), true); assert.strictEqual(col.bool(empty, false), false); assert.strictEqual(col.bool(empty), false); }
});

test('col.num and col.rowid', () => {
  assert.strictEqual(col.num('42'), 42); assert.strictEqual(col.num(null), 0); assert.strictEqual(col.num('x'), 0); assert.strictEqual(col.num(undefined), 0);
  assert.strictEqual(col.rowid('53069000530566407'), '53069000530566407');
  assert.strictEqual(col.rowid(12), '12');
  assert.strictEqual(PAGE, 300);
});
