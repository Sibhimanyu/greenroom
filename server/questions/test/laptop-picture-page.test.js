'use strict';
// The audience screen drawn by the Mac, on a presenter's laptop (day 29, plans/rooms/briefs/day-29-same-on-laptop.md):
// present/laptop-picture.js alone, then in the real page with the audience screen, a pretend line and pretend video frames.
const test = require('node:test');
const assert = require('node:assert');
const fs = require('node:fs'), path = require('node:path'), vm = require('node:vm');
const { showing, SHOWING, BACK } = require('./audience-screen-world');

const marks = require('./laptop-mark-fixtures.json').marks;
const SITE = path.join(__dirname, '../../short-link/site');
const script = { window: {} };
vm.runInNewContext(fs.readFileSync(path.join(SITE, 'present/laptop-picture.js'), 'utf8'), script);
const Lap = script.window.GreenroomLaptopPicture;
const bitsOf = (name) => [...marks.find((m) => m.name === name).bits].map(Number);
const plain = (x) => JSON.parse(JSON.stringify(x));
const PLACE = 'their screen has a place', WHOLE = 'a finished picture with theirs in it';

test('a mark reads as the Mac wrote it; a flipped cell or another version is no mark', () => {
  for (const { name, bits, says } of marks) {
    const got = Lap.mark([...bits].map(Number));
    if (!says) { assert.strictEqual(got, null, name); continue; }
    const share = (n) => says[n] / 4096;
    assert.deepStrictEqual(plain(got), { whole: says.whole, holdsYours: says.holdsYours, fit: says.fit, x: share('x'), y: share('y'), w: share('w'), h: share('h'), radius: share('radius'), picture: says.picture, frame: says.frame }, name);
  }
});

test('their screen is fitted or filled into its place, as the Mac does it', () => {
  const m = { x: 0.1, y: 0.2, w: 0.5, h: 0.5, radius: 0.01, fit: true };
  const fit = plain(Lap.placed(m, 2000, 1000, 1000, 1000));
  assert.deepStrictEqual(fit.box, { x: 200, y: 200, w: 1000, h: 500 });
  assert.deepStrictEqual(fit.at, { x: 450, y: 200, w: 500, h: 500 });
  assert.deepStrictEqual([fit.clip, fit.radius], [fit.at, 20]);
  const fill = plain(Lap.placed(Object.assign({}, m, { fit: false }), 2000, 1000, 1000, 1000));
  assert.deepStrictEqual(fill.at, { x: 200, y: -50, w: 1000, h: 1000 });
  assert.deepStrictEqual(fill.clip, fill.box);
});

// A browser that can read and decode the pictures; `mark.bits` is what the next frame's strip reads as.
function browser(mark) {
  class HTMLVideoElement {}
  HTMLVideoElement.prototype.requestVideoFrameCallback = () => 0;
  const made = { closed: 0 };
  class VideoFrame { constructor() { this.displayWidth = 1920; this.displayHeight = 1088; this.open = true; } close() { if (this.open) { this.open = false; made.closed += 1; } } }
  class OffscreenCanvas { getContext() { return { drawImage() {}, getImageData: () => ({ data: mark.bits.reduce((all, b) => all.concat([0, b * 255, 0, 255]), []) }) }; } }
  const RTCRtpReceiver = { getCapabilities: () => ({ codecs: [{ mimeType: 'video/H264', sdpFmtpLine: 'packetization-mode=1;profile-level-id=42e01f' }] }) };
  class MediaStream {}
  return { made, globals: { HTMLVideoElement, VideoFrame, OffscreenCanvas, RTCRtpReceiver, MediaStream } };
}

