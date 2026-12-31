'use strict';
// "Hide my screen" on the presenter's page (plans/rooms/briefs/day-29-hide-screen.md). The pixels are proven in
// walk/hide-screen-walk.js; here: what is on the sender, what is said, and what never brings the picture back.
const test = require('node:test');
const assert = require('node:assert');
const { page, WAY_IN } = require('./presenter-world');
const { storage } = require('./page-harness');

// `noCanvas`: a browser with no captureStream. The screen's track is 'screen', the card's is 'card'.
function MediaStream(list) { return { getTracks: () => list, getVideoTracks: () => list.filter((t) => t.kind === 'video'), getAudioTracks: () => list.filter((t) => t.kind === 'audio'), addTrack: (t) => list.push(t) }; }
const BROWSER = { sound: true, globals: { MediaStream } };
function dressed(g, o = {}) {
  const make = g.document.createElement;
  if (!o.noCanvas) g.document.createElement = (tag) => {
    const e = make(tag);
    if (tag === 'canvas') Object.assign(e, { getContext: () => ({ fillRect() {}, drawImage() {} }), captureStream: () => g.w.stream([g.w.track('video', 'card')]) });
    return e;
  };
  g.said = () => g.w.peer().channels.control.sent.map((x) => JSON.parse(x));
  g.hidden = () => g.said().filter((m) => m.type === 'hidden').map((m) => m.hidden);
  g.isHidden = () => g.el('readyTitle').textContent === 'Your screen is hidden' && g.el('hideBar').hidden;
  // the corner button hides; while hidden the page's main button shows again
  g.press = async () => { (g.isHidden() ? g.el('stepBtn') : g.el('hideBtn')).click(); await g.w.advance(200); };
  g.out = () => g.w.peer().senders[0].track;
  g.words = () => ({ corner: !g.el('hideBar').hidden, title: g.el('readyTitle').textContent, line: g.el('readyLine').textContent, stop: !g.el('hideStop').hidden });
  g.screenTrack = () => g.w.tracks.filter((t) => t.what === 'screen').pop();
  // the real picture is nowhere: not on the sender, not on the page's own video, and its track is switched off
  g.nothingGoes = (where) => {
    const v = g.el('roomVideo').srcObject;
    assert.ok(!g.out() || g.out().what === 'card' || !g.out().enabled, where + ': the screen is on the sender');
    assert.ok(!v || v.getVideoTracks().every((t) => t.what === 'card' || !t.enabled), where + ': the screen is on the video');
    assert.strictEqual(g.screenTrack().enabled, false, where + ': the track is on');
    assert.ok(g.w.tracks.filter((t) => t.kind === 'audio').every((t) => !t.enabled || t.readyState !== 'live'), where + ': the sound is on');
  };
  return g;
}
async function shared(o = {}) {
  const g = dressed(await page(3, BROWSER), o);
  for (const op of WAY_IN) await g.run(op);
  return g;
}

test('one button while sharing; one press hides, one shows, no question', async () => {
  const g = await shared();
  const before = g.words();
  assert.strictEqual(before.corner, true);
  assert.strictEqual(g.out().what, 'screen');
  await g.press();
  assert.deepStrictEqual(g.words(), { corner: false, title: 'Your screen is hidden', line: 'Everyone sees the Greenroom logo.', stop: true });
  assert.strictEqual(g.out().what, 'card');
  g.nothingGoes('hidden');
  await g.press();
  assert.deepStrictEqual(g.words(), before);
  assert.strictEqual(g.out().what, 'screen');
  assert.ok(g.out().enabled);
  assert.deepStrictEqual(g.hidden(), [true, false]);
  assert.strictEqual(g.w.tracks.filter((t) => t.what === 'screen').length, 1, 'no new screen list');
});

