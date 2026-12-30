'use strict';
// Day 29: full screen asked for with no press, when the cable is back or the screen list has closed. A refusal says nothing on
// the page; the Mac's log is told either way.
const test = require('node:test');
const assert = require('node:assert');
const { LAPTOP, BIG, ready, showing, SHOWING, AGAIN, BACK, stageIn } = require('./audience-screen-world');

// The window's own list of screens changes, as the browser says it there.
async function cable(g, plugged) {
  g.details.screens.splice(0, g.details.screens.length, ...(plugged ? [LAPTOP, BIG] : [LAPTOP]));
  g.p.window.screen.isExtended = plugged;
  const win = g.open()[0];
  if (win && win.sd.onscreenschange) win.sd.onscreenschange();
  if (g.on.screenschange) g.on.screenschange();
  await g.wait(100);
}
async function unplugged() {
  const g = await showing();
  await cable(g, false); await g.wait(4000);
  g.open()[0].asked.length = 0;
  return g;
}

// with the browser's own reason where it gave one
const CAME = (how) => new RegExp('^cable back: ' + how + ', \\d+ ms(, .+)?$');
// what the Mac was told about the cable
const cameBack = (g) => g.told.filter((x) => x.startsWith('cable back'));

test('cable back, the browser allows it: full at once on that screen, with no press, and the Mac is told', async () => {
  const g = await unplugged();
  await cable(g, true); await g.wait(1000);
  assert.strictEqual(g.open()[0].asked[0], BIG, 'asked with the returned screen');
  assert.strictEqual(stageIn(g), true);
  assert.deepStrictEqual(g.card(), SHOWING);
  assert.strictEqual(cameBack(g).length, 1);
  assert.match(cameBack(g)[0], CAME('full'));
});

test('cable back, full screen refused: the window is moved there, the picture at once, no button and no question', async () => {
  const g = await unplugged();
  const win = g.open()[0];
  g.state.refuses = true;
  await cable(g, true); await g.wait(3000);
  assert.deepStrictEqual([win.screenX, win.outerWidth, win.outerHeight], [BIG.availLeft, BIG.availWidth, BIG.availHeight], 'moved and sized');
  assert.strictEqual(win.asked.length, 2, 'full screen tried silently, before and after');
  assert.strictEqual(stageIn(g), true);
  assert.deepStrictEqual(g.card(), AGAIN);
  assert.match(cameBack(g)[0], CAME('placed'));
  assert.strictEqual(g.p.el('error').hidden || !g.p.el('error').textContent, true);
  // their next press, anywhere on the page, fills it
  g.state.refuses = false; g.p.document.fire('pointerdown', { target: g.p.el('ready') }); await g.wait(1000);
  assert.ok(win.document.fullscreenElement);
  assert.deepStrictEqual(g.card(), SHOWING);
  assert.strictEqual(g.made.length, 1);
});

test('access taken back while a moved window shows it: proven still over there, so it stays up', async () => {
  const g = await unplugged();
  g.state.refuses = true; await cable(g, true); await g.wait(3000);
  const win = g.open()[0];
  win.screen = { availLeft: BIG.availLeft, availTop: 0, width: BIG.width, height: BIG.height };
  Object.assign(g.p.window, { screenX: 100, screenY: 80 });
  Object.assign(g.p.window.screen, { availLeft: 0, availTop: 0, width: LAPTOP.width, height: LAPTOP.height });
  g.p.window.getScreenDetails = async () => { throw new Error('NotAllowedError'); };
  g.p.document.visibilityState = 'visible'; g.p.document.fire('visibilitychange'); await g.wait(5000);
  assert.strictEqual(stageIn(g), true);
});

test('typing in the chat is not that press', async () => {
  const g = await unplugged();
  g.state.refuses = true; await cable(g, true); await g.wait(3000);
  g.state.refuses = false;
  g.p.document.fire('pointerdown', { target: { closest: () => ({}) } }); await g.wait(1000);
  assert.strictEqual(g.open()[0].document.fullscreenElement, null);
});

test('cable back where the window will not move: today\u2019s one press, and the picture never on the laptop', async () => {
  const g = await unplugged();
  const win = g.open()[0];
  let moves = 0;
  win.moveTo = () => { moves += 1; };
  g.state.refuses = true;
  await cable(g, true); await g.wait(8000);
  assert.ok(moves <= 3, 'two moves, and back to its place: ' + moves);
  assert.strictEqual(stageIn(g), false);
  assert.deepStrictEqual(g.card(), AGAIN);
  assert.match(cameBack(g)[0], CAME('refused'));
  g.state.refuses = false; await g.press();
  assert.deepStrictEqual(g.card(), SHOWING);
});

test('cable out and in three times over: the one window, and nothing repeating', async () => {
  const g = await showing();
  g.state.refuses = true;
  for (let i = 0; i < 3; i++) {
    await cable(g, false); await g.wait(4000);
    assert.strictEqual(stageIn(g), false, 'out ' + i);
    await cable(g, true); await g.wait(3000);
    assert.strictEqual(stageIn(g), true, 'in ' + i);
  }
  const asked = g.open()[0].asked.length;
  await g.wait(60000);
  assert.strictEqual(g.open()[0].asked.length, asked);
  assert.strictEqual(g.made.length, 1);
});

test('they stopped it: a cable back asks for nothing', async () => {
  const g = await showing();
  const win = g.open()[0];
  win.document.exitFullscreen(); await g.wait(200);   // their Esc: held, the window stays
  assert.deepStrictEqual(g.card(), BACK);
  win.asked.length = 0;
  await cable(g, false); await g.wait(4000); await cable(g, true); await g.wait(2000);
  assert.deepStrictEqual([win.asked.length, cameBack(g), stageIn(g)], [0, [], false]);
});

test('it comes back mirrored (one screen still): nothing is asked for', async () => {
  const g = await unplugged();
  const win = g.open()[0];
  win.sd.onscreenschange(); await g.wait(2000);
  assert.deepStrictEqual([win.asked.length, cameBack(g), stageIn(g)], [0, [], false]);
});

// The list takes the full screen away; the pick is good.
async function picked(refuses) {
  const g = await ready({ allow: false });
  g.p.w.live()[0].end(); await g.wait(1000);
  await g.press();
  await g.p.run('slow'); await g.press();
  g.open()[0].document.exitFullscreen(); await g.wait(200);
  g.open()[0].asked.length = 0; g.state.refuses = refuses;
  await g.p.run('fast'); await g.p.run('releaseAll'); await g.wait(2000);
  return g;
}

test('the list closed with a good pick: asked once more, and granted it shows', async () => {
  const g = await picked(false);
  assert.strictEqual(g.open()[0].asked.length, 1);
  assert.deepStrictEqual(g.said, ['after the screen list: granted']);
  assert.deepStrictEqual(g.card(), SHOWING);
});

test('the list closed with a good pick, refused: once only, then the next press fills it', async () => {
  const g = await picked(true);
  assert.strictEqual(g.open()[0].asked.length, 1);
  assert.deepStrictEqual(g.said, ['after the screen list: refused']);
  assert.deepStrictEqual(g.card(), AGAIN);
});
