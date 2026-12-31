'use strict';
// The presenter page's pure parts (server/short-link/site/present/rules.js), run under node. The page has one way to present
// (owner, 2026-12-16): the laptop screen on the room screen; the link, own-tab, screen-share and upload paths are gone.
const test = require('node:test');
const assert = require('node:assert');
const Rules = require('../../short-link/site/present/rules.js');

test('rules: a cancelled or stopped share is no error; only a real permission refusal says how to fix it', () => {
  const e = (name, message) => ({ name, message });
  assert.strictEqual(Rules.shareFailureText(e('NotAllowedError', 'Permission denied'), 'x'), '');
  assert.strictEqual(Rules.shareFailureText(e('NotAllowedError', 'The request is not allowed by the user agent'), 'x'), '');
  assert.strictEqual(Rules.shareFailureText(e('AbortError', ''), 'x'), '');
  assert.strictEqual(Rules.shareFailureText(e('NotAllowedError', 'Permission denied by system'), 'x'), Rules.SCREEN_RECORDING_HELP);
  assert.strictEqual(Rules.shareFailureText(e('SecurityError', ''), 'x'), Rules.SCREEN_RECORDING_HELP);
  assert.match(Rules.SCREEN_RECORDING_HELP, /Screen Recording, then quit and reopen your browser\.$/);
  assert.match(Rules.shareFailureText(e('NotFoundError', 'no source'), 'Try again.'), /^Could not share your screen: no source Try again\./);
});

test('rules: browsers, codes, bye, chunks, scale', () => {
  assert.strictEqual(Rules.browserOf('Mozilla/5.0 Chrome/120 Safari/537 Edg/120'), 'edge');
  assert.strictEqual(Rules.browserOf('Mozilla/5.0 Version/17 Safari/605'), 'safari');
  assert.strictEqual(Rules.cleanCode(' 483 920 '), '483920');
  assert.strictEqual(Rules.cleanCode('483-9201'), '483920');
  assert.strictEqual(Rules.cleanCode('patpa9'), '9');
  assert.strictEqual(Rules.groupCode('483920'), '483 920');
  assert.ok(Rules.isCode('000123')); assert.ok(!Rules.isCode('PATPA9')); assert.ok(!Rules.isCode('12345'));
  assert.deepStrictEqual([0, 1, 2, 3, 4, 9].map(Rules.backoff), [500, 1000, 2000, 4000, 5000, 5000]);
  assert.ok(Rules.isLost('failed') && Rules.isLost('disconnected') && !Rules.isLost('connecting') && !Rules.isLost('connected'));
  assert.match(Rules.byeAction({ reason: 'replaced' }).message, /Another presenter/);
  assert.match(Rules.byeAction({ reason: 'rotated' }).message, /new session/);
  assert.match(Rules.byeAction({ reason: 'removed' }).message, /The host removed you from presenting\./);
  assert.match(Rules.byeAction({ reason: 'closed' }).message, /The host ended the session\./);
  assert.strictEqual(Rules.byeAction({ reason: 'removed' }).rejoin, false);
  assert.match(Rules.byeAction({}).message, /ended/);
  assert.strictEqual(Rules.cleanName('  Priya \n  Raman '), 'Priya Raman');
  assert.strictEqual(Rules.cleanName('x'.repeat(60)), 'x'.repeat(40));
  assert.strictEqual(Rules.cleanName(null), '');
  assert.strictEqual(Rules.nameProblem('Priya'), '');
  for (const bad of ['', '   ', null, undefined, '\n\u0000\t']) assert.strictEqual(Rules.nameProblem(bad), Rules.NAME_MSG);
  assert.ok(!/optional/i.test(Rules.NAME_MSG));
  assert.strictEqual(Rules.knockView('pending').again, false);
  assert.match(Rules.knockView('pending').title, /Waiting for the host to let you in/);
  assert.deepStrictEqual(Rules.knockView('declined'), { title: 'The host didn\u2019t let you in.', again: true });
  assert.match(Rules.knockView('expired').title, /No answer from the host\. Try again/);
  assert.deepStrictEqual(Rules.chunks(40000, 16384), [[0, 16384], [16384, 32768], [32768, 40000]]);
  assert.deepStrictEqual(Rules.chunks(0, 16384), []);
  assert.strictEqual(Rules.scaleDown(3840, 2160), 2); assert.strictEqual(Rules.scaleDown(1280, 720), 1); assert.strictEqual(Rules.scaleDown(0, 0), 1);
});

test('rules: sharp text, full-size capture and the stats message', () => {
  for (const o of [Rules.shareOptions()]) {
    assert.deepStrictEqual(o.video.width, { ideal: 1920, max: 1920 });
    assert.deepStrictEqual(o.video.height, { ideal: 1080, max: 1080 });
    assert.deepStrictEqual(o.video.frameRate, { ideal: 60, max: 60 });   // S18: asked at 60 once; the sender follows the Mac's ask
  }
  assert.strictEqual(Rules.CONTENT_HINT, 'text');
  assert.strictEqual(Rules.DEGRADATION, 'maintain-resolution');
  const m = Rules.statsMessage({ frameWidth: 1280, frameHeight: 720, framesPerSecond: 11.6, qualityLimitationReason: 'bandwidth', bytesSent: 1250000, targetBitrate: 2000000, encoderImplementation: 'VideoToolbox' }, { bytesSent: 0 }, 5, 1.5);
  const { capture, small, ...rest } = m;
  assert.deepStrictEqual(rest, { type: 'stats', w: 1280, h: 720, fps: 12, limit: 'bandwidth', limits: {}, target: 2000, kbps: 2000, encoder: 'VideoToolbox', scale: 1.5 });
  assert.strictEqual(small, false);
  assert.strictEqual(Rules.statsMessage({ frameWidth: 640, frameHeight: 412 }, null, 5, 1, { w: 640, h: 413, fps: 30, surface: 'window' }).small, true);   // a small window says so
  assert.deepStrictEqual([capture.w, capture.h], [0, 0]);
  assert.strictEqual(Rules.statsMessage(null, null, 5, 1), null);
});

test('rules S13: connecting views', () => {
  assert.strictEqual(Rules.connectView('connecting').busy, true);
  assert.strictEqual(Rules.connectView('reconnecting').busy, true);
  assert.deepStrictEqual([Rules.connectView('live').title, Rules.connectView('live').busy, Rules.connectView('live').again], ['Connected', false, false]);
  const p = Rules.connectView('problem'); assert.ok(p.again && !p.busy); assert.match(p.line, /same Wi-Fi/);
  assert.strictEqual(Rules.connectView('connecting').title, 'Connecting to the Mac\u2026');
  assert.strictEqual(Rules.connectView('connecting').line, '');
  assert.strictEqual(Rules.stepStates, undefined);   // the step timeline is gone (S13.6)
});

test('rules: the share kind that follows hello and stop', () => {
  assert.strictEqual(Rules.shareKindFor({ type: 'hello', mode: 'stream' }, 'room'), 'roomScreen');
  assert.strictEqual(Rules.shareKindFor({ type: 'hello', mode: 'stream' }, null), 'none');
  assert.strictEqual(Rules.shareKindFor({ type: 'stop' }, 'room'), 'none');
  assert.strictEqual(Rules.shareKindFor({ type: 'hello', mode: 'pdf' }, 'room'), null, 'no PDF hello any more');
  assert.strictEqual(Rules.shareKindFor({ type: 'goto', slide: 1 }, 'room'), null);
  assert.strictEqual(Rules.shareKindFor(null, 'room'), null);
});

// ---------- steady video over the data link (stage-webrtc S15)

test('video: header packs and unpacks, big timestamps included', () => {
  const payload = new Uint8Array([1, 2, 3, 4, 5]);
  const m = Rules.videoPack({ seq: 4000000000, key: true, ts: 5000000000123, index: 7, total: 99 }, payload);
  assert.strictEqual(m.byteLength, Rules.VIDEO.HEADER + 5);
  const h = Rules.videoUnpack(m);
  assert.deepStrictEqual([h.seq, h.key, h.ts, h.index, h.total], [4000000000, true, 5000000000123, 7, 99]);
  assert.deepStrictEqual(Array.from(h.payload), [1, 2, 3, 4, 5]);
  assert.strictEqual(Rules.videoUnpack(new Uint8Array(Rules.VIDEO.HEADER)), null);   // a header with no bytes is not a chunk
  assert.strictEqual(Rules.videoUnpack(Rules.videoPack({ seq: 1, key: false, ts: 0, index: 0, total: 1 }, new Uint8Array([9]))).key, false);
});

test('video: a frame is cut into messages of at most 16 KB that rebuild it', () => {
  const data = new Uint8Array(50000).map((_, i) => i % 251);
  const msgs = Rules.videoChunks(9, false, 1234, data);
  assert.strictEqual(msgs.length, 4);
  msgs.forEach((m) => assert.ok(m.byteLength <= 16 * 1024));
  const parts = msgs.map((m) => Rules.videoUnpack(m));
  parts.forEach((p, i) => { assert.strictEqual(p.index, i); assert.strictEqual(p.total, 50000); assert.strictEqual(p.seq, 9); });
  const back = new Uint8Array(50000); let at = 0; parts.forEach((p) => { back.set(p.payload, at); at += p.payload.byteLength; });
  assert.deepStrictEqual(back, data);
  assert.strictEqual(Rules.videoChunks(1, true, 0, new Uint8Array(100)).length, 1);
});

test('video: sizes stay inside 1080p, even, never up', () => {
  assert.deepStrictEqual(Rules.fitSize(1920, 1080, 1), { w: 1920, h: 1080 });
  assert.deepStrictEqual(Rules.fitSize(3840, 2160, 1), { w: 1920, h: 1080 });
  assert.deepStrictEqual(Rules.fitSize(1280, 720, 1), { w: 1280, h: 720 });
  assert.deepStrictEqual(Rules.fitSize(1001, 563, 1), { w: 1000, h: 562 });
  assert.deepStrictEqual(Rules.fitSize(1920, 1080, 0.5), { w: 960, h: 540 });
  assert.strictEqual(Rules.fitSize(0, 10, 1), null);
});

test('video: bitrate is 5 Mbps at 1080p30, 8 at 60, and falls with the pixels and the ladder', () => {
  assert.strictEqual(Rules.videoBitrate(1920, 1080, 0), 8e6);                 // the 60 fps step
  assert.strictEqual(Rules.videoBitrate(1920, 1080, 1), 5e6);                 // 30 fps
  assert.strictEqual(Rules.videoBitrate(1920, 1080, 3), 5e6);                 // frame rate falls before bitrate
  assert.ok(Rules.videoBitrate(1920, 1080, 4) < 5e6);
  assert.ok(Rules.videoBitrate(1280, 720, 1) < 5e6 && Rules.videoBitrate(1280, 720, 1) >= 1.5e6);
  for (let s = 0; s < Rules.LADDER_SIZE; s++) assert.ok(Rules.videoBitrate(640, 360, s) >= 1e6);
});

test('video: the ladder drops fps first (60, 30, 20, 15), then bitrate, and changes resolution only at the bitrate floor', () => {
  let last = Rules.videoStep(0);
  assert.strictEqual(last.fps, 60);
  assert.deepStrictEqual([0, 1, 2, 3].map((s) => Rules.videoStep(s).fps), [60, 30, 20, 15]);
  for (let s = 1; s < Rules.LADDER_SIZE; s++) {
    const l = Rules.videoStep(s);
    assert.ok(l.fps <= last.fps && l.bitrate <= last.bitrate && l.scale <= last.scale);
    if (l.scale < last.scale) assert.strictEqual(last.bitrate, Rules.videoStep(Rules.LADDER_SIZE - 1).bitrate);   // already at the floor
    if (l.bitrate < last.bitrate && s > 1) assert.strictEqual(last.fps, Rules.videoStep(3).fps);                    // fps was dropped first
    last = l;
  }
  assert.strictEqual(Rules.videoStep(0).scale, 1);
  assert.strictEqual(Rules.videoStep(99).scale, Rules.videoStep(Rules.LADDER_SIZE - 1).scale);
});

test('S18: 60 fps only when the Mac asks and the connection is great (or not yet judged)', () => {
  assert.strictEqual(Rules.targetFps(30, ''), 30);
  assert.strictEqual(Rules.targetFps(60, ''), 60);
  assert.strictEqual(Rules.targetFps(60, 'great'), 60);
  assert.strictEqual(Rules.targetFps(60, 'ok'), 30);
  assert.strictEqual(Rules.targetFps(60, 'weak'), 30);
  assert.strictEqual(Rules.targetFps(60, 'failed'), 30);
  assert.strictEqual(Rules.targetFps(30, 'great'), 30);
  assert.strictEqual(Rules.startStep(60), 0); assert.strictEqual(Rules.startStep(30), 1);
  assert.strictEqual(Rules.videoStep(Rules.startStep(30)).fps, 30);
  assert.strictEqual(Rules.videoStep(Rules.startStep(60)).fps, 60);
});

test('S18: the step follows a live change of the target', () => {
  assert.strictEqual(Rules.stepAfterTarget(0, 60, 30), 1);      // 60 no longer allowed
  assert.strictEqual(Rules.stepAfterTarget(1, 30, 60), 0);      // was at the old best: takes the new best
  assert.strictEqual(Rules.stepAfterTarget(3, 30, 60), 3);      // had stepped down for the link: stays
  assert.strictEqual(Rules.stepAfterTarget(3, 60, 30), 3);
  assert.strictEqual(Rules.stepAfterTarget(1, 30, 30), 1);
});

test('S18: the track fallback may send 60 fps and 9 Mbps only at a 60 target', () => {
  assert.deepStrictEqual(Rules.trackTune(60), { maxBitrate: 9000000, maxFramerate: 60 });
  assert.deepStrictEqual(Rules.trackTune(30), { maxBitrate: 6000000, maxFramerate: 30 });
});

test('video: step decisions: down after 2 s backed up, up after 15 s calm', () => {
  const big = Rules.VIDEO.BUFFER_LIMIT * 2;
  let st = { backedSince: 0, calmSince: 0 };
  let r = Rules.stepDecision(st, big, 1000, 0); assert.strictEqual(r.move, "hold"); st = r.state;
  r = Rules.stepDecision(st, big, 2900, 0); assert.strictEqual(r.move, "hold"); st = r.state;
  r = Rules.stepDecision(st, big, 3000, 0); assert.strictEqual(r.move, "down"); st = r.state;
  r = Rules.stepDecision(st, big, 3500, 1); assert.strictEqual(r.move, "hold"); st = r.state;      // the clock restarts after a step
  r = Rules.stepDecision(st, 0, 4000, 1); assert.strictEqual(r.move, "hold"); st = r.state;
  r = Rules.stepDecision(st, 0, 18999, 1); assert.strictEqual(r.move, "hold"); st = r.state;
  r = Rules.stepDecision(st, 0, 19000, 1); assert.strictEqual(r.move, "up");
  assert.strictEqual(Rules.stepDecision({ backedSince: 1, calmSince: 0 }, big, 9000, Rules.LADDER_SIZE - 1).move, "hold");   // nothing below the last step
  assert.strictEqual(Rules.stepDecision({ backedSince: 0, calmSince: 1 }, 0, 99999, 0).move, "hold");                          // nothing above the first
  assert.strictEqual(Rules.stepDecision({ backedSince: 0, calmSince: 1 }, 0, 99999, 1, 1).move, "hold");                       // nothing above the target's best (30 fps)
  assert.strictEqual(Rules.stepDecision({ backedSince: 0, calmSince: 1 }, 0, 99999, 1, 0).move, "up");
  // a backlog that clears resets the count
  r = Rules.stepDecision({ backedSince: 1000, calmSince: 0 }, 0, 2500, 0); assert.strictEqual(r.state.backedSince, 0);
});

test('video: frames are skipped while backed up, but key frames never are', () => {
  assert.strictEqual(Rules.feedAction({ key: false, buffered: 300 * 1024 }), "skip");
  assert.strictEqual(Rules.feedAction({ key: true, buffered: 5e6 }), "encode");
  assert.strictEqual(Rules.feedAction({ key: false, buffered: 1000 }), "encode");
  assert.strictEqual(Rules.keyDue(false, 1000, 2999), false);
  assert.strictEqual(Rules.keyDue(false, 1000, 3000), true);
  assert.strictEqual(Rules.keyDue(true, 1000, 1001), true);
  assert.strictEqual(Rules.keyDue(false, 0, 5), true);
  assert.strictEqual(Rules.frameDue(1000, 1033, 30), true);
  assert.strictEqual(Rules.frameDue(1000, 1016, 30), false);
  assert.strictEqual(Rules.frameDue(1000, 1050, 20), true);
  assert.strictEqual(Rules.frameDue(1000, 1040, 20), false);
});

test('video: which browsers get the data path', () => {
  assert.strictEqual(Rules.frameSource({ videoEncoder: true, videoFrame: true, trackProcessor: true, videoElement: true }), "processor");   // Chrome, Edge
  assert.strictEqual(Rules.frameSource({ videoEncoder: true, videoFrame: true, trackProcessor: false, videoElement: true }), "video");       // Safari, Firefox
  assert.strictEqual(Rules.frameSource({ videoEncoder: false, videoFrame: true, trackProcessor: true, videoElement: true }), null);          // older browsers: the track
  assert.strictEqual(Rules.frameSource(null), null);
  assert.deepStrictEqual(Rules.avcCodecs(1920, 1080), ["avc1.64002A", "avc1.640028", "avc1.42E028"]);
  assert.deepStrictEqual(Rules.avcCodecs(1280, 720), ["avc1.64001F", "avc1.42E01F"]);
});

test('video: the data path reports stats in the same shape as the track path', () => {
  const m = Rules.dataStatsMessage({ w: 1920, h: 1080, frames: 150, bytes: 3125000, seconds: 5, bitrate: 5e6, backedUp: false, encoder: "avc1.640028 hw", scale: 1 });
  assert.deepStrictEqual([m.type, m.w, m.h, m.fps, m.kbps, m.target, m.limit], ["stats", 1920, 1080, 30, 5000, 5000, "none"]);
  assert.strictEqual(Rules.dataStatsMessage({ backedUp: true, seconds: 5 }).limit, "bandwidth");
});

// ---------- S16: a sharp still when the picture stops moving
function flat(v, n) { return new Uint8Array(n).fill(v); }
function rgbaOf(w, h, fn) { const a = new Uint8Array(w * h * 4); for (let y = 0; y < h; y++) for (let x = 0; x < w; x++) { const v = fn(x, y), i = (y * w + x) * 4; a[i] = a[i + 1] = a[i + 2] = v; a[i + 3] = 255; } return a; }

test('still signature: block averages of grey', () => {
  const sig = Rules.stillSignature(rgbaOf(256, 144, () => 100), 256, 144);
  assert.strictEqual(sig.length, 64 * 36);
  assert.ok(sig.every((v) => v === 100));
  const half = Rules.stillSignature(rgbaOf(256, 144, (x) => (x < 128 ? 0 : 200)), 256, 144);
  assert.strictEqual(half[0], 0); assert.strictEqual(half[63], 200);
  assert.strictEqual(Rules.stillSignature(new Uint8Array(4), 1, 1), null);
});

test('still change: codec noise and a cursor are not a change, text and a new slide are', () => {
  const a = flat(120, 2304);
  const noisy = a.map((v, i) => v + (i % 2 ? 1 : -1));
  assert.strictEqual(Rules.sigChanged(a, noisy), false);
  const cursor = Uint8Array.from(a); cursor[500] = 255; cursor[501] = 0;     // two cells
  assert.strictEqual(Rules.sigChanged(a, cursor), false);
  const text = Uint8Array.from(a); for (let i = 0; i < 12; i++) text[i * 7] = 20;   // a typed line
  assert.strictEqual(Rules.sigChanged(a, text), true);
  assert.strictEqual(Rules.sigChanged(a, flat(135, 2304)), true);            // a different slide: mean 15
  assert.strictEqual(Rules.sigChanged(a, flat(121, 2304)), false);           // a mean of 1
  assert.strictEqual(Rules.sigChanged(a, flat(122, 2304)), true);            // a mean of 2
  assert.strictEqual(Rules.sigChanged(a, null), true);
});

