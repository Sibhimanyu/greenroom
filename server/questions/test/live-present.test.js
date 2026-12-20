'use strict';
// Live truth on the presenter page (live-truth plan A, B, E): pure parts of server/short-link/site/present/rules.js.
const test = require('node:test');
const assert = require('node:assert');
const Rules = require('../../short-link/site/present/rules.js');

test('room view: cleaned, and what the page does about it', () => {
  assert.strictEqual(Rules.roomView(null), null);
  assert.deepStrictEqual(Rules.roomView({ host: 'live', ended: false, recording: 'paused', takeNo: 2 }), { host: 'live', ended: false, endedBy: '', recording: 'paused', takeNo: 2 });
  assert.strictEqual(Rules.roomView({ recording: 'weird', takeNo: 'x' }).recording, 'off');
  assert.strictEqual(Rules.roomView({ recording: 'on' }).takeNo, null);
  const act = (r) => Rules.roomAction(Rules.roomView(r));
  assert.strictEqual(act({ host: 'live', ended: false }), 'ok');
  assert.strictEqual(act({ host: 'lost', ended: false }), 'lost');
  assert.strictEqual(act({ host: 'lost', ended: true, endedBy: 'Sam' }), 'end');   // ended wins over lost
  assert.strictEqual(act(null), 'ok');
});

test('words are the agreed ones', () => {
  assert.strictEqual(Rules.HOST_LOST_LINE, 'The host\u2019s Mac stopped responding. Anything recorded is safe on that Mac. Waiting for it to come back.');
  assert.strictEqual(Rules.ENDED_LINE, 'Session ended. Thank you.');
  assert.strictEqual(Rules.STALE_LINE, 'That session has ended. Enter the new code from the host.');
  for (const l of [Rules.HOST_LOST_LINE, Rules.ENDED_LINE, Rules.STALE_LINE]) assert.ok(!/\u2014/.test(l));
});

test('dead stream: 12 s of silence', () => {
  assert.strictEqual(Rules.streamDead(1000, 12999), false);
  assert.strictEqual(Rules.streamDead(1000, 13000), true);
  assert.strictEqual(Rules.streamDead(0, 99999), false);   // never opened
});

test('only a closed bye is the end of the session', () => {
  assert.strictEqual(Rules.byeIsEnd({ reason: 'closed' }), true);
  for (const r of ['removed', 'replaced', 'rotated', 'room-screen', undefined]) assert.strictEqual(Rules.byeIsEnd({ reason: r }), false);
  assert.strictEqual(Rules.byeIsEnd(null), false);
});

test('stale code: 404 forgets, anything else keeps; the link code is checked first', () => {
  assert.strictEqual(Rules.codeCheck(404), 'gone');
  for (const s of [200, 0, 429, 500]) assert.strictEqual(Rules.codeCheck(s), 'keep');
  assert.strictEqual(Rules.rememberedCode('483920', '111111', '222222'), '483920');
  assert.strictEqual(Rules.rememberedCode('', '111 111', '222222'), '111111');
  assert.strictEqual(Rules.rememberedCode('', '', '222222'), '222222');
  assert.strictEqual(Rules.rememberedCode('abc', null, undefined), '');
});

test('the own-window channel carries ended', () => {
  assert.deepStrictEqual(Rules.controlsMessage({ t: 'ended' }), { t: 'ended' });
});
