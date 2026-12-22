'use strict';
// Which items belong to which visit of a room (audit A3, plan one-session section 6). Every visit is its own LibSession row, but questions, notes,
// reactions and ledger events are stored per room (code, session key), so a reader cuts them by time: a visit ends where the room's next visit starts.
// Nothing is stored: this is all decided at read time.
//   makeVisits(lib, now) -> async (row) => windowOf(row, the other visits of its room)
//   windowOf(row, others, now) -> {row, others, from, early, to, lo, hi}
//     [from, to]   code-keyed items (questions, notes, reaction buckets): from the start to 10 minutes past the end, never into the next visit
//     [early, to]  ledger events: also 10 minutes before the start (clock skew), never back into the visit before
//     [lo, hi]     sections and takes, which have no 10 minute edge (a section is often added days later): everything between this start and the next
//   eventsOfVisit(events, window, {capped}) -> the events of this visit. An item goes with its FIRST version (a later edit, delete or status change
//     never moves it); a section added from the session page carries its row id (data.sid) because it is made after the visit.
const L = require('./ledger-rules');

const num = (v) => Number(v) || 0;
const GRACE_MS = 10 * 60 * 1000;
const ROOM_KEY = /^[0-9a-z]{1,13}$/;

function windowOf(row, others, now) {
  const started = num(row.started), endOf = (r) => (num(r.ended) || now) + GRACE_MS;
  const before = others.filter((r) => num(r.started) < started), after = others.filter((r) => num(r.started) > started);
  const next = after.length ? Math.min(...after.map((r) => num(r.started))) : Infinity;
  const prevTo = before.length ? Math.max(...before.map((r) => Math.min(endOf(r), started - 1))) : -Infinity;
  return { row, others, now, from: started, early: Math.min(Math.max(started - GRACE_MS, prevTo + 1), started), to: Math.min(endOf(row), next - 1), lo: before.length ? started : -Infinity, hi: next - 1 };
}

// `strict`: a lookup that fails throws (a purge must not take "could not ask" for "no other visit").
function makeVisits(lib, now, { strict = false } = {}) {
  const memo = new Map();
  const select = (where) => {
    const k = JSON.stringify(where);
    if (!memo.has(k)) memo.set(k, strict ? lib.select('LibSession', where) : lib.select('LibSession', where).catch(() => []));
    return memo.get(k);
  };
  return async (row) => {
    const others = new Map();
    if (lib && num(row.started) > 0) {
      const found = [];
      if (ROOM_KEY.test(row.session_key || '')) found.push(...await select({ session_key: row.session_key }));
      if (row.code) found.push(...await select({ code: row.code }));
      for (const r of found) if (String(r.id) !== String(row.id) && num(r.started) > 0) others.set(String(r.id), r);
    }
    return windowOf(row, [...others.values()], now);
  };
}

// The first version of an item: a section's is the first that has its place in a take (a queued one gets it when the next take starts).
const older = (a, b) => (L.seqCmp(String(a.seq || '0'), String(b.seq || '0')) || (a.ver || 1) - (b.ver || 1) || a.at - b.at) < 0;
const groupOf = (e) => (L.QUESTION_KINDS.includes(e.kind) && e.data && e.data.qid != null ? 'q:' + e.data.qid : 'e:' + e.eid);

function eventsOfVisit(events, w, { capped = true } = {}) {
  if (!w.others.length) return capped ? events.filter((e) => e.at >= w.early && e.at <= w.to) : events;
  const anchors = new Map();
  for (const e of events) {
    const k = groupOf(e), have = anchors.get(k), placed = L.SECTION_KINDS.includes(e.kind) && e.take_ms != null;
    if (!have) anchors.set(k, { e, placed });
    else if (placed === have.placed ? older(e, have.e) : placed) anchors.set(k, { e, placed });
  }
  const mine = (a) => {
    const section = L.SECTION_KINDS.includes(a.kind);
    if (section && a.data && a.data.sid) return String(a.data.sid) === String(w.row.id);
    if (section || (!capped && a.kind.startsWith('rec.'))) return a.at >= w.lo && a.at <= w.hi;
    return capped ? a.at >= w.early && a.at <= w.to : a.at >= w.lo && a.at <= w.hi;
  };
  return events.filter((e) => mine(anchors.get(groupOf(e)).e));
}

// The ledger events a purge of this visit may remove: its own, less anything another visit shows.
function eventsToPurge(events, w) {
  const kept = new Set();
  for (const o of w.others) for (const e of eventsOfVisit(events, windowOf(o, [w.row, ...w.others.filter((x) => x !== o)], w.now))) kept.add(e);
  return eventsOfVisit(events, w, { capped: false }).filter((e) => !kept.has(e));
}

module.exports = { GRACE_MS, windowOf, makeVisits, eventsOfVisit, eventsToPurge };
