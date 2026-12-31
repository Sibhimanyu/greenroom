'use strict';
// Live truth, pure rules (docs/specs/live-truth.md LT1 to LT24). No I/O, no clock, no randomness.
// The host is judged by the time of its LAST CALL, never by an open socket. Recording state, the gate for items and every stamp come from the
// ledger's rec.* events, so there is one clock and one truth.
const L = require('./ledger-rules');
const SR = require('./section-rules');

const HOST_LOST_MS = 20000;        // LT1: 20 s without any host call: the host is lost
const HOST_END_MS = 10 * 60000;    // LT2: 10 min without it: the server ends the session
const BEAT_MS = 5000;              // LT7: a keep-alive on every SSE stream this often
const ENDED_KEEP_MS = 24 * 3600 * 1000;

// 'live' | 'lost' | 'gone'. `lastCall` is the time of the last host call (ms); 0 / unknown counts as just now (a room made this instant).
function hostPhase(lastCall, now) {
  if (!(lastCall > 0)) return 'live';
  const quiet = now - lastCall;
  return quiet > HOST_END_MS ? 'gone' : quiet > HOST_LOST_MS ? 'lost' : 'live';
}

// The rec.* events in time order, the latest version of each (a real stop replaces a synthetic one as a newer version of the same eid).
function recsOf(events) {
  const by = new Map();
  for (const e of events || []) {
    if (!e || typeof e.kind !== 'string' || !e.kind.startsWith('rec.')) continue;
    const have = by.get(e.eid);
    if (!have || e.ver > have.ver || (e.ver === have.ver && L.seqCmp(e.seq, have.seq) > 0)) by.set(e.eid, e);
  }
  return [...by.values()].sort((a, b) => (a.at - b.at) || L.seqCmp(a.seq, b.seq));
}

// What the recording is now, from the rec.* events. takes = how many rec.start there are (also the number the next take gets, minus one).
function takeState(events) {
  const st = { takes: 0, open: false, paused: false, takeNo: null, lastTakeNo: null, startedAt: null, pausedAt: null, pausedTotalMs: 0 };
  for (const e of recsOf(events)) {
    if (e.kind === 'rec.start') {
      st.takes += 1;
      st.open = true; st.paused = false; st.takeNo = e.take_no != null ? e.take_no : st.takes; st.lastTakeNo = st.takeNo;
      st.startedAt = e.at; st.pausedAt = null; st.pausedTotalMs = 0;
    } else if (e.kind === 'rec.pause') {
      if (st.open && !st.paused) { st.paused = true; st.pausedAt = e.at; }
    } else if (e.kind === 'rec.resume') {
      if (st.open && st.paused) { st.pausedTotalMs += Math.max(0, e.at - st.pausedAt); st.paused = false; st.pausedAt = null; }
    } else if (e.kind === 'rec.stop') {
      if (st.open) { st.open = false; st.paused = false; st.pausedAt = null; }
    }
  }
  return st;
}
const nextTakeNo = (events) => takeState(events).takes + 1;

// The room state every page and the Mac read: {host, ended, endedBy?, recording, takeNo, takes, pausedTotalMs, startedAt, pausedAt, now}.
// `takeNo` is the open take (null when nothing records); `takes` how many have started (so a page can say "before the first" or "between").
function roomState({ events = [], hostLost = false, ended = false, endedBy = '', now = 0 } = {}) {
  const t = takeState(events);
  const recording = !t.open ? 'off' : t.paused ? 'paused' : 'on';
  return {
    host: hostLost ? 'lost' : 'live', ended: ended === true, ...(ended && endedBy ? { endedBy: String(endedBy).slice(0, 80) } : {}),
    recording, takeNo: t.open ? t.takeNo : null, takes: t.takes, pausedTotalMs: t.pausedTotalMs,
    startedAt: t.open ? t.startedAt : null, pausedAt: t.paused ? t.pausedAt : null, now,
  };
}
// What the audience may see: no names.
const publicRoom = (s) => {
  if (!s) return null;
  const { endedBy, ...rest } = s;
  return rest;
};
// Same meaning, ignoring the clock: a push would tell the page nothing new.
const sameRoom = (a, b) => {
  if (!a || !b) return a === b;
  const { now: x, ...ra } = a, { now: y, ...rb } = b;
  return JSON.stringify(ra) === JSON.stringify(rb);
};
// A state for a room that is not here (the Mac never opened it, or it has gone): nothing records.
const emptyRoom = (now = 0) => roomState({ events: [], now });

