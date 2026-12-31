'use strict';
// Edge removal (black bars found and cut) is the everyday Greenroom's only. A Greenroom Rooms room shows the presenter's screen
// whole (plans/rooms/briefs/day-29-no-edge-removal.md): the page never samples it and never sends a `crop`.
const test = require('node:test');
const assert = require('node:assert');
const Rules = require('../../short-link/site/present/rules.js');
const { page } = require('./presenter-world');

// The shared screen as a 16:9 slide letterboxed in black: what the everyday Greenroom trims.
function letterboxed(p) {
  const seen = { reads: 0, said: [] };
  const video = p.el('roomVideo'); video.videoWidth = 1512; video.videoHeight = 982; video.readyState = 4;
  const make = p.document.createElement;
  p.document.createElement = (tag) => {
    const e = make(tag);
    if (tag === 'canvas') e.getContext = () => ({ drawImage() {}, getImageData(x, y, w, h) {
      seen.reads++;
      const data = new Uint8ClampedArray(w * h * 4);
      for (let row = 10; row < h - 10; row++) for (let col = 0; col < w; col++) data.set([200, col % 250, 90, 255], (row * w + col) * 4);
      return { data };
    } });
    return e;
  };
  const c = p.w.peer().channels.control, send = c.send;
  c.send = (m) => { try { seen.said.push(JSON.parse(m)); } catch (_) {} return send && send.call(c, m); };
  seen.crops = () => seen.said.filter((m) => m.type === 'crop');
  return seen;
}

// A presenter sharing for ten seconds. `everyday`: the service does not call the code a room's; `caps`: what the Mac says.
async function sharing({ everyday, caps }) {
  const p = await page(7, { everyday });
  const way = everyday ? ['enter', 'wait'] : ['name', 'share', 'wait', 'allow', 'wait'];
  for (const op of way) await p.run(op);
  if (everyday) { p.el('startName').value = 'Priya'; p.el('startBtn').click(); for (const op of ['wait', 'allow', 'wait']) await p.run(op); }
  const seen = letterboxed(p);
  await p.run('channel'); await p.run('answer');
  p.w.peer().channels.control.onmessage({ data: JSON.stringify(Object.assign({ type: 'caps', mode: 'share', projector: true, seq: 100 }, caps)) });
  for (const op of ['wait', 'wait', 'wait']) await p.run(op);
  if (everyday) p.el('stepBtn').click();
  await p.w.advance(10000);
  assert.strictEqual(p.w.live().filter((t) => t.kind === 'video').length, 1, 'the screen is being shared');
  return { p, seen };
}

const ROOM = { room: { shown: true, recording: false }, big: { want: false, ask: 0 } };

test('nothing is cut in a room, or before the Mac is heard', () => {
  assert.strictEqual(Rules.cropAllowed({ roomPage: false, macRoom: false, heard: true }), true);
  assert.strictEqual(Rules.cropAllowed({ roomPage: true, macRoom: false, heard: true }), false);
  assert.strictEqual(Rules.cropAllowed({ roomPage: false, macRoom: true, heard: true }), false);
  assert.strictEqual(Rules.cropAllowed({ roomPage: false, macRoom: false, heard: false }), false);
  assert.strictEqual(Rules.cropAllowed(null), false);
});

test('a room never samples a letterboxed screen, and sends no crop', async () => {
  const { p, seen } = await sharing({ everyday: false, caps: ROOM });
  assert.deepStrictEqual([seen.reads, seen.crops()], [0, []]);
  assert.deepStrictEqual(p.w.errors, []);
});

test('a room is known from the Mac alone too, should the service not have said so', async () => {
  const { seen } = await sharing({ everyday: true, caps: ROOM });
  assert.deepStrictEqual([seen.reads, seen.crops()], [0, []]);
});

test('the everyday Greenroom still trims the black bars and tells the Mac', async () => {
  const { seen } = await sharing({ everyday: true, caps: {} });
  assert.ok(seen.reads > 1, 'sampled');
  const [first] = seen.crops();
  assert.ok(first && first.y > .05 && first.h < .9 && first.w === 1, JSON.stringify(first));
});
