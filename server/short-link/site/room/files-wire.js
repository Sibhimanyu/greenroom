// The `files` channel, both ways, one file at a time each way: a header, the file's bytes in small pieces in order,
// the end, then the other side's yes or no. A sender waits while the channel is full. Everything is held in memory
// only; nothing here is ever written down.
"use strict";
(function (root) {
  // `on`: coming(header), got(header, parts, received), arrived(header, parts), lost(id, why);
  // progress(id, part), sent(id), failed(id, why). `parts` is the pieces as they came.
  const make = ({ channel, rules: F, on, wait, slice }) => {
    const queue = [];
    let out = null, inbound = null;
    const pause = wait || (() => new Promise((resolve) => {
      let done = false;
      const go = () => { if (!done) { done = true; resolve(); } };
      channel.addEventListener("bufferedamountlow", go, { once: true });
      setTimeout(go, 200);
    }));
    const cut = slice || ((body, from, to) => body.slice(from, to).arrayBuffer());
    const open = () => channel.readyState === "open";
    const say = (m) => { if (!open()) return false; try { channel.send(JSON.stringify(m)); return true; } catch (_) { return false; } };

    function fail(job, why) {
      if (out !== job) return;
      out = null;
      clearTimeout(job.late);
      on.failed(job.file.id, why);
      next();
    }
    async function next() {
      if (out || !queue.length) return;
      const job = (out = queue.shift()), file = job.file;
      if (!say(F.frame(file, job.chat))) return fail(job, "");
      try {
        for (let from = 0; from < file.bytes; from += F.CHUNK) {
          while (channel.bufferedAmount > F.HIGH) { await pause(); if (out !== job || !open()) break; }
          if (out !== job) return;
          if (!open()) return fail(job, "");
          const piece = await cut(file.body, from, Math.min(from + F.CHUNK, file.bytes));
          if (out !== job) return;
          channel.send(piece);
          on.progress(file.id, Math.min(from + F.CHUNK, file.bytes) / file.bytes);
        }
      } catch (_) { return fail(job, ""); }
      // No word back: it did not go. Set first, as the answer may come at once.
      job.late = setTimeout(() => fail(job, ""), 60000);
      if (!say({ type: "file-end", id: file.id })) fail(job, "");
    }

    function drop(why) {
      if (!inbound) return;
      const gone = inbound;
      inbound = null;
      on.lost(gone.header.id, why);
    }
    function words(m) {
      if (m.type === "file") {
        drop("");
        const header = F.header(m);
        if (!header) return void say({ type: "file-no", id: String(m.id || ""), why: "refused" });
        inbound = { header, parts: [], received: 0 };
        on.coming(header);
      } else if (m.type === "file-end") {
        if (!inbound || inbound.header.id !== m.id) return;
        const done = inbound;
        inbound = null;
        if (done.received !== done.header.bytes) { say({ type: "file-no", id: m.id, why: "short" }); return on.lost(m.id, ""); }
        on.arrived(done.header, done.parts);
        say({ type: "file-ok", id: m.id });
      } else if (m.type === "file-stop") {
        if (inbound && inbound.header.id === m.id) drop("stopped");
      } else if (out && out.file.id === m.id && m.type === "file-ok") {
        const job = out;
        out = null;
        clearTimeout(job.late);
        on.sent(job.file.id);
        next();
      } else if (out && out.file.id === m.id && m.type === "file-no") {
        fail(out, String(m.why || "").slice(0, 120));
      }
    }

    return {
      // `file`: { id, name, mime, bytes, body, width?, height?, seconds? }
      send(file, chat) { queue.push({ file, chat }); next(); },
      stop(id) {
        const waiting = queue.findIndex((j) => j.file.id === id);
        if (waiting >= 0) return void queue.splice(waiting, 1);
        if (!out || out.file.id !== id) return;
        clearTimeout(out.late);
        out = null;
        say({ type: "file-stop", id });
        next();
      },
      hear(data) {
        if (typeof data === "string") {
          let m;
          try { m = JSON.parse(data); } catch (_) { return; }
          if (m && typeof m === "object") words(m);
          return;
        }
        if (!inbound) return;
        inbound.received += data.byteLength;
        if (inbound.received > inbound.header.bytes) {
          say({ type: "file-no", id: inbound.header.id, why: "long" });
          return drop("");
        }
        inbound.parts.push(data);
        on.got(inbound.header, inbound.received);
      },
      // The channel is gone: what was on its way, either way, did not arrive.
      closed() {
        const waiting = queue.splice(0);
        if (out) { const job = out; out = null; clearTimeout(job.late); on.failed(job.file.id, ""); }
        for (const job of waiting) on.failed(job.file.id, "");
        drop("");
      },
    };
  };
  if (typeof module !== "undefined" && module.exports) module.exports = { make };
  else root.RoomFileWire = { make };
})(this);
