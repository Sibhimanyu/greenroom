'use strict';
const { guard } = require('./schema-guard');
const { SCHEMA } = require('../appsail/schema');
// An in-memory Catalyst Data Store for tests: the `zcql` and `ds` halves makeTables() takes. It reads the same ZCQL the store sends
// (`SELECT <cols>|COUNT(ROWID) FROM T [WHERE a = 'x' AND n > 3] [ORDER BY c ASC|DESC] [LIMIT from, n]`), so paging, ordering and the
// exact query strings are all under test. Like the real thing: ROWIDs are decimal strings, booleans come back as 'true'/'false' strings,
// a query returns at most 300 rows, and a table that is not there throws INVALID_TABLE_NAME.
const { makeTables } = require('../appsail/tables');

function cmp(a, b) { return a < b ? -1 : a > b ? 1 : 0; }
const keyOf = (col, v) => (col === 'ROWID' ? BigInt(v) : v);

function makeFakeDatastore({ tables = {}, missing = [], missingColumns = {}, stringBooleans = true, firstRowid = 53069000530566000n, fail, unique = { RoomName: ['name'] } } = {}) {
  const data = {};
  let next = firstRowid;
  for (const [name, rows] of Object.entries(tables)) data[name] = rows.map((r) => ({ ...r, ROWID: r.ROWID === undefined ? String(++next) : String(r.ROWID) }));
  const gone = new Set(missing);
  const queries = [];
  const ops = [];
  const need = (t) => { if (gone.has(t)) throw new Error(`INVALID_TABLE_NAME ${t}`); return (data[t] = data[t] || []); };
  const out = (r) => (stringBooleans ? Object.fromEntries(Object.entries(r).map(([k, v]) => [k, typeof v === 'boolean' ? String(v) : v])) : { ...r });

  function test(row, clause) {
    const inn = /^(\w+) IN \((.+)\)$/.exec(clause);
    if (inn) return inn[2].split(',').map((x) => x.trim().replace(/^'|'$/g, '')).includes(String(row[inn[1]]));
    const m = /^(\w+) (=|>=|>|<=|<) (.+)$/.exec(clause);
    if (!m) throw new Error('fake: cannot read ' + clause);
    const [, col, op, raw] = m;
    const want = /^'.*'$/.test(raw) ? raw.slice(1, -1) : raw;
    const have = row[col];
    if (have === undefined) return false;
    const a = col === 'ROWID' ? BigInt(have) : (/^'/.test(raw) ? String(have) : Number(have));
    const b = col === 'ROWID' ? BigInt(want) : (/^'/.test(raw) ? want : Number(want));
    const c = cmp(a, b);
    return op === '=' ? c === 0 : op === '>' ? c > 0 : op === '>=' ? c >= 0 : op === '<' ? c < 0 : c <= 0;
  }

  const zcql = {
    async executeZCQLQuery(q) {
      queries.push(q);
      if (fail) { const e = fail(q); if (e) throw e; }
      const m = /^SELECT (.+?) FROM (\w+)(?: WHERE (.+?))?(?: ORDER BY (\w+) (ASC|DESC))?(?: LIMIT (\d+), (\d+))?$/.exec(q);
      if (!m) throw new Error('fake: cannot read ' + q);
      const [, cols, table, where, orderCol, dir, from, n] = m;
      for (const c of missingColumns[table] || []) if (new RegExp(`\\b${c}\\b`).test(q)) throw new Error(`Invalid column name ${c}`);
      let rows = need(table).filter((r) => (where ? where.split(' AND ').every((c) => test(r, c)) : true));
      if (/^COUNT\(/.test(cols)) return [{ [table]: { 'COUNT(ROWID)': String(rows.length) } }];
      if (orderCol) rows = rows.slice().sort((a, b) => (dir === 'DESC' ? -1 : 1) * cmp(keyOf(orderCol, a[orderCol]), keyOf(orderCol, b[orderCol])));
      const lo = from === undefined ? 0 : Number(from);
      const size = Math.min(n === undefined ? 300 : Number(n), 300);
      rows = rows.slice(lo, lo + size);
      const keep = cols === '*' ? null : cols.split(',').map((c) => c.trim());
      return rows.map((r) => ({ [table]: out(keep ? Object.fromEntries(keep.map((k) => [k, r[k]])) : r) }));
    },
  };
  const ds = {
    table: (name) => ({
      async insertRow(row) {
        guard(name, row);
        ops.push(['insert', name, row]);
        const rows = need(name);
        for (const c of missingColumns[name] || []) if (c in row) throw new Error(`Invalid column name ${c}`);
        for (const c of unique[name] || []) if (rows.some((r) => r[c] === row[c])) throw new Error(`Duplicate value for ${c} column`);
        const stored = { ...row, ROWID: String(++next) };
        rows.push(stored);
        return out(stored);
      },
      async updateRow(row) {
        guard(name, row);
        ops.push(['update', name, row]);
        for (const c of missingColumns[name] || []) if (c in row) throw new Error(`Invalid column name ${c}`);
        const hit = need(name).find((r) => r.ROWID === String(row.ROWID));
        if (hit) Object.assign(hit, row, { ROWID: hit.ROWID });
        return hit ? out(hit) : null;
      },
      // The columns the console has: every declared one, without those a test says are missing.
      async getAllColumns() {
        need(name);
        return (SCHEMA[name] || []).filter((c) => !(missingColumns[name] || []).includes(c)).map((c) => ({ column_name: c }));
      },
      async deleteRow(id) {
        ops.push(['delete', name, id]);
        data[name] = need(name).filter((r) => r.ROWID !== String(id));
      },
    }),
  };
  return { zcql, ds, data, queries, ops, gone };
}

// The store's table layer over that fake, with a warn that records.
function fakeTables(opts) {
  const fake = makeFakeDatastore(opts);
  const warned = [];
  const tables = makeTables({ zcql: fake.zcql, ds: fake.ds, warn: (table, e) => warned.push(table) });
  return { ...fake, tables, warned };
}

// n rows for a table: row(i) -> the row.
const rowsOf = (n, row) => Array.from({ length: n }, (_, i) => row(i));

module.exports = { makeFakeDatastore, fakeTables, rowsOf };
