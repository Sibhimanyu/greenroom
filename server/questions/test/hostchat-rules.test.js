'use strict';
const test = require('node:test'), assert = require('node:assert');
const R = require('../../short-link/site/present/hostchat-rules.js');

const DEEP = [0, 64, 28], HONEY = [235, 193, 131], WHITE = [255, 255, 255];
// an RGBA screen with marks drawn at module size m (pixels), top left corner of the mark at x,y
function screen(w, h, marks, bg) {
  const d = new Uint8ClampedArray(w * h * 4);
  const fill = (x, y, sw, sh, c) => { for (let j = Math.round(y); j < Math.round(y + sh); j++) for (let i = Math.round(x); i < Math.round(x + sw); i++) if (i >= 0 && j >= 0 && i < w && j < h) d.set([...c, 255], (j * w + i) * 4); };
  fill(0, 0, w, h, bg || WHITE);
  marks.forEach(([x, y, m]) => { fill(x, y, 5 * m, 5 * m, DEEP); fill(x + m, y + m, 3 * m, 3 * m, HONEY); fill(x + 2 * m, y + 2 * m, m, m, DEEP); });
  return d;
}
const find = (d, w, h, step) => R.findMarks(d, w, { x: 0, y: 0, w, h }, step || 1);

test('the marks are found at every scale, with their size', () => {
  for (const s of [1, 1.25, 1.5, 2, 3]) {
    const m = 4 * s, found = find(screen(900, 700, [[100, 80, m], [500, 500, m]]), 900, 700, 2);
    assert.strictEqual(found.length, 2, 'scale ' + s);
    assert.ok(Math.abs(found[0].x - (100 + 2.5 * m)) <= 1.5 && Math.abs(found[0].y - (80 + 2.5 * m)) <= 1.5, 'centre at scale ' + s);
    assert.ok(Math.abs(found[0].m - m) <= 1, 'module at scale ' + s);
  }
});
test('slides do not have the mark', () => {
  const d = screen(600, 400, []);
  // stripes and boxes in the same colours, but not the square
  for (let y = 0; y < 400; y++) for (let x = 0; x < 600; x++) if (Math.floor(x / 4) % 2) d.set([...(y < 200 ? DEEP : HONEY), 255], (y * 600 + x) * 4);
  assert.strictEqual(find(d, 600, 400).length, 0);
});
const corners = (x0, y0, x1, y1, m) => [{ x: x0, y: y0, m }, { x: x1, y: y0, m }, { x: x0, y: y1, m }, { x: x1, y: y1, m }];
test('the page is where three or four marks make a rectangle; fewer, more or crooked make nothing', () => {
  for (const s of [1, 1.5, 2]) {
    // a page 1000 x 700 css at 40,40: a mark's centre is 15.5 css in from its corner; the card goes 1 css past the page
    const at = corners((40 + 15.5) * s, (40 + 15.5) * s, (1040 - 15.5) * s, (740 - 15.5) * s, 3 * s), r = R.pageRect([at[3], at[1], at[0], at[2]], 4000, 3000);
    assert.ok(r && Math.abs(r.x - 39 * s) <= 1 && Math.abs(r.y - 39 * s) <= 1 && Math.abs(r.x + r.w - 1041 * s) <= 1 && Math.abs(r.y + r.h - 741 * s) <= 1, JSON.stringify(r));
  }
  const full = R.pageRect(corners(15.5, 15.5, 984.5, 684.5, 3), 1000, 700);
  assert.deepStrictEqual([full.x, full.y, full.w, full.h], [0, 0, 1000, 700], 'inside the picture');
  const four = corners(100, 100, 700, 500, 3);
  const whole = R.pageRect(four, 2000, 2000);
  four.forEach((_, i) => assert.deepStrictEqual(R.pageRect(four.filter((k, j) => j !== i), 2000, 2000), whole, 'without mark ' + i));
  assert.strictEqual(R.pageRect(four.slice(0, 2), 2000, 2000), null);
  assert.strictEqual(R.pageRect([four[0], four[1], { x: 400, y: 500, m: 3 }], 2000, 2000), null);
  assert.strictEqual(R.pageRect([...four, { x: 900, y: 900, m: 3 }], 2000, 2000), null);
  assert.strictEqual(R.pageRect([...four.slice(0, 3), { x: 600, y: 400, m: 3 }], 2000, 2000), null);
  assert.strictEqual(R.pageRect([...four.slice(0, 3), { x: 700, y: 500, m: 6 }], 2000, 2000), null);
});
test('something in front: points of bare page that are not the background; a pointer is too little', () => {
  const px = (white, n, other, k) => Uint8ClampedArray.from(Array.from({ length: n }, (_, i) => [...(i < k ? other : white), 255]).flat());
  assert.strictEqual(R.inFront(px([255, 255, 255], 40, [20, 20, 20], 0)), false);
  assert.strictEqual(R.inFront(px([255, 232, 208], 40, [20, 20, 20], 2)), false, 'warm colours, and a pointer on two points');
  assert.strictEqual(R.inFront(px([255, 255, 255], 40, [122, 138, 153], 3)), true);
  assert.strictEqual(R.inFront(px([60, 60, 60], 40, [20, 20, 20], 0)), true, 'nothing like our white');
  assert.strictEqual(R.inFront(px([255, 255, 255], 0, [0, 0, 0], 0)), false);
});

