'use strict';
// The Data Store behind core.js's `store` interface (tables QSession,
// Question, QVote). Every value that goes into a ZCQL string has already been
// checked by rules.js (codes, digit-only ids, device ids from a safe alphabet,
// integers), so nothing free-form is ever interpolated. Free text goes in
// through insertRow, never through a query.

const catalyst = require('zcatalyst-sdk-node');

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
  };
}

module.exports = { storeFor, isUnknownColumn };
