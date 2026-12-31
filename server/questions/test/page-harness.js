'use strict';
// Runs a real page script (present.js) against a pretend document, storage and service, so a node test can see which screen is up.
const fs = require('node:fs'), path = require('node:path'), vm = require('node:vm');
// WALK_SITE=<folder> walks another copy of the site (test/walk/walk.js, page-walk.test.js).
const SITE = process.env.WALK_SITE ? path.resolve(process.env.WALK_SITE) : path.join(__dirname, '../../short-link/site');

function element(id, hidden) {
  const listeners = {}, attrs = {}, classes = new Set(), kids = {};
  const e = {
    id, hidden: !!hidden, textContent: '', value: '', disabled: false, className: '', innerHTML: '', dataset: {}, style: { setProperty() {}, removeProperty() {} }, children: [], offsetWidth: 0, offsetHeight: 0, clientWidth: 1280,
    classList: { add: (...c) => c.forEach((x) => classes.add(x)), remove: (...c) => c.forEach((x) => classes.delete(x)), contains: (c) => classes.has(c), toggle: (c, on) => { const want = on === undefined ? !classes.has(c) : !!on; if (want) classes.add(c); else classes.delete(c); return want; } },
    addEventListener: (t, f) => { (listeners[t] = listeners[t] || []).push(f); }, removeEventListener() {},
    fire: (t, ev) => (listeners[t] || []).forEach((f) => f(Object.assign({ type: t, preventDefault() {}, target: e, key: '' }, ev))),
    click() { e.fire('click'); }, cloneNode: () => element(id + ' copy'), focus() {}, matches: () => false, closest: () => null, select() {}, remove() {}, play: async () => {}, scrollIntoView() {},
    setAttribute: (k, v) => { attrs[k] = String(v); }, removeAttribute: (k) => { delete attrs[k]; }, getAttribute: (k) => (k in attrs ? attrs[k] : null), hasAttribute: (k) => k in attrs,
    toggleAttribute: (k, on) => { if (on) attrs[k] = ''; else delete attrs[k]; return !!on; },
    appendChild: (c) => { e.children.push(c); return c; }, append: (...c) => e.children.push(...c), prepend() {}, replaceChildren() {}, insertBefore: (c) => { e.children.unshift(c); return c; }, contains: () => false,
    querySelector: (s) => (kids[s] = kids[s] || element(id + ' ' + s)), querySelectorAll: () => [],
    getBoundingClientRect: () => ({ top: 0, left: 0, width: 0, height: 0, right: 0, bottom: 0 }), getContext: () => null,
  };
  return e;
}
const stream = (stopped) => { const t = { kind: 'video', readyState: 'live', addEventListener() {}, removeEventListener() {}, stop() { if (stopped) stopped(); }, getSettings: () => ({ displaySurface: 'monitor', width: 1512, height: 982 }) }; return { getTracks: () => [t], getVideoTracks: () => [t] }; };
const storage = (seed) => { const m = new Map(Object.entries(seed || {})); return { getItem: (k) => (m.has(k) ? m.get(k) : null), setItem: (k, v) => m.set(k, String(v)), removeItem: (k) => m.delete(k), map: m }; };

// Compiled once: the walks load the page thousands of times.
const compiled = new Map();
const script = (file) => compiled.get(file) || compiled.set(file, new vm.Script(fs.readFileSync(path.join(SITE, file), 'utf8'), { filename: file })).get(file);

