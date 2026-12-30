'use strict';
// The audience screen on the presenter's laptop (plans/rooms/briefs/day-27-no-bar.md): a window opens small on the laptop, a press
// fills the audience screen, and only then does the picture move in, so the browser's bar is never seen there. The browser's
// screens and windows are pretend.
const test = require('node:test');
const assert = require('node:assert');
const { LAPTOP, BIG, ready, SHOWING, READY, AGAIN, FILL, BACK, stageIn, own, esc, showing } = require('./audience-screen-world');

test('screens not allowed yet: that press opens the small window on the laptop, with no picture in it; the next one sends it', async () => {
  const a = await ready({ allow: false });
  assert.deepStrictEqual(a.card(), ['Let Greenroom use both screens', 'Allow screens']);
  assert.strictEqual(a.made.length, 0);
  const g = await ready();
  assert.strictEqual(g.open().length, 1);
  assert.strictEqual(g.made[0].url, '/present/audience.html?v=2');
  const f = /popup,left=(\d+),top=(\d+),width=460,height=320/.exec(g.made[0].features);
  assert.ok(f && +f[1] + 460 <= LAPTOP.width && +f[2] + 320 <= LAPTOP.height, 'small, and on the laptop: ' + g.made[0].features);
  assert.deepStrictEqual(g.card(), AGAIN);
  assert.strictEqual(stageIn(g), false);
  // nothing to decide, in either place: no button anywhere
  assert.deepStrictEqual([own(g).title, own(g).buttons], ['This window goes to the audience screen', 0]);
  assert.strictEqual(g.sent.pop(), 'ready');
  await g.press();
  assert.strictEqual(g.open()[0].asked[0], BIG, 'asked to fill that screen');
  assert.strictEqual(stageIn(g), true);
  assert.deepStrictEqual(g.card(), SHOWING);
  assert.strictEqual(g.sent.pop(), 'live');
  assert.strictEqual(g.made.length, 1);
  assert.strictEqual(g.p.w.live().length, 1);
});

test('a press the tab cannot hand over: no button, no question; a click in the small window fills it', async () => {
  const g = await ready();
  g.state.refuses = true; await g.press();
  assert.strictEqual(own(g).buttons, 0);
  assert.deepStrictEqual(g.card(), AGAIN);
  g.state.refuses = false; own(g).click(); await g.wait(1000);
  assert.strictEqual(stageIn(g), true);
  assert.deepStrictEqual(g.card(), SHOWING);
});

test('any press or key on the page fills a window that waits, the chat too; a key that means something else does not', async () => {
  for (const t of ['pointerdown', 'keydown']) {
    const g = await ready();
    g.p.document.fire('keydown', { key: 'Escape' }); g.p.document.fire('keydown', { key: 'Tab' }); g.p.document.fire('pointerup'); await g.wait(1000);
    assert.deepStrictEqual(g.open()[0].asked, []);
    g.p.document.fire(t, { key: 'a', target: { closest: () => null } }); await g.wait(1000);
    assert.deepStrictEqual(g.card(), SHOWING, t);
  }
});

test('a message from somewhere else fills nothing', async () => {
  const g = await ready();
  g.state.origin = 'https://elsewhere.test';
  await g.press();
  assert.deepStrictEqual(g.open()[0].asked, []);
});

test('Esc: the picture goes back first, the window is small on the laptop again, and one press puts it back', async () => {
  const g = await showing();
  await esc(g);
  assert.strictEqual(stageIn(g), false);
  assert.deepStrictEqual([g.open()[0].outerWidth, g.open()[0].outerHeight], [460, 320]);
  assert.ok(g.open()[0].screenX < LAPTOP.width);
  assert.deepStrictEqual(g.card(), BACK);
  assert.strictEqual(own(g).title, 'This window goes to the audience screen');
  assert.strictEqual(g.sent.pop(), 'left');
  await g.wait(20000);
  assert.strictEqual(stageIn(g), false, 'never by itself');
  await g.press();
  assert.strictEqual(stageIn(g), true);
  assert.deepStrictEqual(g.card(), SHOWING);
  assert.strictEqual(g.made.length, 1);
});

