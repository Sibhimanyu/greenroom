'use strict';
// The Data Store behind core.js's `store` interface (tables QSession,
// Question, QVote, QReaction; and CrewNote, CrewMessage for the crew's notes and messages). Every value that goes into a ZCQL string has already been
// checked by rules.js (codes, digit-only ids, device ids from a safe alphabet,
// integers), so nothing free-form is ever interpolated. Free text goes in
// through insertRow, never through a query.

const catalyst = require('zcatalyst-sdk-node');
const LR = require('./ledger-rules');

// The Data Store refusing a column the table does not have yet (the columns are added by hand). The exact error shape is not
// documented in this repo, so this is conservative: only an error whose code or message talks about a column that is
// invalid, unknown or missing. Anything else (a network error, a quota, a bad value) is NOT this, and must not be swallowed.
function isUnknownColumn(e) {
  if (!e) return false;
  let text = '';
  try { text = [e.code, e.errorCode, e.error_code, e.message, typeof e === 'string' ? e : '', e.response && e.response.data && JSON.stringify(e.response.data)].filter(Boolean).join(' '); } catch (_) { return false; }
  return /INVALID_COLUMN|COLUMN_NOT_FOUND|UNKNOWN_COLUMN/i.test(text) ||
    (/column/i.test(text) && /(invalid|unknown|not\s+(found|exist|present|available)|no such|does\s*n[o']t\s+exist)/i.test(text));
}

// The Data Store refusing a table that does not exist yet (tables are made by hand in the console). Same conservative idea:
// only an error whose code or message talks about a table that is invalid, unknown or missing.
function isUnknownTable(e) {
  if (!e) return false;
  let text = '';
  try { text = [e.code, e.errorCode, e.error_code, e.message, typeof e === 'string' ? e : '', e.response && e.response.data && JSON.stringify(e.response.data)].filter(Boolean).join(' '); } catch (_) { return false; }
  return /INVALID_TABLE|TABLE_NOT_FOUND|UNKNOWN_TABLE|NO_SUCH_TABLE/i.test(text) ||
    (/table/i.test(text) && /(invalid|unknown|not\s+(found|exist|present|available)|no such|does\s*n[o']t\s+exist)/i.test(text));
}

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
const crewMissing = (e) => isUnknownTable(e) || isUnknownColumn(e);

// The account and library tables (accounts.md A8). A missing table or column becomes an error libstore.js knows how to absorb.
const LIB_TABLES = ['DeviceLink', 'LibSession', 'LibAccess', 'WorkDriveLink', 'LibPackage', 'LibVersion'];
const LIB_SAFE = /^[A-Za-z0-9@._+\-]{0,254}$/;
function libError(e) { return crewMissing(e) ? Object.assign(new Error(e && e.message ? e.message : 'table missing'), { missingTable: true }) : e; }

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

function storeFor(req) {
  const app = catalyst.initialize(req, { scope: 'admin' });
  const zcql = app.zcql();
  const ds = app.datastore();
  const run = (q) => zcql.executeZCQLQuery(q);
  const num = (v) => Number(v) || 0;
  const flat = (rows, table) => (rows || []).map((r) => r[table]);

  const session = (r) => r && ({
    code: r.code, team_code: r.team_code || '', host_key_hash: r.host_key_hash, title: r.title || '',
    is_open: r.is_open === true || r.is_open === 'true', expires_at: num(r.expires_at), opened_ms: num(r.opened_ms), id: r.ROWID,
    // Never set (a session from before the setting, or the column not added yet): today's behaviour, everyone sees.
    reaction_set: r.reaction_set || '', reactions_on: r.reactions_on == null || r.reactions_on === '' ? true : (r.reactions_on === true || r.reactions_on === 'true'),
    everyone_sees: r.everyone_sees == null || r.everyone_sees === '' ? true : (r.everyone_sees === true || r.everyone_sees === 'true'),
  });
  const question = (r) => ({
    id: String(r.ROWID), session_code: r.session_code, text: r.qbody || '', name: r.qname || '',
    votes: num(r.votes), status: r.status, device_id: r.device_id, created: num(r.created_ms), reply: r.reply || '',
  });

  return {
    async getSession(code) {
      const rows = await run(`SELECT * FROM QSession WHERE code = '${code}'`);
      return rows.length ? session(rows[0].QSession) : null;
    },
    // Throws while the team_code column does not exist (team.js then falls back to the legacy one-code lookup).
    async getSessionByTeamCode(code) {
      const rows = await run(`SELECT * FROM QSession WHERE team_code = '${code}'`);
      return rows.length ? session(rows[0].QSession) : null;
    },
    async endSession(code, now) {
      const s = await this.getSession(code);
      if (s) await ds.table('QSession').updateRow({ ROWID: s.id, expires_at: now });
    },
    // False when the new columns are not there yet: the session is made without them (the one code does both jobs).
    async createSession(s) {
      try { await ds.table('QSession').insertRow(s); return true; } catch (e) {
        // Only a missing column falls back (to the shape without the new ones). Any other failure is a failure: a session
        // quietly made without `everyone_sees` would be public.
        if (!isUnknownColumn(e)) throw e;
        const { team_code, everyone_sees, ...legacy } = s;
        await ds.table('QSession').insertRow(legacy);
        return false;
      }
    },
    async setTeamCode(code, teamCode) {
      const s = await this.getSession(code);
      if (s) await ds.table('QSession').updateRow({ ROWID: s.id, team_code: teamCode });
    },
    async setTitle(code, title) {
      const s = await this.getSession(code);
      if (s) await ds.table('QSession').updateRow({ ROWID: s.id, title });
    },
    // Audience reactions (stage-mode.md S9). QSession columns reaction_set (text, JSON array of 5 emoji) and reactions_on (boolean),
    // table QReaction (code, bucket_ms, take_s (-1 = none), counts (JSON text)): all made by hand in the console. False when a
    // column or the table is missing: the caller keeps the value in memory only.
    async setReactionConfig(code, set, on) {
      const s = await this.getSession(code);
      if (!s) return false;
      try { await ds.table('QSession').updateRow({ ROWID: s.id, reaction_set: JSON.stringify(set), reactions_on: on }); return true; } catch (e) {
        if (!crewMissing(e)) throw e;
        warnOnce('QSession.reaction_set', e);
        return false;
      }
    },
    async insertReactionBucket(code, b) {
      try {
        await ds.table('QReaction').insertRow({ code, bucket_ms: b.t, take_s: b.take == null ? -1 : b.take, counts: JSON.stringify(b.counts) });
        return true;
      } catch (e) {
        if (!crewMissing(e)) throw e;
        warnOnce('QReaction', e);
        return false;
      }
    },
    async listReactionBuckets(code, afterMs) {
      const out = [];
      for (let from = 0; ; from += 300) {
        let rows;
        try { rows = flat(await run(`SELECT * FROM QReaction WHERE code = '${code}' AND bucket_ms > ${Math.floor(num(afterMs))} ORDER BY bucket_ms ASC LIMIT ${from}, 300`), 'QReaction'); } catch (e) {
          if (!crewMissing(e)) throw e;
          warnOnce('QReaction', e);
          return out;
        }
        for (const x of rows) out.push({ t: num(x.bucket_ms), take: x.take_s == null || x.take_s === '' || num(x.take_s) < 0 ? null : num(x.take_s), counts: parseReactions(x.counts) });
        if (rows.length < 300 || out.length >= 600) break;
      }
      return out;
    },
    async extendSession(code, expiresAt) {
      const s = await this.getSession(code);
      if (s) await ds.table('QSession').updateRow({ ROWID: s.id, expires_at: expiresAt });
    },
    async openSession(code, openedMs, expiresAt) {
      const s = await this.getSession(code);
      if (s) await ds.table('QSession').updateRow({ ROWID: s.id, is_open: true, opened_ms: openedMs, expires_at: expiresAt });
    },
    async closeSession(code) {
      const s = await this.getSession(code);
      if (s) await ds.table('QSession').updateRow({ ROWID: s.id, is_open: false });
    },
    async getQuestion(id) {
      const rows = await run(`SELECT * FROM Question WHERE ROWID = ${id}`);
      return rows.length ? question(rows[0].Question) : null;
    },
    // openedMs: only this visit's questions (created_ms >= opened_ms), S12.8.
    async listQuestions(code, sinceMs, openedMs) {
      const since = Number.isFinite(sinceMs) && sinceMs !== null ? ` AND created_ms > ${Math.floor(sinceMs)}` : '';
      const visit = ` AND created_ms >= ${Math.floor(num(openedMs))}`;
      const rows = await run(`SELECT * FROM Question WHERE session_code = '${code}'${visit}${since} ORDER BY created_ms DESC LIMIT 0, 300`);
      return flat(rows, 'Question').map(question);
    },
    // What must stay visible however many questions arrive: everything shown,
    // and the 100 most upvoted.
    async listFeatured(code, openedMs) {
      const visit = ` AND created_ms >= ${Math.floor(num(openedMs))}`;
      const shown = await run(`SELECT * FROM Question WHERE session_code = '${code}' AND status = 'shown'${visit} LIMIT 0, 100`);
      const top = await run(`SELECT * FROM Question WHERE session_code = '${code}' AND votes > 0${visit} ORDER BY votes DESC LIMIT 0, 100`);
      return flat(shown, 'Question').concat(flat(top, 'Question')).map(question);
    },
    async countSessionQuestions(code, openedMs) {
      const r = await run(`SELECT COUNT(ROWID) FROM Question WHERE session_code = '${code}' AND created_ms >= ${Math.floor(num(openedMs))}`);
      return num(Object.values(r[0].Question)[0]);
    },
    async insertQuestion(q) {
      const row = await ds.table('Question').insertRow({
        session_code: q.session_code, qbody: q.text, qname: q.name, votes: q.votes,
        status: q.status, device_id: q.device_id, created_ms: q.created,
      });
      return String(row.ROWID);
    },
    async setStatus(id, status) {
      await ds.table('Question').updateRow({ ROWID: id, status });
    },
    async setReply(id, reply) {
      await ds.table('Question').updateRow({ ROWID: id, reply });
    },
    async setText(id, text) {
      await ds.table('Question').updateRow({ ROWID: id, qbody: text });
    },
    async setEveryoneSees(code, on) {
      const s = await this.getSession(code);
      if (s) await ds.table('QSession').updateRow({ ROWID: s.id, everyone_sees: on });
    },
    async deleteVote(questionId, deviceId) {
      const r = await run(`SELECT ROWID FROM QVote WHERE question_id = '${questionId}' AND device_id = '${deviceId}'`);
      for (const row of flat(r, 'QVote')) await ds.table('QVote').deleteRow(row.ROWID);
    },
    async countRecentQuestions(deviceId, sinceMs) {
      const r = await run(`SELECT COUNT(ROWID) FROM Question WHERE device_id = '${deviceId}' AND created_ms > ${Math.floor(sinceMs)}`);
      return num(Object.values(r[0].Question)[0]);
    },
    async countRecentVotes(deviceId, sinceMs) {
      const r = await run(`SELECT COUNT(ROWID) FROM QVote WHERE device_id = '${deviceId}' AND created_ms > ${Math.floor(sinceMs)}`);
      return num(Object.values(r[0].QVote)[0]);
    },
    async hasVote(questionId, deviceId) {
      const r = await run(`SELECT ROWID FROM QVote WHERE question_id = '${questionId}' AND device_id = '${deviceId}' LIMIT 0, 1`);
      return r.length > 0;
    },
    async insertVote(v) {
      await ds.table('QVote').insertRow({ question_id: v.question_id, device_id: v.device_id, created_ms: v.created });
    },
    async countVotes(questionId) {
      const r = await run(`SELECT COUNT(ROWID) FROM QVote WHERE question_id = '${questionId}'`);
      return num(Object.values(r[0].QVote)[0]);
    },
    async setVotes(id, votes) {
      await ds.table('Question').updateRow({ ROWID: id, votes });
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
      try { await this.writeCrewRow(code, item); return true; } catch (e) {
        if (!crewMissing(e)) throw e;
        warnOnce(table, e);
        return false;
      }
    },
    async writeCrewRow(code, item) {
      const r = item.record;
      const base = { code, seq: r.seq, rid: r.id, cid: item.cid || '', cid_by: item.cidBy || '', session_key_hash: item.keyHash || '' };
      if (r.kind === 'note') {
        await ds.table('CrewNote').insertRow({
          ...base, by_id: r.by.id, by_name: r.by.name, by_role: r.by.role, body: r.text, at_ms: r.at,
          take_s: r.take == null ? -1 : r.take, edited_ms: r.editedAt == null ? 0 : r.editedAt, deleted: r.deleted === true,
          reactions: JSON.stringify(r.reactions || {}),
          // end_s (seconds, a section's end) only when there is one: a Data Store without the column keeps every ordinary note working.
          ...(r.takeEnd == null ? {} : { end_s: r.takeEnd }),
        });
      } else {
        await ds.table('CrewMessage').insertRow({
          ...base, from_id: r.from.id, from_name: r.from.name, from_role: r.from.role, to_id: r.to, body: r.text, at_ms: r.at,
        });
      }
    },
    // The OLD tables only (sessions that began before the ledger, session-ledger.md L9): [{record, cid, cidBy}], any order.
    async listLegacyCrewRecords(code) {
      const items = [];
      for (const table of ['CrewNote', 'CrewMessage']) {
        for (let from = 0; ; from += 300) {
          let rows;
          try { rows = flat(await run(`SELECT * FROM ${table} WHERE code = '${code}' ORDER BY seq ASC LIMIT ${from}, 300`), table); } catch (e) {
            if (!crewMissing(e)) throw e;
            warnOnce(table, e);
            break;
          }
          for (const x of rows) {
            const record = table === 'CrewNote'
              ? { kind: 'note', seq: num(x.seq), id: x.rid, by: { id: x.by_id, name: x.by_name, role: x.by_role }, text: x.body || '', at: num(x.at_ms),
                  take: num(x.take_s) < 0 || x.take_s == null || x.take_s === '' ? null : num(x.take_s),
                  ...(x.end_s == null || x.end_s === '' || num(x.end_s) < 0 ? {} : { takeEnd: num(x.end_s) }), editedAt: num(x.edited_ms) > 0 ? num(x.edited_ms) : null,
                  deleted: x.deleted === true || x.deleted === 'true', reactions: parseReactions(x.reactions) }
              : { kind: 'message', seq: num(x.seq), id: x.rid, from: { id: x.from_id, name: x.from_name, role: x.from_role }, to: x.to_id, text: x.body || '', at: num(x.at_ms) };
            record.cid = x.cid || '';
            items.push({ record, cid: x.cid || '', cidBy: x.cid_by || '' });
          }
          if (rows.length < 300) break;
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
      try {
        const row = await withRetry(() => ds.table('SessionEvent').insertRow(LR.rowFromEvent(key, ev)));
        return { seq: LR.toSeq(row && row.ROWID) || '0' };   // the ROWID is the cursor: a decimal STRING (it is past 2^53)
      } catch (e) {
        if (!crewMissing(e)) throw e;
        warnOnce('SessionEvent', e);
        return false;
      }
    },
    // The session's events by ROWID: those after `after`, plus (overlap > 0) the newest `overlap` rows whatever their ROWID, because an insert that
    // committed late can sit below the cursor. Everything when `after` is 0 and there is no overlap.
    async listSessionEvents(key, { after = '0', overlap = 0 } = {}) {
      const cursor = LR.cursorOf(after);   // a digit string only, so it is safe inside the query and never a Number
      const seen = new Map();
      const read = async (where, order, max) => {
        for (let from = 0; from < max; from += 300) {
          let rows;
          try { rows = flat(await withRetry(() => run(`SELECT * FROM SessionEvent WHERE code = '${key}'${where} ORDER BY ROWID ${order} LIMIT ${from}, ${Math.min(300, max - from)}`)), 'SessionEvent'); } catch (e) {
            if (!crewMissing(e)) throw e;
            warnOnce('SessionEvent', e);
            return;
          }
          for (const x of rows) seen.set(String(x.ROWID), LR.eventFromRow(x));
          if (rows.length < Math.min(300, max - from)) return;
        }
      };
      await read(cursor === '0' ? '' : ` AND ROWID > ${cursor}`, 'ASC', 100000);
      if (overlap > 0 && cursor !== '0') await read('', 'DESC', Math.min(300, Math.floor(overlap)));
      return [...seen.values()].sort((a, b) => LR.seqCmp(a.seq, b.seq));
    },
    // Every stored version of one item (a handful of rows).
    async listSessionEventVersions(key, eid) {
      if (!/^[A-Za-z0-9_.:-]{1,64}$/.test(String(eid))) return [];
      try { return flat(await withRetry(() => run(`SELECT * FROM SessionEvent WHERE code = '${key}' AND eid = '${eid}' ORDER BY ROWID ASC LIMIT 0, 300`)), 'SessionEvent').map(LR.eventFromRow); } catch (e) {
        if (!crewMissing(e)) throw e;
        warnOnce('SessionEvent', e);
        return [];
      }
    },
    // Last write wins by `updated`. A race between two instances can leave two rows for a key: readers take the newest `updated`.
    async upsertSessionState(key, stateKey, value, seq, updated) {
      try {
        const row = { code: key, skey: stateKey, value: JSON.stringify(value).slice(0, LR.DATA_MAX), seq, updated };
        const have = flat(await withRetry(() => run(`SELECT ROWID, updated FROM SessionState WHERE code = '${key}' AND skey = '${stateKey}' ORDER BY ROWID ASC LIMIT 0, 1`)), 'SessionState');
        if (have.length) { if (num(have[0].updated) <= updated) await withRetry(() => ds.table('SessionState').updateRow({ ROWID: have[0].ROWID, ...row })); }
        else await withRetry(() => ds.table('SessionState').insertRow(row));
        return true;
      } catch (e) {
        if (!crewMissing(e)) throw e;
        warnOnce('SessionState', e);
        return false;
      }
    },
    async listSessionState(key) {
      let rows;
      try { rows = flat(await withRetry(() => run(`SELECT * FROM SessionState WHERE code = '${key}' LIMIT 0, 100`)), 'SessionState'); } catch (e) {
        if (!crewMissing(e)) throw e;
        warnOnce('SessionState', e);
        return [];
      }
      return rows.map((x) => ({ key: x.skey, value: LR.parseJson(x.value), seq: num(x.seq), updated: num(x.updated) }));
    },
    async deleteSessionLedger(key) {
      for (const table of ['SessionEvent', 'SessionState']) {
        for (;;) {
          let rows;
          try { rows = flat(await withRetry(() => run(`SELECT ROWID FROM ${table} WHERE code = '${key}' LIMIT 0, 300`)), table); } catch (e) {
            if (!crewMissing(e)) throw e;
            warnOnce(table, e);
            break;
          }
          for (const x of rows) await withRetry(() => ds.table(table).deleteRow(x.ROWID));
          if (rows.length < 300) break;
        }
      }
    },
    // ---- The account and library tables (libstore.js wraps these with the memory fallback): DeviceLink, LibSession, LibAccess.
    // Generic on purpose. Every table and column name is checked here; a value is a number or text from a safe alphabet (emails, ids,
    // codes, hex), never anything else, so nothing free-form reaches a ZCQL string. Free text goes in through insertRow/updateRow.
    lib: {
      async insert(table, row) {
        if (!LIB_TABLES.includes(table)) throw new Error('bad table');
        try { return (await ds.table(table).insertRow(row)).ROWID; } catch (e) { throw libError(e); }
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
          try { rows = flat(await run(`SELECT * FROM ${table}${clauses.length ? ' WHERE ' + clauses.join(' AND ') : ''} LIMIT ${from}, 300`), table); } catch (e) { throw libError(e); }
          for (const r of rows) { const { ROWID, ...rest } = r; out.push({ ...rest, id: String(ROWID) }); }
          if (rows.length < 300) break;
        }
        return out;
      },
      async update(table, id, patch) {
        if (!LIB_TABLES.includes(table) || !/^[0-9]{1,24}$/.test(String(id))) throw new Error('bad update');
        try { await ds.table(table).updateRow({ ROWID: id, ...patch }); } catch (e) { throw libError(e); }
      },
      async remove(table, id) {
        if (!LIB_TABLES.includes(table) || !/^[0-9]{1,24}$/.test(String(id))) throw new Error('bad delete');
        try { await ds.table(table).deleteRow(id); } catch (e) { throw libError(e); }
      },
    },
    async deleteCrewRecords(code) {
      for (const table of ['CrewNote', 'CrewMessage']) {
        for (;;) {
          let rows;
          try { rows = flat(await run(`SELECT ROWID FROM ${table} WHERE code = '${code}' LIMIT 0, 300`), table); } catch (e) {
            if (!crewMissing(e)) throw e;
            warnOnce(table, e);
            break;
          }
          for (const x of rows) await ds.table(table).deleteRow(x.ROWID);
          if (rows.length < 300) break;
        }
      }
    },
  };
}

module.exports = { storeFor, isUnknownColumn, isUnknownTable, withRetry };
