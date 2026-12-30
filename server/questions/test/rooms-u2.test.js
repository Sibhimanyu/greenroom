'use strict';
// Night 2, U2 fixes (plans/rooms/reports/n2-u2.md): the web pages of a Greenroom Rooms room. Everyday pages keep their words.
const test = require('node:test');
const assert = require('node:assert');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const { presenter, element, storage } = require('./page-harness');

const SITE = path.join(__dirname, '../../short-link/site');
const read = (f) => fs.readFileSync(path.join(SITE, f), 'utf8');
const Room = require('../../short-link/site/room/rules');
const P = require('../../short-link/site/present/rules');
const Ask = require('../../short-link/site/ask/rules');
const Signin = require('../../short-link/site/shared/signin');
const wait = (ms) => new Promise((r) => setTimeout(r, ms));
const SCRIPTS = [...read('room/index.html').matchAll(/<script src="\/(room\/[^"]+)"/g)].map((m) => m[1]);
const ROOM_JS = () => SCRIPTS.map(read).join('\n');
const ID = 'a'.repeat(32), OTHER = 'b'.repeat(32);

// ---- 1: camera and microphone as the guest left them, for this tab and this room only

test('kept camera and microphone count for their own room only', () => {
  const kept = Room.keepWant(ID, { audio: false, video: false });
  assert.deepStrictEqual(Room.keptWant(kept, ID, false), { audio: false, video: false });
  assert.deepStrictEqual(Room.keptWant(kept, OTHER, false), { audio: true, video: true });
  assert.deepStrictEqual(Room.keptWant(null, ID, true), { audio: false, video: true });
  assert.deepStrictEqual(Room.keptWant('nonsense', ID, false), { audio: true, video: true });
});

