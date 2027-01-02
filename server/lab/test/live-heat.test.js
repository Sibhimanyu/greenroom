// The live heatmap's sums and the private message's words (CR47, CR49): pure rules of the page.
'use strict';
const test = require('node:test');
const assert = require('node:assert');
const H = require('../web/live/live-heat.js');
const R = require('../web/live/live-rules.js');

test('since the start is the sums and what came since; the last 30 seconds only what is fresh', () => {
  const s = H.state();
  H.take(s, { type: 'heat.sum', t: 100000, grid: [48, 27], pointer: [[0, 4]] }, 0);
  H.take(s, { type: 'heat.sum.clicks', t: 100000, clicks: [[0.1, 0.1, 20000], [0.2, 0.2, 90000]] }, 0);
  H.take(s, { type: 'heat.point', t: 101000, x: 0.5, y: 0.5 }, 1000);
  H.take(s, { type: 'heat.click', t: 101500, x: 0.6, y: 0.6 }, 1500);
  const all = H.layers(s, 'all', 1500);
  assert.deepEqual([all.clicks.length, all.pointer.length, all.pointer[0][2]], [3, 2, 1]);
  const recent = H.layers(s, 'recent', 1500);
  assert.deepEqual([recent.clicks, recent.pointer.length], [[[0.2, 0.2], [0.6, 0.6]], 1]);
  // Nothing new for a minute: nothing recent.
  assert.deepEqual(H.layers(s, 'recent', 61500), { clicks: [], pointer: [] });
});

test('next tester forgets, blocked is said, and what is out of the picture is dropped', () => {
  const s = H.state();
  H.take(s, { type: 'heat.state', input: 'blocked' }, 0);
  assert.equal(s.input, 'blocked');
  H.take(s, { type: 'heat.click', t: 5, x: 0.5, y: 0.5 }, 0);
  assert.equal(H.take(s, { type: 'heat.click', t: 6, x: 2, y: 0.5 }, 0), false);
  H.take(s, { type: 'heat.reset' }, 0);
  assert.deepEqual(H.layers(s, 'all', 0), { clicks: [], pointer: [] });
});

test('a private message says who to whom, and the line under the box says what is kept', () => {
  const m = { private: true, email: 'ada@example.com', name: 'Ada L', to: { email: 'grace@example.com', name: 'Grace H' }, at: 0 };
  assert.match(R.privateLine(m, 'ada@example.com').who, /^You to Grace/);
  assert.match(R.privateLine(m, 'grace@example.com').who, /to you$/);
  assert.equal(R.privateLine({ email: 'a' }, 'a'), null);
  assert.equal(R.sayNote('chat', 'grace@example.com', { rec: { state: 'on' } }), 'Private. Not saved, gone when the session ends.');
  assert.equal(R.sayNote('chat', '', { rec: { state: 'off' } }), 'The crew sees this. Not recording, so it is not saved. The tester never sees it.');
});
