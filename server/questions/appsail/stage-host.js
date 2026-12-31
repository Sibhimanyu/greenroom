'use strict';
// Is a Rooms room's Mac still there? (day-27-host-gone). Only rooms (`anytime`); an everyday session is judged as before.
// The Mac is seen by any call, or an open stream, with its host key, on the stage or the co-host side. Both sides share one record
// (rh, room-store.js), so any instance knows. Lost after LV.HOST_LOST_MS, gone after LV.HOST_END_MS.
const LV = require('./live-rules');
const { findTeamSession } = require('./team');
const { makeRoomStore } = require('./room-store');

const COVER_MS = 5000;     // at most one shared write per room in this long, and none while the record already covers it
const ASK_MS = 30000;      // how long "not a room" stands before the store is asked again

function makeStageHost({ cache, clock = Date.now, instanceId = 'i' }) {
  const rs = makeRoomStore({ cache, clock, instanceId });

  // Sets st.anytime (and the audience code) once the store says this is a room. `fresh`: ask now.
  async function isRoom(st, store, now, { fresh = false } = {}) {
    if (st.anytime) return true;
    if (store) st.store = store;
    if (!st.store || (!fresh && st.askedAt !== undefined && now - st.askedAt < ASK_MS)) return false;
    st.askedAt = now;
    try {
      const s = await findTeamSession(st.store, st.sessionCode);
      if (s && s.anytime) { st.anytime = true; st.audienceCode = s.code; }
    } catch (_) { /* asked again later */ }
    return !!st.anytime;
  }

  // The Mac was here. The time is kept for every room; only a Rooms room is written down.
  async function heard(st, now) {
    st.seenAt = Math.max(st.seenAt || 0, now);
    if (!st.anytime || (st.wroteAt !== undefined && st.phase !== 'lost' && now - st.wroteAt < COVER_MS)) return;
    st.wroteAt = now;
    const cur = await rs.host(st.key);
    if (cur && !cur.lost && cur.seenAt > now - COVER_MS) return;
    await rs.seen(st.key, now, { force: true });
  }

  // -> {phase: 'live'|'lost'|'gone', last}. A cache that cannot be asked changes nothing.
  async function look(st, now, connected) {
    if (connected) { await heard(st, now); return { phase: 'live', last: st.seenAt }; }
    let last = st.seenAt || 0;
    if (cache.ask) { const r = await cache.ask('rh:' + st.key); if (!r.known) return { phase: st.phase || 'live', last }; }
    const rh = await rs.host(st.key);
    if (rh) last = Math.max(last, rh.seenAt);
    return { phase: LV.hostPhase(last, now), last };
  }

  // True for exactly one of those who ask (the co-host side asks under its own name).
  const claimEnd = (st) => rs.claimEnd(st.key, instanceId + ':stage');

  return { isRoom, heard, look, claimEnd };
}

module.exports = { makeStageHost, COVER_MS };
