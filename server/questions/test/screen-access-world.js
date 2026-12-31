'use strict';
// For screen-access-page.test.js (plans/rooms/briefs/day-29-screen-access.md): the presenter page in a pretend browser that may
// refuse, forget, never answer or half-answer about the displays. Where each window REALLY is, is kept apart from what the
// browser says, so a test can catch the picture on the laptop's display.
const { page, WAY_IN } = require('./presenter-world');
const { element } = require('./page-harness');
const { LAPTOP, BIG } = require('./audience-screen-world');

const no = (name) => Promise.reject(Object.assign(new Error('Permission denied'), { name }));

// o: { perm 'prompt'|'granted'|'denied', answer 'allow'|'dismiss'|'deny', rejects, hangs, oneScreen, noQuery, noApi, noPopups,
//      noMove, noScreenOption, noFsEvent, noIsExtended, masked (availLeft/Top and the window's place say nothing), screens }
async function browser(o = {}) {
  const state = Object.assign({ perm: 'prompt', answer: 'allow', cable: true }, o);
  const [laptop, big] = o.screens || [LAPTOP, BIG];
  const statuses = [], on = {}, made = [], violations = [], acts = [];
  let pressing = false, activated = false, joined = !!(o.early || o.session), g = { stageIn: null };
  const list = () => (state.emptied ? [] : state.cable && !state.oneScreen ? [laptop, big] : [laptop]);
  const extended = () => (state.noIsExtended ? undefined : joined && state.cable);   // `early`: known at the Share press
  const asScreen = (s) => ({ width: s.width, height: s.height, availLeft: state.masked ? 0 : s.availLeft, availTop: state.masked ? 0 : s.availTop, availWidth: s.availWidth, availHeight: s.availHeight, isExtended: extended(), addEventListener() {} });
  const tabDetails = { get screens() { return list(); }, currentScreen: laptop, addEventListener: (t, f) => { on[t] = f; }, removeEventListener() {} };
  const setPerm = (p) => { if (state.emptiesFirst && p !== 'granted') { state.emptied = true; if (on.screenschange) on.screenschange(); made.forEach((x) => x.sd.onscreenschange && x.sd.onscreenschange()); } else state.emptied = false; state.perm = p; statuses.forEach((st) => { if (st.name === 'window-management' && st.onchange) st.onchange(); }); };
  const tabGet = () => {
    if (state.hangs) return new Promise(() => {});
    if (state.rejects) return no('NotAllowedError');
    if (state.perm === 'granted') return Promise.resolve(tabDetails);
    if (state.perm === 'denied' || !pressing) return no('NotAllowedError');
    if (state.answer === 'allow') { setPerm('granted'); return Promise.resolve(tabDetails); }
    if (state.answer === 'deny') setPerm('denied');
    return no('NotAllowedError');
  };
  const permissions = state.noQuery ? undefined : { query: async (q) => {
    const st = { name: q.name, onchange: null, get state() { return q.name === 'window-management' ? state.perm : 'prompt'; } };
    statuses.push(st); return st;
  } };
  const p = await page(7, { laptop: o.laptop !== false, permissions, ua: o.ua, session: o.session, globals: state.noApi ? {} : { getScreenDetails: tabGet } });
  const win = p.window;
  Object.defineProperty(win.screen, 'isExtended', { configurable: true, get: extended });
  Object.assign(win.screen, { width: laptop.width, height: laptop.height, availLeft: 0, availTop: 0, availWidth: laptop.availWidth, availHeight: laptop.availHeight });
  Object.assign(win, { screenX: 100, screenY: 80, outerWidth: 1280, outerHeight: 800 });
  const at = (x) => list().find((s) => x >= s.left && x < s.left + s.width) || laptop;
  const stageEl = p.el('stage');
  const inWindow = (pop) => g.stageIn === pop;
  win.open = (url, name, features) => {
    acts.push('open');
    if (state.noPopups) return null;
    const num = (k) => +((new RegExp(k + '=(-?\\d+)').exec(features) || [0, 0])[1]);
    // without the screen permission a browser keeps a new window on the screen of the page that opened it
    const free = state.perm === 'granted' && !state.noMove;
    const first = free ? at(num('left')) : laptop;
    const handed = pressing; if (state.strictFs) pressing = false;
    const doc = Object.assign(element('pop'), { head: element('head'), body: element('body'), createElement: (t) => element(t), adoptNode: (n) => n, fullscreenElement: null, visibilityState: 'visible' });
    const pop = Object.assign(element('popwin'), { url, name, features, closed: false, document: doc, outerWidth: num('width'), outerHeight: num('height'), at: first,
      sx: free ? num('left') : Math.min(num('left'), laptop.width - 100), sy: free ? num('top') : num('top'),
      moveTo(x, y) { acts.push('move'); if (state.noMove || state.perm !== 'granted') return; pop.sx = x; pop.sy = y; goes(at(x)); },
      resizeTo(w, h) { pop.outerWidth = w; pop.outerHeight = h; },
      close() { if (!pop.closed) { pop.closed = true; pop.fire('pagehide'); } },
      postMessage: (m, opt) => { if (opt.delegate === 'fullscreen') { activated = pressing || !state.strictFs; pop.fire('message', { origin: opt.targetOrigin, data: m }); activated = false; } } });
    Object.defineProperty(pop, 'screen', { get: () => asScreen(pop.at) });
    Object.defineProperty(pop, 'screenX', { get: () => (state.masked ? 8 : pop.sx) });
    Object.defineProperty(pop, 'screenY', { get: () => (state.masked ? 8 : pop.sy) });
    const sd = { get screens() { return list(); }, get currentScreen() { return pop.at; }, addEventListener: (t, f) => { sd['on' + t] = f; }, removeEventListener() {} };
    const goes = (s) => { if (s !== pop.at) { pop.at = s; if (sd.oncurrentscreenchange) sd.oncurrentscreenchange(); } };
    pop.sd = sd;
    if (!state.noApi) pop.getScreenDetails = () => (state.hangs ? new Promise(() => {}) : state.rejects || state.windowRejects || state.perm !== 'granted' ? no('NotAllowedError') : Promise.resolve(sd));
    const fsSaid = () => { if (!state.noFsEvent) doc.fire('fullscreenchange'); };
    doc.documentElement = { requestFullscreen: async (opt) => {
      acts.push('fill');
      if (state.strictFs && !activated) throw new TypeError('Permissions check failed');
      doc.fullscreenElement = doc.documentElement;
      if (opt && opt.screen && !state.noScreenOption && state.perm === 'granted') { pop.sx = opt.screen.left; pop.sy = opt.screen.top; goes(opt.screen); }
      fsSaid();
    } };
    doc.exitFullscreen = async () => { acts.push('unfill'); doc.fullscreenElement = null; fsSaid(); };
    const append = doc.body.appendChild;
    doc.body.appendChild = (c) => {
      if (c === stageEl) { g.stageIn = pop; if (pop.at === laptop) violations.push('the picture entered a window on the laptop\u2019s screen'); }
      return append(c);
    };
    pop.addEventListener('pagehide', () => { if (inWindow(pop)) g.stageIn = null; });
    pop.drag = async (s) => { pop.at = s; pop.sx = s.left + 40; pop.sy = s.top + 40; if (sd.oncurrentscreenchange && state.perm === 'granted') sd.oncurrentscreenchange(); await p.w.advance(700); };
    made.push(pop);
    p.w.clock.setTimeout(() => win.GreenroomAudienceReady(pop), 30);
    return pop;
  };
  stageEl.parentNode = { appendChild: () => { g.stageIn = null; } };
  p.document.adoptNode = (n) => n;
  stageEl.requestFullscreen = async () => {};
  const wait = (ms) => p.w.advance(ms);
  // a reloaded page sees both screens from its first moment (the harness learns of them only now)
  if (o.session) { p.document.fire('visibilitychange'); await wait(500); }
  // `share` is their press, on the name screen
  for (const op of WAY_IN) { pressing = op === 'share'; await p.run(op); pressing = false; }
  joined = true;
  const c = p.w.peer().channels.control, plain = c.send, sent = [], said = [];
  c.send = (m) => { try { const x = JSON.parse(m); if (x.type === 'big') sent.push(x.state); if (x.type === 'timing' && /screens:/.test(x.path)) said.push(x.path); } catch (_) {} return plain && plain.call(c, m); };
  let seq = 100;
  const caps = async () => { c.onmessage({ data: JSON.stringify({ type: 'caps', mode: 'share', projector: false, seq: ++seq, room: { shown: true, recording: false }, big: { want: true, ask: 1 } }) }); await wait(200); };
  const open = () => made.filter((w) => !w.closed);
  const button = () => (p.el('bigBtn').hidden ? '' : p.el('bigBtn').textContent);
  const card = () => [p.el('bigTitle').textContent, button()];
  const press = async (el) => { pressing = true; const b = el || p.el('bigBtn'); if (!el && b.hidden) { p.document.fire('pointerdown', { target: { closest: () => null } }); p.document.fire('pointerup'); } else b.click(); await wait(200); pressing = false; await wait(100); };
  // the small window's own button
  const own = () => { const w = open()[0]; if (!w) return null; const box = w.document.body.children.find((x) => x.className === 'audwait'); return box && !box.hidden ? { title: box.children[1].textContent } : null; };
  const ownPress = async () => { const w = open()[0]; if (!w || !own()) return; pressing = true; activated = true; w.fire('pointerdown', {}); activated = false; pressing = false; await wait(2000); };
  const entered = g.stageIn;
  g = {
    // a press of theirs anywhere else on the page (`on`: the element's closest() answers), or a key
    async anywhere(on, type = 'pointerdown') { pressing = true; p.document.fire(type, { target: { closest: (q) => (on && on(q) ? {} : null) }, key: 'a', preventDefault() {} }); p.document.fire(type === 'keydown' ? 'keyup' : 'pointerup'); await wait(200); pressing = false; await wait(100); },
    // a click in the audience window itself
    async click() { const w = open()[0]; if (!w) return; pressing = true; activated = true; w.fire('pointerdown', { preventDefault() {} }); activated = false; pressing = false; await wait(1500); },
    p, state, made, open, sent, said, violations, acts, wait, caps, press, button, card, own, ownPress, setPerm, laptop, big, stageIn: entered,
    // the picture is on a display other than the laptop's
    shown: () => !!g.stageIn && !g.stageIn.closed && g.stageIn.at !== laptop,
    onLaptop: () => !!g.stageIn && !g.stageIn.closed && g.stageIn.at === laptop,
    // the cable: what was on that screen lands on the laptop's
    async unplug() { state.cable = false; open().forEach((w) => { if (w.at !== laptop) { w.at = laptop; w.sx = 100; w.sy = 80; } }); if (on.screenschange && state.perm === 'granted') on.screenschange(); open().forEach((w) => { if (w.sd.onscreenschange && state.perm === 'granted') w.sd.onscreenschange(); }); await wait(4000); },
    async plug() { state.cable = true; if (on.screenschange && state.perm === 'granted') on.screenschange(); open().forEach((w) => { if (w.sd.onscreenschange && state.perm === 'granted') w.sd.onscreenschange(); }); await wait(2000); },
    async hidden(v) { p.document.visibilityState = v ? 'hidden' : 'visible'; p.document.fire('visibilitychange'); await wait(200); },
  };
  await caps();
  return g;
}
module.exports = { browser, LAPTOP, BIG };
