// The one set of examples (Lab/Agent/protocol-examples/): what the page sends and takes, and the permits the server signs, look as they show.
'use strict';
const test = require('node:test');
const assert = require('node:assert');
const crypto = require('node:crypto');
const fs = require('node:fs');
const path = require('node:path');
const I = require('../web/live/live-input.js');
const K = require('../web/live/live-link.js');
const H = require('../web/live/live-heat.js');
const { studio, here, opened, must } = require('./helpers-live');

const file = (name) => JSON.parse(fs.readFileSync(path.join(__dirname, '../../../Lab/Agent/protocol-examples', name), 'utf8'));
const out = file('page-to-laptop.json');
const back = file('laptop-to-page.json');
const signalling = file('signalling.json');
const mac = file('mac-session.json');

// The same fields, each of the same sort. `n` and `at` are the sender's own counting.
const shape = (v) => Array.isArray(v) ? (v.length ? [shape(v[0])] : []) : v && typeof v === 'object'
  ? Object.fromEntries(Object.keys(v).filter((k) => k !== 'n' && k !== 'at').sort().map((k) => [k, shape(v[k])])) : typeof v;
const like = (sent, name) => {
  const example = out.good.find((g) => g.name === name);
  assert.ok(example, 'no example ' + name);
  assert.deepStrictEqual(shape(sent), shape(example.message), name);
  assert.strictEqual(sent.type, example.message.type);
};
const named = (m) => m.type === 'control.click' ? 'control.click ' + m.action : m.type === 'control.key' ? 'control.key ' + (m.down ? 'down' : 'up') : m.type;

test('the page’s input, pointer and pen say what the examples show', () => {
  const sent = [];
  const send = (m) => sent.push(m);
  const h = I.holder(send);
  h.key('a', true, ['shift']);
  h.button('left', true, { x: 0.1, y: 0.2 }, ['shift']);
  h.move({ x: 0.3, y: 0.4 });
  h.scroll({ x: 0.5, y: 0.5 }, 0, -3);
  h.beat();
  h.releaseAll();
  const p = I.pointer(send, { now: () => 1000, later: () => 1, cancel: () => {} });
  p.move({ x: 0.5, y: 0.5 }); p.click({ x: 0.5, y: 0.5 }); p.hide();
  const pen = I.marks(send, () => '0'.repeat(32));
  pen.begin({ x: 0.1, y: 0.2 }, 'pen', '#FF4A4F'); pen.add({ x: 0.2, y: 0.2 }); pen.end(); pen.undo(); pen.clear();
  // What is held or listed may be empty in an example and not here.
  for (const m of sent) {
    if (m.type === 'control.hold') { assert.deepStrictEqual(Object.keys(m).sort(), ['buttons', 'keys', 'type']); continue; }
    const example = out.good.find((g) => g.name === named(m));
    assert.ok(example, 'no example for ' + named(m));
    like({ ...m, ...(m.modifiers && !m.modifiers.length ? { modifiers: example.message.modifiers } : {}) }, named(m));
  }
  const kinds = new Set(sent.map(named));
  for (const kind of ['control.key down', 'control.key up', 'control.click down', 'control.click up', 'control.move', 'control.scroll', 'control.release_all', 'pointer.move', 'pointer.click', 'pointer.hide',
    'mark.begin', 'mark.points', 'mark.end', 'mark.erase', 'mark.clear']) assert.ok(kinds.has(kind), 'not sent: ' + kind);
  const stamped = I.stamper(() => 5)({ type: 'control.release_all' });
  assert.deepStrictEqual(Object.keys(stamped).sort(), Object.keys(out.good.find((g) => g.name === 'control.release_all').message).sort());
});

// A browser's RTCPeerConnection as far as the link needs it.
const SDP = 'v=0\r\na=fingerprint:sha-256 ' + Array(32).fill('AB').join(':') + '\r\n';
async function connected() {
  const got = [], signals = [], timers = [];
  let pc;
  class PC {
    constructor() { pc = this; this.channels = {}; this.connectionState = 'new'; this.iceGatheringState = 'complete'; }
    addTransceiver() { return { sender: { replaceTrack: async () => {} }, receiver: {} }; }
    createDataChannel(label) { return (this.channels[label] = { readyState: 'connecting', bufferedAmount: 0, sent: [], send(x) { this.sent.push(JSON.parse(x)); } }); }
    async createOffer() { return { type: 'offer', sdp: SDP }; }
    async setLocalDescription(d) { this.localDescription = d; }
    async setRemoteDescription() {}
    async getStats() { return new Map(); }
    close() {}
  }
  const link = K.connect({
    session: 's'.repeat(32), laptop: 'a'.repeat(32), certificate: {}, open: true, RTCPeerConnection: PC, capabilities: () => [], MediaStream: class {}, crypto: crypto.webcrypto,
    later: (fn, ms) => { const t = { fn, ms }; timers.push(t); return t; }, cancel: () => {}, permit: async () => ({ permit: '<payload>.<signature>' }),
    signal: async (kind, conn, data) => { signals.push({ kind, data: JSON.parse(data) }); return { status: 200, body: {} }; },
    stamp: () => I.stamper(() => 0), onChange: () => {}, onMessage: (m) => got.push(m),
  });
  const settle = async () => { for (let i = 0; i < 6; i++) await new Promise((r) => setImmediate(r)); };
  await settle();
  const up = () => { pc.connectionState = 'connected'; for (const c of Object.values(pc.channels)) { c.readyState = 'open'; c.onopen(); } pc.onconnectionstatechange(); };
  const raw = (data) => pc.channels.keys.onmessage({ data });
  return { link, got, signals, timers, settle, up, raw, keys: () => pc.channels.keys.sent };
}