const A = { x: 1, y: 1, w: 100, h: 100 }, B = { x: 300, y: 1, w: 100, h: 100 };
const seen = (rect, any, inFront, window, more) => Object.assign({ rect, any: any === undefined ? !!rect : any, inFront: !!inFront, window: !!window }, more);
const hidden = (ms) => seen(null, false, false, false, { hidden: ms });
function runner(blank) { let st = R.start(0, blank); return (s, t) => { const o = R.step(st, s, t); st = o.st; return o.action + (o.words ? ' words' : ''); }; }
test('the card goes on with the first picture that shows the page; words once it has held still', () => {
  const go = runner();
  assert.strictEqual(go(seen(null), 10), 'hold', 'not found yet: nothing goes for a moment');
  assert.strictEqual(go(seen(A), 100), 'card');
  assert.strictEqual(go(seen(A), 399), 'card');
  assert.strictEqual(go(seen(A), 400), 'card words');
  assert.strictEqual(go(seen(B), 410), 'card words', 'moved or resized: the card follows the marks');
});
test('something over the page: words off first, then the page as it is; bare again: card, then words', () => {
  const go = runner();
  go(seen(A), 0); go(seen(A), 300);
  assert.strictEqual(go(seen(A, true, true), 310), 'card words', 'not yet: it may be our own page changing');
  assert.strictEqual(go(seen(A, true, true), 660), 'card');
  assert.strictEqual(go(seen(A, true, true), 959), 'card');
  assert.strictEqual(go(seen(A, true, true), 960), 'pass');
  assert.strictEqual(go(seen(A), 1000), 'card');
  assert.strictEqual(go(seen(A), 1300), 'card words');
  // there from the start: never words, and no wait to show it
  const early = runner();
  assert.strictEqual(early(seen(A, true, true), 0), 'card');
  assert.strictEqual(early(seen(A, true, true), 350), 'pass');
});
test('the page was seen and now no mark is: the last clean picture, until the page is surely gone', () => {
  const go = runner();
  go(seen(A), 0); assert.strictEqual(go(seen(A), 300), 'card words');
  for (const t of [310, 700, 5000, 60000]) assert.strictEqual(go(seen(null), t), 'hold', 'visible and in front: it may be sliding, or shrunk');
  assert.strictEqual(go(hidden(699), 60100), 'hold');
  assert.strictEqual(go(hidden(700), 60101), 'pass', 'hidden that long: it has left the screen');
  assert.strictEqual(go(seen(A), 60200), 'card', 'and back');
  assert.strictEqual(go(seen(A), 60500), 'card words');
  assert.strictEqual(go(seen(null, false, false, false, { unfocused: 1499 }), 60600), 'hold');
  assert.strictEqual(go(seen(null, false, false, false, { unfocused: 1500 }), 61700), 'pass');
});
test('never found in this share: passed once hidden, or after a moment', () => {
  let go = runner();
  assert.strictEqual(go(seen(null), 0), 'hold');
  assert.strictEqual(go(seen(null), 1199), 'hold');
  assert.strictEqual(go(seen(null), 1200), 'pass');
  go = runner();
  assert.strictEqual(go(hidden(1), 0), 'pass');
  go = runner();
  go(seen(null, false, false, false, { two: true }), 0);
  assert.strictEqual(go(seen(null, false, false, false, { two: true }), 1200), 'pass');
});
test('marks that place no page hold; a page recoloured so that no mark can be read goes as it is, the words off', () => {
  let go = runner();
  assert.strictEqual(go(seen(null, true), 10), 'hold');
  assert.strictEqual(go(seen(null, true), 90000), 'hold');
  go = runner();
  go(seen(A), 0); go(seen(A), 300);
  const dark = seen(null, false, false, false, { unreadable: true });
  assert.strictEqual(go(dark, 310), 'hold');
  assert.strictEqual(go(dark, 610), 'pass');
});
const part = (rect, occluded) => seen(null, true, false, false, { part: { rect, occluded: !!occluded, at: [{ x: rect.x, y: rect.y }] } });
test('some marks alone: the card over where the page may be; it gives way only to what stays on top, the words long off', () => {
  const go = runner();
  go(seen(A), 0); go(seen(A), 300);
  assert.strictEqual(go(part(B), 310), 'card', 'no words');
  assert.strictEqual(go(part(B), 9000), 'card', 'off the edge of the screen: the card stays');
  assert.strictEqual(go(part(B, true), 9100), 'card');
  assert.strictEqual(go(part(B, true), 9450), 'card', 'two marks lost for a moment: the card stays');
  assert.strictEqual(go(part(B, true), 10299), 'card');
  assert.strictEqual(go(part(B, true), 10300), 'pass', 'something lies over a corner, in one place, for good');
  assert.strictEqual(go(part(A, true), 10350), 'card', 'moved: never taken to be behind something');
});
test('where the page lies, from one, two or three marks', () => {
  const page = { w: 1000, h: 700 }, at = (x, y) => ({ x, y, m: 3 }), c = R.MARK.centre;
  // the page at (600, 100) on a 1400 x 900 picture: only its left marks are in it
  const left = [at(600 + c, 100 + c), at(600 + c, 800 - c)];
  const got = R.partRect(left, page, 1, [{ x: 560, y: 100 }], 1400, 900);
  assert.ok(got.rect.x <= 600 && got.rect.x > 560 && got.rect.y <= 100 && got.rect.y > 70, JSON.stringify(got.rect));
  assert.strictEqual(got.rect.x + got.rect.w, 1400);
  assert.strictEqual(got.occluded, false);
  assert.strictEqual(R.partRect([at(600 + c, 100 + c)], page, 1, [{ x: 600, y: 100 }], 700, 200).occluded, false);
  // not known where it was: those two marks could as well be its right side, so both places are covered
  assert.strictEqual(R.partRect(left, page, 1, null, 1400, 900).rect.x, 0);
  // one mark alone: every place it allows, the true one among them
  const one = R.partRect([at(600 + c, 100 + c)], page, 1, null, 1400, 900);
  assert.ok(one.rect.x <= 600 && one.rect.y <= 100 && one.rect.x + one.rect.w >= 1400);
  assert.strictEqual(R.partRect([], page, 1, null, 1400, 900), null);
});
test('words may still be on the page: nothing goes until they are surely off', () => {
  const go = runner(true);
  assert.strictEqual(go(hidden(1), 100), 'hold');
  assert.strictEqual(go(hidden(201), 300), 'pass');
});
test('one shared window that shows no mark is another window: words, and it goes as it is', () => {
  let go = runner();
  assert.strictEqual(go(seen(null, false, false, true), 0), 'pass');
  assert.strictEqual(go(seen(null, false, false, true), 599), 'pass');
  assert.strictEqual(go(seen(null, false, false, true), 600), 'pass words');
  assert.strictEqual(go(seen(null, false, false, true), 9000), 'pass words');
  assert.strictEqual(go(seen(A, true, false, true), 9010), 'card', 'it was this page after all');
  go = runner();
  go(seen(A, true, false, true), 0); go(seen(null, false, false, true), 10);
  assert.strictEqual(go(seen(null, false, false, true), 9000), 'hold', 'once a mark was seen in it, never words without one');
});
test('lines: team names, ack, the same id twice, the log after a reload', () => {
  assert.strictEqual(R.writer({ name: 'Maya', role: 'moderator' }), 'Maya, Moderator');
  assert.strictEqual(R.writer({ name: 'Sibhi', role: 'host' }), 'Sibhi, Host');
  assert.strictEqual(R.writer({ name: 'Ravi', role: 'captain' }), 'Ravi');
  assert.strictEqual(R.writer({ name: 'Ravi', role: 'toString' }), 'Ravi');
  assert.strictEqual(R.writer(undefined), 'Team');
  const m = { type: 'chat', id: 'h1', text: 'Two minutes', at: 5, from: { name: 'Maya', role: 'operator' } };
  const one = R.incoming([], m, 9), two = R.incoming(one.lines, m, 9);
  assert.strictEqual(one.added, true); assert.strictEqual(two.added, false);
  assert.deepStrictEqual(two.ack, { type: 'chat-ack', id: 'h1' });
  assert.strictEqual(two.lines.length, 1);
  assert.strictEqual(one.lines[0].who, 'Maya, Operator');
  for (const bad of ['', '   ', 'x'.repeat(2001), 7]) assert.strictEqual(R.incoming([], { id: 'h2', text: bad }, 0).ack, null);
  assert.strictEqual(R.cleanText('x'.repeat(2000)).length, 2000);
  let mine = [R.outgoing('p1', 'ok', 10)];
  mine = R.setState(mine, 'p1', 'failed'); assert.strictEqual(mine[0].state, 'failed');
  assert.deepStrictEqual(R.wire(mine[0]), { type: 'chat', id: 'p1', text: 'ok', at: 10 });
  mine = R.setState(mine, 'p1', 'sent'); mine = R.setState(mine, 'p1', 'failed');   // a late timer after the ack
  assert.strictEqual(mine[0].state, 'sent');
  const log = R.log([R.outgoing('p2', 'still going', 20)], { lines: [{ id: 'p1', mine: true, text: 'ok', at: 10 }, { id: 'h1', mine: false, text: 'hi', at: 5, from: { name: 'Sibhi', role: 'host' } }] });
  assert.deepStrictEqual(log.map((l) => [l.id, l.state, l.who]), [['h1', 'got', 'Sibhi, Host'], ['p1', 'sent', ''], ['p2', 'sending', '']]);
  assert.strictEqual(R.title('Present', 2), '(2) Present'); assert.strictEqual(R.title('(2) Present', 0), 'Present');
});
test('video capture smears colour where deep meets honey: the marks are still found', () => {
  const w = 300, h = 200, d = screen(w, h, [[40, 40, 4]]);
  for (let y = 40; y < 60; y++) for (const x of [44, 48, 52, 56]) d.set([118, 135, 90, 255], (y * w + x) * 4);
  for (const y of [44, 48, 52, 56]) for (let x = 40; x < 60; x++) d.set([118, 135, 90, 255], (y * w + x) * 4);
  assert.strictEqual(find(d, w, h).length, 1);
});

