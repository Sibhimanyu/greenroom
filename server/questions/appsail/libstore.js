'use strict';
// The account and library tables (DeviceLink, LibSession, LibAccess; docs/specs/accounts.md A8) behind one small interface, with the
// same fallback as the crew tables: a table that is not created in the console yet keeps its rows in this process's memory and says so
// (`stored: 'memory'`), so nothing breaks before the owner makes the tables. A restart then loses them.
//   makeLib({ backend, memory, warn }) -> { insert(table,row), select(table,where), update(table,id,patch), remove(table,id) }
// The backend (store.js `lib`) talks to the Data Store and throws an error with `missingTable: true` when the table or a column is missing.
// Rows are plain objects; every row has `id` (a Data Store ROWID as text, or 'm<n>' for a memory row). `where` is {column: value} equality.

function makeMemory() { return { tables: new Map(), seq: 0, warned: new Set() }; }

function makeLib({ backend, memory = makeMemory(), warn = (t, e) => console.error(`accounts: Data Store table ${t} is missing or lacks a column (${e && e.message ? e.message : String(e)}); keeping its rows in memory only until it is created`) }) {
  const table = (t) => { if (!memory.tables.has(t)) memory.tables.set(t, new Map()); return memory.tables.get(t); };
  const isMem = (id) => /^m\d+$/.test(String(id));
  const missing = (t, e) => {
    if (!e || !e.missingTable) throw e;
    if (!memory.warned.has(t)) { memory.warned.add(t); warn(t, e); }
  };
  const matches = (row, where) => Object.entries(where || {}).every(([k, v]) => String(row[k]) === String(v));

  async function insert(t, row) {
    try { return { id: String(await backend.insert(t, row)), stored: 'datastore' }; } catch (e) { missing(t, e); }
    const id = 'm' + (++memory.seq);
    table(t).set(id, { ...row, id });
    return { id, stored: 'memory' };
  }
  async function select(t, where = {}) {
    let rows = [];
    if (!(where.id !== undefined && isMem(where.id))) { try { rows = await backend.select(t, where); } catch (e) { missing(t, e); } }
    for (const r of table(t).values()) if (matches(r, where)) rows.push({ ...r });
    return rows;
  }
  async function update(t, id, patch) {
    if (isMem(id)) { const r = table(t).get(String(id)); if (r) Object.assign(r, patch); return; }
    try { await backend.update(t, String(id), patch); } catch (e) { missing(t, e); }
  }
  async function remove(t, id) {
    if (isMem(id)) { table(t).delete(String(id)); return; }
    try { await backend.remove(t, String(id)); } catch (e) { missing(t, e); }
  }
  return { insert, select, update, remove };
}

module.exports = { makeLib, makeMemory };