// The room page's three scripts against a pretend document and desk.
function roomPage({ session, hash = '#' + ID, open = true, online = true } = {}) {
  const els = {}, hidden = new Set([...read('room/index.html').matchAll(/<[a-z]+[^>]*\bid="([^"]+)"[^>]*?\shidden(?=[\s>])[^>]*>/g)].map((m) => m[1]));
  const byId = (id) => {
    if (els[id]) return els[id];
    const e = (els[id] = element(id, hidden.has(id)));
    e.lastElementChild = element(id + ' last'); e.options = [element('o0'), element('o1')];
    e.requestSubmit = () => e.fire('submit');
    return e;
  };
  const calls = [], asked = [], net = { online, open, tickets: 0 };
  const store = session || storage();
  const document = Object.assign(element('document'), { body: element('body'), title: '', getElementById: byId, createElement: (t) => element(t), createElementNS: (n, t) => element(t) });
  const location = { hash, reload() { calls.push('RELOAD'); }, assign() {} };
  const fetch = async (url, o) => {
    const at = url.split('/desk')[1].split('?')[0];
    if (!net.online) throw new TypeError('offline');
    calls.push(o.method + ' ' + (at || '/') + (at === '/signal' ? ' ' + JSON.parse(o.body).type + ' ' + o.headers['x-guest-ticket'] : ''));
    if (at === '/probe' && net.slow) await net.slow;
    const body = at === '' ? { open: net.open, call: true, title: 'Priya\u2019s room' } : at === '/probe' ? { ticket: 't' + ++net.tickets } : at === '/signals' ? { open: true, signals: [] } : {};
    return { ok: true, status: 200, json: async () => body };
  };
  const navigator = { userAgent: 'Mozilla/5.0 (Macintosh) Chrome/130 Safari/537.36', get onLine() { return net.online; },
    mediaDevices: { getUserMedia: async (c) => { asked.push(Object.keys(c).join()); const tracks = Object.keys(c).map((kind) => ({ kind, id: kind, enabled: true, stop() {}, getSettings: () => ({}) })); return { getTracks: () => tracks }; }, enumerateDevices: async () => [] } };
  const timers = new Set();
  const window = Object.assign(element('window'), { matchMedia: () => ({ matches: false }) });
  const context = { window, document, location, navigator, fetch, sessionStorage: store, localStorage: storage({ 'gr.name': 'Asha' }),
    MediaStream: class { getVideoTracks() { return []; } }, setTimeout: (f, ms) => { const t = setTimeout(f, ms); timers.add(t); return t; }, clearTimeout,
    requestAnimationFrame: () => 0, cancelAnimationFrame() {}, crypto: require('node:crypto').webcrypto, Option: class {}, console };
  vm.createContext(context);
  vm.runInContext('var self = this;', context);
  for (const file of SCRIPTS) {
    vm.runInContext(read(file), context);
    for (const name of Object.keys(window)) if (name.startsWith('Room')) context[name] = window[name];   // the page's globals
    if (context.RoomRules) window.RoomRules = context.RoomRules;
  }
  return {
    el: byId, calls, asked, net, store, media: window.RoomMedia,
    knocks: () => calls.filter((c) => c === 'POST /knock').length,
    signal: (type) => type,
    close() { timers.forEach(clearTimeout); },
  };
}
const joinAndLeave = async (p) => {
  await wait(20); p.el('join').fire('submit'); await wait(40);
  p.el('cancel').click(); await wait(40);
};

test('Stop waiting keeps the camera off, in place, with no knock', async () => {
  const p = roomPage();
  await wait(20); p.el('preCam').click(); await wait(20);
  await joinAndLeave(p);
  assert.ok(!p.calls.includes('RELOAD'));
  assert.strictEqual(p.media.want.video, false);
  assert.strictEqual(p.el('join').hidden, false);
  assert.strictEqual(p.knocks(), 1);
  p.close();
});

test('Stop waiting while the ticket is still on its way: the form comes back and the ticket is handed back', async () => {
  const p = roomPage();
  let arrive; p.net.slow = new Promise((r) => { arrive = r; });
  await wait(20); p.el('join').fire('submit'); await wait(40);
  assert.ok(p.calls.includes('POST /probe'));
  arrive(); p.el('cancel').click(); await wait(40);   // it arrives as the page asks whether the room is open
  assert.strictEqual(p.el('join').hidden, false);
  assert.ok(p.calls.includes('POST /signal bye t1'));
  p.net.slow = null;
  p.el('join').fire('submit'); await wait(40);
  assert.strictEqual(p.knocks(), 1);
  p.close();
});

test('a reload of this tab keeps the choice; another room does not get it', async () => {
  const session = storage();
  const first = roomPage({ session });
  await wait(20); first.el('preMic').click(); first.el('preCam').click(); await wait(20); first.close();
  const again = roomPage({ session });
  await wait(20);
  assert.deepStrictEqual({ ...again.media.want }, { audio: false, video: false });
  again.close();
  const other = roomPage({ session, hash: '#' + OTHER });
  await wait(20);
  assert.deepStrictEqual({ ...other.media.want }, { audio: true, video: true });
  other.close();
});

// ---- 2: one press asks or joins again

async function ended(opts) {
  const p = roomPage(opts);
  await wait(20); p.el('join').fire('submit'); await wait(40);
  p.el('leave').click(); await wait(20);
  assert.strictEqual(p.el('again').hidden, false);
  p.calls.length = 0;
  return p;
}

test('one press of Join again knocks once, and a quick second press adds nothing', async () => {
  const p = await ended();
  p.el('again').click(); p.el('again').click(); await wait(60);
  assert.strictEqual(p.knocks(), 1);
  assert.ok(!p.calls.includes('RELOAD'));
  assert.strictEqual(p.el('title').textContent, 'Waiting for Priya');
  p.close();
});

test('with no network the page stays and says so, then joins when it is back', async () => {
  const p = await ended();
  p.net.online = false;
  p.el('again').click(); await wait(40);
  assert.ok(!p.calls.includes('RELOAD'));
  assert.match(p.el('status').textContent, /offline/i);
  assert.strictEqual(p.el('again').hidden, false);
  p.net.online = true;
  p.el('again').click(); await wait(60);
  assert.strictEqual(p.knocks(), 1);
  p.close();
});

test('Join again on a room that is shut waits at the form instead of knocking', async () => {
  const p = await ended();
  p.net.open = false;
  p.el('again').click(); await wait(40);
  assert.strictEqual(p.knocks(), 0);
  assert.strictEqual(p.el('join').hidden, false);
  p.close();
});

// ---- 3, 5, 10, 11: the room page's look

test('the questions panel hides the ask page\u2019s header and feedback strip, and only inside the room', () => {
  const inject = /sheet\.replaceSync\("([^"]+)"\)/.exec(ROOM_JS())[1];
  for (const cls of ['gj-bar', 'fbkrow']) {
    assert.ok(inject.includes('.' + cls), cls);
    assert.ok(read('ask/shell.html').includes(cls), cls + ' is on the ask page');
  }
  assert.ok(!/display:\s*none/.test((/\.gj-bar\s*\{[^}]*\}/.exec(read('shared/join.css')) || [''])[0]));
});

test('every control of the room has a hover name', () => {
  const bar = /<div class="bar"[\s\S]*?<\/div>/.exec(read('room/index.html'))[0];
  for (const [button] of bar.matchAll(/<button[^>]*>/g)) assert.match(button, / title="[^"]+"/);
});

