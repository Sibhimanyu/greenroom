'use strict';
// Pictures and videos on the room page: the rules, the `files` channel both ways, and the page's promises.
const test = require('node:test');
const assert = require('node:assert');
const fs = require('node:fs');
const path = require('node:path');
const dir = path.join(__dirname, '../../short-link/site/room');
const F = require(path.join(dir, 'files-rules'));
const { make } = require(path.join(dir, 'files-wire'));

const bytes = (...parts) => Uint8Array.from(parts.flatMap((p) => (typeof p === 'string' ? [...Buffer.from(p, 'latin1')] : p)));

test('a file is what its first bytes say, and SVG and HTML are nothing', () => {
  assert.strictEqual(F.sniff(bytes([0xff, 0xd8, 0xff, 0xe0])).type, 'image/jpeg');
  assert.strictEqual(F.sniff(bytes([0x89], 'PNG\r\n\x1a\n')).type, 'image/png');
  assert.strictEqual(F.sniff(bytes('GIF89a')).kind, 'picture');
  assert.strictEqual(F.sniff(bytes('RIFF', [0, 0, 0, 0], 'WEBP')).type, 'image/webp');
  assert.strictEqual(F.sniff(bytes([0, 0, 0, 24], 'ftypheic')).type, 'image/heic');
  assert.strictEqual(F.sniff(bytes([0, 0, 0, 24], 'ftypqt  ')).type, 'video/quicktime');
  assert.strictEqual(F.sniff(bytes([0, 0, 0, 24], 'ftypisom')).type, 'video/mp4');
  assert.strictEqual(F.sniff(bytes([0x1a, 0x45, 0xdf, 0xa3], '....webm')).type, 'video/webm');
  for (const not of ['<svg xmlns=', '<!doctype html>', '%PDF-1.7', '']) assert.strictEqual(F.sniff(bytes(not)), null, not);
});

test('names lose their paths, and too large is said with the limit', () => {
  assert.strictEqual(F.cleanName('../../etc/.hidden'), 'hidden');
  assert.strictEqual(F.cleanName('a\u202egnp.exe'), 'agnp.exe');
  assert.strictEqual(F.named('IMG_1.HEIC', 'image/jpeg'), 'IMG_1.jpg');
  assert.strictEqual(F.refusal('picture', F.PICTURE + 1), 'Pictures can be up to 20 MB.');
  assert.strictEqual(F.refusal('video', F.VIDEO + 1), 'Videos can be up to 50 MB.');
  assert.strictEqual(F.refusal('video', F.VIDEO), '');
  assert.strictEqual(F.said('Maya', 'picture'), 'Maya sent a picture');
  assert.strictEqual(F.length(62.4), '1:02');
  assert.ok(F.mayPace(Array(19).fill(1000), 2000) && !F.mayPace(Array(20).fill(1000), 2000));
});

test('a header from the channel is taken with care', () => {
  const good = { type: 'file', id: 'a', name: '/x/y.png', mime: 'image/png', bytes: 10, chat: { from: 'Ben', text: 'hi', to: 'you' } };
  const h = F.header(good);
  assert.deepStrictEqual([h.name, h.kind, h.chat.from, h.chat.secret], ['y.png', 'picture', 'Ben', true]);
  assert.strictEqual(F.header({ ...good, mime: 'image/svg+xml' }).kind, 'file', 'never drawn');
  for (const bad of [{ ...good, id: '' }, { ...good, bytes: 0 }, { ...good, bytes: F.FILE + 1 }, { ...good, bytes: 1.5 }, null]) {
    assert.strictEqual(F.header(bad), null);
  }
});

