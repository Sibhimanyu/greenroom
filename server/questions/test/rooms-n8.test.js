'use strict';
// Night 2, round 8 (plans/rooms/reports/n2-web2.md). The pages walked in a real browser: test/walk/walk.js.
const test = require('node:test');
const assert = require('node:assert');
const { presenter } = require('./page-harness');
const P = require('../../short-link/site/present/rules');

const wait = (ms) => new Promise((r) => setTimeout(r, ms));

// ---- 1: a closed room leaves nothing captured

async function sharing() {
  const p = presenter({ hash: '#483920', share: true, api: (m, at, body) => {
    if (at.startsWith('/api/questions/code/')) return [200, { kind: 'presenter' }];
    if (/\/mode$/.test(at)) return [200, { room: true }];
    if (at === '/api/stage/join') return body.presenterToken ? [200, { presenterToken: 't' }] : [200, { knockId: 'k', presenterToken: 't' }];
    if (/\/knock$/.test(at)) return [200, { state: 'allowed' }];
    return [200, {}];
  } });
  await wait(60);
  p.el('roomName').value = 'Maya'; p.el('roomShare').click(); await wait(150);
  return p;
}

for (const [what, broken] of [['the host closes the room', false], ['the words for it fail', true]]) {
  test('the capture stops when ' + what, async (t) => {
    const p = await sharing();
    t.after(() => p.close());
    assert.ok(!p.calls.includes('CAPTURE STOPPED'));
    if (broken) p.rules.said = () => { throw new Error('words'); };
    try { p.push('room', { host: 'live', ended: true, recording: 'off' }); } catch (_) {}
    assert.ok(p.calls.includes('CAPTURE STOPPED'));
    if (!broken) {
      assert.strictEqual(p.up(), 'endedScreen');
      assert.strictEqual(p.el('endedTitle').textContent, 'The room closed. Thank you.');
    }
  });
}

// ---- 4: asked to ask again, on a screen with no code boxes

test('a room presenter who must ask again is not told to enter a code', () => {
  const line = 'The host needs to let you in again. Enter the code to ask again.';
  assert.strictEqual(P.said(line, true), 'The host needs to let you in again. Press Share my screen.');
  assert.strictEqual(P.said(line, false), line);
});

// ---- 3: refused camera and microphone, in the room

const R = require('../../short-link/site/room/rules');
const CHROME = 'Mozilla/5.0 (Macintosh) AppleWebKit/537.36 Chrome/130.0 Safari/537.36';

test('in the room a refusal is one short line, and names no button that is not there', () => {
  const mic = R.mediaProblem('microphone', 'NotAllowedError', CHROME), cam = R.mediaProblem('camera', 'NotAllowedError', CHROME);
  assert.strictEqual(R.roomTrouble(mic, cam, false), 'Camera and microphone are blocked.');
  assert.strictEqual(R.roomTrouble(mic, '', false), 'Microphone is blocked.');
  assert.strictEqual(R.roomTrouble('', cam, true), 'Camera is blocked. Click the icon left of the address, allow it, then press Camera.');
  assert.strictEqual(R.roomTrouble(mic, cam, true), 'Camera and microphone are blocked. Click the icon left of the address, allow it, then press Mic or Camera.');
  assert.strictEqual(R.roomTrouble(R.mediaProblem('microphone', 'NotFoundError', CHROME), '', true), 'No microphone was found.');
  assert.match(R.roomTrouble('', R.mediaProblem('camera', 'NotReadableError', CHROME), true), /another app\. Close it, then press Camera\.$/);
  assert.strictEqual(R.roomTrouble('', '', true), '');
  // Both, for another reason: both are named.
  const both = (error) => R.roomTrouble(R.mediaProblem('microphone', error, CHROME), R.mediaProblem('camera', error, CHROME), false);
  assert.strictEqual(both('NotFoundError'), 'No camera or microphone was found.');
  assert.strictEqual(both('NotReadableError'), 'Your camera and microphone are in use by another app.');
  assert.strictEqual(both('Unsupported'), 'This browser can\u2019t use a camera or microphone here.');
});
