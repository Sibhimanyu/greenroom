// The live pages' rules with no page and no network: what a snapshot shows to whom (web/live/live-rules.js), the input to a laptop
// (live-input.js) and the connection to it (live-link.js, over a pretend WebRTC).
'use strict';
const test = require('node:test');
const assert = require('node:assert');
const crypto = require('node:crypto');
const R = require('../web/live/live-rules.js');
const I = require('../web/live/live-input.js');
const K = require('../web/live/live-link.js');

const you = (role, more = {}) => ({ email: role + '@example.com', role, starter: role === 'host', mayTakeOver: false, mayTakeBack: false, ...more });
const lap = (more = {}) => ({ laptop: 'a'.repeat(32), name: 'Lab-01', kind: 'ThinkPad', connected: true, lostAt: 0, tester: 'Tester 1', round: 1,
  rec: { state: 'off', take: 0, since: 0, problem: '' }, control: null, ask: null, talk: null, finishing: '', ...more });
const snap = (role, laptops = [lap()], more = {}) => ({ name: 'Checkout test', lab: 'Northside Lab', you: you(role), host: { email: 'host@example.com', name: 'Meera', away: false },
  crew: [{ email: 'host@example.com', name: 'Meera', role: 'host', here: true }, { email: 'moderator@example.com', name: 'Ravi', role: 'moderator', here: true }], laptops, left: [], ...more });
const them = { email: 'other@example.com', name: 'Arun' };

test('roles: a moderator watches, writes and talks; only the host ends and invites', () => {
  for (const what of ['watch', 'write', 'talk']) for (const role of ['host', 'operator', 'moderator']) assert.ok(R.may(role, what));
  assert.deepStrictEqual(['host', 'operator', 'moderator'].map((r) => R.may(r, 'operate')), [true, true, false]);
  assert.deepStrictEqual(['host', 'operator', 'moderator'].map((r) => R.may(r, 'end')), [true, false, false]);
  assert.deepStrictEqual(['host', 'operator', 'moderator'].map((r) => R.may(r, 'crew')), [true, false, false]);
  assert.strictEqual(R.may('', 'watch'), false);
  assert.strictEqual(R.mayLeave(you('operator')), true);
  assert.strictEqual(R.mayLeave(you('operator', { starter: true })), false);
  assert.strictEqual(R.mayLeave(you('host')), false);
});

test('control: the host takes, an operator asks, a moderator gets no button', () => {
  const held = lap({ control: them });
  assert.strictEqual(R.controlBar(lap(), you('operator')).take, 'Take control');
  assert.strictEqual(R.controlBar(held, you('host')).takeDo, 'take');
  assert.strictEqual(R.controlBar(held, you('operator')).takeDo, 'ask');
  assert.deepStrictEqual(R.controlBar(lap({ control: them, ask: you('operator') }), you('operator')), { operate: true, seg: false, take: 'Asked Arun…', takeDo: '', disabled: true });
  assert.strictEqual(R.controlBar(lap({ control: you('host') }), you('host')).seg, true);
  assert.strictEqual(R.controlBar(held, you('moderator')).operate, false);
  assert.strictEqual(R.controlBar(lap({ finishing: 'freed' }), you('host')).operate, false);
  assert.strictEqual(R.controlTag(held, 'host@example.com'), 'Arun has control');
});

test('record and talk', () => {
  assert.strictEqual(R.recordButton(lap()).words, 'Record');
  assert.strictEqual(R.recordButton(lap({ connected: false })).disabled, true);
  assert.strictEqual(R.recordButton(lap({ rec: { state: 'on', take: 1, since: 5 } })).stop, true);
  assert.strictEqual(R.recordButton(lap({ rec: { state: 'starting' } })).disabled, true);
  assert.strictEqual(R.recordAll([lap()]), null);
  assert.strictEqual(R.recordAll([lap(), lap({ laptop: 'b'.repeat(32) })]).words, 'Record both');
  assert.strictEqual(R.talkButton(lap(), you('moderator'), true).words, 'Hold to talk to Lab-01');
  assert.strictEqual(R.talkButton(lap(), you('moderator'), false).disabled, true);
  assert.deepStrictEqual(R.talkButton(lap({ talk: them }), you('host'), true), { words: 'Arun is talking', disabled: true });
});