// opts: { hash, session, local, share: true (the picker gives a screen), api(method, path, body) -> [status, json, delayMs?], gdm(), globals }
function presenter(opts) {
  const html = fs.readFileSync(path.join(SITE, 'present/shell.html'), 'utf8');
  const hidden = new Set([...html.matchAll(/<[a-z]+[^>]*\bid="([^"]+)"[^>]*?\shidden(?=[\s>])[^>]*>/g)].map((m) => m[1]));
  const els = {};
  const byId = (id) => els[id] || (els[id] = element(id, hidden.has(id)));
  const streams = [];
  class EventSource { constructor() { this.on = {}; streams.push(this); } addEventListener(t, f) { this.on[t] = f; } close() {} }
  const body = element('body'), calls = [], session = storage(opts.session), local = storage(opts.local), timers = new Set();
  const document = Object.assign(element('document'), { body, documentElement: element('html'), visibilityState: 'visible', fullscreenElement: null, title: '', getElementById: byId, createElement: (t) => element(t), createElementNS: (n, t) => element(t), querySelector: (s) => byId(s), querySelectorAll: () => [], hasFocus: () => true });
  if (opts.fonts) document.fonts = opts.fonts;   // the page's fonts, for a test of what a late one does
  const location = { hash: opts.hash || '', search: '', pathname: '/present/', hostname: 'greenroom.test', host: 'greenroom.test', origin: 'https://greenroom.test', href: 'https://greenroom.test/present/' + (opts.hash || ''), reload() { calls.push('RELOAD'); } };
  const fetch = async (url, o) => {
    const u = new URL(url, location.origin), method = (o && o.method) || 'GET';
    calls.push(method + ' ' + u.pathname);
    const out = opts.api(method, u.pathname, o && o.body ? JSON.parse(o.body) : {}) || [404, {}];
    if (out[2]) await new Promise((r) => setTimeout(r, out[2]));
    return { status: out[0], ok: out[0] >= 200 && out[0] < 300, json: async () => out[1] };
  };
  const later = (fn, ms) => { const t = setTimeout(fn, ms); timers.add(t); return t; }, every = (fn, ms) => { const t = setInterval(fn, ms); timers.add(t); return t; };
  const window = Object.assign(element('window'), {
    screen: Object.assign(element('screen'), { width: 1512, height: 982, isExtended: false }), name: '', opener: null, toolbar: { visible: true }, devicePixelRatio: 2, innerHeight: 800, innerWidth: 1280,
    open: () => null, scrollTo() {}, matchMedia: () => ({ matches: false, addEventListener() {} }), RTCPeerConnection: class { }, fetch,
  });
  const context = {
    window, document, location, fetch, EventSource, sessionStorage: session, localStorage: local, console: { info() {}, log() {}, warn() {}, error: console.error },
    navigator: { userAgent: opts.ua || 'Mozilla/5.0 (Macintosh) Chrome/130 Safari/537.36', mediaDevices: { getDisplayMedia: async (options) => { calls.push('PICKER'); if (opts.gdm) return opts.gdm(options); if (opts.share) return stream(() => calls.push('CAPTURE STOPPED')); throw Object.assign(new Error('no'), { name: 'NotAllowedError' }); } }, clipboard: {}, permissions: opts.permissions },
    history: { replaceState: (a, b, to) => { location.hash = to.includes('#') ? to.slice(to.indexOf('#')) : ''; }, pushState() {} },
    setTimeout: later, setInterval: every, clearTimeout, clearInterval, requestAnimationFrame: () => 0, cancelAnimationFrame() {}, performance, URL, URLSearchParams, AbortSignal, Date, JSON, Promise, Math,
    MutationObserver: class { observe() {} }, ResizeObserver: class { observe() {} disconnect() {} }, AbortController,
  };
  // A walk brings its own clock, service and browser parts (fake-web.js).
  Object.assign(context, opts.globals);
  if (opts.globals) Object.assign(window, opts.globals);
  Object.assign(window, { location, document, navigator: context.navigator, sessionStorage: session, localStorage: local });
  vm.createContext(context);
  context.window.window = window; context.self = window;
  const run = (file) => script(file).runInContext(context);
  // The page reaches its rules and the server list as globals.
  run('shared/api.js'); run('shared/flow.js'); run('shared/enter.js'); window.GreenroomFlow = window.GreenroomFlow || context.GreenroomFlow; window.GreenroomApi = context.GreenroomApi || window.GreenroomApi; context.GreenroomApi = window.GreenroomApi;
  // The cards over the audience screen are left out unless a test is about them (`realOverlay`).
  if (opts.realOverlay) { document.createTextNode = (t) => element(t); context.getComputedStyle = () => ({ opacity: '1', transform: '' }); run('present/rules.js'); context.GreenroomRules = window.GreenroomRules; run('present/overlay.js'); }
  else window.GreenroomOverlay = { create: () => new Proxy({}, { get: () => () => {} }) };
  for (const f of opts.scripts || ['present/rules.js']) { run(f); }
  for (const k of Object.keys(window)) if (/^(Greenroom|Join)/.test(k)) context[k] = window[k];
  run('present/audience.js'); context.GreenroomAudience = window.GreenroomAudience;
  run('present/screens.js'); context.GreenroomScreens = window.GreenroomScreens;
  run('present/hide.js'); context.GreenroomHide = window.GreenroomHide;
  run('present/laptop-picture.js'); context.GreenroomLaptopPicture = window.GreenroomLaptopPicture;
  run('present/hostchat-rules.js'); run('present/hostchat-files.js'); run('present/hostchat-media.js'); run('present/hostchat-notify.js'); run('present/hostchat-status.js'); run('present/hostchat-find.js'); run('present/hostchat-core.js'); run('present/hostchat-panel.js'); run('present/hostchat-look.js'); run('present/hostchat.js'); context.GreenroomHostChat = window.GreenroomHostChat; context.GreenroomHostChatFiles = window.GreenroomHostChatFiles; context.GreenroomHostChatMedia = window.GreenroomHostChatMedia; run('shared/video-place.js'); window.GreenroomVideoPlace = context.GreenroomVideoPlace;
  run('present/present.js');
  const SCREENS = ['hand', 'room', 'endedScreen', 'codeScreen', 'start', 'trouble', 'knock', 'connect', 'ownwin', 'ready'];
  return {
    el: byId, calls, session, local, location,
    rules: window.GreenroomRules,
    window, document,
    // what the service pushes down the presenter's stream
    push(event, data) { const s = streams[streams.length - 1]; if (s && s.on[event]) s.on[event]({ data: JSON.stringify(data) }); },
    // types into the six code boxes and presses Continue
    enter(code) { const b = byId('boxes').children[0]; b.value = code; b.fire('input'); byId('codeForm').fire('submit'); },
    typed: () => byId('boxes').children.map((x) => x.value).join(''),
    wait: (ms) => new Promise((r) => setTimeout(r, ms)),
    up: () => SCREENS.filter((s) => !byId(s).hidden).join(),
    // every screen that was up, in order, over `ms`
    async watch(ms) { const seen = []; const end = Date.now() + ms; do { const s = this.up(); if (seen[seen.length - 1] !== s) seen.push(s); await new Promise((r) => setTimeout(r, 10)); } while (Date.now() < end); return seen; },
    close() { timers.forEach((t) => { clearTimeout(t); clearInterval(t); }); },
  };
}
module.exports = { presenter, element, storage };
