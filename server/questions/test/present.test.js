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
  assert.match(Rules.SCREEN_RECORDING_HELP, /Screen Recording, then try again\.$/);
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
  assert.strictEqual(Rules.byeAction({ reason: 'removed' }).rejoin, false);
  assert.match(Rules.byeAction({}).message, /ended/);
  assert.strictEqual(Rules.cleanName('  Priya \n  Raman '), 'Priya Raman');
  assert.strictEqual(Rules.cleanName('x'.repeat(60)), 'x'.repeat(40));
  assert.strictEqual(Rules.cleanName(null), '');
  assert.strictEqual(Rules.knockView('pending').again, false);
  assert.match(Rules.knockView('pending').title, /Waiting for the host to let you in/);
  assert.deepStrictEqual(Rules.knockView('declined'), { title: 'The host didn\u2019t let you in.', again: true });
  assert.match(Rules.knockView('expired').title, /No answer from the host\. Try again/);
  assert.deepStrictEqual(Rules.chunks(40000, 16384), [[0, 16384], [16384, 32768], [32768, 40000]]);
  assert.deepStrictEqual(Rules.chunks(0, 16384), []);
  assert.strictEqual(Rules.scaleDown(3840, 2160), 2); assert.strictEqual(Rules.scaleDown(1280, 720), 1); assert.strictEqual(Rules.scaleDown(0, 0), 1);
});