// The page with the audience screen filled. `can` false: a browser without what it takes.
async function onScreen(can = true) {
  const mark = { bits: bitsOf(PLACE) }, b = browser(mark);
  const g = await showing(can ? { globals: b.globals } : {});
  const c = g.p.w.peer().channels.control, sent = [], send = c.send;
  c.send = (m) => { try { sent.push(JSON.parse(m)); } catch (_) {} return send.call(c, m); };
  const say = async (m) => { c.onmessage({ data: JSON.stringify(m) }); await g.p.w.advance(50); };
  const frameBox = g.p.el('roomFrame');
  const canvas = frameBox.children.find((e) => e.className === 'lap-pic'), video = frameBox.children.find((e) => e.className === 'lap-mac');
  const drawn = [];
  canvas.getContext = () => new Proxy({}, { get: (_, k) => (...a) => { drawn.push([k, ...a]); }, set: () => true });
  let next = null;
  video.videoWidth = 1920; video.videoHeight = 1088; video.requestVideoFrameCallback = (f) => { next = f; };
  const local = g.p.el('roomVideo'); local.videoWidth = 1512; local.videoHeight = 982; local.readyState = 4;
  const lines = () => g.p.w.peers.filter((p) => !p.channels.control);
  // the Mac says on, the line is offered, a track comes and then a frame of it
  const on = async () => { await say({ type: 'picture', on: true }); };
  const frame = async () => { const pc = lines().pop(); if (pc && pc.ontrack && !next) pc.ontrack({ receiver: {}, track: {} }); const f = next; next = null; if (f) f(); await g.p.w.advance(20); };
  const live = () => lines().filter((p) => !p.closed).length;
  const bigs = () => sent.filter((m) => m.type === 'big');
  return { g, mark, made: b.made, sent, say, on, frame, canvas, drawn, lines, live, bigs };
}
const up = async () => { const r = await onScreen(); await r.on(); await r.frame(); assert.strictEqual(r.canvas.hidden, false, 'the picture is up'); assert.deepStrictEqual(r.g.card(), SHOWING); return r; };
const gone = (r, why) => { assert.deepStrictEqual([r.live(), r.canvas.hidden], [0, true], why); assert.ok(r.made.closed >= 1, why + ': the frame is let go'); };

test('the page says `picture` only when its browser can, and offers a line when the Mac says on', async () => {
  const can = await onScreen();
  await can.g.caps({ big: { want: true, ask: 1 } });
  await can.g.press(); await can.g.press();   // taken off and put back: the page says where it stands again
  assert.ok(can.bigs().some((m) => m.state === 'live' && m.picture === true), JSON.stringify(can.bigs()));
  const cannot = await onScreen(false);
  await cannot.g.press(); await cannot.g.press();
  assert.ok(cannot.bigs().length && cannot.bigs().every((m) => m.picture === undefined && m.width === undefined));
  await can.on(); await can.g.wait(200);
  assert.ok(can.sent.some((m) => m.type === 'picture' && typeof m.offer === 'string'));
  await cannot.say({ type: 'picture', on: true });
  assert.ok(!cannot.sent.some((m) => m.type === 'picture'));
});

test('a Mac that never says on changes nothing: no line, no canvas, the chat beside their slides', async () => {
  const r = await onScreen();
  await r.say({ type: 'side', chat: [{ name: 'Priya', text: 'Slower, please' }] });
  await r.g.wait(8000);
  assert.deepStrictEqual([r.lines().length, r.canvas.hidden, r.g.p.el('sideChat').hidden, r.g.p.el('stage').dataset.side], [0, true, false, '1']);
});

test('the chat beside their slides goes and comes with the picture, in the same turn', async () => {
  const r = await onScreen(), side = () => [!r.g.p.el('sideChat').hidden, !r.canvas.hidden];
  await r.say({ type: 'side', chat: [{ name: 'Priya', text: 'Slower, please' }] });
  assert.deepStrictEqual(side(), [true, false]);
  await r.on();
  assert.deepStrictEqual(side(), [true, false], 'asked for, not here yet: still beside');
  await r.frame();
  assert.deepStrictEqual(side(), [false, true]);
  assert.strictEqual(r.g.p.el('stage').dataset.side, undefined);
  await r.say({ type: 'side', chat: [{ name: 'Sana', text: 'Thanks' }] });
  assert.deepStrictEqual(side(), [false, true], 'a new line is not put beside the picture');
  await r.g.wait(6000);
  assert.deepStrictEqual(side(), [false, true], 'no new frame for a while: the layout stays');
  await r.say({ type: 'picture', on: false });
  assert.deepStrictEqual(side(), [true, false]);
});

test('hidden: the card in their place, or over all of a whole picture, painted by the press itself', async () => {
  const r = await up(), W = 1920, H = 1080;
  const press = () => { r.drawn.length = 0; r.g.p.el('hideBtn').click(); };   // nothing is waited for
  const fills = () => r.drawn.filter((d) => d[0] === 'fillRect').map((d) => d.slice(1).map(Math.round));
  press();
  const m = marks.find((x) => x.name === PLACE).says;
  assert.deepStrictEqual(fills(), [[m.x / 4096 * W, m.y / 4096 * H, m.w / 4096 * W, m.h / 4096 * H].map(Math.round)]);
  r.mark.bits = bitsOf(WHOLE);
  r.drawn.length = 0; await r.frame();
  assert.deepStrictEqual(fills(), [[0, 0, W, H]]);
  assert.ok(!r.drawn.some((d) => d[0] === 'drawImage' && d[1] && d[1].displayWidth), 'the Mac\u2019s frame, which may hold the screen, is not drawn');
});

