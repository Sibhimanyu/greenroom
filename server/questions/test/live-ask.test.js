'use strict';
// The ask page's live-truth rules (server/short-link/site/ask/rules.js): when questions are open, what the page says, the paused clock.
const test = require('node:test');
const assert = require('node:assert');
const A = require('../../short-link/site/ask/rules.js');

test('gate: open only while a take runs (paused counts) and the host is live', () => {
  assert.strictEqual(A.gate(null).kind, 'open');
  assert.strictEqual(A.gate(A.DEMOS.open).closed, false);
  assert.strictEqual(A.gate({ host: 'live', ended: false, recording: 'paused', takes: 1 }).closed, false);
});
test('gate: before take 1, between takes, host lost, ended', () => {
  assert.strictEqual(A.gate(A.DEMOS.before).line, 'Questions open when the recording starts.');
  assert.strictEqual(A.gate(A.DEMOS.between).line, 'Questions open again when recording restarts.');
  const lost = A.gate(A.DEMOS.lost);
  assert.strictEqual(lost.kind, 'lost'); assert.strictEqual(lost.title, 'Questions are paused'); assert.ok(lost.closed);
  const ended = A.gate(A.DEMOS.ended);
  assert.strictEqual(ended.kind, 'ended'); assert.strictEqual(ended.title, 'This session has ended.');
});
test('gate: host lost wins over a take that was open', () => {
  assert.strictEqual(A.gate({ host: 'lost', ended: false, recording: 'paused', takes: 2 }).kind, 'lost');
});
test('a 409 not_recording refusal names the phase', () => {
  assert.strictEqual(A.roomFromRefusal({ error: 'other' }), null);
  assert.strictEqual(A.gate(A.roomFromRefusal({ error: 'not_recording', phase: 'before' })).kind, 'before');
  assert.strictEqual(A.gate(A.roomFromRefusal({ error: 'not_recording', phase: 'between' })).kind, 'between');
  assert.strictEqual(A.gate(A.roomFromRefusal({ error: 'not_recording', phase: 'lost' })).kind, 'lost');
});
test('clock: runs while on, stands still while paused, off when not recording', () => {
  const on = { recording: 'on', startedAt: 1000, pausedTotalMs: 500, now: 11000 };
  assert.strictEqual(A.clockMs(on, 50000, 49000), 50000 + (11000 - 49000) - 1000 - 500);   // server now 11000 + 1000 elapsed here
  const paused = { recording: 'paused', startedAt: 1000, pausedAt: 6000, pausedTotalMs: 500, now: 90000 };
  assert.strictEqual(A.clockMs(paused, 100, 0), 4500);
  assert.strictEqual(A.clockMs(paused, 99999, 0), 4500);
  assert.strictEqual(A.clockMs({ recording: 'off' }, 1, 0), null);
});
test('stale limit is 12 s', () => { assert.strictEqual(A.STALE_MS, 12000); });