test('they close the window: the share stays; a press opens the small window again, one more sends it', async () => {
  const g = await showing();
  g.open()[0].close(); await g.wait(20000);
  assert.strictEqual(g.open().length, 0);
  assert.deepStrictEqual(g.card(), BACK);
  assert.strictEqual(g.sent.pop(), 'left');
  assert.strictEqual(g.p.w.live().length, 1);
  await g.press();
  assert.strictEqual(g.open().length, 1);
  assert.strictEqual(stageIn(g), true, 'on the display at once');
  assert.deepStrictEqual(g.card(), AGAIN);
  await g.press();
  assert.deepStrictEqual(g.card(), SHOWING);
});

test('taking it off keeps the window full with the logo; Put it back is one press, ten times over, with the one window', async () => {
  const g = await showing();
  const win = g.open()[0];
  for (let i = 0; i < 10; i++) {
    await g.press(); await g.wait(3000);
    assert.strictEqual(stageIn(g), false, 'the picture is out');
    assert.ok(win.document.fullscreenElement && !win.closed, 'still full over there');
    assert.strictEqual(own(g).box.children[1].textContent, '', 'the logo only');
    assert.deepStrictEqual(g.card(), BACK);
    assert.strictEqual(g.p.el('bigSwap').textContent, 'Close it on that display');
    assert.strictEqual(g.sent[g.sent.length - 1], 'left');
    await g.press();
    assert.deepStrictEqual(g.card(), SHOWING, 'one press, round ' + i);
    assert.strictEqual(stageIn(g), true);
  }
  assert.strictEqual(g.made.length, 1, 'never a second window');
});

for (const [name, close] of [['Close it on that display', (g) => g.p.el('bigSwap').click()], ['Esc on that screen', (g) => g.open()[0].document.exitFullscreen()]]) {
  test('after it is taken off, ' + name + ' closes the window', async () => {
    const g = await showing();
    await g.press(); await close(g); await g.wait(3000);
    assert.strictEqual(g.open().length, 0);
    assert.deepStrictEqual(g.card(), BACK);
    await g.press(); await g.press();
    assert.deepStrictEqual(g.card(), SHOWING);
  });
}

test('the press that sends never also stops', async () => {
  const g = await ready();
  g.p.document.fire('pointerdown', { target: g.p.el('bigBtn') });
  g.open()[0].fire('message', { origin: 'https://greenroom.test', data: { type: 'greenroom-fs', left: BIG.left, top: BIG.top } }); await g.wait(200);
  assert.deepStrictEqual(g.card(), SHOWING, 'filled while the button is still down');
  g.p.document.fire('pointerup'); g.p.el('bigBtn').click(); await g.wait(1000);
  assert.deepStrictEqual(g.card(), SHOWING);
  await g.press();
  assert.strictEqual(stageIn(g), false, 'the next press does stop it');
});

test('full on the wrong screen: no picture there, out of full screen after a moment, and the button again', async () => {
  const g = await ready({ ignoresScreen: true });
  await g.press();
  await g.wait(1000);
  assert.strictEqual(stageIn(g), false);
  await g.wait(1000);
  assert.strictEqual(g.open()[0].document.fullscreenElement, null);
  assert.deepStrictEqual(g.card(), AGAIN);
  assert.ok(!g.sent.includes('live'));
  g.state.ignoresScreen = false; await g.press();
  assert.deepStrictEqual(g.card(), SHOWING);
});

test('wrong twice: the old way, the window put on the audience screen with one press to hide the bar', async () => {
  const g = await ready({ ignoresScreen: true });
  await g.press(); await g.wait(2000);
  await g.press(); await g.wait(2000);
  assert.strictEqual(g.open().length, 0);
  await g.press(); await g.wait(1000);
  assert.match(g.open()[0].features, /popup,left=1512,top=0,width=1920,height=1080/);
  assert.strictEqual(stageIn(g), true);
  assert.deepStrictEqual(g.card(), FILL);
  await g.press();
  assert.deepStrictEqual(g.card(), SHOWING);
});

