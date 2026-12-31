// Pictures and videos in the chat: the pure decisions (what a file is by its first bytes, what may be sent, what a
// frame on the `files` channel may say). No DOM, so they run under node (server/questions/test/room-files.test.js).
// The Mac's half is App/GuestLink/GuestFileRules.swift: the same frames and the same limits.
"use strict";
(function (root) {
  const MB = 1024 * 1024;
  const Files = {
    CHUNK: 16 * 1024,
    HIGH: 1 * MB,            // more than this waiting in the channel and the sender waits, so sound and picture go on
    AT_ONCE: 10,
    PER_MINUTE: 20,
    PICTURE: 20 * MB,
    VIDEO: 50 * MB,
    FILE: 50 * MB,           // only from the Mac: the page sends pictures and videos
    PIXELS: 16 * 1000 * 1000,
  };
  const limit = (kind) => (kind === "picture" ? Files.PICTURE : kind === "video" ? Files.VIDEO : Files.FILE);
  const at = (b, from, text) => Array.from(text).every((c, i) => b[from + i] === c.charCodeAt(0));

  // By the first bytes, never the name. SVG and HTML are not among them, so they are never drawn.
  Files.sniff = (head) => {
    const b = head || [];
    const is = (kind, type) => ({ kind, type });
    if (b[0] === 0xff && b[1] === 0xd8 && b[2] === 0xff) return is("picture", "image/jpeg");
    if (b[0] === 0x89 && at(b, 1, "PNG\r\n\x1a\n")) return is("picture", "image/png");
    if (at(b, 0, "GIF87a") || at(b, 0, "GIF89a")) return is("picture", "image/gif");
    if (at(b, 0, "RIFF") && at(b, 8, "WEBP")) return is("picture", "image/webp");
    if (at(b, 4, "ftyp")) {
      const brand = String.fromCharCode(b[8] || 0, b[9] || 0, b[10] || 0, b[11] || 0);
      if (/^(heic|heix|heim|heis|hevc|mif1|msf1)$/.test(brand)) return is("picture", "image/heic");
      if (brand === "qt  ") return is("video", "video/quicktime");
      return /^(isom|iso2|iso4|iso5|iso6|mp41|mp42|avc1|M4V |MSNV|dash)$/.test(brand) ? is("video", "video/mp4") : null;
    }
    // EBML: WebM says so in its header.
    if (b[0] === 0x1a && b[1] === 0x45 && b[2] === 0xdf && b[3] === 0xa3 &&
        String.fromCharCode(...Array.from(b).slice(0, 64)).includes("webm")) return is("video", "video/webm");
    return null;
  };

  // A name with no path, no control characters and no dots to hide behind.
  Files.cleanName = (name, fallback) => {
    const last = String(name || "").split(/[\\/]/).pop().replace(/[\u0000-\u001f\u007f\u202a-\u202e\u2066-\u2069]/g, "");
    const plain = Array.from(last.replace(/^[.\s]+/, "").trim()).slice(-120).join("");
    return plain || fallback || "File";
  };
  Files.named = (name, type) => {
    const ext = { "image/jpeg": "jpg", "image/png": "png", "image/gif": "gif", "image/webp": "webp" }[type];
    return ext ? Files.cleanName(name, "Picture").replace(/\.[A-Za-z0-9]{1,5}$/, "") + "." + ext : Files.cleanName(name, "Video");
  };
  Files.size = (bytes) => (bytes >= MB ? (Math.round((bytes / MB) * 10) / 10) + " MB" : Math.max(1, Math.round(bytes / 1024)) + " KB");
  Files.length = (seconds) => {
    if (!(seconds > 0) || !isFinite(seconds)) return "";
    const s = Math.round(seconds), h = Math.floor(s / 3600), m = Math.floor(s / 60) % 60, two = (n) => String(n).padStart(2, "0");
    return h ? h + ":" + two(m) + ":" + two(s % 60) : m + ":" + two(s % 60);
  };
  // What is said instead of sending, or "".
  Files.refusal = (kind, bytes) => {
    if (!bytes) return "That file is empty.";
    if (bytes <= limit(kind)) return "";
    const what = kind === "picture" ? "Pictures" : kind === "video" ? "Videos" : "Files";
    return what + " can be up to " + limit(kind) / MB + " MB.";
  };
  Files.OTHER = "Only pictures and videos can be sent.";
  Files.HEIC = "This browser can\u2019t send that kind of picture. Send a JPEG.";
  Files.TOO_MANY = "Up to " + Files.AT_ONCE + " at once.";
  Files.TOO_FAST = "That\u2019s a lot at once. Wait a minute, then send more.";
  Files.thing = (kind) => (kind === "picture" ? "a picture" : kind === "video" ? "a video" : "a file");
  Files.said = (name, kind) => name + " sent " + Files.thing(kind);
  // True when one more may be sent now. `times`: when the last ones went.
  Files.mayPace = (times, now) => times.filter((t) => now - t < 60000).length < Files.PER_MINUTE;

  const text = (v, most) => (typeof v === "string" ? Array.from(v).slice(0, most).join("") : "");
  const number = (v) => (typeof v === "number" && isFinite(v) && v > 0 ? v : null);
  // A header that came over the channel, read with care; null for one that is not to be taken.
  Files.header = (m) => {
    if (!m || m.type !== "file" || typeof m.id !== "string" || !m.id || m.id.length > 80) return null;
    const bytes = m.bytes;
    if (!Number.isInteger(bytes) || bytes <= 0 || bytes > Files.FILE) return null;
    const c = m.chat && typeof m.chat === "object" ? m.chat : {};
    const mime = text(m.mime, 80);
    const kind = /^image\/(jpeg|png|gif|webp)$/.test(mime) ? "picture" : /^video\/(mp4|quicktime|webm)$/.test(mime) ? "video" : "file";
    return {
      id: m.id, name: Files.cleanName(m.name), mime, kind, bytes,
      width: number(m.w), height: number(m.h), seconds: number(m.s),
      chat: { id: text(c.id, 120), text: text(c.text, 500), from: text(c.from, 40), host: c.host === true,
        secret: !!c.to, at: number(c.at), reply: c.reply && typeof c.reply === "object" ? c.reply : null },
    };
  };
  Files.frame = (file, chat) => {
    const m = { type: "file", id: file.id, name: file.name, mime: file.mime, bytes: file.bytes, chat };
    if (file.width && file.height) { m.w = file.width; m.h = file.height; }
    if (file.seconds) m.s = file.seconds;
    return m;
  };

  if (typeof module !== "undefined" && module.exports) module.exports = Files;
  else root.RoomFileRules = Files;
})(this);
