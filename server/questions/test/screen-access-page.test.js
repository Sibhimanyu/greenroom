'use strict';
// The audience screen never opens on the wrong display (plans/rooms/briefs/day-29-screen-access.md).
const test = require('node:test');
const assert = require('node:assert');
const { browser, LAPTOP } = require('./screen-access-world');

// Presses whatever is offered, in the card and in the small window, a few times over.
async function keepPressing(g, rounds, each) {
  for (let i = 0; i < rounds; i++) {
    if (g.button()) await g.press(); await g.wait(2000);
    await g.ownPress(); await g.wait(1500);
    if (each) each(i);
  }
}
// up and showing, the way the user had it
async function showing(o) {
  const g = await browser(Object.assign({ perm: 'granted' }, o));
  await keepPressing(g, 1);
  return g;
}
const never = (g, what) => { assert.deepStrictEqual(g.violations, [], what); assert.ok(!g.onLaptop(), what + ': the picture is on the laptop'); };

test('the permission is reset after it is taken off: putting it back never puts the picture on the laptop', async () => {
  const g = await showing();
  assert.ok(g.shown(), 'it was up: ' + g.card());
  await g.press(); await g.wait(1000);
  assert.ok(!g.stageIn, 'stopped');
  g.state.answer = 'dismiss';
  g.setPerm('prompt'); await g.wait(500);
  await keepPressing(g, 6, (i) => never(g, 'press ' + i));
});

test('a browser that ignores where a window is put (and the screen asked for): never the picture on the laptop', async () => {
  const g = await browser({ perm: 'granted', noMove: true, noScreenOption: true });
  await keepPressing(g, 6, (i) => never(g, 'press ' + i));
});

test('the screen question that is never answered still leaves a way forward', async () => {
  const g = await browser({ hangs: true });
  if (g.button()) await g.press();
  await g.wait(20000);
  assert.ok(g.button(), 'nothing to press: ' + g.card());
});

test('the window is refused the screens while the tab is not told: never the picture on the laptop', async () => {
  const g = await browser({ perm: 'granted', windowRejects: true, noScreenOption: true, noMove: true });
  await keepPressing(g, 6, (i) => never(g, 'press ' + i));
});

