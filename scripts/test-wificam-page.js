// Tests for the phone page's pure rules (App/WifiCam/Web/rules.js), spec studio-recording R51. Run by scripts/check.sh.
"use strict";
const assert = require("assert");
const R = require("../App/WifiCam/Web/rules.js");
let n = 0;
const t = (name, fn) => { fn(); n++; };

// R51.1 version handshake and the reload guard
t("same version stays", () => assert.strictEqual(R.versionAction("a", "a", ""), "stay"));
t("old page reloads", () => assert.strictEqual(R.versionAction("a", "b", ""), "reload"));
t("a page with no version reloads", () => assert.strictEqual(R.versionAction("", "b", ""), "stay")); // cannot compare: left alone
t("an old Mac (no version) leaves the page", () => assert.strictEqual(R.versionAction("a", undefined, ""), "stay"));
t("reloads once per Mac build", () => assert.strictEqual(R.versionAction("a", "b", "b"), "stay-loop-guard"));
t("a newer Mac build may reload again", () => assert.strictEqual(R.versionAction("a", "c", "b"), "reload"));

// R51.2 backpressure never drops a key frame
t("key frame is sent while backed up", () => assert.strictEqual(R.outputAction({ isKey: true, droppingDelta: true, buffered: 9e6, limit: 262144 }), "send"));
t("key frame is sent when huge", () => assert.strictEqual(R.outputAction({ isKey: true, droppingDelta: false, buffered: 0, limit: 262144 }), "send"));
t("delta dropped while backed up", () => assert.strictEqual(R.outputAction({ isKey: false, droppingDelta: false, buffered: 300000, limit: 262144 }), "drop"));
t("delta dropped while waiting for a key", () => assert.strictEqual(R.outputAction({ isKey: false, droppingDelta: true, buffered: 0, limit: 262144 }), "drop"));
t("delta sent when clear", () => assert.strictEqual(R.outputAction({ isKey: false, droppingDelta: false, buffered: 100, limit: 262144 }), "send"));
t("a due key frame is encoded even when backed up", () => assert.strictEqual(R.feedAction({ keyDue: true, buffered: 9e6, limit: 262144, queue: 3 }), "encode"));
t("a due key frame waits only for a jammed encoder", () => assert.strictEqual(R.feedAction({ keyDue: true, buffered: 0, limit: 262144, queue: 9 }), "skip"));
t("a delta is skipped when backed up or behind", () => {
  assert.strictEqual(R.feedAction({ keyDue: false, buffered: 300000, limit: 262144, queue: 0 }), "skip");
  assert.strictEqual(R.feedAction({ keyDue: false, buffered: 0, limit: 262144, queue: 5 }), "skip");
  assert.strictEqual(R.feedAction({ keyDue: false, buffered: 0, limit: 262144, queue: 1 }), "encode");
});
// the deadlock the owner could hit: backed up forever, key frames still go out
t("a stuck backlog still lets keys through", () => {
  for (let i = 0; i < 50; i++) assert.strictEqual(R.feedAction({ keyDue: true, buffered: 5e6, limit: 262144, queue: 0 }), "encode");
});

// R51.2 watchdog
const w = (o) => R.watchdog(Object.assign({ now: 10000, lastOutputAt: 9500, armedAt: 0, lastActionAt: 0, restartsInRow: 0, shouldSend: true }, o));
t("fresh output: nothing", () => assert.strictEqual(w({}), "none"));
t("2 s without output restarts the pipeline", () => assert.strictEqual(w({ lastOutputAt: 7900 }), "pipeline"));
t("not sending (hidden, no socket): nothing", () => assert.strictEqual(w({ lastOutputAt: 1, shouldSend: false }), "none"));
t("counts from when it was armed", () => assert.strictEqual(w({ lastOutputAt: 0, armedAt: 9000 }), "none"));
t("never twice within the gap", () => assert.strictEqual(w({ lastOutputAt: 1, lastActionAt: 9000 }), "none"));
t("after the gap it acts again", () => assert.strictEqual(w({ lastOutputAt: 1, lastActionAt: 7000 }), "pipeline"));
t("three restarts in a row reopen the camera", () => assert.strictEqual(w({ lastOutputAt: 1, lastActionAt: 7000, restartsInRow: 3 }), "camera"));

