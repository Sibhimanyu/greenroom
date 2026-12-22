'use strict';
// The one place that says whether a session is live (one-truth plan, rule 1: only the server decides lifecycle).
//   makeLifecycle({ clock, roomLive?, bootAt? }) -> { statusOf(row, now?), wordOf(status), summaryOf(row, now?), planOf(plan, row, now?), bootAt }
//   statusOf(row)        'live' | 'notEnded' | 'unexpected' | 'ended'            the library row's own answer
//   wordOf(status)       'Live now' | 'Not ended' | 'Ended unexpectedly' | 'Ended'   the word clients draw, so none of them invents one
//   planOf(plan, row)    {state, stateWord}  a plan bound to a session reports that row's status (D2): stored `live` whose row is not live reads
//                        `ended` (row ended, or ended unexpectedly) or `notEnded` (the 10-minute grace), without waiting for any sweep.
// roomLive(key) -> 'live' | 'lost' | '' is the co-host room's state (absent: every open row counts as live, the old way).
const num = (v) => Number(v) || 0;

const OPEN_MAX_MS = 12 * 3600 * 1000;   // a session with no end that began longer ago than this ended unexpectedly (the Mac went away without saying)
const GONE_MS = 10 * 60 * 1000;         // live-truth.md LT24: a room session whose room is not here (or whose host is lost) this long is over
const ROOM_KEY = /^[0-9a-z]{1,13}$/;
const WORDS = { live: 'Live now', notEnded: 'Not ended', unexpected: 'Ended unexpectedly', ended: 'Ended' };
const PLAN_WORDS = { live: 'Live now', notEnded: 'Not ended', ended: 'Ended', canceled: 'Cancelled', planned: '' };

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
const wordOf = (status) => WORDS[status] || WORDS.ended;

// The plan's state and the server's word for it. `row` is the bound LibSession row (null: none saved yet, so the plan's own state stands).
// `expired` (planned and past its 7 days, I16) reads "Missed": clients never count hours themselves (D4).
function planStateOf(plan, status, expired = false) {
  let state = plan.state;
  if (state === 'live' && status && status !== 'live') state = status === 'notEnded' ? 'notEnded' : 'ended';
  return { state, stateWord: state === 'planned' && expired ? 'Missed' : PLAN_WORDS[state] !== undefined ? PLAN_WORDS[state] : '' };
}

// primeLive(keys) (async, optional): reads the shared room state of keys with no room in this process, so the sync roomLive answers right (cohost.primeLive).
function makeLifecycle({ clock = Date.now, roomLive = null, primeLive = null, bootAt = clock() } = {}) {
  const ctx = { liveOf: roomLive, bootAt };
  return {
    bootAt, roomLive, OPEN_MAX_MS,
    prime: async (keys) => { if (primeLive) { try { await primeLive(keys.filter(Boolean)); } catch (_) { /* what is known stands */ } } }, GONE_MS, ROOM_KEY,
    statusOf: (row, now = clock()) => statusOf(row, now, ctx),
    wordOf,
    // The newest row of a room (the key is shared by every visit of that room): rows is a LibSession list.
    boundRow: (rows) => rows.slice().sort((a, b) => num(b.started) - num(a.started))[0] || null,
    planOf: (plan, row, now = clock(), expired = false) => planStateOf(plan, row ? statusOf(row, now, ctx) : '', expired),
  };
}

module.exports = { makeLifecycle, statusOf, wordOf, planStateOf, OPEN_MAX_MS, GONE_MS, ROOM_KEY, WORDS };
