'use strict';
// Pure rules for renders (docs/specs/workdrive-sharing.md W169, W170): a finished video the owner or an editor sends into the package's
// `renders/` folder. A row (LibRender) lives uploading -> ready, or ends failed (stale or by the Mac) or canceled. No network, no clock of its own.
const P = require('./packages-rules');
const TM = require('./timemap-rules');

const STALE_MS = 30 * 60 * 1000;          // an upload nobody has spoken for in 30 minutes is failed
const MAX_BYTES = 16 * 1073741824;
const STATES = ['uploading', 'ready', 'failed', 'canceled'];
const num = (v) => Number(v) || 0;
const clean = (v, max) => (typeof v === 'string' ? v.replace(/[\u0000-\u001f\u007f]/g, ' ').replace(/\s+/g, ' ').trim().slice(0, max) : '');

const sourceOf = (row) => 'render:' + row.id;
// The state people see: an uploading row that went quiet reads as failed.
function derive(row, now) {
  if (!row) return 'failed';
  const s = STATES.includes(row.state) ? row.state : 'failed';
  return s === 'uploading' && now - num(row.up_at || row.made) > STALE_MS ? 'failed' : s;
}
// POST renders body -> {name, size, lengthSeconds} | {error}. The name is the file the Mac will put in renders/: a video file name, no path.
function parseCreate(b) {
  b = b && typeof b === 'object' ? b : {};
  const name = clean(b.name, 120);
  if (!name || /[\/\\]/.test(name) || name.startsWith('.') || !P.videoType(name)) return { error: 'A render is a video file (.mp4, .m4v, .mov or .webm).' };
  const size = Math.floor(num(b.size));
  if (!(size > 0)) return { error: 'Say how big the render is.' };
  if (size > MAX_BYTES) return { error: 'That render is bigger than Greenroom sends (16 GB).' };
  const out = { name, size, lengthSeconds: Math.max(0, Math.floor(num(b.lengthSeconds))) };
  const timeMap = b.timeMap === undefined || b.timeMap === null ? null : TM.clean(b.timeMap);
  if (timeMap) out.timeMap = timeMap;
  const versionId = clean(b.versionId, 64);
  if (versionId) out.versionId = versionId;
  const auto = parseAuto(b);
  if (auto) out.auto = auto;
  return out;
}
// The mark on a video the Mac made by itself from a saved edit (SV8): which take it is. Anything odd is no mark (the render is still sent).
function parseAuto(b) {
  const takeFile = clean(b && b.takeFile, 120), takeNo = Math.floor(num(b && b.takeNo));
  return b && b.auto === true && takeFile && !/[\/\\]/.test(takeFile) && takeNo >= 1 && takeNo < 1000 ? { takeFile, takeNo } : null;
}
// SV8: which rows the automatic video `made` replaces. The same person's older automatic videos of the same take; never one sent by hand,
// never another person's, never the one the session has pinned.
function superseded(rows, made, play, now) {
  if (!P.isAutoRender(made)) return [];
  return (rows || []).filter((r) => String(r.id) !== String(made.id) && P.isAutoRender(r) && String(r.by_id) === String(made.by_id)
    && String(r.take_file) === String(made.take_file) && ['ready', 'failed'].includes(derive(r, now)) && num(r.made) < num(made.made) && sourceOf(r) !== play);
}
// What follows what. {ok, patch} | {ok:false}. Only an uploading row moves; a ready one answers commit again with itself (the Mac may repeat).
function apply(row, event, now, data = {}) {
  const st = derive(row, now);
  if (event === 'progress') return st === 'uploading' ? { ok: true, patch: { up_done: Math.max(0, Math.min(num(row.size), Math.floor(num(data.doneBytes)))), up_at: now, ...(data.fileId ? { file_id: String(data.fileId) } : {}) } } : { ok: false };
  if (event === 'commit') {
    if (st === 'ready') return { ok: true, patch: {}, already: true };
    return st === 'uploading' ? { ok: true, patch: { state: 'ready', file_id: String(data.fileId), up_done: num(row.size), up_at: now, ...(data.lengthSeconds > 0 ? { length_s: data.lengthSeconds } : {}) } } : { ok: false };
  }
  if (event === 'cancel') return st === 'uploading' || st === 'failed' ? { ok: true, patch: { state: 'canceled', up_at: now } } : { ok: false };
  return { ok: false };
}
const percentOf = (row) => (num(row.size) > 0 ? Math.max(0, Math.min(100, Math.floor((num(row.up_done) / num(row.size)) * 100))) : 0);
// The row's time map from its column (null when absent or too long for the column: the sidecar then holds it).
const mapOf = (row) => TM.fromColumn(row && row.timemap);
// The public view of a row. `meId`: the caller's user id (mine). No email, no file id.
function view(row, now, meId) {
  const state = derive(row, now);
  return { id: String(row.id), name: row.name || '', size: num(row.size), lengthSeconds: num(row.length_s), by: row.by_name || row.by_email || '', at: num(row.made), state, percent: state === 'ready' ? 100 : percentOf(row), mine: String(row.by_id) === String(meId), source: sourceOf(row), ...(mapOf(row) ? { timeMap: mapOf(row) } : {}), ...(row.version_id ? { versionId: String(row.version_id) } : {}), ...(P.isAutoRender(row) ? { auto: true, takeNo: Number(row.take_no) } : {}) };
}
// Who sees a row in a list: everyone sees ready ones; the uploader and the owner also see the ones still going or failed; a canceled one nobody does.
function visible(row, now, { meId, isOwner }) {
  const st = derive(row, now);
  if (st === 'ready') return true;
  if (st === 'canceled') return false;
  return isOwner || String(row.by_id) === String(meId);
}
// The latest ready render's source, '' when none.
const latestReady = (rows, now) => {
  const r = (rows || []).filter((x) => derive(x, now) === 'ready').sort((a, b) => num(b.made) - num(a.made))[0];
  return r ? sourceOf(r) : '';
};

module.exports = { STALE_MS, MAX_BYTES, STATES, sourceOf, derive, parseCreate, parseAuto, superseded, apply, percentOf, mapOf, view, visible, latestReady };