test('only what is wrong is said on the picture, with Ask where the laptop takes it (CR44)', () => {
  const fine = { screen: 'ok', browser: 'ok', camera: 'ok', mic: 'ok' };
  assert.deepStrictEqual(R.wrong(lap(), fine, 'https://shop.example.com'), []);
  assert.deepStrictEqual(R.wrong(lap(), {}, ''), []);
  assert.deepStrictEqual(R.wrong(lap(), { ...fine, camera: 'denied', browser: 'missing' }, '').map((w) => [w.text, w.ask]), [['Camera is not allowed', 'camera']]);
  assert.deepStrictEqual(R.wrong(lap(), { ...fine, camera: 'missing', mic: false, browser: 'missing' }, 'https://shop.example.com').map((w) => [w.text, w.ask]),
    [['Test website is not open', ''], ['No camera found', ''], ['Microphone is not ready', '']]);
  assert.deepStrictEqual(R.wrong(lap({ missing: ['accessibility', 'input'], askable: ['input'] }), fine, '').map((w) => [w.text, w.ask]), [['Accessibility is not allowed', ''], ['Input Monitoring is not allowed', 'input']]);
});

test('a laptop in the narrow column: ready, recording, lost', () => {
  assert.deepStrictEqual(R.tile(lap(), 0), { dot: 'g', since: 0, word: '', said: 'Not recording' });
  assert.deepStrictEqual(R.tile(lap({ rec: { state: 'on', since: 5 } }), 10), { dot: 'r', since: 5, word: '', said: 'Recording' });
  assert.strictEqual(R.tile(lap({ connected: false }), 0).word, 'Not heard');
  assert.strictEqual(R.tile(lap({ rec: { state: 'starting', asked: 0 } }), 30000).word, 'No answer');
});

test('Point: at most 30 moves a second, the newest kept, and it goes when hidden (CR45)', () => {
  const I = require('../web/live/live-input.js'), sent = [];
  let t = 1000, due = null;
  const p = I.pointer((m, channel) => sent.push([m.type, m.x, channel]), { now: () => t, later: (fn, ms) => { due = { fn, at: t + ms }; return 1; }, cancel: () => { due = null; } });
  p.hide();
  assert.deepStrictEqual(sent, [], 'nothing to take away');
  p.move({ x: 0.1, y: 0.1 });
  t += 10; p.move({ x: 0.2, y: 0.1 });
  t += 10; p.move({ x: 0.3, y: 0.1 });
  assert.strictEqual(sent.length, 1);
  t = due.at; due.fn(); due = null;
  assert.deepStrictEqual(sent, [['pointer.move', 0.1, 'pointer'], ['pointer.move', 0.3, 'pointer']]);
  t += 5; p.move({ x: 0.4, y: 0.1 });
  p.click({ x: 0.5, y: 0.5 });
  assert.strictEqual(due, null, 'an older move does not follow a click');
  p.hide();
  assert.deepStrictEqual(sent.slice(2).map((x) => x[0]), ['pointer.click', 'pointer.hide']);
});

test('a drag’s moves go on the ordered channel with the pointer channel’s numbers, before the release (CR45)', () => {
  const I = require('../web/live/live-input.js'), sent = [];
  const h = I.holder((m, channel, count) => sent.push([m.type, m.action || '', channel, count || channel]));
  h.move({ x: 0.1, y: 0.1 });
  h.button('left', true, { x: 0.1, y: 0.1 }, []);
  h.move({ x: 0.5, y: 0.5 });
  h.button('left', false, { x: 0.5, y: 0.5 }, []);
  h.move({ x: 0.6, y: 0.6 });
  assert.deepStrictEqual(sent, [
    ['control.move', '', 'pointer', 'pointer'], ['control.click', 'down', 'keys', 'keys'], ['control.move', '', 'keys', 'pointer'],
    ['control.click', 'up', 'keys', 'keys'], ['control.move', '', 'pointer', 'pointer']]);
});

test('one notice over the picture, the most pressing first', () => {
  const mine = lap({ control: you('host'), ask: them });
  assert.strictEqual(R.banner(snap('host', [mine]), mine).kind, 'ask');
  assert.strictEqual(R.banner(snap('host', [mine], { knocks: [{ email: 'd@example.com', name: 'Divya' }] }), mine).kind, 'knock');
  const lost = snap('operator', [lap()], { you: you('operator', { mayTakeOver: true }) });
  assert.strictEqual(R.banner(lost, lost.laptops[0]).title, 'Meera lost the connection');
  const bad = lap({ rec: { state: 'off', take: 1, since: 0, problem: 'disk' } });
  const b = R.banner(snap('host', [bad]), bad);
  assert.match(b.title, /disk is nearly full/);
  assert.strictEqual(R.banner(snap('host', [bad]), bad, new Set([b.key])), null);
  assert.strictEqual(R.banner(snap('operator', [mine]), mine), null, 'someone else’s request is not mine to answer');
});