// ---------- Every way the screens can fail, three times each: first show, put back, cable out and in.
// What a person does with what is offered: the card's button; the small window dragged over and filled; "Yes".
async function person(g, rounds = 8) {
  for (let i = 0; i < rounds && !g.shown(); i++) {
    if (g.button()) await g.press();
    await g.wait(2500);
    const w = g.open()[0], x = g.own();
    if (!g.shown() && w && x) {
      if (/^(Drag|This is still)/.test(x.title)) await w.drag(g.big);
      await g.ownPress();
    }
    check(g, 'round ' + i);
  }
}
const STEP = () => ['stepBtn', 'roomStopLeave'];
function check(g, where) {
  assert.deepStrictEqual(g.violations, [], where);
  assert.ok(!g.onLaptop(), where + ': the picture is on the laptop');
  assert.ok(g.open().length <= 1, where + ': ' + g.open().length + ' windows');
}
// a way forward, and nothing done again and again with no press
async function rests(g, where) {
  check(g, where);
  await g.wait(10000);
  const before = g.acts.length;
  await g.wait(60000);
  assert.deepStrictEqual(g.acts.slice(before), [], where + ': repeating by itself');
  check(g, where);
  const own = g.own();
  const way = g.shown() || g.button() || !!own || (!g.state.cable && /cable|Plug/.test(g.card()[0]))
    || STEP().some((id) => !g.p.el(id).hidden && !g.p.el('ready').hidden) || g.p.el('bigTitle').textContent === 'Click Allow';
  assert.ok(way, where + ': no way forward: ' + g.card() + ' / ' + (own && own.title));
}
// `up`: does the picture get there in the end
const CASES = [
  ['never asked', {}, true],
  ['dismissed, then allowed', { answer: 'dismiss' }, true, async (g) => { await g.press(); await rests(g, 'dismissed'); assert.strictEqual(g.button() !== '', true); g.state.answer = 'allow'; }],
  ['dismissed every time: by hand after two presses', { answer: 'dismiss' }, true],
  ['denied', { perm: 'denied' }, true],
  ['granted', { perm: 'granted' }, true],
  ['reset while sharing', { perm: 'granted' }, true, async (g) => { g.state.answer = 'allow'; g.setPerm('prompt'); await g.wait(500); }],
  ['reset and dismissed', { perm: 'granted' }, true, async (g) => { g.state.answer = 'dismiss'; g.setPerm('prompt'); await g.wait(500); }],
  ['the call rejects', { perm: 'granted', rejects: true }, true],
  ['never answers, though granted', { perm: 'granted', hangs: true }, true],
  ['never answers, never asked', { hangs: true }, true],
  ['one screen given', { perm: 'granted', oneScreen: true }, true],
  ['no Permissions API', { noQuery: true }, true],
  ['no Permissions API, refused', { noQuery: true, answer: 'deny' }, true],
  ['no screen API', { noApi: true }, true],
  ['no screen API, nothing said about a second screen', { noApi: true, noIsExtended: true }, false],
  ['pop-ups blocked', { perm: 'granted', noPopups: true }, false],
  ['moveTo and left/top ignored, screen option ignored', { perm: 'granted', noMove: true, noScreenOption: true }, true],
  ['fullscreen screen option ignored', { perm: 'granted', noScreenOption: true }, true],
  ['no fullscreenchange event', { perm: 'granted', noFsEvent: true }, true],
  ['no fullscreenchange event, screen option ignored', { perm: 'granted', noFsEvent: true, noScreenOption: true }, true],
  ['no isExtended', { perm: 'granted', noIsExtended: true }, true],
  ['the window is refused', { perm: 'granted', windowRejects: true }, true],
  ['places and screens that say nothing', { perm: 'granted', rejects: true, masked: true }, true],
  ['both screens one size', { perm: 'granted', rejects: true, screens: [LAPTOP, Object.assign({}, LAPTOP, { isPrimary: false, isInternal: false, left: 1512, availLeft: 1512 })] }, true],
];
for (const [name, opts, up, first] of CASES) {
  test(name, async () => {
    const g = await browser(opts);
    if (first) await first(g);
    await person(g);
    assert.strictEqual(g.shown(), up, name + ', first show: ' + g.card() + ' / ' + (g.own() || {}).title);
    await rests(g, 'first show');
    // stopped, and put back
    if (up) { if (!g.button()) { await g.press(); await g.wait(1000); } await g.press(); await g.wait(1000); assert.ok(!g.stageIn, 'stopped: ' + g.card()); await rests(g, 'stopped'); await person(g); assert.ok(g.shown(), 'put back: ' + g.card() + ' / ' + (g.own() || {}).title); await rests(g, 'put back'); }
    await g.unplug(); check(g, 'cable out'); assert.ok(!g.stageIn, 'cable out: the picture is taken out');
    await rests(g, 'cable out');
    await g.plug(); check(g, 'cable in');
    await person(g);
    assert.strictEqual(g.shown(), up, 'cable in: ' + g.card() + ' / ' + (g.own() || {}).title);
    await rests(g, 'cable in');
  });
}

for (const [name, when] of [['while it is showing', 'showing'], ['after it is taken off', 'stopped'], ['while the small window is open', 'open']]) {
  test('the permission is reset ' + name, async () => {
    const g = await browser({ perm: 'granted' });
    if (when === 'open') { await g.wait(1000); assert.ok(g.open().length === 1 && !g.stageIn, 'the small window, no picture yet'); } else await person(g);
    if (when === 'stopped') { await g.press(); await g.wait(1000); }
    g.state.answer = 'dismiss'; g.setPerm('prompt'); await g.wait(1000);
    check(g, name);
    if (when === 'showing') assert.ok(g.shown(), 'proven still over there: left up, ' + g.card());
    await rests(g, name);
    // the next step is today's one, and it goes on by itself once allowed
    if (when !== 'showing') { assert.deepStrictEqual(g.card(), ['Let Greenroom use both screens', 'Allow screens'], name); assert.strictEqual(g.open().length, 0, 'no window left lying'); g.state.answer = 'allow'; await person(g); assert.ok(g.shown(), name + ': ' + g.card()); }
  });
}

test('by hand on the laptop\u2019s own screen: not filled, and said so', async () => {
  const g = await browser({ perm: 'granted', rejects: true });
  await g.wait(1000);
  if (!g.open().length) await g.press();
  assert.strictEqual(g.own().title, 'Drag this window to the audience screen, then click anywhere in it');
  await g.ownPress();
  assert.strictEqual(g.own().title, 'This is still your laptop\u2019s screen');
  assert.strictEqual(g.open()[0].document.fullscreenElement, null);
  await g.ownPress();
  assert.strictEqual(g.card()[0], 'This is still your laptop\u2019s screen');
  assert.strictEqual(g.p.el('bigLine').textContent, 'If it will not move there, try Ulaa, Chrome or Edge.');
});

