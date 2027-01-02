'use strict';
// Where a recording is (recording-where.js): one answer from the package row, and the two shapes it is sent in.
const test = require('node:test');
const assert = require('node:assert');
const W = require('../appsail/recording-where');

test('no row yet: on the laptop that made it', () => {
  assert.deepStrictEqual(W.where(null, 1), { state: 'waiting' });
  assert.deepStrictEqual(W.forList(W.where(null, 1)), { state: 'waiting' });
});

test('the two shapes say the same', () => {
  const take = (w, more) => W.forTake(w, more);
  assert.deepStrictEqual(take({ state: 'uploaded', recording: '7' }, { need: 'permission' }), { state: 'done', recording: '7' });
  assert.deepStrictEqual(take({ state: 'uploading', percent: 31 }), { state: 'uploading', percent: 31 });
  assert.deepStrictEqual(take({ state: 'uploading', percent: 31 }, { need: 'workdrive', laptop: { offline: true } }), { state: 'problem', why: 'workdrive', offline: true });
  assert.deepStrictEqual(take({ state: 'failed', why: 'gave_up' }), { state: 'problem', why: 'failed' });
  assert.deepStrictEqual(take({ state: 'failed', why: 'stalled', percent: 5 }), { state: 'problem', why: 'stalled', percent: 5 });
  assert.deepStrictEqual(W.forList({ state: 'failed', why: 'stalled', percent: 5 }), { state: 'stalled', percent: 5 });
  assert.deepStrictEqual(W.forList({ state: 'failed', why: 'gave_up' }), { state: 'failed' });
});