test('the link’s offer, answer and own messages', async () => {
  const p = await connected();
  assert.strictEqual(p.signals[0].kind, 'offer');
  assert.deepStrictEqual(shape(p.signals[0].data), shape(signalling.offer.good[0]));
  await p.link.signal({ conn: p.link.conn, kind: 'answer', data: JSON.stringify(signalling.answer) });
  p.up();
  p.link.talk(true); p.link.talk(false);
  p.link.setOpen(false); p.link.setOpen(true);
  for (const t of p.timers.filter((t) => t.ms === K.RENEW_EVERY)) t.fn();
  await p.settle();
  for (const m of p.keys()) like(m, m.type);
  for (const kind of ['streams', 'talk.on', 'talk.off', 'keyframe', 'permit']) assert.ok(p.keys().some((m) => m.type === kind), 'not sent: ' + kind);
});

test('the link takes every good message of a laptop and no bad one stops it', async () => {
  const p = await connected();
  p.up();
  for (const bad of back.bad) p.raw(bad.text);
  assert.strictEqual(p.link.state, 'on');
  assert.deepStrictEqual(p.got.map((m) => m.type), ['laptop.sings'], 'a type it does not know is handed on, and nothing there takes it');
  p.got.length = 0;
  for (const m of back.good.filter((m) => m.type !== 'bye')) p.raw(JSON.stringify(m));
  const of = (type) => back.good.find((m) => m.type === type);
  assert.deepStrictEqual(p.link.caps, of('ready').caps);
  assert.deepStrictEqual(p.link.laptopState, of('state'));
  assert.deepStrictEqual(p.got, back.good.filter((m) => !['ready', 'state', 'bye'].includes(m.type)));
  p.raw(JSON.stringify(of('bye')));
  assert.strictEqual(p.link.state, 'waiting');
  const refused = await connected();
  for (const r of signalling.refused) {
    await refused.link.signal({ conn: refused.link.conn, kind: 'answer', data: JSON.stringify(r) });
    assert.strictEqual(refused.link.trouble, 'refused');
    refused.link.retry();
    await refused.settle();
  }
});

test('the server signs permits as the examples show them', async (t) => {
  const s = await studio();
  t.after(() => s.w.close());
  await s.begin();
  const fp = 'ab'.repeat(32);
  const web = opened(must(await s.do('ada', 'permit', { laptop: s.ids[0], fingerprint: fp })).permit);
  assert.deepStrictEqual(shape(web), shape(signalling.permit));
  assert.strictEqual(web.kind, signalling.permit.kind);
  // The Mac's session, on a laptop no page is using.
  const other = await studio();
  t.after(() => other.w.close());
  for (const l of other.laptops) must(await here(l, { mac: 1, tls: '12'.repeat(32), bonjour: 'bonjour-1' }));
  const asked = must(await other.w.mac('ada')('POST', '/api/labs/live/mac', { place: other.place, laptop: other.ids[0], fingerprint: fp }));
  const signed = opened(asked.permit);
  assert.deepStrictEqual(shape(signed), shape(mac.permit.payload));
  assert.strictEqual(signed.kind, mac.permit.payload.kind);
});

test('the heatmap takes every heat example the laptop may send, and they draw', () => {
  const examples = back.good.filter((m) => m.type.startsWith('heat.'));
  assert.deepStrictEqual(examples.map((m) => m.type), ['heat.state', 'heat.sum', 'heat.sum.clicks', 'heat.point', 'heat.click', 'heat.reset']);
  const h = H.state();
  for (const m of examples.slice(0, -1)) assert.strictEqual(H.take(h, m, 0), true, m.type);
  const drawn = H.layers(h, 'all', 0);
  assert.strictEqual(h.input, 'ok');
  assert.strictEqual(drawn.clicks.length, 2);
  assert.strictEqual(drawn.pointer.length, 1, 'the sum’s cell and the point on it are one');
  assert.strictEqual(H.take(h, examples.at(-1), 0), true);
  assert.deepStrictEqual(H.layers(h, 'all', 0), { clicks: [], pointer: [] });
});

test('the server signs the record order as the examples show it', async (t) => {
  const s = await studio();
  t.after(() => s.w.close());
  await s.begin();
  const told = async () => opened((await s.agent(0)).session.order);
  assert.deepStrictEqual(shape(await told()), shape({ ...signalling.order, record: false }));
  for (const l of s.laptops) must(await here(l, { live: 1, microphone: 1 }));
  must(await s.do('ada', 'record', { laptops: [s.ids[0]], on: true, camera: false, microphone: false }));
  const signed = await told();
  assert.deepStrictEqual(shape(signed), shape(signalling.orderWithout));
  assert.deepStrictEqual([signed.camera, signed.microphone], [false, false]);
});
