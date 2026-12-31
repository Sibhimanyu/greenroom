'use strict';
// What the control page shows while a press is on its way (rules.js, `ahead`).
const test = require('node:test');
const assert = require('node:assert/strict');
const path = require('node:path');
const R = require(path.join(__dirname, '../../short-link/site/rooms/rules.js'));

const state = { questionsOff: true, micOn: true, cameras: [{ id: 'a', on: true }] };
const on = (type, args) => ({ 1: { type, args } });

test('a press on its way is already said, and agrees once the Mac says it too', () => {
  assert.equal(R.ahead(state, on('setQuestions', { on: true })).questionsOff, false);
  assert.equal(state.questionsOff, true, 'the Mac\u2019s snapshot is not written to');
  assert.equal(R.agrees(state, on('setQuestions', { on: true })[1]), false);
  assert.equal(R.agrees(Object.assign({}, state, { questionsOff: false }), on('setQuestions', { on: true })[1]), true);
});

test('the microphone or the camera going off is never said before the Mac says it', () => {
  assert.equal(R.ahead(state, on('setRoomMic', { on: false })), state);
  assert.equal(R.ahead(state, on('setCamera', { cameraId: 'a', on: false })), state);
  assert.equal(R.ahead(Object.assign({}, state, { micOn: false }), on('setRoomMic', { on: true })).micOn, true);
});

test('a press with no rule changes nothing', () => {
  for (const type of ['record', 'shareStart', 'stopRecording', 'constructor']) assert.equal(R.ahead(state, on(type, {})), state);
});
