'use strict';
// The real presenter page (/present/, as a Rooms room's presenter meets it) against a pretend service, Mac and browser,
// on a clock of the walk's own. What the walk may do is in `ops`; what must always be so is in `check`.
const { presenter, element, storage } = require('./page-harness');
const { world } = require('./fake-web');

const CODE = '483920';
const SCREENS = ['hand', 'room', 'endedScreen', 'codeScreen', 'start', 'trouble', 'knock', 'connect', 'ownwin', 'ready'];
const WAITING = /^(Waiting for the host|Connecting|Reconnecting\u2026|Can\u2019t reach the Mac)$/;
const BUTTONS = ['roomShare', 'roomAgain', 'roomLeave', 'stepBtn', 'roomStopLeave', 'codeBtn', 'endedOther', 'startBtn', 'troubleAgain', 'knockCancel', 'connectAgain', 'connectLeave'];

async function page(seed, opts = {}) {
  const w = opts.keep ? opts.keep.w : world(seed);
  const desk = opts.keep ? opts.keep.desk : { knock: 'pending', token: '', n: 0, over: false, taken: false, vanished: false, host: 'live', offline: false, fail: [], seq: 0, signals: [], log: [], laptop: opts.laptop };
  const session = opts.keep ? opts.keep.session : storage(opts.session), local = opts.keep ? opts.keep.local : storage();
  const streams = [];
  function answer(method, at, query, body) {
    if (at.startsWith('/api/questions/code/')) return desk.over ? [404, { ended: true }] : [200, { kind: 'presenter' }];
    if (/\/mode$/.test(at)) return desk.over ? [404, {}] : [200, opts.everyday ? { mode: 'share' } : { room: true, mode: 'share', host: desk.host, ...(desk.laptop === undefined ? {} : { laptop: desk.laptop }) }];
    if (at === '/api/stage/join') {
      if (desk.over) return [404, {}];
      if (body.presenterToken && body.presenterToken === desk.token && desk.knock === 'allowed' && !desk.taken) return [200, { presenterToken: desk.token, mode: 'share' }];
      desk.token = 'k' + ++desk.n; desk.knock = 'pending'; desk.taken = false; desk.signals = [];
      return [200, { knockId: desk.token, presenterToken: desk.token }];
    }
    if (/\/knock$/.test(at)) return query.get('t') === desk.token ? [200, { state: desk.knock, mode: 'share', ...(desk.laptop === undefined ? {} : { laptop: desk.laptop }) }] : [403, {}];
    if (/\/state$/.test(at)) return [200, { host: desk.host, ended: desk.over, recording: 'off' }];
    if (/\/signals$/.test(at)) return desk.vanished ? [404, {}] : desk.taken ? [403, {}] : [200, { signals: desk.signals.filter((s) => s.seq > +query.get('after')) }];
    if (at === '/api/account/me') return [200, { signedIn: false }];
    return [200, {}];
  }
  const fetch = (url, o = {}) => {
    const u = new URL(url, 'https://greenroom.test'), method = o.method || 'GET';
    const body = o.body ? JSON.parse(o.body) : {};
    desk.log.push(method + ' ' + u.pathname);
    if (opts.tap) opts.tap(u, o);
    let status, json;
    if (desk.offline) status = 0;
    else if (desk.fail.length) [status, json] = [desk.fail.shift(), { error: 'no' }];
    else [status, json] = answer(method, u.pathname, u.searchParams, body);
    return w.later(method + ' ' + u.pathname, () => {
      if (!status) throw new TypeError('offline');
      return { status, ok: status < 300, json: async () => json };
    });
  };
  class EventSource { constructor() { this.on = {}; this.closed = false; streams.push(this); } addEventListener(t, f) { this.on[t] = f; } close() { this.closed = true; } }
  const refused = { next: false };
  const p = presenter({ hash: '#' + CODE, session: {}, local: {}, permissions: opts.permissions, ua: opts.ua, realOverlay: opts.realOverlay, fonts: opts.fonts,
    gdm: (options) => { (desk.asked = desk.asked || []).push(options); const no = refused.next; refused.next = false; return w.later('picker', () => { if (opts.shareError) throw Object.assign(new Error(opts.shareError.message), { name: opts.shareError.name }); if (no) throw Object.assign(new Error('Permission denied'), { name: 'NotAllowedError' }); return w.stream([w.track('video', 'screen')].concat(opts.sound && options.audio ? [w.track('audio', 'computer')] : [])); }); },
    globals: Object.assign({ fetch, EventSource, RTCPeerConnection: w.RTCPeerConnection, sessionStorage: session, localStorage: local }, w.clock, opts.globals) });

  const el = p.el;
  const arrows = [0, 1, 2].map(() => element('arrow'));
  el('arrows').querySelectorAll = () => arrows;
  const screen = () => SCREENS.filter((s) => !el(s).hidden);
  const on = (s) => !el(s).hidden;
  const stream = () => streams.filter((s) => !s.closed).pop();
  const push = (event, data) => { const s = stream(); if (s && s.on[event]) s.on[event]({ data: JSON.stringify(data) }); };
  const chan = () => w.peer() && w.peer().channels.control;
  const say = (m) => { const c = chan(); if (c && c.readyState === 'open' && c.onmessage) c.onmessage({ data: JSON.stringify(m) }); };
  const signal = (type, data) => { const m = { seq: ++desk.seq, type, data }; desk.signals.push(m); push('signal', m); };
  const click = (id, when) => { if (when) el(id).fire('click'); };
  const peerState = (s) => { const pc = w.peer(); if (pc && !pc.closed && pc.onconnectionstatechange) { pc.connectionState = s; pc.onconnectionstatechange(); } };
  const inRoom = () => on('room') && !el('roomShare').hidden;
  // The person has stepped back: nothing moves them on again until they press.
  let resting = false, typed = '';

  const ops = {
    enter: () => { if (on('codeScreen') && !el('codeBtn').disabled) { resting = false; p.enter(CODE); } },
    knockAgain: () => click('knockAgain', on('knock') && !el('knockAgain').hidden), knockCancel: () => click('knockCancel', on('knock') && !el('knockCancel').hidden),
    name: () => { if (on('room') && !el('roomField').hidden) { typed = 'Maya ' + seed; el('roomName').value = typed; el('roomName').fire('input'); } },
    share: () => { if (inRoom() && !el('roomShare').disabled) { resting = false; el('roomShare').click(); } },
    again: () => { if (on('room') && !el('roomAgain').hidden) { resting = false; el('roomAgain').click(); } },
    leave: () => { if (on('room')) { resting = true; el('roomLeave').click(); } },
    stop: () => { if (on('ready') && !el('stepBtn').hidden) { resting = false; el('stepBtn').click(); } },
    stopLeave: () => { if (on('ready') && !el('roomStopLeave').hidden) { resting = true; el('roomStopLeave').click(); } },
    screenBar: () => { const t = w.live()[0]; if (t) t.end(); },
    refuse: () => { refused.next = true; },
    allow: () => { if (desk.knock === 'pending') desk.knock = 'allowed'; }, decline: () => { if (desk.knock === 'pending') desk.knock = 'declined'; }, expire: () => { if (desk.knock === 'pending') desk.knock = 'expired'; },
    channel: () => { const c = chan(), pc = w.peer(); if (c && c.readyState === 'connecting' && !pc.closed) { c.readyState = 'open'; pc.connectionState = 'connected'; if (c.onopen) c.onopen(); peerState('connected'); } },
    caps: () => say({ type: 'caps', mode: 'share', projector: true, seq: ++desk.seq, room: { shown: true, recording: false } }),
    answer: () => signal('answer', { sdp: 'a' }), ice: () => signal('ice', { candidate: 'c' }),
    peerFail: () => peerState('failed'), chanClose: () => { const c = chan(); if (c && c.readyState === 'open') { c.readyState = 'closed'; if (c.onclose) c.onclose(); } },
    hostLost: () => { desk.host = 'lost'; push('room', { host: 'lost', ended: false, recording: 'off' }); }, hostBack: () => { desk.host = 'live'; push('room', { host: 'live', ended: desk.over, recording: 'off' }); },
    removed: () => signal('bye', { reason: 'removed' }),
    closeQuietly: () => { desk.over = true; },   // the room closes and this page has no stream to hear it on
    close: () => { desk.over = true; push('room', { host: 'live', ended: true, recording: 'off' }); },
    takeover: () => { desk.taken = true; }, vanish: () => { desk.vanished = true; }, unvanish: () => { desk.vanished = false; },
    bye: () => signal('bye', { reason: 'replaced' }),
    offline: () => { desk.offline = true; }, online: () => { desk.offline = false; },
    e404: () => desk.fail.push(404), e429: () => desk.fail.push(429), e503: () => desk.fail.push(503),
    hidden: () => { p.document.visibilityState = 'hidden'; p.document.fire('visibilitychange'); }, shown: () => { p.document.visibilityState = 'visible'; p.document.fire('visibilitychange'); },
    release: () => w.release(), releaseAll: () => w.release(true), slow: () => { w.hold = 1; }, fast: () => { w.hold = 0; },
    wait: () => w.advance(3000), long: () => w.advance(15000),
  };
  async function run(op) {
    try { const r = op.startsWith('give:') ? w.give(op.slice(5)) : ops[op](); if (r && r.then) await r; } catch (e) { w.errors.push(e); }
    await w.advance(/^(release|releaseAll|give:.*)$/.test(op) ? 0 : 20);
  }

  function check() {
    const wrong = [], up = screen(), live = w.live(), title = el('roomTitle').textContent;
    if (w.errors.length) wrong.push('thrown: ' + (w.errors[0] && w.errors[0].stack || w.errors[0]));
    if (up.length !== 1) wrong.push('not one screen: ' + up.join());
    const saysSo = (on('room') && el('roomField').hidden && WAITING.test(title)) || (on('ready') && p.document.body.dataset.step === 'plive');
    if (live.length && !saysSo) wrong.push('captured on a screen that does not say so: ' + up.join() + ' "' + (on('room') ? title : p.document.body.dataset.step || '') + '"');
    if (live.length > 1) wrong.push('two screens captured');
    if (w.open() > 1) wrong.push(w.open() + ' connections');
    if (streams.filter((s) => !s.closed).length > 1) wrong.push('two streams');
    if ([...w.timers.values()].filter((t) => String(t.f).includes('poll(gen)')).length > 1) wrong.push('two polls');
    if (resting && on('room') && WAITING.test(title)) wrong.push('moved on again after stepping back: "' + title + '"');
    if (typed && el('roomName').value !== typed) wrong.push('typed words were lost');
    return wrong;
  }
  async function settle() {
    desk.offline = false; desk.fail.length = 0; w.hold = 0;
    await w.release(true);
    for (let i = 0; i < 3; i++) await w.advance(10000);
    const wrong = check();
    // A way on: something to press, or a reason to wait.
    const way = BUTTONS.some((id) => !el(id).hidden && !el(id).disabled && screen().some((s) => ({ room: /^room/, ready: /^(step|roomStop)/, codeScreen: /^code/, endedScreen: /^ended/, start: /^start/, trouble: /^trouble/, knock: /^knock/, connect: /^connect/ }[s] || /^$/).test(id)));
    if (!way) wrong.push('no way on: ' + screen().join() + ' "' + (on('room') ? title : el('readyTitle').textContent) + '"');
    return wrong;
  }
  async function reload(more) {
    p.window.fire('pagehide');
    w.live().forEach((t) => t.stop());   // the browser's own doing
    w.timers.clear(); w.held.length = 0; w.peers.forEach((pc) => pc.close());
    return page(seed, Object.assign({ keep: { w, desk, session, local } }, more));
  }
  await w.advance(100);
  return { w, el, desk, ops, run, check, settle, reload, up: screen, document: p.document, window: p.window };
}

const WAY_IN = ['name', 'share', 'wait', 'allow', 'wait', 'channel', 'answer', 'caps', 'wait'];
const ANY = ['enter', 'enter', 'knockAgain', 'knockCancel', 'name', 'share', 'share', 'share', 'again', 'leave', 'stop', 'stop', 'stopLeave', 'screenBar', 'refuse', 'allow', 'allow', 'decline', 'expire', 'channel', 'channel', 'channel', 'caps', 'caps', 'answer', 'ice',
  'peerFail', 'chanClose', 'hostLost', 'hostBack', 'close', 'takeover', 'vanish', 'unvanish', 'unvanish', 'bye', 'offline', 'online', 'online', 'e404', 'e429', 'e503', 'reload', 'hidden', 'shown', 'release', 'release', 'release', 'releaseAll', 'wait', 'wait', 'long'];

module.exports = { page, walks: 300, WAY_IN, ANY, options: () => ({}) };
