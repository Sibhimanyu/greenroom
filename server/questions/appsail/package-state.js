'use strict';
// The ONE source of truth for the state of a cloud copy (docs/specs/workdrive-sharing.md "Source of truth", W140 on): the
// LibPackage row on the server, moved only by this state machine. The web app and the Mac both draw what `derive` says.
//
//   (new row) -> pending --begin--> uploading --commit--> ready
//                  |                  |  ^                  |
//                  |                  |  +-----begin--------+   (an update of a ready copy: ready stays the live one)
//                  +--cancel/fail-----+--> canceled | failed --begin--> uploading
//   stale is NOT stored: a pending/uploading row with no progress for STALE_MS reads as "stale" (computed on read, no cron).
//
// Columns (LibPackage): state (text), committed (bigint, ms of the last commit; 0 = never), up_done, up_total, up_at (bigint:
// progress bytes, and when the Mac last said anything), poster_id (text, WorkDrive id of poster.jpg). folder_id/size/length_s/updated as before.
// Pure: no network, no clock of its own.
const STALE_MS = 10 * 60 * 1000;
const STATES = ['pending', 'uploading', 'ready', 'canceled', 'failed'];
const { safePath } = require('./packages-rules');
const num = (v) => Number(v) || 0;

// event -> {from: [states it may start in], to}. Anything else is refused (409 illegal_transition).
const TRANSITIONS = {
  begin: { from: ['pending', 'uploading', 'ready', 'canceled', 'failed'], to: 'uploading' },   // also re-begin after a crash, and an update of a ready copy
  progress: { from: ['uploading'], to: 'uploading' },
  commit: { from: ['uploading'], to: 'ready' },                                             // only after begin; never straight from pending/canceled/failed
  cancel: { from: ['pending', 'uploading'], to: 'canceled' },                                // a ready copy cannot be "canceled": use remove
  fail: { from: ['pending', 'uploading'], to: 'failed' },
};

// The stored state. A row written before this column existed (state empty) with a folder counts as ready: a one-time bridge for
// copies uploaded before the state machine; every new upload goes through begin/commit.
const stored = (row) => (STATES.includes(row.state) ? row.state : (row.folder_id ? 'ready' : 'pending'));
// Is there a committed (live) copy people can open? Never inferred from folder_id for a row that has a state.
const isLive = (row) => (STATES.includes(row.state) ? num(row.committed) > 0 : !!row.folder_id);

// The video was found deleted from WorkDrive (gone.js).
const isGone = (row) => num(row.up_done) < 0;

function percentOf(row) {
  if (isGone(row)) return null;   // how far a replacement has got is not kept
  const total = num(row.up_total);
  return total > 0 ? Math.max(0, Math.min(100, Math.floor((num(row.up_done) / total) * 100))) : null;
}

// What every surface draws. `state`: ready | uploading | canceled | failed | stale | pending. `ready` = a live copy exists
// (an update in progress, canceled or failed leaves it true: the previous version stays the live one).
function derive(row, now) {
  const s = stored(row);
  const live = isLive(row);
  let state = s;
  const since = num(row.up_at) || num(row.created) || num(row.updated);
  if ((s === 'uploading' || s === 'pending') && now - since > STALE_MS) state = 'stale';
  if (s === 'ready' && !live) state = 'pending';
  return { state, ready: live, percent: s === 'uploading' ? percentOf(row) : null, updating: live && state !== 'ready' };
}

