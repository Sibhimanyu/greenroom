'use strict';
// The recording facts the Mac sends with a saved session (docs/specs/session-timeline.md T3): where the recording began on the wall clock,
// its clips, and what happened to each audience question on the recording's own clock (seconds from the first frame, pauses removed).
// Kept as one JSON text in LibSession.timeline and given back untouched in the session detail. Pure: no clock, no store.
//   { v: 1, startedAt: ms|null, length: sec|null, pauses?: [[ms, ms]],
//     clips: [{id, start, end, at?}],                       seconds into the recording; `at` is when the key was pressed (ms)
//     questions: [{id, asked: sec|null, shows: [[sec, sec|null]], answered: sec|null}] }   a null end means "until the recording ended"
const MAX_CLIPS = 100;
const MAX_QUESTIONS = 300;
const MAX_SHOWS = 20;
const MAX_PAUSES = 200;
const MAX_JSON = 9900;   // LibSession.timeline is a Text column: 10,000 characters on Catalyst
const ID_RE = /^[A-Za-z0-9_-]{1,48}$/;

const sec = (v) => (typeof v === 'number' && Number.isFinite(v) && v >= 0 && v < 1e6 ? Math.round(v * 1000) / 1000 : null);
const ms = (v) => (typeof v === 'number' && Number.isFinite(v) && v > 0 && v < 1e14 ? Math.floor(v) : null);

function cleanRecording(v) {
  if (!v || typeof v !== 'object' || Array.isArray(v)) return null;
  const clips = [];
  for (const c of Array.isArray(v.clips) ? v.clips : []) {
    if (clips.length >= MAX_CLIPS) break;
    const start = sec(c && c.start), end = sec(c && c.end);
    if (start === null || end === null || end <= start || !ID_RE.test(String(c.id || ''))) continue;
    const clip = { id: String(c.id), start, end };
    const at = ms(c.at); if (at !== null) clip.at = at;
    clips.push(clip);
  }
  const questions = [];
  for (const q of Array.isArray(v.questions) ? v.questions : []) {
    if (questions.length >= MAX_QUESTIONS || !q || !ID_RE.test(String(q.id || ''))) continue;
    const shows = [];
    for (const s of Array.isArray(q.shows) ? q.shows : []) {
      if (shows.length >= MAX_SHOWS || !Array.isArray(s)) continue;
      const a = sec(s[0]), b = s[1] === null || s[1] === undefined ? null : sec(s[1]);
      if (a === null || (b !== null && b < a)) continue;
      shows.push([a, b]);
    }
    const asked = sec(q.asked), answered = sec(q.answered);
    if (asked === null && !shows.length && answered === null) continue;
    questions.push({ id: String(q.id), asked, shows, answered });
  }
  const pauses = [];
  for (const p of Array.isArray(v.pauses) ? v.pauses : []) {
    if (pauses.length >= MAX_PAUSES || !Array.isArray(p)) continue;
    const a = ms(p[0]), b = ms(p[1]);
    if (a !== null && b !== null && b >= a) pauses.push([a, b]);
  }
  const out = { v: 1, startedAt: ms(v.startedAt), length: sec(v.length), clips, questions };
  if (Array.isArray(v.pauses)) out.pauses = pauses;   // present (even empty) only when the Mac knew them
  while (JSON.stringify(out).length > MAX_JSON && (out.questions.length || out.clips.length)) { if (out.questions.length) out.questions.pop(); else out.clips.pop(); }
  if (out.startedAt === null && !out.clips.length && !out.questions.length) return null;
  return out;
}
// The stored text back to an object; null when absent or not ours.
function parseRecording(text) {
  if (!text || typeof text !== 'string') return null;
  try {
    const o = JSON.parse(text);
    if (!o || o.v !== 1) return null;
    delete o.ytGone;   // gone-rules.js keeps its mark in the same text; it is no part of the recording
    return Object.keys(o).length > 1 ? o : null;
  } catch (_) { return null; }
}

