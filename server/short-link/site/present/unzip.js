// A tiny unzip for HTML decks, in the browser: no libraries. Reads the central directory, refuses anything unsafe before
// a byte is unpacked, and inflates with DecompressionStream('deflate-raw'). Also runs under node (tests).
// Same limits as the Mac had (stage-mode S8.2): no symlinks, no absolute or `..` names, at most 5000 entries, at most 1 GB.
"use strict";
(function (root) {
  const U = {};
  U.MAX_ENTRIES = 5000;
  U.MAX_BYTES = 1024 * 1024 * 1024;

  const MIME = {
    html: "text/html; charset=utf-8", htm: "text/html; charset=utf-8", css: "text/css; charset=utf-8", js: "text/javascript; charset=utf-8",
    mjs: "text/javascript; charset=utf-8", json: "application/json", svg: "image/svg+xml", png: "image/png", jpg: "image/jpeg", jpeg: "image/jpeg",
    gif: "image/gif", webp: "image/webp", avif: "image/avif", ico: "image/x-icon", woff: "font/woff", woff2: "font/woff2", ttf: "font/ttf", otf: "font/otf",
    mp4: "video/mp4", webm: "video/webm", mp3: "audio/mpeg", wav: "audio/wav", ogg: "audio/ogg", m4a: "audio/mp4", txt: "text/plain; charset=utf-8",
    xml: "application/xml", wasm: "application/wasm", map: "application/json", md: "text/plain; charset=utf-8",
  };
  U.mimeFor = function (name) {
    const m = /\.([A-Za-z0-9]+)$/.exec(name);
    return (m && MIME[m[1].toLowerCase()]) || "application/octet-stream";
  };

  // A path inside the deck: no absolute names, no `..`, no backslashes or control characters. Returns the clean path or null.
  U.safeName = function (name) {
    if (typeof name !== "string" || !name || name.length > 500) return null;
    if (/[\u0000-\u001f\u007f\\]/.test(name) || name.charAt(0) === "/" || /^[A-Za-z]:/.test(name)) return null;
    const parts = name.split("/").filter((p) => p !== "" && p !== ".");
    if (!parts.length || parts.indexOf("..") >= 0) return null;
    return parts.join("/");
  };

  // The index of entries: [{ name, method, csize, size, offset, dir }]. Throws Error(message in plain words) on a bad or unsafe zip.
  U.list = function (buf) {
    const dv = new DataView(buf.buffer, buf.byteOffset, buf.byteLength);
    let eocd = -1;
    for (let i = buf.length - 22; i >= Math.max(0, buf.length - 22 - 65535); i--) {
      if (dv.getUint32(i, true) === 0x06054b50) { eocd = i; break; }
    }
    if (eocd < 0) throw new Error("That does not look like a zip file.");
    const count = dv.getUint16(eocd + 10, true);
    let size = dv.getUint32(eocd + 12, true), at = dv.getUint32(eocd + 16, true);
    if (count === 0xffff || size === 0xffffffff || at === 0xffffffff) throw new Error("That zip is too big or uses a format Greenroom cannot open. Upload a single .html or a PDF.");
    if (count > U.MAX_ENTRIES) throw new Error("That zip has too many files (over " + U.MAX_ENTRIES + ").");
    const out = []; let total = 0;
    for (let n = 0; n < count; n++) {
      if (at + 46 > buf.length || dv.getUint32(at, true) !== 0x02014b50) throw new Error("That zip is damaged.");
      const flags = dv.getUint16(at + 8, true), method = dv.getUint16(at + 10, true);
      const csize = dv.getUint32(at + 20, true), usize = dv.getUint32(at + 24, true);
      const nlen = dv.getUint16(at + 28, true), xlen = dv.getUint16(at + 30, true), clen = dv.getUint16(at + 32, true);
      const ext = dv.getUint32(at + 38, true), offset = dv.getUint32(at + 42, true);
      const raw = new TextDecoder("utf-8").decode(buf.subarray(at + 46, at + 46 + nlen));
      at += 46 + nlen + xlen + clen;
      const dir = raw.charAt(raw.length - 1) === "/";
      if (flags & 1) throw new Error("That zip is password protected.");
      if (((ext >>> 16) & 0xf000) === 0xa000) throw new Error("That zip contains a link (symlink), which Greenroom will not open.");
      const name = U.safeName(raw);
      if (!name) { if (dir && /^[.\/]*$/.test(raw)) continue; throw new Error("That zip has a file name Greenroom will not open (" + raw.slice(0, 60) + ")."); }
      if (usize === 0xffffffff || csize === 0xffffffff) throw new Error("That zip is too big or uses a format Greenroom cannot open. Upload a single .html or a PDF.");
      if (method !== 0 && method !== 8) throw new Error("That zip uses a compression Greenroom cannot open.");
      total += usize;
      if (total > U.MAX_BYTES) throw new Error("That zip unpacks to more than 1 GB.");
      if (/^__MACOSX\//.test(name) || /(^|\/)\.DS_Store$/.test(name)) continue;
      out.push({ name, method, csize, size: usize, offset, dir });
    }
    return out;
  };

  // The folder every file shares ("deck/"), or "" when they do not all sit in one folder.
  U.commonRoot = function (names) {
    if (!names.length) return "";
    const first = names[0].split("/");
    if (first.length < 2) return "";
    const head = first[0] + "/";
    return names.every((n) => n.indexOf(head) === 0 && n.length > head.length) ? head : "";
  };

  // The page that starts the deck: index.html at the top, else the shallowest .html (then the shortest name).
  U.entryPage = function (names) {
    const html = names.filter((n) => /\.html?$/i.test(n));
    if (!html.length) return null;
    const top = html.filter((n) => n.toLowerCase() === "index.html");
    if (top.length) return top[0];
    html.sort((a, b) => a.split("/").length - b.split("/").length || a.length - b.length);
    return html[0];
  };

  // One entry's bytes (a Uint8Array).
  U.read = async function (buf, e) {
    const dv = new DataView(buf.buffer, buf.byteOffset, buf.byteLength);
    if (e.offset + 30 > buf.length || dv.getUint32(e.offset, true) !== 0x04034b50) throw new Error("That zip is damaged.");
    const start = e.offset + 30 + dv.getUint16(e.offset + 26, true) + dv.getUint16(e.offset + 28, true);
    const data = buf.subarray(start, start + e.csize);
    if (data.length !== e.csize) throw new Error("That zip is damaged.");
    if (e.method === 0) return new Uint8Array(data);
    const out = await new Response(new Blob([data]).stream().pipeThrough(new DecompressionStream("deflate-raw"))).arrayBuffer();
    if (out.byteLength !== e.size) throw new Error("That zip is damaged.");
    return new Uint8Array(out);
  };

  // Root-relative references ("/css/a.css") would leave the deck's folder; move them under `prefix` ("/present/deck/<id>/").
  const ATTRS = "href|src|action|poster|data|background";
  const mv = (v, prefix) => (v.charAt(0) === "/" && v.charAt(1) !== "/" && v.indexOf(prefix) !== 0 ? prefix + v.slice(1) : v);
  U.rewriteCss = function (text, prefix) {
    return String(text)
      .replace(/url\(\s*(["']?)([^"')\s][^"')]*)\1\s*\)/gi, (m, q, v) => { const r = mv(v, prefix); return r === v ? m : "url(" + q + r + q + ")"; })
      .replace(/@import\s+(["'])([^"']+)\1/gi, (m, q, v) => { const r = mv(v, prefix); return r === v ? m : "@import " + q + r + q; });
  };
  U.rewriteHtml = function (text, prefix) {
    let out = String(text).replace(new RegExp("(\\s(?:" + ATTRS + ")\\s*=\\s*)([\"'])([^\"']*)\\2", "gi"), (m, pre, q, v) => { const r = mv(v, prefix); return r === v ? m : pre + q + r + q; });
    out = out.replace(new RegExp("(\\s(?:" + ATTRS + ")\\s*=\\s*)(/[^\\s\"'>]*)", "gi"), (m, pre, v) => { const r = mv(v, prefix); return r === v ? m : pre + r; });
    return U.rewriteCss(out, prefix);
  };

  if (typeof module !== "undefined" && module.exports) module.exports = U;
  else root.GreenroomUnzip = U;
})(typeof window !== "undefined" ? window : globalThis);