test('two hundred quick presses end hidden with nothing real going', async () => {
  const g = await shared();
  for (let i = 0; i < 201; i++) { (i % 2 ? g.el('stepBtn') : g.el('hideBtn')).click(); if (i % 5 === 0) await g.w.advance(i % 3 * 10); }
  g.nothingGoes('at once, before anything is answered');
  await g.w.advance(5000);
  assert.strictEqual(g.out().what, 'card');
  g.nothingGoes('at rest');
});

test('nothing brings it back: a new link, the Mac asking again, a changed share, a host away', async () => {
  const g = await shared();
  await g.press();
  for (const op of ['caps', 'hostLost', 'hostBack', 'peerFail', 'wait', 'channel', 'answer', 'caps', 'wait', 'chanClose', 'wait', 'channel', 'answer', 'caps', 'long', 'offline', 'long', 'online', 'long', 'channel', 'answer', 'caps', 'wait']) {
    await g.run(op);
    g.nothingGoes('after ' + op);
    assert.ok(g.el('hideBar').hidden, 'after ' + op + ': only the main button shows');
  }
  assert.ok(!g.said().some((m) => m.type === 'quiet' && m.on), 'never taken for a quiet picture');
});

test('the Mac is told again on a new link', async () => {
  const g = await shared();
  await g.press();
  const first = g.w.peer();
  for (const op of ['peerFail', 'long', 'channel', 'answer', 'caps', 'wait']) await g.run(op);
  assert.notStrictEqual(g.w.peer(), first, 'a new link');
  assert.deepStrictEqual(g.hidden(), [true]);
  assert.strictEqual(g.out().what, 'card');
});

test('a reload while hidden comes back hidden', async () => {
  let g = await shared();
  await g.press();
  g = dressed(await g.reload(BROWSER));
  for (const op of ['wait', 'name', 'share', 'wait', 'allow', 'wait', 'channel', 'answer', 'caps', 'wait']) await g.run(op);
  assert.ok(g.isHidden(), g.up().join() + ' ' + g.el('readyTitle').textContent);
  assert.strictEqual(g.out().what, 'card');
  g.nothingGoes('after a reload');
});

test('stopping the share forgets it', async () => {
  const g = await shared();
  await g.press();
  g.el('hideStop').click(); await g.w.advance(500);
  assert.strictEqual(g.el('hideBar').hidden, true, 'no button with nothing shared');
  g.el('stepBtn').click(); // "Share again"
  for (const op of ['wait', 'channel', 'answer', 'caps', 'wait']) await g.run(op);
  assert.strictEqual(g.el('hideBar').hidden, false, 'a new share is a new choice');
  assert.strictEqual(g.out().what, 'screen');
});

test('no card can be made: the track is switched off and the line says blank', async () => {
  const g = await shared({ noCanvas: true });
  await g.press();
  assert.strictEqual(g.words().line, 'Everyone sees a blank screen.');
  g.nothingGoes('no canvas');
  await g.press();
  assert.ok(g.screenTrack().enabled);
});

// ---------- Everyday Greenroom stays as it was: the button is a room's.
const EVERYDAY = Object.assign({ everyday: true }, BROWSER);
async function everyday(stored) {
  const seeded = stored ? { sessionStorage: storage({ 'gr.hidden': '1' }), localStorage: storage({ 'gr.hidden': '1' }) } : {};
  const g = dressed(await page(3, Object.assign({}, EVERYDAY, { globals: Object.assign({}, EVERYDAY.globals, seeded) })));
  await g.run('wait');
  g.el('startName').value = 'Maya'; g.el('startName').fire('input'); g.el('startBtn').fire('click'); await g.w.advance(200);
  for (const op of ['wait', 'allow', 'wait', 'channel', 'answer', 'wait', 'stop', 'wait']) await g.run(op);
  return g;
}
// What an everyday Mac says: nothing of a room in it.
async function everydayCaps(g) { const c = g.w.peer().channels.control; c.onmessage({ data: JSON.stringify({ type: 'caps', mode: 'share', projector: true, seq: 500 }) }); await g.w.advance(500); }

