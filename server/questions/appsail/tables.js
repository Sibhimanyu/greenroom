'use strict';
// The table layer under store.js: the one place that knows the Data Store's habits, so the store reads as "what to ask", not "how to ask".
//
//   makeTables({ zcql, ds, warn })
//     .scan(table, whereSql, { order, max, select, retry, as })  -> rows | null
//     .count(table, whereSql)                                    -> number
//     .removeWhere(table, whereSql, { retry, as })               -> void
//     .insert(table, row, { retry, as })                         -> the stored row | false
//     .update(table, row, { retry, as })                         -> true | false
//     .remove(table, rowid, { retry, as })                       -> true | false
//     .query(zcqlString)                                         -> raw ZCQL rows ([{ Table: row }]); throws like the SDK
//     .table(name)                                               -> the SDK's own table handle; throws like the SDK
//   col.bool(v, dflt) / col.num(v) / col.rowid(v)                -> a column value read the way the Data Store hands it back
//
// What it hides (each used to be copied into store.js several times):
//  - Paging. ZCQL returns at most 300 rows a query, so a scan asks `LIMIT from, n` until a short page or `max` rows. The last page of a
//    capped scan asks only for what is left (`LIMIT 0, 50`), so a cap that is not a multiple of 300 is exact. `max` omitted = everything.
//  - A missing table or column. A read answers null (a write answers false) after `warn(table, e)`; `as` names the warning when it should
//    not be the table (a column added late). Every other error is thrown untouched: a network error or a quota is never "the table is missing".
//    A scan whose first page worked and a later one did not hands back the rows it has.
//  - `retry`: wait out a 429 with backoff (withRetry). Off unless a call asks, so a caller's timing is its own choice.
//  - String booleans and ROWIDs: ZCQL hands booleans back as 'true'/'false' and a ROWID as a decimal string (it is past 2^53, never a Number).
// Every ZCQL string sent is `SELECT <select> FROM <table>[ WHERE ..][ ORDER BY ..] LIMIT a, b` (or COUNT(ROWID)); whereSql and order come
// from the caller already checked (rules.js), nothing free-form is ever put in them.

const PAGE = 300;

