'use strict';
// The sweep itself, with the Data Store behind two small functions so a test can run it against a fake.
//   run(zcqlText) -> rows [{Table: {...}}]      del(table, [rowIds]) -> void
const R = require('./rules');

const rowsOf = (rows, table) => (rows || []).map((r) => r[table]).filter(Boolean);

async function deleteAll(del, table, ids) {
  for (const part of R.chunk(ids)) await del(table, part);
}

// Returns { sessions, questions, votes, crewNotes, crewMessages, reactions, stopped }. `stopped` is true when time ran short (the rest is for the next run).
// Sessions saved in a library are skipped (their rows stay, and the next page of the query starts after them).
async function sweep({ run, del, now, remainingMs = () => Infinity }) {
  const keptCache = new Map();
  const kept = async (code) => {
    if (!keptCache.has(code)) {
      let is = false;
      try { is = rowsOf(await run(R.keptQuery(code)), 'LibSession').length > 0; } catch (e) { if (!R.isMissingTable(e)) throw e; }
      keptCache.set(code, is);
    }
    return keptCache.get(code);
  };
  let offset = 0;
  const done = { sessions: 0, questions: 0, votes: 0, crewNotes: 0, crewMessages: 0, reactions: 0, stopped: false };
  for (;;) {
    if (!R.shouldContinue(remainingMs())) { done.stopped = true; return done; }
    const sessions = rowsOf(await run(R.expiredSessionsQuery(now, R.BATCH, offset)), 'QSession').filter((s) => R.isCode(String(s.code)));
    if (!sessions.length) return done;
    let removedAny = false;
    const offsetBefore = offset;
    for (const s of sessions) {
      if (await kept(String(s.code))) { offset++; continue; }
      for (;;) {
        if (!R.shouldContinue(remainingMs())) { done.stopped = true; return done; }
        const qs = rowsOf(await run(R.questionsQuery(String(s.code))), 'Question').map((q) => String(q.ROWID));
        if (!qs.length) break;
        for (;;) {
          const votes = rowsOf(await run(R.votesQuery(qs)), 'QVote').map((v) => String(v.ROWID));
          if (!votes.length) break;
          await deleteAll(del, 'QVote', votes); done.votes += votes.length;
        }
        await deleteAll(del, 'Question', qs); done.questions += qs.length;
      }
      // The crew's notes and messages go with their session (a table not made yet is skipped).
      for (const table of R.CREW_TABLES) {
        for (;;) {
          if (!R.shouldContinue(remainingMs())) { done.stopped = true; return done; }
          let ids;
          try { ids = rowsOf(await run(R.crewRowsQuery(table, String(s.code))), table).map((x) => String(x.ROWID)); } catch (e) { if (R.isMissingTable(e)) break; throw e; }
          if (!ids.length) break;
          await deleteAll(del, table, ids);
          done[table === 'CrewNote' ? 'crewNotes' : table === 'QReaction' ? 'reactions' : 'crewMessages'] += ids.length;
        }
      }
      // The session ledger's rows go with their session too; they are keyed by the session (its ROWID in base 36), not by the room code.
      const key = R.sessionKey(s.ROWID);
      if (key) {
        for (const table of R.LEDGER_TABLES) {
          for (;;) {
            if (!R.shouldContinue(remainingMs())) { done.stopped = true; return done; }
            let ids;
            try { ids = rowsOf(await run(R.crewRowsQuery(table, key)), table).map((x) => String(x.ROWID)); } catch (e) { if (R.isMissingTable(e)) break; throw e; }
            if (!ids.length) break;
            await deleteAll(del, table, ids);
            done.ledgerRows = (done.ledgerRows || 0) + ids.length;
          }
        }
      }
      await del('QSession', [String(s.ROWID)]); done.sessions++; removedAny = true;
    }
    if (!removedAny && offset === offsetBefore) return done;   // never loop on rows that could not go
  }
}

module.exports = { sweep };