test('the Mac says off: the line closes and no frame is kept', async () => {
  const r = await up();
  await r.say({ type: 'picture', on: false });
  gone(r, 'off');
});

test('taken off the audience screen: closed at once, and asked for anew when put back', async () => {
  const r = await up();
  r.g.p.el('bigBtn').click();
  gone(r, 'taken off');
  await r.g.wait(500);
  assert.deepStrictEqual(r.g.card(), BACK);
  assert.notStrictEqual(r.bigs().pop().state, 'live', 'the Mac is told, so that it stops and starts anew');
  const box = r.g.open()[0].document.body.children.find((c) => c.className === 'audwait');
  assert.ok(box.classList.contains('bare') && box.children[1].hidden, 'the logo as large as the hidden card\u2019s');
  await r.g.press();
  assert.strictEqual(r.bigs().pop().state, 'live');
});

test('they stop sharing: the window stays with the logo only, and sharing again asks for the picture anew', async () => {
  const r = await up();
  r.g.p.w.live()[0].end(); await r.g.wait(1500);
  gone(r, 'share stopped');
  const win = r.g.open()[0];
  assert.ok(win.document.fullscreenElement, 'still full, the logo only: no frame of the Mac\u2019s');
  assert.notStrictEqual(r.bigs().pop().state, 'live', 'told, so the Mac\u2019s sender stops and its next one says on again');
  r.g.p.el('stepBtn').click(); await r.g.wait(2000);
  assert.deepStrictEqual(r.g.card(), SHOWING, 'that one press');
  assert.strictEqual(r.g.open()[0], win);
  assert.strictEqual(r.bigs().pop().state, 'live');
});

for (const [what, end] of [['they leave', (r) => r.g.p.el('roomStopLeave').click()], ['the session ends', (r) => r.g.p.ops.close()]]) {
  test(what + ': closed, and no frame kept', async () => {
    const r = await up();
    end(r); await r.g.wait(1500);
    gone(r, what);
  });
}

test('once up, the layout never leaves by itself: no new frame, a line remade, a frame with no mark', async () => {
  const r = await up();
  let changes = 0, was = false;
  const look = () => { if (r.canvas.hidden !== was) { changes++; was = r.canvas.hidden; } };
  for (let i = 0; i < 30; i++) { await r.g.wait(1000); look(); }
  await r.on(); look(); await r.g.wait(12000); look();   // the Mac made the line again, and no frame of it yet
  r.mark.bits = new Array(96).fill(0); await r.frame(); look(); await r.g.wait(8000); look();
  assert.deepStrictEqual([changes, r.canvas.hidden, r.made.closed > 0 && r.live()], [0, false, 1]);
  assert.ok(r.sent.some((m) => m.type === 'timing' && /^picture: /.test(m.path)), 'the Mac\u2019s log is told');
  await r.say({ type: 'picture', on: false });
  gone(r, 'the Mac says so');
});

test('their screen not ready for a moment: the picture is not painted over with an empty place', async () => {
  const r = await up();
  r.g.p.el('roomVideo').readyState = 0;
  r.drawn.length = 0; await r.frame();
  assert.ok(!r.drawn.some((d) => d[0] === 'drawImage' && d[1] && d[1].displayWidth), JSON.stringify(r.drawn.map((d) => d[0])));
});

test('the link drops: their screen in the kept picture goes on moving, and hidden keeps the card', async () => {
  const r = await onScreen(), local = r.g.p.el('roomVideo');
  let callback = null;
  local.requestVideoFrameCallback = (f) => { callback = f; };
  await r.on(); await r.frame();
  callback = null;
  const main = r.g.p.w.peers.filter((p) => p.channels.control).pop();
  main.connectionState = 'failed'; main.onconnectionstatechange(); await r.g.wait(2000);
  assert.deepStrictEqual([r.live(), r.canvas.hidden], [0, false], 'the line is gone, the picture kept');
  const move = () => { r.drawn.length = 0; const f = callback; callback = null; assert.ok(f, 'their screen is still followed'); f(); return r.drawn.filter((d) => d[0] === 'drawImage' && d[1] === local).length; };
  assert.strictEqual(move(), 1);
  assert.strictEqual(move(), 1);
  r.g.p.el('hideBtn').click();
  assert.strictEqual(move(), 0, 'hidden: the card, not their screen');
  assert.ok(r.drawn.some((d) => d[0] === 'fillRect'));
});