test('the cable comes out: the window stays, small on the laptop, and one press puts it back; twice', async () => {
  const g = await showing();
  for (let round = 1; round <= 2; round++) {
    g.p.window.screen.isExtended = false; g.on.screenschange && g.on.screenschange(); await g.wait(4000);
    assert.strictEqual(g.open().length, 1, 'not closed');
    assert.strictEqual(g.open()[0].document.fullscreenElement, null, 'out of full screen, though the browser left it so');
    assert.strictEqual(stageIn(g), false, 'no picture on the laptop');
    assert.deepStrictEqual([g.open()[0].outerWidth, g.open()[0].outerHeight], [460, 320]);
    assert.strictEqual(g.p.el('bigTitle').textContent, 'The cable came out');
    assert.strictEqual(own(g).title, 'The cable came out');
    assert.strictEqual(g.sent.pop(), 'left');
    g.p.window.screen.isExtended = true; g.on.screenschange && g.on.screenschange(); await g.wait(2000);
    assert.strictEqual(stageIn(g), false, 'the browser gives no press by itself');
    assert.deepStrictEqual(g.card(), AGAIN);
    assert.strictEqual(own(g).title, 'This window goes to the audience screen');
    await g.press();
    assert.deepStrictEqual(g.card(), SHOWING, 'one press, round ' + round);
    assert.strictEqual(g.made.length, 1, 'the same window all along');
  }
});

test('cable in where the computer\u2019s owner lets this site fill a screen: back with no press', async () => {
  const g = await ready({ granted: true, autoFs: true });
  await g.wait(1000);
  assert.strictEqual(stageIn(g), true);
  g.p.window.screen.isExtended = false; await g.wait(4000);
  assert.strictEqual(stageIn(g), false);
  g.p.window.screen.isExtended = true; await g.wait(2000);
  assert.strictEqual(stageIn(g), true);
});

test('they stopped it, then the cable goes and comes: it stays theirs to put back', async () => {
  const g = await showing();
  await g.press();
  g.p.window.screen.isExtended = false; await g.wait(4000);
  g.p.window.screen.isExtended = true; await g.wait(4000);
  assert.strictEqual(stageIn(g), false);
  assert.strictEqual(g.open()[0].document.fullscreenElement, null);
  assert.deepStrictEqual(g.card(), BACK);
});

test('cable out before it was ever up: the small window goes, as before', async () => {
  const g = await ready();
  g.p.window.screen.isExtended = false; await g.wait(4000);
  assert.strictEqual(g.open().length, 0);
});

test('mirrored (the browser sees one screen): today\u2019s words and keys, and nothing filled', async () => {
  const g = await showing();
  g.p.window.screen.isExtended = false; await g.wait(4000);
  assert.strictEqual(g.p.el('bigBtn').hidden, true);
  assert.strictEqual(stageIn(g), false);
  await g.wait(20000);
  assert.ok(['The cable came out', 'Give the audience screen its own picture'].includes(g.p.el('bigTitle').textContent));
});

// ---------- One press (day 29). `unshared`: the share has ended and the card asks for one.
async function unshared(opts) {
  const g = await ready(opts);
  g.p.w.live()[0].end(); await g.wait(1000);
  return g;
}

test('one press: the window the Allow press opened is filled with the logo at once, and the picture moves in when a screen is picked', async () => {
  const g = await ready({ allow: false });
  g.p.w.live()[0].end(); await g.wait(1000);
  await g.press();   // Allow screens
  assert.strictEqual(g.open().length, 1, 'opened by the Allow press');
  assert.strictEqual(stageIn(g), false);
  const win = g.open()[0];
  assert.strictEqual(own(g).title, '', 'on the display already, logo only');
  assert.strictEqual(g.p.el('bigBtn').textContent, 'Share screen');
  await g.p.run('slow');
  await g.press();   // Share screen: the list stays up
  assert.ok(win.document.fullscreenElement, 'the audience screen is filled while the list is up');
  assert.deepStrictEqual([win.asked.length, win.screenX], [1, BIG.left], 'filled where it already is');
  assert.strictEqual(stageIn(g), false, 'the logo only');
  assert.strictEqual(own(g).title, '');
  await g.p.run('fast'); await g.p.run('releaseAll'); await g.wait(1000);
  assert.strictEqual(stageIn(g), true);
  assert.deepStrictEqual(g.card(), SHOWING);
  assert.strictEqual(g.made.length, 1);
});

test('the list takes the full screen away (Chrome does): not counted as their Esc, and where the ask after it is refused one press puts it up', async () => {
  const g = await unshared({ allow: false });
  await g.press(); await g.p.run('slow'); await g.press();
  g.open()[0].document.exitFullscreen(); await g.wait(200);
  assert.deepStrictEqual([g.open()[0].screenX, g.open()[0].outerWidth], [BIG.left, BIG.width], 'still over there, with the logo');
  g.state.refuses = true;   // and the ask once it closes is refused
  await g.p.run('fast'); await g.p.run('releaseAll'); await g.wait(1000);
  assert.deepStrictEqual(g.card(), AGAIN, 'not "Not on the audience screen"');
  g.state.refuses = false;
  await g.press();
  assert.deepStrictEqual(g.card(), SHOWING);
});

