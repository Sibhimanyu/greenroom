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

test('reactions: a room takes them whenever it takes questions; a session only while it records', () => {
  for (const r of [A.DEMOS.before, A.DEMOS.between, A.DEMOS.lost, A.DEMOS.open]) {
    assert.strictEqual(A.reactionGate(r, { anytime: true, off: false }).closed, false);
    assert.strictEqual(A.reactionGate(r, { anytime: true, off: true }).kind, 'off');
    assert.deepStrictEqual(A.reactionGate(r, null), A.gate(r), 'a session: the rule as before');
  }
  assert.strictEqual(A.reactionGate(A.DEMOS.before, null).closed, true);
  assert.strictEqual(A.reactionGate(A.DEMOS.ended, { anytime: true }).kind, 'ended');
});

// Day 30: a Rooms page on a phone.
test('the ask card is big only on a phone with no questions, and never moves under somebody writing', () => {
  const s = { big: false, phone: true, open: true, listed: true, count: 0, writing: false };
  const ask = (x) => A.askCard({ ...s, ...x });
  assert.equal(ask({}), true);
  assert.equal(ask({ phone: false }), false);
  assert.equal(ask({ open: false, big: true }), false);
  assert.equal(ask({ listed: false }), false);
  assert.equal(ask({ big: true, count: 1 }), false);
  assert.equal(ask({ big: true, count: 1, writing: true }), true);
  assert.equal(ask({ big: false, count: 0, writing: true }), false);
  assert.equal(A.bigCap(820), 560);
  assert.equal(A.bigCap(390), Infinity);
});

test('the keyboard is told by the height seen, on both kinds of phone', () => {
  const m = { inner: 844, seen: 844, width: 390, typing: false };
  const start = A.keyboard(null, m);
  assert.equal(start.up, false);
  assert.equal(A.keyboard(start, { ...m, seen: 508, typing: true }).up, true, 'iPhone: only what is seen shrinks');
  const android = A.keyboard(start, { ...m, inner: 508, seen: 508, typing: true });
  assert.equal(android.up, true, 'Android: the page shrinks too');
  assert.equal(A.keyboard(android, { ...m, inner: 700, seen: 700 }).up, true, 'not gone until the height is back');
  assert.equal(A.keyboard(android, { ...m, seen: 780 }).up, false);
  assert.equal(A.keyboard(start, { ...m, seen: 760, typing: true }).up, false, "a browser's bar is not a keyboard");
  assert.equal(A.keyboard(start, { ...m, inner: 500, seen: 500 }).up, false, 'nobody typing: a window made shorter');
  assert.equal(A.keyboard(start, { inner: 390, seen: 390, width: 844, typing: true }).up, false, 'turned: the tall one is forgotten');
});