// Try one event. -> {ok: true, to, patch, remove?} or {ok: false, code: 'illegal_transition', from}.
// `remove`: a canceled FIRST upload leaves nothing worth keeping, so the row goes (the caller deletes it and trashes the partial folder).
function apply(row, event, now, data = {}) {
  const t = TRANSITIONS[event];
  const from = stored(row);
  if (!t || !t.from.includes(from)) return { ok: false, code: 'illegal_transition', from, event };
  if (event === 'cancel' && !isLive(row)) return { ok: true, to: 'canceled', remove: true, patch: {} };
  const patch = { state: t.to, up_at: now };
  // A copy marked deleted (gone-rules.js) stays marked, and stays on its old folder, until the new one is committed: a stopped or
  // abandoned upload shows nobody a part-filled copy, and a restore of the old folder still works.
  const lost = isGone(row);
  if (event === 'begin') {
    patch.up_done = lost ? -1 : 0; patch.up_total = Math.max(0, Math.floor(num(data.totalBytes)));
    if (data.folderId && !lost) patch.folder_id = data.folderId;
  }
  if (event === 'progress') {
    patch.up_total = Math.max(0, Math.floor(num(data.totalBytes)) || num(row.up_total));
    patch.up_done = lost ? -1 : Math.max(0, Math.min(Math.floor(num(data.doneBytes)), patch.up_total || Infinity));
  }
  if (event === 'commit') {
    patch.committed = now; patch.up_done = num(row.up_total); patch.updated = now;
    for (const k of ['folder_id', 'dc', 'size', 'length_s', 'poster_id']) if (data[k] !== undefined) patch[k] = data[k];
  }
  return { ok: true, to: t.to, patch };
}

// The `cloud` object a list or session answer carries (the key and folder id only for the owner).
function cloudView(row, now, mine, withFolder = mine) {
  const d = derive(row, now);
  return {
    key: mine ? String(row.pkg_key || '') : '', folderId: withFolder ? String(row.folder_id || '') : '', dc: withFolder ? String(row.dc || '') : '',
    ready: d.ready, state: d.state, percent: d.percent, updating: d.updating,
    ...(isGone(row) ? { gone: true } : {}),
    size: num(row.size), lengthSeconds: num(row.length_s), updated: num(row.updated), committed: num(row.committed),
  };
}

// Does a commit's manifest match what WorkDrive holds? `claimed`: [{path,id,size}] (manifest file, main video, poster) from the Mac;
// `tree`: [{path,id,size}] from WorkDrive. -> {ok, posterId} or {ok: false, reason}.
const MANIFEST_NAME = 'greenroom-share.json';
function verifyCommit(claimed, tree) {
  if (!Array.isArray(claimed) || !claimed.length || claimed.length > 40) return { ok: false, reason: 'The upload list is missing.' };
  if (!claimed.some((f) => f && f.path === MANIFEST_NAME)) return { ok: false, reason: 'The upload list has no manifest.' };
  const have = new Map((tree || []).map((f) => [f.path, f]));
  let posterId = '';
  for (const c of claimed) {
    const w = c && have.get(c.path);
    if (!w) return { ok: false, reason: `${c && c.path} is not in WorkDrive.` };
    if (num(c.size) !== num(w.size)) return { ok: false, reason: `${c.path} is not the size the Mac sent.` };
    if (c.id && String(c.id) !== String(w.id)) return { ok: false, reason: `${c.path} is not the file the Mac sent.` };
    if (c.poster) posterId = String(w.id);
  }
  return { ok: true, posterId };
}

// The manifest (greenroom-share.json) names every file of the package with its size: each must be in WorkDrive with that size. `ok` is the answer of
// verifyCommit, passed through when all are there. A path WorkDrive's listing could never show (packages-rules safePath) is not asked for.
function verifyManifest(text, tree, ok) {
  let list;
  try { list = JSON.parse(text).files; } catch (_) { list = null; }
  if (!Array.isArray(list)) return { ok: false, reason: 'The manifest in WorkDrive cannot be read.' };
  const same = (p) => p.normalize('NFC');   // a Mac may spell an accent as two characters where WorkDrive uses one
  const have = new Map((tree || []).map((f) => [same(f.path), f]));
  for (const c of list) {
    const path = String((c && c.path) || '');
    if (!safePath(path) || path === MANIFEST_NAME) continue;
    const w = have.get(same(path));
    if (!w) return { ok: false, reason: `${path} is not in WorkDrive.` };
    if (num(c.size) !== num(w.size)) return { ok: false, reason: `${path} is not the size the Mac sent.` };
  }
  return ok;
}

module.exports = { verifyManifest, STALE_MS, STATES, TRANSITIONS, MANIFEST_NAME, stored, isLive, isGone, derive, apply, cloudView, verifyCommit, percentOf };