test('the list is cancelled: the audience screen is let go, the page says how to try again, and Share fills it again', async () => {
  const g = await unshared({ allow: false });
  await g.press();
  await g.p.run('slow'); await g.p.run('refuse'); await g.press();
  const win = g.open()[0];
  assert.ok(win.document.fullscreenElement);
  await g.p.run('fast'); await g.p.run('releaseAll'); await g.wait(1000);
  assert.strictEqual(win.document.fullscreenElement, null);
  assert.strictEqual(stageIn(g), false);
  assert.deepStrictEqual(g.card(), ['Share your whole screen', 'Share screen'], 'the way to try again');
  assert.strictEqual(g.open().length, 1);
  await g.press(); await g.wait(1000);
  assert.deepStrictEqual(g.card(), SHOWING, 'one press again');
});

test('screens allowed before, pop-ups allowed, nothing shared: the Share press opens the window and it takes one more press', async () => {
  const g = await unshared({ granted: true });
  assert.strictEqual(g.open().length, 0);
  await g.press();
  assert.strictEqual(g.open().length, 1);
  await g.wait(1000);
  await g.press();
  assert.deepStrictEqual(g.card(), SHOWING);
});

test('pop-ups blocked: Share still shares, and the card\u2019s button opens and then fills', async () => {
  const g = await unshared({ granted: true });
  g.state.blocked = true;
  await g.press(); await g.wait(1000);
  assert.strictEqual(g.p.w.live().length, 1, 'shared all the same');
  assert.deepStrictEqual(g.card(), ['Your browser stopped the window', 'Open the window']);
  g.state.blocked = false; await g.press();
  assert.deepStrictEqual(g.card(), AGAIN);
  await g.press();
  assert.deepStrictEqual(g.card(), SHOWING);
});

test('screens refused: today\u2019s path, no window, and Share only shares', async () => {
  const p = await ready({ allow: false });
  p.p.window.getScreenDetails = async () => { throw new Error('denied'); };
  await p.press(); await p.wait(1000);
  assert.strictEqual(p.open().length, 0);
});

test('no wish: a Share press opens and fills nothing', async () => {
  const g = await ready({ granted: true, ask: false });
  g.p.w.live()[0].end(); await g.wait(1000);
  await g.p.run('stop'); await g.wait(1000);
  assert.strictEqual(g.made.length, 0);
});

test('the browser names the laptop screen for a moment: the picture stays and the Mac hears of nothing', async () => {
  const g = await showing();
  g.sent.length = 0;
  const sd = g.open()[0].sd;
  sd.currentScreen = LAPTOP; sd.oncurrentscreenchange(); await g.wait(400);
  sd.currentScreen = BIG; sd.oncurrentscreenchange(); await g.wait(20000);
  assert.strictEqual(stageIn(g), true);
  assert.deepStrictEqual(g.sent.filter((s) => s !== 'live'), []);
});

test('the full window moves to the laptop: hidden at once, then small again and theirs to put back', async () => {
  const g = await showing();
  g.open()[0].sd.currentScreen = LAPTOP; g.open()[0].sd.oncurrentscreenchange();
  await g.wait(100);
  assert.strictEqual(g.p.el('roomFrame').style.visibility, 'hidden');
  await g.wait(10000);
  assert.strictEqual(stageIn(g), false);
  assert.deepStrictEqual(g.card(), BACK);
});

test('the share stops with it up: the window stays full with the logo, and Share again is one press, no new window', async () => {
  const g = await showing();
  const win = g.open()[0];
  for (let i = 0; i < 3; i++) {
    g.p.w.live()[0].end(); await g.wait(5000);
    assert.strictEqual(stageIn(g), false, 'no picture');
    assert.ok(!win.closed && win.document.fullscreenElement, 'still full over there');
    assert.strictEqual(own(g).box.children[1].textContent, '', 'the logo only');
    assert.deepStrictEqual(g.card(), ['Share your whole screen', 'Share screen']);
    assert.strictEqual(g.p.el('bigSwap').textContent, 'Close it on that display');
    await g.press(); await g.wait(1000);
    assert.deepStrictEqual(g.card(), SHOWING, 'one press, round ' + i);
  }
  assert.strictEqual(g.made.length, 1);
});

