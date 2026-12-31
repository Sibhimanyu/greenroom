'use strict';
// For the audience-screen tests: the presenter page with pretend screens and windows (plans/rooms/briefs/day-27-no-bar.md).
const { page, WAY_IN } = require('./presenter-world');
const { element } = require('./page-harness');

const LAPTOP = { isPrimary: true, isInternal: true, left: 0, top: 0, width: 1512, height: 982, availLeft: 0, availTop: 0, availWidth: 1512, availHeight: 950 };
const BIG = { isPrimary: false, isInternal: false, left: 1512, top: 0, width: 1920, height: 1080, availLeft: 1512, availTop: 0, availWidth: 1920, availHeight: 1080 };

// opts.blocked: the browser opens no window. opts.allowed false: it has not been asked for the screens yet.
async function ready(opts = {}) {
  const on = {}, details = { screens: [LAPTOP, BIG], currentScreen: LAPTOP, addEventListener: (t, f) => { on[t] = f; } };
  // `granted`: window management is already allowed when the page loads. `join: false`: stop at the name screen.
  // `autoFs`: its owner also lets this site fill a screen with no press.
  const permissions = opts.granted ? { query: async (q) => ({ state: q.name === 'window-management' || opts.autoFs ? 'granted' : 'prompt' }) } : undefined;
  if (opts.screens) { details.screens = opts.screens; details.currentScreen = opts.screens.find((s) => s.tab) || opts.screens[0]; }
  // `laptop`: what the room's code says before the knock (undefined here: yes; null: an older Mac, not said).
  const p = await page(7, { laptop: opts.laptop === null ? undefined : opts.laptop !== false, permissions, ua: opts.ua, globals: Object.assign({ getScreenDetails: async () => details }, opts.globals) });
  const tab = { screen: details.currentScreen, full: [] };
  const sent = [], made = [], said = [], told = [], win = p.window;
  const state = { blocked: !!opts.blocked, pop: null, ignoresScreen: !!opts.ignoresScreen, refuses: !!opts.refuses };
  // `activation`: what the browser says of a press (navigator.userActivation), there from the start: Chrome's screen list gives one.
  if (opts.activation) win.navigator.userActivation = opts.activation;
  // `early`: the second display is known at the name screen's Share. Else it is learnt just after (the window is not opened by
  // that press), which is what most of these tests are about.
  win.screen.isExtended = !!opts.early && opts.extended !== false;
  win.open = (url, name, features) => {
    if (state.blocked) return null;
    const num = (k) => +new RegExp(k + '=(-?\\d+)').exec(features)[1], left = num('left'), top = num('top');
    const at = (x) => details.screens.find((s) => x >= s.left && x < s.left + s.width) || details.screens[0];
    // `ignoresPlace` (Linux on Wayland): the window stays where the compositor likes and reports 0,0.
    const sd = { currentScreen: opts.ignoresPlace ? tab.screen : at(left), screens: details.screens, addEventListener: (t, f) => { sd['on' + t] = f; } };
    const goes = (s) => { if (s !== sd.currentScreen) { sd.currentScreen = s; if (sd.oncurrentscreenchange) sd.oncurrentscreenchange(); } };
    const doc = Object.assign(element('pop'), { head: element('head'), body: element('body'), createElement: (t) => element(t), adoptNode: (n) => n, fullscreenElement: null, visibilityState: 'visible' });
    const pop = Object.assign(element('popwin'), { url, name, features, closed: false, document: doc, outerWidth: num('width'), outerHeight: num('height'), sd, asked: [],
      screenX: opts.ignoresPlace ? 0 : left, screenY: opts.ignoresPlace ? 0 : top,
      moveTo(x, y) { if (opts.ignoresPlace) return; pop.screenX = x; pop.screenY = y; sd.currentScreen = at(x); },
      resizeTo(w, h) { pop.outerWidth = w; pop.outerHeight = h; },
      getScreenDetails: async () => sd,
      close() { if (!pop.closed) { pop.closed = true; pop.fire('pagehide'); } },
      postMessage: (m, o) => { if (o.delegate === 'fullscreen') pop.fire('message', { origin: state.origin || o.targetOrigin, data: m }); } });
    // `ignoresScreen`: the browser fills the screen the window is on, whatever it was asked
    doc.documentElement = { requestFullscreen: async (o) => { pop.asked.push(o && o.screen); if (state.refuses) throw new TypeError('Permissions check failed'); doc.fullscreenElement = doc.documentElement; if (o && o.screen && !state.ignoresScreen) goes(o.screen); doc.fire('fullscreenchange'); } };
    doc.exitFullscreen = async () => { doc.fullscreenElement = null; goes(at(pop.screenX)); doc.fire('fullscreenchange'); };
    const append = doc.body.appendChild;
    doc.body.appendChild = (c) => { if (c.id === 'stage') state.stageIn = pop; return append(c); };
    pop.addEventListener('pagehide', () => { if (state.stageIn === pop) state.stageIn = null; });
    made.push(pop); state.pop = pop;
    p.w.clock.setTimeout(() => win.GreenroomAudienceReady(pop), 30);
    return pop;
  };
  if (opts.join === false) return { p, state, made, open: () => made.filter((w) => !w.closed) };
  p.el('stage').parentNode = { appendChild: () => { state.stageIn = null; } };
  const doc = p.document; doc.adoptNode = (n) => n; const fs = (e) => { doc.fullscreenElement = e; doc.fire('fullscreenchange'); };
  p.el('stage').requestFullscreen = async (o) => { tab.full.push(o.screen); details.currentScreen = o.screen; fs(p.el('stage')); };
  doc.exitFullscreen = async () => { details.currentScreen = tab.screen; fs(null); };
  for (const op of opts.way || WAY_IN) await p.run(op);
  win.screen.isExtended = opts.extended !== false;
  if (opts.way) return { p, state, made, open: () => made.filter((w) => !w.closed) };
  const c = p.w.peer().channels.control, plain = c.send;
  c.send = (m) => { try { const x = JSON.parse(m); if (x.type === 'big') sent.push(x.state); if (x.type === 'timing') told.push(x.path); if (x.type === 'timing' && /audience/.test(x.path) && !/^audience: /.test(x.path)) said.push(x.path.replace('audience full screen with no press, ', '')); } catch (_) {} return plain && plain.call(c, m); };
  let seq = 100;
  const caps = async (over) => { c.onmessage({ data: JSON.stringify(Object.assign({ type: 'caps', mode: 'share', projector: false, seq: ++seq, room: { shown: true, recording: false }, big: { want: true, ask: 1 } }, over)) }); await p.w.advance(200); };
  if (opts.ask !== false) await caps();
  const press = async () => { if (p.el('bigBtn').hidden) { p.document.fire('pointerdown', { target: { closest: () => null } }); p.document.fire('pointerup'); } else p.el('bigBtn').click(); await p.w.advance(200); };
  // The one press the browser needs for the screens (the harness has no permission already given).
  if (opts.allow !== false && p.el('bigBtn').textContent === 'Allow screens' && !p.el('bigBtn').hidden) await press();
  const open = () => made.filter((w) => !w.closed);
  // with no button and no title, the card's one line is what it says
  const card = () => [p.el('bigTitle').hidden ? p.el('bigLine').textContent : p.el('bigTitle').textContent, p.el('bigBtn').hidden ? '' : p.el('bigBtn').textContent];
  return { p, sent, said, told, made, state, details, on, caps, press, open, card, tab, fs, wait: (ms) => p.w.advance(ms) };
}
const SHOWING = ['You\u2019re on the audience screen', 'Take it off the audience screen'];
const READY = ['Ready', 'Show on the audience screen'];
const AGAIN = ['Click anywhere to fill the audience screen.', ''];
const FILL = AGAIN;
const BACK = ['Not on the audience screen', 'Put it back on the audience screen'];
const stageIn = (g) => !!g.state.stageIn && !g.state.stageIn.closed;
// the small window: its logo and one title. No button; `click` is a click anywhere in it.
const own = (g) => { const w = g.open()[0], box = w.document.body.children.find((c) => c.className === 'audwait'); return { box, title: box.children[1].textContent, buttons: box.children.length - 2, click: () => w.fire('pointerdown', {}) }; };
const esc = async (g) => { g.open()[0].document.exitFullscreen(); await g.wait(200); };
// the small window up, and one press on the card
async function showing(opts) { const g = await ready(opts); await g.press(); return g; }

module.exports = { LAPTOP, BIG, ready, SHOWING, READY, AGAIN, FILL, BACK, stageIn, own, esc, showing };
