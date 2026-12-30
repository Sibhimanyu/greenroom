'use strict';
// The sweep itself, with the Data Store behind two small functions so a test can run it against a fake.
//   run(zcqlText) -> rows [{Table: {...}}]      del(table, [rowIds]) -> void
const R = require('./rules');

const rowsOf = (rows, table) => (rows || []).map((r) => r[table]).filter(Boolean);

async function deleteAll(del, table, ids) {
  for (const part of R.chunk(ids)) await del(table, part);
}

// The questions of rooms' ended sessions that nothing recorded (kept = 'no'), with their votes: left behind only when the service
// could not delete them itself. A column not made yet means there are none.
async function sweepUnkept({ run, del, now, remainingMs }, done) {
  for (let from = 0; R.shouldContinue(remainingMs()); from += R.BATCH) {
    let sessions;
    try { sessions = rowsOf(await run(R.endedSessionsQuery(now, R.BATCH, from)), 'QSession'); } catch (e) { if (R.isMissingTable(e)) return; throw e; }
    for (const s of sessions) {
      if (!s.anytime || !R.isCode(String(s.code))) continue;
      const ids = [];
      for (let at = 0; ; at += R.BATCH) {
        let rows;
        try { rows = rowsOf(await run(R.keptFlagQuery(String(s.code), R.BATCH, at)), 'Question'); } catch (e) { if (R.isMissingTable(e)) return; throw e; }
        ids.push(...rows.filter((q) => q.kept === 'no').map((q) => String(q.ROWID)));
        if (rows.length < R.BATCH) break;
      }
      if (!ids.length) continue;
      for (const part of R.chunk(ids)) {
        for (;;) {
          const votes = rowsOf(await run(R.votesQuery(part)), 'QVote').map((v) => String(v.ROWID));
          if (!votes.length) break;
          await deleteAll(del, 'QVote', votes); done.votes += votes.length;
        }
      }
      await deleteAll(del, 'Question', ids);
      done.unkept = (done.unkept || 0) + ids.length;
    }
    if (sessions.length < R.BATCH) return;
  }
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
  await sweepUnkept({ run, del, now, remainingMs }, done);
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

// Phase 3 (resilient-cloud-design.md): live bytes (upload chunks, thumbnails, previews) are deleted with their room, and this is the net under that:
// every object under live/ older than 24 hours goes. `bucket` is a Stratus bucket (listPagedObjects, deleteObjects); no LIVE_BUCKET means no bucket: skipped.
async function sweepLive({ bucket, now, olderThanMs = 24 * 3600 * 1000, remainingMs = () => Infinity, pageSize = 200 }) {
  if (!bucket) return { skipped: true, deleted: 0 };
  let deleted = 0, token;
  for (;;) {
    if (!R.shouldContinue(remainingMs())) return { deleted, stopped: true };
    const page = await bucket.listPagedObjects({ prefix: 'live/', maxKeys: String(pageSize), ...(token ? { continuationToken: token } : {}) });
    const old = (page.contents || []).filter((o) => o && o.key && !/\/$/.test(o.key) && now - Date.parse(o.last_modified) > olderThanMs).map((o) => ({ key: o.key }));
    if (old.length) { await bucket.deleteObjects(old); deleted += old.length; }
    token = page.next_continuation_token;
    if (!token || String(page.truncated) !== 'true') return { deleted };
    if (old.length) token = undefined;   // objects were removed, so the listing moved: start again from the top
  }
}

module.exports.sweepLive = sweepLive;
