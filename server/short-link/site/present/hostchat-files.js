// Pictures and videos in the chat with the team (plans/rooms/briefs/day-28-chat-media.md): the rules and the pieces on the
// `files` data channel. No page here. Everything passes through memory only: nothing is written anywhere.
"use strict";
(function (root) {
  const F = {};
  const MB = 1024 * 1024;
  F.PICTURE_MAX = 20 * MB; F.VIDEO_MAX = 50 * MB;
  F.AT_ONCE = 10; F.PIECE = 16 * 1024; F.HELD_MAX = 200 * MB;
  F.HIGH = 256 * 1024; F.LOW = 64 * 1024; F.OK_MS = 30000; F.MAX_TEXT = 2000;
  F.ACCEPT = "image/jpeg,image/png,image/gif,image/webp,image/heic,image/heif,video/mp4,video/quicktime,video/webm";

  // By its first bytes, never its name. SVG, HTML and anything else: null.
  F.sniff = function (b) {
    const at = (i, s) => { if (b.length < i + s.length) return false; for (let k = 0; k < s.length; k++) if (b[i + k] !== s.charCodeAt(k)) return false; return true; };
    const picture = (type) => ({ kind: "picture", type }), video = (type) => ({ kind: "video", type });
    if (at(0, "\xFF\xD8\xFF")) return picture("image/jpeg");
    if (at(0, "\x89PNG\r\n\x1A\n")) return picture("image/png");
    if (at(0, "GIF87a") || at(0, "GIF89a")) return picture("image/gif");
    if (at(0, "RIFF") && at(8, "WEBP")) return picture("image/webp");
    if (at(0, "\x1A\x45\xDF\xA3")) return video("video/webm");
    if (at(4, "ftyp")) {
      if (["heic", "heix", "hevc", "heim", "heis", "mif1", "msf1", "heif"].some((x) => at(8, x))) return picture("image/heic");
      if (at(8, "qt  ")) return video("video/quicktime");
      if (["isom", "iso2", "iso4", "iso5", "iso6", "mp41", "mp42", "avc1", "dash", "M4V ", "MSNV", "3gp4", "3gp5"].some((x) => at(8, x))) return video("video/mp4");
      return null;
    }
    if (at(4, "moov") || at(4, "mdat") || at(4, "wide")) return video("video/quicktime");
    return null;
  };
  F.limit = (kind) => (kind === "picture" ? F.PICTURE_MAX : F.VIDEO_MAX);
  // Why this cannot be sent, or "".
  F.refusal = function (kind, bytes) {
    if (kind !== "picture" && kind !== "video") return "Only pictures and videos can be sent from here.";
    if (!(bytes > 0)) return "That file is empty.";
    if (bytes > F.limit(kind)) return (kind === "picture" ? "Too large. A picture can be up to " : "Too large. A video can be up to ") + F.limit(kind) / MB + " MB.";
    return "";
  };
  F.cleanName = function (n) {
    const s = String(typeof n === "string" ? n : "").split(/[\/\\]/).pop().replace(/[\u0000-\u001f\u007f\u202a-\u202e\u2066-\u2069]/g, "").trim();
    return (s === "." || s === ".." ? "" : s).slice(-120) || "file";
  };
  F.said = (name, kind) => (name || "Team") + " sent " + (kind === "picture" ? "a picture" : kind === "video" ? "a video" : "a file");
  F.goneWords = (kind) => (kind === "picture" ? "Picture" : kind === "video" ? "Video" : "File") + " no longer here";

  const goodId = (id) => typeof id === "string" && id.length > 0 && id.length <= 80;
  const whole = (n) => (Number.isFinite(n) && n > 0 ? Math.round(n) : 0);
  // line: { id, text, at }, file: { id, name, type, bytes, w, h, s }
  F.header = (line, f) => ({ type: "file", id: f.id, name: f.name, mime: f.type, bytes: f.bytes, w: f.w || 0, h: f.h || 0, s: f.s || 0, chat: { id: line.id, text: line.text || "", at: line.at } });
  // What a file answers, when it was sent as a reply.
  const quoted = (r) => (r && typeof r.name === "string" && typeof r.text === "string" && r.text ? { name: r.name.slice(0, 40), text: r.text.slice(0, 120) } : null);
  // A `file` frame from the Mac, checked. null: not believed.
  F.readHeader = function (m) {
    const c = m && m.chat;
    if (!m || !goodId(m.id) || !c || !goodId(c.id) || !Number.isInteger(m.bytes) || m.bytes <= 0 || m.bytes > F.VIDEO_MAX) return null;
    const text = typeof c.text === "string" && c.text.length <= F.MAX_TEXT ? c.text : "";
    return { id: m.id, name: F.cleanName(m.name), bytes: m.bytes, w: whole(m.w), h: whole(m.h), s: Number.isFinite(m.s) && m.s > 0 ? m.s : 0,
      claim: typeof m.mime === "string" && /^image\//.test(m.mime) ? "picture" : typeof m.mime === "string" && /^video\//.test(m.mime) ? "video" : "file",
      chat: { id: c.id, text, at: Number(c.at) || 0, from: c.from, quote: quoted(c.reply) } };
  };

  // One file at a time each way, in pieces of PIECE, never more than HIGH waiting on the channel.
  // opts: { send state(lineId, patch), arriving(header), arrived(header, blob, {kind, type}), dropped(lineId) }
  F.pipe = function (opts) {
    let channel = null, out = null, queue = [], into = null;
    const open = () => !!channel && channel.readyState === "open";
    const say = (o) => { try { if (open()) channel.send(JSON.stringify(o)); } catch (_) {} };
    const drain = (lost) => new Promise((done) => {
      const ch = channel;
      let t = 0;
      const go = () => { clearInterval(t); if (ch.removeEventListener) ch.removeEventListener("bufferedamountlow", go); done(); };
      ch.bufferedAmountLowThreshold = F.LOW;
      if (ch.addEventListener) ch.addEventListener("bufferedamountlow", go);
      t = setInterval(() => { if (lost() || ch.bufferedAmount <= F.LOW) go(); }, 50);
    });
    function finish(job, patch) {
      if (out !== job) return;
      clearTimeout(job.wait); out = null;
      opts.state(job.line, patch);
      next();
    }
    async function run(job) {
      const f = job.file, ch = channel;
      const lost = () => out !== job || channel !== ch || !open();
      try {
        ch.send(JSON.stringify(F.header(job.head, f)));
        let shown = 0;
        for (let at = 0; at < f.bytes; at += F.PIECE) {
          if (ch.bufferedAmount > F.HIGH) await drain(lost);
          const piece = await f.blob.slice(at, at + F.PIECE).arrayBuffer();   // yields: the picture and the card go on
          if (lost()) break;
          ch.send(piece);
          const done = Math.floor(Math.min(1, (at + piece.byteLength) / f.bytes) * 20) / 20;
          if (done !== shown) { shown = done; opts.state(job.line, { progress: done }); }
        }
        if (out !== job) return;
        if (lost()) return finish(job, { state: "failed" });
        ch.send(JSON.stringify({ type: "file-end", id: f.id }));
        job.wait = setTimeout(() => finish(job, { state: "failed" }), F.OK_MS);
      } catch (_) { finish(job, { state: "failed" }); }
    }
    function next() {
      if (out || !queue.length) return;
      const job = queue.shift();
      if (!open()) { opts.state(job.line, { state: "failed" }); return next(); }
      out = job; run(job);
    }
    const abandon = () => { const was = into; into = null; if (was) opts.dropped(was.head.chat.id); };
    return {
      // the channel of this link (null: the link is gone). Whatever was on the way is not sent.
      use(ch) {
        if (ch === channel) return;
        const jobs = (out ? [out] : []).concat(queue);
        if (out) clearTimeout(out.wait);
        out = null; queue = []; channel = ch;
        jobs.forEach((j) => opts.state(j.line, { state: "failed" }));
        abandon();
      },
      open,
      send(head, file) { queue.push({ line: head.id, head, file }); next(); },
      cancel(lineId) {
        queue = queue.filter((j) => j.line !== lineId);
        if (out && out.line === lineId) { const j = out; clearTimeout(j.wait); out = null; say({ type: "file-stop", id: j.file.id }); next(); }
      },
      // a message of the channel: text frames are JSON, the rest are bytes of the one file coming in
      heard(data) {
        if (typeof data !== "string") {
          if (!into) return;
          into.got += data.byteLength;
          if (into.got > into.head.bytes) { say({ type: "file-no", id: into.head.id, why: "size" }); return abandon(); }
          into.parts.push(data);
          const done = Math.floor((into.got / into.head.bytes) * 20) / 20;
          if (done !== into.shown) { into.shown = done; opts.state(into.head.chat.id, { progress: done }); }
          return;
        }
        let m; try { m = JSON.parse(data); } catch (_) { return; }
        if (!m) return;
        if (m.type === "file") {
          const head = F.readHeader(m);
          if (!head) { if (goodId(m.id)) say({ type: "file-no", id: m.id, why: "not taken" }); return; }
          abandon();
          into = { head, parts: [], got: 0, shown: 0 };
          opts.arriving(head);
        } else if (m.type === "file-end") {
          if (!into || into.head.id !== m.id) return;
          const { head, parts, got } = into;
          if (got !== head.bytes) { say({ type: "file-no", id: head.id, why: "incomplete" }); return abandon(); }
          into = null;
          const seen = F.sniff(new Uint8Array(parts[0].slice(0, 32)));
          // only what the bytes say is drawn; anything else is a file to save
          const what = seen && !F.refusal(seen.kind, head.bytes) && seen.type !== "image/heic" ? seen : { kind: "file", type: "application/octet-stream" };
          say({ type: "file-ok", id: head.id });
          opts.arrived(head, new root.Blob(parts, { type: what.type }), what);
        } else if (m.type === "file-stop") {
          if (into && into.head.id === m.id) abandon();
          else if (out && out.file.id === m.id) finish(out, { state: "failed" });
        } else if (m.type === "file-ok") {
          if (out && out.file.id === m.id) finish(out, { state: "sent", progress: 1 });
        } else if (m.type === "file-no") {
          if (out && out.file.id === m.id) finish(out, { state: "failed" });
        }
      },
    };
  };

  root.GreenroomHostChatFiles = F;
  if (typeof module !== "undefined" && module.exports) module.exports = F;
})(typeof window !== "undefined" ? window : globalThis);