test('Share again, and the browser\u2019s list takes the kept window\u2019s full screen away: one click brings it back', async () => {
  const g = await showing();
  g.p.w.live()[0].end(); await g.wait(2000);
  await g.p.run('slow'); await g.press();
  g.open()[0].document.exitFullscreen(); await g.wait(200);
  g.state.refuses = true; await g.p.run('fast'); await g.p.run('releaseAll'); await g.wait(3000);
  g.state.refuses = false; await g.press(); await g.wait(1000);
  assert.deepStrictEqual(g.card(), SHOWING);
  assert.strictEqual(g.made.length, 1);
});

test('the share stopped and the window kept: their own Close closes it', async () => {
  const g = await showing();
  g.p.w.live()[0].end(); await g.wait(1000);
  g.p.el('bigSwap').click(); await g.wait(3000);
  assert.strictEqual(g.open().length, 0);
});

test('the host takes it back, or this tab closes: the window goes', async () => {
  for (const end of [(g) => g.caps({ big: { want: false, ask: 1 } }), (g) => g.p.window.fire('pagehide'), async (g) => { g.p.w.live()[0].end(); await g.wait(1000); await g.caps({ big: { want: false, ask: 1 } }); }]) {
    for (const before of [ready, showing]) {
      const g = await before();
      await end(g); await g.wait(1000);
      assert.strictEqual(g.open().length, 0);
    }
  }
});

test('screen plugged in later: the guide asks for the cable first, then the small window comes by itself', async () => {
  const g = await ready({ extended: false });
  assert.strictEqual(g.made.length, 0);
  assert.strictEqual(g.p.el('bigTitle').textContent, 'Plug in the audience screen');
  g.p.window.screen.isExtended = true; await g.wait(2000);
  await g.press();
  assert.strictEqual(g.open().length, 1);
  await g.press();
  assert.deepStrictEqual(g.card(), SHOWING);
});

// The Rooms order (day 27, part 2): share first, let in, and the host picks this laptop later, with no press anywhere near.
async function shared(opts) {
  const g = await ready(Object.assign({ granted: true, ask: false }, opts));
  g.state.blocked = true;   // from here on the browser opens nothing: no press is left
  return g;
}

test('the audience screen was not asked for: a share opens no window at all, however long', async () => {
  const g = await ready({ granted: true, ask: false });
  await g.wait(90000);
  assert.strictEqual(g.made.length, 0);
  assert.strictEqual(g.p.el('bigCard').hidden, true);
});

test('the host asks later, pop-ups allowed: the small window comes by itself, and one press sends it', async () => {
  const g = await ready({ granted: true, ask: false });
  await g.wait(12000); await g.caps();
  assert.strictEqual(g.made.length, 1);
  assert.match(g.made[0].features, /width=460,height=320/);
  assert.deepStrictEqual(g.card(), AGAIN);
  await g.press();
  assert.strictEqual(g.sent.pop(), 'live');
});

test('the host asks later, pop-ups blocked: a press opens it and says one more, and how to skip it next time', async () => {
  const g = await shared();
  await g.wait(12000); await g.caps();
  assert.deepStrictEqual(g.card(), READY);
  assert.strictEqual(g.p.el('bigLink').textContent, 'To skip this press next time: click the blocked pop-up icon at the right of the address bar and choose Always allow.', 'said after a real refusal');
  g.state.blocked = false; await g.press();
  assert.deepStrictEqual(g.card(), AGAIN);
  assert.strictEqual(g.p.el('bigLink').hidden, true);
  await g.press();
  assert.deepStrictEqual(g.card(), SHOWING);
});

test('full screen allowed with no press: it goes by itself', async () => {
  const g = await ready({ granted: true, ask: false, autoFs: true });
  await g.caps(); await g.wait(1000);
  assert.strictEqual(stageIn(g), true);
  assert.deepStrictEqual(g.card(), SHOWING);
});

test('reloaded while it is wanted: nothing is up, and it starts again with the small window', async () => {
  const g = await ready({ granted: true });
  assert.strictEqual(g.open().length, 1);
  assert.strictEqual(stageIn(g), false);
});