test('rules: sharp text, full-size capture and the stats message', () => {
  for (const o of [Rules.screenOptions()]) {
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

test('rules S13: the Ready screen has one button, says Present it again after Stop, and says plainly when the browser cannot capture', () => {
  const v = Rules.readyView(true, false);
  assert.strictEqual(v.title, 'Ready to present');
  assert.strictEqual(v.line, 'Your laptop shows on the room screen, with audience questions on top.');
  assert.strictEqual(v.button, 'Present on the room screen'); assert.strictEqual(v.note, '');
  const stopped = Rules.readyView(true, true);
  assert.strictEqual(stopped.button, 'Present it again'); assert.match(stopped.note, /^Presentation stopped\. Nothing is going to the room screen\.$/);
  const phone = Rules.readyView(false, false);   // no getDisplayMedia: phones and tablets
  assert.strictEqual(phone.button, ''); assert.match(phone.line, /needs a laptop browser/);
  assert.deepStrictEqual(Rules.readyView(false, true).button, '');
  assert.deepStrictEqual(Rules.STOP_STEPS, ['tell-mac', 'end-capture', 'leave-fullscreen', 'back-to-ready']);
});

test('Present on the room screen: asks for the whole screen without this page', () => {
  const o = Rules.screenOptions();
  assert.strictEqual(o.video.displaySurface, 'monitor');
  assert.strictEqual(o.selfBrowserSurface, 'exclude');
  assert.strictEqual(o.audio, false);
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

test('room screen: the share kind, the option, and how full screen reaches the other display per browser', () => {
  assert.strictEqual(Rules.roomAvailable(true), true);
  assert.strictEqual(Rules.roomAvailable(false), false);
  assert.strictEqual(Rules.roomFullscreenWay({ getScreenDetails: true }), 'window-management');   // Chrome, Edge
  assert.strictEqual(Rules.roomFullscreenWay({}), 'drag-and-double-click');                         // Safari, Firefox
  assert.match(Rules.roomInstruction('drag-and-double-click'), /Drag this tab to the room screen, then double-click the picture to go full screen/);
  assert.strictEqual(Rules.roomInstruction('window-management'), '');
  assert.strictEqual(Rules.roomFsLabel(true), 'Leave full screen');
  assert.strictEqual(Rules.ROOM.put, 'Put this on the room screen');
});

test('room screen: the room screen is another display than the tab, an external one first', () => {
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

test('room screen: which screen a capture shows', () => {
  const laptop = { width: 1512, height: 982 }, tv = { width: 1920, height: 1080 };
  assert.strictEqual(Rules.capturedScreenIndex({ width: 3024, height: 1964 }, [laptop, tv], 2), 0);
  assert.strictEqual(Rules.capturedScreenIndex({ width: 1920, height: 1080 }, [laptop, tv], 1), 1);
  // two displays of one shape: the size decides, else it cannot be told
  assert.strictEqual(Rules.capturedScreenIndex({ width: 1920, height: 1080 }, [{ width: 1920, height: 1080 }, { width: 2560, height: 1440 }], 1), 0);
  assert.strictEqual(Rules.capturedScreenIndex({ width: 1920, height: 1080 }, [{ width: 1920, height: 1080 }, { width: 1920, height: 1080 }], 1), -1);
  assert.strictEqual(Rules.capturedScreenIndex(null, [laptop], 1), -1);
});

test('room screen: the guards', () => {
  assert.strictEqual(Rules.roomGuard({ count: 2, target: 1, captured: 0 }), null);
  assert.strictEqual(Rules.roomGuard({ count: 2, target: 1, captured: -1 }), null);   // unknown: the visual check decides later
  const m = Rules.roomGuard({ count: 2, target: 1, captured: 1 });
  assert.strictEqual(m.kind, 'mirror');
  assert.strictEqual(m.text, 'You picked the room screen. Stop and pick your laptop screen instead.');
  for (const o of [{ count: 1, target: -1, captured: 0 }, { count: 0, target: -1, captured: -1 }, { count: 2, target: -1, captured: 0 }]) {
    const e = Rules.roomGuard(o);
    assert.strictEqual(e.kind, 'extended');
    assert.strictEqual(e.text, 'Set the room screen to extended in your display settings.');
  }
  assert.strictEqual(Rules.roomMirroredDisplays({ isExtended: false }), true);
  assert.strictEqual(Rules.roomMirroredDisplays({ isExtended: true }), false);
  assert.strictEqual(Rules.roomMirroredDisplays({}), false);
});

test('room screen: the hall of mirrors, seen by a tiny pattern in the corner (only when size and shape could not tell)', () => {
  const rgbaOf = (w, h, grey) => { const a = new Uint8ClampedArray(w * h * 4); for (let y = 0; y < h; y++) for (let x = 0; x < w; x++) { const g = grey(x, y), i = (y * w + x) * 4; a[i] = a[i + 1] = a[i + 2] = g; a[i + 3] = 255; } return a; };
  const want = Rules.probePattern();
  assert.strictEqual(want.length, 16);
  assert.strictEqual(want[Rules.PROBE.MARK_AT], Rules.PROBE.MARK);
  assert.ok(Rules.PROBE.PX <= 24 && Math.max(...want.filter((_, i) => i !== Rules.PROBE.MARK_AT)) <= 40);   // near-black cells and one mid-grey
  const at = (w, h) => rgbaOf(w, h, (x, y) => want[Math.floor(y * 4 / h) * 4 + Math.floor(x * 4 / w)]);
  for (const [w, h] of [[24, 24], [48, 48], [12, 12]]) assert.strictEqual(Rules.probeMatch(Rules.patternCells(at(w, h), w, h)), true, w + 'x' + h);
  const noisy = Rules.patternCells(at(24, 24), 24, 24).map((v, i) => v + (i % 2 ? 6 : -5));   // codec noise
  assert.strictEqual(Rules.probeMatch(noisy), true);
  assert.strictEqual(Rules.probeMatch(Rules.patternCells(rgbaOf(24, 24, () => 0), 24, 24)), false);           // black: not on the capture
  assert.strictEqual(Rules.probeMatch(Rules.patternCells(rgbaOf(24, 24, () => 200), 24, 24)), false);         // a white desktop
  assert.strictEqual(Rules.probeMatch(Rules.patternCells(rgbaOf(24, 24, (x) => x * 10), 24, 24)), false);     // a gradient
  assert.strictEqual(Rules.probeMatch(Rules.patternCells(rgbaOf(24, 24, (x, y) => ((x >> 3) + (y >> 3)) % 2 ? 40 : 10), 24, 24)), false);   // a checker without the mid-grey cell
  assert.strictEqual(Rules.probeMatch(null), false);
  assert.strictEqual(Rules.probeMatch([1, 2, 3]), false);
  assert.strictEqual(Rules.patternCells(null, 24, 24), null);
  // the capture lags: one of several samples is enough
  const blank = Rules.patternCells(rgbaOf(24, 24, () => 0), 24, 24), hit = Rules.patternCells(at(24, 24), 24, 24);
  assert.strictEqual(Rules.probeVerdict([blank, blank, hit]), true);
  assert.strictEqual(Rules.probeVerdict([blank, blank]), false);
  assert.strictEqual(Rules.probeVerdict([]), false);
  // the probe decides only when the size/shape match is unsure
  assert.strictEqual(Rules.needsProbe(-1), true);
  assert.strictEqual(Rules.needsProbe(0), false);
  assert.strictEqual(Rules.needsProbe(1), false);
});

test('room screen: the page, the shell and the css carry the option', () => {
  const fs = require('node:fs'), path = require('node:path');
  const dir = path.join(__dirname, '../../short-link/site/present');
  const html = fs.readFileSync(path.join(dir, 'shell.html'), 'utf8'), js = fs.readFileSync(path.join(dir, 'present.js'), 'utf8');
  for (const id of ['roomBtn', 'room', 'roomVideo', 'roomGate', 'roomPut', 'roomStop', 'roomProbe']) assert.ok(html.includes('id="' + id + '"'), id);
  for (const id of ['ready', 'readyTitle', 'readyLine', 'check', 'errorAgain', 'leaveBtn', 'safariScreenHint']) assert.ok(html.includes('id="' + id + '"'), id);
  assert.match(html, /Present on the room screen/);
  assert.match(js, /requestFullscreen\(opts\)/);
  assert.match(js, /srcObject = s/);
  assert.match(js, /getScreenDetails/);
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

test('Present on the room screen: hints for the whole screen, and a tab or window is turned down after the pick', () => {
  const o = Rules.screenOptions();
  assert.strictEqual(o.monitorTypeSurfaces, 'include');   // "exclude" with displaySurface monitor throws
  assert.strictEqual(o.surfaceSwitching, 'exclude');
  assert.strictEqual(Rules.screenSurfaceVerdict('monitor').ok, true);
  assert.strictEqual(Rules.screenSurfaceVerdict(undefined).ok, true);   // Safari may not report it
  const tab = Rules.screenSurfaceVerdict('browser');
  assert.strictEqual(tab.ok, false);
  assert.strictEqual(tab.note, 'You shared a tab. Share your entire screen so slides in full screen show.');
  assert.strictEqual(tab.again, 'Share again');
  assert.match(Rules.screenSurfaceVerdict('window').note, /window/);
});

test('room screen: full screen never waits on the screen list or a guard', () => {
  const laptop = { isPrimary: true, isInternal: true, width: 1440, height: 900 }, tv = { isPrimary: false, isInternal: false, width: 1920, height: 1080 };
  // list not loaded: full screen right here, nothing to move to yet
  assert.deepStrictEqual(Rules.roomFullscreenPlan({ detailsKnown: false }), { now: 'current', target: -1, offerMove: false, note: null });
  // one display: full screen here, no warning
  const one = Rules.roomFullscreenPlan({ detailsKnown: true, screens: [laptop], current: 0, captured: 0 });
  assert.strictEqual(one.now, 'current'); assert.strictEqual(one.note, null);
  // two displays, list known: straight to the room display
  const two = Rules.roomFullscreenPlan({ detailsKnown: true, screens: [laptop, tv], current: 0, captured: 0 });
  assert.strictEqual(two.now, 'target'); assert.strictEqual(two.target, 1);
  // already full screen here when the list arrives: offer the move
  const late = Rules.roomFullscreenPlan({ detailsKnown: true, screens: [laptop, tv], current: 0, captured: 0, already: true });
  assert.strictEqual(late.now, 'current'); assert.strictEqual(late.offerMove, true);
  // the room display is the one captured: still full screen, with a note
  const mir = Rules.roomFullscreenPlan({ detailsKnown: true, screens: [laptop, tv], current: 0, captured: 1 });
  assert.strictEqual(mir.now, 'current'); assert.strictEqual(mir.note, Rules.ROOM.mirror); assert.strictEqual(mir.offerMove, false);
});

test('room capture: asked at the screen pixels, no 1080p cap, falls back without a reading', () => {
  const v = Rules.roomCaptureVideo({ width: 1512, height: 982, dpr: 2 });
  assert.equal(v.width.ideal, 3024); assert.equal(v.height.ideal, 1964);
  assert.equal(v.width.max, undefined); assert.equal(v.height.max, undefined);
  assert.equal(Rules.roomCaptureVideo({ width: 1280, height: 720, dpr: 1 }).width.ideal, 1920);
  assert.deepEqual(Rules.roomCaptureVideo(null), Rules.captureVideo());
  assert.equal(Rules.screenOptions({ width: 1512, height: 982, dpr: 2 }).video.width.ideal, 3024);
  assert.equal(Rules.screenOptions({ width: 1512, height: 982, dpr: 2 }).video.displaySurface, 'monitor');
  assert.equal(Rules.screenOptions().video.width.max, 1920);
});

test('the one way to present: the page, the shell and the bootstrap carry no link, own-tab, screen-share or upload path', () => {
  const fs = require('node:fs'), path = require('node:path');
  const dir = path.join(__dirname, '../../short-link/site/present');
  const html = fs.readFileSync(path.join(dir, 'shell.html'), 'utf8'), js = fs.readFileSync(path.join(dir, 'present.js'), 'utf8'), css = fs.readFileSync(path.join(dir, 'present.css'), 'utf8');
  for (const id of ['pickBtn', 'linkOpen', 'linkForm', 'screenBtn', 'startGate', 'tab', 'live', 'drop', 'file', 'frame', 'deck', 'resume']) assert.ok(!html.includes('id="' + id + '"'), id);
  assert.ok(!/Choose what to present|Present a link|Upload slides/.test(html));
  for (const word of ['beginShare', 'shareOwnTab', 'showTabScreen', 'openDeckTab', 'startSavedPdf', 'uploadPdf', 'prepareZipDeck', 'checkLink', 'serviceWorker', '/link"']) assert.ok(!js.includes(word), word);
  assert.strictEqual((js.match(/getDisplayMedia\(/g) || []).length, 1, 'one capture call, from the room-screen click');
  assert.match(js, /el\.roomBtn\.addEventListener\("click", \(\) => shareScreen\(\)\)/);
  assert.ok(!/\.choice|\.linkform|\.steps2|\.gatebox/.test(css));
  // index.html is a stable bootstrap that never changes: it still loads unzip.js, so that file stays (an empty one).
  const boot = fs.readFileSync(path.join(dir, 'index.html'), 'utf8');
  for (const f of ['shell.html', 'present.css', 'rules.js', 'unzip.js', 'present.js']) { assert.ok(boot.includes('/present/' + f), f); assert.ok(fs.existsSync(path.join(dir, f)), f); }
  assert.ok(!fs.existsSync(path.join(dir, 'deck')), 'the deck service worker is gone');
  assert.ok(!/function|=>/.test(fs.readFileSync(path.join(dir, 'unzip.js'), 'utf8').replace(/\/\/.*$/gm, '')), 'unzip.js is an empty file now');
});