test('words for next tester, ending and messages', () => {
  const two = [lap({ rec: { state: 'on', take: 1, since: 1000 }, tester: 'Tester 3' }), lap({ laptop: 'b'.repeat(32), name: 'Lab-02', tester: 'Tester 2', rec: { state: 'on', since: 1 } })];
  assert.strictEqual(R.nextLabel(two), 'Tester 4');
  assert.match(R.nextWords(two[0], two, 61000)[0], /Tester 3's recording is closed and saved. It was 1:00/);
  assert.match(R.endWords(snap('host', two))[0], /Both recordings are stopped and saved: Tester 3 on Lab-01 and Tester 2 on Lab-02/);
  assert.strictEqual(R.clock(3725), '1:02:05');
  assert.strictEqual(R.meta({ kind: 'note', t: 760, laptopName: 'Lab-01', tester: 'Tester 3', name: 'Ravi', at: 0 }).lead, '12:40');
  assert.deepStrictEqual(R.merge([{ n: 3 }], [{ n: 5 }, { n: 3 }, { n: 4 }]).map((m) => m.n), [3, 4, 5]);
});

test('the start page says what is missing', () => {
  assert.match(R.startProblem({ laptops: [], name: 'x', website: '' }), /laptop/);
  assert.match(R.startProblem({ laptops: ['a'], name: ' ', website: '' }), /name/);
  assert.match(R.startProblem({ laptops: ['a'], name: 'x', website: 'javascript:alert(1)' }), /http/);
  assert.match(R.startProblem({ laptops: ['a'], name: 'x', website: 'https://u:p@shop.example.com' }), /http/);
  assert.strictEqual(R.startProblem({ laptops: ['a'], name: 'x', website: 'https://shop.example.com' }), '');
  assert.strictEqual(R.startError({ code: 'old_agent', laptops: ['a'] }, [{ laptop: 'a', name: 'Lab-01' }]), 'Lab-01 needs a newer agent for live sessions. An admin can update it under Laptops.');
  const both = [{ laptop: 'a', name: 'Lab-01' }, { laptop: 'b', name: 'Lab-02' }];
  assert.strictEqual(R.startError({ code: 'asleep', laptops: ['a', 'b'] }, both), 'Lab-01 and Lab-02 are asleep. Open their lids or press a key on each.');
  assert.strictEqual(R.startError({ code: 'offline', laptops: ['a', 'b'] }, both), 'Lab-01 and Lab-02 have not been heard. Check that they are awake and have internet.');
});

test('polling: as often as the server says, 15 s when hidden, slower after errors', () => {
  assert.strictEqual(R.pollDelay({ every: 3000 }), 3000);
  assert.ok(R.pollDelay({ every: 3000, hidden: true }) <= 20000);
  assert.strictEqual(R.pollDelay({ every: 3000, signalling: true }), 500);
  assert.deepStrictEqual([1, 2, 3, 9].map((failures) => R.pollDelay({ failures, every: 1000 })), [1000, 2000, 4000, 15000]);
});

test('polling: one request at a time, and a press asks again straight after', async () => {
  const waits = [], answers = [];
  let running = 0, most = 0, finish = null;
  const p = R.poller({
    request: () => new Promise((done) => { running++; most = Math.max(most, running); finish = (a) => { running--; done(a); }; }),
    onAnswer: (a) => answers.push(a.status), wait: (ms, fn) => { waits.push({ ms, fn }); return () => {}; }, hidden: () => false, signalling: () => false,
  });
  const turn = () => new Promise((r) => setImmediate(r));
  p.start(1000);
  p.now(); p.now(); p.now();
  finish({ status: 200, body: { every: 3000 } }); await turn();
  finish({ status: 0, body: {} }); await turn();
  assert.strictEqual(most, 1);
  assert.deepStrictEqual(answers, [200, 0]);
  assert.strictEqual(p.failing(), 1);
  assert.strictEqual(waits.at(-1).ms, 1000);
  p.stop();
});

test('use is sent about every 30 s, only while it is really used', () => {
  assert.strictEqual(R.useDue(100000, 0, 0), false);
  assert.strictEqual(R.useDue(100000, 99000, 60000), true);
  assert.strictEqual(R.useDue(100000, 99000, 80000), false);
  assert.strictEqual(R.useDue(100000, 40000, 0), false);
});

// ---- input
test('keys by their place, the names of PROTOCOL.md', () => {
  assert.deepStrictEqual(['KeyA', 'Digit7', 'Enter', 'NumpadEnter', 'ArrowUp', 'F12', 'Backquote', 'Space'].map(I.keyName), ['a', '7', 'Return', 'Return', 'ArrowUp', 'F12', '`', 'Space']);
  assert.deepStrictEqual(['ShiftLeft', 'MetaLeft', 'F13', 'toString', ''].map(I.keyName), ['', '', '', '', '']);
  assert.deepStrictEqual(I.modifiers({ shiftKey: true, metaKey: true }), ['shift', 'command']);
});

test('the pointer is measured on the picture, not on the box around it', () => {
  const box = { left: 0, top: 0, width: 200, height: 200 };
  assert.deepStrictEqual(I.point(100, 100, box, 1600, 1000), { x: 0.5, y: 0.5 });
  assert.strictEqual(I.point(100, 10, box, 1600, 1000), null);
  assert.deepStrictEqual(I.point(100, -50, box, 1600, 1000, true), { x: 0.5, y: 0 });
  assert.deepStrictEqual(I.wheel({ x: 0, y: 0 }, 0, 100, 0), { dx: 0, dy: 2, left: { x: 0, y: 0.5 } });
});

test('everything held is let go, and each message is stamped', () => {
  const sent = [];
  const h = I.holder((m, channel) => sent.push([m, channel]));
  h.key('a', true, ['shift']);
  h.button('left', true, { x: 0.1, y: 0.2 });
  h.move({ x: 0.3, y: 0.4 });
  h.beat();
  assert.deepStrictEqual(sent.at(-1)[0], { type: 'control.hold', keys: ['a'], buttons: ['left'] });
  assert.strictEqual(sent.find((x) => x[0].type === 'control.move')[1], 'keys', 'a drag: on the ordered channel');
  sent.length = 0;
  h.releaseAll();
  assert.deepStrictEqual(sent.map((x) => x[0].type), ['control.key', 'control.click', 'control.release_all']);
  assert.deepStrictEqual([sent[1][0].x, sent[1][0].action, sent[0][0].down], [0.3, 'up', false]);
  assert.strictEqual(h.held(), false);
  sent.length = 0;
  h.releaseAll(); h.beat();
  assert.strictEqual(h.key('b', false), false, 'a key that was never down is not let go');
  assert.strictEqual(sent.length, 0);
  let t = 1000.4;
  const stamp = I.stamper(() => t);
  assert.deepStrictEqual(stamp({ type: 'a' }), { type: 'a', n: 1, at: 1000 });
  t = 1005;
  assert.deepStrictEqual(stamp({ type: 'b' }), { type: 'b', n: 2, at: 1005 });
});

test('the ways out of control, and the pen', () => {
  assert.strictEqual(I.isExitChord({ ctrlKey: true, altKey: true, key: 'Alt' }), true);
  assert.strictEqual(I.isExitChord({ ctrlKey: true, altKey: true, key: 'a' }), false);
  const sent = [];
  let n = 0;
  const pen = I.marks((m) => sent.push(m), () => 'id' + ++n);
  pen.add({ x: 1, y: 1 }); pen.end(); pen.undo();
  assert.strictEqual(sent.length, 0);
  pen.begin({ x: 0, y: 0 }, 'pen', '#FF4A4F'); pen.add({ x: 0.5, y: 0.5 }); pen.end(); pen.clear();
  assert.deepStrictEqual(sent.map((m) => m.type), ['mark.begin', 'mark.points', 'mark.end', 'mark.clear']);
  // Undo takes back the last of this page's strokes, one at a time; a stroke still being drawn is ended first.
  sent.length = 0;
  pen.begin({ x: 0, y: 0 }, 'arrow', '#33D166'); pen.end(); pen.begin({ x: 0, y: 0 }, 'eraser', '#33D166');
  pen.undo(); pen.undo(); pen.undo();
  assert.deepStrictEqual(sent.map((m) => [m.type, m.id, m.tool]).filter((m) => m[0] !== 'mark.points'), [['mark.begin', 'id2', 'arrow'], ['mark.end', 'id2', undefined], ['mark.begin', 'id3', 'eraser'], ['mark.end', 'id3', undefined], ['mark.erase', 'id3', undefined], ['mark.erase', 'id2', undefined]]);
  assert.strictEqual(pen.strokes().length, 0);
});

test('the draw bar is the Mac’s: its tools in order and its six inks', () => {
  const swift = (f) => require('node:fs').readFileSync(require('node:path').join(__dirname, '../../../Lab', f), 'utf8');
  assert.ok(swift('App/LabDrawRules.swift').includes('[' + I.TOOLS.map((t) => '.' + t.tool).join(', ') + ']'));
  assert.ok(swift('App/LabDrawRules.swift').includes(JSON.stringify(I.COLORS.map((c) => c.name)).replace(/,/g, ', ')));
  const inks = [...swift('Shared/Recording/ScreenAnnotation.swift').matchAll(/NSColor\(red: ([\d.]+), green: ([\d.]+), blue: ([\d.]+), alpha: 1\)/g)].slice(0, 4);
  const hex = (m) => '#' + [1, 2, 3].map((i) => Math.round(m[i] * 255).toString(16).padStart(2, '0')).join('').toUpperCase();
  assert.deepStrictEqual(inks.map(hex), I.COLORS.slice(0, 4).map((c) => c.hex));
});

test('the page’s picture of the strokes: an eraser cuts a line, takes a whole arrow, and only what came before', () => {
  const across = [{ x: 0.1, y: 0.5 }, { x: 0.9, y: 0.5 }];
  const stroke = (tool, points) => ({ tool, color: '#FF4A4F', points });
  const rub = stroke('eraser', [{ x: 0.5, y: 0.5 }]);
  const of = (...strokes) => I.picture(strokes, 1440, 900);
  assert.deepStrictEqual(of(stroke('pen', across)).map((m) => [m.tool, m.width, m.points.length]), [['pen', 4, 2]]);
  const cut = of(stroke('pen', across), rub);
  assert.strictEqual(cut.length, 2);
  assert.ok(cut[0].points.at(-1).x < 720 - 14 && cut[1].points[0].x > 720 + 14);
  assert.deepStrictEqual(of(stroke('arrow', across), rub), []);
  assert.strictEqual(of(rub, stroke('arrow', across)).length, 1);
  assert.strictEqual(of(stroke('highlighter', across), stroke('eraser', [{ x: 0.5, y: 0.1 }])).length, 1);
});

// ---- the connection
const SDP = 'v=0\r\na=fingerprint:sha-256 ' + Array(32).fill('AB').join(':') + '\r\n';

test('the certificate’s fingerprint, the buffer and the retries', () => {
  assert.strictEqual(K.fingerprint(SDP), 'ab'.repeat(32));
  let b = { target: 0, quiet: 0 };
  for (let i = 0; i < 6; i++) b = K.nextBuffer(b, { lost: 3, freezes: 0 });
  assert.strictEqual(b.target, 200);
  for (let i = 0; i < 40; i++) b = K.nextBuffer(b, { lost: 0, freezes: 0 });
  assert.strictEqual(b.target, 0);
  assert.deepStrictEqual([1, 2, 5, 50].map(K.backoff), [1000, 2000, 15000, 15000]);
  assert.match(K.newId(crypto.webcrypto), /^[0-9a-f]{32}$/);
  assert.strictEqual(K.words({ trouble: 'unreachable' }, 'Lab-01').title, "This browser and the laptop can't reach each other on this network");
});

test('the laptop’s signature: DER from its own key, over the whole answer', async () => {
  const { publicKey, privateKey } = crypto.generateKeyPairSync('ec', { namedCurve: 'prime256v1' });
  const key = publicKey.export({ format: 'der', type: 'spki' }).toString('base64');
  for (let i = 0; i < 20; i++) {
    const text = K.answerText('s', 'l', 'c' + i, SDP);
    const sig = crypto.sign('sha256', Buffer.from(text), privateKey).toString('base64');
    assert.strictEqual(await K.verifyAnswer(crypto.webcrypto.subtle, key, sig, text), true);
    assert.strictEqual(await K.verifyAnswer(crypto.webcrypto.subtle, key, sig, text + ' '), false);
  }
  assert.strictEqual(await K.verifyAnswer(crypto.webcrypto.subtle, key, 'bm90IGEgc2lnbmF0dXJl', 'x'), false);
});

// A browser's RTCPeerConnection as far as the link needs it, and timers run by hand.
function pretend(o = {}) {
  const made = [], timers = [], signals = [], changes = [];
  class PC {
    constructor(config) { made.push(this); this.config = config; this.channels = {}; this.connectionState = 'new'; this.iceGatheringState = 'complete'; }
    addTransceiver(kind, more) { const t = { kind, ...more, sender: { replaceTrack: async (t) => { this.track = t; } }, receiver: {} }; (this.lines ||= []).push(t); return t; }
    createDataChannel(label, options) { return (this.channels[label] = { label, options, readyState: 'connecting', bufferedAmount: 0, sent: [], send(x) { this.sent.push(JSON.parse(x)); } }); }
    async createOffer() { return { type: 'offer', sdp: SDP }; }
    async setLocalDescription(d) { this.localDescription = d; }
    async setRemoteDescription(d) { this.remote = d; }
    async getStats() { return new Map(Object.entries(this.stats || {})); }
    close() { this.closed = true; }
    up() { this.connectionState = 'connected'; for (const c of Object.values(this.channels)) { c.readyState = 'open'; c.onopen(); } this.onconnectionstatechange(); }
    say(m) { this.channels.keys.onmessage({ data: JSON.stringify(m) }); }
  }
  let permits = 0, now = 0;
  const link = K.connect({
    session: 's'.repeat(32), laptop: 'a'.repeat(32), certificate: {}, open: true, RTCPeerConnection: PC, capabilities: () => [], MediaStream: class {}, crypto: crypto.webcrypto,
    subtle: crypto.webcrypto.subtle, now: () => now, later: (fn, ms) => { const t = { fn, ms }; timers.push(t); return t; }, cancel: (t) => { const i = timers.indexOf(t); if (i >= 0) timers.splice(i, 1); },
    permit: async (fp) => { permits++; return o.permit ? o.permit(permits) : { permit: 'p' + permits + ':' + fp.slice(0, 4) }; },
    signal: async (kind, conn, data) => { signals.push({ kind, conn, data: JSON.parse(data) }); return { status: 200, body: {} }; },
    stamp: () => I.stamper(() => now), onChange: (k) => changes.push(k.state), onMessage: () => {}, key: o.key,
  });
  const settle = async () => { for (let i = 0; i < 6; i++) await new Promise((r) => setImmediate(r)); };
  // Runs the timer of that length, once.
  const fire = async (ms) => { const i = timers.findIndex((t) => t.ms === ms); assert.ok(i >= 0, 'no timer of ' + ms); const [t] = timers.splice(i, 1); t.fn(); await settle(); };
  return { link, made, timers, signals, changes, settle, fire, set now(v) { now = v; } };
}
const answer = (link, data) => link.signal({ conn: link.conn, kind: 'answer', data: JSON.stringify(data) });

test('a connection: offer with a permit, two channels, renewed every minute, and a new conn after a loss', async () => {
  const p = pretend();
  await p.settle();
  const pc = p.made[0];
  assert.strictEqual(pc.config.bundlePolicy, 'max-bundle', 'else the offer outgrows the server’s limit on a machine with several networks');
  assert.deepStrictEqual(pc.channels.pointer.options, { ordered: false, maxRetransmits: 0 });
  assert.deepStrictEqual(pc.channels.keys.options, { ordered: true });
  assert.strictEqual(p.signals[0].kind, 'offer');
  assert.deepStrictEqual([p.signals[0].data.v, p.signals[0].data.permit], [1, 'p1:abab']);
  await answer(p.link, { v: 1, sdp: SDP });
  pc.up();
  assert.strictEqual(p.link.state, 'on');
  // The sound only once it is listened to (CR45).
  assert.deepStrictEqual(pc.channels.keys.sent[0], { type: 'streams', screen: true, camera: true, sound: false, max: 1920, n: 1, at: 0 });
  p.link.setListen(true);
  assert.strictEqual(pc.channels.keys.sent.at(-1).sound, true);
  p.link.setOpen(false);
  assert.strictEqual(pc.channels.keys.sent.at(-1).max, 640);
  await p.fire(K.RENEW_EVERY);
  assert.strictEqual(pc.channels.keys.sent.at(-1).type, 'permit');
  pc.say({ type: 'ready', caps: ['draw', 7] });
  assert.deepStrictEqual(p.link.caps, ['draw']);
  const first = p.link.conn;
  pc.connectionState = 'failed'; pc.onconnectionstatechange();
  assert.strictEqual(p.link.state, 'waiting');
  assert.strictEqual(p.link.trouble, 'lost');
  assert.strictEqual(pc.closed, true);
  await p.fire(1000);
  assert.notStrictEqual(p.link.conn, first);
  assert.strictEqual(p.signals.length, 2);
  p.link.close();
});

test('a connection that cannot be: no answer, no route, a refusal, and a permit the server will not renew', async () => {
  let p = pretend();
  await p.settle();
  await p.fire(K.NO_ANSWER);
  assert.strictEqual(p.link.trouble, 'noanswer');
  p.link.close();

  p = pretend();
  await p.settle();
  await answer(p.link, { v: 1, sdp: SDP });
  await p.fire(K.NO_ROUTE);
  assert.strictEqual(p.link.trouble, 'unreachable');
  p.link.close();

  p = pretend();
  await p.settle();
  await answer(p.link, { v: 1, refused: 'permit' });
  assert.strictEqual(p.link.trouble, 'refused');
  p.link.close();

  p = pretend({ permit: (n) => (n === 1 ? { permit: 'p' } : { status: 404, error: 'not found' }) });
  await p.settle();
  await answer(p.link, { v: 1, sdp: SDP });
  p.made[0].up();
  await p.fire(K.RENEW_EVERY);
  assert.strictEqual(p.link.trouble, 'refused');
  p.link.close();
});

test('with the laptop’s key known, an answer it did not sign is refused', async () => {
  const { publicKey, privateKey } = crypto.generateKeyPairSync('ec', { namedCurve: 'prime256v1' });
  const key = publicKey.export({ format: 'der', type: 'spki' }).toString('base64');
  let p = pretend({ key });
  await p.settle();
  await answer(p.link, { v: 1, sdp: SDP });
  await p.settle();
  assert.strictEqual(p.link.trouble, 'refused');
  assert.strictEqual(p.made[0].remote, undefined);
  p.link.close();

  p = pretend({ key });
  await p.settle();
  const sig = crypto.sign('sha256', Buffer.from(K.answerText('s'.repeat(32), 'a'.repeat(32), p.link.conn, SDP)), privateKey).toString('base64');
  await answer(p.link, { v: 1, sdp: SDP, sig });
  await p.settle();
  assert.strictEqual(p.link.verified, true);
  assert.ok(p.made[0].remote);
  p.link.close();
});

test('a recording on its way to WorkDrive: what is said, and who gets the link or the button', () => {
  const take = (upload) => ({ owner: { email: 'host@example.com', name: 'Meera' }, upload });
  assert.strictEqual(R.upload({ ...take(), laptopName: 'Lab-01' }, 'host@example.com').words, 'Getting ready on Lab-01. The upload starts by itself.');
  assert.strictEqual(R.upload(take({ state: 'uploading', percent: 40 }), 'host@example.com').words, 'Uploading 40%');
  assert.strictEqual(R.upload(take({ state: 'done', recording: '12' }), 'host@example.com').link, '/session/?id=12');
  assert.deepStrictEqual(R.upload(take({ state: 'done' }), 'other@example.com'), { words: 'Uploaded to Meera’s WorkDrive' });
  assert.strictEqual(R.upload(take({ state: 'problem', why: 'permission' }), 'host@example.com').allow, true);
  assert.match(R.upload(take({ state: 'problem', why: 'workdrive' }), 'other@example.com').words, /Meera must connect WorkDrive again/);
});

test('the sound keeps a small buffer of its own, more while packets are lost (CR50)', async () => {
  const p = pretend();
  await p.settle();
  const pc = p.made[0];
  await answer(p.link, { sdp: 'v=0' });
  pc.up();
  const [screen, camera, voice] = pc.lines.map((t) => t.receiver);
  assert.deepStrictEqual([screen.jitterBufferTarget, camera.jitterBufferTarget, voice.jitterBufferTarget], [0, 0, 60]);
  const heard = (lost, count, delay) => { pc.stats = { a: { type: 'inbound-rtp', kind: 'audio', packetsLost: lost, jitterBufferEmittedCount: count, jitterBufferDelay: delay }, p: { type: 'candidate-pair', nominated: true, currentRoundTripTime: 0.012 } }; };
  heard(0, 1000, 60);
  await p.fire(K.STATS_EVERY);
  assert.deepStrictEqual(p.link.delay, { buffer: 60, trip: 12 });
  heard(3, 2000, 160);
  await p.fire(K.STATS_EVERY);
  assert.deepStrictEqual([p.link.delay.buffer, voice.jitterBufferTarget], [100, 120], 'since the last look, not since the start');
  for (let i = 0; i < 10; i++) await p.fire(K.STATS_EVERY);
  assert.strictEqual(voice.jitterBufferTarget, 60);
});

test('the microphone is asked for once, kept a short while after a talk, then let go (CR50)', async () => {
  const timers = [], made = [];
  const mic = K.mic(async () => { const t = { readyState: 'live', stopped: false, stop() { this.stopped = true; this.readyState = 'ended'; } }; made.push(t); return t; },
    { later: (fn, ms) => { const t = { fn, ms }; timers.push(t); return t; }, cancel: (t) => { timers.splice(timers.indexOf(t), 1); } });
  const first = await mic.take();
  mic.rest();
  assert.strictEqual(timers[0].ms, K.MIC_KEEP);
  assert.strictEqual(await mic.take(), first, 'the next press is quick');
  assert.strictEqual(timers.length, 0);
  mic.rest();
  timers.shift().fn();
  assert.strictEqual(first.stopped, true, 'its light does not stay on');
  assert.notStrictEqual(await mic.take(), first);
  mic.drop();
  const late = mic.take();
  mic.drop();
  assert.strictEqual(await late, null);
  assert.strictEqual(made.at(-1).stopped, true, 'one that arrives after it was dropped is stopped');
});

test('a web address: https:// added, other schemes, user names and passwords refused, the same on the page and the server', () => {
  const F = require('../appsail/live-fold.js');
  for (const [typed, sent] of [['shop.example.com', 'https://shop.example.com'], [' example.com/a?b=1 ', 'https://example.com/a?b=1'], ['localhost:3000', 'https://localhost:3000'],
    ['HTTP://example.com', 'http://example.com'], ['example.com/?next=https://x.org', 'https://example.com/?next=https://x.org'], ['example.com/a://b#c://d', 'https://example.com/a://b#c://d'], ['https://example.com/x', 'https://example.com/x'], ['', '']]) {
    assert.strictEqual(R.address(typed), sent, typed);
    assert.strictEqual(F.website(typed), sent && new URL(sent).href, typed);
  }
  for (const typed of ['ftp://example.com', 'javascript:alert(1)', 'mailto:lin@example.com', 'file:/etc/hosts', 'https://u:p@example.com', 'u:p@example.com', 'lin@example.com',
    'https:example.com', 'https:///x', '//example.com', '/path', 'two words.com', 'https://', 'https:\\\\example.com']) {
    assert.strictEqual(R.address(typed), null, typed);
    assert.strictEqual(F.website(typed), null, typed);
  }
  assert.strictEqual(R.address('example.com/' + 'a'.repeat(500), 500), null);
  assert.strictEqual(F.website('example.com/' + 'a'.repeat(500)), null);
});

test('Send keys and Type text, as the Mac presses them', () => {
  assert.deepStrictEqual(R.keys(false)[0], { title: 'App switcher', symbols: '\u2318Tab', key: 'Tab', modifiers: ['command'] });
  assert.strictEqual(R.keys(true).map((k) => k.title).join(), 'Switch windows,Start menu,Task Manager,Close window');
  assert.deepStrictEqual(R.typed('Hi !\r\n'), { why: '', strokes: [
    { key: 'h', modifiers: ['shift'] }, { key: 'i', modifiers: [] }, { key: 'Space', modifiers: [] }, { key: '1', modifiers: ['shift'] }, { key: 'Return', modifiers: [] }] });
  assert.strictEqual(R.typed('').why, 'Type something first.');
  assert.strictEqual(R.typed('caf\u00e9').why, 'These cannot be typed as keys: \u00e9');
  assert.strictEqual(R.typed('a'.repeat(2001)).why, 'Use 2000 characters or fewer.');
});
