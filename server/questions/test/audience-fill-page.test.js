'use strict';
// The audience screen is always filled, never by a button (plans/rooms/briefs/day-29-screen-access.md, the first real test, 30 Dec):
// the press on Share fills it; anything left waits for any press or key on the page.
const test = require('node:test');
const assert = require('node:assert');
const { browser } = require('./screen-access-world');

const full = (g) => { const w = g.open()[0]; return !!w && !!w.document.fullscreenElement; };

test('01:12, rejoined after a reload: the Share press fills the audience screen, nothing more to press', async () => {
  const g = await browser({ perm: 'granted', strictFs: true, session: { 'gr.big': '1' } });
  await g.wait(3000);
  assert.ok(g.shown() && full(g), 'shown ' + g.shown() + ', full ' + full(g) + ' ' + g.card());
  assert.deepStrictEqual(g.violations, []);
});

for (const [name, press] of [
  ['anywhere on the page', (g) => g.anywhere()],
  ['in the chat box', (g) => g.anywhere((q) => /textarea|input|hc-panel/.test(q))],
  ['a key', (g) => g.anywhere(null, 'keydown')],
]) {
  test('01:10, the host asks after they shared: one line, no button, and one press ' + name + ' fills it', async () => {
    const g = await browser({ perm: 'granted', strictFs: true });
    await g.wait(3000);
    assert.ok(!full(g), 'nothing can fill it with no press');
    assert.deepStrictEqual([...g.card(), g.p.el('bigLine').textContent], ['', '', 'Click anywhere to fill the audience screen.']);
    await press(g);
    await g.wait(2000);
    assert.ok(g.shown() && full(g), 'shown ' + g.shown() + ', full ' + full(g));
    assert.deepStrictEqual(g.violations, []);
  });
}

// ---------- What the Mac is told, and a cable that needs a second look (audience-screen-world.js).
const room = require('./audience-screen-world');

// every `big` message and log line from here on
function heard(g) {
  const c = g.p.w.peer().channels.control, plain = c.send, all = [];
  c.send = (m) => { try { all.push(JSON.parse(m)); } catch (_) {} return plain.call(c, m); };
  return all;
}

test('the Mac is told that one click is waited for, and gets a line for each change between full and not full', async () => {
  const g = await room.ready();
  const all = heard(g);
  await g.caps();
  assert.ok(g.told.some((x) => /^audience: not full, waits for a click/.test(x)), g.told.join('\n'));
  await g.press(); await g.wait(1000);
  const big = all.filter((x) => x.type === 'big').pop();
  assert.deepStrictEqual([big.state, big.click], ['live', undefined]);
  assert.strictEqual(g.told.filter((x) => x.startsWith('audience: ')).pop(), 'audience: full');
  all.length = 0;
  g.open()[0].document.exitFullscreen(); await g.wait(1000);   // their Esc: held, so no click is asked for
  assert.strictEqual(all.filter((x) => x.type === 'big').pop().click, undefined);
  assert.match(g.told.filter((x) => x.startsWith('audience: ')).pop(), /^audience: not full, taken off/);
});

test('a window waiting for its click says so in the big message', async () => {
  const g = await room.ready({ allow: false });
  const all = heard(g);
  await g.press(); await g.wait(1000);
  assert.strictEqual(all.filter((x) => x.type === 'big').pop().click, true);
});

test('their press was refused full screen: said in the log, nothing asked of them', async () => {
  const g = await room.ready();
  g.state.refuses = true; await g.press(); await g.wait(8000);
  assert.ok(g.told.some((x) => /^after their press: (placed|refused), \d+ ms, Permissions check failed$/.test(x)), g.told.join('\n'));
  assert.deepStrictEqual(g.card(), room.AGAIN);
});

test('cable back, refused at the first screen event: asked again on the next one, and full with no press', async () => {
  const g = await room.showing();
  const cable = async (plugged) => {
    g.details.screens.splice(0, g.details.screens.length, ...(plugged ? [room.LAPTOP, room.BIG] : [room.LAPTOP]));
    g.p.window.screen.isExtended = plugged;
    const w = g.open()[0]; if (w.sd.onscreenschange) w.sd.onscreenschange();
    if (g.on.screenschange) g.on.screenschange();
    await g.wait(100);
  };
  await cable(false); await g.wait(4000);
  g.state.refuses = true; await cable(true); await g.wait(1000);
  assert.ok(!g.open()[0].document.fullscreenElement);
  g.state.refuses = false;
  g.open()[0].sd.onscreenschange(); await g.wait(1000);
  assert.ok(g.open()[0].document.fullscreenElement, 'full, no press: ' + g.told.join('\n'));
  assert.deepStrictEqual(g.card(), room.SHOWING);
});

// ---------- The ordinary first time, a second display known at the name screen: the window exists from the Share press.
test('first time, screens already allowed: Share opens a window over there with the logo, and one press fills it', async () => {
  const g = await browser({ perm: 'granted', strictFs: true, early: true });
  await g.wait(3000);
  assert.strictEqual(g.open().length, 1);
  assert.ok(!full(g), 'not full: nothing can fill it with no press');
  assert.strictEqual(g.p.el('bigLine').textContent, 'Click anywhere to fill the audience screen.');
  await g.anywhere(); await g.wait(2000);
  assert.ok(g.shown() && full(g));
  assert.strictEqual(g.open().length, 1);
  assert.deepStrictEqual(g.violations, []);
});

test('first time, screens not allowed yet: the Allow press fills the window that Share opened, nothing after it', async () => {
  const g = await browser({ strictFs: true, early: true });
  await g.wait(3000);
  assert.strictEqual(g.open().length, 1, 'opened by Share');
  assert.deepStrictEqual(g.card(), ['Let Greenroom use both screens', 'Allow screens']);
  assert.ok(!full(g) && !g.shown());
  await g.press(); await g.wait(3000);
  assert.ok(g.shown() && full(g), g.card() + ' / full ' + full(g));
  assert.strictEqual(g.open().length, 1);
  assert.deepStrictEqual(g.violations, []);
});

test('first time, the host does not want the audience screen: the window goes, and one display never gets one', async () => {
  const g = await room.ready({ early: true, ask: false, granted: true });
  assert.strictEqual(g.made.length, 1);
  await g.caps({ big: undefined }); await g.wait(10000);
  assert.strictEqual(g.open().length, 0);
  const one = await room.ready({ early: true, extended: false, ask: false, granted: true });
  await one.wait(3000);
  assert.strictEqual(one.made.length, 0);
});