test('the window on the audience screen, by the place it reports', () => {
  const second = { left: 1512, top: 0, width: 1920, height: 1080 };
  const at = (screenX, screenY) => ({ screenX, screenY, outerWidth: 340, outerHeight: 474 });
  assert.ok(R.over(at(1800, 200), second));
  assert.ok(R.over(at(1300, 200), second), 'partly on it');
  assert.ok(!R.over(at(1100, 400), second));
  assert.ok(!R.over(at(0, 0), { left: 0, top: 0, width: 1920, height: 1080 }), '0,0 is a place not told');
  assert.ok(!R.over(at(1800, 200), null));
});

test('a page free to be seen with no mark anywhere for a second of new pictures: words; the first sign of it holds again', () => {
  const free = (over) => Object.assign({ rect: null, any: false, free: true, fresh: true }, over);
  const go = runner();
  assert.strictEqual(go(free(), 0), 'hold');
  assert.strictEqual(go(free(), 999), 'hold');
  assert.strictEqual(go(free({ fresh: false }), 1500), 'pass', 'the last picture looked at again does not count');
  assert.strictEqual(go(free(), 1600), 'pass words');
  assert.strictEqual(go(free({ free: false }), 1700), 'pass words', 'the focus alone does not take them off');
  for (const sign of [{ any: true }, { moved: true }]) {
    const again = runner();
    again(free(), 0); again(free(), 1000);
    assert.strictEqual(again(free(sign), 1100), 'hold');
  }
  const back = runner();
  back(free(), 0); back(free(), 1000);
  assert.strictEqual(back(free({ rect: A, any: true }), 1100), 'card', 'the page itself: the card, no words');
  const busy = runner();
  busy(free(), 0); busy(free({ free: false }), 500);
  assert.strictEqual(busy(free(), 999), 'hold', 'the second starts again');
});