// Two ends of one channel, frames handed over in order.
function pair() {
  const ends = [];
  const end = (other) => ({ readyState: 'open', bufferedAmount: 0, sent: [],
    send(data) { this.sent.push(data); ends[other].hear(data); } });
  const a = end(1), b = end(0);
  const log = [[], []];
  const on = (i) => ({
    coming: (h) => log[i].push(['coming', h.id]), got: () => {}, arrived: (h, parts) => log[i].push(['arrived', h.id, Buffer.concat(parts.map((p) => Buffer.from(p)))]),
    lost: (id) => log[i].push(['lost', id]), progress: () => {}, sent: (id) => log[i].push(['sent', id]), failed: (id, why) => log[i].push(['failed', id, why]),
  });
  const wire = (channel, i) => make({ channel, rules: F, on: on(i), wait: async () => { channel.bufferedAmount = 0; }, slice: async (body, from, to) => body.subarray(from, to) });
  ends.push(wire(a, 0), wire(b, 1));
  return { a, ends, log };
}
const turn = async () => { for (let i = 0; i < 50; i += 1) await new Promise((r) => setImmediate(r)); };
const file = (id, size) => ({ id, name: 'p.png', mime: 'image/png', bytes: size, body: Uint8Array.from({ length: size }, (_, i) => i % 251) });

test('files go in small pieces, one at a time, and are whole at the other end', async () => {
  const { a, ends, log } = pair();
  ends[0].send(file('1', F.CHUNK * 3 + 5), { id: '1' });
  ends[0].send(file('2', 10), { id: '2' });
  await turn();
  assert.deepStrictEqual(log[1].map((l) => l.slice(0, 2)), [['coming', '1'], ['arrived', '1'], ['coming', '2'], ['arrived', '2']]);
  assert.ok(Buffer.from(file('1', F.CHUNK * 3 + 5).body).equals(log[1][1][2]));
  assert.deepStrictEqual(log[0], [['sent', '1'], ['sent', '2']]);
  assert.ok(a.sent.filter((d) => typeof d !== 'string').every((d) => d.byteLength <= F.CHUNK));
});

test('a full channel is waited for, Cancel says so, and a gone channel means Not sent', async () => {
  const { a, ends, log } = pair();
  a.bufferedAmount = F.HIGH + 1;
  let free;
  const stuck = make({ channel: a, rules: F, on: { progress() {}, sent() {}, failed: (id) => log[0].push(['failed', id]) },
    wait: () => new Promise((r) => { free = r; }), slice: async (body, f, t) => body.subarray(f, t) });
  stuck.send(file('3', 100), { id: '3' });
  await turn();
  assert.strictEqual(a.sent.length, 1, 'only the header until there is room');
  stuck.stop('3');
  free();
  await turn();
  assert.deepStrictEqual(JSON.parse(a.sent.at(-1)), { type: 'file-stop', id: '3' });
  assert.deepStrictEqual(log[1].at(-1), ['lost', '3']);
  a.readyState = 'closed';
  ends[0].send(file('4', 10), { id: '4' });
  assert.deepStrictEqual(log[0].at(-1), ['failed', '4', '']);
});

test('more bytes than were said are refused', () => {
  const said = [], lost = [];
  const wire = make({ channel: { readyState: 'open', send: (m) => said.push(JSON.parse(m)) }, rules: F, on: { coming() {}, got() {}, lost: (id) => lost.push(id) } });
  wire.hear(JSON.stringify({ type: 'file', id: 'x', name: 'a', mime: 'image/png', bytes: 4 }));
  wire.hear(new ArrayBuffer(5));
  assert.strictEqual(said[0].type, 'file-no');
  assert.deepStrictEqual(lost, ['x']);
});

test('a file is never kept by the browser, and the page is allowed to draw its own', () => {
  for (const f of ['files.js', 'files-wire.js', 'files-rules.js']) {
    assert.ok(!/localStorage|sessionStorage|indexedDB|caches\.|innerHTML/.test(fs.readFileSync(path.join(dir, f), 'utf8')), f);
  }
  assert.match(fs.readFileSync(path.join(dir, 'files.js'), 'utf8'), /for \(const url of made\) window\.URL\.revokeObjectURL\(url\)/);
  const S = require('../appsail/static-rules');
  assert.match(S.ROOMS_CSP, /img-src 'self' data: blob:/);
  assert.match(S.ROOMS_CSP, /media-src 'self' blob:/);
});