// R51.3 turn settle
t("the size must hold before it settles", () => {
  const s = R.createSettle(500);
  s.observe(0, 1280, 720); assert.strictEqual(s.settled(100), null);
  s.observe(300, 1920, 1080); assert.strictEqual(s.settled(700), null);       // changed again: the clock restarts
  s.observe(800, 1920, 1080);                                                 // same size again: the clock keeps running
  assert.deepStrictEqual(s.settled(1300), { w: 1920, h: 1080 });  // 500 ms after the last change at 300
});
t("a turn that comes back to the same size does not rebuild", () => {
  const s = R.createSettle(500);
  s.observe(0, 720, 1280); s.observe(100, 1280, 720); s.observe(200, 720, 1280);
  const done = s.settled(900);
  assert.deepStrictEqual(done, { w: 720, h: 1280 });
  assert.strictEqual(R.shouldRebuild({ w: 720, h: 1280 }, done), false);
});
t("a real change rebuilds once", () => {
  assert.strictEqual(R.shouldRebuild({ w: 720, h: 1280 }, { w: 1280, h: 720 }), true);
  assert.strictEqual(R.shouldRebuild(null, { w: 1280, h: 720 }), true);
});
t("encode size is capped at the chosen quality and never stretched", () => {
  assert.deepStrictEqual(R.encodeSize(1920, 1080, 1280), { w: 1280, h: 720 });
  assert.deepStrictEqual(R.encodeSize(1080, 1920, 1280), { w: 720, h: 1280 });
  assert.deepStrictEqual(R.encodeSize(640, 480, 1280), { w: 640, h: 480 });
  assert.deepStrictEqual(R.encodeSize(1920, 1080, 1920), { w: 1920, h: 1080 });
});