// The Data Store refusing a column the table does not have yet (the columns are added by hand). The exact error shape is not
// documented in this repo, so this is conservative: only an error whose code or message talks about a column that is
// invalid, unknown or missing. Anything else (a network error, a quota, a bad value) is NOT this, and must not be swallowed.
function errorText(e) {
  try { return [e.code, e.errorCode, e.error_code, e.message, typeof e === 'string' ? e : '', e.response && e.response.data && JSON.stringify(e.response.data)].filter(Boolean).join(' '); } catch (_) { return null; }
}
// A bad VALUE ("invalid value for column x", too long, the wrong type) names a column too and is not a missing one: swallowing it would drop the write.
const BAD_VALUE = /INVALID_(\w+_)?VALUE|(invalid|incorrect|wrong|illegal)\s+(\w+\s+)?value|value\s+(for|of|in)\b.*\bcolumn|too\s+(long|large)|max(imum)?\s*length|exceed|data\s*-?type|duplicate|mandatory/i;
function isUnknownColumn(e) {
  if (!e) return false;
  const text = errorText(e);
  if (text === null || BAD_VALUE.test(text)) return false;
  return /INVALID_COLUMN|COLUMN_NOT_FOUND|UNKNOWN_COLUMN/i.test(text) ||
    (/column/i.test(text) && /(invalid|unknown|not\s+(found|exist|present|available)|no such|does\s*n[o']t\s+exist)/i.test(text));
}
// The Data Store refusing a table that does not exist yet (tables are made by hand in the console). Same conservative idea.
function isUnknownTable(e) {
  if (!e) return false;
  const text = errorText(e);
  if (text === null || BAD_VALUE.test(text)) return false;
  return /INVALID_TABLE|TABLE_NOT_FOUND|UNKNOWN_TABLE|NO_SUCH_TABLE/i.test(text) ||
    (/table/i.test(text) && /(invalid|unknown|not\s+(found|exist|present|available)|no such|does\s*n[o']t\s+exist)/i.test(text));
}
const isMissing = (e) => isUnknownTable(e) || isUnknownColumn(e);

// A 429 (too many requests) from the Data Store is waited out and tried again, a few times, with growing pauses. Anything else is thrown at once.
const isBusy = (e) => /\b429\b|too many requests|rate limit/i.test([e && e.code, e && e.statusCode, e && e.status, e && e.message].filter(Boolean).join(' '));
async function withRetry(fn, { tries = 4, pause = (ms) => new Promise((r) => setTimeout(r, ms)) } = {}) {
  for (let i = 0; ; i++) {
    try { return await fn(); } catch (e) {
      if (!isBusy(e) || i >= tries - 1) throw e;
      await pause(200 * 2 ** i + Math.floor(Math.random() * 100));
    }
  }
}

const col = {
  // true for true / 'true'; false for anything else; `dflt` when the column is empty (null, undefined, '': a row from before the column).
  bool: (v, dflt = false) => (v == null || v === '' ? dflt : (v === true || v === 'true')),
  num: (v) => Number(v) || 0,
  rowid: (v) => String(v),
};

function makeTables({ zcql, ds, warn = () => {} }) {
  const run = (retry, fn) => (retry ? withRetry(fn) : fn());
  const rowsOf = (raw, table) => (raw || []).map((r) => r[table]);

  // One page; null when the table or a column is missing (after warning).
  async function page(table, sql, { retry, as } = {}) {
    try { return rowsOf(await run(retry, () => zcql.executeZCQLQuery(sql)), table); } catch (e) {
      if (!isMissing(e)) throw e;
      warn(as || table, e);
      return null;
    }
  }

  // A write that answers `fallback` when the table or a column is missing.
  async function guarded(table, fn, { retry, as } = {}, fallback = false) {
    try { return await run(retry, fn); } catch (e) {
      if (!isMissing(e)) throw e;
      warn(as || table, e);
      return fallback;
    }
  }

  return {
    async scan(table, where, { order, max = Infinity, select = '*', retry, as } = {}) {
      const out = [];
      for (let from = 0; from < max; from += PAGE) {
        const n = Math.min(PAGE, max - from);
        const rows = await page(table, `SELECT ${select} FROM ${table}${where ? ` WHERE ${where}` : ''}${order ? ` ORDER BY ${order}` : ''} LIMIT ${from}, ${n}`, { retry, as });
        if (rows === null) return from === 0 ? null : out;
        out.push(...rows);
        if (rows.length < n) break;
      }
      return out;
    },
    async count(table, where) {
      const r = await zcql.executeZCQLQuery(`SELECT COUNT(ROWID) FROM ${table}${where ? ` WHERE ${where}` : ''}`);
      return col.num(Object.values(r[0][table])[0]);
    },
    // Delete every matching row, 300 a round (always from the front: the rows after it move up). A missing table ends it quietly.
    async removeWhere(table, where, { retry, as } = {}) {
      for (;;) {
        const rows = await page(table, `SELECT ROWID FROM ${table} WHERE ${where} LIMIT 0, ${PAGE}`, { retry, as });
        if (rows === null) return;
        for (const x of rows) await run(retry, () => ds.table(table).deleteRow(x.ROWID));
        if (rows.length < PAGE) return;
      }
    },
    insert: (table, row, opts) => guarded(table, () => ds.table(table).insertRow(row), opts),
    update: (table, row, opts) => guarded(table, async () => { await ds.table(table).updateRow(row); return true; }, opts),
    remove: (table, rowid, opts) => guarded(table, async () => { await ds.table(table).deleteRow(rowid); return true; }, opts),
    query: (sql) => zcql.executeZCQLQuery(sql),
    table: (name) => ds.table(name),
  };
}

module.exports = { makeTables, col, isUnknownColumn, isUnknownTable, isMissing, withRetry, PAGE };
