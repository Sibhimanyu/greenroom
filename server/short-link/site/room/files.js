// Pictures and videos in the chat: the paperclip, drop and paste, what waits to be sent, the lines that draw them and
// the large view. A file is only ever a Blob in this page's memory: nothing goes into browser storage or a cache, and
// every address made for one is let go when the chat ends. Save is the one thing that keeps a file.
"use strict";
(function (root) {
  // `chat` draws the line, `link` has the channel, `first()` is the host's first name or "".
  root.RoomFiles = { make({ document, window, rules: R, files: F, wire: Wire, chat, link, first }) {
    const $ = (id) => document.getElementById(id);
    let wire = null, channel = null, offered = false, preparing = 0, visit = 0;
    let tray = [];                        // chosen, not yet sent
    const items = new Map();              // by id: every file with a line
    const made = new Set();               // every blob address still held
    const times = [];
    let count = 0, viewing = null;

    const element = (tag, className, text) => {
      const e = document.createElement(tag);
      if (className) e.className = className;
      if (text !== undefined) e.textContent = text;
      return e;
    };
    const button = (className, text, press) => {
      const b = element("button", className, text);
      b.type = "button";
      b.addEventListener("click", press);
      return b;
    };
    const icon = (d) => {
      const ns = "http://www.w3.org/2000/svg";
      const svg = document.createElementNS(ns, "svg"), path = document.createElementNS(ns, "path");
      svg.setAttribute("viewBox", "0 0 24 24"); svg.setAttribute("aria-hidden", "true");
      path.setAttribute("d", d);
      svg.append(path);
      return svg;
    };
    const CROSS = "M6 6l12 12M18 6L6 18";
    const address = (blob) => { const url = window.URL.createObjectURL(blob); made.add(url); return url; };
    const release = (url) => { if (url && made.delete(url)) window.URL.revokeObjectURL(url); };
    function trouble(words) {
      $("sayTrouble").textContent = words;
      $("sayTrouble").hidden = !words;
    }

    // ---- the offer: only where a file can go now ----

    const can = () => offered && !!channel && channel.readyState === "open";
    function refresh() { $("attach").hidden = !can(); }
    // The Mac says whether it takes files. One that never does is never sent a channel it would not understand.
    function offer(yes) {
      offered = !!yes;
      if (offered && !channel) {
        const opened = link.files();
        if (opened) use(opened);
      }
      refresh();
    }
    function use(opened) {
      channel = opened;
      channel.binaryType = "arraybuffer";
      channel.bufferedAmountLowThreshold = F.HIGH / 4;
      const mine = (wire = Wire.make({ channel, rules: F, on: { coming, got, arrived, lost, progress, sent, failed } }));
      channel.onopen = refresh;
      channel.onmessage = (e) => mine.hear(e.data);
      channel.onclose = () => { mine.closed(); if (channel === opened) { channel = null; wire = null; } refresh(); };
    }

    // ---- choosing: the paperclip, a drop, a paste ----

    async function add(list) {
      if (!can()) return;
      const mine = visit;
      trouble("");
      for (const file of Array.from(list || [])) {
        if (tray.length + preparing >= F.AT_ONCE) { trouble(F.TOO_MANY); break; }
        preparing += 1;
        let ready = null, why = "";
        try { ready = await prepare(file); } catch (e) { why = (e && e.said) || F.OTHER; }
        if (mine !== visit) return;
        preparing -= 1;
        if (!ready) { trouble(why); continue; }
        ready.url = address(ready.body);
        tray.push(ready);
        drawTray();
      }
    }
    const no = (said) => { throw { said }; };
    // What will be sent. A picture is drawn again from its pixels, which leaves its place and everything else behind.
    async function prepare(file) {
      const sniffed = F.sniff(new Uint8Array(await file.slice(0, 64).arrayBuffer()));
      if (!sniffed) no(F.OTHER);
      const { kind, type } = sniffed;
      const early = F.refusal(kind, file.size);
      if (early) no(early);
      let body = file.slice(0, file.size, type), mime = type, shape = {};
      if (kind === "picture" && type !== "image/gif") {
        const drawn = await redraw(body, type);
        body = drawn.body; mime = drawn.body.type; shape = drawn;
      } else if (kind === "picture") {
        const bitmap = await window.createImageBitmap(body);
        shape = { width: bitmap.width, height: bitmap.height };
        bitmap.close();
      } else {
        // Where it was taken is blanked before it leaves this page.
        const bytes = new Uint8Array(await body.arrayBuffer());
        if (window.GreenroomVideoPlace.blank(bytes)) body = new window.Blob([bytes], { type });
        shape = await measure(body);
      }
      const late = F.refusal(kind, body.size);
      if (late) no(late);
      count += 1;
      return { id: "p" + Date.now().toString(36) + "-" + count, name: F.named(file.name, mime), mime, kind,
        bytes: body.size, body, width: shape.width, height: shape.height, seconds: shape.seconds };
    }
    async function redraw(blob, type) {
      let bitmap = null;
      try { bitmap = await window.createImageBitmap(blob, { imageOrientation: "from-image" }); }
      catch (_) { no(type === "image/heic" ? F.HEIC : F.OTHER); }
      const scale = Math.min(1, Math.sqrt(F.PIXELS / (bitmap.width * bitmap.height)));
      const canvas = element("canvas");
      canvas.width = Math.max(1, Math.round(bitmap.width * scale));
      canvas.height = Math.max(1, Math.round(bitmap.height * scale));
      canvas.getContext("2d").drawImage(bitmap, 0, 0, canvas.width, canvas.height);
      bitmap.close();
      const want = type === "image/heic" ? "image/jpeg" : type;
      const body = await new Promise((resolve) => canvas.toBlob(resolve, want, 0.9));
      if (!body) no(F.OTHER);
      return { body, width: canvas.width, height: canvas.height };
    }
    // A video's shape and length, when the browser can read them.
    function measure(blob) {
      return new Promise((resolve) => {
        const v = element("video"), url = window.URL.createObjectURL(blob);
        let done = false;
        const end = () => {
          if (done) return;
          done = true;
          const out = { width: v.videoWidth, height: v.videoHeight, seconds: isFinite(v.duration) ? v.duration : 0 };
          v.removeAttribute("src");
          window.URL.revokeObjectURL(url);
          resolve(out);
        };
        v.preload = "metadata"; v.muted = true;
        v.onloadedmetadata = end; v.onerror = end;
        setTimeout(end, 3000);
        v.src = url;
      });
    }

    function drawTray() {
      $("tray").hidden = !tray.length;
      $("tray").replaceChildren(...tray.map((file) => {
        const li = element("li");
        const shown = element(file.kind === "video" ? "video" : "img");
        shown.src = file.kind === "video" ? file.url + "#t=0.1" : file.url;
        if (file.kind === "video") { shown.muted = true; shown.preload = "metadata"; }
        else shown.alt = file.name;
        const x = button("icon", "", () => {
          tray = tray.filter((f) => f !== file);
          release(file.url);
          drawTray();
          $("line").focus();
        });
        x.setAttribute("aria-label", "Remove " + file.name);
        x.append(icon(CROSS));
        li.append(shown, x);
        return li;
      }));
    }

    // ---- sending ----

    // Everything waiting goes, the words with the first. False when it cannot go now.
    function sendAll(words, alone, answering) {
      if (!can()) return false;
      const now = Date.now();
      while (times.length && now - times[0] > 60000) times.shift();
      if (times.length + tray.length > F.PER_MINUTE) { trouble(F.TOO_FAST); return false; }
      const secret = alone || !!(answering && answering.secret);
      tray.splice(0).forEach((file, i) => {
        times.push(now);
        const about = { id: file.id, text: i ? "" : words, at: now };
        if (secret) about.to = "host";
        // An answer keeps what it answers, on the first.
        if (answering && !i) about.reply = { name: answering.name, text: answering.text };
        const item = draw(file, { name: "You", text: about.text, at: now, reply: i ? null : answering, mine: true, secret, about });
        ship(item);
      });
      drawTray();
      return true;
    }
    function ship(item) {
      item.state("going", 0);
      wire.send({ id: item.file.id, name: item.file.name, mime: item.file.mime, bytes: item.file.bytes, body: item.file.body,
        width: item.file.width, height: item.file.height, seconds: item.file.seconds }, item.about);
    }
    function retry(item) {
      if (!can()) return item.state("failed", 0, "");
      item.about.at = Date.now();
      ship(item);
    }

    // ---- what the channel says ----

    function progress(id, part) { const item = items.get(id); if (item) item.state("going", part); }
    function sent(id) { const item = items.get(id); if (item) item.state("done"); }
    function failed(id, why) { const item = items.get(id); if (item) item.state("failed", 0, why); }
    function coming(header) {
      const from = header.chat.host || !header.chat.from ? "Host" : header.chat.from;
      draw({ id: "in:" + header.id, name: header.name, mime: header.mime, kind: header.kind, bytes: header.bytes,
        width: header.width, height: header.height, seconds: header.seconds },
      { name: from, text: header.chat.text, at: header.chat.at, reply: header.chat.reply, mine: false, secret: header.chat.secret })
        .state("coming", 0);
    }
    function got(header, received) { const item = items.get("in:" + header.id); if (item) item.state("coming", received / header.bytes); }
    function arrived(header, parts) {
      const item = items.get("in:" + header.id);
      if (!item) return;
      const file = item.file;
      // What it is, by its own first bytes: one that is not what it was called is a plain file.
      const real = F.sniff(new Uint8Array(parts[0].slice(0, 64)));
      file.kind = real && real.type !== "image/heic" ? real.kind : "file";
      file.mime = real && file.kind !== "file" ? real.type : "application/octet-stream";
      file.body = new window.Blob(parts, { type: file.mime });
      file.url = address(file.body);
      item.state("done");
    }
    function lost(id, why) {
      const item = items.get("in:" + id);
      if (item) item.state("gone", 0, why);
    }

    // ---- the line ----

    function draw(file, line) {
      const box = element("div", "media " + file.kind);
      const item = { file, about: line.about, box };
      if (file.body && !file.url) file.url = address(file.body);
      item.state = (name, part, why) => paint(item, line.mine, name, part, why);
      items.set(file.id, item);
      item.li = chat.line(line.name, line.text, line.at, line.reply, line.mine, line.secret, { element: box, kind: file.kind });
      prune();
      return item;
    }
    // A line that has left the list takes its file with it.
    function prune() {
      for (const [id, item] of items) {
        if (item.li && item.li.isConnected === false) { release(item.file.url); items.delete(id); }
      }
    }
    function paint(item, mine, name, part, why) {
      const { file, box } = item;
      // While it moves only the bar is changed, so Cancel stays where the finger is.
      if ((name === "going" || name === "coming") && item.shown === name && item.bar) {
        item.bar.value = part || 0;
        return;
      }
      item.shown = name;
      item.bar = null;
      const parts = [];
      if (name === "gone") parts.push(element("p", "note", F.said(mine ? "You" : "They", file.kind).replace("sent", "stopped sending")));
      else parts.push(file.url ? picture(file) : card(file));
      const row = element("div", "status");
      if (name === "going" || name === "coming") {
        const bar = element("progress");
        bar.max = 1; bar.value = part || 0;
        bar.setAttribute("aria-label", (name === "going" ? "Sending " : "Receiving ") + file.name);
        item.bar = bar;
        row.append(element("span", "", name === "going" ? "Sending" : "Receiving"), bar);
        if (name === "going") {
          row.append(button("text-button", "Cancel", () => {
            if (wire) wire.stop(file.id);
            item.state("cancelled");
          }));
        }
      } else if (name === "failed" || name === "cancelled") {
        row.append(element("span", "bad", name === "cancelled" ? "Cancelled" : "Not sent" + (why && why !== "refused" ? ". " + why : "")));
        row.append(button("text-button", "Try again", () => retry(item)));
      } else if (name === "done" && !mine) {
        const save = element("a", "text-button", "Save");
        save.href = file.url; save.download = file.name;
        row.append(save);
      }
      box.className = "media " + file.kind;
      box.replaceChildren(...parts, row);
    }
    function card(file) {
      const c = element("div", "card");
      c.append(element("span", "fname", file.name), element("span", "fsize", F.size(file.bytes)));
      return c;
    }
    // The shape is held before the bytes are drawn, so the chat does not jump.
    function shaped(e, file) {
      if (file.width && file.height) { e.width = file.width; e.height = file.height; }
      return e;
    }
    function picture(file) {
      if (file.kind === "file") return card(file);
      if (file.kind === "picture") {
        const open = button("photo", "", () => view(file, open));
        open.setAttribute("aria-label", "Open " + file.name);
        const img = shaped(element("img"), file);
        img.src = file.url; img.alt = file.name;
        open.append(img);
        return open;
      }
      const frame = element("div", "film");
      const video = shaped(element("video"), file);
      video.preload = "metadata";
      video.setAttribute("playsinline", "");
      video.setAttribute("aria-label", file.name);
      video.src = file.url + "#t=0.1";
      const length = element("span", "length", F.length(file.seconds));
      length.hidden = !length.textContent;
      const play = button("play", "", () => {
        play.hidden = true; length.hidden = true;
        video.controls = true;
        const playing = video.play();
        if (playing) playing.catch(() => {});
      });
      play.setAttribute("aria-label", "Play " + file.name);
      play.append(icon("M8 5.5v13l11-6.5z"));
      video.addEventListener("loadedmetadata", () => {
        if (!length.textContent && video.duration > 0) { length.textContent = F.length(video.duration); length.hidden = !length.textContent || !!video.controls; }
      });
      frame.append(video, play, length);
      return frame;
    }

    // ---- the large view ----

    function view(file, from) {
      viewing = from;
      $("viewed").src = file.url; $("viewed").alt = file.name;
      $("viewer").hidden = false;
      $("unview").focus();
    }
    function unview() {
      if ($("viewer").hidden) return;
      $("viewer").hidden = true;
      $("viewed").removeAttribute("src");
      if (viewing) viewing.focus();
      viewing = null;
    }

    // ---- the chat ends ----

    function end() {
      visit += 1;
      unview();
      if (wire) wire.closed();
      channel = null; wire = null; offered = false; preparing = 0;
      tray = []; drawTray();
      items.clear();
      times.length = 0;
      for (const url of made) window.URL.revokeObjectURL(url);
      made.clear();
      refresh();
    }

    $("attach").addEventListener("click", () => $("pick").click());
    $("pick").addEventListener("change", () => { const chosen = Array.from($("pick").files || []); $("pick").value = ""; add(chosen); });
    $("line").addEventListener("paste", (e) => {
      const pasted = e.clipboardData && e.clipboardData.files;
      if (!pasted || !pasted.length || !can()) return;
      e.preventDefault();
      add(pasted);
    });
    const carries = (e) => can() && e.dataTransfer && Array.from(e.dataTransfer.types || []).includes("Files");
    $("chatPane").addEventListener("dragover", (e) => { if (carries(e)) { e.preventDefault(); $("chatPane").classList.add("dropping"); } });
    $("chatPane").addEventListener("dragleave", (e) => { if (!$("chatPane").contains(e.relatedTarget)) $("chatPane").classList.remove("dropping"); });
    $("chatPane").addEventListener("drop", (e) => {
      $("chatPane").classList.remove("dropping");
      if (!carries(e)) return;
      e.preventDefault();
      add(e.dataTransfer.files);
    });
    // A file dropped anywhere else must not take the page away from the room.
    for (const kind of ["dragover", "drop"]) window.addEventListener(kind, (e) => {
      if (e.dataTransfer && Array.from(e.dataTransfer.types || []).includes("Files")) e.preventDefault();
    });
    $("unview").addEventListener("click", unview);
    $("viewer").addEventListener("click", (e) => { if (e.target === $("viewer")) unview(); });
    // Before the panel's own Escape: the view closes first and the chat stays.
    window.addEventListener("keydown", (e) => {
      if ($("viewer").hidden) return;
      if (e.key === "Escape") { e.preventDefault(); e.stopPropagation(); unview(); }
      else if (e.key === "Tab") { e.preventDefault(); $("unview").focus(); }
    }, true);

    return { offer, end, waiting: () => tray.length > 0, send: sendAll };
  } };
})(window);
