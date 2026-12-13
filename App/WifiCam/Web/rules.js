// Greenroom phone camera: the page's pure decisions (R51). No DOM, no sockets, so they run under node as well
// (scripts/test-wificam-page.js). cam.js asks these; they never touch the camera.
"use strict";
(function (root) {
  const Rules = {};

  // R51.1: this page's build against the one the Mac says it serves. "reload" at most once per Mac build.
  Rules.versionAction = function (mine, server, reloadedFor) {
    if (!server || !mine) return "stay";              // an old Mac, or a page without a version: nothing to compare
    if (mine === server) return "stay";
    return reloadedFor === server ? "stay-loop-guard" : "reload";
  };

  // R51.2: frames from the encoder. A key frame is ALWAYS sent (it is what re-syncs everything, and a 1080p one is
  // bigger than any sensible limit); only delta frames are dropped, while backed up or while waiting for a key frame.
  Rules.outputAction = function (o) {
    if (o.isKey) return "send";
    return o.droppingDelta || o.buffered > o.limit ? "drop" : "send";
  };

  // R51.2: frames from the camera. When a key frame is due it is encoded whatever the socket's backlog (the encoder
  // queue only holds it back when it is truly jammed); a delta is skipped when backed up or the encoder is behind.
  Rules.feedAction = function (o) {
    if (o.keyDue) return o.queue > 8 ? "skip" : "encode";
    if (o.buffered > o.limit || o.queue > 4) return "skip";
    return "encode";
  };

  // R51.2: the pump watchdog. `shouldSend`: the page is meant to be sending right now. Returns
  // "none", "pipeline" (rebuild the encoder and the frame source), or "camera" (reopen the camera; after three
  // pipeline restarts in a row with no picture in between). Never faster than one action per `gapMs`.
  Rules.watchdog = function (o) {
    const limit = o.limitMs || 2000, gap = o.gapMs || 2000;
    if (!o.shouldSend) return "none";
    const since = Math.max(o.lastOutputAt || 0, o.armedAt || 0);
    if (o.now - since < limit) return "none";
    if (o.lastActionAt && o.now - o.lastActionAt < gap) return "none";
    return o.restartsInRow >= 3 ? "camera" : "pipeline";
  };

  // R51.3: a turn is decided once. `observe` the picture's size as often as you like; `settled` gives the size only
  // after it has stayed the same for `settleMs`, so the encoder is rebuilt once, for the size the phone ended on.
  Rules.createSettle = function (settleMs) {
    let w = 0, h = 0, since = 0;
    return {
      observe(now, nw, nh) { if (nw !== w || nh !== h) { w = nw; h = nh; since = now; } },
      settled(now) { return w && now - since >= settleMs ? { w, h } : null; },
      reset() { w = 0; h = 0; since = 0; },
    };
  };
  // ... and a settled size only rebuilds when it truly differs from what is encoding now.
  Rules.shouldRebuild = function (current, settled) {
    return !current || current.w !== settled.w || current.h !== settled.h;
  };

  // R51.3: the encoded size: the picture as held, shrunk to the quality's long side, even numbers, never stretched.
  Rules.encodeSize = function (w, h, longSide) {
    const even = (n) => Math.max(2, Math.floor(n / 2) * 2);
    const k = Math.min(1, longSide / Math.max(w, h));
    return { w: even(w * k), h: even(h * k) };
  };

  if (typeof module !== "undefined" && module.exports) module.exports = Rules;
  else root.GreenroomRules = Rules;
})(typeof window !== "undefined" ? window : globalThis);
