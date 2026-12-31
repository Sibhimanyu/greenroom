'use strict';
// The Data Store behind core.js's `store` interface (tables QSession,
// Question, QVote, QReaction; and CrewNote, CrewMessage for the crew's notes and messages). Every value that goes into a ZCQL string has already been
// checked by rules.js (codes, digit-only ids, device ids from a safe alphabet,
// integers), so nothing free-form is ever interpolated. Free text goes in
// through insertRow, never through a query.

const catalyst = require('zcatalyst-sdk-node');
const LR = require('./ledger-rules');
const { makeTables, col, isUnknownColumn, isUnknownTable, isMissing, withRetry } = require('./tables');

// The crew tables may not exist yet (Development before they are made, or a column added late): the record is then kept in
// memory only and the server says so (`stored: "memory"`). Logged once per table so the log is not flooded.
const warned = new Set();
function warnOnce(table, e) {
  if (warned.has(table)) return;
  warned.add(table);
  console.error(`crew records: Data Store table ${table} is missing or lacks a column (${e && e.message ? e.message : String(e)}); keeping its records in memory only until it is created`);
}
function parseReactions(v) {
  try { const o = typeof v === 'string' && v ? JSON.parse(v) : null; return o && typeof o === 'object' && !Array.isArray(o) ? o : {}; } catch (_) { return {}; }
}

// The account and library tables (accounts.md A8). A missing table or column becomes an error libstore.js knows how to absorb.
const LIB_TABLES = ['DeviceLink', 'LibSession', 'LibAccess', 'WorkDriveLink', 'LibPackage', 'LibVersion', 'ConnectionVault', 'ConnectionToken', 'YouTubeJob', 'LibGrant', 'LibRender', 'CrewPlan', 'CrewInvite', 'LibSectionClip', 'OwnerNudge', 'LibAnyLink', 'RoomCard', 'RoomShare', 'RoomName'];
const LIB_SAFE = /^[A-Za-z0-9@._+:\-]{0,254}$/;   // ':' is there for a roomless session's key ('l:<key>'): a lookup by it used to throw, so the change feed never reached those rows
function libError(e) { return isMissing(e) ? Object.assign(new Error(e && e.message ? e.message : 'table missing'), { missingTable: true }) : e; }

// The store is made from a table layer, so a test can hand it an in-memory one (test/fake-tables.js). Nothing here touches the SDK.
function storeFor(req) {
  const app = catalyst.initialize(req, { scope: 'admin' });
  return makeStore(makeTables({ zcql: app.zcql(), ds: app.datastore(), warn: warnOnce }));
}

