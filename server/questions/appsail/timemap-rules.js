'use strict';
// Time maps (docs/specs/time-maps.md TM1 to TM20): how a finished video's time lines up with the take clock, where every timed item
// of a session is stamped. Pure: no network, no clock.
//
//   {"v":1,"length":118.4,"segs":[
//      {"takeNo":1,"take":"Take 1.mp4","src":[2000,61000],"out":0,"rate":1},      take milliseconds -> output seconds, `rate` times as fast
//      {"media":"intro.mp4","out":73.5,"len":5}                                     inserted media: it holds no items
//   ]}
//
// A segment's output length is (src end - src start) / 1000 / rate. Segments may sit in any order in the output (`out`), so cuts,
// reordering, speed, joined takes, inserted media and section clips are all the same shape. Nothing here ever rewrites an item.

const MAX_SEGS = 2000;
const MAX_CHARS = 60000;         // the sidecar and the answers
const COLUMN_CHARS = 10000;      // LibRender.timemap (Text): a longer map lives only in the `.timemap.json` sidecar in WorkDrive
const MIN_RATE = 0.1, MAX_RATE = 16;
const MAX_SECONDS = 1e6;
const SIDECAR_EXT = '.timemap.json';

const finite = (v) => typeof v === 'number' && Number.isFinite(v);
const r3 = (v) => Math.round(v * 1000) / 1000;
const name = (v) => (typeof v === 'string' ? v.replace(/[\u0000-\u001f\u007f]/g, ' ').trim().slice(0, 200) : '');

function cleanSeg(s) {
  if (!s || typeof s !== 'object') return null;
  if (!finite(s.out) || s.out < 0 || s.out > MAX_SECONDS) return null;
  if (typeof s.media === 'string' || s.media === true) {
    if (!finite(s.len) || !(s.len > 0) || s.len > MAX_SECONDS) return null;
    return { media: name(s.media) || 'media', out: r3(s.out), len: r3(s.len) };
  }
  const takeNo = Number(s.takeNo);
  if (!Number.isInteger(takeNo) || takeNo < 1 || takeNo > 9999) return null;
  if (!Array.isArray(s.src) || s.src.length !== 2 || !finite(s.src[0]) || !finite(s.src[1])) return null;
  const a = Math.round(s.src[0]), b = Math.round(s.src[1]);
  if (a < 0 || !(b > a) || b > MAX_SECONDS * 1000) return null;
  const rate = s.rate === undefined ? 1 : s.rate;
  if (!finite(rate) || rate < MIN_RATE || rate > MAX_RATE) return null;
  const out = { takeNo, src: [a, b], out: r3(s.out), rate: r3(rate) === 0 ? rate : r3(rate) };
  const take = name(s.take);
  if (take) out.take = take;
  return out;
}

// What the server keeps: a map object, or null when it is not a usable map. A segment that is not usable makes the whole map unusable
// (a half map would place items wrongly, which is worse than none).
function clean(input) {
  let m = input;
  if (typeof m === 'string') { if (m.length > MAX_CHARS) return null; try { m = JSON.parse(m); } catch (_) { return null; } }
  if (!m || typeof m !== 'object' || m.v !== 1 || !Array.isArray(m.segs) || m.segs.length < 1 || m.segs.length > MAX_SEGS) return null;
  const segs = [];
  for (const s of m.segs) { const c = cleanSeg(s); if (!c) return null; segs.push(c); }
  const end = Math.max(...segs.map(segEnd));
  const length = finite(m.length) && m.length >= 0 && m.length <= MAX_SECONDS ? r3(m.length) : r3(end);
  const out = { v: 1, length, segs };
  return JSON.stringify(out).length > MAX_CHARS ? null : out;
}

// Where a segment ends in the output, seconds.
function segEnd(s) { return s.media !== undefined ? s.out + s.len : s.out + (s.src[1] - s.src[0]) / 1000 / (s.rate || 1); }

// The text for the LibRender.timemap column: '' when the map is too long (the sidecar then holds it) or absent.
function toColumn(map) {
  const c = clean(map);
  if (!c) return '';
  const text = JSON.stringify(c);
  return text.length > COLUMN_CHARS ? '' : text;
}
const fromColumn = (text) => (typeof text === 'string' && text ? clean(text) : null);

// The recording itself: output second t is take millisecond t*1000 of take 1 (several takes: pass the takes' lengths in seconds, they follow each other).
function identity(lengthSeconds, takeNo = 1) {
  const len = finite(lengthSeconds) && lengthSeconds > 0 ? Math.min(lengthSeconds, MAX_SECONDS) : 0;
  if (!len) return null;
  return { v: 1, length: r3(len), segs: [{ takeNo, src: [0, Math.round(len * 1000)], out: 0, rate: 1 }] };
}

// A section clip file: it starts at `clipStartMs` of the take and runs to `endMs` (the clip may begin a little before the section: keyframes).
function section(clipStartMs, endMs, takeNo = 1) {
  const a = Math.max(0, Math.round(Number(clipStartMs) || 0)), b = Math.round(Number(endMs) || 0);
  if (!(b > a)) return null;
  return { v: 1, length: r3((b - a) / 1000), segs: [{ takeNo: Math.max(1, Math.floor(Number(takeNo)) || 1), src: [a, b], out: 0, rate: 1 }] };
}

// "<dir>/<base>.timemap.json" for the video at `path` (its extension replaced).
function sidecarPath(path) {
  const p = String(path || '');
  const slash = p.lastIndexOf('/'), dot = p.lastIndexOf('.');
  return (dot > slash + 1 ? p.slice(0, dot) : p) + SIDECAR_EXT;
}
// The sidecar's file in a flat list [{id, path}], or null.
const findSidecar = (files, videoPath) => {
  const want = sidecarPath(videoPath).toLowerCase();
  return (files || []).find((f) => f && typeof f.path === 'string' && f.path.toLowerCase() === want) || null;
};

module.exports = { MAX_SEGS, MAX_CHARS, COLUMN_CHARS, SIDECAR_EXT, clean, toColumn, fromColumn, identity, section, sidecarPath, findSidecar, segEnd };
