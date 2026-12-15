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

  // The presenter code as typed: forgive case, spaces and dashes. "" when it cannot be a code (same alphabet as the server).
  Rules.cleanCode = function (input) {
    const c = String(input || "").toUpperCase().replace(/[^A-Z0-9]/g, "").replace(/[01OIL]/g, "");
    return c.slice(0, 6);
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
  Rules.isCode = function (c) { return /^[23456789A-HJKMNP-Z]{6}$/.test(String(c || "")); };

  // Reconnect delay for attempt n (0-based): 0.5 s doubling to 5 s.
  Rules.backoff = function (n) { return Math.min(5000, 500 * Math.pow(2, Math.max(0, n))); };

  // Where a peer connection state means "lost" (reconnect) rather than "still trying".
  Rules.isLost = function (state) { return state === "failed" || state === "closed" || state === "disconnected"; };

  // Server bye -> what to tell the presenter and whether to rejoin. A bye from the Mac has no reason.
  Rules.byeAction = function (data) {
    const reason = data && data.reason;
    if (reason === "replaced") return { rejoin: false, message: "Another presenter took over." };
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
  Rules.scaleDown = function (w, h) {
    if (!w || !h) return 1;
    return Math.max(1, w / 1920, h / 1080);
  };

  if (typeof module !== "undefined" && module.exports) module.exports = Rules;
  else root.GreenroomRules = Rules;
})(typeof window !== "undefined" ? window : globalThis);
