'use strict';
// The account and library tables (DeviceLink, LibSession, LibAccess; docs/specs/accounts.md A8) behind one small interface, with the
// same fallback as the crew tables: a table that is not created in the console yet keeps its rows in this process's memory and says so
// (`stored: 'memory'`), so nothing breaks before the owner makes the tables. A restart then loses them.
//   makeLib({ backend, memory, warn, onWrite? }) -> { insert(table,row), select(table,where), update(table,id,patch), remove(table,id) }
// The backend (store.js `lib`) talks to the Data Store and throws an error with `missingTable: true` when the table or a column is missing.
// Production (`strict`) has no such fallback: the call throws {status 503, code 'not_ready'} and `onNotReady(isWrite)` marks the request
// (store-trouble.js), so nothing that was not saved is answered as saved. Reads of the OPTIONAL_READS tables still read as empty there.
// Rows are plain objects; every row has `id` (a Data Store ROWID as text, or 'm<n>' for a memory row). `where` is {column: value} equality.

function makeMemory() { return { tables: new Map(), seq: 0, warned: new Set() }; }

// Features added after the first tables: nothing there yet is an ordinary "none".
const OPTIONAL_READS = new Set(['CrewPlan', 'LibRender', 'LibSectionClip', 'ConnectionVault', 'ConnectionToken', 'YouTubeJob', 'OwnerNudge',
  'LabSession', 'LabPackage', 'LabAccess', 'LabGrant']);   // Lab (lab.js): until its tables are made, nobody has a Lab recording
// When the owner was last mailed: kept in memory by design when the table is not there (packages.js), in Production too.
const MEMORY_OK = new Set(['OwnerNudge']);
// Never in memory, on any server: a card kept by one instance alone would be lost. The route answers 503 itself (rooms-cards.js).
const NO_MEMORY = new Set(['RoomCard', 'RoomShare', 'RoomName']);

// withOnWrite(lib, onWrite) -> a lib whose every insert, update and remove tells onWrite(table, id, kind, rowOrPatch) once it has succeeded (the change feed,
// docs/plans one-truth B1: every write reaches changed). A remove reads the row first, so the listener still knows whose it was. A listener that throws
// or rejects never fails the write.
function withOnWrite(lib, onWrite) {
  if (!onWrite) return lib;
  const tell = (t, id, kind, v) => { try { Promise.resolve(onWrite(t, String(id), kind, v)).catch(() => {}); } catch (_) { /* never fails the write */ } };
  return {
    ...lib,
    async insert(t, row) { const r = await lib.insert(t, row); tell(t, r.id, 'insert', { ...row, id: r.id }); return r; },
    async update(t, id, patch) { const r = await lib.update(t, id, patch); tell(t, id, 'update', patch); return r; },
    async remove(t, id) {
      let row = null;
      try { row = (await lib.select(t, { id: String(id) }))[0] || null; } catch (_) { /* the write still goes */ }
      const r = await lib.remove(t, id);
      tell(t, id, 'remove', row || { id: String(id) });
      return r;
    },
  };
}

function makeLib({ backend, memory = makeMemory(), onWrite = null, strict = false, onNotReady = () => {}, warn = (t, e) => console.error(`accounts: Data Store table ${t} is missing or lacks a column (${e && e.message ? e.message : String(e)}); ${(strict && !MEMORY_OK.has(t)) || NO_MEMORY.has(t) ? 'nothing is saved there until it is created' : 'keeping its rows in memory only until it is created'}`) }) {
  const table = (t) => { if (!memory.tables.has(t)) memory.tables.set(t, new Map()); return memory.tables.get(t); };
  const isMem = (id) => /^m\d+$/.test(String(id));
  // Returns when the call may carry on without the table; throws otherwise.
  const missing = (t, e, write = true) => {
    if (!e || !e.missingTable) throw e;
    if (!memory.warned.has(t)) { memory.warned.add(t); warn(t, e); }
    if (NO_MEMORY.has(t)) throw Object.assign(new Error(`Data Store table ${t} is not ready`), { status: 503, code: 'not_ready', notReady: true, missingTable: true });
    if (!strict || MEMORY_OK.has(t) || (!write && OPTIONAL_READS.has(t))) return;
    onNotReady(write);
    throw Object.assign(new Error(`Data Store table ${t} is not ready`), { status: 503, code: 'not_ready', notReady: true, missingTable: true });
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
    if (!(where.id !== undefined && isMem(where.id))) { try { rows = await backend.select(t, where); } catch (e) { missing(t, e, false); } }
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
  return withOnWrite({ insert, select, update, remove }, onWrite);
}

module.exports = { makeLib, makeMemory, withOnWrite, OPTIONAL_READS };
