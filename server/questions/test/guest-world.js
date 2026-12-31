'use strict';
// The real room page (/room/, every script it lists) against a pretend service, Mac and browser, on a clock of the
// walk's own. What the walk may do is in `ops`; what must always be so is in `check`.
const fs = require('node:fs'), path = require('node:path'), vm = require('node:vm');
const { element, storage } = require('./page-harness');
const { world } = require('./fake-web');

// WALK_SITE=<folder> walks another copy of the site.
const DIR = path.join(process.env.WALK_SITE ? path.resolve(process.env.WALK_SITE) : path.join(__dirname, '../../short-link/site'), 'room');
const HTML = fs.readFileSync(path.join(DIR, 'index.html'), 'utf8');
const SCRIPTS = [...HTML.matchAll(/<script src="\/room\/([^"]+)"/g)].map((m) => new vm.Script(fs.readFileSync(path.join(DIR, m[1]), 'utf8'), { filename: m[1] }));
const HIDDEN = new Set([...HTML.matchAll(/<[a-z]+[^>]*\bid="([^"]+)"[^>]*?\shidden(?=[\s>])[^>]*>/g)].map((m) => m[1]));
// What each button stands inside, so a hidden one is never pressed.
const INSIDE = { go: ['gate', 'join'], again: ['gate'], now: ['gate'], cancel: ['gate'], preMic: ['gate', 'toggles'], preCam: ['gate', 'toggles'], retry: ['gate', 'ready', 'trouble'], leave: ['room'], mic: ['room'], cam: ['room'], share: ['room'], chatButton: ['room'], askButton: ['room'], close: ['room', 'panel'], noReply: ['room', 'panel', 'replying'] };
const ENDED = /waited too long|didn\u2019t let you in|removed you|room is full|You left|connection was lost|isn\u2019t answering|isn\u2019t letting you in|room closed|room is open again|no longer in the room|has a new link|Couldn\u2019t join|Moving to the call|Opening the call|no longer works/;

async function guest(seed, opts = {}) {
  const w = opts.keep ? opts.keep.w : world(seed);
  const els = {};
  const byId = (id) => {
    if (els[id]) return els[id];
    const e = (els[id] = element(id, HIDDEN.has(id)));
    e.textContent = id === 'title' ? 'Join the room' : id === 'status' ? 'Looking for the room\u2026' : '';
    e.lastElementChild = element(id + ' last'); e.options = [element('o0'), element('o1')];
    Object.assign(e, { scrollHeight: 0, scrollTop: 0, clientHeight: 0 });
    return e;
  };
  // The service's side of it.
  const desk = opts.keep ? opts.keep.desk : { open: opts.open !== false, call: !!opts.call, offline: false, fail: [], tickets: new Map(), n: 0, seq: 0, log: [], meeting: 'https://meet.example/1' };
  function answer(method, at, query, ticket, body) {
    const g = desk.tickets.get(ticket);
    if (at === '/') return [200, desk.open ? { open: true, call: desk.call, title: 'Priya\u2019s room' } : { open: false }];
    if (at === '/probe') { if (!desk.open) return [404, {}]; const t = 't' + ++desk.n; desk.tickets.set(t, { box: [], out: false, returned: false, allowed: false }); return [201, { ticket: t }]; }
    if (at === '/signal' && body.type === 'bye') { if (g) g.returned = true; return [200, {}]; }
    if (!g || g.gone) return [403, { error: 'forbidden' }];
    if (at === '/signals') { const got = { open: desk.open, signals: g.box.filter((s) => s.seq > +query.get('after')) }; if (g.out) g.gone = true; return [200, got]; }
    if (g.out) return [403, { error: 'forbidden' }];
    if (!desk.open) return [404, {}];
    if (at === '/meeting') return g.allowed || desk.call ? [200, { url: desk.meeting }] : [403, {}];
    return [200, {}];
  }
  const fetch = (url, o) => {
    const u = new URL(url, 'https://greenroom.test'), at = u.pathname.replace('/api/guests/desk', '') || '/';
    const ticket = o.headers['x-guest-ticket'] || '', body = o.body ? JSON.parse(o.body) : null;
    if (body && body.type === 'bye' && desk.tickets.get(ticket)) desk.tickets.get(ticket).tried = true;
    desk.log.push(o.method + ' ' + at);
    if (at === '/knock') { (desk.knocks = desk.knocks || []).push(body); const old = desk.tickets.get(body.was); if (old) old.returned = true; }
    if (body && body.type === 'bye') (desk.byes = desk.byes || []).push(ticket);
    let status, json;
    if (desk.offline) { status = 0; const g = desk.tickets.get(ticket); if (g && body && body.type === 'bye') g.unreachable = true; }
    else if (desk.fail.length) {
      [status, json] = [desk.fail.shift(), { error: 'no' }];
      if (status === 404 && body && body.type === 'bye' && desk.tickets.get(ticket)) desk.tickets.get(ticket).unreachable = true;   // "not here": nothing to hand back
    }
    else [status, json] = answer(o.method, at, u.searchParams, ticket, body);
    return w.later(o.method + ' ' + at, () => {
      if (at === '/probe' && json && json.ticket && desk.tickets.get(json.ticket)) desk.tickets.get(json.ticket).known = true;
      if (!status) throw new TypeError('offline');
      return { status, ok: status < 300, json: async () => json };
    });
  };
  const document = Object.assign(element('document'), { body: element('body'), title: '', getElementById: byId, createElement: (t) => element(t), createElementNS: (n, t) => element(t) });
  const refused = { next: '' };
  let askedAfter = 0, gaveUp = false;
  const navigator = { userAgent: opts.ua || 'Mozilla/5.0 (Macintosh) Chrome/130 Safari/537.36', onLine: true, mediaDevices: {
    getUserMedia: (c) => { if (ENDED.test(byId('title').textContent) && !byId('gate').hidden) askedAfter += 1; const no = desk.noCamera && c.video ? 'NotAllowedError' : refused.next; refused.next = ''; return w.later('gUM', () => { if (no) throw Object.assign(new Error(no), { name: no }); return w.stream(Object.keys(c).map((k) => w.track(k, k))); }); },
    getDisplayMedia: () => w.later('picker', () => w.stream([w.track('video', 'screen')])),
    enumerateDevices: async () => [] } };
  // Our own menu (shared/menu.js, not loaded here): what was last offered, to pick from.
  let offered = null;
  const window = Object.assign(element('window'), { matchMedia: () => ({ matches: false }), GrMenu: { open: (o) => { offered = o; }, close: () => { offered = null; } } });
  const went = [];
  const session = opts.keep ? opts.keep.session : storage(), local = opts.keep ? opts.keep.local : storage({ 'gr.name': opts.name === undefined ? 'Asha' : opts.name });
  const context = Object.assign({ window, document, navigator, fetch, sessionStorage: session, localStorage: local, RTCPeerConnection: w.RTCPeerConnection,
    MediaStream: class { constructor(l = []) { Object.assign(this, w.stream(l)); } }, location: { hash: opts.hash === undefined ? '#' + 'a'.repeat(32) : opts.hash, reload() {}, assign: (u) => went.push(u) },
    crypto: require('crypto').webcrypto, Option: class {}, console, URL, Math: Object.assign(Object.create(Math), { random: () => 0.5 }) }, w.clock);
  vm.createContext(context);
  vm.runInContext('var self = this;', context);
  for (const script of SCRIPTS) {
    script.runInContext(context);
    for (const k of Object.keys(window)) if (k.startsWith('Room')) context[k] = window[k];
    if (context.RoomRules) window.RoomRules = context.RoomRules;
  }

  const shown = (id) => !byId(id).hidden && (INSIDE[id] || []).every((p) => !byId(p).hidden);
  const chan = () => w.peer() && w.peer().channels.room;
  const ticket = () => [...desk.tickets.values()].pop();
  const inRoom = () => !byId('room').hidden;
  // A word from the Mac: by the service, to the newest page that asked.
  const mac = (type, data) => { const g = ticket(); if (!g || g.out) return; g.box.push({ seq: ++desk.seq, type, data: data || null }); if (type === 'allowed' || type === 'full') g.allowed = true; if (['declined', 'removed', 'busy', 'lost'].includes(type)) g.out = true; };
  const say = (m) => { const c = chan(), g = ticket(); if (c && c.readyState === 'open' && c.onmessage && g && !g.out) { if (m.type === 'allowed') g.allowed = true; c.onmessage({ data: JSON.stringify(m) }); } };
  const state = (s) => { const pc = w.peer(); if (pc && !pc.closed && pc.oniceconnectionstatechange) { pc.iceConnectionState = s; pc.oniceconnectionstatechange(); } };
  let typed = '', draft = false;
  const press = (id) => { if (shown(id)) byId(id).fire('click', { currentTarget: byId(id) }); };

  const ops = {
    join: () => { if (shown('go') && !byId('go').disabled) byId('join').fire('submit'); },
    again: () => press('again'), now: () => press('now'), cancel: () => { if (shown('cancel')) { gaveUp = true; press('cancel'); } }, leave: () => press('leave'),
    mic: () => press('mic'), cam: () => press('cam'), preMic: () => press('preMic'), preCam: () => press('preCam'), retry: () => press('retry'),
    share: () => press('share'), chatButton: () => press('chatButton'), close: () => press('close'),
    name: () => { if (shown('go')) byId('name').value = 'Maya'; },
    type: () => { if (inRoom()) { typed = 'a long question ' + seed; byId('line').value = typed; draft = true; } },
    send: () => { if (inRoom() && byId('line').value) { byId('say').fire('submit'); if (!byId('line').value) draft = false; } },
    alone: () => { if (inRoom() && !byId('who').hidden) { byId('to').fire('click'); offered.onPick('host'); } },
    screenBar: () => { const t = w.live().find((x) => x.what === 'screen'); if (t) t.end(); },
    unplug: () => { const t = w.live().find((x) => x.what === 'video'); if (t) t.end(); },
    refuse: () => { refused.next = 'NotAllowedError'; },
    channel: () => { const c = chan(); if (c && c.readyState === 'connecting' && !w.peer().closed) { c.readyState = 'open'; w.peer().iceConnectionState = 'connected'; c.onopen(); state('connected'); } },
    // The Mac lets nobody in who has not knocked.
    allowed: () => { if (desk.log.includes('POST /knock')) mac('allowed'); }, allowedChan: () => { if (desk.log.includes('POST /knock')) say({ type: 'allowed' }); },
    declined: () => mac('declined'), removed: () => mac('removed'), busy: () => mac('busy'), lost: () => mac('lost'), full: () => mac('full'),
    bye: () => mac('bye'), byeChan: () => say({ type: 'bye' }), byeNewLink: () => say({ type: 'bye', newLink: true }), move: () => mac('move', { url: 'https://meet.example/2' }), nocall: () => mac('nocall'),
    answer: () => mac('answer', { sdp: 'a' }), ice: () => mac('ice', { candidate: 'c' }),
    roomSays: () => say({ type: 'room', host: 'Priya', questions: '483920', recording: true }), muted: () => say({ type: 'muted' }), roomQuiet: () => say({ type: 'room', host: 'Priya', questions: '', recording: true }),
    chatIn: () => say({ type: 'chat', name: 'Ben', text: 'hi', at: 1 }),
    shut: () => { desk.open = false; }, reopen: () => { desk.open = true; }, offline: () => { desk.offline = true; navigator.onLine = false; }, online: () => { desk.offline = false; navigator.onLine = true; },
    e404: () => desk.fail.push(404), e429: () => desk.fail.push(429), e503: () => desk.fail.push(503),
    drop: () => state('disconnected'), up: () => state('connected'),
    pageshow: () => {}, hidden: () => document.fire('visibilitychange'),
    release: () => w.release(), releaseAll: () => w.release(true), slow: () => { w.hold = 1; }, fast: () => { w.hold = 0; },
    wait: () => w.advance(3000), long: () => w.advance(30000),
  };
  async function run(op) {
    if (op === 'join' || op === 'again') gaveUp = false;
    // "give:<label>": the oldest answer of that kind, and no other.
    try { const r = op.startsWith('give:') ? w.give(op.slice(5)) : ops[op](); if (r && r.then) await r; } catch (e) { w.errors.push(e); }
    await w.advance(/^(release|releaseAll|give:.*)$/.test(op) ? 0 : 20);
  }

  // What must be so after every step. Returns what is not.
  function check() {
    const wrong = [];
    const title = byId('title').textContent, gate = !byId('gate').hidden, room = inRoom(), live = w.live();
    // Cut off, not left: the desk is meant to keep that place for the next knock.
    if (gate && /connection was lost/.test(title) && ticket()) ticket().held = true;
    if (w.errors.length) wrong.push('thrown: ' + (w.errors[0] && w.errors[0].stack || w.errors[0]));
    if (gate === room) wrong.push('not one screen: gate ' + gate + ', room ' + room);
    if (gate && (!title || !byId('status').textContent)) wrong.push('a screen that says nothing');
    if (gate && ENDED.test(title) && live.length) wrong.push('captured after "' + title + '": ' + live.map((t) => t.what));
    if (w.open() > 1) wrong.push(w.open() + ' connections');
    for (const loop of ['read', 'look', 'ask']) if (w.waiting(loop) > 1) wrong.push('two ' + loop + ' loops');
    if (w.waiting('look') + w.waiting('ask') > 1) wrong.push('two looks at the room');
    if (room && !(ticket() && ticket().allowed)) wrong.push('in the room without being let in');
    if (went.length && !ENDED.test(title)) wrong.push('the page was moved while it says "' + title + '"');
    const screen = live.filter((t) => t.what === 'screen');
    if (screen.length) {
      if (byId('sharing').hidden || !room) wrong.push('the screen is captured and the page does not say so');
      else if (screen.length > 1) wrong.push('two screens captured');
    }
    if (gaveUp && went.length) wrong.push('the page was moved after Stop waiting');
    if (askedAfter) wrong.push('the camera or microphone was asked for after the end');
    if (draft && byId('line').value !== typed) wrong.push('typed words were lost');
    return wrong;
  }
  // Everything answered and time gone by: is there still a way on, and was every ticket handed back?
  async function settle() {
    desk.offline = false; navigator.onLine = true; desk.fail.length = 0; w.hold = 0;
    await w.release(true);
    for (let i = 0; i < 6; i++) await w.advance(10000);
    const wrong = check();
    if (!inRoom()) {
      const title = byId('title').textContent;
      const way = ['go', 'again', 'now', 'cancel'].some((id) => shown(id) && !byId(id).disabled);
      const reason = /isn\u2019t complete|no longer works|has a new link|isn\u2019t letting you in|Moving|Opening/.test(title) || (!desk.open && /isn\u2019t open|opens? it again|back|asleep/.test(byId('status').textContent));
      if (!way && !reason) wrong.push('no way on: "' + title + '" / "' + byId('status').textContent + '"');
    }
    // What the Mac was last told about the screen is what is captured and sent.
    const pc = w.peer(), line = pc && pc.channels.room;
    if (inRoom() && line && line.readyState === 'open') {
      const told = line.sent.map((x) => JSON.parse(x)).filter((m) => m.type === 'screen').pop();
      const live = w.live().find((t) => t.what === 'screen') || null, sent = pc.senders[2] && pc.senders[2].track;
      if (!!(told && told.on) !== !!live) wrong.push('the Mac was told the screen is ' + (told && told.on ? 'on' : 'off') + ', and it is not');
      if (live && sent !== live) wrong.push('a screen is captured and not sent');
    }
    const mine = [...desk.tickets.values()];
    const kept = mine.filter((g, i) => !g.returned && !g.out && !g.unreachable && !g.held && (ENDED.test(byId('title').textContent) || i < mine.length - 1));
    if (kept.length) wrong.push(kept.length + ' ticket(s) never handed back');
    return wrong;
  }
  // The tab reloaded: the old page is told it is going, then a new one starts with what the browser keeps.
  async function reload() {
    window.fire('pagehide');
    await w.advance(0);
    const left = w.live().map((t) => t.what);
    if (left.length) w.errors.push(new Error('captured after the page was left: ' + left));
    // A page that has gone cannot send a "bye" again, nor hand back a ticket it never heard of.
    desk.tickets.forEach((g) => { if (g.tried || !g.known) g.unreachable = true; });
    w.timers.clear(); w.held.length = 0;
    return guest(seed, Object.assign({}, opts, { keep: { w, desk, session, local } }));
  }
  await w.advance(50);
  return { w, el: byId, desk, ops, run, check, settle, reload, shown, went };
}

// Mostly the way in, then anything.
const WAY_IN = ['join', 'channel', 'answer', 'allowed', 'wait', 'roomSays'];
const ANY = ['join', 'join', 'again', 'again', 'now', 'cancel', 'leave', 'mic', 'cam', 'preMic', 'preCam', 'retry', 'share', 'share', 'chatButton', 'close', 'name', 'type', 'send', 'alone', 'screenBar', 'unplug', 'refuse',
  'channel', 'channel', 'allowed', 'allowed', 'allowedChan', 'declined', 'removed', 'busy', 'lost', 'full', 'bye', 'byeChan', 'move', 'nocall', 'answer', 'ice', 'roomSays', 'roomSays', 'muted', 'chatIn',
  'shut', 'reopen', 'reopen', 'offline', 'online', 'online', 'e404', 'e429', 'e503', 'reload', 'drop', 'up', 'hidden', 'release', 'release', 'release', 'releaseAll', 'wait', 'wait', 'long'];

module.exports = { page: guest, walks: 1500, WAY_IN, ANY, options: (seed) => ({ call: seed % 7 === 0, open: seed % 11 !== 0 }) };