// ---- the same facts from the session ledger (session-ledger.md phase 2): question events -> the `questions` of a recording.
// An event is {seq, kind, at, take_ms, take_no, data:{qid}}. A question's `asked` is its `question` event's take time; each `question.shown` opens a stretch and
// the next `question.hidden` or `question.answered` of that question closes it (a stretch still open is `[start, null]`: until the recording ended); `answered`
// is the answered event's take time. Only the first take is told (as the Mac's snapshot did); an event with no take time (nothing was recording) has no place.
function questionsFromEvents(events, { take = null } = {}) {
  const kinds = ['question', 'question.shown', 'question.hidden', 'question.answered'];
  const qs = (events || []).filter((e) => e && kinds.includes(e.kind) && e.data && e.data.qid != null && ID_RE.test(String(e.data.qid)));
  const takes = qs.map((e) => e.take_no).filter((n) => n != null);
  const first = take !== null ? take : takes.length ? Math.min(...takes) : null;
  const secOf = (e) => (e.take_ms == null || (first !== null && e.take_no != null && e.take_no !== first) ? null : sec(e.take_ms / 1000));
  const sorted = qs.slice().sort((a, b) => (a.at - b.at) || (String(a.seq).length - String(b.seq).length) || (String(a.seq) < String(b.seq) ? -1 : String(a.seq) > String(b.seq) ? 1 : 0));
  const by = new Map();
  for (const e of sorted) {
    const id = String(e.data.qid);
    let q = by.get(id);
    if (!q) { q = { id, asked: null, shows: [], answered: null, open: undefined }; by.set(id, q); }
    const t = secOf(e);
    if (e.kind === 'question') { if (q.asked === null) q.asked = t; continue; }
    if (e.kind === 'question.shown') { if (q.open === undefined) q.open = t === null ? false : t; continue; }
    if (q.open !== undefined) { if (q.open !== false) q.shows.push([q.open, t !== null && t >= q.open ? t : null]); q.open = undefined; }
    if (e.kind === 'question.answered' && t !== null) q.answered = t;
  }
  const out = [];
  for (const q of by.values()) {
    if (q.open !== undefined && q.open !== false) q.shows.push([q.open, null]);
    if (q.asked === null && !q.shows.length && q.answered === null) continue;
    out.push({ id: q.id, asked: q.asked, shows: q.shows.slice(0, MAX_SHOWS), answered: q.answered });
  }
  return out.slice(0, MAX_QUESTIONS);
}
// ---- Phase A (session-ledger.md L12): clips and question timings are ledger events for EVERY take, so the web no longer depends on the first-take snapshot.
// A `clip` event: eid c<id>, take_no, take_ms (start) and end_ms in ms, data {id, at?}. Returns the clips of one take in the snapshot's shape (seconds).
function clipsFromEvents(events, take = null) {
  const out = [];
  for (const e of events || []) {
    if (!e || e.kind !== 'clip' || e.deleted || !e.data || !ID_RE.test(String(e.data.id || '')) || e.take_ms == null || e.end_ms == null) continue;
    if (take !== null && e.take_no !== take) continue;
    const start = sec(e.take_ms / 1000), end = sec(e.end_ms / 1000);
    if (start === null || end === null || end <= start) continue;
    const clip = { id: String(e.data.id), start, end };
    const at = ms(e.data.at); if (at !== null) clip.at = at;
    out.push(clip);
  }
  return out.sort((a, b) => a.start - b.start).slice(0, MAX_CLIPS);
}
// The takes the ledger knows, by number: [{no, clips, questions}] (empty when no clip or question event carries a take number).
function takesFromEvents(events) {
  const nos = new Set();
  for (const e of events || []) if (e && (e.kind === 'clip' || e.kind === 'question' || e.kind.startsWith('question.')) && e.take_no != null) nos.add(e.take_no);
  return [...nos].sort((a, b) => a - b).map((no) => ({ no, clips: clipsFromEvents(events, no), questions: questionsFromEvents(events, { take: no }) }));
}
// The newest version of each eid (the store lists every version of an item).
function latestVersions(events) {
  const by = new Map();
  for (const e of events || []) {
    const have = by.get(e.eid);
    if (!have || (e.ver || 1) > (have.ver || 1) || ((e.ver || 1) === (have.ver || 1) && String(e.seq).length >= String(have.seq).length && String(e.seq) >= String(have.seq))) by.set(e.eid, e);
  }
  return [...by.values()];
}
// Public Zoom chat as the page shows it, oldest first. `take` is whole seconds into that take (null when nothing was recording).
function chatFromEvents(events) {
  return latestVersions(events).filter((e) => e.kind === 'chat' && !e.deleted && e.data && e.data.text)
    .sort((a, b) => a.at - b.at).slice(0, 5000)
    .map((e) => ({ id: e.eid, from: String(e.data.from || 'Someone'), text: String(e.data.text), at: e.at, takeNo: e.take_no == null ? null : e.take_no, take: e.take_ms == null ? null : Math.floor(e.take_ms / 1000) }));
}
// Zoom reactions as 10-second buckets in the shape of the audience's ({t, take, n}) plus totals per emoji.
function zoomReactionsFromEvents(events) {
  const byEmoji = {}, buckets = new Map();
  let total = 0;
  for (const e of latestVersions(events)) {
    if (e.kind !== 'zreaction' || e.deleted || !e.data) continue;
    const n = Math.floor(Number(e.data.n)) || 0;
    if (n < 1 || !e.data.emoji) continue;
    byEmoji[e.data.emoji] = (byEmoji[e.data.emoji] || 0) + n; total += n;
    const t = Math.floor(e.at / 10000) * 10000;
    const b = buckets.get(t) || { t, take: e.take_ms == null ? null : Math.floor(e.take_ms / 1000), n: 0 };
    b.n += n; buckets.set(t, b);
  }
  return { total, byEmoji, buckets: [...buckets.values()].sort((a, b) => a.t - b.t) };
}
// What a room recording's owner is shown of its reactions over time: {step, total, steps: [{takeNo, take, counts}]}, take in whole
// seconds on the chat's clock, null when there is nothing. The Mac's own counts (`reactsum`) when it sent them; for a recording
// with none, the service's 10-second totals (`buckets`: the questions page's) and the call's (`zreaction`). Names are in neither.
const GRAPH_STEP = 10;
function reactionGraph(events, buckets = []) {
  const at = new Map();
  let total = 0;
  const add = (takeNo, second, counts) => {
    if (takeNo == null || second == null || !(second >= 0)) return;
    const take = Math.floor(second / GRAPH_STEP) * GRAPH_STEP, key = takeNo + ':' + take;
    const step = at.get(key) || { takeNo, take, counts: {} };
    for (const [emoji, raw] of Object.entries(counts || {})) {
      const n = Math.floor(Number(raw)) || 0;
      if (n > 0) { step.counts[emoji] = (step.counts[emoji] || 0) + n; total += n; at.set(key, step); }
    }
  };
  const live = latestVersions(events).filter((e) => !e.deleted && e.data);
  const sent = live.filter((e) => e.kind === 'reactsum');
  if (sent.length) {
    const rev = new Map();
    for (const e of sent) rev.set(e.take_no, Math.max(rev.get(e.take_no) || 0, e.data.rev));
    for (const e of sent) if (e.data.rev === rev.get(e.take_no)) for (const [second, counts] of e.data.steps) add(e.take_no, second, counts);
  } else {
    for (const b of buckets) add(b.take_no, b.take, b.counts);
    for (const e of live) if (e.kind === 'zreaction' && e.take_ms != null) add(e.take_no, e.take_ms / 1000, { [e.data.emoji]: e.data.n });
  }
  if (!total) return null;
  return { step: GRAPH_STEP, total, steps: [...at.values()].sort((a, b) => (a.takeNo - b.takeNo) || (a.take - b.take)) };
}
// The recording the session page gets: the stored snapshot, with its `questions` replaced by the ledger's when the ledger has any (the snapshot is the fallback).
function withLedgerQuestions(recording, events, startedAtMs = null) {
  const questions = questionsFromEvents(events);
  const clips = clipsFromEvents(events, takesFromEvents(events)[0] ? takesFromEvents(events)[0].no : null);
  if (!questions.length && !clips.length) return recording;
  const base = recording || { v: 1, startedAt: ms(startedAtMs), length: null, clips: [] };
  return { ...base, ...(questions.length ? { questions } : {}), ...(clips.length ? { clips } : {}) };
}

module.exports = { clipsFromEvents, takesFromEvents, latestVersions, chatFromEvents, zoomReactionsFromEvents, reactionGraph, questionsFromEvents, withLedgerQuestions, cleanRecording, parseRecording, MAX_CLIPS, MAX_QUESTIONS, MAX_JSON };
