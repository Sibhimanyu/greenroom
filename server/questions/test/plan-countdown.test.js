'use strict';
// crew-invites.md I31: the countdown words, one list of cases for the server's function, the browser's copy and (mirrored) the Mac.
const test = require('node:test');
const assert = require('node:assert/strict');
const R = require('../appsail/session-rules');
const W = require('../../short-link/site/shared/countdown.js');
const fx = require('./session-countdown-fixtures.json');

for (const k of fx.cases) {
  test('countdown: ' + k.name, () => {
    assert.equal(R.countdown(k.plannedAt, k.now, k.state, k.tzOffsetMin, k.expired), k.expect);
    assert.equal(W.countdown(k.plannedAt, k.now, k.state, k.tzOffsetMin, k.expired), k.expect, 'the browser copy agrees');
  });
}
test('countdown words have no em dashes and the page ticks every 30 seconds', () => {
  for (const k of fx.cases) assert.ok(!/[\u2014\u2013]/.test(k.expect));
  assert.equal(W.TICK_MS, 30000);
});

test('short words: "Tomorrow" without a time, for places that show the absolute time beside it', () => {
  const C = require('../../short-link/site/shared/countdown.js');
  const now = 1797760800000, at = 1797868800000;
  assert.equal(C.countdown(at, now, 'scheduled', 0), 'Tomorrow, 4:00 PM');
  assert.equal(C.short(at, now, 'scheduled', 0), 'Tomorrow');
  assert.equal(C.short(at, now, 'live', 0), 'Live now');
});