// ---------- Windows and Linux presenters
const LINUX = 'Mozilla/5.0 (X11; Linux x86_64) Chrome/130 Safari/537.36';
const WINDOWS = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) Chrome/130 Safari/537.36';
// Linux: no screen is named as the built-in one.
const L_LAPTOP = Object.assign({}, LAPTOP, { isInternal: false }), L_BIG = BIG;

test('Linux: the same order, a small window needs no place', async () => {
  for (const ignoresPlace of [false, true]) {
    const g = await showing({ ua: LINUX, screens: [L_LAPTOP, L_BIG], ignoresPlace });
    assert.strictEqual(g.made.length, 1);
    assert.strictEqual(stageIn(g), true);
    assert.deepStrictEqual(g.card(), SHOWING);
  }
});

test('Linux that fills the wrong screen twice and ignores the place: the tab itself goes', async () => {
  const g = await ready({ ua: LINUX, screens: [L_LAPTOP, L_BIG], ignoresPlace: true, ignoresScreen: true });
  await g.press(); await g.wait(2000);
  await g.press(); await g.wait(2000);
  await g.press(); await g.wait(3000);
  assert.strictEqual(g.open().length, 0);
  assert.strictEqual(g.p.el('bigLine').textContent, 'This whole window moves there, your other tabs too.');
  await g.press(); await g.wait(1000);
  assert.strictEqual(g.tab.full.length, 1);
  assert.strictEqual(g.tab.full[0].left, BIG.left, 'on the chosen screen');
  assert.deepStrictEqual(g.card(), SHOWING);
});

test('Windows rounding and the taskbar: a window short of the edges still covers, half of it does not', () => {
  const Rules = require('../../short-link/site/present/rules.js');
  const screen = { left: 1280, top: 0, width: 1707, height: 960, availLeft: 1280, availTop: 0, availWidth: 1707, availHeight: 912 };
  assert.ok(Rules.windowCovers({ screen, outerWidth: 1706, outerHeight: 911 }));
  assert.ok(Rules.windowCovers({ screen, outerWidth: 1693, outerHeight: 880 }));
  assert.ok(!Rules.windowCovers({ screen, outerWidth: 1280, outerHeight: 720 }));
  // Laptop at 150% and an external of the same captured size: the laptop is never refused as "the audience screen".
  const two = [{ isInternal: true, width: 1280, height: 720 }, { isInternal: false, width: 1920, height: 1080 }];
  assert.ok(Rules.shareVerdict({ surface: 'monitor', settings: { width: 1920, height: 1080 }, screens: two, dpr: 1.5 }).ok);
});

test('the external screen is primary and the laptop is not: the small window is on the laptop, the picture on the external', async () => {
  const ext = Object.assign({}, BIG, { isPrimary: true, left: 0, availLeft: 0 });
  const lap = Object.assign({}, LAPTOP, { isPrimary: false, left: 1920, availLeft: 1920, tab: true });
  const g = await ready({ screens: [ext, lap] });
  assert.ok(+/left=(\d+)/.exec(g.made[0].features)[1] >= 1920, g.made[0].features);
  await g.press();
  assert.strictEqual(g.open()[0].asked[0], ext);
  assert.strictEqual(stageIn(g), true);
});

test('no browser names which screen is built in: the screen that is not this tab\u2019s is chosen', () => {
  const Rules = require('../../short-link/site/present/rules.js');
  const list = [{ isPrimary: true }, { isPrimary: false }];
  assert.strictEqual(Rules.pickRoomScreen(list, 1, []), 0, 'primary external');
  assert.strictEqual(Rules.pickRoomScreen(list, 0, []), 1);
});

test('the words are the computer\u2019s own', () => {
  const Rules = require('../../short-link/site/present/rules.js');
  const facts = { can: true, want: true, whole: true, second: false, hint: true };
  for (const platform of ['windows', 'linux']) {
    const words = JSON.stringify([Rules.bigMoment(Object.assign({ platform }, facts)), Rules.stepView('lost', { platform }), Rules.stepView('extend', { platform }),
      Rules.shareFailureText({ name: 'SecurityError' }, '', platform), Rules.roomPickerLine({ name: 'SecurityError' }, platform)]);
    assert.doesNotMatch(words, /\u2318|Brightness|AirPlay|System Settings|Control Center/);
  }
  assert.match(Rules.bigMoment(Object.assign({ platform: 'windows' }, facts)).line, /Win \+ P/);
  assert.match(Rules.bigMoment(Object.assign({ platform: 'linux' }, facts)).line, /Settings \u203A Displays/);
});