test('an everyday session offers no "Hide my screen"', async () => {
  const g = await everyday();
  await everydayCaps(g);
  assert.strictEqual(g.out().what, 'screen', 'sharing');
  assert.strictEqual(g.el('hideBar').hidden, true);
});

test('a "hidden" left in this browser sends the card until the page knows, and never hides an everyday share', async () => {
  const g = await everyday(true);
  assert.strictEqual(g.out().what, 'card', 'not known yet: the safe side');
  await everydayCaps(g);
  assert.strictEqual(g.out().what, 'screen');
  assert.ok(g.out().enabled);
  assert.strictEqual(g.el('stage').dataset.hidden, undefined);
  assert.notStrictEqual(g.el('readyTitle').textContent, 'Your screen is hidden');
  assert.strictEqual(g.el('hideBar').hidden, true);
  assert.strictEqual(g.window.localStorage.getItem('gr.hidden'), null);
});

test('the same "hidden" in a room stays', async () => {
  const seeded = { sessionStorage: storage({ 'gr.hidden': '1' }), localStorage: storage({ 'gr.hidden': '1' }) };
  const g = dressed(await page(3, Object.assign({}, BROWSER, { globals: Object.assign({}, BROWSER.globals, seeded) })));
  for (const op of WAY_IN) await g.run(op);
  assert.strictEqual(g.out().what, 'card');
});

test('the controls window can ask for both, and is told which it is', () => {
  const Rules = require('../../short-link/site/present/rules.js');
  for (const t of ['hide', 'show']) assert.deepStrictEqual(Rules.controlsMessage({ t, junk: 1 }), { t });
  const state = { live: true, roomState: '', conn: 'ok', step: 'plive', controlsOpen: true };
  assert.strictEqual(Rules.controlsState(Object.assign({ hidden: true }, state)).hidden, true);
  assert.ok(!('hidden' in Rules.controlsState(state)));
});

test('on the audience screen card: hidden is the main state, and the step that was next waits as a link', () => {
  const Rules = require('../../short-link/site/present/rules.js');
  const live = { want: true, can: true, whole: true, sharing: true, second: true, onBig: true, allowed: true, up: true, full: true, hidden: true };
  const v = Rules.bigMoment(live);
  assert.deepStrictEqual([v.title, v.line, v.button, v.action, v.picture], ['Your screen is hidden', 'Everyone sees the Greenroom logo.', 'Show my screen', 'show', 'hidden']);
  assert.deepStrictEqual([v.swap, v.swapAction], ['Take it off the audience screen', 'unshow']);
  const waits = Rules.bigMoment(Object.assign({}, live, { full: false, waits: true }));
  assert.deepStrictEqual([waits.button, waits.swap], ['Show my screen', ''], 'full screen is never a link');
  const off = Rules.bigMoment(Object.assign({}, live, { up: false, onBig: false, held: true }));
  assert.deepStrictEqual([off.button, off.swap, off.swapAction], ['Show my screen', 'Put it back on the audience screen', 'go']);
  const unplugged = Rules.bigMoment(Object.assign({}, live, { second: false, up: false, onBig: false, wasLive: true }));
  assert.deepStrictEqual([unplugged.title, unplugged.swap, unplugged.swapAction], ['Your screen is hidden', '', '']);
});

test('a room: the ground behind a picture that does not fill the display', async () => {
  const g = await shared();
  const css = require('node:fs').readFileSync(require('node:path').join(__dirname, '../../short-link/site/present/present.css'), 'utf8');
  assert.match(css, /#stage\[data-room\], #stage\[data-room\] :is\(\.room, #roomFrame, #roomVideo\) \{ background: var\(--ground, #F5F2EC\); \}/);
  assert.ok(g.el('stage').getAttribute('data-room') !== null, 'marked as a room');
});
