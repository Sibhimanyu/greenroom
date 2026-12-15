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

  // Stage mode (S3.2): what a pasted link opens, in the page's own frame (mirrors PresenterLinkRules.normalize).
  // Google Slides edit/view/present links become the embed player; Zoho Show links are kept; PowerPoint Online links
  // are kept; anything else ("other") is first looked at by the Mac, which says "direct" or "mirror".
  // Returns { url, original, site, hint, probe } or null for text that is not a web link.
  const REFUSAL = "If this site refuses to show here, stop and upload a PDF of your slides instead.";
  const ZOHO_REFUSAL = "In Zoho Show, use Share \u2192 Publish \u2192 Embed and paste that link.";
  Rules.normalizeLink = function (text) {
    let s = String(text || "").trim();
    if (!s || /\s/.test(s)) return null;
    if (!/^[a-z][a-z0-9+.-]*:/i.test(s)) s = "https://" + s;
    let u;
    try { u = new URL(s); } catch (_) { return null; }
    if (u.protocol !== "https:" && u.protocol !== "http:") return null;
    const host = u.hostname.toLowerCase();
    if (!host || host.indexOf(".") < 0) return null;
    const original = u.toString();
    if (host === "docs.google.com") {
      const m = u.pathname.match(/^\/presentation\/d\/(e\/)?([A-Za-z0-9_-]+)/);
      if (m && m[2] !== "e") {
        const slide = (u.hash.match(/slide=id\.([A-Za-z0-9_.-]+)/) || [])[1];
        return { url: "https://docs.google.com/presentation/d/" + (m[1] || "") + m[2] + "/embed?start=false&loop=false&delayms=60000" + (slide ? "&slide=id." + slide : ""),
          original, site: "googleSlides", hint: REFUSAL, probe: false };
      }
    }
    if (host.indexOf("show.zoho.") === 0) {
      const embed = /\/show\/(publish|embed)\//.test(u.pathname);
      return { url: original, original, site: embed ? "zohoEmbed" : "zohoShow", hint: embed ? REFUSAL : ZOHO_REFUSAL, probe: false };
    }
    if (host === "onedrive.live.com" || host === "1drv.ms" || /\.sharepoint\.com$/.test(host) || /\.officeapps\.live\.com$/.test(host)) {
      return { url: original, original, site: "powerPoint", hint: REFUSAL, probe: false };
    }
    return { url: original, original, site: "other", hint: REFUSAL, probe: true };
  };

  // S3.1: the width slide pictures are asked for: the screen's real pixels, clamped to what the Mac serves.
  Rules.slideWidth = function (cssWidth, dpr) {
    const w = Math.round((cssWidth || 1280) * (dpr || 1));
    return Math.min(4096, Math.max(200, w));
  };

  // S3: next / previous slide from a key. Returns -1, 1, or 0 for "not a slide key".
  Rules.keyStep = function (key, shift) {
    switch (key) {
      case "ArrowRight": case "ArrowDown": case "PageDown": case "Enter": case "n": case "N": return 1;
      case " ": return shift ? -1 : 1;
      case "ArrowLeft": case "ArrowUp": case "PageUp": case "Backspace": case "p": case "P": return -1;
      default: return 0;
    }
  };

  // S3: a tap's side: the left third goes back, the rest forward.
  Rules.tapStep = function (x, width) { return x < width / 3 ? -1 : 1; };

  // S3: a swipe: far enough sideways and mostly sideways. Left goes forward.
  Rules.swipeStep = function (dx, dy) {
    if (Math.abs(dx) < 50 || Math.abs(dx) < Math.abs(dy) * 1.5) return 0;
    return dx < 0 ? 1 : -1;
  };

  // S3: the slide to show after a step, held inside the deck.
  Rules.clampSlide = function (index, step, count) {
    if (!count || count < 1) return 0;
    return Math.min(count - 1, Math.max(0, index + step));
  };

  if (typeof module !== "undefined" && module.exports) module.exports = Rules;
  else root.GreenroomRules = Rules;
})(typeof window !== "undefined" ? window : globalThis);