// ---- the gate (LT10): questions, crew notes, audience reactions and chat only while a take is open (paused counts) and the host is not lost.
// {ok:true} | {ok:false, phase: 'lost'|'before'|'between'}
function gate(events, hostLost = false) {
  if (hostLost) return { ok: false, phase: 'lost' };
  const t = takeState(events);
  if (t.open) return { ok: true };
  return { ok: false, phase: t.takes === 0 ? 'before' : 'between' };
}
const GATE_ERROR = 'not_recording';
const gateBody = (g) => ({ error: GATE_ERROR, phase: g.phase });

// ---- stamps (LT11): {take_ms, take_no} for an item made at `wallMs`, only from the ledger's rec events; null when no take is open.
function stamp(events, wallMs) {
  const recs = recsOf(events);
  const at = L.takeAt(recs, wallMs);
  if (!at) return null;
  return { take_ms: at.take_ms, take_no: at.take_no != null ? at.take_no : takeState(recs.filter((e) => e.at <= wallMs)).takeNo };
}

// ---- a producer rec.* event (LT3 to LT6): the take number is the server's count of rec.start; the others carry the number of the take they belong to.
// `v` is the validated body ({kind, take_no?}). Returns the take number to write.
function takeNoFor(kind, provided, events) {
  const t = takeState(events);
  if (kind === 'rec.start') return t.takes + 1;
  if (provided != null) return provided;
  return t.open ? t.takeNo : t.lastTakeNo;
}

// The synthetic stop to write when the host is lost with a take open: at the last host call, on the take's own clock. null when no take is open.
function syntheticStop(events, lastCall) {
  const recs = recsOf(events);
  const t = takeState(recs);
  if (!t.open) return null;
  const at = Math.max(t.startedAt, lastCall > 0 ? lastCall : t.startedAt);
  const take_ms = L.takeMsAt(recs, at);
  // A take opened again (LS3) and quiet again gets a new client id, or the dedupe would swallow the second stop.
  const was = voidedStop(recs, t.takeNo);
  return { kind: 'rec.stop', take_no: t.takeNo, at, take_ms: take_ms === null ? 0 : take_ms, cid: 'synth-' + t.takeNo + (was ? '-' + was.ver : ''), eid: 'rsy' + t.takeNo, data: { synth: true } };
}
// ---- a gap does not close a take for good (LS3). `rec.void` is a newer version of the synthetic stop's event that cancels it: every rule counts
// only rec.start / pause / resume / stop, so the take is open again. It keeps the cancelled stop's time and take_ms.
// The synthetic stop of take `takeNo` the Mac's "still recording" cancels: only the latest take, only when closed, only when the stop is synthetic.
function reopenableStop(events, takeNo) {
  const t = takeState(events);
  if (t.open || takeNo == null || t.lastTakeNo !== takeNo) return null;
  return replaceableStop(events, takeNo);
}
const voidedStop = (events, takeNo) => recsOf(events).find((e) => e.kind === 'rec.void' && e.take_no === takeNo) || null;
// The section the voided stop closed (closeSectionsAfterStop's own end), to be opened again: {eid, end_ms} | null. A person's end stays.
function sectionToReopen(events, takeNo, stopMs) {
  if (takeNo == null || stopMs == null) return null;
  const open = SR.foldSections(events).filter((e) => !e.deleted && e.take_no === takeNo && e.take_ms != null).sort((a, b) => b.take_ms - a.take_ms)[0];
  if (!open || !(open.data && open.data.closedAtStop === true) || open.end_ms !== Math.max(stopMs, open.take_ms + 1)) return null;
  return { eid: open.eid, end_ms: open.end_ms };
}
// The synthetic stop of take `takeNo` that a real rec.stop replaces: the latest stop of that take, when it is synthetic. null otherwise.
function replaceableStop(events, takeNo) {
  if (takeNo == null) return null;
  const stops = recsOf(events).filter((e) => e.kind === 'rec.stop' && e.take_no === takeNo);
  const last = stops[stops.length - 1];
  return last && last.data && last.data.synth === true ? last : null;
}

