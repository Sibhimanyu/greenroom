'use strict';
// Day 28: a phone that scanned the code on the Mac is the second camera, and nothing else (wire:
// plans/rooms/briefs/day-28-phone-person-wire.md).
const test = require('node:test');
const assert = require('node:assert');
const R = require('../../short-link/site/room/rules');
const { page } = require('./guest-world');

const room = 'a'.repeat(32), code = 'b'.repeat(32), key = 'c'.repeat(32), cam = 'https://192.168.1.20:8443/cam?k=x';
const hash = `#${room}&phone=${code}&cam=${encodeURIComponent(cam)}`;
const IPHONE = 'Mozilla/5.0 (iPhone; CPU iPhone OS 19_0 like Mac OS X) Safari/604.1';
const phone = (o) => page(1, { hash, ua: IPHONE, ...o });
// Nothing is pressed: the camera comes, the offer goes, the Mac answers and lets it in.
const into = async (g) => {
  for (const op of ['wait', 'channel', 'answer', 'allowed', 'wait']) await g.run(op);
  assert.strictEqual(g.el('room').hidden, false, g.el('title').textContent);
};
const chan = (g) => g.w.peer().channels.room;
const sent = (g, type) => chan(g).sent.map((x) => JSON.parse(x)).filter((m) => m.type === type);
const fromMac = async (g, m) => { chan(g).onmessage({ data: JSON.stringify(m) }); await g.w.advance(20); };

test('the code and the camera page come after the room, and only a page on this network is followed', () => {
  assert.strictEqual(R.roomId(hash), room);
  assert.deepStrictEqual(R.scan(hash), { code, camera: cam });
  assert.strictEqual(R.scan('#' + room), null);
  assert.strictEqual(R.scan(`#${room}&phone=${'b'.repeat(31)}`), null);
  for (const good of ['https://10.0.0.2:1/c', 'https://172.16.3.4/', 'https://172.31.0.1/', 'https://169.254.9.9/', 'https://studio-mac.local:8443/cam']) assert.ok(R.cameraURL(good), good);
  for (const bad of ['http://192.168.1.2/', 'https://172.32.0.1/', 'https://8.8.8.8/', 'https://example.com/', 'https://192.168.1.2.example.com/', 'https://a:b@192.168.1.2/', 'https://local/', 'javascript:alert(1)', '']) assert.strictEqual(R.cameraURL(bad), '', bad);
  assert.strictEqual(R.scan(`#${room}&phone=${code}&cam=${encodeURIComponent('https://evil.example/')}`).camera, '');
  assert.strictEqual(R.scan(`#${room}&phone=${code}&cam=%`).camera, '');
});

test('the phone says its own name', () => {
  assert.strictEqual(R.device({ userAgent: IPHONE }), 'iPhone');
  assert.strictEqual(R.device({ userAgent: 'Mozilla/5.0 (iPad; CPU OS 19_0)' }), 'iPad');
  assert.strictEqual(R.device({ userAgent: 'Mozilla/5.0 (Macintosh; Intel Mac OS X)', maxTouchPoints: 5 }), 'iPad');
  assert.strictEqual(R.device({ userAgent: 'Mozilla/5.0 (Linux; Android 16; Pixel) Mobile Safari/537.36' }), 'Android phone');
  assert.strictEqual(R.device({ userAgent: 'Mozilla/5.0 (Linux; Android 16; Tab) Safari/537.36' }), 'Phone');
});

test('the link that was sent is as before', async () => {
  const g = await page(1);
  for (const op of ['join', 'channel', 'answer', 'allowed', 'wait']) await g.run(op);
  assert.strictEqual(g.desk.knocks[0].here, undefined);
  assert.strictEqual(g.desk.knocks[0].away, false);
  assert.strictEqual(g.el('foot').hidden, true);
  await fromMac(g, { type: 'camera', key });
  await fromMac(g, { type: 'mic', on: true });
  assert.ok(sent(g, 'media').pop().mic, 'the guest\u2019s own choice, not the Mac\u2019s word');
});

test('it opens as a camera by itself: no name, no choice, its own name on the knock, the microphone off', async () => {
  const g = await phone();
  assert.strictEqual(g.el('join').hidden, true);
  assert.strictEqual(g.el('ready').hidden, true);
  assert.strictEqual(g.el('toggles').hidden, true);
  await into(g);
  assert.deepStrictEqual(g.desk.knocks, [{ name: 'iPhone', here: code }]);
  assert.deepStrictEqual(sent(g, 'media').pop(), { type: 'media', mic: false, camera: true, hasMic: true, hasCamera: true });
  assert.strictEqual(g.el('foot').hidden, false);
  assert.strictEqual(g.el('share').hidden, true);
  assert.deepStrictEqual(g.check(), []);
});

test('the browser\u2019s no is said, with Try again, and nothing is sent', async () => {
  const g = await phone({ open: false });
  g.desk.noCamera = true;
  g.ops.reopen();
  await g.w.advance(R.CLOSED_POLL_MS + 100);
  await g.run('wait');
  assert.strictEqual(g.el('title').textContent, R.PHONE_STATES.noCamera.title);
  assert.match(g.el('status').textContent, /blocking the camera/);
  assert.strictEqual(g.el('again').textContent, 'Try again');
  assert.strictEqual(g.desk.knocks, undefined);
  assert.deepStrictEqual(g.w.live(), [], 'no microphone held either');
  g.desk.noCamera = false;
  await g.run('again');
  await into(g);
  assert.strictEqual(g.desk.knocks.length, 1);
});

