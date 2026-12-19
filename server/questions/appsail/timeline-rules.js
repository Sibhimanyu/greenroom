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
  try { const o = JSON.parse(text); return o && o.v === 1 ? o : null; } catch (_) { return null; }
}

module.exports = { cleanRecording, parseRecording, MAX_CLIPS, MAX_QUESTIONS, MAX_JSON };