test('the mark is known by its shape when its colours are changed; plain slides and bars are not it', () => {
  for (const [deep, honey, bg] of [[[255, 191, 227], [20, 62, 124], [0, 0, 0]], [[0, 32, 14], [118, 96, 66], [128, 128, 128]], [[200, 200, 200], [60, 60, 60], [20, 20, 20]]]) {
    const w = 200, h = 160, d = new Uint8ClampedArray(w * h * 4);
    const fill = (x, y, n, c) => { for (let j = y; j < y + n; j++) for (let i = x; i < x + n; i++) d.set([...c, 255], (j * w + i) * 4); };
    for (let i = 0; i < w * h; i++) d.set([...bg, 255], i * 4);
    fill(20, 30, 15, deep); fill(23, 33, 9, honey); fill(26, 36, 3, deep);
    assert.strictEqual(R.findShape(d, w, h), true, String(deep));
  }
  const bars = screen(300, 200, []);
  for (let y = 0; y < 200; y++) for (let x = 0; x < 300; x++) if (Math.floor(x / 4) % 2) bars.set([0, 0, 0, 255], (y * 300 + x) * 4);
  assert.strictEqual(R.findShape(bars, 300, 200), false);
  assert.strictEqual(R.findShape(screen(300, 200, []), 300, 200), false);
});
test('in doubt, a page is never taken to be on another screen, and stops being', () => {
  const free = (over) => Object.assign({ rect: null, any: false, free: true, fresh: true }, over);
  const go = runner();
  go(free({ doubt: true }), 0);
  assert.strictEqual(go(free({ doubt: true }), 3000), 'pass');
  go(free(), 3100);
  assert.strictEqual(go(free(), 4300), 'pass words');
  assert.strictEqual(go(free({ doubt: true }), 4400), 'hold');
});
test('the captured screen is surely this one only when it alone has that shape', () => {
  const a = { width: 1512, height: 982 }, b = { width: 1920, height: 1080 };
  assert.strictEqual(R.onCaptured([a, b], a, 3024, 1964), true);
  assert.strictEqual(R.onCaptured([a, b], a, 1920, 1080), false);
  assert.strictEqual(R.onCaptured([b, { width: 2560, height: 1440 }], b, 1920, 1080), false);
  assert.strictEqual(R.onCaptured(null, a, 1512, 982), false);
  assert.strictEqual(R.onCaptured([a], a, 1512, 982), false);
});
