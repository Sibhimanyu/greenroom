// Greenroom presenter page: the pure decisions (docs/specs/stage-webrtc.md). No DOM, no sockets, so they run under node
// as well (server/questions/test/present-rules.test.js). Ported from the Mac-served page's rules.js; the link rules
// agree with server/questions/appsail/mirror-rules.js (which decides again on the server).
"use strict";
(function (root) {
  const Rules = {};

  // What a pasted link opens, in the page's own frame. Google Slides edit/view links become the embed player; Zoho Show and
  // PowerPoint Online links are kept; anything else ("other") is first looked at by the server (direct, mirror or invalid).
  // Returns { url, original, site, hint, probe, look } or null for text that is not a web link.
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

  // For now presenters get two ways (owner, 2026-12-15): a link from Zoho Show or Google Slides, and the room screen. The other
  // two ("Upload slides", "Share your screen") are kept, behind these switches.
  Rules.OPTIONS = { upload: false, screen: false };
  Rules.LINK_ONLY_MESSAGE = "Paste a Zoho Show or Google Slides link.";
  // One decision for a pasted link: { ok: true, link } (the `normalizeLink` result) or { ok: false, message }.
  Rules.checkLink = function (text) {
    const link = Rules.normalizeLink(text);
    if (!link) return { ok: false, message: Rules.LINK_ONLY_MESSAGE };
    if (["googleSlides", "zohoShow", "zohoEmbed"].indexOf(link.site) < 0) return { ok: false, message: Rules.LINK_ONLY_MESSAGE };
    return { ok: true, link };
  };

  // Which players get the two extra sandbox words (the sign-in cookie via the Storage Access prompt, and pop-ups such as
  // Google's sign-in window that are not sandboxed).
  const BASE_SANDBOX = "allow-scripts allow-same-origin allow-forms allow-popups allow-presentation";
  Rules.frameSandbox = function (site) {
    if (site === "deckFile") return "allow-scripts allow-forms allow-popups allow-presentation";   // a single .html: its own opaque origin
    return ["googleSlides", "zohoShow", "zohoEmbed", "powerPoint"].indexOf(site) >= 0
      ? BASE_SANDBOX + " allow-storage-access-by-user-activation allow-popups-to-escape-sandbox" : BASE_SANDBOX;
  };
  Rules.frameAllow = function (site) {
    return "autoplay; fullscreen; encrypted-media" + (Rules.frameSandbox(site).indexOf("storage-access") < 0 ? "" : "; storage-access");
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

  // What to tell the presenter when getDisplayMedia fails ("" = say nothing). Cancelling the picker and a refusal look the same to
  // the page (NotAllowedError), so only what is clearly the system's refusal shows an error: macOS Screen Recording off
  // (Chrome says "by system") or a SecurityError. Everything cancel-like (AbortError, a plain NotAllowedError) stays quiet.
  Rules.SCREEN_RECORDING_HELP = "Your browser isn\u2019t allowed to record the screen. Allow it in System Settings \u203A Privacy & Security \u203A Screen Recording, then try again.";
  Rules.shareFailureText = function (err, again) {
    const name = err && err.name, msg = String((err && err.message) || "");
    if (name === "AbortError") return "";
    if (name === "SecurityError" || (name === "NotAllowedError" && /system/i.test(msg))) return Rules.SCREEN_RECORDING_HELP;
    if (name === "NotAllowedError") return "";
    return "Could not share the tab" + (msg ? ": " + msg : ".") + " " + again;
  };

  // What the page shows when the server's look (no cookies) says a player wants a sign-in ("blocked" + reason).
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

  // The width slide pictures are asked for: the screen's real pixels, clamped to what the Mac serves.
  Rules.slideWidth = function (cssWidth, dpr) {
    const w = Math.round((cssWidth || 1280) * (dpr || 1));
    return Math.min(4096, Math.max(200, w));
  };

  // Next / previous slide from a key. Returns -1, 1, or 0 for "not a slide key".
  Rules.keyStep = function (key, shift) {
    switch (key) {
      case "ArrowRight": case "ArrowDown": case "PageDown": case "Enter": case "n": case "N": return 1;
      case " ": return shift ? -1 : 1;
      case "ArrowLeft": case "ArrowUp": case "PageUp": case "Backspace": case "p": case "P": return -1;
      default: return 0;
    }
  };
  // A tap's side: the left third goes back, the rest forward.
  Rules.tapStep = function (x, width) { return x < width / 3 ? -1 : 1; };
  // A swipe: far enough sideways and mostly sideways. Left goes forward.
  Rules.swipeStep = function (dx, dy) {
    if (Math.abs(dx) < 50 || Math.abs(dx) < Math.abs(dy) * 1.5) return 0;
    return dx < 0 ? 1 : -1;
  };
  // The slide to show after a step, held inside the deck.
  Rules.clampSlide = function (index, step, count) {
    if (!count || count < 1) return 0;
    return Math.min(count - 1, Math.max(0, index + step));
  };

  // The session code as typed: digits only (owner, 2026-12-15); spaces and dashes are forgiven. At most 6, always a string.
  Rules.cleanCode = function (input) {
    return String(input == null ? "" : input).replace(/[^0-9]/g, "").slice(0, 6);
  };
  // As shown to people: "483 920".
  Rules.groupCode = function (input) {
    const c = Rules.cleanCode(input);
    return c.length > 3 ? c.slice(0, 3) + " " + c.slice(3) : c;
  };
  // The optional "Your name" the host sees when you knock: control characters out, spaces collapsed, at most 40 characters.
  Rules.NAME_MAX = 40;
  Rules.cleanName = function (input) {
    return String(input == null ? "" : input).replace(/[\u0000-\u001f\u007f\u2028\u2029]+/g, " ").replace(/\s+/g, " ").trim().slice(0, Rules.NAME_MAX).trim();
  };
  // What the page shows for each answer to a knock (S12.3). `again` says whether Try again is offered.
  Rules.KNOCK_WAIT_MS = 130000;   // the server expires a knock at 2 minutes; this is the page's own backstop
  Rules.knockView = function (state) {
    if (state === "declined") return { title: "The host didn\u2019t let you in.", again: true };
    if (state === "expired") return { title: "No answer from the host. Try again.", again: true };
    return { title: "Waiting for the host to let you in\u2026", again: false };
  };
  Rules.isCode = function (c) { return /^[0-9]{6}$/.test(String(c || "")); };

  // A code arriving in the address is checked with the server (GET /api/questions/code/:code) before the page uses it. `wanted` is the
  // kind this page takes ("team" for Present and Co-host, "audience" for Ask). "" when the code fits; else the short error to show.
  Rules.codeProblem = (wanted, status, body) => {
    if (status === 429) return "Too many tries. Wait a minute, then try again.";
    if (body && body.ended) return "That session has ended. Ask the host for the new code.";
    if (status !== 200 || !body) return "That code is not valid. Check it in Greenroom.";
    if (body.kind === wanted) return "";
    return body.kind === "audience" ? "That code is for asking questions. Use the team code from Greenroom." : "That code is for the team. Use the audience code to ask a question.";
  };

  // Reconnect delay for attempt n (0-based): 0.5 s doubling to 5 s.
  Rules.backoff = function (n) { return Math.min(5000, 500 * Math.pow(2, Math.max(0, n))); };

  // Where a peer connection state means "lost" (reconnect) rather than "still trying".
  Rules.isLost = function (state) { return state === "failed" || state === "closed" || state === "disconnected"; };

  // Server bye -> what to tell the presenter and whether to rejoin. A bye from the Mac has no reason.
  Rules.byeAction = function (data) {
    const reason = data && data.reason;
    if (reason === "replaced") return { rejoin: false, message: "Another presenter took over." };
    if (reason === "removed") return { rejoin: false, message: "The host removed you from presenting." };
    if (reason === "rotated") return { rejoin: false, message: "The host started a new session. Enter the code to ask to join again." };
    return { rejoin: false, message: "Greenroom ended the presentation." };
  };

  // Splits `size` bytes into [start, end) chunks of at most `max` bytes (the upload channel's 16 KB).
  Rules.chunks = function (size, max) {
    const out = [];
    for (let at = 0; at < size; at += max) out.push([at, Math.min(size, at + max)]);
    return out;
  };

  // Largest 1080p30 picture (S11 contract): the scale that brings a captured size inside 1920x1080, never up.
  // What to ask getDisplayMedia for (owner, 2026-12-15: sharp text): the full 1920x1080 as the ideal, never more than it.
  Rules.captureVideo = function (extra) {
    return Object.assign({ frameRate: { ideal: 60, max: 60 }, width: { ideal: 1920, max: 1920 }, height: { ideal: 1080, max: 1080 } }, extra || {});
  };
  // The room display shows the capture itself, so it is asked for at the screen's own pixels (owner, 2026-12-16: the 1080p cap made
  // it blurry full screen): ideal = screen size x pixel ratio, no max. A bad reading falls back to the 1080p ask.
  Rules.roomCaptureVideo = function (screen, extra) {
    const dpr = screen && screen.dpr > 0 ? screen.dpr : 1, w = Math.round((screen && screen.width || 0) * dpr), h = Math.round((screen && screen.height || 0) * dpr);
    if (!(w > 0 && h > 0)) return Rules.captureVideo(extra);
    return Object.assign({ frameRate: { ideal: 60, max: 60 }, width: { ideal: Math.max(w, 1920) }, height: { ideal: Math.max(h, 1080) } }, extra || {});
  };
  // Text on a screen: keep the pixels, drop frames before resolution.
  Rules.CONTENT_HINT = "text";
  Rules.DEGRADATION = "maintain-resolution";

  // The `stats` control message from two outbound-rtp readings (entries as Chrome's getStats gives them) `seconds` apart.
  Rules.statsMessage = function (cur, prev, seconds, scale, cap) {
    if (!cur) return null;
    const dt = seconds > 0 ? seconds : 5;
    const bytes = Math.max(0, (cur.bytesSent || 0) - ((prev && prev.bytesSent) || 0));
    return {
      type: "stats", w: cur.frameWidth || 0, h: cur.frameHeight || 0, fps: Math.round(cur.framesPerSecond || 0),
      limit: cur.qualityLimitationReason || "none", limits: cur.qualityLimitationDurations || {},
      target: Math.round((cur.targetBitrate || 0) / 1000), kbps: Math.round(bytes * 8 / 1000 / dt),
      encoder: cur.encoderImplementation || "", scale: scale || 1,
      capture: { w: (cap && cap.w) || 0, h: (cap && cap.h) || 0, fps: (cap && cap.fps) || 0, surface: (cap && cap.surface) || "", cfgW: cur.frameWidth || 0, cfgH: cur.frameHeight || 0, latency: "", mode: "" },
      small: !!(cap && Rules.captureSmall(cap.frameW || cap.w, cap.frameH || cap.h)),
    };
  };

  Rules.scaleDown = function (w, h) {
    if (!w || !h) return 1;
    return Math.max(1, w / 1920, h / 1080);
  };

  // ---------- Steady video over the data link (docs/specs/stage-webrtc.md S15)
  // The shared picture is encoded here with WebCodecs (H.264, fixed bitrate) and sent on the reliable "video" data channel; the
  // Mac decodes it with VideoToolbox. The WebRTC media track stays as the fallback. Only one path carries pictures at a time.
  const VIDEO = Rules.VIDEO = {
    MESSAGE_MAX: 16 * 1024,        // one data channel message, header included
    HEADER: 20,                    // seq u32, flags u8, reserved u8, index u16, timestamp u64 (microseconds), total u32; big-endian
    KEY: 1,                        // flags bit 0
    MAX_W: 1920, MAX_H: 1080, MAX_FPS: 60,
    BASE_BITRATE: 5e6,             // 5 Mbps at 1920x1080 at 30 fps (8 Mbps at 60: the 60 step's multiplier); the link is the limit, not the codec
    MIN_BITRATE: 1.5e6,            // smallest "full" bitrate for a small picture
    FLOOR_BITRATE: 1e6,            // no step goes below this
    KEY_EVERY_MS: 2000,
    BUFFER_LIMIT: 256 * 1024,      // skip a frame (before encoding) while this much waits in the channel: about 0.4 s at 5 Mbps
    BACKED_MS: 2000,               // backed up this long: one step down
    CALM_MS: 15000,                // calm this long: one step up
    MAX_FRAME: 8 * 1024 * 1024,
  };

  // The ladder, best first: frame rate falls first (60, 30, 20, 15), then bitrate (never below the floor); resolution changes
  // only once the bitrate is already at the floor. Step 0 is 60 fps with 1.6x the bitrate (8 Mbps at 1080p), only used while the
  // Mac asks for 60 (the Projector is open, the connection is great: `Rules.targetFps`); otherwise the ladder starts at step 1.
  const LADDER = [
    { fps: 60, bitrate: 1.6, scale: 1 }, { fps: 30, bitrate: 1, scale: 1 }, { fps: 20, bitrate: 1, scale: 1 }, { fps: 15, bitrate: 1, scale: 1 },
    { fps: 15, bitrate: 0.7, scale: 1 }, { fps: 15, bitrate: 0.5, scale: 1 }, { fps: 15, bitrate: 0.35, scale: 1 },
    { fps: 15, bitrate: 0.35, scale: 0.75 }, { fps: 12, bitrate: 0.35, scale: 0.5 },
  ];
  Rules.LADDER_SIZE = LADDER.length;
  // Bitrate for a picture of this size at ladder step `step`: 5 Mbps at 1080p, in proportion to the pixels below it, never under
  // the floor.
  Rules.videoBitrate = function (w, h, step) {
    const l = LADDER[Math.max(0, Math.min(LADDER.length - 1, step | 0))];
    const full = Math.min(VIDEO.BASE_BITRATE, Math.max(VIDEO.MIN_BITRATE, VIDEO.BASE_BITRATE * (w * h) / (VIDEO.MAX_W * VIDEO.MAX_H)));
    return Math.round(Math.max(VIDEO.FLOOR_BITRATE, full * l.bitrate));
  };
  // The frame rate the page aims for (docs/specs/stage-webrtc.md S18). `macFps` is what the Mac's `caps` says (60 only while its
  // Projector is open); the connection check's verdict may cap it: only a great (or not yet judged) connection keeps 60. Mirrors
  // `ProjectorPacing.targetFPS` on the Mac.
  Rules.targetFps = function (macFps, verdict) { return macFps >= 60 && (!verdict || verdict === "great") ? 60 : 30; };
  // The best ladder step for a target: 60 starts at step 0, 30 at step 1.
  Rules.startStep = function (fps) { return fps >= 60 ? 0 : 1; };
  // The step after the target changed from `oldFps` to `newFps`: a ceiling moves the step only when the target no longer
  // allows it (down) or when the sender was at the old best (up); a sender that had stepped further down stays where it is.
  Rules.stepAfterTarget = function (step, oldFps, newFps) {
    const lo = Rules.startStep(newFps);
    if (step < lo) return lo;
    if (newFps > oldFps && step === Rules.startStep(oldFps)) return lo;
    return step;
  };
  // What the track fallback may send (RTCRtpSender encoding): 6 Mbps at 30 fps, 9 at 60.
  Rules.trackTune = function (fps) { return fps >= 60 ? { maxBitrate: 9000000, maxFramerate: 60 } : { maxBitrate: 6000000, maxFramerate: 30 }; };
  Rules.videoStep = function (step) { return LADDER[Math.max(0, Math.min(LADDER.length - 1, step | 0))]; };
  // A size inside 1920x1080 at `scale`, even numbers (H.264), never larger than the source.
  Rules.fitSize = function (w, h, scale) {
    if (!(w > 0) || !(h > 0)) return null;
    const k = Math.min(1, VIDEO.MAX_W / w, VIDEO.MAX_H / h) * (scale || 1);
    return { w: Math.max(2, Math.floor(w * k / 2) * 2), h: Math.max(2, Math.floor(h * k / 2) * 2) };
  };
  // Which way to get frames: MediaStreamTrackProcessor (Chrome, Edge), else a <video> element drawn through VideoFrame
  // (Safari, Firefox); null when this browser cannot encode, and the track path is used.
  Rules.frameSource = function (env) {
    if (!env || !env.videoEncoder || !env.videoFrame) return null;
    if (env.trackProcessor) return "processor";
    if (env.videoElement) return "video";
    return null;
  };
  Rules.avcCodecs = function (w, h) { return w * h > 1280 * 720 ? ["avc1.64002A", "avc1.640028", "avc1.42E028"] : ["avc1.64001F", "avc1.42E01F"]; };   // High 4.2 (1080p60), High 4.0, then Baseline
  // The encoder settings to try, best first (owner, 2026-12-15: soft text). Screen text is mostly still, and a "realtime" encoder
  // spends almost nothing on a still picture (0.4-0.8 Mbps of a 5 Mbps target), so the text between key frames is soft.
  // "quality" latency lets the encoder use the target for sharpness (a slide is not a video call: tens of ms more is fine) and
  // "variable" bitrate lets it spend more on a scroll and less on a still. Per-frame quantizer mode is left out: browsers give
  // it to software H.264 only, which would put 1080p text encoding on the presenter's CPU. Hardware first, then software; the
  // plain realtime setting stays as the last resort so an encoder that refuses "quality" still works.
  Rules.encoderConfigs = function (w, h, bitrate, fps) {
    const out = [];
    for (const codec of Rules.avcCodecs(w, h)) {
      for (const [latencyMode, hardwareAcceleration] of [["quality", "prefer-hardware"], ["realtime", "prefer-hardware"], ["quality", "no-preference"], ["realtime", "no-preference"]]) {
        out.push({ codec, width: w, height: h, bitrate, framerate: fps, bitrateMode: "variable", latencyMode, avc: { format: "avc" }, hardwareAcceleration });
      }
    }
    return out;
  };
  // An encoder can be set up, take frames and never give one back (Safari, 2026-12-16: no error either). After SILENT_MS without
  // a picture the next settings are tried, and after ENCODER_TRIES the media track takes over: "next" or "track".
  Rules.SILENT_MS = 1500;
  Rules.ENCODER_TRIES = 3;
  Rules.silentEncoder = function (tries) { return tries >= Rules.ENCODER_TRIES ? "track" : "next"; };
  // The picture behind a question or the join card is dimmed, once, while either is up (owner, 2026-12-16).
  Rules.dims = function (up) { return !!(up && (up.question || up.join)); };
  // A shared window this small is shown small to the room (owner, 2026-12-15: a 640x413 capture). Under 1280x720 worth of pixels.
  Rules.captureSmall = function (w, h) { return w > 0 && h > 0 && w * h < 1280 * 720; };
  Rules.SMALL_CAPTURE_LINE = "Your shared window is small, so the room sees it small. Make it bigger, or share the tab or whole screen.";
  // A WHOLE screen that arrives small is not a small window (owner, 2026-12-16: Safari gave 1496x966 once and 640x412 the next
  // time, the same shape, so the whole screen scaled down). "monitor" is the browser's displaySurface for a whole screen.
  Rules.SMALL_SCREEN_LINE = "The picture is arriving small. Press Stop and share again.";
  // The warning for a capture of `w` x `h` from `surface`: null when the size is fine. A window or a tab is small because it is
  // small (make it bigger); a whole screen is small because the browser gave too little (share again).
  Rules.smallLine = function (surface, w, h) {
    if (!Rules.captureSmall(w, h)) return null;
    return surface === "monitor" ? Rules.SMALL_SCREEN_LINE : Rules.SMALL_CAPTURE_LINE;
  };
  // The size a whole-screen capture should have: the screen in device pixels, fitted inside 1920x1080, never scaled up.
  Rules.screenCaptureSize = function (screenW, screenH, dpr) {
    const pw = screenW * (dpr || 1), ph = screenH * (dpr || 1);
    if (!(pw > 0 && ph > 0)) return null;
    const k = Math.min(1, 1920 / pw, 1080 / ph);
    return { w: Math.round(pw * k), h: Math.round(ph * k) };
  };
  Rules.REGRAB_TRIES = 2;       // asks for full size, then quietly nothing
  Rules.REGRAB_BELOW = 0.75;    // a capture under this share of the expected width is "well under"
  Rules.REGRAB_WAIT_MS = 2000;  // between asks, so the browser has time to hand over bigger frames
  // What to do about a capture's size: "ok" (fine, or not a whole screen), "ask" (apply constraints for `size`) or "giveUp"
  // (asked `tries` times already; say nothing more). `tries` counts asks since the size was last fine.
  Rules.regrab = function (o) {
    if (!o || o.surface !== "monitor" || !(o.capW > 0)) return { action: "ok" };
    const want = Rules.screenCaptureSize(o.screenW, o.screenH, o.dpr);
    if (!want || o.capW >= want.w * Rules.REGRAB_BELOW) return { action: "ok" };
    if ((o.tries || 0) >= Rules.REGRAB_TRIES) return { action: "giveUp" };
    return { action: "ask", size: want };
  };
  // The constraints for that ask: the size as the ideal (no max, which Safari reads as a reason to pick a small preset) and the
  // frame rate that is wanted now.
  Rules.regrabConstraints = function (size, fps) {
    return { frameRate: { ideal: fps || 30, max: fps || 30 }, width: { ideal: size.w }, height: { ideal: size.h } };
  };
  // Which of the first-start marks (ms since the code was entered, or null) are in, in order, as `{"type":"timing"}`.
  Rules.TIMING_MARKS = ["knock", "allowed", "ice", "channels", "picked", "hello", "firstFrame", "config", "firstEncoded"];
  Rules.timingMessage = function (marks, extra) {
    const ms = {};
    for (const k of Rules.TIMING_MARKS) if (marks && marks[k] != null) ms[k] = Math.round(marks[k]);
    return Object.assign({ type: "timing", ms }, extra || {});
  };
  // Is this frame due for the encoder at `fps`? (a little early is fine: the source clock is not exact)
  Rules.frameDue = function (lastMs, nowMs, fps) { return !(lastMs > 0) || nowMs - lastMs >= 1000 / Math.max(1, fps) - 4; };
  // A delta frame is skipped (before encoding) while the channel is backed up; a key frame never is.
  Rules.feedAction = function (o) { return !o.key && o.buffered > VIDEO.BUFFER_LIMIT ? "skip" : "encode"; };
  Rules.keyDue = function (forced, lastKeyMs, nowMs) { return !!forced || !(lastKeyMs > 0) || nowMs - lastKeyMs >= VIDEO.KEY_EVERY_MS; };
  // Called every 0.5 s with the channel's backlog. `st` = { backedSince, calmSince } (0 = not started), returns the new state and
  // the move: "down" after BACKED_MS of backlog, "up" after CALM_MS without any.
  Rules.stepDecision = function (st, buffered, now, step, minStep) {
    const backed = buffered > VIDEO.BUFFER_LIMIT / 2;
    let { backedSince, calmSince } = st;
    let move = "hold";
    if (backed) {
      calmSince = 0; if (!backedSince) backedSince = now;
      if (now - backedSince >= VIDEO.BACKED_MS && step < LADDER.length - 1) { move = "down"; backedSince = now; }
    } else {
      backedSince = 0; if (!calmSince) calmSince = now;
      if (now - calmSince >= VIDEO.CALM_MS && step > (minStep | 0)) { move = "up"; calmSince = now; }
    }
    return { state: { backedSince, calmSince }, move };
  };

  // The wire: every message is [header][payload bytes]. A frame is cut into messages of at most MESSAGE_MAX; each carries the
  // same seq, flags, timestamp and total frame length, and its own index.
  Rules.videoPack = function (h, payload) {
    const out = new Uint8Array(VIDEO.HEADER + payload.byteLength), dv = new DataView(out.buffer);
    dv.setUint32(0, h.seq >>> 0, false); dv.setUint8(4, h.key ? VIDEO.KEY : 0); dv.setUint8(5, 0); dv.setUint16(6, h.index, false);
    dv.setUint32(8, Math.floor((h.ts || 0) / 4294967296) >>> 0, false); dv.setUint32(12, (h.ts || 0) >>> 0, false);
    dv.setUint32(16, h.total >>> 0, false);
    out.set(payload, VIDEO.HEADER);
    return out;
  };
  Rules.videoUnpack = function (buf) {
    const u8 = buf instanceof Uint8Array ? buf : new Uint8Array(buf);
    if (u8.byteLength <= VIDEO.HEADER) return null;
    const dv = new DataView(u8.buffer, u8.byteOffset, u8.byteLength);
    return { seq: dv.getUint32(0, false), key: (dv.getUint8(4) & VIDEO.KEY) !== 0, index: dv.getUint16(6, false),
      ts: dv.getUint32(8, false) * 4294967296 + dv.getUint32(12, false), total: dv.getUint32(16, false), payload: u8.subarray(VIDEO.HEADER) };
  };
  // One encoded frame as the messages to send, in order.
  Rules.videoChunks = function (seq, key, ts, data) {
    const per = VIDEO.MESSAGE_MAX - VIDEO.HEADER, out = [];
    Rules.chunks(data.byteLength, per).forEach((r, i) => out.push(Rules.videoPack({ seq, key, ts, index: i, total: data.byteLength }, data.subarray(r[0], r[1]))));
    return out;
  };

  // The `stats` control message while the data path is live (same keys as statsMessage, so the Mac reads both alike).
  Rules.dataStatsMessage = function (o) {
    const dt = o.seconds > 0 ? o.seconds : 5;
    return { type: "stats", w: o.w || 0, h: o.h || 0, fps: Math.round((o.frames || 0) / dt), limit: o.backedUp ? "bandwidth" : "none", limits: {},
      target: Math.round((o.bitrate || 0) / 1000), kbps: Math.round((o.bytes || 0) * 8 / 1000 / dt), encoder: o.encoder || "", scale: o.scale || 1,
      // what the browser really captured (track settings and the frames seen), against what the encoder was set to
      capture: { w: (o.cap && o.cap.w) || 0, h: (o.cap && o.cap.h) || 0, fps: (o.cap && o.cap.fps) || 0, surface: (o.cap && o.cap.surface) || "", cfgW: o.cfgW || 0, cfgH: o.cfgH || 0, latency: o.latency || "", mode: o.bitrateMode || "" },
      small: !!(o.cap && Rules.captureSmall(o.cap.frameW || o.cap.w, o.cap.frameH || o.cap.h)) };
  };

  // ---------- S16: a sharp still when the picture stops moving (docs/specs/stage-webrtc.md)
  // The page watches the frames it captures. A 64x36 grey signature of each (sampled ten times a second) says whether the picture
  // changed; once it has not for QUIET_MS, one full-size lossless still goes on the "still" channel and the Mac shows it until
  // the page says `motion`. Only the page judges change (the Mac has no copy of these numbers).
  const STILL = Rules.STILL = {
    W: 64, H: 36,                  // the signature
    RENDER_W: 256, RENDER_H: 144,  // drawn this big first, then each cell averages a 4x4 block (the Mac does the same)
    SAMPLE_MS: 100,                // look at the picture this often
    QUIET_MS: 500,                 // unchanged this long: send the still
    MIN_GAP_MS: 3000,              // never two stills closer than this (also what stops a loop if the two sides disagree)
    MEAN_MAX: 1.5,                 // changed: mean grey difference per cell at or above this (0-255) ...
    CELL_DELTA: 24, CELLS_MAX: 3,  // ... or more than CELLS_MAX cells differing by more than CELL_DELTA (a cursor is under one cell)
    MAX_SIDE: 1920,                // the still is at most 1920x1080 (the capture size, never up)
    MAX_PNG: 3 * 1024 * 1024,      // a PNG larger than this goes as JPEG instead
    JPEG_QUALITY: 0.95,
    CHUNK: 16 * 1024, BUFFER_LIMIT: 1024 * 1024, MAX_BYTES: 16 * 1024 * 1024,
  };

  // RGBA pixels (any size at least 64x36, usually 256x144) to the grey signature: each cell is the average grey of its block.
  Rules.stillSignature = function (rgba, w, h) {
    if (!rgba || w < STILL.W || h < STILL.H || rgba.length < w * h * 4) return null;
    const out = new Uint8Array(STILL.W * STILL.H);
    for (let cy = 0; cy < STILL.H; cy++) {
      const y0 = Math.floor(cy * h / STILL.H), y1 = Math.max(y0 + 1, Math.floor((cy + 1) * h / STILL.H));
      for (let cx = 0; cx < STILL.W; cx++) {
        const x0 = Math.floor(cx * w / STILL.W), x1 = Math.max(x0 + 1, Math.floor((cx + 1) * w / STILL.W));
        let sum = 0;
        for (let y = y0; y < y1; y++) for (let x = x0, i = (y * w + x0) * 4; x < x1; x++, i += 4) sum += Math.floor((299 * rgba[i] + 587 * rgba[i + 1] + 114 * rgba[i + 2]) / 1000);
        out[cy * STILL.W + cx] = Math.min(255, Math.floor(sum / ((y1 - y0) * (x1 - x0))));
      }
    }
    return out;
  };
  Rules.sigDifference = function (a, b) {
    let total = 0, cells = 0;
    for (let i = 0; i < a.length; i++) { const d = Math.abs(a[i] - b[i]); total += d; if (d > STILL.CELL_DELTA) cells++; }
    return { mean: total / a.length, cells };
  };
  // A different picture, not codec noise and not a cursor.
  Rules.sigChanged = function (a, b) {
    if (!a || !b || a.length !== b.length) return true;
    const d = Rules.sigDifference(a, b);
    return d.mean >= STILL.MEAN_MAX || d.cells > STILL.CELLS_MAX;
  };
  // The PAGE is the one authority on whether the picture is still (owner, 2026-12-15, after a still loop): it sees the raw
  // captured frames, so it compares raw with raw. It says `{"type":"motion"}` when the picture changes while a still is up; the
  // Mac keeps the still until `motion`, a new still, a path change or a stop, and never compares video with a still itself.
  // State: ref (the picture being watched), since, sent, lastSentAt, shown (a still is on the Mac), sentSig (the last still that
  // was fully sent), pending (the signature of the still being sent).
  Rules.stillNew = function () { return { ref: null, since: 0, sent: false, lastSentAt: 0, shown: false, sentSig: null, pending: null }; };
  // One sample of the picture: returns { state, action: "none" | "capture" | "motion" }. A change restarts the quiet time and, if
  // a still is up, says "motion"; after QUIET_MS without a change a still is captured once: never the same picture twice (it
  // must differ from the last one sent), never closer than MIN_GAP_MS.
  Rules.stillStep = function (st, sig, now) {
    const s = Object.assign({}, st);
    if (!s.ref || Rules.sigChanged(s.ref, sig)) {
      const motion = !!s.shown;
      s.ref = sig; s.since = now; s.sent = false; s.shown = false;
      return { state: s, action: motion ? "motion" : "none" };
    }
    if (!s.sent && now - s.since >= STILL.QUIET_MS && (!(s.lastSentAt > 0) || now - s.lastSentAt >= STILL.MIN_GAP_MS)) {
      s.sent = true;
      if (s.sentSig && !Rules.sigChanged(s.sentSig, sig)) return { state: s, action: "none" };   // the picture the Mac last got
      s.lastSentAt = now; s.pending = sig;
      return { state: s, action: "capture" };
    }
    return { state: s, action: "none" };
  };
  // The whole still reached the channel: the Mac is showing it now (until `motion`).
  Rules.stillSent = function (st) { return Object.assign({}, st, { shown: true, sentSig: st.pending || st.sentSig }); };
  // The still's size: the capture size inside 1920x1080, never up (even numbers are not needed for an image).
  Rules.stillSize = function (w, h) {
    if (!(w > 0) || !(h > 0)) return null;
    const k = Math.min(1, STILL.MAX_SIDE / w, 1080 / h);
    return { w: Math.max(1, Math.floor(w * k)), h: Math.max(1, Math.floor(h * k)) };
  };
  // PNG (lossless) unless it is over MAX_PNG, then JPEG at 0.95.
  Rules.stillFormat = function (pngBytes) { return pngBytes != null && pngBytes <= STILL.MAX_PNG ? { mime: "image/png", quality: undefined } : { mime: "image/jpeg", quality: STILL.JPEG_QUALITY }; };
  Rules.stillHeader = function (seq, w, h, bytes, mime) { return { type: "still", seq: seq | 0, w, h, bytes, mime }; };
  // Stills only when the Mac said it takes them and the path is live.
  Rules.stillAllowed = function (o) { return !!(o && o.macStill && o.presenting && o.channelOpen && o.pathLive); };

  // ---------- S17: the connection check before sharing (docs/specs/stage-webrtc.md)
  // About five seconds over the data link: round trips on `control` (ping/pong), then filler on the "probe" channel that the Mac
  // counts and reports back, and the ICE path type. The verdict is plain words; sharing is never blocked. Numbers equal Swift
  // `ConnectionCheckRules`.
  const CHECK = Rules.CHECK = {
    GREAT_MBPS: 6, GREAT_RTT: 80, WEAK_MBPS: 2, WEAK_RTT: 300,
    PINGS: 8, PING_GAP_MS: 120, PING_TIMEOUT_MS: 1500,
    PROBE_MS: 3500, PROBE_WAIT_MS: 3000, FILLER_HIGH: 1024 * 1024, FILLER_LOW: 512 * 1024, CHUNK: 16 * 1024,
  };
  // Weak first (a slow or laggy link is weak whatever else is true), then great, else ok.
  Rules.checkVerdict = function (mbps, rttMs) {
    if (mbps < CHECK.WEAK_MBPS || rttMs > CHECK.WEAK_RTT) return "weak";
    if (mbps >= CHECK.GREAT_MBPS && rttMs < CHECK.GREAT_RTT) return "great";
    return "ok";
  };
  Rules.checkWords = function (verdict) {
    if (verdict === "great") return "Great connection \u2014 everything will look sharp";
    if (verdict === "ok") return "OK \u2014 slides sharp, video may be soft";
    return "Weak connection \u2014 upload a PDF for the sharpest slides";
  };
  Rules.median = function (xs) {
    const a = xs.filter((x) => x >= 0).sort((p, q) => p - q);
    if (!a.length) return 0;
    const m = a.length >> 1;
    return a.length % 2 ? a[m] : (a[m - 1] + a[m]) / 2;
  };
  Rules.mbpsOf = function (bytes, ms) { return !(ms > 0) ? 0 : bytes * 8 / ms / 1000; };
  Rules.mbpsText = function (mbps) { return mbps >= 10 ? Math.round(mbps) + " Mbps" : (Math.round(mbps * 10) / 10).toFixed(1) + " Mbps"; };
  // Addresses that are on a local network (private, link-local, or a .local name).
  Rules.isLocalAddress = function (a) {
    a = String(a || "").toLowerCase();
    return /\.local$/.test(a) || /^10\./.test(a) || /^192\.168\./.test(a) || /^172\.(1[6-9]|2\d|3[01])\./.test(a) || /^169\.254\./.test(a) || /^f[cd][0-9a-f]{2}:/.test(a) || /^fe80:/.test(a);
  };
  // The selected candidate pair, each side { type, address }: "same-network" when neither side needed the internet.
  Rules.pathKind = function (local, remote) {
    const l = local || {}, r = remote || {};
    if (l.type === "relay" || r.type === "relay" || l.type === "srflx" || r.type === "srflx") return "internet";
    if (l.type === "host" && r.type === "host") return "same-network";
    return Rules.isLocalAddress(r.address) ? "same-network" : "internet";
  };
  Rules.pathWords = function (path) { return path === "same-network" ? "same Wi-Fi" : "over the internet"; };
  // What the page shows once it has numbers: { verdict, title, line }. line: "18 Mbps up, 12 ms, same Wi-Fi".
  Rules.checkView = function (mbps, rttMs, path) {
    const verdict = Rules.checkVerdict(mbps, rttMs);
    return { verdict, title: Rules.checkWords(verdict), line: Rules.mbpsText(mbps) + " up \u00b7 " + Math.round(rttMs) + " ms \u00b7 " + Rules.pathWords(path) };
  };
  // The message to the Mac.
  Rules.checkMessage = function (mbps, rttMs, path) {
    return { type: "check", verdict: Rules.checkVerdict(mbps, rttMs), mbps: Math.round(mbps * 10) / 10, rtt: Math.round(rttMs), path };
  };


  // ---------- S13: the states of the page, as plain decisions

  // The connecting screen. state: "connecting" | "reconnecting" | "problem" | "live". `again` offers Try again.
  Rules.connectView = function (state) {
    if (state === "live") return { title: "Connected", line: "", busy: false, again: false };
    if (state === "problem") return { title: "Could not reach the Mac", line: "Check that the Mac is on the same Wi-Fi and Greenroom is still in Stage.", busy: false, again: true };
    if (state === "reconnecting") return { title: "Connecting to the Mac\u2026", line: "The link dropped. Trying again.", busy: true, again: false };
    return { title: "Connecting to the Mac\u2026", line: "", busy: true, again: false };
  };

  // The strip at the top of Choose what to present when something was stopped or can be started again.
  // saved: null | { kind: "pdf", name, count, at } | { kind: "link", host }. `stopped` is true right after Stop.
  Rules.resumeView = function (saved, stopped) {
    if (!saved) return stopped ? { title: "Presentation stopped", line: "Nothing is going to the meeting.", action: "", detail: "" } : null;
    const head = stopped ? "Presentation stopped" : "Your last presentation";
    if (saved.kind === "pdf") {
      const n = Math.max(1, saved.count | 0), at = Math.min(n, Math.max(1, (saved.at | 0) + 1));
      return { title: head, detail: (saved.name || "Your deck") + " \u00b7 slide " + at + " of " + n,
        line: stopped ? "Nothing is going to the meeting. Start picks up at slide " + at + "." : "", action: "Start from slide " + at };
    }
    return { title: head, detail: saved.host || "Your link", line: stopped ? "Nothing is going to the meeting. Share the tab again to continue." : "", action: "Present it again" };
  };

  // The short name of a link for a label: its host without "www.". "" when it is not a link.
  Rules.hostOf = function (text) {
    try { return new URL(String(text || "")).hostname.replace(/^www\./, ""); } catch (_) { return ""; }
  };

  // A private deck: the server's look said it wants a sign-in. Then the page offers "Present it from its own tab".
  Rules.offersOwnTab = function (look) { return !!look && look.mode === "blocked"; };

  // getDisplayMedia options for sharing the deck's own tab: a browser tab, not this page, and the share may switch tabs.
  Rules.ownTabOptions = function () {
    return {
      video: Rules.captureVideo({ displaySurface: "browser" }),
      audio: false, selfBrowserSurface: "exclude", surfaceSwitching: "include", preferCurrentTab: false,
    };
  };
  // Owner, 2026-12-15: the whole screen (Keynote, PowerPoint, anything on the laptop). This page is left out of the list.
  // `room` (the picture goes on the room display too): `screen` = { width, height, dpr } of this display, capture not capped to 1080p.
  Rules.screenOptions = function (room, screen) {
    return {
      video: room ? Rules.roomCaptureVideo(screen, { displaySurface: "monitor" }) : Rules.captureVideo({ displaySurface: "monitor" }),
      // All hints (MDN getDisplayMedia: they cannot limit the user's choices): screens listed first, no tabs to swap to.
      // monitorTypeSurfaces must stay "include": "exclude" together with displaySurface "monitor" throws a TypeError.
      audio: false, selfBrowserSurface: "exclude", surfaceSwitching: "exclude", monitorTypeSurfaces: "include", preferCurrentTab: false,
    };
  };
  // The picker only hints, so after the pick the track says what was really shared (track.getSettings().displaySurface).
  // For Share your screen only a whole screen is right ("monitor"); a browser that does not report the surface (Safari may
  // not) is trusted.
  Rules.WRONG_SURFACE_NOTE = "You shared a tab. Share your entire screen so slides in full screen show.";
  Rules.WRONG_SURFACE_NOTE_WINDOW = "You shared a window. Share your entire screen so slides in full screen show.";
  Rules.SHARE_AGAIN = "Share again";
  Rules.screenSurfaceVerdict = function (displaySurface) {
    if (!displaySurface || displaySurface === "monitor") return { ok: true, note: null };
    return { ok: false, note: displaySurface === "browser" ? Rules.WRONG_SURFACE_NOTE : Rules.WRONG_SURFACE_NOTE_WINDOW, again: Rules.SHARE_AGAIN };
  };
  // Full screen refused (no transient activation left, as after a share picker): say what to press.
  Rules.FULLSCREEN_REFUSED = "Your browser needs one more click to go full screen. Press Start presenting.";
  // What the presenting screen says for a shared tab or the whole screen.
  Rules.liveWords = function (screen) {
    return screen
      ? { title: "Presenting your screen", line: "Sending your screen to the Mac.", hint: "Everything on this screen goes to the Mac. Open your slides and start the slideshow, then come back here to stop.", swap: "Share something else", fallback: "Your screen" }
      : { title: "Presenting your tab", line: "Sending the tab to the Mac.", hint: "Start the deck\u2019s own slideshow in its tab, then come back here to stop.", swap: "Share a different tab", fallback: "A browser tab" };
  };
  // The same, for the page's own frame (a public link or an HTML deck): the share question is answered "This tab".
  // Screen capture differs by browser (owner, 2026-12-15): Chrome and Edge can offer just this tab (and leave full screen
  // while their picker is up); Safari and Firefox offer only a window or the whole screen. One page, per-browser asks.
  Rules.canShareThisTab = function (browser) { return browser === "chrome" || browser === "edge"; };
  Rules.thisTabOptions = function (browser) {
    const video = Rules.captureVideo();
    if (browser === undefined || Rules.canShareThisTab(browser)) return { video, audio: false, preferCurrentTab: true, selfBrowserSurface: "include" };
    return { video: Object.assign({ displaySurface: "window" }, video), audio: false };
  };
  // What to pick in the browser's own share picker.
  Rules.sharePick = function (browser) {
    if (Rules.canShareThisTab(browser)) return "Your browser asks what to share: pick This tab.";
    if (browser === "safari") return "Safari asks what to share: pick this Safari window, not the whole screen.";   // Safari offers windows and screens only, no tabs
    if (browser === "firefox") return "Firefox asks what to share: pick this Firefox window, not the whole screen.";
    return "Your browser asks what to share: pick this tab or this window, not the whole screen.";
  };
  // Safari and Firefox share a WINDOW; going full screen after that moves the window to its own Space and the share
  // freezes on the full-screen fade (owner, 2026-12-15). There, full screen comes first, from the same click.
  Rules.fullscreenBeforeShare = function (browser) { return !Rules.canShareThisTab(browser); };
  Rules.shareButton = function (browser) { return Rules.canShareThisTab(browser) ? "Share this tab" : "Share this window"; };
  // A whole screen was picked: say what that means (everything on it reaches the Mac).
  Rules.surfaceWarning = function (displaySurface) {
    return displaySurface === "monitor" ? "You are sharing your whole screen. Everything on it, notifications included, goes to the Mac. To send only the slides, press Stop and pick this window." : null;
  };

  // What Stop does, in order, so the page and the tests agree: the Mac is told first, then the capture ends.
  Rules.STOP_STEPS = ["tell-mac", "end-capture", "leave-fullscreen", "back-to-choose"];
  // Which saved presentation Stop keeps: a PDF stays loaded (start resumes at the slide); a link or tab is shared again.
  Rules.savedAfterStop = function (mode, file, deckCount, cur, opt) {
    if (mode === "pdf" && file) return { kind: "pdf", name: file.name || "", count: deckCount | 0, at: cur | 0 };
    if ((mode === "link" || mode === "tab") && opt) return { kind: "link", host: opt.label || Rules.hostOf(opt.original || opt.url) || "Your deck", opt };
    return null;
  };

  // Which `share` kind follows a control message (null: none does). The Mac uses it to decide who draws the question and join
  // cards: "greenroomTab" (this page's own Share this tab), "otherTab" (a deck in its own tab), "screen", "pdf", "none".
  Rules.shareKindFor = function (msg, mode, opt) {
    if (!msg) return null;
    if (msg.type === "stop") return "none";
    if (msg.type !== "hello") return null;
    if (msg.mode === "pdf") return "pdf";
    if (msg.mode !== "stream") return null;
    if (mode === "link") return "greenroomTab";
    if (mode === "tab") return opt && opt.room ? "roomScreen" : opt && opt.screen ? "screen" : "otherTab";
    return "none";
  };


  // ---------- Present on the room screen (owner, 2026-12-15)
  // The laptop is plugged into the room display (extended). The presenter picks their LAPTOP screen; this page plays that capture
  // full screen on the room display, and the same capture goes to the Mac like "Share your screen" (kind `roomScreen`).
  Rules.ROOM = {
    title: "Present on the room screen",
    sub: "Plug into the room\u2019s screen. We show your laptop there, with questions on top.",
    put: "Put this on the room screen",
    manual: "Drag this tab to the room screen, then double-click the picture to go full screen.",
    mirror: "You picked the room screen. Stop and pick your laptop screen instead.",
    extended: "Set the room screen to extended in your display settings.",
    denied: "Your browser did not let this page see your screens. Drag this tab to the room screen, then double-click the picture to go full screen.",
    again: "Press the button once more.",
    leave: "Leave full screen", enter: "Full screen",
    label: "Your laptop screen",
  };
  // Needs the browser's screen capture; a phone or tablet has none.
  Rules.roomAvailable = function (canCapture) { return !!canCapture; };
  // How the picture reaches the other display. Chrome and Edge have the Window Management API (`getScreenDetails`, then
  // `requestFullscreen({screen})`, after a permission prompt); Safari and Firefox do not, so the tab is dragged over by hand and
  // a double-click on the picture goes full screen there.
  Rules.roomFullscreenWay = function (env) { return env && env.getScreenDetails ? "window-management" : "drag-and-double-click"; };
  Rules.roomInstruction = function (way) { return way === "window-management" ? "" : Rules.ROOM.manual; };
  Rules.roomFsLabel = function (isFullscreen) { return isFullscreen ? Rules.ROOM.leave : Rules.ROOM.enter; };
  // screens: [{ isPrimary, isInternal, left, top, width, height }] (plain copies of ScreenDetailed); current: the index of the screen
  // this tab sits on. The room screen is not the one the tab is on: an external one first, then a non-primary one, then the
  // first other. -1 when there is no other screen (mirrored, or only one display).
  Rules.pickRoomScreen = function (screens, current) {
    let best = -1, bestScore = -1;
    (screens || []).forEach((sc, i) => {
      if (i === current) return;
      const score = (sc && sc.isInternal === false ? 2 : 0) + (sc && !sc.isPrimary ? 1 : 0);
      if (score > bestScore) { best = i; bestScore = score; }
    });
    return best;
  };
  // Which screen a capture shows, from its size: the one screen whose shape (and, if several share it, size) matches. -1 when
  // that cannot be told (two displays of the same size and shape): the visual check decides then.
  Rules.capturedScreenIndex = function (settings, screens, dpr) {
    const w = settings && settings.width, h = settings && settings.height;
    if (!(w > 0 && h > 0) || !screens || !screens.length) return -1;
    const scale = dpr > 0 ? dpr : 1;
    const shape = [];
    screens.forEach((sc, i) => { if (sc && sc.width > 0 && sc.height > 0 && Math.abs(sc.width / sc.height - w / h) < 0.01) shape.push(i); });
    if (shape.length === 1) return shape[0];
    const exact = shape.filter((i) => Math.round(screens[i].width * scale) === w && Math.round(screens[i].height * scale) === h);
    return exact.length === 1 ? exact[0] : -1;
  };
  // The guards, before the picture goes to the other display (needs the screen list). Returns null (go on) or
  // { kind: "extended" | "mirror", text }.
  //   count: displays seen; target: the index chosen for the room; captured: the index the capture shows (-1: unknown).
  Rules.roomGuard = function (o) {
    if (!o) return null;
    if (!(o.count >= 2) || !(o.target >= 0)) return { kind: "extended", text: Rules.ROOM.extended };
    if (o.captured >= 0 && o.captured === o.target) return { kind: "mirror", text: Rules.ROOM.mirror };
    return null;
  };
  // Going full screen never waits on the screen list or on a guard. `detailsKnown`: the screen list is already loaded (permission
  // granted earlier); `already`: the page is full screen on the tab's own display. Returns { now, target, offerMove, note }:
  //   now "target": full screen on that display in the click; "current": full screen where the tab is, right away.
  //   offerMove: show "Move to the room screen" (a fresh click moves a full-screen page to another display).
  //   note: a line to show (mirror), never a reason to stay out of full screen.
  Rules.roomFullscreenPlan = function (o) {
    o = o || {};
    const known = !!o.detailsKnown && Array.isArray(o.screens) && o.screens.length > 0;
    if (!known) return { now: "current", target: -1, offerMove: false, note: null };
    const target = Rules.pickRoomScreen(o.screens, o.current);
    if (!(target >= 0)) return { now: "current", target: -1, offerMove: false, note: null };   // one display: here is the room
    if (o.captured >= 0 && o.captured === target) return { now: "current", target, offerMove: false, note: Rules.ROOM.mirror };
    return { now: o.already ? "current" : "target", target, offerMove: !!o.already, note: null };
  };
  // Without the screen list, Chrome still says whether the displays are extended (`screen.isExtended`); false means mirrored or one.
  Rules.roomMirroredDisplays = function (screenObj) { return !!screenObj && screenObj.isExtended === false; };
  // The hall of mirrors, seen without the room noticing. Only when the size and shape match could not tell. On the way into full
  // screen, while the picture is still black (the video is hidden), a tiny pattern (4 x 4 cells of 6 px: a checker of two
  // near-blacks and one mid-grey cell) is drawn in the top-left corner for about 200 ms. If the capture holds this page, the same
  // pattern shows up in the captured frame's top-left corner, scaled by capture px per page px.
  Rules.PROBE = { PX: 24, CELL: 6, DARK: 10, LIGHT: 40, MARK: 160, MARK_AT: 6 };   // MARK_AT: the mid-grey cell's index (row 1, col 2)
  Rules.probePattern = function () {
    const P = Rules.PROBE, out = [];
    for (let i = 0; i < 16; i++) out.push(i === P.MARK_AT ? P.MARK : ((i % 4) + Math.floor(i / 4)) % 2 ? P.LIGHT : P.DARK);
    return out;
  };
  // The 16 grey cell averages of an RGBA picture (w x h) cut from its top-left corner `side` px square (a captured frame holds the
  // pattern scaled up or down; the page draws it to a 24 px canvas first, so w = h = 24 usually).
  Rules.patternCells = function (rgba, w, h) {
    if (!rgba || !(w >= 4 && h >= 4) || rgba.length < w * h * 4) return null;
    const out = [];
    for (let cy = 0; cy < 4; cy++) for (let cx = 0; cx < 4; cx++) {
      const x0 = Math.floor(cx * w / 4), x1 = Math.floor((cx + 1) * w / 4), y0 = Math.floor(cy * h / 4), y1 = Math.floor((cy + 1) * h / 4);
      let sum = 0, n = 0;
      for (let y = y0; y < y1; y++) for (let x = x0; x < x1; x++) { const i = (y * w + x) * 4; sum += (299 * rgba[i] + 587 * rgba[i + 1] + 114 * rgba[i + 2]) / 1000; n++; }
      out.push(n ? sum / n : 0);
    }
    return out;
  };
  // Is the pattern there? The mid-grey cell stands out from the rest, and the 16 cells follow the pattern closely (a flat picture,
  // a gradient or ordinary screen content does not).
  Rules.probeMatch = function (cells) {
    if (!cells || cells.length !== 16) return false;
    const want = Rules.probePattern(), P = Rules.PROBE;
    let err = 0; for (let i = 0; i < 16; i++) err += Math.abs(cells[i] - want[i]);
    if (err / 16 > 14) return false;
    const others = cells.filter((_, i) => i !== P.MARK_AT);
    return cells[P.MARK_AT] - Math.max.apply(null, others) > 60;
  };
  // Any of several samples taken while the pattern is up (the capture lags the page by a little).
  Rules.probeVerdict = function (samples) { return (samples || []).some(Rules.probeMatch); };
  // Only a capture whose screen could not be told by size and shape needs the probe.
  Rules.needsProbe = function (capturedIndex) { return !(capturedIndex >= 0); };

  // ---------- The host's slide on this page (docs/specs/stage-webrtc.md "The host's slide", stage-mode.md S15)
  // While the Mac has one of the host's own slides on air it sends it over `control`: `{"type":"hostslide","id":X}` (show X) or the
  // same with no id (take it off), `{"type":"hostslideData","id":X,"mime","size"}` followed by binary chunks of that picture once
  // this page asked for it (`{"type":"hostslideNeed","id":X}`; the page keeps a few, so the same picture is never sent twice).
  Rules.HOST_SLIDE = { keep: 4, maxBytes: 16 * 1024 * 1024, fadeMs: 220, caption: "Showing a slide from the host", mimes: ["image/jpeg", "image/png"] };
  const ID = /^[A-Za-z0-9_-]{1,64}$/;
  Rules.hostSlideMessage = function (m) {
    if (!m || typeof m !== "object") return null;
    if (m.type === "hostslide") {
      if (m.id == null || m.id === "") return { kind: "clear" };
      return typeof m.id === "string" && ID.test(m.id) ? { kind: "show", id: m.id } : null;
    }
    if (m.type === "hostslideData") {
      const H = Rules.HOST_SLIDE;
      if (typeof m.id !== "string" || !ID.test(m.id) || H.mimes.indexOf(m.mime) < 0) return null;
      if (!(Number.isInteger(m.size) && m.size > 0 && m.size <= H.maxBytes)) return null;
      return { kind: "data", id: m.id, mime: m.mime, size: m.size };
    }
    return null;
  };
  // Ask only when the picture is neither kept nor already on its way.
  Rules.hostSlideNeeds = function (id, cachedKeys, receivingId) { return (cachedKeys || []).indexOf(id) < 0 && receivingId !== id; };
  Rules.hostSlideKeepsReceiving = function (recv, shownId) { return !!recv && recv.id === shownId; };
  Rules.hostSlideAsk = function (id) { return { type: "hostslideNeed", id }; };
  Rules.hostSlideFeatures = function () { return { type: "features", hostSlide: true }; };
  // A header starts a fresh picture (a half-sent older one is dropped); chunks with no header are dropped; more than promised abandons it.
  Rules.hostSlideBegin = function (d) { return { id: d.id, mime: d.mime, size: d.size, got: 0 }; };
  Rules.hostSlideChunk = function (recv, bytes) {
    if (!recv) return { recv: null, done: false };
    const got = recv.got + bytes;
    if (got > recv.size) return { recv: null, done: false, bad: true };
    const next = { id: recv.id, mime: recv.mime, size: recv.size, got };
    return { recv: next, done: got === recv.size };
  };
  // A finished picture shows only if it is the one wanted now: the last click wins.
  Rules.hostSlideShows = function (wantedId, arrivedId) { return !!wantedId && wantedId === arrivedId; };
  // Least recently used goes first: `keys` in use order (oldest first); `id` becomes the newest.
  Rules.hostSlideCache = function (keys, id) {
    const next = (keys || []).filter((k) => k !== id); next.push(id);
    const evict = next.length > Rules.HOST_SLIDE.keep ? next.splice(0, next.length - Rules.HOST_SLIDE.keep) : [];
    return { keys: next, evict };
  };
  // Full bleed wherever the page is presenting; inside the page (never forcing full screen) on the choose/live screens.
  Rules.hostSlidePlace = function (scr) {
    if (scr === "deck" || scr === "web" || scr === "room") return "stage";
    if (scr === "start" || scr === "tab" || scr === "live") return "inline";
    return "hidden";
  };
  Rules.hostSlideFade = function (reduced) { return reduced ? 0 : Rules.HOST_SLIDE.fadeMs; };

  if (typeof module !== "undefined" && module.exports) module.exports = Rules;
  else root.GreenroomRules = Rules;
})(typeof window !== "undefined" ? window : globalThis);
