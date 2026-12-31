'use strict';
// Day 31: the audience screen fills by itself. Chrome (139) counts "Share" in its screen list as a new press, and the small
// window opened by the Share press is filled with it, logo only, long before the Mac says it wants it. Pretend browser.
const test = require('node:test');
const assert = require('node:assert');
const { ready, SHOWING, AGAIN, BACK, stageIn, own } = require('./audience-screen-world');
const { WAY_IN } = require('./presenter-world');

const PRESS = { isActive: true };
const joined = (o) => ready(Object.assign({ early: true, granted: true, ask: false, activation: PRESS }, o));
const full = (g) => !!g.open()[0] && !!g.open()[0].document.fullscreenElement;
const wish = (g, want) => g.caps({ big: { want, ask: want ? 1 : 0 } });
const lines = (g) => g.told.filter((x) => x.startsWith('audience: '));

test('the host asks 12 s late: filled from the screen list with the logo, and the picture moves in with no press', async () => {
  const g = await joined();
  await wish(g, false); await g.wait(1000);
  assert.ok(full(g), 'full from the list');
  assert.deepStrictEqual([stageIn(g), own(g).title], [false, '']);
  await g.wait(12000);
  await wish(g, true); await g.wait(1000);
  assert.strictEqual(stageIn(g), true);
  assert.deepStrictEqual(g.card(), SHOWING);
  assert.strictEqual(g.made.length, 1);
  assert.strictEqual(lines(g).pop(), 'audience: full (from the screen list)');
});

test('screens not allowed yet: the same new press asks for them and fills', async () => {
  const g = await joined({ granted: false });
  await wish(g, true); await g.wait(1000);
  assert.strictEqual(stageIn(g), true);
  assert.deepStrictEqual(g.card(), SHOWING);
});

for (const [name, o, why] of [['no press left (Chrome under 139, Allow answered late)', { activation: { isActive: false } }, /no press left after the screen list/], ['the browser refuses', { refuses: true }, /Permissions check failed/]]) {
  test(name + ': not filled, one quiet line, the reason in the log, and any press fills it', async () => {
    const g = await joined(o);
    await wish(g, true); await g.wait(1000);
    assert.ok(!full(g));
    assert.deepStrictEqual(g.card(), AGAIN);
    assert.match(lines(g).pop(), why);
    g.state.refuses = false; await g.press(); await g.wait(1000);
    assert.deepStrictEqual(g.card(), SHOWING);
  });
}

test('the host never asks: the filled window stays 60 s with the logo, then goes; one not filled goes in 8 s', async () => {
  const g = await joined();
  await wish(g, false);
  await g.wait(55000);
  assert.ok(full(g), 'still there');
  await g.wait(10000);
  assert.strictEqual(g.open().length, 0);
  const n = await joined({ activation: { isActive: false } });
  await wish(n, false); await n.wait(10000);
  assert.strictEqual(n.open().length, 0);
});

test('the host says no: the window goes at once', async () => {
  const g = await joined();
  await wish(g, true); await g.wait(1000);
  await wish(g, false); await g.wait(300);
  assert.strictEqual(g.open().length, 0);
});

test('sharing stops before the host asks: the window goes at once', async () => {
  const g = await joined();
  await wish(g, false); await g.wait(2000);
  g.p.w.live()[0].end(); await g.wait(300);
  assert.strictEqual(g.open().length, 0);
});

test('their Esc on the logo: the window goes and is not filled again; a late wish leaves it theirs to put back', async () => {
  const g = await joined();
  await wish(g, false); await g.wait(3000);
  g.open()[0].document.exitFullscreen(); await g.wait(300);
  assert.strictEqual(g.open().length, 0);
  await wish(g, true); await g.wait(2000);
  assert.strictEqual(g.made.length, 1);
  assert.deepStrictEqual(g.card(), BACK);
  await g.press(); await g.press(); await g.wait(1000);
  assert.deepStrictEqual(g.card(), SHOWING);
});

test('one display: nothing is opened', async () => {
  const g = await joined({ extended: false });
  await wish(g, false); await g.wait(3000);
  assert.strictEqual(g.made.length, 0);
});

test('the list is cancelled: the window that Share opened goes', async () => {
  const g = await ready({ early: true, granted: true, activation: PRESS, way: ['name', 'refuse'].concat(WAY_IN.slice(1, 3)) });
  assert.strictEqual(g.made.length, 1);
  assert.strictEqual(g.open().length, 0);
});

test('the card’s Share screen: a window that the list left unfilled is filled once it closes', async () => {
  const activation = { isActive: true };
  const g = await ready({ activation });
  await g.press();
  g.p.w.live()[0].end(); await g.wait(1000);
  await g.p.run('slow'); await g.press();
  const win = g.open()[0];
  win.document.exitFullscreen(); await g.wait(200);   // Chrome, for its list
  await g.p.run('fast'); await g.p.run('releaseAll'); await g.wait(1500);
  assert.ok(win.document.fullscreenElement);
  assert.deepStrictEqual(g.card(), SHOWING);
});

// The Mac publishes nothing for this laptop (or is too old to): the Share press leaves the second display alone.
for (const [name, laptop] of [['the room says no', false], ['not known (an older Mac)', null]]) {
  test(name + ': Share opens no window; a host who asks later gets one press to open and fill', async () => {
    const g = await joined({ laptop });
    await g.wait(2000);
    assert.strictEqual(g.made.length, 0);
    g.state.blocked = true;
    await wish(g, true); await g.wait(1000);
    assert.strictEqual(g.made.length, 0);
    g.state.blocked = false; await g.press(); await g.press(); await g.wait(1000);
    assert.deepStrictEqual(g.card(), SHOWING);
  });
}

for (const [from, to, windows] of [[false, true, 1], [true, false, 0]]) {
  test('the word changes to ' + to + ' while the name screen waits: the press goes by the new one', async () => {
    const g = await ready({ early: true, granted: true, activation: PRESS, laptop: from, way: ['name'] });
    g.p.desk.laptop = to; await g.p.w.advance(4000);
    for (const op of WAY_IN.slice(1, 3)) await g.p.run(op);
    assert.strictEqual(g.made.length, windows);
  });
}

test('taken back while they wait to be let in: the filled window goes at once', async () => {
  const g = await ready({ early: true, granted: true, activation: PRESS, way: WAY_IN.slice(0, 3) });
  assert.strictEqual(g.open().length, 1);
  g.p.desk.laptop = false; await g.p.w.advance(5000);
  assert.strictEqual(g.open().length, 0);
});
