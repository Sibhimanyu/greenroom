'use strict';
// In-memory copy of what an open session looks like, so audience reads do not touch the Data Store. A CACHE, never the truth:
// anything here can be dropped and is rebuilt from the Data Store on the next read. Built once per change (not once per reader)
// and kept current in place for new questions, votes, statuses and replies; every change to the session row drops the entry.
//
// With several AppSail instances each holds its own copy; a change made on another one arrives as a hint (fanout.js, part `q`) and
// `invalidate(code, v)` drops the copy, so the next read rebuilds it from the Data Store.
//
// Each session has a version `v` that rises on every change. SSE events carry it, so a page that already has that version
// does not need to read again. Versions survive a drop so they never go backwards, and are timestamps (a bump is at least the clock),
// so a restart never repeats a number a page already holds, and the hint's `v` is the same number on every instance.

const MAX_SESSIONS = 200;
const SOFT_SESSIONS = 50;     // memguard shrinks to this under memory pressure
const MAX_QUESTIONS = 600;     // past this the list is dropped and rebuilt (the Data Store view is capped and ordered)

function makeViewCache({ base = Date.now(), clock = null } = {}) {
  const entries = new Map();   // code -> { session, questions: Array|null, v, loading, byId }
  const versions = new Map();  // code -> last version
  let max = MAX_SESSIONS;
  const voteLog = new Map();   // deviceId -> [ms] votes in the last window (the per-device rate limit, kept here)

  const bumpVersion = (code) => { const v = Math.max((versions.get(code) || base) + 1, clock ? clock() : 0); versions.set(code, v); return v; };
  function trim() {
    while (entries.size > max) entries.delete(entries.keys().next().value);
    while (versions.size > max * 4) versions.delete(versions.keys().next().value);
  }
  function entryFor(code) { return entries.get(code); }

  return {
    session(code) { const e = entries.get(code); return e ? e.session : null; },
    putSession(code, session) {
      let e = entries.get(code);
      if (e) { e.session = session; return; }
      e = { session, questions: null, v: versions.get(code) || base, loading: null };
      entries.set(code, e); trim();
    },
    // Every change: bump the version, and make any read still in flight discard what it loaded.
    bump(code) { const v = bumpVersion(code); const e = entries.get(code); if (e) { e.v = v; e.loading = null; } return v; },
    version(code) { return versions.get(code) || base; },
    // The session row changed (open, close, settings, team code, end): forget everything about it.
    drop(code) { entries.delete(code); bumpVersion(code); },
    // The in-visit questions (all statuses), loaded once. `load` returns the list; concurrent callers share one load.
    async questions(code, load) {
      const e = entries.get(code);
      if (!e) return load();
      if (e.questions) return e.questions;
      if (e.loading && e.loading.v === e.v) return e.loading.promise;
      const mark = { v: e.v };
      mark.promise = load().then((list) => {
        if (entries.get(code) === e && e.loading === mark && e.v === mark.v) { e.questions = list; e.loading = null; }
        return list;
      }, (err) => { if (e.loading === mark) e.loading = null; throw err; });
      e.loading = mark;
      return mark.promise;
    },
    question(code, id) { const e = entries.get(code); return e && e.questions ? e.questions.find((q) => q.id === id) || null : null; },
    // Where a question lives, for routes that only have its id.
    findQuestion(id) {
      for (const [code, e] of entries) { const q = e.questions && e.questions.find((x) => x.id === id); if (q) return { code, q, session: e.session }; }
      return null;
    },
    addQuestion(code, q) {
      const e = entries.get(code);
      if (e && e.questions) { if (e.questions.length >= MAX_QUESTIONS) e.questions = null; else e.questions.push(q); }
      this.bump(code);
    },
    patchQuestion(code, id, patch) {
      const e = entries.get(code);
      const q = e && e.questions && e.questions.find((x) => x.id === id);
      if (q) Object.assign(q, patch);
      this.bump(code);
    },
    // Votes in the last `windowMs` by this device, counting this call if `record`.
    voteCount(deviceId, now, windowMs, record) {
      const list = (voteLog.get(deviceId) || []).filter((t) => t > now - windowMs);
      if (record) list.push(now);
      if (list.length) voteLog.set(deviceId, list); else voteLog.delete(deviceId);
      if (voteLog.size > 5000) voteLog.delete(voteLog.keys().next().value);
      return list.length - (record ? 1 : 0);
    },
    // Another instance changed this session (a hint with its version `v`): forget the copy, and never let the version go backwards.
    invalidate(code, v) {
      entries.delete(code);
      const cur = versions.get(code) || base;
      versions.set(code, Number.isFinite(v) && v > cur ? v : cur + 1);
    },
    // The codes held here: the poller watches them, so a copy never outlives a change made elsewhere.
    codes: () => [...entries.keys()],
    size: () => entries.size,
    setMax(n) { max = n > 0 ? n : MAX_SESSIONS; trim(); },
  };
}

module.exports = { makeViewCache, MAX_QUESTIONS, MAX_SESSIONS, SOFT_SESSIONS };
