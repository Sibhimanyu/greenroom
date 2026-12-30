// Pictures and videos in the chat with the team: what is about to be sent, the lines that hold a file, and the large view.
// hostchat.js owns the lines and says when words may be on the page: everything here is words, and goes when they go.
// A file is a Blob in this open page's memory and nowhere else.
"use strict";
(function (root) {
  const el = (doc, tag, cls, text) => { const e = doc.createElement(tag); if (cls) e.className = cls; if (text != null) e.textContent = text; return e; };
  const press = (doc, cls, text, name, fn) => { const b = el(doc, "button", cls, text); b.type = "button"; if (name) b.setAttribute("aria-label", name); b.addEventListener("click", fn); return b; };
  const length = (s) => (s > 0 ? Math.floor(s / 60) + ":" + String(Math.floor(s % 60)).padStart(2, "0") : "");

  // opts: { lines() , setLines(list), add(line) , draw(), seen(line) (a line arrived), shows(), newId(), soundShared(), changed(),
  //         choosing(input) (the computer\'s file window is about to open) }
  function create(doc, opts) {
    const F = root.GreenroomHostChatFiles, URLs = root.URL;
    let can = false, tray = [], problem = "", ui = null, view = null, nodes = new Map();

    const revoke = (file) => { if (file && file.url) { URLs.revokeObjectURL(file.url); file.url = ""; } };
    const patch = (id, p) => {
      opts.setLines(opts.lines().map((l) => {
        if (l.id !== id || !l.file) return l;
        if (p.state && l.mine && l.state === "sent") return l;
        return Object.assign({}, l, p.state ? { state: p.state } : null, { file: p.progress === undefined ? l.file : Object.assign(l.file, { progress: p.progress }) });
      }));
      opts.draw();
    };
    // At most HELD_MAX in memory: the oldest go first.
    function trim() {
      const lines = opts.lines();
      let held = 0;
      for (let i = lines.length - 1; i >= 0; i--) {
        const f = lines[i].file;
        if (!f || !f.blob) continue;
        held += f.blob.size;
        if (held > F.HELD_MAX && lines[i].state !== "sending") { revoke(f); f.blob = null; f.gone = true; if (lines[i].state === "failed") lines[i].state = "got"; }
      }
    }
    const pipe = F.pipe({
      state: patch,
      arriving(head) {
        const c = head.chat;
        const line = opts.add({ id: c.id, mine: false, text: c.text.trim(), at: c.at || Date.now(), from: c.from, quote: c.quote, state: "coming",
          file: { name: head.name, kind: head.claim, bytes: head.bytes, w: head.w, h: head.h, s: head.s, progress: 0 } });
        if (line) opts.seen(line);
        opts.draw();
      },
      arrived(head, blob, what) {
        opts.setLines(opts.lines().map((l) => (l.id !== head.chat.id || l.mine ? l : Object.assign({}, l, { state: "got", file: { name: head.name, kind: what.kind, bytes: blob.size, w: head.w, h: head.h, s: head.s, blob, url: URLs.createObjectURL(blob) } }))));
        trim(); opts.draw();
      },
      dropped(id) { opts.setLines(opts.lines().filter((l) => !(l.id === id && !l.mine && l.state === "coming"))); opts.draw(); },
    });

    // ---------- before it is sent
    const bitmapOf = (blob) => root.createImageBitmap(blob, { imageOrientation: "from-image" });
    // A picture is drawn again, which leaves its place and everything else it carried behind. GIF carries none and keeps moving.
    async function picture(file, type) {
      const pic = await bitmapOf(file), w = pic.width, h = pic.height;
      if (type === "image/gif") { pic.close(); return { blob: new root.Blob([file], { type }), type, w, h }; }
      const out = type === "image/heic" ? "image/jpeg" : type, c = el(doc, "canvas");
      c.width = w; c.height = h; c.getContext("2d").drawImage(pic, 0, 0); pic.close();
      const blob = await new Promise((ok) => c.toBlob(ok, out, 0.92));
      if (!blob) throw new Error("not drawn");
      return { blob, type: blob.type || out, w, h };
    }
    const facts = (url) => new Promise((ok) => {
      const v = el(doc, "video");
      const done = () => { clearTimeout(t); ok({ w: v.videoWidth || 0, h: v.videoHeight || 0, s: Number.isFinite(v.duration) ? v.duration : 0 }); v.removeAttribute("src"); };
      const t = setTimeout(done, 4000);
      v.preload = "metadata"; v.onloadedmetadata = done; v.onerror = done; v.src = url;
    });
    async function prepare(item, file) {
      let why = "";
      try {
        const seen = F.sniff(new Uint8Array(await file.slice(0, 32).arrayBuffer()));
        why = seen ? F.refusal(seen.kind, file.size) : F.refusal("file", file.size);
        if (!why) {
          item.kind = seen.kind;
          let out;
          if (seen.kind === "picture") {
            try { out = await picture(file, seen.type); }
            catch (_) { why = seen.type === "image/heic" ? "This computer cannot send that kind of picture. Save it as JPEG first." : "That picture could not be read."; }
          } else {
            out = { blob: new root.Blob([file], { type: seen.type }), type: seen.type };
          }
          // where a video was taken is blanked in its header (shared/video-place.js); nothing is encoded again
          if (out && (seen.type === "video/mp4" || seen.type === "video/quicktime") && root.GreenroomVideoPlace) {
            const bytes = new Uint8Array(await file.arrayBuffer());
            if (root.GreenroomVideoPlace.blank(bytes)) out.blob = new root.Blob([bytes], { type: seen.type });
          }
          if (out) why = F.refusal(seen.kind, out.blob.size);
          if (out && !why) {
            item.url = URLs.createObjectURL(out.blob);
            const size = seen.kind === "video" ? await facts(item.url) : out;
            let name = F.cleanName(file.name);
            if (out.type === "image/jpeg" && !/\.jpe?g$/i.test(name)) name = name.replace(/\.[^.]*$/, "") + ".jpg";
            Object.assign(item, { blob: out.blob, type: out.type, name, bytes: out.blob.size, w: size.w, h: size.h, s: size.s || 0, ready: true });
          }
        }
      } catch (_) { why = "That file could not be read."; }
      if (!tray.includes(item)) return revoke(item);   // taken out meanwhile
      if (why) { tray = tray.filter((x) => x !== item); revoke(item); problem = why; }
      opts.draw();
    }
    function add(files) {
      if (!can || !opts.shows()) return false;
      const list = Array.from(files || []);
      if (!list.length) return false;
      problem = list.length + tray.length > F.AT_ONCE ? "Up to " + F.AT_ONCE + " at once." : "";
      list.slice(0, Math.max(0, F.AT_ONCE - tray.length)).forEach((file) => { const item = { key: opts.newId(), ready: false }; tray.push(item); prepare(item, file); });
      opts.draw();
      return true;
    }
    // The tray with these words: true when it was taken. false: nothing to send here (words alone go the usual way).
    function send(text) {
      if (!tray.length) return false;
      if (!can || !opts.shows() || tray.some((x) => !x.ready)) return "wait";
      tray.forEach((item, i) => {
        const at = Date.now() + i;
        const file = { id: opts.newId(), name: item.name, kind: item.kind, type: item.type, bytes: item.bytes, w: item.w, h: item.h, s: item.s, blob: item.blob, url: item.url, progress: 0 };
        const line = opts.add({ id: opts.newId(), mine: true, text: i ? "" : text, at, state: "sending", file });
        if (line) pipe.send(line, file);
      });
      tray = []; problem = "";
      trim(); opts.draw();
      return true;
    }

    // ---------- the lines
    function quiet(media) { try { media.pause(); media.removeAttribute("src"); media.load(); } catch (_) {} }
    function closeView() {
      if (!view) return;
      const v = view; view = null;
      v.box.remove(); doc.removeEventListener("keydown", v.key, true);
      opts.changed();
    }
    function large(line) {
      closeView();
      const box = el(doc, "div", "hc-view"), pic = el(doc, "img", "hc-viewpic");
      box.setAttribute("role", "dialog"); box.setAttribute("aria-label", line.file.name);
      pic.src = line.file.url; pic.alt = line.file.name; pic.draggable = false;
      const shut = press(doc, "hc-viewx", "\u00d7", "Close picture", closeView);
      const key = (e) => { if (e.key === "Escape") { e.preventDefault(); e.stopPropagation(); closeView(); } };
      box.append(pic, shut);
      if (!line.mine) box.append(press(doc, "hc-viewsave", "Save", "", () => save(line.file)));
      box.addEventListener("click", (e) => { if (e.target === box) closeView(); });
      box.addEventListener("contextmenu", (e) => e.preventDefault());
      doc.addEventListener("keydown", key, true);
      doc.body.appendChild(box); view = { box, key, id: line.id };
      opts.changed();
      shut.focus();
    }
    function save(file) {
      const a = el(doc, "a"); a.href = file.url; a.download = file.name;
      doc.body.appendChild(a); a.click(); a.remove();
    }
    function player(line) {
      const f = line.file, wrap = el(doc, "div", "hc-video"), v = el(doc, "video", "hc-media");
      v.preload = "metadata"; v.playsInline = true; v.disablePictureInPicture = true; v.disableRemotePlayback = true;
      v.src = f.url + "#t=0.001";   // its first picture is the poster
      if (f.w && f.h) v.style.aspectRatio = f.w + " / " + f.h;
      const play = press(doc, "hc-play", "\u25b6", "Play video", () => toggle()), time = el(doc, "span", "hc-time", length(f.s));
      // no controls of the browser's: they offer full screen and a window of its own, both outside the card
      const toggle = () => { if (v.paused) { v.muted = !!opts.soundShared(); const p = v.play(); if (p && p.catch) p.catch(() => {}); } else v.pause(); };
      const mark = () => { wrap.dataset.playing = v.paused ? "" : "1"; play.textContent = v.paused ? "\u25b6" : "\u275a\u275a"; play.setAttribute("aria-label", v.paused ? "Play video" : "Pause video"); };
      v.addEventListener("click", toggle); v.addEventListener("play", mark); v.addEventListener("pause", mark);
      v.addEventListener("timeupdate", () => { time.textContent = length(v.paused ? f.s : v.currentTime || 0.1); });
      v.addEventListener("loadedmetadata", () => { if (!f.s && Number.isFinite(v.duration)) { f.s = v.duration; time.textContent = length(f.s); } });
      const off = el(doc, "span", "hc-muted", "Sound is off while your computer sound is shared.");
      off.hidden = !opts.soundShared();
      wrap.append(v, play, time, off);
      return { wrap, sync() { const s = !!opts.soundShared(); off.hidden = !s; if (s) v.muted = true; }, stop() { quiet(v); } };
    }
    // The body of one line that holds a file: the same element while nothing about it changes, so a playing video plays on.
    function body(line) {
      const f = line.file, key = [f.gone ? "gone" : f.url ? f.kind : "coming", line.state, f.progress || 0].join("|");
      let had = nodes.get(line.id);
      // only the progress moved: the same element, so a playing video plays on
      if (had && had.key !== key && !(f.url && had.url === f.url && had.state === line.state)) { had.stop(); had = null; }
      if (had) { if (had.bar) had.bar.value = f.progress || 0; had.sync(); return had.node; }
      const node = el(doc, "div", "hc-file"), made = { node, key, url: f.url, state: line.state, sync() {}, stop() {} };
      if (f.gone) node.append(el(doc, "p", "hc-gone", F.goneWords(f.kind)));
      else if (!f.url) node.append(el(doc, "p", "hc-gone", (f.kind === "picture" ? "Picture" : f.kind === "video" ? "Video" : "File") + " on its way"));
      else if (f.kind === "picture") {
        const b = press(doc, "hc-pic", null, F.said(line.mine ? "You" : line.who, "picture") + ". Open", () => large(line)), img = el(doc, "img", "hc-media");
        img.src = f.url; img.alt = F.said(line.mine ? "You" : line.who, "picture"); img.draggable = false;
        if (f.w && f.h) { img.width = f.w; img.height = f.h; }
        b.append(img); node.append(b);
      } else if (f.kind === "video") { const p = player(line); node.append(p.wrap); made.sync = p.sync; made.stop = p.stop; }
      else node.append(el(doc, "p", "hc-card", f.name));
      if (line.state === "sending" || line.state === "coming") {
        const bar = el(doc, "progress", "hc-progress"); bar.max = 1; bar.value = f.progress || 0; bar.setAttribute("aria-label", line.state === "sending" ? "Sending" : "Arriving");
        node.append(bar); made.bar = bar;
        if (line.state === "sending") node.append(press(doc, "hc-cancel", "Cancel", "Cancel sending", () => { pipe.cancel(line.id); revoke(f); opts.setLines(opts.lines().filter((l) => l.id !== line.id)); opts.draw(); }));
      }
      if (!line.mine && f.url) node.append(press(doc, "hc-save", "Save", "", () => save(f)));
      node.addEventListener("contextmenu", (e) => e.preventDefault());
      nodes.set(line.id, made);
      return node;
    }

    // ---------- in the panel
    // parts: { form, field, box } (the panel's own). Adds the paperclip and what waits to be sent.
    function panel(parts) {
      const clip = press(doc, "hc-clip", null, "Send a picture or video", () => { opts.choosing(input); input.click(); });
      clip.innerHTML = '<svg width="18" height="18" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M21 11.5 12.5 20a5.5 5.5 0 0 1-7.8-7.8l8.8-8.8a3.7 3.7 0 0 1 5.2 5.2l-8.8 8.8a1.8 1.8 0 0 1-2.6-2.6l8.1-8.1"/></svg>';
      const input = el(doc, "input"); input.type = "file"; input.multiple = true; input.accept = F.ACCEPT; input.hidden = true;
      input.addEventListener("change", () => { add(input.files); input.value = ""; });
      const wait = el(doc, "div", "hc-tray"), said = el(doc, "p", "hc-problem"); said.setAttribute("role", "alert");
      parts.form.insertBefore(wait, parts.form.firstChild); parts.form.insertBefore(said, wait); parts.form.insertBefore(clip, parts.field); parts.form.appendChild(input);
      parts.field.addEventListener("paste", (e) => { const files = e.clipboardData && e.clipboardData.files; if (files && files.length && add(files)) e.preventDefault(); });
      // a file dropped anywhere on the panel is never opened by the browser
      const dragged = (e) => !!e.dataTransfer && Array.from(e.dataTransfer.types || []).includes("Files");
      parts.box.addEventListener("dragover", (e) => { if (dragged(e)) { e.preventDefault(); e.dataTransfer.dropEffect = can && opts.shows() ? "copy" : "none"; } });
      parts.box.addEventListener("drop", (e) => { if (dragged(e)) { e.preventDefault(); add(e.dataTransfer.files); } });
      let drawn = null;
      ui = { draw() {
        clip.hidden = !can;
        said.hidden = !problem; if (said.textContent !== problem) said.textContent = problem;
        wait.hidden = !tray.length;
        const key = tray.map((x) => x.key + (x.ready ? 1 : 0)).join();
        if (key === drawn) return;
        drawn = key; wait.textContent = "";
        tray.forEach((x) => {
          const t = el(doc, "div", "hc-thumb");
          if (!x.ready) t.append(el(doc, "span", "hc-wait1", "\u2026"));
          else if (x.kind === "picture") { const i = el(doc, "img"); i.src = x.url; i.alt = x.name; i.draggable = false; t.append(i); }
          else t.append(el(doc, "span", "hc-kind", ("\u25b6 " + length(x.s)).trim()));
          t.append(press(doc, "hc-drop", "\u00d7", "Do not send " + (x.name || "this file"), () => { tray = tray.filter((y) => y !== x); revoke(x); problem = ""; opts.draw(); }));
          wait.appendChild(t);
        });
      } };
      return ui;
    }
    // words are off the page: so is every picture and video, and nothing plays on
    function hide() {
      closeView();
      nodes.forEach((n) => n.stop()); nodes = new Map();
    }
    return {
      pipe, add, send, body, panel, hide,
      get can() { return can; },
      set(on) { can = on; if (!on) { tray.forEach(revoke); tray = []; problem = ""; } },
      // the panel is gone
      closed() { hide(); ui = null; },
      // lines that left the list give their memory back
      prune(before) { const keep = new Set(opts.lines().map((l) => l.id)); before.forEach((l) => { if (l.file && !keep.has(l.id)) revoke(l.file); }); },
      // the chat is over: nothing stays
      end() { pipe.use(null); hide(); opts.lines().forEach((l) => revoke(l.file)); tray.forEach(revoke); tray = []; problem = ""; can = false; },
      tray: () => tray.slice(),
    };
  }

  root.GreenroomHostChatMedia = { create };
})(window);
