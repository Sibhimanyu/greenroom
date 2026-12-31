'use strict';
// A video deleted straight in WorkDrive or YouTube (plans/rooms/briefs/day-30-deleted-in-the-cloud.md): every decision, no network.
// Unsure is never gone. What is known is kept in columns that exist:
//   WorkDrive  LibPackage.up_done = -1 (kept through a replacement upload until its commit; package-state.js)
//   YouTube    a `ytGone: <video id>` key in the LibSession.timeline JSON (another id set later makes it say nothing)
const PS = require('./package-state');
const R = require('./packages-rules');

const DELETED = 'This video was deleted.';
const TRASHED = ['51', '61'];              // WorkDrive's status of an item in the trash, and of one deleted for good (1 = there)
const SETTLE_MS = 10 * 60 * 1000;          // a listing with no video is not believed this soon after an upload
const PROCESSING_MS = 60 * 60 * 1000;      // nor a YouTube 404 this soon after our own upload finished
const MAX_JSON = 9900;                     // LibSession.timeline: 10,000 characters
const num = (v) => Number(v) || 0;

const isTrashedStatus = (s) => TRASHED.includes(String(s));
// GET files/<id>: 'gone' | 'there' | 'unsure'.
function itemState(status, json) {
  if (status === 404) return 'gone';
  const data = status === 200 && json && json.data;
  if (!data) return 'unsure';
  return isTrashedStatus((data.attributes || {}).status) ? 'gone' : 'there';
}
// YouTube's oEmbed answer about one video. 401 and 403 are private or not embeddable: it is there.
const youtubeState = (status) => (status === 404 ? 'gone' : status === 200 || status === 401 || status === 403 ? 'there' : 'unsure');
const youtubeAsk = (id) => 'https://www.youtube.com/oembed?format=json&url=' + encodeURIComponent('https://www.youtube.com/watch?v=' + id);

// Is there anything in the folder's listing to play?
const playable = (files) => !!R.pickPreview(files) || (files || []).some((f) => f && R.isRenderPath(f.path) && R.videoType(f.path));
// Did the package's manifest name a video a browser would be given? Unreadable: no evidence either way (null).
function manifestHadVideo(text) {
  try { const list = JSON.parse(text).files; return Array.isArray(list) ? !!R.pickPreview(list.map((f) => ({ path: String((f && f.path) || '') }))) : null; } catch (_) { return null; }
}
// An ordinary update is writing into the folder: nothing about it can be judged. A marked copy's replacement writes elsewhere,
// so its old folder is still looked at (a restore there is noticed).
const uploadingInPlace = (pkg) => PS.stored(pkg) === 'uploading' && !PS.isGone(pkg);
// Only a copy not on its way up (or one already marked, whose replacement is), that had a video (a length) and has had time to show in listings, can be found to have lost it.
const mayLoseVideo = (pkg, now) => !uploadingInPlace(pkg) && PS.stored(pkg) !== 'pending' && num(pkg.length_s) > 0 && now - num(pkg.committed) >= SETTLE_MS;

const parse = (text) => { try { const o = JSON.parse(text); return o && typeof o === 'object' && !Array.isArray(o) ? o : null; } catch (_) { return null; } };
const youtubeGone = (row) => { const o = row && row.youtube_id && row.timeline ? parse(row.timeline) : null; return !!o && o.ytGone === row.youtube_id; };
// The timeline text with the mark set (`id`) or taken out (''); null when it cannot be kept there without losing something.
function timelineWith(text, id) {
  const o = text ? parse(text) : {};
  if (!o || (o.v !== undefined && o.v !== 1)) return null;
  delete o.ytGone;
  if (id) Object.assign(o, { v: 1, ytGone: id });
  else if (!Object.keys(o).some((k) => k !== 'v')) return '';
  const out = JSON.stringify(o);
  return out.length > MAX_JSON ? null : out;
}

module.exports = { DELETED, SETTLE_MS, PROCESSING_MS, isTrashedStatus, uploadingInPlace, itemState, youtubeState, youtubeAsk, playable, manifestHadVideo, mayLoseVideo, youtubeGone, timelineWith };