function makeStore(t) {
  const num = col.num;
  const flat = (rows, table) => (rows || []).map((r) => r[table]);

  // The row a crew record is stored as (CrewNote or CrewMessage).
  function crewRow(code, item) {
    const r = item.record;
    const base = { code, seq: r.seq, rid: r.id, cid: item.cid || '', cid_by: item.cidBy || '', session_key_hash: item.keyHash || '' };
    if (r.kind === 'note') {
      return {
        ...base, by_id: r.by.id, by_name: r.by.name, by_role: r.by.role, body: r.text, at_ms: r.at,
        take_s: r.take == null ? -1 : r.take, edited_ms: r.editedAt == null ? 0 : r.editedAt, deleted: r.deleted === true,
        reactions: JSON.stringify(r.reactions || {}),
        // end_s (seconds, a section's end) only when there is one: a Data Store without the column keeps every ordinary note working.
        ...(r.takeEnd == null ? {} : { end_s: r.takeEnd }),
      };
    }
    return { ...base, from_id: r.from.id, from_name: r.from.name, from_role: r.from.role, to_id: r.to, body: r.text, at_ms: r.at };
  }

  const session = (r) => r && ({
    code: r.code, team_code: r.team_code || '', host_key_hash: r.host_key_hash, title: r.title || '',
    is_open: col.bool(r.is_open, false), expires_at: num(r.expires_at), opened_ms: num(r.opened_ms), id: r.ROWID,
    // Never set (a session from before the setting, or the column not added yet): today's behaviour, everyone sees.
    reaction_set: r.reaction_set || '', reactions_on: col.bool(r.reactions_on, true),
    everyone_sees: col.bool(r.everyone_sees, true),
    // A room that takes questions before anything records (core.js). Nothing is added for any other session.
    ...(r.anytime ? { anytime: true, ...(r.anytime === 'off' ? { questionsOff: true } : {}) } : {}),
  });
  const question = (r) => ({
    id: col.rowid(r.ROWID), session_code: r.session_code, text: r.qbody || '', name: r.qname || '',
    votes: num(r.votes), status: r.status, device_id: r.device_id, created: num(r.created_ms), reply: r.reply || '',
    // A text column, so that no default can mark a question: only 'no' is not kept. Empty is every question from before it, and every
    // everyday one.
    ...(r.kept === 'no' ? { kept: false } : {}),
  });

  return {
    async getSession(code) {
      const rows = await t.query(`SELECT * FROM QSession WHERE code = '${code}'`);
      return rows.length ? session(rows[0].QSession) : null;
    },
    // Throws while the team_code column does not exist (team.js then falls back to the legacy one-code lookup).
    async getSessionByTeamCode(code) {
      const rows = await t.query(`SELECT * FROM QSession WHERE team_code = '${code}'`);
      return rows.length ? session(rows[0].QSession) : null;
    },
    // A room's permanent address (guests.js). The id is checked to be 32 hex characters before it gets here.
    async createGuestRoom(row) { await t.table('GuestRoom').insertRow(row); },
    async getGuestRoom(id) {
      const rows = await t.query(`SELECT * FROM GuestRoom WHERE room_id = '${id}'`);
      const r = rows.length ? rows[0].GuestRoom : null;
      return r && { id: r.ROWID, host_key_hash: r.host_key_hash, used_ms: Number(r.used_ms || r.created_ms || 0), retired: col.bool(r.retired, false) };
    },
    async touchGuestRoom(id, now) {
      const found = await this.getGuestRoom(id);
      if (found) await t.table('GuestRoom').updateRow({ ROWID: found.id, used_ms: now });
    },
    async retireGuestRoom(id) {
      const found = await this.getGuestRoom(id);
      if (found) await t.table('GuestRoom').updateRow({ ROWID: found.id, retired: true });
    },
    // For the cleanup job: [{id, room_id}] of rooms retired, or not opened since `before`.
    async staleGuestRooms(before, max) {
      const n = Math.max(1, Math.min(200, Number(max) || 0));
      const rows = await t.query(`SELECT * FROM GuestRoom WHERE retired = true OR used_ms < ${Math.floor(Number(before) || 0)} LIMIT ${n}`);
      return rows.map((r) => ({ id: r.GuestRoom.ROWID, room_id: r.GuestRoom.room_id }));
    },
    async deleteGuestRoom(rowId) { await t.table('GuestRoom').deleteRow(rowId); },
    async endSession(code, now) {
      const s = await this.getSession(code);
      if (s) await t.table('QSession').updateRow({ ROWID: s.id, expires_at: now });
    },
    // False when the new columns are not there yet: the session is made without them (the one code does both jobs).
    async createSession(s) {
      try { await t.table('QSession').insertRow(s); return true; } catch (e) {
        // Only a missing column falls back (to the shape without the new ones). Any other failure is a failure: a session
        // quietly made without `everyone_sees` would be public.
        if (!isUnknownColumn(e)) throw e;
        const { team_code, everyone_sees, ...legacy } = s;
        await t.table('QSession').insertRow(legacy);
        return false;
      }
    },
    async setTeamCode(code, teamCode) {
      const s = await this.getSession(code);
      if (s) await t.table('QSession').updateRow({ ROWID: s.id, team_code: teamCode });
    },
    async setTitle(code, title) {
      const s = await this.getSession(code);
      if (s) await t.table('QSession').updateRow({ ROWID: s.id, title });
    },
    // Audience reactions (stage-mode.md S9). QSession columns reaction_set (text, JSON array of 5 emoji) and reactions_on (boolean),
    // table QReaction (code, bucket_ms, take_s (-1 = none), counts (JSON text)): all made by hand in the console. False when a
    // column or the table is missing: the caller keeps the value in memory only.
    async setReactionConfig(code, set, on) {
      const s = await this.getSession(code);
      if (!s) return false;
      return t.update('QSession', { ROWID: s.id, reaction_set: JSON.stringify(set), reactions_on: on }, { as: 'QSession.reaction_set' });
    },
    async insertReactionBucket(code, b) {
      return !!(await t.insert('QReaction', { code, bucket_ms: b.t, take_s: b.take == null ? -1 : Math.floor(b.take), counts: JSON.stringify(b.take_no != null ? { ...b.counts, '#n': b.take_no } : b.counts) }));
    },
    async listReactionBuckets(code, afterMs) {
      const rows = (await t.scan('QReaction', `code = '${code}' AND bucket_ms > ${Math.floor(num(afterMs))}`, { order: 'bucket_ms ASC', max: 600 })) || [];
      // take_no rides in the counts JSON under '#n' (no column for it: the Data Store is changed by hand).
      return rows.map((x) => {
        const { '#n': n, ...counts } = parseReactions(x.counts);
        return { t: num(x.bucket_ms), take: x.take_s == null || x.take_s === '' || num(x.take_s) < 0 ? null : num(x.take_s), ...(Number.isInteger(n) && n > 0 ? { take_no: n } : {}), counts };
      });
    },
    async extendSession(code, expiresAt) {
      const s = await this.getSession(code);
      if (s) await t.table('QSession').updateRow({ ROWID: s.id, expires_at: expiresAt });
    },
    // `anytime`: undefined (every everyday session: the column is not touched), 'on', 'off' (a room's Questions switched off) or '' (none).
    async openSession(code, openedMs, expiresAt, anytime) {
      const s = await this.getSession(code);
      if (s) await t.table('QSession').updateRow({ ROWID: s.id, is_open: true, opened_ms: openedMs, expires_at: expiresAt, ...(anytime === undefined ? {} : { anytime }) });
    },
    // Both columns for questions asked before anything records are there (added by hand: QSession.anytime, Question.kept).
    async keepsAnytime() {
      return (await t.scan('QSession', null, { max: 1, select: 'anytime', as: 'QSession.anytime' })) !== null
        && (await t.scan('Question', null, { max: 1, select: 'kept', as: 'Question.kept' })) !== null;
    },
    async setKept(id) {
      await t.table('Question').updateRow({ ROWID: id, kept: 'yes' });
    },
    // The questions of a room that nothing recorded (kept = 'no'), with their votes. Nothing else is touched.
    async deleteUnkept(code) {
      const rows = (await t.scan('Question', `session_code = '${code}'`, { select: 'ROWID, kept', as: 'Question.kept', retry: true })) || [];
      const gone = rows.filter((r) => r.kept === 'no');
      for (const r of gone) {
        await t.removeWhere('QVote', `question_id = '${col.rowid(r.ROWID)}'`, { retry: true });
        await t.remove('Question', r.ROWID, { retry: true });
      }
      return gone.length;
    },
    // Rooms' sessions that expired after `since`: the sweep that deletes what they did not keep (server-app.js).
    async listEndedAnytime(since, now) {
      const rows = (await t.scan('QSession', `expires_at > ${Math.floor(since)} AND expires_at < ${Math.floor(now)}`, { select: 'code, anytime', as: 'QSession.anytime' })) || [];
      return rows.filter((r) => r.anytime).map((r) => r.code);
    },
    async closeSession(code) {
      const s = await this.getSession(code);
      if (s) await t.table('QSession').updateRow({ ROWID: s.id, is_open: false });
    },
    async getQuestion(id) {
      const rows = await t.query(`SELECT * FROM Question WHERE ROWID = ${id}`);
      return rows.length ? question(rows[0].Question) : null;
    },
    // openedMs: only this visit's questions (created_ms >= opened_ms), S12.8.
    async listQuestions(code, sinceMs, openedMs) {
      const since = Number.isFinite(sinceMs) && sinceMs !== null ? ` AND created_ms > ${Math.floor(sinceMs)}` : '';
      const visit = ` AND created_ms >= ${Math.floor(num(openedMs))}`;
      const rows = await t.query(`SELECT * FROM Question WHERE session_code = '${code}'${visit}${since} ORDER BY created_ms DESC LIMIT 0, 300`);
      return flat(rows, 'Question').map(question);
    },
    // What must stay visible however many questions arrive: everything shown,
    // and the 100 most upvoted.
    async listFeatured(code, openedMs) {
      const visit = ` AND created_ms >= ${Math.floor(num(openedMs))}`;
      const shown = await t.query(`SELECT * FROM Question WHERE session_code = '${code}' AND status = 'shown'${visit} LIMIT 0, 100`);
      const top = await t.query(`SELECT * FROM Question WHERE session_code = '${code}' AND votes > 0${visit} ORDER BY votes DESC LIMIT 0, 100`);
      return flat(shown, 'Question').concat(flat(top, 'Question')).map(question);
    },
    async countSessionQuestions(code, openedMs) {
      return t.count('Question', `session_code = '${code}' AND created_ms >= ${Math.floor(num(openedMs))}`);
    },
    async insertQuestion(q) {
      const row = await t.table('Question').insertRow({
        session_code: q.session_code, qbody: q.text, qname: q.name, votes: q.votes,
        status: q.status, device_id: q.device_id, created_ms: q.created,
        ...(q.kept === undefined ? {} : { kept: q.kept ? 'yes' : 'no' }),
      });
      return col.rowid(row.ROWID);
    },
    async setStatus(id, status) {
      await t.table('Question').updateRow({ ROWID: id, status });
    },
    async setReply(id, reply) {
      await t.table('Question').updateRow({ ROWID: id, reply });
    },
    async setText(id, text) {
      await t.table('Question').updateRow({ ROWID: id, qbody: text });
    },
    async setEveryoneSees(code, on) {
      const s = await this.getSession(code);
      if (s) await t.table('QSession').updateRow({ ROWID: s.id, everyone_sees: on });
    },
    async deleteVote(questionId, deviceId) {
      const r = await t.query(`SELECT ROWID FROM QVote WHERE question_id = '${questionId}' AND device_id = '${deviceId}'`);
      for (const row of flat(r, 'QVote')) await t.table('QVote').deleteRow(row.ROWID);
    },
    async countRecentQuestions(deviceId, sinceMs) {
      return t.count('Question', `device_id = '${deviceId}' AND created_ms > ${Math.floor(sinceMs)}`);
    },
    async countRecentVotes(deviceId, sinceMs) {
      return t.count('QVote', `device_id = '${deviceId}' AND created_ms > ${Math.floor(sinceMs)}`);
    },
    async hasVote(questionId, deviceId) {
      const r = await t.query(`SELECT ROWID FROM QVote WHERE question_id = '${questionId}' AND device_id = '${deviceId}' LIMIT 0, 1`);
      return r.length > 0;
    },
    async insertVote(v) {
      await t.table('QVote').insertRow({ question_id: v.question_id, device_id: v.device_id, created_ms: v.created });
    },
    async countVotes(questionId) {
      return t.count('QVote', `question_id = '${questionId}'`);
    },
    async setVotes(id, votes) {
      await t.table('Question').updateRow({ ROWID: id, votes });
    },

    // ---- Crew records (docs/specs/crew-catalyst-sync.md K4.1). Tables CrewNote and CrewMessage, made by hand in the console
    // (never run yet). One row per VERSION of a record: an edit or a delete is another row with the same rid and a higher seq.
    // `code` is checked by the caller (digits); every number is an integer; free text only goes in through insertRow.
    // CrewNote:    code, seq, rid, cid, cid_by, session_key_hash, by_id, by_name, by_role, body, at_ms, take_s (-1 = none), end_s (OPTIONAL bigint: a section's end in seconds; only written when a note has one), edited_ms (0 = never), deleted, reactions (JSON text)
    // CrewMessage: code, seq, rid, cid, cid_by, session_key_hash, from_id, from_name, from_role, to_id, body, at_ms
    // Returns true when stored, false when the table or a column is missing (the caller keeps the record in memory only).
    async insertCrewRecord(code, item) {
      const r = item.record;
      const table = r.kind === 'note' ? 'CrewNote' : 'CrewMessage';
      return !!(await t.insert(table, crewRow(code, item)));
    },
    // The OLD tables only (sessions that began before the ledger, session-ledger.md L9): [{record, cid, cidBy}], any order.
    async listLegacyCrewRecords(code) {
      const items = [];
      for (const table of ['CrewNote', 'CrewMessage']) {
        for (const x of (await t.scan(table, `code = '${code}'`, { order: 'seq ASC' })) || []) {
          const record = table === 'CrewNote'
            ? { kind: 'note', seq: num(x.seq), id: x.rid, by: { id: x.by_id, name: x.by_name, role: x.by_role }, text: x.body || '', at: num(x.at_ms),
                take: num(x.take_s) < 0 || x.take_s == null || x.take_s === '' ? null : num(x.take_s),
                ...(x.end_s == null || x.end_s === '' || num(x.end_s) < 0 ? {} : { takeEnd: num(x.end_s) }), editedAt: num(x.edited_ms) > 0 ? num(x.edited_ms) : null,
                deleted: col.bool(x.deleted, false), reactions: parseReactions(x.reactions) }
            : { kind: 'message', seq: num(x.seq), id: x.rid, from: { id: x.from_id, name: x.from_name, role: x.from_role }, to: x.to_id, text: x.body || '', at: num(x.at_ms) };
          record.cid = x.cid || '';
          items.push({ record, cid: x.cid || '', cidBy: x.cid_by || '' });
        }
      }
      return items;
    },
    // Every note and message of the session in the old record shape, from the old tables AND the ledger (the library's list and End-session save read this).
    async listCrewRecords(code) {
      const items = await this.listLegacyCrewRecords(code);
      // The ledger is keyed by the session, not by the room code: find the session this code belongs to.
      let key = '';
      try { const row = (await this.getSession(code)) || (await this.getSessionByTeamCode(code)); key = row ? LR.sessionKey(row) : ''; } catch (_) { key = ''; }
      if (key) for (const ev of await this.listSessionEvents(key)) if (LR.isPageKind(ev)) items.push({ record: LR.recordFromEvent(ev), cid: ev.cid || '', cidBy: ev.by.id });
      return items;
    },
    // ---- The session ledger (docs/specs/session-ledger.md). Tables SessionEvent, SessionState (made by hand). Events are plain objects (ledger-rules.js).
    // `key` is the session key (ledger-rules sessionKey), never the room code. Limits kept here: 300 rows per ZCQL query (paged), `SELECT *` (the 20-column
    // select limit is about named columns), Text 10,000 characters (ledger-rules fitData), booleans come back as strings (eventFromRow), no transactions
    // (rows are only ever inserted; a state is last-write-wins), and a 429 from the Data Store is retried with backoff.
    // A false from a write means the table or a column is missing: the ledger keeps the value in memory only.
    async insertSessionEvent(key, ev) {
      const row = await t.insert('SessionEvent', LR.rowFromEvent(key, ev), { retry: true });
      if (!row) return false;
      return { seq: LR.toSeq(row.ROWID) || '0' };   // the ROWID is the cursor: a decimal STRING (it is past 2^53)
    },
    // The session's events by ROWID: those after `after`, plus (overlap > 0) the newest `overlap` rows whatever their ROWID, because an insert that
    // committed late can sit below the cursor. Everything when `after` is 0 and there is no overlap.
    async listSessionEvents(key, { after = '0', overlap = 0 } = {}) {
      const cursor = LR.cursorOf(after);   // a digit string only, so it is safe inside the query and never a Number
      const seen = new Map();
      const read = async (and, order, max) => {
        for (const x of (await t.scan('SessionEvent', `code = '${key}'${and}`, { order: `ROWID ${order}`, max, retry: true })) || []) seen.set(col.rowid(x.ROWID), LR.eventFromRow(x));
      };
      await read(cursor === '0' ? '' : ` AND ROWID > ${cursor}`, 'ASC', 100000);
      if (overlap > 0 && cursor !== '0') await read('', 'DESC', Math.min(300, Math.floor(overlap)));
      return [...seen.values()].sort((a, b) => LR.seqCmp(a.seq, b.seq));
    },
    // Every stored version of one item (a handful of rows).
    async listSessionEventVersions(key, eid) {
      if (!/^[A-Za-z0-9_.:-]{1,64}$/.test(String(eid))) return [];
      return ((await t.scan('SessionEvent', `code = '${key}' AND eid = '${eid}'`, { order: 'ROWID ASC', max: 300, retry: true })) || []).map(LR.eventFromRow);
    },
    // Last write wins by `updated`. A race between two instances can leave two rows for a key: readers take the newest `updated`.
    async upsertSessionState(key, stateKey, value, seq, updated) {
      const row = { code: key, skey: stateKey, value: JSON.stringify(value).slice(0, LR.DATA_MAX), seq, updated };
      const have = await t.scan('SessionState', `code = '${key}' AND skey = '${stateKey}'`, { select: 'ROWID, updated', order: 'ROWID ASC', max: 1, retry: true });
      if (have === null) return false;
      if (!have.length) return !!(await t.insert('SessionState', row, { retry: true }));
      if (num(have[0].updated) > updated) return true;
      return t.update('SessionState', { ROWID: have[0].ROWID, ...row }, { retry: true });
    },
    async listSessionState(key) {
      const rows = (await t.scan('SessionState', `code = '${key}'`, { max: 100, retry: true })) || [];
      return rows.map((x) => ({ key: x.skey, value: LR.parseJson(x.value), seq: num(x.seq), updated: num(x.updated) }));
    },
    // A room's private messages written up to `until`: every version, five at a time. The rest of its ledger stays.
    async deleteSessionMessages(key, until) {
      const rows = ((await t.scan('SessionEvent', `code = '${key}' AND kind = 'message'`, { max: 100000, retry: true })) || []).filter((x) => num(x.at) <= until);
      for (let i = 0; i < rows.length; i += 5) await Promise.all(rows.slice(i, i + 5).map((x) => t.remove('SessionEvent', col.rowid(x.ROWID), { retry: true })));
      return rows.length;
    },
    async deleteSessionLedger(key) {
      for (const table of ['SessionEvent', 'SessionState']) await t.removeWhere(table, `code = '${key}'`, { retry: true });
    },
    // ---- The account and library tables (libstore.js wraps these with the memory fallback): DeviceLink, LibSession, LibAccess.
    // Generic on purpose. Every table and column name is checked here; a value is a number or text from a safe alphabet (emails, ids,
    // codes, hex), never anything else, so nothing free-form reaches a ZCQL string. Free text goes in through insertRow/updateRow.
    lib: {
      async insert(table, row) {
        if (!LIB_TABLES.includes(table)) throw new Error('bad table');
        try { return (await t.table(table).insertRow(row)).ROWID; } catch (e) { throw libError(e); }
      },
      async select(table, where = {}) {
        if (!LIB_TABLES.includes(table)) throw new Error('bad table');
        const clauses = Object.entries(where).map(([k, v]) => {
          const col = k === 'id' ? 'ROWID' : k;
          if (!/^[a-z_]{1,32}$/.test(col) && col !== 'ROWID') throw new Error('bad column');
          if (typeof v === 'number' && Number.isFinite(v)) return `${col} = ${Math.floor(v)}`;
          if (k === 'id' && /^[0-9]{1,24}$/.test(String(v))) return `ROWID = ${v}`;
          if (typeof v !== 'string' || !LIB_SAFE.test(v)) throw new Error('bad value');
          return `${col} = '${v}'`;
        });
        const out = [];
        for (let from = 0; out.length < 2000; from += 300) {
          let rows;
          try { rows = flat(await t.query(`SELECT * FROM ${table}${clauses.length ? ' WHERE ' + clauses.join(' AND ') : ''} LIMIT ${from}, 300`), table); } catch (e) { throw libError(e); }
          for (const r of rows) { const { ROWID, ...rest } = r; out.push({ ...rest, id: String(ROWID) }); }
          if (rows.length < 300) break;
        }
        return out;
      },
      async update(table, id, patch) {
        if (!LIB_TABLES.includes(table) || !/^[0-9]{1,24}$/.test(String(id))) throw new Error('bad update');
        try { await t.table(table).updateRow({ ROWID: id, ...patch }); } catch (e) { throw libError(e); }
      },
      // The columns a table really has (schema-check.js). null: there is no such table. Any other failure is thrown.
      async columns(table) {
        try { return ((await t.table(table).getAllColumns()) || []).map((c) => String((c && c.column_name) || '')).filter(Boolean); } catch (e) {
          if (isUnknownTable(e) || Number(e && e.statusCode) === 404) return null;
          throw e;
        }
      },
      async remove(table, id) {
        if (!LIB_TABLES.includes(table) || !/^[0-9]{1,24}$/.test(String(id))) throw new Error('bad delete');
        try { await t.table(table).deleteRow(id); } catch (e) { throw libError(e); }
      },
    },
    // The audience's side of a session, for good (library purge): its Question rows (keyed by the audience code, session_code), their QVote rows
    // and the QReaction buckets. A table not made yet is skipped. Never touches the QSession row (the nightly cleanup takes that when it expires).
    async deleteQuestions(code) {
      for (;;) {
        const qs = await t.scan('Question', `session_code = '${code}'`, { select: 'ROWID', max: 100, retry: true });
        if (!qs || !qs.length) break;
        const ids = qs.map((x) => String(x.ROWID)).filter((i) => /^[0-9]{1,24}$/.test(i));
        if (!ids.length) break;
        await t.removeWhere('QVote', `question_id IN (${ids.map((i) => `'${i}'`).join(', ')})`, { retry: true });
        for (const id of ids) await t.remove('Question', id, { retry: true });
        if (qs.length < 100) break;
      }
      await t.removeWhere('QReaction', `code = '${code}'`, { retry: true });
    },
    // The same, for one visit of a room that other visits still use (library purge): only what falls in [from, to], and only the named events.
    async deleteQuestionsBetween(code, from, to) {
      const a = Math.floor(num(from)), b = Math.floor(num(to));
      for (;;) {
        const qs = await t.scan('Question', `session_code = '${code}' AND created_ms >= ${a} AND created_ms <= ${b}`, { select: 'ROWID', max: 100, retry: true });
        if (!qs || !qs.length) break;
        const ids = qs.map((x) => String(x.ROWID)).filter((i) => /^[0-9]{1,24}$/.test(i));
        if (!ids.length) break;
        await t.removeWhere('QVote', `question_id IN (${ids.map((i) => `'${i}'`).join(', ')})`, { retry: true });
        for (const id of ids) await t.remove('Question', id, { retry: true });
        if (qs.length < 100) break;
      }
      await t.removeWhere('QReaction', `code = '${code}' AND bucket_ms >= ${a} AND bucket_ms <= ${b}`, { retry: true });
    },
    async deleteCrewRecordsBetween(code, from, to) {
      for (const table of ['CrewNote', 'CrewMessage']) await t.removeWhere(table, `code = '${code}' AND at_ms >= ${Math.floor(num(from))} AND at_ms <= ${Math.floor(num(to))}`);
    },
    async deleteSessionEvents(key, eids) {
      const ok = [...new Set(eids.map(String))].filter((e) => /^[A-Za-z0-9_.:-]{1,64}$/.test(e));
      for (let i = 0; i < ok.length; i += 50) await t.removeWhere('SessionEvent', `code = '${key}' AND eid IN (${ok.slice(i, i + 50).map((e) => `'${e}'`).join(', ')})`, { retry: true });
    },
    async deleteCrewRecords(code) {
      for (const table of ['CrewNote', 'CrewMessage']) await t.removeWhere(table, `code = '${code}'`);
    },
  };
}

module.exports = { storeFor, makeStore, isUnknownColumn, isUnknownTable, withRetry, LIB_TABLES };   // LIB_TABLES: server/lab adds its own four names to its copy
