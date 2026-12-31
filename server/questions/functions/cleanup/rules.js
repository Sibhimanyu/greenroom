'use strict';
// The deciding parts of the nightly cleanup, pure so node:test covers them (server/questions/test/cleanup.test.js).
// A session is garbage once it expired more than a week ago; its Question and QVote rows go with it.

const KEEP_AFTER_EXPIRY_MS = 7 * 24 * 60 * 60 * 1000;
const BATCH = 300;           // ZCQL returns at most 300 rows per query
const DELETE_CHUNK = 100;    // ids per deleteRows call, well under the Data Store's bulk limit
const STOP_WHEN_LEFT_MS = 60 * 1000;   // leave a minute to close the job; tomorrow's run carries on

const cutoffMs = (now) => now - KEEP_AFTER_EXPIRY_MS;
const isCode = (c) => typeof c === 'string' && /^[0-9]{6}$/.test(c);
const isRowId = (x) => typeof x === 'string' && /^[0-9]{1,24}$/.test(String(x));

// Sessions whose expires_at is older than the cutoff (a row with no expires_at is never touched: its age is unknown).
function expiredSessionsQuery(now, limit = BATCH, offset = 0) {
  return `SELECT ROWID, code FROM QSession WHERE expires_at > 0 AND expires_at < ${Math.floor(cutoffMs(now))} LIMIT ${Math.floor(offset)}, ${limit}`;
}
// Every session that has ended, however recently: a room's (`anytime`) loses what nothing recorded at once, saved in a library or not.
function endedSessionsQuery(now, limit = BATCH, offset = 0) {
  return `SELECT ROWID, code, anytime FROM QSession WHERE expires_at > 0 AND expires_at < ${Math.floor(now)} LIMIT ${Math.floor(offset)}, ${limit}`;
}
function keptFlagQuery(code, limit = BATCH, offset = 0) {
  if (!isCode(code)) throw new Error('bad code');
  return `SELECT ROWID, kept FROM Question WHERE session_code = '${code}' LIMIT ${Math.floor(offset)}, ${limit}`;
}
// Is a session saved in somebody's library (LibSession, accounts.md A4)? Those keep their questions, notes and reactions.
function keptQuery(code) {
  if (!isCode(code)) throw new Error('bad code');
  return `SELECT ROWID FROM LibSession WHERE code = '${code}' LIMIT 0, 1`;
}
function questionsQuery(code, limit = BATCH) {
  if (!isCode(code)) throw new Error('bad code');
  return `SELECT ROWID FROM Question WHERE session_code = '${code}' LIMIT 0, ${limit}`;
}
function votesQuery(questionIds, limit = BATCH) {
  const ids = questionIds.map(String);
  if (!ids.length || !ids.every(isRowId)) throw new Error('bad ids');
  return `SELECT ROWID FROM QVote WHERE question_id IN (${ids.map((i) => `'${i}'`).join(', ')}) LIMIT 0, ${limit}`;
}

// The crew's notes and messages of a session (CrewNote, CrewMessage: one row per version, all carry `code`).
// QReaction (the audience's reaction buckets) is keyed by the same room code and goes with them.
const CREW_TABLES = ['CrewNote', 'CrewMessage', 'QReaction'];
// The session ledger (docs/specs/session-ledger.md): events and live state, also keyed by `code`.
const LEDGER_TABLES = ['SessionEvent', 'SessionState'];
// The ledger's `code` column holds the SESSION KEY: the QSession ROWID in base 36 (same as appsail/ledger-rules.js sessionKey), never the room code.
const isLedgerKey = (k) => /^[0-9a-z]{1,16}$/.test(String(k));
function sessionKey(rowId) { try { return /^[0-9]{1,20}$/.test(String(rowId)) ? BigInt(String(rowId)).toString(36) : ''; } catch (_) { return ''; } }
function crewRowsQuery(table, code, limit = BATCH) {
  const ledger = LEDGER_TABLES.includes(table);
  if (!CREW_TABLES.includes(table) && !ledger) throw new Error('bad crew query');
  if (!(ledger ? isLedgerKey(code) : isCode(code))) throw new Error('bad crew query');
  return `SELECT ROWID FROM ${table} WHERE code = '${code}' LIMIT 0, ${limit}`;
}
// A table or column that was never created by hand (Development before the tables exist): nothing to delete there, not a failure.
function isMissingTable(e) {
  let text = '';
  try { text = [e && e.code, e && e.errorCode, e && e.message, typeof e === 'string' ? e : ''].filter(Boolean).join(' '); } catch (_) { return false; }
  return /INVALID_TABLE|TABLE_NOT_FOUND|UNKNOWN_TABLE|INVALID_COLUMN|COLUMN_NOT_FOUND|UNKNOWN_COLUMN/i.test(text) ||
    (/(table|column)/i.test(text) && /(invalid|unknown|not\s+(found|exist|present|available)|no such|does\s*n[o']t\s+exist)/i.test(text));
}

function chunk(list, size = DELETE_CHUNK) {
  const out = [];
  for (let i = 0; i < list.length; i += size) out.push(list.slice(i, i + size));
  return out;
}

const shouldContinue = (remainingMs) => remainingMs > STOP_WHEN_LEFT_MS;

module.exports = { KEEP_AFTER_EXPIRY_MS, BATCH, DELETE_CHUNK, cutoffMs, expiredSessionsQuery, endedSessionsQuery, keptFlagQuery, keptQuery, questionsQuery, votesQuery, crewRowsQuery, isMissingTable, CREW_TABLES, LEDGER_TABLES, sessionKey, isLedgerKey, chunk, shouldContinue, isCode, isRowId };