// Stage mode S3: the presenter page's pure decisions
t("Google Slides edit link becomes the embed player", () => {
  const r = R.normalizeLink("https://docs.google.com/presentation/d/1AbC_dE-f/edit#slide=id.p3");
  assert.strictEqual(r.site, "googleSlides");
  assert.strictEqual(r.probe, false);
  assert.strictEqual(r.url, "https://docs.google.com/presentation/d/1AbC_dE-f/embed?start=false&loop=false&delayms=60000&slide=id.p3");
});
t("Google Slides present, view and plain links become embed", () => {
  for (const tail of ["/present", "/preview", "/edit?usp=sharing", "/htmlpresent", ""]) {
    const r = R.normalizeLink("docs.google.com/presentation/d/XYZ123" + tail);
    assert.strictEqual(r.url, "https://docs.google.com/presentation/d/XYZ123/embed?start=false&loop=false&delayms=60000", tail);
  }
});
t("a published Slides link keeps its /e/ form", () => {
  const r = R.normalizeLink("https://docs.google.com/presentation/d/e/2PACX-abc/pub?start=true");
  assert.ok(r.url.startsWith("https://docs.google.com/presentation/d/e/2PACX-abc/embed?"));
});
t("Google Slides: published links (pub and embed) become the public embed", () => {
  for (const tail of ["pub?start=true&loop=false", "embed?start=false", "pub", "embed"]) {
    const r = R.normalizeLink("https://docs.google.com/presentation/d/e/2PACX-1vTxJhs1_abc-DEF/" + tail);
    assert.strictEqual(r.url, "https://docs.google.com/presentation/d/e/2PACX-1vTxJhs1_abc-DEF/embed?start=false&loop=false&delayms=60000", tail);
    assert.strictEqual(r.look, true);
  }
  assert.strictEqual(R.normalizeLink("https://docs.google.com/presentation/d/XYZ/edit").look, true);
  assert.strictEqual(R.normalizeLink("https://pitch.com/x").look, false);
});
t("known players get the storage-access sandbox words, others do not", () => {
  for (const s of ["googleSlides", "zohoShow", "zohoEmbed", "powerPoint"]) {
    assert.ok(R.frameSandbox(s).indexOf("allow-storage-access-by-user-activation") >= 0, s);
    assert.ok(R.frameSandbox(s).indexOf("allow-popups-to-escape-sandbox") >= 0, s);
    assert.ok(R.frameAllow(s).indexOf("storage-access") >= 0, s);
  }
  for (const s of ["other", undefined]) {
    assert.ok(R.frameSandbox(s).indexOf("storage-access") < 0); assert.ok(R.frameAllow(s).indexOf("storage-access") < 0);
  }
  assert.ok(R.frameSandbox("googleSlides").indexOf("allow-same-origin") >= 0);
});
t("blocked card: Google has per-browser steps, two ways to make it public and the PDF way", () => {
  assert.strictEqual(R.browserOf("Mozilla/5.0 (Macintosh) AppleWebKit/537.36 Chrome/120 Safari/537.36 Edg/120"), "edge");
  assert.strictEqual(R.browserOf("Mozilla/5.0 (Macintosh) AppleWebKit/537.36 Chrome/120 Safari/537.36"), "chrome");
  assert.strictEqual(R.browserOf("Mozilla/5.0 (Macintosh) AppleWebKit/605.1.15 Version/17 Safari/605.1.15"), "safari");
  assert.strictEqual(R.browserOf("Mozilla/5.0 (Macintosh; rv:120.0) Gecko/20100101 Firefox/120.0"), "firefox");
  const c = R.blockCard("google-private", "safari");
  assert.ok(/Prevent cross-site tracking/.test(c.browserStep));
  assert.ok(/Anyone with the link/.test(c.ways[0]) && /Publish to the web/.test(c.ways[1]) && /PDF/.test(c.ways[2]) && /lost/.test(c.ways[2]));
  assert.ok(/shield/.test(R.blockCard("google-private", "firefox").browserStep));
  assert.ok(/Publish/.test(R.blockCard("zoho-private", "chrome").ways[0]));
  assert.ok(/Anyone with the link/.test(R.blockCard("powerpoint-private", "chrome").ways[0]));
  assert.strictEqual(R.blockCard("nope", "chrome"), null);
});
t("Zoho Show: any regional host, kept as it is", () => {
  for (const h of ["show.zoho.com", "show.zoho.in", "show.zoho.eu", "show.zoho.com.au", "show.zoho.jp", "show.zoho.com.cn", "show.zoho.sa", "show.zoho.ca"]) {
    const e = R.normalizeLink("https://" + h + "/show/publish/abc123");
    assert.strictEqual(e.site, "zohoEmbed"); assert.strictEqual(e.url, "https://" + h + "/show/publish/abc123"); assert.strictEqual(e.probe, false);
    assert.strictEqual(R.normalizeLink("https://" + h + "/show/embed/abc").site, "zohoEmbed");
  }
  const o = R.normalizeLink("https://show.zoho.com/show/open/abc");
  assert.strictEqual(o.site, "zohoShow"); assert.strictEqual(o.url, "https://show.zoho.com/show/open/abc");
  assert.ok(o.hint.indexOf("Share") >= 0 && o.hint.indexOf("Embed") >= 0);
});
t("PowerPoint Online links are kept as they are", () => {
  assert.strictEqual(R.normalizeLink("https://1drv.ms/p/s!Abc").site, "powerPoint");
  assert.strictEqual(R.normalizeLink("https://contoso.sharepoint.com/:p:/s/team/abc").probe, false);
});
t("other links are asked about, https added when missing", () => {
  const r = R.normalizeLink("pitch.com/public/abc");
  assert.strictEqual(r.url, "https://pitch.com/public/abc"); assert.strictEqual(r.site, "other"); assert.strictEqual(r.probe, true);
  assert.strictEqual(R.normalizeLink("https://larynx329-bjtzjcmb.onslate.in/#hook/1").original, "https://larynx329-bjtzjcmb.onslate.in/#hook/1");
});
t("not a link", () => {
  for (const x of ["", "   ", "my slides", "javascript:alert(1)", "file:///etc/passwd", "localhost"]) assert.strictEqual(R.normalizeLink(x), null, x);
});
t("slide keys", () => {
  assert.strictEqual(R.keyStep("ArrowRight"), 1);
  assert.strictEqual(R.keyStep(" ", false), 1);
  assert.strictEqual(R.keyStep(" ", true), -1);
  assert.strictEqual(R.keyStep("PageUp"), -1);
  assert.strictEqual(R.keyStep("a"), 0);
});
t("taps and swipes", () => {
  assert.strictEqual(R.tapStep(100, 900), -1);
  assert.strictEqual(R.tapStep(500, 900), 1);
  assert.strictEqual(R.swipeStep(-120, 10), 1);
  assert.strictEqual(R.swipeStep(120, 10), -1);
  assert.strictEqual(R.swipeStep(-30, 0), 0);
  assert.strictEqual(R.swipeStep(-80, 90), 0);
});
t("slide stays inside the deck", () => {
  assert.strictEqual(R.clampSlide(0, -1, 10), 0);
  assert.strictEqual(R.clampSlide(9, 1, 10), 9);
  assert.strictEqual(R.clampSlide(3, 1, 10), 4);
  assert.strictEqual(R.clampSlide(3, 1, 0), 0);
});
t("slide picture width follows the screen's pixels", () => {
  assert.strictEqual(R.slideWidth(1440, 2), 2880);
  assert.strictEqual(R.slideWidth(3000, 2), 4096);
  assert.strictEqual(R.slideWidth(50, 1), 200);
});
// R122 the phone's microphone
t("the microphone is asked for without echo cancellation or auto gain, with noise suppression", () => {
  const c = R.audioConstraints();
  assert.strictEqual(c.echoCancellation, false); assert.strictEqual(c.autoGainControl, false);
  assert.strictEqual(c.noiseSuppression, true); assert.strictEqual(c.channelCount, 1);
});
t("opus when the browser can encode it at 48 kHz, else pcm", () => {
  assert.deepStrictEqual(R.audioPlan({ hasEncoder: true, rate: 48000, hasProcessor: true }), { codec: "opus", source: "processor" });
  assert.strictEqual(R.audioPlan({ hasEncoder: false, rate: 48000, hasProcessor: true }).codec, "pcm16");
  assert.strictEqual(R.audioPlan({ hasEncoder: true, rate: 44100, hasProcessor: false }).codec, "pcm16");
  assert.strictEqual(R.audioPlan({ hasEncoder: true, rate: 48000, hasProcessor: false }).source, "script");
});
t("audio is dropped only when the socket holds more than a second of video", () => {
  assert.strictEqual(R.audioAction({ buffered: 300000 }), "send");
  assert.strictEqual(R.audioAction({ buffered: 2e6 }), "drop");
});
t("float to 16-bit little-endian", () => {
  const b = R.floatToPcm16(new Float32Array([0, 1, -1, 0.5, 2]));
  const dv = new DataView(b.buffer);
  assert.strictEqual(b.length, 10);
  assert.deepStrictEqual([0, 1, 2, 3, 4].map((i) => dv.getInt16(i * 2, true)), [0, 32767, -32768, 16384, 32767]);
});
t("each refusal has its words", () => {
  assert.ok(/blocked/.test(R.audioNote("denied"))); assert.ok(/cannot send/.test(R.audioNote("unsupported"))); assert.ok(/No microphone/.test(R.audioNote("none")));
});

console.log("wificam page rules: " + n + " tests passed");
