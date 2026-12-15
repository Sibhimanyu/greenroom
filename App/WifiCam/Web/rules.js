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
          original, site: "googleSlides", hint: REFUSAL, probe: false, look: true };
      }
    }
    if (host.indexOf("show.zoho.") === 0) {
      const embed = /\/show\/(publish|embed)\//.test(u.pathname);
      return { url: original, original, site: embed ? "zohoEmbed" : "zohoShow", hint: embed ? REFUSAL : ZOHO_REFUSAL, probe: false, look: true };
    }
    if (host === "onedrive.live.com" || host === "1drv.ms" || /\.sharepoint\.com$/.test(host) || /\.officeapps\.live\.com$/.test(host)) {
      return { url: original, original, site: "powerPoint", hint: REFUSAL, probe: false, look: true };
    }
    return { url: original, original, site: "other", hint: REFUSAL, probe: true, look: false };
  };

  // S3.2: which players get the two extra sandbox words (the sign-in cookie via the Storage Access prompt, and pop-ups
  // such as Google's sign-in window that are not sandboxed). Mirrors the known-player cases of PresenterLinkRules.
  const BASE_SANDBOX = "allow-scripts allow-same-origin allow-forms allow-popups allow-presentation";
  Rules.frameSandbox = function (site) {
    return ["googleSlides", "zohoShow", "zohoEmbed", "powerPoint"].indexOf(site) >= 0
      ? BASE_SANDBOX + " allow-storage-access-by-user-activation allow-popups-to-escape-sandbox" : BASE_SANDBOX;
  };
  Rules.frameAllow = function (site) {
    return "autoplay; fullscreen; encrypted-media" + (Rules.frameSandbox(site) === BASE_SANDBOX ? "" : "; storage-access");
  };

  // The browser's family from its user agent: "edge", "chrome", "firefox", "safari" or "other".
  Rules.browserOf = function (ua) {
    ua = String(ua || "");
    if (/Edg\//.test(ua)) return "edge";
    if (/Firefox\//.test(ua) || /FxiOS\//.test(ua)) return "firefox";
    if (/Chrome\//.test(ua) || /CriOS\//.test(ua)) return "chrome";
    if (/Safari\//.test(ua)) return "safari";
    return "other";
  };

  // S3.2: what the page shows when the Mac's look (no cookies) says a player wants a sign-in ("blocked" + reason).
  // The frame still loads; this strip sits above it until "Start presenting". Mirrors PresenterSignInRules reasons.
  const PDF_WAY = "Or download it as a PDF (File \u2192 Download \u2192 PDF) and upload it here. Animations and videos are lost as a PDF.";
  const GOOGLE_BROWSER = {
    chrome: "Chrome: click the eye or cookie icon at the right of the address bar, choose Allow third-party cookies for this site, then Try again.",
    edge: "Edge: click the eye or cookie icon at the right of the address bar, choose Allow third-party cookies for this site, then Try again.",
    safari: "Safari: Settings \u2192 Privacy, turn off Prevent cross-site tracking, then Try again. Or use Chrome.",
    firefox: "Firefox: click the shield icon in the address bar, turn off Enhanced Tracking Protection for this site, then Try again.",
    other: "Allow cookies from other sites for this page in your browser, then Try again. Or use Chrome.",
  };
  Rules.blockCard = function (reason, browser) {
    if (reason === "google-private") {
      return {
        title: "Private deck: if Google says it can\u2019t access your account, allow cookies for this page.",
        browserStep: GOOGLE_BROWSER[browser] || GOOGLE_BROWSER.other,
        ways: [
          "Or make the link public: in Google Slides, Share \u2192 General access \u2192 Anyone with the link (Viewer), then paste the link again.",
          "Or File \u2192 Share \u2192 Publish to the web \u2192 Embed, and paste that link.",
          PDF_WAY,
        ],
      };
    }
    if (reason === "zoho-private") {
      return { title: "This Zoho Show deck asks for a sign-in.", browserStep: "", ways: ["In Zoho Show, Publish \u2192 make it public, then paste the link again.", PDF_WAY] };
    }
    if (reason === "powerpoint-private") {
      return { title: "This PowerPoint deck asks for a sign-in.", browserStep: "", ways: ["In PowerPoint Online, Share \u2192 Anyone with the link \u2192 Embed, then paste that link.", PDF_WAY] };
    }
    return null;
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

  // R122: the phone's own microphone. Echo cancellation off (it would gate the voice against the Mac's sound that never plays
  // here, and can chop words), noise suppression on (a handheld phone hears wind and handling), automatic gain off (a level that
  // pumps cannot be edited later). One channel.
  Rules.audioConstraints = function () {
    return { echoCancellation: false, noiseSuppression: true, autoGainControl: false, channelCount: 1 };
  };

  // R122: how the microphone is captured and sent. Opus (48 kHz, mono, 64 kbps) when the browser has an AudioEncoder that takes it
  // and the capture is at 48 kHz; otherwise 16-bit PCM (about 96 KB/s, fine on a local network).
  Rules.audioPlan = function (o) {
    const opus = !!o.hasEncoder && o.rate === 48000;
    return { codec: opus ? "opus" : "pcm16", source: o.hasProcessor ? "processor" : "script" };
  };

  // R122: audio is tiny and late sound is useless: a block waits behind at most this much unsent data, else it is dropped.
  Rules.AUDIO_BUF_LIMIT = 1024 * 1024;
  Rules.audioAction = function (o) { return o.buffered > Rules.AUDIO_BUF_LIMIT ? "drop" : "send"; };

  // R122: floats in -1..1 to 16-bit little-endian PCM (a Uint8Array).
  Rules.floatToPcm16 = function (f32) {
    const out = new Uint8Array(f32.length * 2), dv = new DataView(out.buffer);
    for (let i = 0; i < f32.length; i++) {
      const s = Math.max(-1, Math.min(1, f32[i]));
      dv.setInt16(i * 2, s < 0 ? Math.round(s * 32768) : Math.round(s * 32767), true);
    }
    return out;
  };

  // R122: the page's words when the microphone cannot be used. The camera still works.
  Rules.audioNote = function (why) {
    if (why === "denied") return "The microphone is blocked, so only the picture is sent. To send sound too, allow the microphone for this page and start again.";
    if (why === "unsupported") return "This browser cannot send the microphone. The picture is still sent.";
    return "No microphone was found. The picture is still sent.";
  };

  if (typeof module !== "undefined" && module.exports) module.exports = Rules;
  else root.GreenroomRules = Rules;
})(typeof window !== "undefined" ? window : globalThis);