test('the Mac turns the microphone on and off at once, with no card', async () => {
  const g = await phone();
  await into(g);
  await fromMac(g, { type: 'mic', on: true });
  assert.strictEqual(sent(g, 'media').pop().mic, true);
  assert.strictEqual(g.el('ask-card').hidden, true);
  await fromMac(g, { type: 'mic', on: false });
  assert.strictEqual(sent(g, 'media').pop().mic, false);
});

test('the key is kept and brought back', async () => {
  const g = await phone();
  await into(g);
  await fromMac(g, { type: 'camera', key });
  const later = await g.reload();
  await later.run('wait');
  await later.run('channel');
  assert.strictEqual(later.desk.knocks.pop().again, key);
});

test('a code used or too old: scan again, and the key is dropped', async () => {
  const g = await phone();
  await into(g);
  await fromMac(g, { type: 'camera', key });
  const later = await g.reload();
  for (const op of ['wait', 'channel']) await later.run(op);
  await fromMac(later, { type: 'rescan' });
  assert.strictEqual(later.el('title').textContent, R.PHONE_STATES.rescan.title);
  assert.strictEqual(later.el('again').hidden, true);
  const third = await later.reload();
  for (const op of ['wait', 'channel']) await third.run(op);
  assert.strictEqual(third.desk.knocks.pop().again, undefined);
});

test('stopped on the Mac: said, the key forgotten, even when the service\u2019s word comes first', async () => {
  const g = await phone();
  await into(g);
  await fromMac(g, { type: 'camera', key });
  await fromMac(g, { type: 'rescan' });
  await fromMac(g, { type: 'bye', stopped: true });
  assert.strictEqual(g.el('title').textContent, R.PHONE_STATES.stopped.title);
  await g.w.advance(5000);
  assert.strictEqual(g.el('title').textContent, R.PHONE_STATES.stopped.title, 'not \u201cscan again\u201d after it');
  assert.deepStrictEqual(g.w.live(), [], 'the camera is off');
});

test('the room closing keeps the key', async () => {
  const g = await phone();
  await into(g);
  await fromMac(g, { type: 'camera', key });
  await fromMac(g, { type: 'bye' });
  assert.strictEqual(g.el('title').textContent, R.PHONE_STATES.ended.title);
  await g.run('again');
  await g.run('channel');
  assert.strictEqual(g.desk.knocks.pop().again, key);
});

test('a dropped connection comes back by itself', async () => {
  const g = await phone();
  await into(g);
  const ticket = g.desk.tickets.keys().next().value;
  await g.run('drop');
  await g.w.advance(R.GIVE_UP_MS + 1500);
  assert.strictEqual(g.el('title').textContent, R.PHONE_STATES.lost.title);
  await g.w.advance(4000);
  await g.run('channel');
  assert.strictEqual(g.desk.knocks.pop().was, ticket);
});

test('the Wi-Fi off for a while: it goes on asking, and comes back when the Wi-Fi does', async () => {
  const g = await phone();
  await into(g);
  const ticket = g.desk.tickets.keys().next().value;
  await g.run('drop');
  await g.run('offline');
  await g.w.advance(R.GIVE_UP_MS + 60000);
  assert.strictEqual(g.el('title').textContent, R.PHONE_STATES.lost.title);
  await g.run('online');
  await g.w.advance(4000);
  await g.run('wait');
  await g.run('channel');
  assert.strictEqual(g.desk.knocks.length, 2, g.el('title').textContent);
  assert.strictEqual(g.desk.knocks.pop().was, ticket);
});

test('a scanned phone is never sent to the call', async () => {
  const g = await phone({ call: true });
  await into(g);
  for (const op of ['move', 'nocall', 'wait']) await g.run(op);
  assert.deepStrictEqual(g.went, []);
});

test('a phone that cannot reach the Mac says so and offers the other way', async () => {
  const g = await phone();
  assert.strictEqual(g.el('camAlso').hidden, true, 'never before it is needed');
  await g.run('wait');
  await g.w.advance(R.PROBE_MS + 100);
  assert.strictEqual(g.el('title').textContent, R.PHONE_STATES.noWifi.title);
  assert.strictEqual(g.desk.knocks, undefined);
  assert.strictEqual(g.el('camAlso').hidden, false);
  g.el('camAlso').fire('click', {});
  assert.deepStrictEqual(g.went, [cam]);
  const bare = await page(1, { hash: `#${room}&phone=${code}`, ua: IPHONE });
  await bare.run('wait');
  await bare.w.advance(R.PROBE_MS + 100);
  assert.strictEqual(bare.el('camAlso').hidden, true);
});

test('its chat is with the host alone', async () => {
  const g = await phone();
  await into(g);
  await fromMac(g, { type: 'room', host: 'Priya', questions: '483920', recording: true });
  assert.strictEqual(g.el('askButton').hidden, true, 'no questions on a camera');
  assert.strictEqual(g.el('recording').hidden, false);
  assert.strictEqual(g.el('to').hidden, true);
  assert.strictEqual(g.el('readers').textContent, 'Only Priya will read this.');
  g.el('line').value = 'is this high enough?';
  g.el('say').fire('submit');
  assert.strictEqual(sent(g, 'private').pop().text, 'is this high enough?');
  assert.deepStrictEqual(sent(g, 'chat'), []);
});

test('the chat\u2019s reader is picked from our own menu, never a browser\u2019s', () => {
  const html = require('node:fs').readFileSync(require('node:path').join(__dirname, '../../short-link/site/room/index.html'), 'utf8');
  assert.ok(!/<select|<option/.test(html));
  assert.match(html, /src="\/shared\/menu\.js"/);
});