test('cannot tell which screen: the logo first and one question; No takes it back', async () => {
  const g = await browser({ perm: 'granted', rejects: true, masked: true, screens: [LAPTOP, Object.assign({}, LAPTOP, { isPrimary: false, isInternal: false, left: 1512, availLeft: 1512, width: 1920, height: 1080 })] });
  await g.wait(1000);
  if (!g.open().length) await g.press();
  await g.open()[0].drag(g.big); await g.ownPress();
  assert.ok(!g.stageIn, 'logo first');
  assert.deepStrictEqual(g.card(), ['Is it on the audience screen?', 'Yes']);
  g.p.el('bigSwap').click(); await g.wait(1000);
  assert.strictEqual(g.open()[0].document.fullscreenElement, null);
  assert.ok(!g.stageIn);
  await g.ownPress();
  await g.press(); await g.wait(1000);
  assert.ok(g.shown(), 'yes: ' + g.card());
});

test('pop-ups blocked: said, with one button that opens it from that press', async () => {
  const g = await browser({ perm: 'granted', noPopups: true });
  await g.press(); await g.wait(1000);
  assert.deepStrictEqual(g.card(), ['Your browser stopped the window', 'Open the window']);
  g.state.noPopups = false; await g.press(); await g.wait(1000);
  assert.strictEqual(g.open().length, 1);
});

test('one line in the Mac\u2019s log for each change of state and way', async () => {
  const g = await browser({ perm: 'granted' });
  await person(g);
  assert.ok(g.said.some((x) => /^screens: granted \u00b7 way: named screen \u00b7 proven: yes/.test(x)), g.said.join('\n'));
  assert.strictEqual(new Set(g.said).size, g.said.length, g.said.join('\n'));
});

test('the pure rules: access state and the by-hand verdict', () => {
  const R = require('../../short-link/site/present/rules.js');
  const d = (n) => ({ currentScreen: {}, screens: new Array(n).fill({}) });
  assert.strictEqual(R.accessState({ supported: false }), 'unsupported');
  assert.strictEqual(R.accessState({ supported: true, permission: 'prompt' }), 'ask');
  assert.strictEqual(R.accessState({ supported: true, permission: 'denied' }), 'blocked');
  assert.strictEqual(R.accessState({ supported: true, details: d(2), isExtended: true }), 'granted');
  assert.strictEqual(R.accessState({ supported: true, details: d(1), isExtended: true }), 'failing');
  assert.strictEqual(R.accessState({ supported: true, details: d(1), isExtended: false }), 'granted');
  assert.strictEqual(R.accessState({ supported: true, failed: true }), 'failing');
  const tab = { availLeft: 0, availTop: 0, width: 1512, height: 982, x: 100, y: 80 };
  const big = { availLeft: 1512, availTop: 0, width: 1920, height: 1080, x: 1600, y: 40 };
  const v = (win, o) => R.handVerdict(Object.assign({ extended: true, win, tab, share: { width: 3024, height: 1964 } }, o));
  assert.strictEqual(v(tab), 'laptop');
  assert.strictEqual(v(big), 'other');
  assert.strictEqual(v(big, { extended: false }), 'laptop');
  assert.strictEqual(v(Object.assign({}, big, { x: 8, y: 8 })), 'unknown');
  assert.strictEqual(v({}), 'unknown');
  assert.strictEqual(R.handVerdict({ extended: true, win: tab, tab: big, share: { width: 3024, height: 1964 } }), 'laptop', 'the tab moved over, the window on the laptop');
});

test('blocked: the card says where to allow it, and goes on by itself once it is', async () => {
  const g = await browser({ perm: 'denied' });
  assert.deepStrictEqual(g.card(), ['Allow it here', 'Try again']);
  g.setPerm('granted'); await g.wait(2000);
  assert.strictEqual(g.button(), '', g.card().join(' / '));
  assert.strictEqual(g.p.el('bigLine').textContent, 'Click anywhere to fill the audience screen.');
  assert.strictEqual(g.open().length, 1, 'the small window, with no press');
  assert.ok(!g.stageIn);
  await g.anywhere(); await g.wait(2000);
  assert.ok(g.shown(), 'one click anywhere');
});

test('the list is emptied before the permission is said to be gone (Chrome): still today\u2019s Allow step', async () => {
  const g = await browser({ perm: 'granted', emptiesFirst: true });
  await person(g);
  await g.press(); await g.wait(1000);
  g.state.answer = 'dismiss'; g.setPerm('prompt'); await g.wait(2000);
  assert.deepStrictEqual(g.card(), ['Let Greenroom use both screens', 'Allow screens']);
  assert.strictEqual(g.open().length, 0);
});