test('still step: quiet for 500 ms captures once, a change starts over, never the same picture twice', () => {
  const a = flat(50, 2304), b = flat(200, 2304);
  let st = Rules.stillNew(), r;
  r = Rules.stillStep(st, a, 1000); assert.strictEqual(r.action, 'none'); st = r.state;
  r = Rules.stillStep(st, a, 1300); assert.strictEqual(r.action, 'none'); st = r.state;
  r = Rules.stillStep(st, a, 1499); assert.strictEqual(r.action, 'none'); st = r.state;
  r = Rules.stillStep(st, a, 1500); assert.strictEqual(r.action, 'capture'); st = r.state;
  r = Rules.stillStep(st, a, 2000); assert.strictEqual(r.action, 'none'); st = r.state;       // same picture: no second still
  r = Rules.stillStep(st, b, 2100); assert.strictEqual(r.action, 'none'); st = r.state;       // motion: starts over
  r = Rules.stillStep(st, b, 2700); assert.strictEqual(r.action, 'none', 'at most one still per 3 s'); st = r.state;
  r = Rules.stillStep(st, b, 4600); assert.strictEqual(r.action, 'capture');
});

test('still step: motion is the page\'s call, and a still is never sent twice for the same picture', () => {
  const a = flat(50, 2304), b = flat(200, 2304);
  let st = Rules.stillNew(), r;
  r = Rules.stillStep(st, a, 1000); st = r.state;
  r = Rules.stillStep(st, a, 1600); assert.strictEqual(r.action, 'capture'); st = r.state;
  r = Rules.stillStep(st, a, 1700); assert.strictEqual(r.action, 'none', 'nothing is shown until the send is done'); st = r.state;
  st = Rules.stillSent(st); assert.strictEqual(st.shown, true);
  r = Rules.stillStep(st, a, 5000); assert.strictEqual(r.action, 'none', 'the same still picture is not sent again'); st = r.state;
  r = Rules.stillStep(st, b, 5100); assert.strictEqual(r.action, 'motion', 'a change while a still is up'); st = r.state;
  r = Rules.stillStep(st, b, 5200); assert.strictEqual(r.action, 'none', 'motion is said once'); st = r.state;
  r = Rules.stillStep(st, a, 5300); assert.strictEqual(r.action, 'none'); st = r.state;                      // back to the old picture
  r = Rules.stillStep(st, a, 6000); assert.strictEqual(r.action, 'none', 'identical to the last sent still: not sent again'); st = r.state;
  r = Rules.stillStep(st, b, 6100); st = r.state;
  r = Rules.stillStep(st, b, 6700); assert.strictEqual(r.action, 'capture', 'a different quiet picture is sent'); st = r.state;
});

test('still step: no loop on a static screen over a minute', () => {
  const a = flat(80, 2304); let st = Rules.stillNew(), sends = 0, motions = 0;
  for (let t = 0; t < 60000; t += 100) {
    const r = Rules.stillStep(st, a, t); st = r.state;
    if (r.action === 'capture') { sends++; st = Rules.stillSent(st); }
    if (r.action === 'motion') motions++;
  }
  assert.deepStrictEqual([sends, motions], [1, 0]);
});

test('encoder settings: sharp text first (quality latency, variable bitrate), hardware first, realtime as the last resort', () => {
  const c = Rules.encoderConfigs(1670, 1080, 4.3e6, 30);
  assert.deepStrictEqual([c[0].latencyMode, c[0].bitrateMode, c[0].hardwareAcceleration, c[0].codec], ['quality', 'variable', 'prefer-hardware', 'avc1.64002A']);
  assert.strictEqual(c[1].latencyMode, 'realtime');
  assert.ok(c.every((x) => x.width === 1670 && x.height === 1080 && x.bitrate === 4.3e6 && x.framerate === 30));
  assert.strictEqual(c.length, 12);
});

test('a question dims the picture like the join card does, and both dim it once', () => {
  assert.deepStrictEqual([{}, { question: true }, { join: true }, { question: true, join: true }, { question: false, join: false }].map(Rules.dims), [false, true, true, true, false]);
});

test('an encoder that gives nothing back: other settings twice, then the media track', () => {
  assert.deepStrictEqual([1, 2, 3, 4].map(Rules.silentEncoder), ['next', 'next', 'track', 'track']);
  assert.ok(Rules.SILENT_MS * Rules.ENCODER_TRIES <= 5000, 'the room never waits long for a picture');
});

test('capture: small captures are called out, the timing message keeps only the marks it has', () => {
  assert.strictEqual(Rules.captureSmall(640, 413), true);
  assert.strictEqual(Rules.captureSmall(1280, 720), false);
  assert.strictEqual(Rules.captureSmall(1670, 1080), false);
  assert.strictEqual(Rules.captureSmall(0, 0), false);
  assert.deepStrictEqual(Rules.timingMessage({ knock: 120.4, allowed: 3000, hello: 9000.6, bogus: 1 }, { pair: 'host/host' }), { type: 'timing', ms: { knock: 120, allowed: 3000, hello: 9001 }, pair: 'host/host' });
});

test('still size, format and header', () => {
  assert.deepStrictEqual(Rules.stillSize(1920, 1080), { w: 1920, h: 1080 });
  assert.deepStrictEqual(Rules.stillSize(3840, 2160), { w: 1920, h: 1080 });
  assert.deepStrictEqual(Rules.stillSize(1280, 720), { w: 1280, h: 720 });   // never up
  assert.strictEqual(Rules.stillSize(0, 10), null);
  assert.strictEqual(Rules.stillFormat(300 * 1024).mime, 'image/png');
  assert.strictEqual(Rules.stillFormat(3 * 1024 * 1024).mime, 'image/png');
  const j = Rules.stillFormat(3 * 1024 * 1024 + 1); assert.strictEqual(j.mime, 'image/jpeg'); assert.strictEqual(j.quality, 0.95);
  assert.deepStrictEqual(Rules.stillHeader(3, 1920, 1080, 500, 'image/png'), { type: 'still', seq: 3, w: 1920, h: 1080, bytes: 500, mime: 'image/png' });
  assert.strictEqual(Rules.stillAllowed({ macStill: true, presenting: true, channelOpen: true, pathLive: true }), true);
  assert.strictEqual(Rules.stillAllowed({ macStill: false, presenting: true, channelOpen: true, pathLive: true }), false);
  assert.strictEqual(Rules.stillAllowed({ macStill: true, presenting: false, channelOpen: true, pathLive: true }), false);
});

// ---------- S17: the connection check
test('check verdict: thresholds', () => {
  assert.strictEqual(Rules.checkVerdict(6, 79), 'great');
  assert.strictEqual(Rules.checkVerdict(18, 12), 'great');
  assert.strictEqual(Rules.checkVerdict(6, 80), 'ok');        // rtt must be under 80
  assert.strictEqual(Rules.checkVerdict(5.9, 20), 'ok');
  assert.strictEqual(Rules.checkVerdict(2, 300), 'ok');       // 2 Mbps and 300 ms are still OK
  assert.strictEqual(Rules.checkVerdict(1.9, 20), 'weak');
  assert.strictEqual(Rules.checkVerdict(50, 301), 'weak');    // laggy is weak whatever the speed
  assert.match(Rules.checkWords('great'), /^Great connection — everything will look sharp$/);
  assert.match(Rules.checkWords('ok'), /^OK — the picture may be a little soft$/);
  assert.match(Rules.checkWords('weak'), /^Weak connection — move closer to the Wi-Fi, or join the Mac’s Wi-Fi$/);
});

test('check path: host to host is the same network, anything reflected is the internet', () => {
  assert.strictEqual(Rules.pathKind({ type: 'host', address: 'abc.local' }, { type: 'host', address: '192.168.1.5' }), 'same-network');
  assert.strictEqual(Rules.pathKind({ type: 'srflx' }, { type: 'host' }), 'internet');
  assert.strictEqual(Rules.pathKind({ type: 'host' }, { type: 'srflx' }), 'internet');
  assert.strictEqual(Rules.pathKind({ type: 'relay' }, { type: 'host' }), 'internet');
  assert.strictEqual(Rules.pathKind({ type: 'prflx' }, { type: 'host', address: '10.0.0.7' }), 'same-network');
  assert.strictEqual(Rules.pathKind({ type: 'prflx' }, { type: 'host', address: '203.0.113.9' }), 'internet');
  assert.strictEqual(Rules.pathKind(null, null), 'internet');
  assert.strictEqual(Rules.pathWords('same-network'), 'same Wi-Fi');
});

test('check numbers: median, Mbps, words and the message to the Mac', () => {
  assert.strictEqual(Rules.median([30, 10, 20]), 20);
  assert.strictEqual(Rules.median([10, 20, 30, 50]), 25);
  assert.strictEqual(Rules.median([]), 0);
  assert.strictEqual(Rules.mbpsOf(2_500_000, 1000), 20);
  assert.strictEqual(Rules.mbpsOf(1, 0), 0);
  assert.strictEqual(Rules.mbpsText(18.2), '18 Mbps');
  assert.strictEqual(Rules.mbpsText(4.24), '4.2 Mbps');
  const v = Rules.checkView(18.2, 12.4, 'same-network');
  assert.strictEqual(v.verdict, 'great'); assert.strictEqual(v.line, '18 Mbps up · 12 ms · same Wi-Fi');
  assert.deepStrictEqual(Rules.checkMessage(18.24, 12.4, 'internet'), { type: 'check', verdict: 'great', mbps: 18.2, rtt: 12, path: 'internet' });
});

// ---------- Present on the room screen (owner, 2026-12-15)

test('audience screen: the audience screen is another display than the tab, an external one first', () => {
  const laptop = { isPrimary: true, isInternal: true, width: 1512, height: 982 };
  const tv = { isPrimary: false, isInternal: false, width: 1920, height: 1080 };
  assert.strictEqual(Rules.pickRoomScreen([laptop, tv], 0), 1);
  assert.strictEqual(Rules.pickRoomScreen([tv, laptop], 1), 0);
  assert.strictEqual(Rules.pickRoomScreen([laptop], 0), -1);
  assert.strictEqual(Rules.pickRoomScreen([], 0), -1);
  const mon = { isPrimary: false, isInternal: false }, tv2 = { isPrimary: false, isInternal: false };
  assert.strictEqual(Rules.pickRoomScreen([laptop, mon, tv2], 0), 1);
  assert.strictEqual(Rules.pickRoomScreen([laptop, { isPrimary: true, isInternal: false }, { isPrimary: false, isInternal: true }], 0), 1);
});

// ---- the host's slide on the presenter's full screen (docs/specs/stage-webrtc.md, stage-mode.md S15)
test('host slide: messages are read strictly and anything else is ignored (old Mac, new Mac)', () => {
  const m = (o) => Rules.hostSlideMessage(o);
  assert.deepStrictEqual(m({ type: 'hostslide', id: 'AB-12_x' }), { kind: 'show', id: 'AB-12_x' });
  assert.deepStrictEqual(m({ type: 'hostslide', id: null }), { kind: 'clear' });
  assert.deepStrictEqual(m({ type: 'hostslide' }), { kind: 'clear' });
  assert.deepStrictEqual(m({ type: 'hostslide', id: '' }), { kind: 'clear' });
  assert.deepStrictEqual(m({ type: 'hostslideData', id: 'a1', mime: 'image/jpeg', size: 1234 }), { kind: 'data', id: 'a1', mime: 'image/jpeg', size: 1234 });
  for (const bad of [null, undefined, 5, 'x', {}, { type: 'overlay' }, { type: 'hostslide', id: 7 }, { type: 'hostslide', id: '<img>' },
    { type: 'hostslide', id: 'a'.repeat(65) }, { type: 'hostslideData', id: 'a', mime: 'text/html', size: 10 },
    { type: 'hostslideData', id: 'a', mime: 'image/png', size: 0 }, { type: 'hostslideData', id: 'a', mime: 'image/png', size: -3 },
    { type: 'hostslideData', id: 'a', mime: 'image/png', size: Rules.HOST_SLIDE.maxBytes + 1 }, { type: 'hostslideData', id: 'a', mime: 'image/png' }]) {
    assert.strictEqual(m(bad), null, JSON.stringify(bad));
  }
});

test('host slide: the page asks for a picture only when it has neither the picture nor the request in flight', () => {
  assert.strictEqual(Rules.hostSlideNeeds('a', ['b', 'c'], null), true);
  assert.strictEqual(Rules.hostSlideNeeds('a', ['a', 'c'], null), false);
  assert.strictEqual(Rules.hostSlideNeeds('a', [], 'a'), false);
  assert.strictEqual(Rules.hostSlideNeeds('a', [], 'b'), true);   // another one was coming: this one is the newest wish
  assert.deepStrictEqual(Rules.hostSlideAsk('a'), { type: 'hostslideNeed', id: 'a' });
});

test('host slide: chunks assemble; the last request wins and a half-sent old picture never shows', () => {
  let r = Rules.hostSlideBegin({ kind: 'data', id: 'a', mime: 'image/png', size: 100 });
  let s = Rules.hostSlideChunk(r, 60); assert.strictEqual(s.done, false); r = s.recv;
  s = Rules.hostSlideChunk(r, 40); assert.strictEqual(s.done, true); assert.strictEqual(s.recv.got, 100);
  assert.strictEqual(Rules.hostSlideChunk(null, 10).done, false);                 // chunks with no header are dropped
  assert.strictEqual(Rules.hostSlideChunk(r, 500).bad, true);                     // more than promised: abandoned
  // shown only when it is the one wanted now
  assert.strictEqual(Rules.hostSlideShows('a', 'a'), true);
  assert.strictEqual(Rules.hostSlideShows('b', 'a'), false);
  assert.strictEqual(Rules.hostSlideShows(null, 'a'), false);
  // a new header while one is half done replaces it (nothing of the old one is kept)
  const r2 = Rules.hostSlideBegin({ kind: 'data', id: 'b', mime: 'image/jpeg', size: 10 });
  assert.strictEqual(r2.id, 'b'); assert.strictEqual(r2.got, 0);
});

test('host slide: a few pictures are kept, the least recently used one goes', () => {
  let keys = [];
  for (const id of ['a', 'b', 'c', 'd']) keys = Rules.hostSlideCache(keys, id).keys;
  assert.deepStrictEqual(keys, ['a', 'b', 'c', 'd']);
  let r = Rules.hostSlideCache(keys, 'a'); assert.deepStrictEqual(r.keys, ['b', 'c', 'd', 'a']); assert.deepStrictEqual(r.evict, []);
  r = Rules.hostSlideCache(r.keys, 'e'); assert.deepStrictEqual(r.keys, ['c', 'd', 'a', 'e']); assert.deepStrictEqual(r.evict, ['b']);
  assert.strictEqual(Rules.HOST_SLIDE.keep, 4);
});

test('host slide: where it shows - full bleed on the room picture, inside the page on Ready to present, nowhere before connecting', () => {
  assert.strictEqual(Rules.hostSlidePlace('room'), 'stage');
  assert.strictEqual(Rules.hostSlidePlace('ready'), 'inline');
  for (const s of ['code', 'knock', 'connect', 'nonsense', 'start', 'deck', 'web', 'tab', 'live']) assert.strictEqual(Rules.hostSlidePlace(s), 'hidden', s);
  assert.strictEqual(Rules.HOST_SLIDE.caption, 'Showing a slide from the host');
});

test('host slide: a short cross-fade, a plain swap with reduced motion', () => {
  assert.strictEqual(Rules.hostSlideFade(false), Rules.HOST_SLIDE.fadeMs);
  assert.strictEqual(Rules.hostSlideFade(true), 0);
  assert.ok(Rules.HOST_SLIDE.fadeMs > 0 && Rules.HOST_SLIDE.fadeMs <= 300);
});

test('host slide: the page says once it understands the slide (so an old page is never sent one)', () => {
  assert.deepStrictEqual(Rules.hostSlideFeatures(), { type: 'features', hostSlide: true });
});

test('host slide: a "show" for another picture drops a half-received one (the Mac cut it), the same one keeps it', () => {
  assert.strictEqual(Rules.hostSlideKeepsReceiving({ id: 'a' }, 'a'), true);
  assert.strictEqual(Rules.hostSlideKeepsReceiving({ id: 'a' }, 'b'), false);
  assert.strictEqual(Rules.hostSlideKeepsReceiving(null, 'a'), false);
});

test('rules: a whole screen that arrives small is asked for again, twice, then left alone; only windows and tabs are "small windows"', () => {
  assert.deepStrictEqual(Rules.screenCaptureSize(1496, 966, 2), { w: 1673, h: 1080 });
  assert.deepStrictEqual(Rules.screenCaptureSize(1280, 720, 1), { w: 1280, h: 720 }, 'never scaled up');
  assert.strictEqual(Rules.screenCaptureSize(0, 0, 2), null);
  const base = { surface: 'monitor', screenW: 1496, screenH: 966, dpr: 2, capH: 412 };
  assert.deepStrictEqual(Rules.regrab({ ...base, capW: 640, tries: 0 }), { action: 'ask', size: { w: 1673, h: 1080 } });
  assert.strictEqual(Rules.regrab({ ...base, capW: 640, tries: 1 }).action, 'ask');
  assert.strictEqual(Rules.regrab({ ...base, capW: 640, tries: 2 }).action, 'giveUp');
  assert.strictEqual(Rules.regrab({ ...base, capW: 1496, capH: 966, tries: 0 }).action, 'ok', 'the first session was fine');
  assert.strictEqual(Rules.regrab({ ...base, surface: 'window', capW: 640, tries: 0 }).action, 'ok', 'a small window is the window\'s own size');
  assert.strictEqual(Rules.regrab({ ...base, surface: '', capW: 640, tries: 0 }).action, 'ok');
  assert.deepStrictEqual(Rules.regrabConstraints({ w: 1673, h: 1080 }, 30), { frameRate: { ideal: 30, max: 30 }, width: { ideal: 1673 }, height: { ideal: 1080 } });
});

test('room capture: asked at the screen pixels, no 1080p cap, falls back without a reading', () => {
  const v = Rules.roomCaptureVideo({ width: 1512, height: 982, dpr: 2 });
  assert.equal(v.width.ideal, 3024); assert.equal(v.height.ideal, 1964);
  assert.equal(v.width.max, undefined); assert.equal(v.height.max, undefined);
  assert.equal(Rules.roomCaptureVideo({ width: 1280, height: 720, dpr: 1 }).width.ideal, 1920);
  assert.deepEqual(Rules.roomCaptureVideo(null), Rules.captureVideo());
  assert.equal(Rules.shareOptions({ width: 1512, height: 982, dpr: 2 }).video.width.ideal, 3024);
  assert.equal(Rules.shareOptions({ width: 1512, height: 982, dpr: 2 }).video.displaySurface, 'monitor');
  assert.equal(Rules.shareOptions().video.width.max, 1920);
});

