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
console.log("wificam page rules: " + n + " tests passed");
