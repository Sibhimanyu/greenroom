'use strict';
// The crew page's live-truth rules (docs/specs/live-truth.md A to C), pure parts of cohost/rules.js.
const test = require('node:test');
const assert = require('node:assert');
const R = require('../../short-link/site/cohost/rules.js');

const room = (o = {}) => R.roomNorm({ host: 'live', ended: false, recording: 'on', takeNo: 1, takes: 1, pausedTotalMs: 0, startedAt: 1000, pausedAt: null, now: 5000, ...o }, 5000);

test('the stream is dead after 12 s of silence, pings come every 5 s', () => {
  assert.strictEqual(R.PING_MS, 5000);
  assert.strictEqual(R.STALE_MS, 12000);
  assert.strictEqual(R.liveness({ lastEventAt: 1000, now: 12500 }), 'ok');
  assert.strictEqual(R.liveness({ lastEventAt: 1000, now: 13500 }), 'reopen');
});

test('take clock follows the server clock and stops on pause', () => {
  const r = room({ now: 61000 });   // the server is 56 s ahead of this browser's 5000
  assert.strictEqual(R.roomClockMs(r, 5000), 60000);   // (5000 + 56000) - 1000
  assert.strictEqual(R.roomClockMs(r, 7000), 62000);
  const p = room({ recording: 'paused', pausedAt: 21000, pausedTotalMs: 2000 });
  assert.strictEqual(R.roomClockMs(p, 5000), 18000);
  assert.strictEqual(R.roomClockMs(p, 99000), 18000);   // frozen
  assert.strictEqual(R.roomClockMs(room({ recording: 'off', startedAt: null }), 5000), null);
});

test('gate phase: open while recording (paused too), shut before, between and while the host is lost', () => {
  assert.strictEqual(R.gatePhase(null), null);   // an older server sends no room state
  assert.strictEqual(R.gatePhase(room()), null);
  assert.strictEqual(R.gatePhase(room({ recording: 'paused', pausedAt: 3000 })), null);
  assert.strictEqual(R.gatePhase(room({ recording: 'off', takes: 0, takeNo: null, startedAt: null })), 'before');
  assert.strictEqual(R.gatePhase(room({ recording: 'off', takes: 2, takeNo: null, startedAt: null })), 'between');
  assert.strictEqual(R.gatePhase(room({ host: 'lost' })), 'lost');
  assert.strictEqual(R.gatePhase(room({ host: 'lost', recording: 'off', takes: 0 })), 'lost');
});

test('gate words', () => {
  assert.strictEqual(R.gateText('before', 'note'), 'Notes open when the recording starts.');
  assert.strictEqual(R.gateText('between', 'note'), 'Notes open again when recording restarts.');
  assert.strictEqual(R.gateText('lost', 'note'), 'Notes are paused');
  assert.strictEqual(R.gateText('before', 'question'), 'Questions open when the recording starts.');
  assert.strictEqual(R.gateText('between', 'question'), 'Questions open again when recording restarts.');
  assert.strictEqual(R.gateText('lost', 'question'), 'Questions are paused');
  assert.strictEqual(R.gateText(null, 'note'), '');
});

test('a 409 not_recording is not retried: the words go back to the box', () => {
  const out = R.outboxAfter({ cid: 'a', kind: 'note', text: 'hi' }, { ok: false, status: 409, error: 'not_recording', phase: 'between' });
  assert.deepStrictEqual(out, { act: 'gated', phase: 'between' });
  assert.strictEqual(R.outboxAfter({ cid: 'a', kind: 'note' }, { ok: false, status: 409, conflict: true, current: { id: 'n1' } }).act, 'keep');
});

test('new sections only while a take runs and the host is there', () => {
  assert.strictEqual(R.canStartSection(room(), false), true);
  assert.strictEqual(R.canStartSection(room({ recording: 'paused', pausedAt: 3000 }), false), true);
  assert.strictEqual(R.canStartSection(room({ recording: 'off', takes: 1 }), true), false);
  assert.strictEqual(R.canStartSection(room({ host: 'lost' }), true), false);
  assert.strictEqual(R.canStartSection(null, true), true);   // an older server: the Mac's snapshot decides
  assert.strictEqual(R.canStartSection(null, false), false);
});

test('ended screen words, and a 410 is "over"', () => {
  assert.deepStrictEqual(R.endedView({ endedBy: 'Meera S' }), { title: 'Session ended', text: 'Meera S ended this session.', link: '/app/sessions/', linkText: 'Open in Sessions' });
  assert.strictEqual(R.endedView(null).text, 'The host ended this session.');
  assert.strictEqual(R.failKind(410), 'over');
  assert.strictEqual(R.failKind(404), 'ended');
  assert.strictEqual(R.roomNorm({ ended: true, endedBy: 'x' }, 1).ended, true);
});

test('host lost words and demo states', () => {
  assert.strictEqual(R.HOST_LOST_TEXT, 'The host\u2019s Mac stopped responding. Anything recorded is safe on that Mac. Waiting for it to come back.');
  assert.ok(R.demoMode('localhost', '#demo&state=lost'));
  assert.ok(R.demoMode('localhost', '#demo'));
  assert.ok(!R.demoMode('example.com', '#demo&state=lost'));
  assert.ok(!R.demoMode('localhost', '#demo2'));
});