test('the one way to present: the page, the shell and the bootstrap carry no link, own-tab, screen-share or upload path', () => {
  const fs = require('node:fs'), path = require('node:path');
  const dir = path.join(__dirname, '../../short-link/site/present');
  const html = fs.readFileSync(path.join(dir, 'shell.html'), 'utf8'), js = fs.readFileSync(path.join(dir, 'present.js'), 'utf8'), css = fs.readFileSync(path.join(dir, 'present.css'), 'utf8');
  for (const id of ['pickBtn', 'linkOpen', 'linkForm', 'screenBtn', 'startGate', 'tab', 'live', 'drop', 'file', 'frame', 'deck', 'resume']) assert.ok(!html.includes('id="' + id + '"'), id);
  assert.ok(!/Choose what to present|Present a link|Upload slides/.test(html));
  for (const word of ['beginShare', 'shareOwnTab', 'showTabScreen', 'openDeckTab', 'startSavedPdf', 'uploadPdf', 'prepareZipDeck', 'checkLink', 'serviceWorker', '/link"']) assert.ok(!js.includes(word), word);
  assert.strictEqual((js.match(/getDisplayMedia\(/g) || []).length, 1, 'one capture call, from the Share window click');
  assert.match(js, /el\.stepBtn\.addEventListener\("click"/);
  assert.ok(!/\.choice|\.linkform|\.steps2|\.gatebox/.test(css));
  // index.html still loads unzip.js, so that file stays (an empty one).
  const boot = fs.readFileSync(path.join(dir, 'index.html'), 'utf8');
  for (const f of ['shell.html', 'present.css', 'rules.js', 'unzip.js', 'present.js']) { assert.ok(boot.includes('/present/' + f), f); assert.ok(fs.existsSync(path.join(dir, f)), f); }
  assert.ok(!fs.existsSync(path.join(dir, 'deck')), 'the deck service worker is gone');
  assert.ok(!/function|=>/.test(fs.readFileSync(path.join(dir, 'unzip.js'), 'utf8').replace(/\/\/.*$/gm, '')), 'unzip.js is an empty file now');
});

// ---- the motion of the room-screen cards (rules.js "Motion of the room-screen cards")
const { encode: qrEncode } = require('../../short-link/site/ask/qrencode.js');
const qrMatrix = (text) => { const q = qrEncode(text); const dark = new Uint8Array(q.size * q.size); for (let y = 0; y < q.size; y++) for (let x = 0; x < q.size; x++) dark[y * q.size + x] = q.get(x, y) ? 1 : 0; return { n: q.size, dark }; };

test('the page is never empty while it loads: the mark is in the first file, and every script is asked for at once', () => {
  const fs = require('node:fs'), path = require('node:path');
  const dir = path.join(__dirname, '..', '..', 'short-link', 'site', 'present');
  const boot = fs.readFileSync(path.join(dir, 'index.html'), 'utf8'), js = fs.readFileSync(path.join(dir, 'present.js'), 'utf8');
  assert.match(boot, /<div id="boot-load" class="grload"/);
  const own = [...js.slice(0, js.indexOf('function main()')).matchAll(/"(\/(?:shared|present)\/[a-z-]+\.js)":/g)].map((m) => m[1]);
  assert.ok(own.length >= 7);
  const ahead = boot.slice(boot.indexOf('ahead("style"'), boot.indexOf('fetch("/present/shell.html"'));
  for (const f of [...own, '/present/rules.js', '/present/present.js', '/present/present.css']) assert.ok(ahead.includes('"' + f + '"'), f + ' is fetched ahead');
  assert.match(js, /which !== "hand"\) bootDone\(\)/);
});

test('motion: what a change needs is in, switch, out or none', () => {
  const k = (t) => Rules.cardKey('question', t === null ? null : { text: t, name: 'A' });
  assert.deepStrictEqual([[null, null], [null, 'x'], ['x', null], ['x', 'x'], ['x', 'y']].map(([a, b]) => Rules.cardTransition(a === null ? null : k(a), b === null ? null : k(b))), ['none', 'in', 'out', 'none', 'switch']);
  assert.notStrictEqual(Rules.cardKey('question', { text: 'a', name: 'x' }), Rules.cardKey('question', { text: 'a', name: 'y' }));
  assert.strictEqual(Rules.cardKey('join', null), null);
});

test('motion: question plans: in ~0.9 s, switch ~1 s, out 260 ms, reduced is a 150 ms fade', () => {
  const inn = Rules.questionPlan('in', 3, false);
  assert.strictEqual(inn.card.ms, 560); assert.strictEqual(inn.card.rise, 24);
  assert.ok(inn.bar.delay >= 200 && inn.bar.delay < inn.lines[0].delay);
  assert.deepStrictEqual(inn.lines.map((l) => l.delay - inn.lines[0].delay), [0, 90, 180]);
  assert.ok(inn.lines.every((l) => l.ms === 380 && l.rise === 4));
  assert.ok(inn.name.delay >= inn.lines[2].delay && inn.name.ms === 200);
  assert.ok(inn.total >= 850 && inn.total <= 1000, 'in total ' + inn.total);
  assert.strictEqual(Rules.questionPlan('in', 20, false).lines.length, 6);   // the card shows at most six lines
  const out = Rules.questionPlan('switchOut', 0, false), sw = Rules.questionPlan('switchIn', 3, false);
  assert.strictEqual(out.text.ms, 220); assert.strictEqual(sw.height.ms, 340);
  const sTotal = out.total + sw.total; assert.ok(sTotal >= 900 && sTotal <= 1100, 'switch total ' + sTotal);
  assert.deepStrictEqual(Rules.questionPlan('out', 0, false), { ms: 260, drop: 8 });   // (it leaves upward)
  assert.deepStrictEqual(Rules.questionPlan('out', 0, true), { ms: 150, drop: 0 });
  const r = Rules.questionPlan('in', 3, true); assert.strictEqual(r.card.rise, 0); assert.strictEqual(r.lines.length, 0); assert.strictEqual(r.bar, null);
  assert.strictEqual(Rules.questionPlan('switchIn', 3, true).height, null);
  assert.strictEqual(Rules.questionPlan('in', 2, false, 80).card.delay, 80);   // a question that waits for the join card to settle
});

test('motion: the hop: 24 px low, one overshoot of 6 px, lands on 0; fades in early; squash is subtle', () => {
  assert.deepStrictEqual(Rules.cardHop(0), { y: -24, sy: 1, a: 0 });   // it comes from above
  assert.deepStrictEqual(Rules.cardHop(1), { y: 0, sy: 1, a: 1 });
  assert.ok(Math.abs(Rules.cardHop(.6).y - 6) < 1e-9);
  let max = -99, maxAt = 0, crossings = 0, prev = Rules.cardHop(0).y, minSy = 1;
  for (let i = 1; i <= 560; i++) { const h = Rules.cardHop(i / 560); if (h.y > max) { max = h.y; maxAt = i / 560; } if ((prev > 0) !== (h.y > 0) && h.y !== 0) crossings++; prev = h.y; minSy = Math.min(minSy, h.sy); assert.ok(h.a >= 0 && h.a <= 1); }
  assert.ok(Math.abs(max - 6) < .2 && Math.abs(maxAt - .6) < .02); assert.strictEqual(crossings, 1);   // one overshoot only
  assert.ok(minSy >= .995 && minSy < 1); assert.strictEqual(Rules.cardHop(.4).a, 1);
  assert.strictEqual(Rules.CARD_HOP.ms, Rules.CARD_MOTION.question.in.ms);
});

test('motion: a line unveils left to right behind a feathered edge, rising 4 px', () => {
  const a = Rules.lineReveal(0), b = Rules.lineReveal(.5), c = Rules.lineReveal(1);
  assert.deepStrictEqual([a.edge, a.rise], [0, 4]); assert.ok(b.edge > 0 && b.edge < c.edge && b.rise < 4);
  assert.strictEqual(c.edge, 1 + Rules.REVEAL.feather); assert.strictEqual(c.rise, 0);
  const l = (n) => Array.from({ length: n }, (_, i) => [i]);
  assert.strictEqual(Rules.foldLines(l(3)).length, 3);
  const f = Rules.foldLines(l(9)); assert.strictEqual(f.length, 6); assert.strictEqual(f[5].length, 4);
});

test('motion: layouts: a lone question at the top, wide, a lone join card centred, both side by side', () => {
  assert.deepStrictEqual(Rules.cardLayout({}), { question: null, join: null, scrim: 0 });
  assert.deepStrictEqual(Rules.cardLayout({ question: true }).question, { x: 18, w: 64, top: 3 });
  const j = Rules.cardLayout({ join: true }); assert.strictEqual(j.join.anchor, 'center'); assert.strictEqual(j.join.x + j.join.w / 2, 50); assert.strictEqual(j.join.scale, 1);
  const b = Rules.cardLayout({ question: true, join: true });
  assert.strictEqual(b.question.x, 3); assert.strictEqual(b.join.anchor, 'bottom'); assert.strictEqual(b.question.top, 3); assert.ok(b.join.bottom > 0);
  assert.ok(b.question.x + b.question.w < b.join.x, 'no overlap'); assert.ok(b.join.x + b.join.w <= 100 - b.question.x + 1e-9, 'equal margins');
  assert.ok(Math.abs(b.join.w - 32 * b.join.scale) < 1e-9);   // the panel is the lone card, scaled
  assert.ok(b.scrim < j.scrim && b.scrim > 0);
  assert.ok(Rules.layoutMoved(j.join, b.join) && !Rules.layoutMoved(j.join, Rules.cardLayout({ join: true }).join) && !Rules.layoutMoved(null, b.join));
  assert.strictEqual(Rules.glidePlan(false).ms, 320); assert.strictEqual(Rules.glidePlan(true).crossfade, true);
});

test('motion: join plan: 1.2 to 1.8 s alone, quicker (0.65) in the side panel, reduced is a plain fade with the QR whole', () => {
  const lone = Rules.joinPlan(false, false), quick = Rules.joinPlan(false, true);
  assert.strictEqual(Rules.joinPlan.length, 2, 'no variant any more');
  assert.ok(lone.total >= 1200 && lone.total <= 1800, 'lone ' + lone.total); assert.ok(quick.total < lone.total && quick.total >= 700 && quick.total <= 1200, 'quick ' + quick.total);
  assert.ok(Math.abs(quick.qr.total / lone.qr.total - .65) < 1e-9); assert.ok(quick.digits.each < lone.digits.each && quick.digits.rolls === lone.digits.rolls);
  assert.ok(Math.abs(quick.qr.gap - lone.qr.gap) < 1e-12 && quick.qr.shade === lone.qr.shade, 'shape numbers are never scaled');
  assert.ok(lone.digits.total <= lone.qr.total + 400, 'the digits follow the QR closely');
  assert.strictEqual(Rules.joinPlan(true, false).qr, null); assert.strictEqual(Rules.joinPlan(true, false).card.ms, 150); assert.strictEqual(Rules.joinPlan(true, true).digits, null);
  assert.strictEqual(lone.out.ms, 250); assert.deepStrictEqual([lone.qr.total, lone.qrStart, lone.digits.start, lone.addr.start, lone.card.ms], [1300, 80, 800, 1000, 480]);
  assert.strictEqual(Rules.QR_VARIANTS, undefined); assert.strictEqual(Rules.EASE.back, undefined);
});

test('motion: qr grid size from the finder pattern', () => {
  assert.strictEqual(Rules.qrGridSize(29 * 12, 7 * 12), 29); assert.strictEqual(Rules.qrGridSize(21, 7), 21);
  assert.strictEqual(Rules.qrGridSize(100, 0), 0); assert.strictEqual(Rules.qrGridSize(23, 7), 0);
});

// "settled" = a dark module drawn exactly as in the real code
const settled = (f, i) => f.a[i] === 1 && f.sx[i] === 1 && f.sy[i] === 1 && f.face[i] === 1 && f.shade[i] === 0;
test('motion: QR entrance (flip board): deterministic, starts empty, ends on the true QR', () => {
  const m = qrMatrix('https://greenroom.onslate.in/ask/483920'), seed = Rules.seedOf('483920'), T = Rules.joinPlan(false, false).qr, n = m.n, k = n * n;
  assert.strictEqual(Rules.seedOf('483920'), Rules.seedOf('483920')); assert.notStrictEqual(Rules.seedOf('483920'), Rules.seedOf('483921'));
  const f = (t, out) => Rules.qrFrame(m, seed, t, T, out), snap = (fr) => JSON.stringify(['on', 'a', 'sx', 'sy', 'face', 'shade'].map((p) => Array.from(fr[p])));
  // before 0: nothing; at 0: nothing whole yet
  assert.ok(Array.from(f(-1).a).every((a) => a === 0));
  { const z = f(0); let whole = 0; for (let i = 0; i < k; i++) if (m.dark[i] && settled(z, i)) whole++; assert.strictEqual(whole, 0, 'nothing whole at 0'); assert.ok(!z.done); }
  // pure: the same inputs, the same picture (also with a reused buffer, dirty from another time)
  for (const t of [150, 400, 700, 1000, T.total - 10]) assert.strictEqual(snap(f(t)), snap(f(t)), 'at ' + t);
  const buf = Rules.qrBuffers(n); f(900, buf); f(50, buf); assert.strictEqual(snap(f(700, buf)), snap(f(700)));
  assert.notStrictEqual(snap(Rules.qrFrame(m, Rules.seedOf('111111'), 400, T)), snap(f(400)), 'the seed matters');
  // the end: exactly the real code, whole; nothing is drawn where the code is light
  const e = f(T.total); assert.ok(e.done && !f(T.total - 1).done && f(T.total + 500).done);
  assert.deepStrictEqual(Array.from(e.on), Array.from(m.dark));
  for (let i = 0; i < k; i++) { if (m.dark[i]) assert.ok(settled(e, i), 'module ' + i); else assert.strictEqual(e.a[i], 0); }
  // always sane
  for (let t = 0; t <= T.total; t += 37) {
    const fr = f(t); for (let i = 0; i < k; i++) { assert.ok(fr.a[i] >= 0 && fr.a[i] <= 1 + 1e-6 && Number.isFinite(fr.sx[i] + fr.sy[i]) && fr.sx[i] >= 0 && fr.sy[i] >= 0, t + ' ' + i); assert.ok(fr.shade[i] >= 0 && fr.shade[i] <= 1); }
  }
  // it takes time: part-way through, some modules are whole and some are not
  const mid = f(T.total * .6); let whole = 0, dark = 0; for (let i = 0; i < k; i++) if (m.dark[i]) { dark++; if (settled(mid, i)) whole++; }
  assert.ok(whole > 0 && whole < dark, 'mid-way ' + whole + '/' + dark);
  // the quick one has the same shape, sooner
  const Q = Rules.joinPlan(false, true).qr; { const qa = Rules.qrFrame(m, seed, Q.total * .6, Q), la = f(T.total * .6); for (const p of ['a', 'sx', 'sy']) for (let i = 0; i < k; i++) assert.ok(Math.abs(qa[p][i] - la[p][i]) < 1e-3, p + ' ' + i); }
});
test('motion: flap: a pale tile board, each tile flips (scaleY through 0) to its true colour, diagonal cascade', () => {
  const m = qrMatrix('https://greenroom.onslate.in/ask/483920'), seed = Rules.seedOf('483920'), T = Rules.joinPlan(false, false).qr, n = m.n;
  const board = Rules.qrFrame(m, seed, T.flipStart - 5, T); assert.ok(Array.from(board.face).every((v) => v === 0) && Math.abs(board.sx[0] - T.gap) < 1e-6 && board.a[0] > .5, 'a board of pale back faces, with gaps');
  const flipAt = (x, y) => { for (let t = 0; t < T.total; t += 4) if (Rules.qrFrame(m, seed, t, T).face[y * n + x] === 1) return t; return Infinity; };
  assert.ok(flipAt(0, 0) < flipAt(n - 1, n - 1) - 400 && Math.abs(flipAt(n - 1, 0) - flipAt(0, n - 1)) < 250, 'top-left first, bottom-right last');
  // mid-flip a tile is thin and shaded
  let thin = 0; for (let t = 0; t < T.total; t += 8) { const f = Rules.qrFrame(m, seed, t, T); for (let i = 0; i < n * n; i++) if (f.sy[i] < .3) { thin++; assert.ok(f.shade[i] > .15 && f.shade[i] <= T.shade); } }
  assert.ok(thin > 50);
});

test('motion: the digits flip like a split-flap, left to right, whole at the end', () => {
  const seed = Rules.seedOf('483920'), g = '483 920', D = Rules.joinPlan(false, false).digits;
  const empty = Rules.digitFrame(g, seed, 0, D); assert.strictEqual(empty.length, 6); assert.ok(empty.every((e) => e.a === 0));
  const part = Rules.digitFrame(g, seed, D.start + D.each * 2 + D.ms * .5, D); assert.ok(part[0].a > 0 && part[5].a === 0, 'left to right');
  assert.deepStrictEqual(Rules.digitFrame(g, seed, D.start + D.each * 2 + D.ms * .5, D), part);
  assert.deepStrictEqual(Rules.digitFrame(g, seed, D.total, D), ['4', '8', '3', '9', '2', '0'].map((ch) => ({ ch, a: 1, sy: 1 })));
  const seen = new Set();
  for (let t = D.start; t < D.start + D.ms; t += 6) { const e = Rules.digitFrame(g, seed, t, D)[0]; seen.add(e.ch); assert.ok(/^\d$/.test(e.ch)); if (e.sy < .5) assert.ok(e.a < 1); }
  assert.ok(seen.size >= 2, 'rolls through other digits'); assert.ok(Array.from({ length: 50 }, (_, i) => Rules.digitFrame(g, seed, D.start + i * 6, D)[0].sy).some((s) => s < .2), 'goes edge-on');
});

// ---------- The guided set-up (owner, 2026-12-17)

const ready = { canCapture: true, hasScreenDetails: true, isExtended: true, permission: 'granted', shared: true, surface: 'monitor', fullscreen: true, currentIsInternal: false };

test('set-up: one step at a time, in order, and steps already satisfied are skipped', () => {
  const step = (o) => Rules.setupStep({ ...ready, ...o });
  assert.strictEqual(step({ canCapture: false }), 'laptop');                       // a phone or tablet
  assert.strictEqual(step({ hasScreenDetails: false }), 'browser');                // Safari, Firefox
  assert.strictEqual(step({ isExtended: false }), 'extend');                       // mirrored or unplugged: one step
  assert.strictEqual(step({ isExtended: undefined }), 'extend');
  assert.strictEqual(step({ permission: 'prompt' }), 'allow');
  assert.strictEqual(step({ permission: 'denied' }), 'allow');
  assert.strictEqual(step({ shared: false, surface: '' }), 'share');
  assert.strictEqual(step({ shared: true, surface: 'window' }), 'share', 'only a whole screen counts as shared');
  assert.strictEqual(step({ fullscreen: false }), 'go');
  assert.strictEqual(step({}), 'live');
  // from nothing to live: each satisfied step moves on, extended and permission already given skip straight ahead
  assert.strictEqual(step({ isExtended: true, permission: 'granted', shared: false, surface: '', fullscreen: false }), 'share');
});

test('set-up: the audience screen is told by isInternal, then by size, and asked once when the sizes are equal', () => {
  assert.strictEqual(Rules.bigScreenVerdict({ currentIsInternal: false }), 'yes');
  assert.strictEqual(Rules.bigScreenVerdict({ currentIsInternal: true }), 'no');
  assert.strictEqual(Rules.bigScreenVerdict({ currentIsInternal: undefined, sameSize: false, currentIsTarget: true }), 'yes');
  assert.strictEqual(Rules.bigScreenVerdict({ currentIsInternal: undefined, sameSize: false, currentIsTarget: false }), 'no');
  assert.strictEqual(Rules.bigScreenVerdict({ currentIsInternal: undefined, sameSize: true }), 'ask');
  const step = (o) => Rules.setupStep({ ...ready, ...o });
  assert.strictEqual(step({ currentIsInternal: undefined, sameSize: true }), 'confirm');
  assert.strictEqual(step({ currentIsInternal: undefined, sameSize: true, asked: 'yes' }), 'live', 'asked once');
  assert.strictEqual(step({ currentIsInternal: true }), 'go', 'full screen on the laptop is not the audience screen');
  assert.strictEqual(step({ currentIsInternal: true, wasLive: true }), 'go');
  assert.strictEqual(step({ fullscreen: false, wasLive: true }), 'go', 'we cannot know why it left: the Go step again');
  assert.strictEqual(Rules.sameSize({ width: 1920, height: 1080 }, { width: 1920, height: 1080 }), true);
  assert.strictEqual(Rules.sameSize({ width: 1920, height: 1080 }, { width: 2560, height: 1440 }), false);
  assert.strictEqual(Rules.sameSize(null, { width: 1, height: 1 }), false);
});

test('set-up: the target screen is an external one that is not this one, and a refused one is tried last', () => {
  const laptop = { isPrimary: true, isInternal: true }, tv = { isPrimary: false, isInternal: false }, tv2 = { isPrimary: false, isInternal: false };
  assert.strictEqual(Rules.pickRoomScreen([laptop, tv], 0, []), 1);
  assert.strictEqual(Rules.pickRoomScreen([laptop, tv, tv2], 0, [1]), 2, 'No tries the other screen');
  assert.strictEqual(Rules.pickRoomScreen([laptop, tv], 1, [1]), 0, 'two screens: the other one');
  assert.strictEqual(Rules.pickRoomScreen([laptop, tv], 0, [1]), 1, 'nothing else left: the tried one again');
  assert.strictEqual(Rules.pickRoomScreen([laptop], 0, []), -1);
});

test('set-up: the words of each step, the platform hint and the indicator', () => {
  const t = (step, ctx) => Rules.stepView(step, ctx);
  assert.strictEqual(t('browser').title, 'Open this in Ulaa, Chrome or Edge');
  assert.strictEqual(t('browser').button, 'Copy link');
  assert.match(t('browser').line, /Ulaa, Chrome and Edge/); assert.match(t('browser').line, /Brave/);
  assert.match(t('extend', { platform: 'mac' }).line, /System Settings \u203A Displays and choose Extended/);
  assert.match(t('extend', { platform: 'windows' }).line, /Win\+P and choose Extend/);
  assert.match(t('extend', { platform: 'other' }).line, /display settings/);
  assert.strictEqual(t('allow').button, 'Allow screens'); assert.match(t('extend').title, /extended display/); assert.strictEqual(t('go').title, 'Put Greenroom on the audience screen');
  assert.strictEqual(t('keynote').title, '');
  assert.strictEqual(t('share').button, 'Share screen');
  assert.strictEqual(t('go').button, 'Go');
  assert.deepStrictEqual([t('confirm').title, t('confirm').button, t('confirm').no], ['Is the slide on the audience screen?', 'Yes', 'No']);
  assert.strictEqual(t('live').title, 'You\u2019re live');
  assert.match(t('laptop').line, /laptop/);
  assert.strictEqual(Rules.platformOf('macOS', ''), 'mac');
  assert.strictEqual(Rules.platformOf('Windows', ''), 'windows');
  assert.strictEqual(Rules.platformOf('Linux', 'Windows'), 'linux');
  assert.strictEqual(Rules.platformOf('', 'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7)'), 'mac');
  assert.strictEqual(Rules.platformOf(undefined, 'Mozilla/5.0 (Windows NT 10.0)'), 'windows');
  assert.strictEqual(Rules.platformOf(undefined, 'Mozilla/5.0 (X11; Linux)'), 'linux');
  assert.deepStrictEqual(Rules.stepIndicator('allow').map((i) => i.state), ['done', 'now', 'todo', 'todo']);
  assert.deepStrictEqual(Rules.stepIndicator('live').map((i) => i.state), ['done', 'done', 'done', 'done']);
  assert.deepStrictEqual(Rules.stepIndicator('confirm').map((i) => i.state), ['done', 'done', 'done', 'now']);
  assert.deepStrictEqual(Rules.stepIndicator('browser'), []);
});

test('set-up: the share asks for the whole laptop screen only, and anything else is turned down after the pick', () => {
  const o = Rules.shareOptions({ width: 1512, height: 982, dpr: 2 });
  assert.strictEqual(o.video.displaySurface, 'monitor');
  assert.strictEqual(o.monitorTypeSurfaces, 'include');
  assert.strictEqual(o.selfBrowserSurface, 'exclude');
  assert.strictEqual(o.surfaceSwitching, 'exclude');
  assert.strictEqual(o.audio, false);
  const laptop = { isInternal: true, width: 1512, height: 982 }, tv = { isInternal: false, width: 1920, height: 1080 };
  const v = (surface, w, h) => Rules.shareVerdict({ surface, settings: { width: w, height: h }, screens: [laptop, tv], dpr: 2 });
  assert.strictEqual(v('monitor', 3024, 1964).ok, true, 'the laptop screen');
  for (const bad of ['window', 'browser', undefined, '']) { const r = v(bad, 3024, 1964); assert.strictEqual(r.ok, false, String(bad)); assert.strictEqual(r.note, 'Pick your laptop screen'); assert.strictEqual(r.again, 'Share again'); }
  const big = v('monitor', 1920, 1080);
  assert.strictEqual(big.ok, false); assert.match(big.note, /audience screen/); assert.strictEqual(big.again, 'Share again');
  assert.strictEqual(Rules.shareVerdict({ surface: 'monitor', settings: { width: 1920, height: 1080 }, screens: [laptop, { isInternal: false, width: 1920, height: 1080 }, { isInternal: true, width: 1920, height: 1080 }], dpr: 1 }).ok, true, 'cannot be told by size: accepted');
});

test('set-up: the Mac is told when the audience screen loses the slides and when it is back, once per change', () => {
  assert.strictEqual(Rules.roomState({ hidden: false, fullscreen: true, onBig: true }), 'ok');
  assert.strictEqual(Rules.roomState({ hidden: true, fullscreen: true, onBig: true }), 'lost');
  assert.strictEqual(Rules.roomState({ hidden: false, fullscreen: false, onBig: true }), 'lost');
  assert.strictEqual(Rules.roomState({ hidden: false, fullscreen: true, onBig: false }), 'lost');
  assert.deepStrictEqual(Rules.roomMessage('lost'), { type: 'room', state: 'lost' });
  assert.deepStrictEqual(Rules.roomMessage('ok'), { type: 'room', state: 'ok' });
  assert.strictEqual(Rules.roomMessage('x'), null);
  assert.deepStrictEqual(Rules.roomTransition('ok', 'lost'), { type: 'room', state: 'lost' });
  assert.deepStrictEqual(Rules.roomTransition('lost', 'ok'), { type: 'room', state: 'ok' });
  assert.strictEqual(Rules.roomTransition('ok', 'ok'), null);
  assert.strictEqual(Rules.shareKindFor({ type: 'room', state: 'lost' }, 'room'), null, 'a room message is not a share change');
});

test('set-up: the page, the shell and the css carry the steps, and nothing previews the share on the laptop', () => {
  const fs = require('node:fs'), path = require('node:path');
  const dir = path.join(__dirname, '../../short-link/site/present');
  const html = fs.readFileSync(path.join(dir, 'shell.html'), 'utf8'), js = fs.readFileSync(path.join(dir, 'present.js'), 'utf8'), css = fs.readFileSync(path.join(dir, 'present.css'), 'utf8');
  for (const id of ['ready', 'readyTitle', 'readyLine', 'pic', 'steps', 'stepBtn', 'stepNo', 'check', 'errorAgain', 'leaveBtn', 'room', 'roomVideo', 'stage']) assert.ok(html.includes('id="' + id + '"'), id);
  assert.ok(!/data-pic=|<svg class="art|s3d|isoG/.test(html), 'the guide has one look: the pictures are WebP files shown by pictures.js');
  const pics = fs.readFileSync(path.join(dir, 'pictures.js'), 'utf8');
  for (const step of ['browser', 'extend', 'allow', 'share', 'go', 'confirm', 'lost', 'live']) assert.match(pics, new RegExp(step + ': \\['), 'a picture for ' + step);
  for (const f of fs.readdirSync(path.join(dir, 'img'))) assert.ok(fs.statSync(path.join(dir, 'img', f)).size < 120 * 1024, f + ' under 120 KB');
  for (const f of ['stage-line.js', 'stage3d.js', 'stage3d.html', 'vendor', 'render-simple.html']) assert.ok(!fs.existsSync(path.join(dir, f)), f + ' does not ship');
  for (const gone of ['roomProbe', 'roomGate', 'roomPut', 'controls', 'fsBtn', 'safariScreenHint']) assert.ok(!html.includes('id="' + gone + '"'), gone);
  assert.match(js, /requestFullscreen\(opts\)/);
  assert.match(js, /getScreenDetails/);
  assert.match(js, /Rules\.shareOptions/);
  assert.match(js, /demo-setup/);
  assert.match(css, /#stage:not\(:fullscreen\)[^}]*visibility: hidden/, 'the laptop never shows the picture');
  assert.match(css, /@media \(prefers-reduced-motion: no-preference\)[^@]*\.ss-b \{ animation/, 'the A to B change only runs without reduced motion');
  assert.ok(!/roomProbe|probeVerdict/.test(js));
});

test('slide room: the slide scales into the space below the question card at the top, aspect kept, never under the card', () => {
  const top = Rules.CARD_LAYOUT.question.top, gap = Rules.SLIDE_ROOM.gap;
  assert.deepStrictEqual(Rules.slideRoom(.2, 0), { scale: 1, y: 0 });
  const r = Rules.slideRoom(.2), band = (top + gap) / 100 + .2;
  assert.ok(Math.abs(r.y - band) < 1e-9 && Math.abs(r.scale - (1 - band)) < 1e-9, 'band = margin + card + gap');
  assert.ok(Math.abs(r.y + r.scale - 1) < 1e-9, 'the slide ends at the bottom edge, so it fills what is left');
  const mid = Rules.slideRoom(.2, .5); assert.ok(mid.scale < 1 && mid.scale > r.scale && mid.y > 0 && mid.y < r.y);
  assert.ok(Rules.slideRoom(.3).scale < Rules.slideRoom(.15).scale, 'a taller card takes more room');
  assert.strictEqual(Rules.slideRoom(2).scale, Rules.SLIDE_ROOM.minScale, 'never tiny');
  assert.ok(Rules.slideRoom(.1).y * 100 > top + .1 * 100, 'the slide starts below the card bottom');
  assert.strictEqual(Rules.CARD_MOTION.room.inMs, Rules.CARD_MOTION.question.in.ms); assert.strictEqual(Rules.CARD_MOTION.room.outMs, Rules.CARD_MOTION.question.out.ms);
});

// ---------- the picture inside the shared screen (crop)
function frame(w, h, paint) {
  const d = new Uint8ClampedArray(w * h * 4);
  for (let y = 0; y < h; y++) for (let x = 0; x < w; x++) {
    const c = paint(x, y) || [0, 0, 0], i = (y * w + x) * 4; d[i] = c[0]; d[i + 1] = c[1]; d[i + 2] = c[2]; d[i + 3] = 255;
  }
  return d;
}
const slidePx = (x, y) => [30 + ((x * 7 + y * 3) % 90), 120, 200 - ((x + y) % 60)];   // busy, not uniform
test('crop: a letterboxed 16:9 slide on a 16:10 frame is found', () => {
  const W = 160, H = 100, bar = 3;   // 16:9 in 16:10: 3.5% bars top and bottom
  const r = Rules.contentRect(frame(W, H, (x, y) => (y >= bar && y < H - bar ? slidePx(x, y) : null)), W, H);
  assert.ok(Math.abs(r.y - .03) < .011 && Math.abs(r.h - .94) < .02 && r.x === 0 && r.w === 1, JSON.stringify(r));
});
test('crop: a pillarboxed 4:3 slide is found on the sides', () => {
  const W = 160, H = 100, bar = 13;
  const r = Rules.contentRect(frame(W, H, (x, y) => (x >= bar && x < W - bar ? slidePx(x, y) : null)), W, H);
  assert.ok(Math.abs(r.x - bar / W) < .011 && Math.abs(r.w - (1 - 2 * bar / W)) < .02 && r.y === 0 && r.h === 1, JSON.stringify(r));
});
test('crop: a menu bar and dock (not a full-screen slideshow) is the full frame', () => {
  const W = 160, H = 100;
  const desk = (x, y) => (y < 3 ? [235, 235, 238] : y > 94 ? (x > 40 && x < 120 ? [200, 200, 210] : [90, 110, 150]) : [60 + x, 90 + (y % 40), 150 + ((x + y) % 50)]);
  assert.deepStrictEqual(Rules.contentRect(frame(W, H, desk), W, H), Rules.CROP_FULL);
});
test('crop: noise, an all-black frame and a dark frame never crop', () => {
  const W = 160, H = 100;
  assert.deepStrictEqual(Rules.contentRect(frame(W, H, () => null), W, H), Rules.CROP_FULL);
  assert.deepStrictEqual(Rules.contentRect(frame(W, H, (x, y) => (y < 1 ? null : slidePx(x, y))), W, H), { x: 0, y: .02, w: 1, h: .98 }, 'a 1% border is cropped, with one line of margin');
  assert.deepStrictEqual(Rules.contentRect(frame(W, H, (x, y) => (y < 1 || y > 98 ? null : slidePx(x, y))), W, H).w, 1);
  assert.deepStrictEqual(Rules.contentRect(frame(W, H, (x, y) => (x === 80 && y === 50 ? [255, 255, 255] : [4, 4, 4])), W, H), Rules.CROP_FULL, 'a dark frame with one dot');
  assert.ok(Rules.cropBlack(frame(W, H, () => null), W, H));
  assert.ok(!Rules.cropBlack(frame(W, H, slidePx), W, H));
});
test('crop: never more than 40% a side; a tiny picture is the full frame', () => {
  const W = 160, H = 100;
  const tiny = frame(W, H, (x, y) => (x >= 70 && x < 90 && y >= 40 && y < 60 ? slidePx(x, y) : null));
  assert.deepStrictEqual(Rules.contentRect(tiny, W, H), Rules.CROP_FULL);
  const bigBar = frame(W, H, (x, y) => (y >= 45 ? slidePx(x, y) : null));   // 45% black on top: trimmed only to the 40% cap
  const r = Rules.contentRect(bigBar, W, H); assert.ok(r.y <= .4 + 1e-9 && r.h >= .6 - 1e-9, JSON.stringify(r));
});
test('crop: a solid colour border counts only with a matching one opposite', () => {
  const W = 160, H = 100, red = [180, 30, 30];
  const both = frame(W, H, (x, y) => (y < 8 || y >= H - 8 ? red : slidePx(x, y)));
  const r = Rules.contentRect(both, W, H); assert.ok(Math.abs(r.y - .08) < .011 && Math.abs(r.h - .84) < .02, JSON.stringify(r));
  const one = frame(W, H, (x, y) => (y < 8 ? red : slidePx(x, y)));
  assert.deepStrictEqual(Rules.contentRect(one, W, H), Rules.CROP_FULL);
});
test('crop: it changes only after the same new rect is seen twice, by more than 1.5%; black frames change nothing', () => {
  const a = { x: 0, y: .035, w: 1, h: .93 }, b = { x: .08, y: 0, w: .84, h: 1 };
  let s = Rules.cropStart();
  s = Rules.cropStep(s, a, false); assert.ok(!s.changed && Rules.cropFull(s.cur));
  s = Rules.cropStep(s, { x: 0, y: .035, w: 1, h: .93 }, true); assert.ok(!s.changed && s.n === 1, 'black frame is ignored');
  s = Rules.cropStep(s, a, false); assert.ok(s.changed); assert.deepStrictEqual(s.cur, a);
  s = Rules.cropStep(s, b, false); s = Rules.cropStep(s, a, false); assert.ok(!s.changed, 'flicker back resets'); assert.deepStrictEqual(s.cur, a);
  s = Rules.cropStep(s, { x: 0, y: .04, w: 1, h: .92 }, false); s = Rules.cropStep(s, { x: 0, y: .04, w: 1, h: .92 }, false);
  assert.ok(!s.changed, 'a move under 1.5% is noise');
  s = Rules.cropStep(s, b, false); s = Rules.cropStep(s, b, false); assert.ok(s.changed); assert.deepStrictEqual(s.cur, b);
  s = Rules.cropStep(s, Rules.CROP_FULL, false); s = Rules.cropStep(s, Rules.CROP_FULL, false); assert.ok(s.changed && Rules.cropFull(s.cur), 'back to the desktop');
});
test('crop: the message and the transform that fills the box', () => {
  assert.deepStrictEqual(Rules.cropMessage({ x: 0, y: .035, w: 1, h: .93 }), { type: 'crop', x: 0, y: .035, w: 1, h: .93 });
  assert.deepStrictEqual(Rules.cropMessage(null), { type: 'crop', x: 0, y: 0, w: 1, h: 1 });
  assert.deepStrictEqual(Rules.cropTransform(Rules.CROP_FULL, 1512, 982, 1920, 1080), { s: 1, tx: 0, ty: 0 });
  // 16:10 capture (1512x945) in a 1920x1080 box, 16:9 slide inside: 1512 x 850.5, y from 47.25 (5%)
  const vw = 1512, vh = 945, rect = { x: 0, y: 47.25 / 945, w: 1, h: 850.5 / 945 };
  const t = Rules.cropTransform(rect, vw, vh, 1920, 1080);
  const fit = Math.min(1920 / vw, 1080 / vh), pw = vw * fit, ph = vh * fit, px = (1920 - pw) / 2, py = (1080 - ph) / 2;
  const cx = px + rect.x * pw, cy = py + rect.y * ph, cw = rect.w * pw, ch = rect.h * ph;
  assert.ok(Math.abs(cw * t.s - 1920) < 1e-6 && Math.abs(ch * t.s - 1080) < 1e-6, 'the 16:9 picture fills the 16:9 box exactly');
  assert.ok(Math.abs(cx * t.s + t.tx) < 1e-6 && Math.abs(cy * t.s + t.ty) < 1e-6, 'its top left lands on the box corner');
  const p = Rules.cropTransform({ x: .1, y: 0, w: .8, h: 1 }, 1600, 1000, 1920, 1080), f2 = 1.08, cxm = (1920 - 1600 * f2) / 2 + .5 * 1600 * f2, cym = 540;
  assert.ok(p.s >= 1 && Math.abs(cxm * p.s + p.tx - 960) < 1e-6 && Math.abs(cym * p.s + p.ty - 540) < 1e-6, 'the crop centre lands on the box centre');
});

// ---------- the big screen goes away while live (owner, 2026-12-17)
test('room: the picture shows only full screen, visible, on a known external screen of an extended desktop', () => {
  const ok = { hidden: false, fullscreen: true, detailsKnown: true, currentIsInternal: false, isExtended: true };
  assert.strictEqual(Rules.roomVerdict(ok), 'show');
  assert.strictEqual(Rules.roomVerdict(Object.assign({}, ok, { fullscreen: false })), 'hide');
  assert.strictEqual(Rules.roomVerdict(Object.assign({}, ok, { hidden: true })), 'hide');
  assert.strictEqual(Rules.roomVerdict(Object.assign({}, ok, { detailsKnown: false })), 'hide');
  assert.strictEqual(Rules.roomVerdict(Object.assign({}, ok, { currentIsInternal: true })), 'hide', 'full screen on the laptop');
  assert.strictEqual(Rules.roomVerdict(Object.assign({}, ok, { currentIsInternal: undefined })), 'hide', 'unknown is hidden');
  assert.strictEqual(Rules.roomVerdict(Object.assign({}, ok, { isExtended: false })), 'hide', 'unplugged: macOS kept the tab full screen on the laptop');
  assert.strictEqual(Rules.roomVerdict({}), 'hide');
});
test('room: unplugged while live is "lost", plugged back is the Go step, then live again', () => {
  const live = { canCapture: true, hasScreenDetails: true, isExtended: true, permission: 'granted', shared: true, surface: 'monitor', fullscreen: true, wasLive: true, currentIsInternal: false };
  assert.strictEqual(Rules.setupStep(live), 'live');
  const gone = Object.assign({}, live, { isExtended: false });   // the tab is still full screen, on the laptop
  assert.strictEqual(Rules.setupStep(gone), 'lost');
  assert.strictEqual(Rules.setupStep(Object.assign({}, gone, { fullscreen: false })), 'lost');
  assert.strictEqual(Rules.roomState({ fullscreen: true, onBig: true, extended: false }), 'lost');
  assert.deepStrictEqual(Rules.roomTransition('ok', 'lost'), { type: 'room', state: 'lost' });
  const back = Object.assign({}, live, { fullscreen: false, wasLost: true });
  assert.strictEqual(Rules.setupStep(back), 'go', 'back after a loss: Put Greenroom on the audience screen, one tap');
  assert.strictEqual(Rules.setupStep(Object.assign({}, back, { wasLost: false })), 'go', 'leaving the audience screen is never explained: the Go step again');
  assert.strictEqual(Rules.setupStep(Object.assign({}, live, { wasLost: true })), 'live');
  assert.strictEqual(Rules.roomState({ fullscreen: true, onBig: true, extended: true }), 'ok');
  assert.deepStrictEqual(Rules.roomTransition('lost', 'ok'), { type: 'room', state: 'ok' });
  assert.strictEqual(Rules.setupStep({ canCapture: true, hasScreenDetails: true, isExtended: false }), 'extend', 'before going live it is still the extend step');
  const v = Rules.stepView('lost', { platform: 'mac' });
  assert.strictEqual(v.title, 'The audience screen disconnected'); assert.match(v.line, /^Plug it back in, or turn AirPlay back on\./); assert.strictEqual(v.button, '');
  assert.strictEqual(Rules.stepView('go', {}).title, 'Put Greenroom on the audience screen');
});

test('rules: the screen picker footprint is the measured 606 x 532 box, centred at the top, with its three targets', () => {
  const fp = (w, h) => { const f = Rules.pickerFootprint(w, h); return [f.left, f.top, f.width, f.height]; };
  assert.deepStrictEqual(fp(1107, 790), [251, 0, 606, 532]);
  assert.deepStrictEqual(fp(1440, 900), [417, 0, 606, 532]);
  assert.deepStrictEqual(fp(1280, 720), [337, 0, 606, 532]);
  assert.deepStrictEqual(fp(1920, 1080), [657, 0, 606, 532]);
  assert.deepStrictEqual(fp(800, 700), [97, 0, 606, 532]);
  assert.deepStrictEqual(fp(400, 600), [16, 0, 368, 532]);              // narrower than 606 + margins: vw - 32
  assert.deepStrictEqual(fp(1000, 300), [197, 0, 606, 284]);            // short window: vh - 16
  const a = Rules.pickerFootprint(1440, 900);
  assert.deepStrictEqual(a.tab, { x: 417 + 505, y: 95 });               // right third of the tab row
  assert.deepStrictEqual(a.panel, { x: 417 + 303, y: 294 });            // middle of the panel
  assert.deepStrictEqual(a.share, { x: 417 + 550, y: 496 });            // Share: 24 from the right, 36 from the bottom
  assert.deepStrictEqual(a.room, { left: 417, right: 417 });
  for (const [w, h] of [[1107, 790], [1440, 900], [1280, 720], [1920, 1080], [800, 700]]) {
    const f = Rules.pickerFootprint(w, h);
    assert.strictEqual(f.left + f.width + f.room.right, w);             // centred: nothing lost either side
    for (const p of [f.tab, f.panel, f.share]) assert.ok(p.x > f.left && p.x < f.left + f.width && p.y > 0 && p.y < f.height, 'target inside the dialog');
  }
  assert.strictEqual(Rules.pickerFootprint(0, 0).width, 0);
  assert.deepStrictEqual(Rules.pickerSteps('mac'), ['Entire screen', 'Choose a screen', 'Share']);
  assert.deepStrictEqual(Rules.pickerSteps('windows'), ['Entire screen', 'Your laptop', 'Share']);
});

test('rules: arrows end on their target', () => {
  const a = Rules.arrowPath(0, 100, 200, 0, 40);
  assert.match(a.d, /^M0 100 Q/);
  assert.ok(a.head.startsWith('200,0 '));
  assert.ok(Rules.arrowPath(5, 5, 5, 5, 0).d.length > 0);                 // zero length does not blow up
});

test('set-up: a page that loads with the screen already extended skips the extend step', () => {
  const base = { canCapture: true, hasScreenDetails: true, isExtended: true, permission: 'prompt', shared: false };
  assert.strictEqual(Rules.setupStep(base), 'allow');                                        // never 'extend' on load
  assert.strictEqual(Rules.setupStep({ ...base, permission: 'granted' }), 'share');
  assert.strictEqual(Rules.setupStep({ ...base, isExtended: false }), 'extend');             // and it moves on the moment the screen is extended
  assert.strictEqual(Rules.setupStep({ ...base, isExtended: false, permission: 'granted' }), 'extend');
});

test('set-up: the Go step says only that Greenroom left the audience screen, never why', () => {
  assert.strictEqual(Rules.stepView('go', { left: true }).note, 'Greenroom left the audience screen.');
  assert.strictEqual(Rules.stepView('go', {}).note, '');
  assert.strictEqual(Rules.stepView('go', { left: true }).button, 'Go');
  assert.strictEqual(Rules.stepView('back', {}).title, '');
  assert.deepStrictEqual(Rules.stepIndicator('back'), []);
});

// ---------- The laptop controls window (S13.8)
const SCREENS = [
  { isInternal: true, left: 0, top: 0, width: 1512, height: 982, availLeft: 0, availTop: 38, availWidth: 1512, availHeight: 900 },
  { isInternal: false, left: 1512, top: 0, width: 1920, height: 1080, availLeft: 1512, availTop: 0, availWidth: 1920, availHeight: 1080 },
];
test('controls: the window goes top-right of the laptop screen, inside its available area', () => {
  const p = Rules.controlsPlacement(SCREENS, 1, 0, Rules.CONTROLS);
  assert.deepStrictEqual(p, { screen: 0, left: 1512 - 380 - 16, top: 38 + 16, width: 380, height: 520 });
  assert.strictEqual(Rules.controlsFeatures(p), 'popup,width=380,height=520,left=1116,top=54');
  // the laptop listed second, and to the left of the big screen (negative coordinates)
  const left = [{ isInternal: false, left: 0, top: 0, width: 1920, height: 1080 }, { isInternal: true, left: -1512, top: 0, width: 1512, height: 982 }];
  const q = Rules.controlsPlacement(left, 0, 1, Rules.CONTROLS);
  assert.strictEqual(q.screen, 1); assert.strictEqual(q.left, -1512 + 1512 - 380 - 16); assert.strictEqual(q.top, 16);   // no avail*: the plain rectangle
});
test('controls: with no internal screen it uses one that is not the audience screen; a tiny screen clamps the window inside', () => {
  const two = [{ isInternal: false, left: 0, top: 0, width: 1920, height: 1080 }, { isInternal: false, left: 1920, top: 0, width: 2560, height: 1440 }];
  assert.strictEqual(Rules.controlsPlacement(two, 1, 0, Rules.CONTROLS).screen, 0);
  assert.strictEqual(Rules.controlsPlacement(two, 0, 1, Rules.CONTROLS).screen, 1);
  assert.strictEqual(Rules.controlsPlacement(two, 0, 0, Rules.CONTROLS).screen, 1);   // the tab is on the target: still not the target
  const tiny = [{ isInternal: true, left: 100, top: 50, width: 300, height: 400 }];
  const p = Rules.controlsPlacement(tiny, -1, 0, Rules.CONTROLS);
  assert.deepStrictEqual([p.left, p.top, p.width, p.height], [100, 50, 300, 400]);
  assert.ok(p.left >= 100 && p.left + p.width <= 400 && p.top >= 50 && p.top + p.height <= 450);
  assert.strictEqual(Rules.controlsPlacement([], -1, -1, Rules.CONTROLS).screen, -1);
});
test('controls: the channel name and the message shapes', () => {
  assert.strictEqual(Rules.controlsChannel('ab12 cd/34'), 'greenroom-present-ab12cd34');
  assert.deepStrictEqual(Rules.controlsState({ live: true, roomState: 'ok', conn: 'ok', step: 'live' }), { t: 'state', live: true, roomState: 'ok', conn: 'ok', step: 'live' });
  assert.deepStrictEqual(Rules.controlsState({ roomState: 'weird', conn: 'x' }), { t: 'state', live: false, roomState: 'left', conn: 'lost', step: '' });
  assert.deepStrictEqual(Rules.controlsMessage({ t: 'stop', extra: 1 }), { t: 'stop' });
  assert.deepStrictEqual(Rules.controlsMessage({ t: 'hello' }), { t: 'hello' });
  assert.deepStrictEqual(Rules.controlsMessage(Rules.controlsBeat()), { t: 'beat' });
  ['nope', null, 5, {}, { t: 'launch' }].forEach((m) => assert.strictEqual(Rules.controlsMessage(m), null));
  assert.strictEqual(Rules.controlsRoomState('live', true), 'ok');
  assert.strictEqual(Rules.controlsRoomState('go', true), 'left');
  assert.strictEqual(Rules.controlsRoomState('lost', true), 'lost');
  assert.strictEqual(Rules.controlsRoomState('live', false), 'left');
  assert.deepStrictEqual(['live', 'connecting', 'problem'].map(Rules.controlsConn), ['ok', 'connecting', 'lost']);
});
test('controls: no beat for 6 seconds reads as closed', () => {
  assert.strictEqual(Rules.controlsClosed(1000, 1000), false);
  assert.strictEqual(Rules.controlsClosed(1000, 6999), false);
  assert.strictEqual(Rules.controlsClosed(1000, 7000), true);
  assert.strictEqual(Rules.controlsClosed(-Infinity, 0), true);   // a bye
  assert.strictEqual(Rules.CONTROLS.beatMs * 3, Rules.CONTROLS.closedMs);
});
test('controls: what the window says in each state', () => {
  const s = (o) => Rules.controlsState(o);
  const live = Rules.controlsView(s({ live: true, roomState: 'ok', conn: 'ok', step: 'live' }), true, false);
  assert.deepStrictEqual([live.key, live.title, live.stop, live.back, live.dot], ['live', 'You’re live', true, false, 'ok']);
  assert.strictEqual(live.line, 'Your slides are on the audience screen.');
  assert.strictEqual(Rules.controlsView(s({ live: true, roomState: 'ok', conn: 'lost' }), true, false).dot, 'bad');
  const off = Rules.controlsView(s({ live: true, roomState: 'left', conn: 'ok', step: 'go' }), true, false);
  assert.deepStrictEqual([off.key, off.stop, off.back], ['off', true, true]);
  assert.match(Rules.controlsView(s({ live: true, roomState: 'lost', conn: 'ok', step: 'lost' }), true, false).title, /disconnected/);
  const stopped = Rules.controlsView(s({ live: false }), true, false);
  assert.deepStrictEqual([stopped.key, stopped.title, stopped.stop], ['stopped', 'Presentation stopped', false]);
  assert.strictEqual(Rules.controlsView(s({ live: false }), false, false).key, 'starting');
  assert.strictEqual(Rules.controlsView(null, false, false).key, 'starting');
  const closed = Rules.controlsView(s({ live: true, roomState: 'ok', conn: 'ok' }), true, true);
  assert.deepStrictEqual([closed.key, closed.title, closed.stop, closed.close], ['closed', 'Greenroom closed', false, true]);
});

test('allow step: the help line only after 6 seconds', () => {
  assert.strictEqual(Rules.allowArrow, undefined);
  assert.strictEqual(Rules.allowHelp({ waiting: true, since: 1000, now: 6999 }), false);
  assert.strictEqual(Rules.allowHelp({ waiting: true, since: 1000, now: 7000 }), true);
  assert.strictEqual(Rules.allowHelp({ waiting: false, since: 1000, now: 9000 }), false);
  assert.strictEqual(Rules.allowHelp({ waiting: true, since: 0, now: 9000 }), false);
  assert.match(Rules.ALLOW.helpLine, /left of the address bar\.$/);
});

test('the presenter link carries the code and nothing else; the bare link without one', () => {
  assert.strictEqual(Rules.presenterLinkFor('https://greenroom.example', '483920'), 'https://greenroom.example/present/#483920');
  assert.strictEqual(Rules.presenterLinkFor('https://greenroom.example/', '483 920'), 'https://greenroom.example/present/#483920');
  assert.strictEqual(Rules.presenterLinkFor('https://greenroom.example', ''), 'https://greenroom.example/present/');
  assert.strictEqual(Rules.presenterLinkFor('https://greenroom.example', '12'), 'https://greenroom.example/present/');
  assert.strictEqual(Rules.presenterLinkFor('http://localhost:8765', '000111'), 'http://localhost:8765/present/#000111');
});

test('browserLabel: brands first, user agent as the fallback, short and plain', () => {
  const g = { brand: 'Not.A/Brand', version: '99' };
  assert.strictEqual(Rules.browserLabel({ brands: [g, { brand: 'Chromium', version: '131' }, { brand: 'Google Chrome', version: '131.0.1' }], platform: 'macOS' }), 'Chrome 131 on macOS');
  assert.strictEqual(Rules.browserLabel({ brands: [g, { brand: 'Chromium', version: '131' }, { brand: 'Microsoft Edge', version: '131' }], platform: 'Windows' }), 'Edge 131 on Windows');
  assert.strictEqual(Rules.browserLabel({ brands: [g, { brand: 'Chromium', version: '120' }, { brand: 'Ulaa', version: '120' }], platform: '' }), 'Ulaa 120');
  assert.strictEqual(Rules.browserLabel({ brands: [{ brand: 'Chromium', version: '130' }], platform: 'macOS', brave: true }), 'Brave on macOS');
  assert.strictEqual(Rules.browserLabel({ ua: 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 Chrome/126.0.0.0 Safari/537.36 Edg/126.0.0.0' }), 'Edge 126 on Windows');
  assert.strictEqual(Rules.browserLabel({ ua: 'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 Version/17.4 Safari/605.1.15' }), 'Safari 17 on macOS');
  assert.strictEqual(Rules.browserLabel({ ua: 'Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605 Version/17.0 Mobile/15E148 Safari/604.1' }), 'Safari 17 on iOS');
  assert.strictEqual(Rules.browserLabel({}), '');
  assert.ok(Rules.browserLabel({ brands: [{ brand: 'X'.repeat(80), version: '1' }], platform: 'Linux' }).length <= 40);
  assert.ok(!/[<>]/.test(Rules.browserLabel({ brands: [{ brand: '<b>x</b>', version: '1' }] })));
});

test('canPresentHere: screen details, screen capture and not a phone or tablet', () => {
  const ok = { hasScreenDetails: true, canCapture: true, mobile: false, ua: 'Mozilla/5.0 (Macintosh) Chrome/131' };
  assert.strictEqual(Rules.canPresentHere(ok), true);
  assert.strictEqual(Rules.canPresentHere({ ...ok, hasScreenDetails: false }), false);
  assert.strictEqual(Rules.canPresentHere({ ...ok, canCapture: false }), false);
  assert.strictEqual(Rules.canPresentHere({ ...ok, mobile: true }), false);
  assert.strictEqual(Rules.canPresentHere({ ...ok, mobile: undefined, ua: 'Mozilla/5.0 (Linux; Android 14) Chrome/131 Mobile' }), false);
  assert.strictEqual(Rules.canPresentHere({}), false);
});

test('own window: a reused window gets a fresh address, a hash change restarts it unless it is the same live session', () => {
  assert.strictEqual(Rules.ownWindowUrl('https://x.test/present/', '483920', 'k1'), 'https://x.test/present/?go=k1#483920');
  assert.strictEqual(Rules.ownWindowUrl('https://x.test/present/?go=old&a=1#1', '483920', 'k2'), 'https://x.test/present/?a=1&go=k2#483920');
  assert.strictEqual(Rules.ownWindowUrl('https://x.test/present/#demo-setup', '483920', 'k1'), 'https://x.test/present/#demo-setup');
  assert.strictEqual(Rules.ownHashAction({ given: '', code: '', ended: true, scr: 'code' }), 'ignore');
  assert.strictEqual(Rules.ownHashAction({ given: '483920', code: '483920', ended: false, scr: 'connect' }), 'ignore');
  assert.strictEqual(Rules.ownHashAction({ given: '483920', code: '111111', ended: false, scr: 'ready' }), 'restart');
  assert.strictEqual(Rules.ownHashAction({ given: '483920', code: '483920', ended: true, scr: 'code' }), 'restart');
  assert.strictEqual(Rules.ownHashAction({ given: '483920', code: '', ended: true, scr: 'code' }), 'restart');
});

test('rules: ownWindowVerdict knows the popup Greenroom opens, and a plain tab', () => {
  assert.strictEqual(Rules.ownWindowVerdict({ name: 'greenroom-present', toolbarVisible: true, opener: true }), 'own');
  assert.strictEqual(Rules.ownWindowVerdict({ name: 'greenroom-present', toolbarVisible: true, opener: false }), 'own');   // the opener tab was closed
  assert.strictEqual(Rules.ownWindowVerdict({ name: '', toolbarVisible: false, opener: true }), 'own');
  assert.strictEqual(Rules.ownWindowVerdict({ name: '', toolbarVisible: true, opener: false }), 'tab');
  assert.strictEqual(Rules.ownWindowVerdict({ name: 'other', toolbarVisible: undefined, opener: true }), 'tab');
  assert.strictEqual(Rules.ownWindowVerdict({}), 'tab');
  assert.strictEqual(Rules.ownWindowVerdict(), 'tab');
});

test('rules: the own window carries the code, and is centred on the laptop screen', () => {
  assert.strictEqual(Rules.ownWindowUrl('https://x.test/present/', '483920'), 'https://x.test/present/#483920');
  assert.strictEqual(Rules.ownWindowUrl('https://x.test/present/#111111', '483920'), 'https://x.test/present/#483920');
  assert.strictEqual(Rules.ownWindowUrl('https://x.test/present/?a=1#111111', '483920'), 'https://x.test/present/?a=1#483920');
  assert.strictEqual(Rules.ownWindowUrl('http://localhost:8765/present/?step=auto#demo-setup', ''), 'http://localhost:8765/present/?step=auto#demo-setup');
  assert.strictEqual(Rules.ownWindowUrl('http://localhost:8765/present/#demo-setup', '483920'), 'http://localhost:8765/present/#demo-setup');
  assert.strictEqual(Rules.ownWindowUrl('https://x.test/present/#abc', ''), 'https://x.test/present/#abc');
  const screens = [{ isInternal: false, left: 1440, top: 0, width: 1920, height: 1080 }, { isInternal: true, left: 0, top: 0, width: 1512, height: 982, availLeft: 0, availTop: 38, availWidth: 1512, availHeight: 900 }];
  assert.deepStrictEqual(Rules.ownWindowPlacement(screens, 0), { left: 206, top: 108, width: 1100, height: 760 });
  assert.deepStrictEqual(Rules.ownWindowPlacement([{ isInternal: undefined, left: 0, top: 0, width: 1288, height: 563 }], 0), { left: 94, top: 0, width: 1100, height: 563 });
  assert.deepStrictEqual(Rules.ownWindowPlacement([], -1, { availLeft: 0, availTop: 25, availWidth: 1440, availHeight: 875 }), { left: 170, top: 83, width: 1100, height: 760 });
  assert.strictEqual(Rules.ownWindowFeatures({ left: 1, top: 2, width: 3, height: 4 }), 'popup,width=3,height=4,left=1,top=2');
});

test('rules: Go warns only while the page is still in a tab', () => {
  assert.strictEqual(Rules.goWarning({ step: 'go', own: false }), 'Go moves this whole window, with its other tabs, to the audience screen. Drag this tab out into its own window first, or press Go anyway.');
  assert.strictEqual(Rules.goWarning({ step: 'go', own: true }), '');
  assert.strictEqual(Rules.goWarning({ step: 'share', own: false }), '');
  assert.strictEqual(Rules.OWN_WINDOW_VIEW.title, 'Greenroom is in its own window');
  assert.strictEqual(Rules.OWN_WINDOW_VIEW.line, 'So only that window moves to the audience screen. Your other tabs stay here.');
  assert.strictEqual(Rules.OWN_WINDOW_VIEW.button, 'Show the Greenroom window');
});

test('rules: the bar on the audience screen shows only while live, full screen and the presenter is there', () => {
  const base = { live: true, fullscreen: true, controlsOpen: true, msSinceMove: 100, msSinceControlsClosed: null, hover: false };
  assert.deepStrictEqual(Rules.exitBarView(base), { visible: true, alert: false });
  assert.strictEqual(Rules.exitBarView({ ...base, msSinceMove: 2499 }).visible, true);
  assert.strictEqual(Rules.exitBarView({ ...base, msSinceMove: 2500 }).visible, false);   // hides after 2.5 s without movement
  assert.strictEqual(Rules.exitBarView({ ...base, msSinceMove: null }).visible, false);   // the mouse never moved here: the audience sees nothing
  assert.strictEqual(Rules.exitBarView({ ...base, live: false }).visible, false);
  assert.strictEqual(Rules.exitBarView({ ...base, fullscreen: false }).visible, false);
  assert.strictEqual(Rules.exitBarView({ ...base, msSinceMove: 9000, hover: true }).visible, true);   // resting on the bar keeps it
  assert.strictEqual(Rules.exitBarView({ ...base, live: false, hover: true, controlsOpen: false, msSinceControlsClosed: 10 }).visible, false);
  assert.strictEqual(Rules.exitBarView().visible, false);
});

test('rules: closing the controls window never shows the bar on the audience screen by itself; Open controls is lit when the mouse moves there', () => {
  const closed = { live: true, fullscreen: true, controlsOpen: false, msSinceMove: null, hover: false };
  assert.deepStrictEqual(Rules.exitBarView({ ...closed, msSinceControlsClosed: 0 }), { visible: false, alert: false });
  assert.deepStrictEqual(Rules.exitBarView({ ...closed, msSinceControlsClosed: 3999 }), { visible: false, alert: false });
  assert.deepStrictEqual(Rules.exitBarView({ ...closed, msSinceMove: 100 }), { visible: true, alert: true });
  assert.deepStrictEqual(Rules.exitBarView({ ...closed, controlsOpen: true, msSinceMove: 100 }), { visible: true, alert: false });
});

test('rules: the bar offers Open controls only when the controls window is not open; S stops only with the bar showing', () => {
  assert.deepStrictEqual(Rules.exitBarButtons({ controlsOpen: true }), { stop: true, exit: true, controls: false });
  assert.deepStrictEqual(Rules.exitBarButtons({ controlsOpen: false }), { stop: true, exit: true, controls: true });
  assert.deepStrictEqual(Rules.exitBarButtons(), { stop: true, exit: true, controls: true });
  assert.deepStrictEqual([Rules.EXIT_BAR.stop, Rules.EXIT_BAR.exit, Rules.EXIT_BAR.controls], ['Stop presenting', 'Exit full screen', 'Open controls']);
  assert.strictEqual(Rules.exitBarKey('s', true), true);
  assert.strictEqual(Rules.exitBarKey('S', true), true);
  assert.strictEqual(Rules.exitBarKey('s', false), false);
  assert.strictEqual(Rules.exitBarKey('x', true), false);
  assert.strictEqual(Rules.exitBarKey('s', true, { meta: true }), false);
  assert.strictEqual(Rules.exitBarKey('s', true, { ctrl: true }), false);
});

test('rules: a stray motionless mouse event or one just after full screen does not show the bar', () => {
  assert.strictEqual(Rules.exitBarMoved(0, 0, 5000), false);
  assert.strictEqual(Rules.exitBarMoved(2, 1, 5000), false);
  assert.strictEqual(Rules.exitBarMoved(5, 0, 5000), true);
  assert.strictEqual(Rules.exitBarMoved(30, 30, 300), false);
  assert.strictEqual(Rules.exitBarMoved(30, 30, 600), true);
  assert.strictEqual(Rules.exitBarMoved(30, 30, undefined), true);
});

test('rules: the original tab can stop a presentation that runs in its own window', () => {
  assert.strictEqual(Rules.ownChannel('483 920'), 'greenroom-present-own-483920');
  assert.notStrictEqual(Rules.ownChannel('483920'), Rules.ownChannel('111111'));
  const live = Rules.controlsState({ live: true, roomState: 'ok', conn: 'ok', step: 'live' });
  assert.deepStrictEqual(Rules.ownTabView(live, true, false), { live: true, title: 'You’re live', line: 'Your slides are on the audience screen.', conn: 'Connected to Greenroom', stop: true, back: false, show: false, controls: false, here: false, dot: 'ok' });
  const left = Rules.controlsState({ live: true, roomState: 'left', conn: 'ok', step: 'go' });
  assert.strictEqual(Rules.ownTabView(left, true, false).stop, true);
  // The controls window open: the tab is calm (no Stop, one quiet Show controls); closed or blocked: the full You're live with Stop.
  const liveOpen = Rules.controlsState({ live: true, roomState: 'ok', conn: 'ok', step: 'live', controlsOpen: true });
  const liveShut = Rules.controlsState({ live: true, roomState: 'ok', conn: 'ok', step: 'live', controlsOpen: false });
  assert.strictEqual(liveOpen.controlsOpen, true);
  assert.strictEqual(liveShut.controlsOpen, false);
  assert.strictEqual('controlsOpen' in live, false);
  assert.deepStrictEqual(Rules.ownTabView(liveOpen, true, false), { live: true, title: 'Greenroom is in its own window', line: 'You\u2019re live. Stop from the Greenroom controls window.', conn: '', stop: false, back: false, show: false, controls: true, here: false, dot: 'ok' });
  assert.deepStrictEqual(Rules.ownTabView(liveShut, true, false), { live: true, title: 'You\u2019re live', line: 'Your slides are on the audience screen.', conn: 'Connected to Greenroom', stop: true, back: false, show: false, controls: false, here: false, dot: 'ok' });
  assert.strictEqual(Rules.ownTabView(live, true, false).stop, true);   // an older own window that does not say: show Stop
  assert.strictEqual(Rules.ownTabView(Rules.controlsState({ live: true, roomState: 'left', conn: 'ok', step: 'go', controlsOpen: true }), true, false).stop, false);
  assert.deepStrictEqual(Rules.controlsMessage({ t: 'controls' }), { t: 'controls' });
  const idle = Rules.controlsState({ live: false, roomState: 'left', conn: 'ok', step: 'share' });
  for (const v of [Rules.ownTabView(idle, true, false), Rules.ownTabView(null, false, false), Rules.ownTabView(live, true, true)]) {
    assert.deepStrictEqual(v, { live: false, title: 'Greenroom is in its own window', line: 'So only that window moves to the audience screen. Your other tabs stay here.', conn: '', stop: false, back: false, show: true, controls: false, here: true, dot: 'wait' });
  }
  assert.deepStrictEqual(Rules.controlsMessage({ t: 'stop' }), { t: 'stop' });   // the same wire as the controls window
});

test('rules: one controller on the laptop: the original tab while it listens, else the controls window', () => {
  assert.strictEqual(Rules.controllerFor({ ownWindow: true, tabAlive: true, controlsOpen: false }), 'tab');
  assert.strictEqual(Rules.controllerFor({ ownWindow: true, tabAlive: false, controlsOpen: false }), 'controls');   // the tab was closed
  assert.strictEqual(Rules.controllerFor({ ownWindow: false, tabAlive: true, controlsOpen: false }), 'controls');   // presented from the tab itself
  assert.strictEqual(Rules.controllerFor({ ownWindow: true, tabAlive: true, controlsOpen: true }), 'controls');     // an open controls window stays the one
  assert.strictEqual(Rules.controllerFor(), 'controls');
  assert.strictEqual(Rules.tabAlive(1000, 1000 + 4999), true);
  assert.strictEqual(Rules.tabAlive(1000, 1000 + 5000), false);
  assert.strictEqual(Rules.tabAlive(0, 10), false);
  assert.strictEqual(Rules.tabAlive(undefined, 10), false);
});

test('rules: the original tab is the controls: live, put it back, stopped for 3 s, then the plain screen', () => {
  const off = Rules.controlsState({ live: true, roomState: 'left', conn: 'connecting', step: 'go' });
  const v = Rules.ownTabView(off, true, false);
  assert.deepStrictEqual([v.title, v.line, v.conn, v.stop, v.back, v.show, v.dot], ['Not on the audience screen', 'Your slides left the audience screen. Press Go in the Greenroom tab to put them back.', 'Connecting to Greenroom\u2026', true, true, false, 'wait']);
  const stopped = Rules.controlsState({ live: false });
  const a = Rules.ownTabView(stopped, true, false, 0);
  assert.deepStrictEqual([a.title, a.line, a.stop, a.show, a.here], ['Presentation stopped', 'Nothing is going to the audience screen.', false, false, false]);
  assert.strictEqual(Rules.ownTabView(stopped, true, false, 2999).title, 'Presentation stopped');
  const b = Rules.ownTabView(stopped, true, false, 3000);
  assert.deepStrictEqual([b.title, b.show, b.here, b.stop], ['Greenroom is in its own window', true, true, false]);
  assert.strictEqual(Rules.ownTabView(stopped, true, false, null).title, 'Greenroom is in its own window');
  assert.strictEqual(Rules.ownTabView(Rules.controlsState({ live: true, roomState: 'ok', conn: 'ok', step: 'live' }), true, true).title, 'Greenroom is in its own window');   // the window is gone
  for (const t of ['focus', 'focused', 'unfocused']) assert.deepStrictEqual(Rules.controlsMessage({ t }), { t });
});

test('rules: a valid code never lands on the editable code form (own window or tab), "code again" bug 2026-12-18', () => {
  const S = (o) => Rules.startScreen(o);
  // The own window: knocks at once, an error shows the trouble screen, never the form.
  assert.strictEqual(S({ inOwnWindow: true, hasValidCode: true, typedByUser: false, lastError: '' }), 'knock');
  for (const e of ['The host didn’t let you in.', 'That code no longer works.', 'Too many tries.', 'x']) assert.strictEqual(S({ inOwnWindow: true, hasValidCode: true, typedByUser: false, lastError: e }), 'trouble');
  // A normal tab with a valid code: the ready screen, with or without an old error.
  assert.strictEqual(S({ inOwnWindow: false, hasValidCode: true, typedByUser: false, lastError: '' }), 'start');
  assert.strictEqual(S({ inOwnWindow: false, hasValidCode: true, typedByUser: false, lastError: 'x' }), 'start');
  // No code, or the presenter asked for the form: the form, in either window.
  for (const own of [true, false]) {
    assert.strictEqual(S({ inOwnWindow: own, hasValidCode: false, typedByUser: false, lastError: '' }), 'code');
    assert.strictEqual(S({ inOwnWindow: own, hasValidCode: false, typedByUser: false, lastError: 'bad' }), 'code');
    assert.strictEqual(S({ inOwnWindow: own, hasValidCode: true, typedByUser: true, lastError: '' }), 'code');
    assert.strictEqual(S({ inOwnWindow: own, hasValidCode: true, typedByUser: true, lastError: 'bad' }), 'code');
  }
  assert.strictEqual(S(), 'code');
});

test('rules: the code a page starts from (address, then remembered), its line and the trouble words', () => {
  assert.strictEqual(Rules.startCode('397773', ''), '397773');
  assert.strictEqual(Rules.startCode('397 773', '111111'), '397773');
  assert.strictEqual(Rules.startCode('demo-setup', '483920'), '483920');   // the address is no code: the remembered one
  assert.strictEqual(Rules.startCode('', ''), '');
  assert.strictEqual(Rules.startCode('12', '34'), '');
  assert.strictEqual(Rules.startLine('397773'), 'Code 397 773');
  assert.strictEqual(Rules.startLine('483920'), 'Code 483 920');
  assert.strictEqual(Rules.startLine('12'), '');
  assert.deepStrictEqual([Rules.START_VIEW.title, Rules.START_VIEW.button, Rules.START_VIEW.other, Rules.START_VIEW.again],
    ['Present on the audience screen', 'Start', 'Use a different code', 'Try again']);
  assert.strictEqual(Rules.troubleLine('That session has ended.'), 'That session has ended.');
  assert.match(Rules.troubleLine(''), /Try again/);
  assert.match(Rules.troubleLine(null), /Try again/);
});

test('rules: the own window verdict holds when the address changes (go= stripped, hash only, no toolbar info)', () => {
  assert.strictEqual(Rules.ownWindowVerdict({ name: 'greenroom-present', toolbarVisible: true, opener: false }), 'own');
  assert.strictEqual(Rules.ownWindowVerdict({ name: '', toolbarVisible: false, opener: true }), 'own');
  assert.strictEqual(Rules.ownWindowVerdict({ name: '', toolbarVisible: undefined, opener: true }), 'tab');   // only the name or the toolbar decide; the page also keeps gr.own
  // The address the popup gets carries the code even when the opener's own address already had go= or a query.
  assert.strictEqual(Rules.ownWindowUrl('https://x.test/present/?go=abc#111111', '397773', 'n1'), 'https://x.test/present/?go=n1#397773');
  assert.strictEqual(Rules.ownWindowUrl('https://x.test/present/?a=1&go=abc', '397773', 'n1'), 'https://x.test/present/?a=1&go=n1#397773');
  // A window with an error still restarts when it is pointed at the same code again (it must not sit on the trouble screen).
  assert.strictEqual(Rules.ownHashAction({ given: '397773', code: '397773', ended: false, scr: 'trouble' }), 'restart');
});

test('rules: after a server restart the page asks again every 3 s for 90 s, then gives up', () => {
  assert.strictEqual(Rules.vanishGraceMs, 90000);
  assert.strictEqual(Rules.vanishRetryMs, 3000);
  assert.strictEqual(Rules.vanishedStillWaiting(0, 5), false);            // never vanished
  assert.strictEqual(Rules.vanishedStillWaiting(100000, 99999), true);
  assert.strictEqual(Rules.vanishedStillWaiting(100000, 100000), false);
});

// ---------- Chrome on Linux (owner, 2026-12-18): it knows no built-in panel, so every screen says isInternal false (or nothing)
test('linux: platformOf, the extend hint and the share words; Mac and Windows stay as they were', () => {
  assert.strictEqual(Rules.platformOf('Linux', ''), 'linux');
  assert.strictEqual(Rules.platformOf('', 'Mozilla/5.0 (X11; Ubuntu; Linux x86_64) Chrome/131'), 'linux');
  assert.strictEqual(Rules.platformOf(undefined, 'Mozilla/5.0 (Linux; Android 14) Chrome/131 Mobile'), 'other');
  assert.strictEqual(Rules.platformOf(undefined, 'Mozilla/5.0 (X11; CrOS x86_64 14541.0.0) Chrome/131'), 'other');
  assert.strictEqual(Rules.platformOf('Chrome OS', ''), 'other');
  assert.match(Rules.extendHint('linux'), /Settings › Displays and choose Join Displays \(or Extend\)/);
  assert.match(Rules.stepView('extend', { platform: 'linux' }).line, /Join Displays/);
  assert.match(Rules.stepView('share', { platform: 'linux' }).line, /Entire Screen/);
  assert.match(Rules.stepView('share', { platform: 'mac' }).line, /^In the list, pick your laptop screen/);
});

test('linux: all isInternal false or undefined is unknown, never "the audience screen"', () => {
  const a = { isPrimary: true, left: 0, top: 0, width: 1920, height: 1080 }, b = { isPrimary: false, left: 1920, top: 0, width: 1280, height: 720 };
  for (const flag of [false, undefined]) {
    const screens = [{ ...a, isInternal: flag }, { ...b, isInternal: flag }];
    assert.strictEqual(Rules.internalKnown(screens), false);
    // the laptop screen is accepted whichever one it is (it used to be refused forever)
    assert.strictEqual(Rules.shareVerdict({ surface: 'monitor', settings: { width: 1920, height: 1080 }, screens, dpr: 1 }).ok, true);
    assert.strictEqual(Rules.shareVerdict({ surface: 'monitor', settings: { width: 1280, height: 720 }, screens, dpr: 1 }).ok, true);
    // with the tab's own screen known (the laptop), the list becomes trustworthy
    const r = Rules.resolveInternal(screens, 1);
    assert.deepStrictEqual(r.map((s) => s.isInternal), [false, true]);
    assert.strictEqual(Rules.shareVerdict({ surface: 'monitor', settings: { width: 1920, height: 1080 }, screens: r, dpr: 1 }).ok, false, 'now the other one is the audience screen');
    assert.strictEqual(Rules.shareVerdict({ surface: 'monitor', settings: { width: 1280, height: 720 }, screens: r, dpr: 1 }).ok, true);
    assert.strictEqual(Rules.pickRoomScreen(r, 1, []), 0);
    assert.strictEqual(Rules.roomVerdict({ fullscreen: true, detailsKnown: true, currentIsInternal: r[0].isInternal, isExtended: true }), 'show');
    assert.strictEqual(Rules.roomVerdict({ fullscreen: true, detailsKnown: true, currentIsInternal: r[1].isInternal, isExtended: true }), 'hide');
    // no idea which is the laptop: undefined (not false), the rest decides
    const u = Rules.resolveInternal(screens, -1);
    assert.deepStrictEqual(u.map((s) => s.isInternal), [undefined, undefined]);
  }
  // a real Mac list is left alone
  const mac = [{ isInternal: true, width: 1512, height: 982 }, { isInternal: false, width: 1920, height: 1080 }];
  assert.strictEqual(Rules.resolveInternal(mac, 1), mac);
  // a single screen is left alone
  assert.deepStrictEqual(Rules.resolveInternal([{ isInternal: false, width: 1, height: 1 }], 0).map((s) => s.isInternal), [undefined]);
});

test('linux: two screens of one size, told apart only by where the tab sat', () => {
  const s = (i) => ({ isInternal: false, isPrimary: i === 0, left: i * 1920, top: 0, width: 1920, height: 1080 });
  const screens = [s(0), s(1)];
  assert.strictEqual(Rules.shareVerdict({ surface: 'monitor', settings: { width: 1920, height: 1080 }, screens, dpr: 1 }).ok, true, 'cannot be told by size: accepted');
  assert.strictEqual(Rules.bigScreenVerdict({ currentIsInternal: undefined, sameSize: true }), 'ask');
  const r = Rules.resolveInternal(screens, 0);
  assert.strictEqual(Rules.pickRoomScreen(r, 0, []), 1);
  assert.strictEqual(Rules.bigScreenVerdict({ currentIsInternal: r[1].isInternal, sameSize: true }), 'yes');
  assert.strictEqual(Rules.bigScreenVerdict({ currentIsInternal: r[0].isInternal, sameSize: true }), 'no');
  // unknown, sent to a screen: the target counts as the big one
  assert.strictEqual(Rules.roomVerdict({ fullscreen: true, detailsKnown: true, currentIsInternal: undefined, currentIsTarget: true, isExtended: true }), 'show');
  assert.strictEqual(Rules.roomVerdict({ fullscreen: true, detailsKnown: true, currentIsInternal: undefined, currentIsTarget: false, isExtended: true }), 'hide');
  assert.strictEqual(Rules.roomVerdict({ fullscreen: true, detailsKnown: true, currentIsInternal: true, currentIsTarget: true, isExtended: true }), 'hide');
});

test('linux: an "Entire screen" that is both screens stitched together is refused', () => {
  const screens = [{ isInternal: false, isPrimary: true, left: 0, top: 0, width: 1920, height: 1080 }, { isInternal: false, left: 1920, top: 0, width: 1280, height: 720 }];
  assert.strictEqual(Rules.capturedWholeDesktop({ width: 3200, height: 1080 }, screens, 1), true);
  const r = Rules.shareVerdict({ surface: 'monitor', settings: { width: 3200, height: 1080 }, screens, dpr: 1 });
  assert.strictEqual(r.ok, false); assert.strictEqual(r.note, 'That is both screens. Pick only your laptop screen'); assert.strictEqual(r.again, 'Share again');
  // in device pixels, and stacked screens
  assert.strictEqual(Rules.capturedWholeDesktop({ width: 6400, height: 2160 }, screens, 2), true);
  const stacked = [{ left: 0, top: 0, width: 1920, height: 1080 }, { left: 0, top: 1080, width: 1920, height: 1080 }];
  assert.strictEqual(Rules.capturedWholeDesktop({ width: 1920, height: 2160 }, stacked, 1), true);
  // one screen, or one screen's size, is not the desktop
  assert.strictEqual(Rules.capturedWholeDesktop({ width: 1920, height: 1080 }, screens, 1), false);
  assert.strictEqual(Rules.capturedWholeDesktop({ width: 1920, height: 1080 }, [screens[0]], 1), false);
  assert.strictEqual(Rules.capturedWholeDesktop(null, screens, 1), false);
  // the same on a Mac list stays refused too, and a normal Mac capture is still fine
  const mac = [{ isInternal: true, left: 0, top: 0, width: 1512, height: 982 }, { isInternal: false, left: 1512, top: 0, width: 1920, height: 1080 }];
  assert.strictEqual(Rules.shareVerdict({ surface: 'monitor', settings: { width: 3024, height: 1964 }, screens: mac, dpr: 2 }).ok, true);
});

// ---------- The Projector share flow (stage-webrtc.md S27, owner 2026-12-18)
test('S27 setupStep: projector on is only Share, then Live (no extend, allow, go, browser, lost)', () => {
  const base = { canCapture: true, projector: true };
  assert.strictEqual(Rules.setupStep(base), 'pshare');
  // none of the room facts matter: no screen details, not extended, no permission
  assert.strictEqual(Rules.setupStep({ ...base, hasScreenDetails: false, isExtended: false, permission: 'prompt' }), 'pshare');
  assert.strictEqual(Rules.setupStep({ ...base, shared: true }), 'plive');
  assert.strictEqual(Rules.setupStep({ ...base, shared: true, surface: 'window', isExtended: false, wasLive: true, fullscreen: false }), 'plive', 'a window or tab share is fine, and no lost screen');
  assert.strictEqual(Rules.setupStep({ canCapture: false, projector: true }), 'laptop');
  for (const o of [{}, { shared: true }, { isExtended: false }, { hasScreenDetails: false }, { wasLive: true, wasLost: true }]) {
    assert.ok(['pshare', 'plive'].includes(Rules.setupStep({ ...base, ...o })), JSON.stringify(o));
  }
});

test('S27 setupStep: projector false or absent keeps the room flow exactly (an old Mac)', () => {
  const ready = { canCapture: true, hasScreenDetails: true, isExtended: true, permission: 'granted' };
  for (const projector of [undefined, false, null]) {
    assert.strictEqual(Rules.setupStep({ ...ready, projector }), 'share');
    assert.strictEqual(Rules.setupStep({ canCapture: true, hasScreenDetails: false, projector }), 'browser');
    assert.strictEqual(Rules.setupStep({ ...ready, isExtended: false, projector }), 'extend');
    assert.strictEqual(Rules.setupStep({ ...ready, permission: 'prompt', projector }), 'allow');
  }
});

test('S27 flowFor: switching rules (E1, E3, E4, E12)', () => {
  assert.strictEqual(Rules.flowFor({}), 'room');
  assert.strictEqual(Rules.flowFor({ projector: false }), 'room');
  assert.strictEqual(Rules.flowFor({ projector: true }), 'share', 'E4: before Go');
  assert.strictEqual(Rules.flowFor({ projector: true, roomLive: true }), 'room', 'E3: live in room mode keeps going');
  assert.strictEqual(Rules.flowFor({ projector: true, roomLive: false }), 'share', 'E3/E12: left full screen or unplugged');
  assert.strictEqual(Rules.flowFor({ projector: false, soLive: true }), 'share', 'E1: off while live in the share flow: no room steps');
  assert.strictEqual(Rules.flowFor({ projector: undefined, soLive: true }), 'share');
  assert.strictEqual(Rules.flowFor({ projector: true, soLive: true, roomLive: true }), 'share');
});

test('S27 E3/E4/E12: a share already made is kept when the audience screen turns on', () => {
  // mid room set-up, a whole screen shared, Projector turns on -> live at once
  const mid = { canCapture: true, hasScreenDetails: true, isExtended: true, permission: 'granted', shared: true, surface: 'monitor', fullscreen: false };
  assert.strictEqual(Rules.setupStep(mid), 'go');
  assert.strictEqual(Rules.setupStep({ ...mid, projector: true }), 'plive');
  // live in the room flow with the Projector on: still the room's live step until full screen or the big screen goes
  const live = { ...mid, fullscreen: true, currentIsInternal: false, wasLive: true, projector: true, roomLive: true };
  assert.strictEqual(Rules.setupStep(live), 'live');
  // the big screen is unplugged: not "lost", the share flow
  const unplugged = { ...live, isExtended: false, fullscreen: false, roomLive: Rules.roomLiveNow({ wasLive: true, mode: 'room', fullscreen: false, extended: false }) };
  assert.strictEqual(Rules.setupStep(unplugged), 'plive');
  // the same unplug with the Projector off is the existing lost screen
  assert.strictEqual(Rules.setupStep({ ...unplugged, projector: false, roomLive: false }), 'lost');
});

test('S27 roomLiveNow: really live on the audience screen', () => {
  const o = { wasLive: true, mode: 'room', fullscreen: true, extended: true };
  assert.strictEqual(Rules.roomLiveNow(o), true);
  assert.strictEqual(Rules.roomLiveNow({ ...o, extended: undefined }), true, 'Safari and Firefox know nothing about extended');
  assert.strictEqual(Rules.roomLiveNow({ ...o, extended: false }), false, 'the unplug beats the full-screen event');
  assert.strictEqual(Rules.roomLiveNow({ ...o, fullscreen: false }), false);
  assert.strictEqual(Rules.roomLiveNow({ ...o, wasLive: false }), false);
  assert.strictEqual(Rules.roomLiveNow({ ...o, mode: null }), false);
});

test('S27 debounceCaps (E5): the flow moves only after 2 s of the same caps', () => {
  const T = Rules.CAPS_DEBOUNCE_MS;
  assert.strictEqual(T, 2000);
  let st = Rules.debounceCaps(null, { projector: true }, 0);
  assert.strictEqual(st.eff, true); assert.strictEqual(st.changed, true, 'the first caps is adopted at once');
  st = Rules.debounceCaps(st, { projector: false }, 100);
  assert.strictEqual(st.eff, true); assert.strictEqual(st.changed, false);
  st = Rules.debounceCaps(st, { projector: true }, 600);        // flicker back
  assert.strictEqual(st.eff, true); assert.strictEqual(st.changed, false);
  st = Rules.debounceCaps(st, { projector: false }, 700);
  st = Rules.debounceCaps(st, { projector: false }, 700 + T - 1);
  assert.strictEqual(st.eff, true, 'not yet');
  st = Rules.debounceCaps(st, { projector: false }, 700 + T);
  assert.strictEqual(st.eff, false); assert.strictEqual(st.changed, true);
  st = Rules.debounceCaps(st, { projector: false }, 700 + T + 50);
  assert.strictEqual(st.changed, false, 'said once');
});

test('S27 debounceCaps: the reason counts, caps without projector change nothing', () => {
  let st = Rules.debounceCaps(null, { projector: false }, 0);
  assert.strictEqual(st.eff, false); assert.strictEqual(st.reason, '');
  st = Rules.debounceCaps(st, { projector: false, reason: 'noDisplay' }, 10);
  assert.strictEqual(st.reason, '');
  st = Rules.debounceCaps(st, { projector: false, reason: 'noDisplay' }, 2010);
  assert.strictEqual(st.reason, 'noDisplay'); assert.strictEqual(st.changed, true);
  const old = Rules.debounceCaps(null, { fps: 60 }, 5);    // an old Mac: no projector key at all
  assert.strictEqual(old.eff, null);
  assert.strictEqual(Rules.debounceCaps(null, { projector: true, reason: 'noDisplay' }, 0).reason, 'noDisplay', 'This Mac / hop device with no display: still share-only, with the note');
  assert.strictEqual(Rules.debounceCaps(null, { projector: true, reason: 'off' }, 0).reason, 'off');
  assert.strictEqual(Rules.debounceCaps(null, { projector: false, reason: 'off' }, 0).reason, '', '"off" only goes with true');
  assert.strictEqual(Rules.debounceCaps(null, { projector: true, reason: 'junk' }, 0).reason, '');
  assert.strictEqual(Rules.flowFor({ projector: true }), 'share', 'an audience screen that is not showing yet never sends the presenter to the HDMI steps');
  assert.strictEqual(Rules.shareOnlyNote({ projector: true, reason: 'noDisplay' }), Rules.NO_DISPLAY_LINE);
  assert.strictEqual(Rules.shareOnlyNote({ projector: true, reason: 'off' }), Rules.PROJECTOR_OFF_LINE);
  assert.strictEqual(Rules.shareOnlyNote({ projector: true, reason: '' }), '');
});

test('S27 stepView words: share-only', () => {
  const s = Rules.stepView('pshare', { platform: 'mac' });
  assert.strictEqual(s.title, 'Share your screen');
  assert.strictEqual(s.line, 'Greenroom shows it on the audience screen.');
  assert.strictEqual(s.button, 'Share screen');
  assert.strictEqual(s.note, '');
  assert.match(Rules.stepView('pshare', { platform: 'linux' }).note, /Entire Screen/);
  assert.strictEqual(Rules.stepView('pshare', { stopped: true }).button, 'Share again', 'E8');
  const l = Rules.stepView('plive', {});
  assert.strictEqual(l.title, 'You’re on the audience screen'); assert.strictEqual(l.button, 'Stop sharing'); assert.strictEqual(l.note, '');
  for (const step of ['pshare', 'plive']) for (const platform of ['mac', 'windows', 'linux']) {
    const v = Rules.stepView(step, { platform });
    assert.ok(!/extend|full screen|Allow|laptop/i.test(v.title + v.line + v.button), step + platform);
  }
});

test('S27 stepView words: the calm notes (E1, E2, E3)', () => {
  assert.strictEqual(Rules.stepView('plive', { projector: false }).note, 'The audience screen is off on the Mac. Keep sharing: the recording still gets your screen.');
  assert.strictEqual(Rules.stepView('plive', { projector: false, reason: 'noDisplay' }).note, 'The audience screen isn’t showing right now. Keep sharing.');
  assert.strictEqual(Rules.stepView('plive', { projector: true, back: true }).note, 'Back on the audience screen');
  assert.strictEqual(Rules.stepView('plive', { projector: true }).note, '');
  assert.strictEqual(Rules.stepView('plive', {}).note, '', 'caps not heard: nothing said');
  assert.match(Rules.stepView('plive', { quiet: true, projector: false }).note, /^Nothing new is coming/, 'a hidden window comes first');
  assert.strictEqual(Rules.stepView('live', { projector: true }).note, 'Greenroom’s audience screen is on. You can unplug the audience screen from this laptop and leave full screen.');
  assert.strictEqual(Rules.stepView('live', {}).note, '');
  assert.strictEqual(Rules.stepView('live', {}).title, 'You’re live', 'the room flow is unchanged');
});

test('S27 shareOnlyOptions: a screen by default, window or tab accepted, switching allowed; room keeps exclude (E10)', () => {
  const o = Rules.shareOnlyOptions({ width: 1440, height: 900, dpr: 2 });
  assert.strictEqual(o.video.displaySurface, 'monitor');   // a hint only
  assert.strictEqual(o.surfaceSwitching, 'include'); assert.strictEqual(o.selfBrowserSurface, 'exclude');
  assert.strictEqual(o.monitorTypeSurfaces, 'include'); assert.strictEqual(o.audio, false);
  assert.strictEqual(Rules.shareOptions({ width: 1440, height: 900, dpr: 2 }).surfaceSwitching, 'exclude');
  assert.deepStrictEqual(Rules.pickerStepsShareOnly('mac'), ['Entire screen', 'Choose a screen', 'Share']);
  assert.deepStrictEqual(Rules.pickerStepsShareOnly('windows'), ['Entire screen', 'Your screen', 'Share']);
});

test('S27 the browser gates: any desktop browser that can capture may knock; the room flow still needs screen details', () => {
  const safari = { canCapture: true, mobile: false, ua: 'Mozilla/5.0 (Macintosh) Version/17 Safari/605' };
  assert.strictEqual(Rules.canKnockHere(safari), true, 'Safari and Firefox can knock');
  assert.strictEqual(Rules.canPresentHere({ ...safari, hasScreenDetails: false }), false, 'but cannot do the room flow');
  assert.strictEqual(Rules.canKnockHere({ ...safari, canCapture: false }), false);
  assert.strictEqual(Rules.canKnockHere({ ...safari, mobile: true }), false);
  assert.strictEqual(Rules.canKnockHere({ canCapture: true, ua: 'Mozilla/5.0 (iPhone) Mobile' }), false);
  assert.strictEqual(Rules.canKnockHere({}), false);
  // the Browser step only appears for the room flow, i.e. when the Mac's projector is off or silent
  assert.strictEqual(Rules.setupStep({ canCapture: true, hasScreenDetails: false, projector: true }), 'pshare');
  assert.strictEqual(Rules.setupStep({ canCapture: true, hasScreenDetails: false, projector: false }), 'browser');
  assert.strictEqual(Rules.setupStep({ canCapture: true, hasScreenDetails: false }), 'browser');
});

test('hot switch: role state and words come from caps.standby only', () => {
  assert.strictEqual(Rules.roleState({ standby: true }), 'standby');
  assert.strictEqual(Rules.roleState({ standby: false }), 'onair');
  assert.strictEqual(Rules.roleState({}), '');
  assert.strictEqual(Rules.roleState({ standby: 'yes' }), '');
  assert.strictEqual(Rules.roleState(null), '');
  assert.deepStrictEqual(Rules.roleWords('onair'), { badge: 'On air', line: '' });
  assert.deepStrictEqual(Rules.roleWords('standby'), { badge: 'Standing by', line: 'You’re connected. The host will put you on.' });
  assert.strictEqual(Rules.roleWords('').badge, '');
});

test('hot switch: the standby level is small, slow, even and never larger than the source', () => {
  assert.deepStrictEqual(Rules.STANDBY, { width: 320, fps: 2, bitrate: 150000 });
  const a = Rules.standbyLevel(1920, 1080);
  assert.deepStrictEqual(a, { fps: 2, size: { w: 320, h: 180 }, bitrate: 150000 });
  const b = Rules.standbyLevel(1470, 956);
  assert.ok(b.size.w <= 320 && b.size.w % 2 === 0 && b.size.h % 2 === 0);
  assert.ok(Math.abs(b.size.w / b.size.h - 1470 / 956) < 0.02);
  assert.deepStrictEqual(Rules.standbyLevel(200, 100).size, { w: 200, h: 100 });
  assert.deepStrictEqual(Rules.standbyLevel(201, 101).size, { w: 200, h: 100 });
  assert.strictEqual(Rules.standbyLevel(0, 0).size, null);
});

test('hot switch: standby drops the target frame rate and the track tune; two-argument calls are unchanged', () => {
  assert.strictEqual(Rules.targetFps(60, 'great', true), 2);
  assert.strictEqual(Rules.targetFps(30, '', true), 2);
  assert.strictEqual(Rules.targetFps(60, 'great', false), 60);
  assert.strictEqual(Rules.targetFps(60, 'great'), 60);
  assert.deepStrictEqual(Rules.trackTune(30, true), { maxBitrate: 250000, maxFramerate: 2 });
  assert.deepStrictEqual(Rules.trackTune(30), { maxBitrate: 6000000, maxFramerate: 30 });
});

test('hot switch: bye with reason room-screen says why, and does not rejoin', () => {
  const b = Rules.byeAction({ reason: 'room-screen' });
  assert.strictEqual(b.rejoin, false);
  assert.strictEqual(b.message, 'The host switched the audience screen to the presenter’s laptop. You’re no longer needed on stage.');
});

// ---- S29: the Mac's mode is explicit and known before any step
const waitIn = (o) => Object.assign({ canCapture: true, hasScreenDetails: true, isExtended: false, permission: "prompt" }, o);
test('S29 unknown mode: the page waits ("Getting ready"), never the extend steps', () => {
  const waiting = Rules.modeWaiting({ mode: null, projector: undefined });
  assert.strictEqual(waiting, true);
  assert.strictEqual(Rules.setupStep(waitIn({ waiting })), 'wait');
  const v = Rules.stepView('wait', {});
  assert.match(v.title, /Getting ready/); assert.strictEqual(v.button, '');
  assert.deepStrictEqual(Rules.stepIndicator('wait'), []);
  assert.strictEqual(Rules.modeWaiting({ mode: null, projector: undefined, gaveUp: true }), false, 'an old Mac that never speaks: after the wait, room');
  assert.strictEqual(Rules.setupStep(waitIn({ waiting: false })), 'extend');
  assert.strictEqual(Rules.setupStep({ canCapture: false, waiting: true }), 'laptop', 'a phone still says so');
  assert.strictEqual(Rules.MODE_WAIT_MS > 4000, true);
});

test('S29 mode from the admit answer comes before caps: share flow at once, no extend step', () => {
  let st = Rules.modeEvent(Rules.modeStart(), { kind: 'admit', mode: 'share' });
  assert.deepStrictEqual([st.mode, st.from, st.changed], ['share', 'admit', true]);
  assert.strictEqual(Rules.modeWaiting({ mode: st.mode }), false);
  const step = Rules.setupStep(waitIn({ mode: st.mode, waiting: false }));
  assert.strictEqual(step, 'pshare', 'Hop device: Share your screen, not the extended display');
  assert.strictEqual(Rules.flowFor({ mode: 'share' }), 'share');
  assert.strictEqual(Rules.flowFor({ mode: 'room' }), 'room');
  assert.strictEqual(Rules.modeEvent(Rules.modeStart(), { kind: 'admit', mode: 'bogus' }).mode, null);
});

test('S29 caps later override the admit answer; the admit answer never overrides caps', () => {
  let st = Rules.modeEvent(Rules.modeStart(), { kind: 'admit', mode: 'share' });
  st = Rules.modeEvent(st, { kind: 'caps', mode: 'room', projector: false, seq: 1 });
  assert.deepStrictEqual([st.mode, st.from, st.seq, st.changed], ['room', 'caps', 1, true]);
  const late = Rules.modeEvent(st, { kind: 'admit', mode: 'share' });
  assert.strictEqual(late.mode, 'room', 'the Mac\u2019s own word is newer than the service\u2019s');
  assert.strictEqual(late.changed, false);
});

test('S29 stale caps (a lower seq) are ignored; equal or higher count', () => {
  let st = Rules.modeEvent(Rules.modeStart(), { kind: 'caps', mode: 'room', seq: 5 });
  const old = Rules.modeEvent(st, { kind: 'caps', mode: 'share', seq: 4 });
  assert.strictEqual(old.stale, true); assert.strictEqual(old.mode, 'room');
  assert.strictEqual(Rules.modeEvent(st, { kind: 'caps', mode: 'share', seq: 6 }).mode, 'share');
  assert.strictEqual(Rules.modeEvent(st, { kind: 'caps', mode: 'share', seq: 5 }).stale, false);
});

test('S29 a reconnect re-requests: a new link restarts the numbers, keeps the mode, lets the service update it, and asks again until heard', () => {
  let st = Rules.modeEvent(Rules.modeStart(), { kind: 'caps', mode: 'share', seq: 9 });
  st = Rules.modeNewLink(st);
  assert.deepStrictEqual([st.mode, st.seq], ['share', -1]);
  assert.strictEqual(Rules.modeEvent(st, { kind: 'caps', mode: 'room', seq: 1 }).stale, false, 'the new Mac peer counts from 1 again');
  assert.strictEqual(Rules.modeEvent(st, { kind: 'admit', mode: 'room' }).mode, 'room', 'the join answer may say it changed while the link was down');
  assert.strictEqual(Rules.capsAskAgain({ known: false, asks: 1, lastAt: 1000, now: 3600 }), true);
  assert.strictEqual(Rules.capsAskAgain({ known: false, asks: 1, lastAt: 1000, now: 2000 }), false, 'not before 2.5 s');
  assert.strictEqual(Rules.capsAskAgain({ known: true, asks: 1, lastAt: 1000, now: 9000 }), false, 'heard: stop asking');
  assert.strictEqual(Rules.capsAskAgain({ known: false, asks: 3, lastAt: 1000, now: 9000 }), false, 'at most three asks');
});

test('S29 mode change mid-session moves the flow, and live stays live (soLive / roomLive)', () => {
  assert.strictEqual(Rules.flowFor({ mode: 'room' }), 'room');
  assert.strictEqual(Rules.flowFor({ mode: 'share' }), 'share', 'host switched to Hop device while the presenter is at the extend step');
  assert.strictEqual(Rules.flowFor({ mode: 'share', roomLive: true }), 'room', 'live and full screen on the audience screen: stays until they leave it');
  assert.strictEqual(Rules.flowFor({ mode: 'share', roomLive: false }), 'share');
  assert.strictEqual(Rules.flowFor({ mode: 'room', soLive: true }), 'share', 'live in the share flow stays share');
  assert.strictEqual(Rules.setupStep(waitIn({ mode: 'room', shared: true, soLive: false })), 'extend');
  assert.strictEqual(Rules.setupStep(waitIn({ mode: 'share', shared: true })), 'plive');
});

test('S29 an old Mac without `mode` still works through `projector`', () => {
  let st = Rules.modeEvent(Rules.modeStart(), { kind: 'caps', projector: true });
  assert.strictEqual(st.mode, 'share');
  assert.strictEqual(Rules.modeEvent(Rules.modeStart(), { kind: 'caps', projector: false }).mode, 'room');
  assert.strictEqual(Rules.modeEvent(Rules.modeStart(), { kind: 'caps' }).mode, null);
  assert.strictEqual(Rules.flowFor({ projector: true }), 'share');
  assert.strictEqual(Rules.flowFor({ projector: false }), 'room');
  assert.strictEqual(Rules.modeWaiting({ mode: null, projector: true }), false);
  assert.strictEqual(Rules.modeWaiting({ mode: null, projector: false }), false);
  assert.strictEqual(Rules.setupStep(waitIn({ projector: true, waiting: false })), 'pshare');
});

test('hot switch: the page says what a switch did, in the rules words', () => {
  assert.strictEqual(Rules.roleChangeLine('onair', 'standby'), 'You’re off the audience screen now.');
  assert.strictEqual(Rules.roleChangeLine('standby', 'onair'), 'You’re in the recording.');
  assert.strictEqual(Rules.roleChangeLine('standby', 'standby'), '');
  assert.strictEqual(Rules.roleChangeLine('', 'onair'), '');
});

test('screen gone (B): ended, muted or a vanished display say none; a still slide on a display that is there says live', () => {
  const S = Rules.screenState;
  assert.strictEqual(S({}), 'live');
  assert.strictEqual(S({ ended: true }), 'none');
  assert.strictEqual(S({ muted: true }), 'none');
  assert.strictEqual(S({ listedAtStart: true, listedNow: false }), 'none');
  assert.strictEqual(S({ listedAtStart: true, listedNow: true }), 'live');
  assert.strictEqual(S({ listedAtStart: false, listedNow: false }), 'live', 'a display never matched cannot be called gone');
  assert.deepStrictEqual(Rules.screenMessage('none'), { type: 'screen', state: 'none' });
  assert.deepStrictEqual(Rules.screenMessage('live'), { type: 'screen', state: 'live' });
  assert.deepStrictEqual(Rules.screenMessage('x'), { type: 'screen', state: 'live' });
  const sc = (w, h) => ({ width: w, height: h });
  assert.strictEqual(Rules.screenListed({ width: 3024, height: 1964 }, [sc(1512, 982), sc(1920, 1080)]), true);
  assert.strictEqual(Rules.screenListed({ width: 3024, height: 1964 }, [sc(1920, 1080)]), false);
  assert.strictEqual(Rules.screenListed({}, [sc(1920, 1080)]), true);
  assert.strictEqual(Rules.screenListed({ width: 100, height: 100 }, []), true);
});

// ---- the audience screen on this laptop, chosen at the Mac while the share goes on (plans/rooms/briefs/day-13)
const bigOn = { want: true, can: true, whole: true, second: true, onBig: false, wasLive: false, refused: false, platform: 'mac', own: true };

test('big: caps.big is read, and anything else is an older Mac', () => {
  assert.deepStrictEqual(Rules.bigAsk({ want: true, ask: 2 }), { want: true, ask: 2 });
  assert.deepStrictEqual(Rules.bigAsk({ want: false, later: 'ignored' }), { want: false, ask: 0 });
  for (const raw of [undefined, null, true, 'yes', {}, { want: 'true' }, { ask: 1 }]) assert.strictEqual(Rules.bigAsk(raw), null);
  assert.deepStrictEqual([[{ want: true, ask: 0 }, { want: true, ask: 1 }], [{ want: true, ask: 1 }, { want: true, ask: 1 }], [null, { want: true, ask: 3 }], [{ want: false, ask: 0 }, { want: true, ask: 1 }]]
    .map(([a, b]) => Rules.bigReminded(a, b)), [true, false, false, false]);
});

test('big: an older Mac leaves every flow as it was', () => {
  for (const o of [{}, { mode: 'room' }, { mode: 'share' }, { projector: true }, { projector: false }, { soLive: true, mode: 'room' }, { mode: 'share', roomLive: true }]) {
    assert.strictEqual(Rules.flowFor(Object.assign({ bigWant: undefined }, o)), Rules.flowFor(o));
    assert.strictEqual(Rules.flowFor(Object.assign({ bigWant: false }, o)), Rules.flowFor(o));
  }
});

test('big: a wished-for laptop stays in the share flow until it is full screen on the audience screen', () => {
  assert.strictEqual(Rules.flowFor({ bigWant: true, mode: 'room' }), 'share');
  assert.strictEqual(Rules.flowFor({ bigWant: true, projector: false }), 'share');
  assert.strictEqual(Rules.flowFor({ bigWant: true, mode: 'room', roomLive: true }), 'room');
  assert.strictEqual(Rules.setupStep({ canCapture: true, bigWant: true, mode: 'room', shared: false }), 'pshare');
  assert.strictEqual(Rules.setupStep({ canCapture: true, bigWant: true, mode: 'room', soLive: true, shared: true }), 'plive');
});

test('big: the state told to the Mac', () => {
  const s = (o) => Rules.bigState(Object.assign({}, bigOn, o));
  assert.strictEqual(s({ want: false }), 'idle');
  assert.strictEqual(s({ can: false }), 'idle');
  assert.strictEqual(s({ whole: false, second: false }), 'plug', 'plug in first');
  assert.strictEqual(s({ whole: false }), 'reshare');
  assert.strictEqual(s({ whole: false, allowed: false }), 'ready', 'allow before share');
  assert.strictEqual(s({ second: false }), 'plug');
  assert.strictEqual(s({ refused: true }), 'blocked');
  assert.strictEqual(s({}), 'ready');
  assert.strictEqual(s({ onBig: true }), 'live');
  assert.strictEqual(s({ onBig: true, second: false }), 'plug');
  for (const o of [{}, { second: false }, { whole: false }]) assert.strictEqual(s(Object.assign({ wasLive: true }, o)), 'left');
  assert.strictEqual(s({ wasLive: true, onBig: true }), 'live');
  assert.strictEqual(s({ wasLive: true, want: false }), 'idle');
  assert.deepStrictEqual(Rules.bigMessage(Object.assign({}, bigOn, { second: false })), { type: 'big', can: true, second: false, state: 'plug', cards: true });
  assert.deepStrictEqual(Rules.bigMessage({ want: true }), { type: 'big', can: false, second: false, state: 'idle', cards: true });
});

test('guide: one moment, one title, at most one line and one button', () => {
  const v = (o) => Rules.bigMoment(Object.assign({ sharing: true }, bigOn, o));
  const pick = (o) => { const m = v(o); return [m.moment, m.picture, m.title, m.button, m.action]; };
  assert.deepStrictEqual(pick({ second: false }), ['plug', 'plug', 'Plug in the audience screen', '', '']);
  assert.deepStrictEqual([v({ second: false }).swap, v({ second: false }).settings], ['It\u2019s plugged in, but nothing changed', '']);
  assert.deepStrictEqual(pick({ second: false, hint: true }), ['keys', 'keys-mac', 'Give the audience screen its own picture', '', '']);
  assert.strictEqual(v({ second: false, hint: true }).line, 'Press \u2318 and Brightness Down');
  assert.strictEqual(v({ second: false, hint: true }).settings, 'x-apple.systempreferences:com.apple.Displays-Settings.extension');
  assert.strictEqual(v({ second: false, hint: true }).swap, 'It isn\u2019t plugged in yet', 'a way back');
  assert.strictEqual(v({}).swap, '');
  const win = v({ second: false, hint: true, platform: 'windows' });
  assert.deepStrictEqual([win.picture, win.line, win.settings], ['keys-win', 'Press Win + P, then choose Extend', 'ms-settings:display']);
  const lin = v({ second: false, hint: true, platform: 'linux' });
  assert.deepStrictEqual([lin.picture, lin.settings], ['plug', '']);
  assert.deepStrictEqual(pick({}), ['ready', 'ready', 'Ready', 'Show on the audience screen', 'go']);
  assert.strictEqual(v({}).line, 'Keep your slides on this laptop.');
  assert.deepStrictEqual(pick({ allowed: false }), ['allow', 'ready', 'Let Greenroom use both screens', 'Allow screens', 'go']);
  assert.deepStrictEqual(pick({ held: true, wasLive: true }), ['back', 'ready', 'Not on the audience screen', 'Put it back on the audience screen', 'go']);
  assert.strictEqual(v({ up: true }).button, '', 'the window is on its way: nothing to press');
  assert.strictEqual(v({ reminded: true }).line, 'The host is waiting for you.');
  assert.deepStrictEqual(pick({ asking: true }), ['asking', 'asking', 'Click Allow', '', '']);
  assert.strictEqual(v({ again: true }).title, 'Ready', 'there is no \u201cone more press\u201d state');
  // a window open and not full: one line, no title, no button, no question
  for (const o of [{ waits: true }, { waits: true, onBig: true, up: true }]) assert.deepStrictEqual([v(o).moment, v(o).title, v(o).line, v(o).button, v(o).swap], ['click', '', 'Click anywhere to fill the audience screen.', '', '']);
  assert.deepStrictEqual(pick({ refused: true }), ['blocked', 'blocked', 'Allow it here', 'Try again', 'go']);
  assert.deepStrictEqual(pick({ whole: false }), ['reshare', 'reshare', 'Share your whole screen', 'Choose again', 'share']);
  assert.strictEqual(v({ whole: false, sharing: false }).button, 'Share screen');
  assert.deepStrictEqual(pick({ onBig: true }), ['live', 'live', 'You\u2019re on the audience screen', 'Take it off the audience screen', 'unshow']);
  assert.doesNotMatch(JSON.stringify(v({ onBig: true, up: true })), /Fill the screen/, 'full screen is never a button');
  assert.strictEqual(v({ onBig: true, up: true, full: true }).line, 'Connected.');
  assert.deepStrictEqual(pick({ wasLive: true, second: false }), ['left', 'left', 'The cable came out', '', '']);
  assert.deepStrictEqual(pick({ wasLive: true }), ['ready', 'ready', 'Ready', 'Show on the audience screen', 'go']);   // Escape, the screen still there: not the cable
  assert.strictEqual(v({ wasLive: true, second: false, hint: false }).moment, 'left');
  assert.deepStrictEqual(pick({ can: false }), ['browser', 'browser', 'Show the audience screen from this laptop', 'Copy link', 'copy']);
  for (const o of [{}, { can: false }, { second: false }, { second: false, hint: true }, { second: false, hint: true, platform: 'windows' }, { whole: false }, { refused: true }, { wasLive: true, second: false }, { asking: true }, { again: true, own: false }])
    assert.doesNotMatch(JSON.stringify(v(o)), /projector|\bhop\b|big screen|mirror|permission/i);
});

test('guide: a Mac that sends `big` never has the presenter asked whether the slide is there', () => {
  const base = { canCapture: true, hasScreenDetails: true, isExtended: true, permission: 'granted', shared: true, surface: 'monitor', fullscreen: true, sameSize: true, mode: 'room' };
  assert.strictEqual(Rules.setupStep(base), 'confirm');   // an older Mac: as before
  assert.strictEqual(Rules.setupStep(Object.assign({ noAsk: true, secondary: true }, base)), 'live');
  assert.strictEqual(Rules.setupStep(Object.assign({ noAsk: true, secondary: false }, base)), 'go');
  const room = { hidden: false, fullscreen: true, detailsKnown: true, isExtended: true };
  assert.strictEqual(Rules.roomVerdict(room), 'hide');
  assert.strictEqual(Rules.roomVerdict(Object.assign({ secondary: true }, room)), 'show');
});

test('guide: every picture it names is rendered, small enough, and the two settings links are the systems own', () => {
  const fs = require('node:fs'), path = require('node:path');
  const dir = path.join(__dirname, '../../short-link/site/present');
  const src = fs.readFileSync(path.join(dir, 'pictures.js'), 'utf8');
  const map = src.slice(src.indexOf('export const PICS_BIG'), src.indexOf('const ICON'));
  const names = [...map.matchAll(/\["([a-z0-9-]+)"(?:, "([a-z0-9-]+)")?\]/g)].flatMap((m) => [m[1], m[2]]).filter(Boolean);
  assert.ok(names.includes('keys-mac') && names.includes('keys-win'));
  for (const n of names) for (const t of ['light', 'dark']) assert.ok(fs.statSync(path.join(dir, 'img', n + '-' + t + '.webp')).size < 118 * 1024, n + '-' + t);
});

test('big: a closed question is asked again, a refusal is named', () => {
  assert.deepStrictEqual(['prompt', 'denied', 'granted', ''].map(Rules.bigRefusal), ['again', 'blocked', 'blocked', 'blocked']);
});

test('side chat: at most six plain lines; anything else is not ours', () => {
  for (const m of [null, {}, { type: 'caps' }, { type: 'side' }, { type: 'side', chat: 'x' }]) assert.strictEqual(Rules.sideMessage(m), null);
  assert.deepStrictEqual(Rules.sideMessage({ type: 'side', chat: [] }), []);
  const lines = Rules.sideMessage({ type: 'side', chat: Array.from({ length: 9 }, (_, i) => ({ name: 'P' + i, text: 'line ' + i })) });
  assert.deepStrictEqual(lines.map((l) => l.name), ['P3', 'P4', 'P5', 'P6', 'P7', 'P8']);
  assert.deepStrictEqual(Rules.sideMessage({ type: 'side', chat: [null, { name: 5, text: '<b>hi</b>\n\u0007there' }, { name: 'x', text: '  ' }] }), [{ name: '', text: '<b>hi</b> there' }]);
  const long = Rules.sideMessage({ type: 'side', chat: [{ name: 'n'.repeat(99), text: 't'.repeat(999) }] })[0];
  assert.deepStrictEqual([long.name.length, long.text.length], [40, 200]);
});

test('big: the page draws chat as text, tells an older Mac nothing, and still has one capture call', () => {
  const fs = require('node:fs'), path = require('node:path');
  const js = fs.readFileSync(path.join(__dirname, '../../short-link/site/present/present.js'), 'utf8');
  assert.ok(!/sideChat\.innerHTML/.test(js));
  assert.match(js, /function bigSync\(\) \{\n    if \(!big\.ask\) return;/);   // no `big` from the Mac: no `big` message
  assert.strictEqual((js.match(/getDisplayMedia\(/g) || []).length, 1);
});

// ---- a Rooms room (day 19): name and "Share my screen", one waiting screen, live
test('room: only an answer that says room: true is a room; slow, missing or old answers keep the everyday flow', () => {
  assert.strictEqual(Rules.isRoomAnswer(200, { mode: 'share', room: true }), true);
  for (const [status, body] of [[200, { mode: 'share' }], [200, { mode: null }], [200, null], [200, { room: 'yes' }], [404, { room: true }], [0, undefined]]) assert.strictEqual(Rules.isRoomAnswer(status, body), false);
});

test('room: one knock only: a waiting knock is used again for the same code and name, and rejoined once allowed', () => {
  const kept = { code: '483920', name: 'Maya', token: 't', at: 1000 };
  const ask = (o) => Rules.roomKnock(kept, Object.assign({ code: '483920', name: 'Maya', now: 2000 }, o));
  assert.strictEqual(ask(), 't');                                   // reload, Cancel, share ended, a second tab
  assert.strictEqual(ask({ code: '111111' }), '');
  assert.strictEqual(ask({ name: 'Ravi' }), '');
  assert.strictEqual(ask({ now: 1000 + Rules.ROOM_KNOCK_MS }), ''); // the service has dropped it by then
  assert.strictEqual(Rules.roomKnock(null, { code: '483920' }), '');
  assert.deepStrictEqual([[200, 'pending'], [200, 'allowed'], [200, 'declined'], [200, 'expired'], [403, ''], [404, '']].map(([s, st]) => Rules.roomKnockNext(s, st)), ['wait', 'rejoin', 'fresh', 'fresh', 'fresh', 'fresh']);
});

test('room: waiting and connecting are one screen with the same parts; the name screen has the one field and button', () => {
  const w = Rules.roomStep('waiting'), c = Rules.roomStep('connecting');
  assert.strictEqual(w.title, 'Waiting for the host');
  assert.strictEqual(c.title, 'Connecting');
  assert.deepStrictEqual(Object.assign({}, w, { title: '', line: '' }), Object.assign({}, c, { title: '', line: '' }));
  assert.deepStrictEqual([w.leave, w.soft, w.button, w.field], ['Cancel', true, '', false]);
  const n = Rules.roomStep('name');
  assert.deepStrictEqual([n.title, n.field, n.button, n.small], ['What\u2019s your name?', true, 'Share my screen', 'Nothing is shown until the host lets you in.']);
  assert.strictEqual(Rules.roomStep('again').field, false);
  for (const st of ['turnedaway', 'noanswer']) assert.strictEqual(Rules.roomStep(st).button, 'Ask again');
  assert.strictEqual(Rules.roomStep('problem').again, true);
});

test('room: a cancelled picker says nothing; it goes live only once the line is open and the Mac has spoken (or after a wait)', () => {
  assert.strictEqual(Rules.roomPickerLine({ name: 'NotAllowedError', message: 'Permission denied' }), '');
  assert.strictEqual(Rules.roomPickerLine({ name: 'NotAllowedError', message: 'Permission denied by system' }), Rules.SCREEN_RECORDING_HELP);
  assert.strictEqual(Rules.roomGoLive({ controlOpen: false, capsKnown: true }), false);
  assert.strictEqual(Rules.roomGoLive({ controlOpen: true, capsKnown: false, mode: null, liveFor: 0 }), false);
  assert.strictEqual(Rules.roomGoLive({ controlOpen: true, mode: 'share', liveFor: 0 }), true);
  assert.strictEqual(Rules.roomGoLive({ controlOpen: true, liveFor: Rules.ROOM_CAPS_MS }), true);
});

test('room: in the share flow no step asks about screens, so window management waits for the audience screen guide', () => {
  for (const shared of [false, true]) assert.ok(['pshare', 'plive'].includes(Rules.setupStep({ canCapture: true, mode: 'share', shared, hasScreenDetails: true, isExtended: true, permission: 'prompt' })));
});

test('room: before the Mac has said anything, sharing claims nothing about the audience screen', () => {
  const room = Rules.roomSaid({});
  const live = Rules.stepView('plive', { room, projector: true });
  assert.deepStrictEqual([live.title, live.line, live.button], ['You’re sharing your screen', 'The host can show it to everyone.', 'Stop sharing']);
  assert.strictEqual(Rules.stepView('pshare', { room }).line, 'The host can show it to everyone.');
  assert.strictEqual(Rules.stepView('plive', {}).title, 'You’re on the audience screen');   // everyday: as before
});

test('a room’s presenter the service no longer knows is told in a room’s words, with the press that is there', () => {
  const line = 'Another presenter took over, or this code was replaced. Type the code again.';
  assert.strictEqual(Rules.said(line, true), 'You’re no longer presenting. Press Share my screen to ask again.');
  assert.strictEqual(Rules.said(line, false), line);
});

// A restart of the service, met by the knock and not by the poll: the Mac makes the room again, so the page waits for it.
test('a room page waits for a room the service forgot, however the 404 reached it', () => {
  let seen = null;
  const said = [];
  for (const at of [0, 1500, 3100]) { seen = Rules.goneStep(seen, 404, at); said.push(Rules.knockMissed(seen, null, 0, true)); }
  assert.deepStrictEqual(said, ['retry', 'retry', 'vanished']);
  assert.strictEqual(Rules.knockMissed(seen, null, 90000, true), 'over');        // waited its minute and a half already
  assert.strictEqual(Rules.knockMissed(seen, null, 0, false), 'over');           // the everyday page is as it was
  assert.strictEqual(Rules.knockMissed(null, () => {}, 0, true), 'over');        // a code just typed is answered at once
  const page = require('fs').readFileSync(require('path').join(__dirname, '../../short-link/site/present/present.js'), 'utf8');
  assert.match(page, /Rules\.knockMissed\(goneSeen, firstJoin, vanishedUntil, roomPage\)/);
  assert.match(page, /missed === "vanished"\) \{ goneSeen = null; roomVanished\(gen\)/);
});
