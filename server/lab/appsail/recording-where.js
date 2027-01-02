'use strict';
// Where a recording is on its way to WorkDrive: one answer, read off its package row, for every page that says it (Recordings, Today,
// the recording page, the ended page and the live page). Two answers of the server carry it, in the shapes the pages and the Mac app read
// (../API-live.md "What the pages are told", "The list of recordings"); both are made from this one. Pure.
const S = require('./package-state');
const U = require('./recording-upload-rules');

// pkg: its LibPackage row, or null when the laptop has started nothing. -> {state: 'waiting' (on the laptop or Mac that has it) |
// 'uploading' | 'uploaded' | 'failed', why? ('stalled': nothing arrives | 'gave_up'), percent? (only once a piece has arrived), recording?}
function where(pkg, now) {
  if (pkg && S.isLive(pkg)) return { state: 'uploaded', recording: String(pkg.session) };
  if (!pkg) return { state: 'waiting' };
  const d = S.derive(pkg, now), got = U.percentOf(S.percentOf(pkg));
  if (d.state === 'uploading') return { state: 'uploading', ...got };
  if (d.state === 'failed') return { state: 'failed', why: 'gave_up', ...got };
  if (d.state === 'stale' && S.stored(pkg) === 'uploading') return { state: 'failed', why: 'stalled', ...got };
  return { state: 'waiting', ...got };
}

const got = (w) => (w.percent ? { percent: w.percent } : {});

// A recording with no copy yet, in a list: {state: 'waiting'|'uploading'|'stalled'|'failed', percent?}.
const forList = (w) => ({ state: w.why === 'stalled' ? 'stalled' : w.state, ...got(w) });

// One take of a session: {state: 'done'|'uploading'|'waiting'|'problem', why?, percent?, recording?} and what is known of the laptop.
// `need`: what its owner has to do first ('workdrive' | 'permission' | ''). `laptop`: U.laptopFacts.
function forTake(w, { need = '', laptop = {} } = {}) {
  if (w.state === 'uploaded') return { state: 'done', recording: w.recording };
  if (need) return { state: 'problem', why: need, ...laptop };
  if (w.state === 'uploading') return { state: 'uploading', ...got(w), ...laptop };
  if (w.state === 'failed') return { state: 'problem', why: w.why === 'stalled' ? 'stalled' : 'failed', ...got(w), ...laptop };
  return { state: 'waiting', ...laptop };
}

module.exports = { where, forList, forTake };
