'use strict';
// The presenter's computer sound comes with their screen (plans/rooms/briefs/day-27-presenter-sound.md, the page part): asked for in
// the same picker, on its own line from the first offer, sent only to a Mac that takes it, one switch to turn it off. Rooms only.
const test = require('node:test');
const assert = require('node:assert');
const { page, WAY_IN } = require('./presenter-world');

const MUSIC = { echoCancellation: false, noiseSuppression: false, autoGainControl: false, restrictOwnAudio: true };

// opts.sound false: the browser or the screen has no sound to give. opts.takes false: an older Mac (no `sound` in its caps).
async function live(opts = {}) {
  const p = await page(7, { sound: opts.sound !== false });
  const said = [];
  for (const op of WAY_IN.slice(0, WAY_IN.indexOf('answer'))) await p.run(op);
  const c = p.w.peer().channels.control, plain = c.send;
  c.send = (m) => { try { said.push(JSON.parse(m)); } catch (_) {} return plain && plain.call(c, m); };
  await p.run('answer');
  let seq = 100;
  const caps = async (over) => { c.onmessage({ data: JSON.stringify(Object.assign({ type: 'caps', mode: 'share', projector: false, seq: ++seq, room: { shown: true, recording: false }, sound: opts.takes !== false }, over)) }); await p.w.advance(200); };
  await caps();
  await p.w.advance(3000);
  const peer = p.w.peer(), sound = peer.senders[1];
  const track = () => p.w.live().find((t) => t.kind === 'audio');
  const sounds = () => said.filter((m) => m.type === 'sound').map((m) => [m.on, m.has]);
  const button = p.el('soundBtn');
  const press = async () => { button.click(); await p.w.advance(200); };
  return { p, said, peer, sound, track, sounds, button, press, caps };
}

test('asked for in the same picker, as music, and sent on its own line beside the picture', async () => {
  const a = await live();
  assert.deepStrictEqual(a.p.desk.asked.length, 1);
  const asked = a.p.desk.asked[0];
  assert.deepStrictEqual(Object.assign({}, asked.audio), MUSIC);
  assert.strictEqual(asked.systemAudio, 'include');
  assert.strictEqual(asked.windowAudio, 'system');
  assert.strictEqual(a.peer.senders.length, 2);
  assert.strictEqual(a.sound.track, a.track());
  assert.strictEqual(a.track().enabled, true);
  assert.strictEqual(a.button.hidden, false);
  assert.strictEqual(a.button.getAttribute('aria-checked'), 'true');
  assert.strictEqual(a.p.el('soundText').textContent, 'Sound on');
  assert.deepStrictEqual(a.sounds(), [[true, true]]);
});

test('the switch: off stops the sound going and tells the Mac, on brings it back; the share stays', async () => {
  const a = await live(), track = a.track();
  await a.press();
  assert.strictEqual(track.enabled, false);
  assert.strictEqual(a.button.getAttribute('aria-checked'), 'false');
  assert.strictEqual(a.p.el('soundText').textContent, 'Sound off');
  await a.press();
  assert.strictEqual(track.enabled, true);
  assert.deepStrictEqual(a.sounds(), [[true, true], [false, true], [true, true]]);
  assert.strictEqual(a.p.w.live().length, 2);
});

test('no sound given: the share goes on as before, with no switch, no error and no second ask', async () => {
  const a = await live({ sound: false });
  assert.strictEqual(a.p.w.live().length, 1);
  assert.strictEqual(a.sound.track, null);
  assert.strictEqual(a.button.hidden, true);
  assert.strictEqual(a.p.el('error').hidden, true);
  assert.strictEqual(a.p.desk.asked.length, 1);
  assert.deepStrictEqual(a.sounds(), [[false, false]]);
});

test('an older Mac: the sound is let go at once, nothing is sent, and the next share asks for the picture only', async () => {
  const a = await live({ takes: false });
  assert.strictEqual(a.p.w.live().length, 1);
  assert.strictEqual(a.sound.track, null);
  assert.strictEqual(a.button.hidden, true);
  assert.deepStrictEqual(a.sounds(), []);
  await a.p.run('stop'); await a.p.run('wait');
  await a.p.run('stop'); await a.p.run('wait');
  assert.strictEqual(a.p.desk.asked.length, 2);
  assert.strictEqual(a.p.desk.asked[1].audio, false);
});

test('stop sharing ends the sound with the picture, and the Mac hears there is none', async () => {
  const a = await live();
  await a.p.run('stop'); await a.p.run('wait');
  assert.strictEqual(a.p.w.live().length, 0);
  assert.strictEqual(a.sound.track, null);
  assert.strictEqual(a.button.hidden, true);
  assert.deepStrictEqual(a.sounds().pop(), [false, false]);
});

test('the answer gets stereo and a music bitrate on the Opus line only', async () => {
  const p = await page(7);
  const sdp = ['v=0', 'm=video 9 UDP/TLS/RTP/SAVPF 96', 'a=rtpmap:96 H264/90000', 'a=fmtp:96 profile-level-id=42e01f',
    'm=audio 9 UDP/TLS/RTP/SAVPF 111 0', 'a=rtpmap:111 opus/48000/2', 'a=fmtp:111 minptime=10;stereo=0;useinbandfec=1', 'a=rtpmap:0 PCMU/8000', ''].join('\r\n');
  const rules = p.window.GreenroomRules || require('../../short-link/site/present/rules.js');
  const out = rules.musicSdp(sdp).split('\r\n');
  assert.strictEqual(out[6], 'a=fmtp:111 minptime=10;useinbandfec=1;stereo=1;sprop-stereo=1;maxaveragebitrate=128000');
  assert.strictEqual(out[3], 'a=fmtp:96 profile-level-id=42e01f');
  assert.strictEqual(out.length, sdp.split('\r\n').length);
  const bare = 'v=0\r\nm=audio 9 X 111\r\na=rtpmap:111 opus/48000/2\r\n';
  assert.strictEqual(rules.musicSdp(bare), bare + 'a=fmtp:111 stereo=1;sprop-stereo=1;maxaveragebitrate=128000\r\n');
  assert.strictEqual(rules.musicSdp('v=0'), 'v=0');
});