// ---- sections (LT13, LT14)
// The on-air presenter's name from the Mac's snapshot (`slideCards`: the card with onAir and isPresenter), or ''.
// Only the card's `name` (the person) counts: a presenter card's `title` may be the generic "Presenter's screen".
function onAirName(state) {
  const cards = state && Array.isArray(state.slideCards) ? state.slideCards : [];
  const c = cards.find((x) => x && x.onAir === true && x.isPresenter === true);
  const n = c && typeof c.name === 'string' ? c.name : '';
  return SR_clean(n);
}
const SR_clean = (n) => L.cleanSectionName(n);
// The auto section a take opens with. `sections` = the section events so far (any kinds); name = the on-air presenter, else "Part N".
// null when this take already has a section (the Mac sent its own, or this is a retry): deduped by take_no.
function autoSectionFor({ events = [], takeNo, name = '' }) {
  if (takeNo == null) return null;
  const mine = SR.foldSections(events).filter((e) => !e.deleted && e.take_no === takeNo);
  if (mine.length) return null;
  return { take_no: takeNo, take_ms: 0, name: SR_clean(name) || 'Part ' + takeNo, cid: 'auto-take-' + takeNo };
}
// A Mac section.start that is its own opening of a take whose opening the server already made: {eid, name} to rename instead of adding a second section.
function openingDuplicate({ events = [], takeNo, take_ms, source = 'auto', name = '' }) {
  if (source !== 'auto' || takeNo == null || !(take_ms < SR.AUTO_WINDOW_MS)) return null;
  const mine = SR.foldSections(events).filter((e) => !e.deleted && e.take_no === takeNo);
  if (mine.length !== 1) return null;
  const e = mine[0];
  if (!(e.data && e.data.opening === true) || e.take_ms == null || e.take_ms >= SR.AUTO_WINDOW_MS) return null;
  return { eid: e.eid, name: SR_clean(name) || (e.data && e.data.name) || '' };
}
// The section of take `takeNo` that is open (the one with the latest start, not deleted, with no end of its own or one the server set), and the end to give it: {eid, end_ms}.
function sectionToClose(events, takeNo, endMs) {
  if (takeNo == null || endMs == null) return null;
  const mine = SR.foldSections(events).filter((e) => !e.deleted && e.take_no === takeNo && e.take_ms != null).sort((a, b) => b.take_ms - a.take_ms);
  const open = mine[0];
  if (!open) return null;
  if (open.end_ms != null && !(open.data && open.data.closedAtStop === true)) return null;   // a person's own end stays
  if (open.end_ms === endMs) return null;
  return { eid: open.eid, end_ms: Math.max(endMs, open.take_ms + 1) };
}

// ---- the stale presenter code (LT20): what a page does with the answer of GET /api/stage/<pc>/mode for a remembered code.
const STALE_LINE = 'That session has ended. Enter the new code from the host.';

module.exports = {
  HOST_LOST_MS, HOST_END_MS, BEAT_MS, ENDED_KEEP_MS, GATE_ERROR, STALE_LINE,
  hostPhase, recsOf, takeState, nextTakeNo, roomState, publicRoom, sameRoom, emptyRoom, gate, gateBody, stamp, takeNoFor, syntheticStop, replaceableStop, reopenableStop, voidedStop, sectionToReopen,
  onAirName, autoSectionFor, openingDuplicate, sectionToClose,
};