test('messages sit under the chips, and the waiting dots never over the words', () => {
  const css = read('room/room.css');
  assert.match(css, /#room:has\(\.chips > :not\(\[hidden\]\)\) \.banner \{[^}]*top:/);
  const short = css.slice(css.indexOf('@media (max-height: 500px)'), css.indexOf('@media (min-width: 1000px)'));
  assert.match(short, /\.dots \{ margin-top: 0; \}/);
});

// ---- 4: stopped, in a room

test('stopped in a room says so and offers Leave; everyday keeps its words', () => {
  const room = P.roomSaid({});
  const v = P.stepView('pshare', { room, stopped: true });
  assert.strictEqual(v.title, 'Your screen is not shared');
  assert.strictEqual(v.button, 'Share again');
  assert.strictEqual(v.leave, 'Leave');
  assert.strictEqual(P.stepView('pshare', { room }).leave, undefined);
  const everyday = P.stepView('pshare', { stopped: true });
  assert.strictEqual(everyday.title, 'Share your screen');
  assert.strictEqual(everyday.leave, undefined);
  assert.strictEqual(P.roomStep('left').button, 'Share my screen');
});

const said = [];
const roomPresenter = (opts) => Object.assign(presenter(Object.assign({ hash: '#483920', share: true }, opts)), { said });

test('Leave says bye to the Mac and returns to the name screen', async () => {
  const p = roomPresenter({ api: (m, at, body) => {
    said.push(body && body.type);
    if (at.startsWith('/api/questions/code/')) return [200, { kind: 'presenter' }];
    if (/\/mode$/.test(at)) return [200, { room: true }];
    if (at === '/api/stage/join') return [200, { knockId: 'k', presenterToken: 't' }];
    if (/\/knock$/.test(at)) return [200, { state: 'allowed' }];
    return [200, {}];
  } });
  await wait(60);
  p.el('roomName').value = 'Maya'; p.el('roomShare').click(); await wait(150);
  assert.ok(p.session.getItem('gr.ptoken'), 'let in');
  p.el('roomStopLeave').click(); await wait(40);
  assert.ok(p.said.includes('bye'));
  assert.strictEqual(p.session.getItem('gr.ptoken'), null);
  assert.strictEqual(p.up(), 'room');
  assert.strictEqual(p.el('roomTitle').textContent, 'You left');
  p.close();
});

// ---- 7: a phone, in a room

test('a phone in a room is given the address, the code and a link; everyday is as before', () => {
  const v = P.stepView('laptop', { room: P.roomSaid({}), code: '483920', site: 'greenroom.test' });
  assert.match(v.line, /greenroom\.test/);
  assert.match(v.line, /483 920/);
  assert.strictEqual(v.button, 'Copy link');
  const everyday = P.stepView('laptop', {});
  assert.deepStrictEqual([everyday.line, everyday.button], [P.NEEDS_LAPTOP.line, '']);
});

// ---- 8: a room's words, only where the page knows it is a room

test('room guests read room and host; everyday reads as before', () => {
  for (const line of [P.ENDED_LINE, P.STALE_LINE, P.byeAction({ reason: 'closed' }).message, P.byeAction({ reason: 'rotated' }).message, P.codeProblem('team', 404, { ended: true }), P.codeProblem('team', 404, {})]) {
    const room = P.said(line, true);
    assert.ok(!/session|Greenroom\.$/i.test(room), room);
    assert.strictEqual(P.said(line, false), line);
  }
  assert.strictEqual(Ask.words(false).thanks, 'Thank you. The speaker can see it.');
  assert.strictEqual(Ask.words(false).ended, Ask.ENDED);
  const room = Ask.words(true);
  for (const line of Object.values(room)) assert.ok(!/session|speaker/i.test(line), line);
});

test('in a room the empty list of your own questions names the host', () => {
  assert.strictEqual(Ask.words(true).mine, 'The host sees your question straight away.');
  assert.strictEqual(Ask.words(false).mine, undefined);   // a session keeps the page's own line
  assert.match(read('ask/page.js'), /!L\.showOrder && words\.mine \|\| L\.empty/);
});

test('the home page\u2019s two lines are untouched', () => {
  const home = read('home/rules.js');
  assert.ok(home.includes('That session has ended. Ask the host for the new code.'));
  assert.ok(home.includes('That code is not valid. Check it in Greenroom.'));
});

// ---- 6: a helper's sign-in

test('a room helper is told what they sign in for; an everyday invite is not', () => {
  const room = Signin.words('/join/#i=' + 'a'.repeat(64) + '&room=1');
  assert.strictEqual(room.title, 'Sign in to help in this room');
  assert.match(room.lede, /address your invite was sent to/);
  assert.strictEqual(Signin.words('/join/#i=' + 'a'.repeat(64)), null);
  assert.strictEqual(Signin.words('/app/sessions/'), null);
  assert.strictEqual(Signin.words('/app/session/?id=1&room=1').title, 'Watch the recording');
});

// ---- 9: "Back on the audience screen" only for a screen that was on

test('in a room, the screen is only "back" if it was on in this share', () => {
  const o = { soLive: true, eff: true, was: false, room: true };
  assert.ok(!P.backDue({ ...o, wasOn: false }));
  assert.ok(P.backDue({ ...o, wasOn: true }));
  assert.ok(P.backDue({ ...o, room: false, wasOn: false }), 'everyday as before');
  assert.ok(!P.backDue({ ...o, soLive: false, wasOn: true }));
});
