'use strict';
// The one place that says whether a session is live (one-truth plan, rule 1: only the server decides lifecycle).
//   makeLifecycle({ clock, roomLive?, bootAt? }) -> { statusOf(row, now?), stateOf(row, now?), wordOf(state), bootAt }
//   statusOf(row)        'live' | 'notEnded' | 'unexpected' | 'ended'            an OPEN or ended row's own answer (room liveness, 10 min grace, 12 h rule)
//   stateOf(row)         one-session S5/S6: 'cancelled' | 'scheduled' | 'missed' | statusOf. THE answer to "what state is this session in"; nothing stores it.
//   wordOf(state)        'Cancelled' | '' | 'Missed' | 'Live now' | 'Not ended' | 'Ended unexpectedly' | 'Ended'   the word clients draw, so none of them invents one
// roomLive(key) -> 'live' | 'lost' | '' is the co-host room's state (absent: every open row counts as live, the old way).
const num = (v) => Number(v) || 0;

const OPEN_MAX_MS = 12 * 3600 * 1000;   // a session with no end that began longer ago than this ended unexpectedly (the Mac went away without saying)
const GONE_MS = 10 * 60 * 1000;         // live-truth.md LT24: a room session whose room is not here (or whose host is lost) this long is over
const ROOM_KEY = /^[0-9a-z]{1,13}$/;
const WORDS = { live: 'Live now', notEnded: 'Not ended', unexpected: 'Ended unexpectedly', ended: 'Ended', scheduled: '', cancelled: 'Cancelled', missed: 'Missed' };
const MISSED_AFTER_MS = 7 * 24 * 3600 * 1000;   // S6: a scheduled session never started within 7 days of its time is Missed

// ctx = {liveOf(key), bootAt}. LT24: an open row of a ROOM session is Live only while its room is here and its host is not lost. Otherwise it is "Not ended"
// for the first 10 minutes (counted from the later of server start and row start), then "Ended unexpectedly". A roomless row (Record) has no room to ask:
// it stays open on the Mac's word until the 12 h rule.
function statusOf(row, now, ctx = {}) {
  const open = num(row.ended) === 0 && num(row.started) > 0;
  if (!open) return row.ended_by === 'lost' ? 'unexpected' : 'ended';
  if (now && now - num(row.started) > OPEN_MAX_MS) return 'unexpected';
  if (!ctx.liveOf || !ROOM_KEY.test(row.session_key || '')) return 'live';
  if (ctx.liveOf(row.session_key) === 'live') return 'live';
  if (!now) return 'live';
  return now - Math.max(num(ctx.bootAt), num(row.started)) > GONE_MS ? 'unexpected' : 'notEnded';
}
const wordOf = (status) => (WORDS[status] !== undefined ? WORDS[status] : WORDS.ended);
// S6. A row that was never started and has a planned time is scheduled (or missed once 7 days past it); cancelled wins over everything.
function stateOf(row, now, ctx = {}) {
  if (num(row.cancelled) > 0) return 'cancelled';
  if (num(row.started) === 0 && num(row.ended) === 0 && num(row.planned_at) > 0) return now && now > num(row.planned_at) + MISSED_AFTER_MS ? 'missed' : 'scheduled';
  return statusOf(row, now, ctx);
}

// primeLive(keys) (async, optional): reads the shared room state of keys with no room in this process, so the sync roomLive answers right (cohost.primeLive).
function makeLifecycle({ clock = Date.now, roomLive = null, primeLive = null, bootAt = clock() } = {}) {
  const ctx = { liveOf: roomLive, bootAt };
  return {
    bootAt, roomLive, OPEN_MAX_MS,
    prime: async (keys) => { if (primeLive) { try { await primeLive(keys.filter(Boolean)); } catch (_) { /* what is known stands */ } } }, GONE_MS, ROOM_KEY,
    statusOf: (row, now = clock()) => statusOf(row, now, ctx),
    wordOf,
    stateOf: (row, now = clock()) => stateOf(row, now, ctx),
  };
}

module.exports = { makeLifecycle, statusOf, stateOf, wordOf, MISSED_AFTER_MS, OPEN_MAX_MS, GONE_MS, ROOM_KEY, WORDS };
