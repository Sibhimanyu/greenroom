// "Chat with the team" on the presenter's page (day-27-chat-in-tab.md): a panel docked beside the page. While a whole screen is
// shared, chat open or closed, every outgoing frame goes through here first: this page is found in the picture by the marks in its
// four corners, and the audience gets a plain card with the logo in its place. Words are on the page only while the card is on, or
// while nothing captured can hold the page. Nothing goes out that was not looked at. Needs hostchat-rules.js (loaded before
// create()); decisions are there.
"use strict";
(function (root) {
  let R = null;   // hostchat-rules.js, taken at create(): the two scripts may arrive in either order
  // words out of the capture this long before the page goes as captured (the chat is over, or failed); on a slow computer
  // a rest after each picture
  const OFF_MS = 1500, REST_MS = 20;
  // the computer's file window, while a whole screen is shared: a still picture from the press until this long after it closed,
  // and after CHOOSE_MS with no word of that, until the presenter says so
  const SHUT_MS = 300, CHOOSE_MS = 60000, STILL = "Your audience sees a still picture while you choose.";
  const CSS = "/present/hostchat.css", NEVER_MS = 3000, LOGO = "/logo.svg";
  const OPEN = "gr.chatopen";
  const now = () => performance.now();
  const fresh = (path) => path + "?t=" + Date.now();   // as the page loads its other files: the site is cached for a year
  const canCover = () => typeof root.MediaStreamTrackProcessor === "function" && typeof root.MediaStreamTrackGenerator === "function" && typeof root.VideoFrame === "function" && typeof root.OffscreenCanvas === "function";
  const surfaceOf = (track) => (track && track.getSettings ? track.getSettings().displaySurface || "" : "");
  const canvas = (w, h, read) => { const c = new OffscreenCanvas(w, h); return { c, x: c.getContext("2d", { alpha: !read, willReadFrequently: false }) }; };

  function ticking(fn) {   // ten times a second, from a worker (a hidden tab does not slow it)
    try {
      const w = new Worker(URL.createObjectURL(new Blob(["setInterval(()=>postMessage(0),100)"], { type: "text/javascript" })));
      w.onmessage = fn;
      return w;
    } catch (_) { const t = setInterval(fn, 100); return { terminate: () => clearInterval(t) }; }
  }

  // ---------- one covered copy of one shared screen
  // opts: { window (one window is shared), free() (rules.js step), place() (where and how big the window says it is),
  //         points() -> { w, h, list: [[x, y]] } bare background of this page, CSS px, or null, card(ctx, x, y, w, h, s),
  //         recoloured(), here(W, H) (the page is surely on the captured screen), size() -> { w, h } of the page in CSS px,
  //         state() -> { hidden, focused, two (screens), place ("" not told) },
  //         onState() (words, away or off changed), onEnded(), onFail(why) }
  function cover(source, opts, blank) {
    const input = source.clone(), out = new root.MediaStreamTrackGenerator({ kind: "video" }), writer = out.writable.getWriter();
    const reader = new root.MediaStreamTrackProcessor({ track: input, maxBufferSize: 1 }).readable.getReader();
    const settings = () => (source.getSettings ? source.getSettings() : {});
    // what goes out is no larger than the page's encoder sends: it asks this track its size
    const sized = () => { const s = settings(), f = R.fit(s.width, s.height); return f ? Object.assign({}, s, { width: f.w, height: f.h }) : s; };
    try { out.getSettings = sized; out.contentHint = "text"; } catch (_) {}
    let st = R.start(now(), blank), latest = null, sent = null, sentAt = 0, stamp = 0, stopped = false, seenAt = 0, words = false, away = false, off = false, where = "", asking = false, odd = false, hiddenAt = 0, blurAt = 0, readAs = null;
    let held = false;   // nothing new goes out: the last clean picture again and again
    let carded = false, lookedAt = -1e9, main = null, pace = null, startedAt = -1e9, doneAt = -1e9, wait = 0, last4 = null, fullAt = -1e9, noted = null;
    const stats = { frames: 0, sent: 0, ms: [], search: 0, action: "", level: 0 };
    const find = root.GreenroomHostChatFind.create(R, stats);

    function emit(src) {
      // never a queue: a slow reader loses frames, it does not get old ones late
      if (writer.desiredSize !== null && writer.desiredSize <= 0) return;
      if (held && src !== sent) return;
      stamp = Math.max(stamp + 1000, Math.round(now() * 1000));
      const f = new root.VideoFrame(src, { timestamp: stamp });
      try { if (sent) sent.close(); } catch (_) {}
      sent = f.clone(); sentAt = now(); stats.sent++;
      writer.write(f).catch(() => { try { f.close(); } catch (_) {} });
    }
    const hold = () => { if (sent && now() - sentAt >= 200) emit(sent); };   // the last clean one again, for a reader that just joined
    function set(w, a, o) { if (w === words && a === away && o === off) return; words = w; away = a; off = o; opts.onState(); }   // (the 500 ms redraw picks up `odd`)

    // does the page's bare background show as bare in this picture? `read`: the colours at places of it.
    function inFront(rect, read) {
      const page = opts.points();
      if (!page) return false;
      // capture pixels to a CSS pixel, along each side (finer than the marks' own size says). Laid out for another size than the
      // page is seen at (it has just changed): the two differ, nothing can be said, the card stays
      const sx = rect.w / (page.w + 2 * R.EDGE), sy = rect.h / (page.h + 2 * R.EDGE);
      if (Math.abs(sx - sy) > sx * 0.02 || Math.abs(sx - rect.s) > rect.s * 0.15) return false;
      return R.inFront(read(page.list.map(([x, y]) => [rect.x + (R.EDGE + x) * sx, rect.y + (R.EDGE + y) * sy])));
    }
    // the frame drawn at the size it is sent at; `r`: the card over it, in the frame's pixels (rounded outwards)
    function drawn(frame, W, H, r) {
      const f = R.fit(W, H), kx = f.w / W, ky = f.h / H;
      if (!main || main.c.width !== f.w || main.c.height !== f.h) { main = canvas(f.w, f.h); main.x.imageSmoothingQuality = "medium"; }
      main.x.drawImage(frame, 0, 0, f.w, f.h);
      if (r) { const x = Math.floor(r.x * kx), y = Math.floor(r.y * ky); opts.card(main.x, x, y, Math.ceil((r.x + r.w) * kx) - x, Math.ceil((r.y + r.h) * ky) - y, r.s * kx); }
      return main.c;
    }
    // as captured: the frame itself where it is small enough, else drawn smaller, so every picture that goes is one size
    const passed = (frame, W, H) => emit(R.fit(W, H).w === W ? frame : drawn(frame, W, H, null));
    function handle(frame, fresh) {
      const t0 = now(), W = frame.displayWidth, H = frame.displayHeight, at = opts.state(), where_ = at.place + " " + W + "x" + H;
      // Just found and the window has not moved (or a slow computer): only the four spots are looked at. The whole picture
      // when they no longer hold the marks, and now and then.
      let found = last4 && (pace.level || where_ === where) && t0 - fullAt < R.FULL_MS ? find.again(frame, W, H, last4) : null;
      const whole = !found;
      if (whole) { found = find.whole(frame, W, H, st.s); fullAt = t0; }
      const rect = R.pageRect(found.marks, W, H);
      // where the page may have been helps only from a picture taken a moment ago: later it may be anywhere
      const at_ = frame.timestamp / 1000 || t0, follows = at_ - lookedAt <= R.FOLLOW_MS;
      lookedAt = at_;
      const part = rect ? null : R.partRect(found.marks, opts.size(), st.s, follows ? st.cands : null, W, H);
      const moved = where !== "" && where_ !== where;
      where = where_;
      // how long the browser has said so, without a break
      hiddenAt = at.hidden ? hiddenAt || t0 : 0; blurAt = at.focused ? 0 : blurAt || t0;
      const free = opts.free(), dark = opts.recoloured();
      // no mark by its colours: is one there by its shape (recoloured)? Asked only while the page could be taken to be elsewhere.
      const shape = !found.marks.length && free && !opts.window && R.findShape(found.data, found.w, found.h);
      odd = dark || shape || (odd && !found.marks.length);
      const step = R.step(st, { rect, part, any: found.marks.length > 0, unreadable: !found.marks.length && ((dark && readAs !== true) || (shape && (readAs === null || st.phase === "away"))), inFront: !!rect && inFront(rect, found.px), window: opts.window, free,
        doubt: dark || shape || opts.here(W, H), hidden: hiddenAt ? t0 - hiddenAt + 1 : 0, unfocused: blurAt ? t0 - blurAt + 1 : 0, place: at.place, two: at.two, fresh, moved }, t0);
      if (rect || part) readAs = !!dark;   // the marks can be read in these colours
      st = step.st; stats.action = step.action;
      last4 = rect && found.marks.length === 4 ? found.marks : null;
      if (step.action === "card") emit(drawn(frame, W, H, step.rect));
      set(step.words, st.phase === "away", st.phase === "off");
      if (step.action === "pass") passed(frame, W, H);
      else if (step.action !== "card") hold();
      if (step.action !== "hold" && carded !== (step.action === "card")) { carded = !carded; opts.onState(); }
      noted = { phase: st.phase, action: step.action, marks: found.marks.length, w: W, h: H, unreadable: !found.marks.length && (dark || shape) };
      return whole;
    }
    function process(frame, fresh) {
      if (stopped) return;
      const t0 = now();
      startedAt = t0;
      if (held) { hold(); doneAt = now(); return; }
      let whole = false;
      try {
        whole = handle(frame, fresh);
      } catch (e) { console.info("greenroom: chat cover failed", e && e.message); opts.onFail("error " + ((e && e.name) || "")); return; }
      const t1 = doneAt = now(), ms = t1 - t0;
      if (stats.ms.push(ms) > 600) stats.ms.shift();
      pace = R.pace(pace, ms, whole, t1); stats.level = pace.level;
      if (opts.note) opts.note(Object.assign(noted, { ms, step: pace.level }));
    }
    // when the next picture may be looked at: a slow computer rests after each, or timers and presses wait for ever
    const until = () => Math.max(startedAt + R.GAPS[pace.level], pace.level ? doneAt + REST_MS : 0);
    // the newest picture, not before its time: older ones are let go, never queued
    function next() {
      clearTimeout(wait); wait = 0;
      const due = until() - now();
      if (due > 0) wait = setTimeout(() => { wait = 0; if (!stopped && latest) process(latest, true); }, due);
      else process(latest, true);
    }
    async function read() {
      for (;;) {
        const r = await reader.read().catch(() => ({ done: true }));
        if (r.done || !r.value) break;
        if (stopped) { r.value.close(); break; }   // ended meanwhile
        const f = r.value;
        stats.frames++; seenAt = now();
        try { if (latest) latest.close(); } catch (_) {}
        latest = f;
        next();
      }
      stop();
    }
    let ticker = null;   // a still screen sends no frames: the newest one is looked at again, so waiting times end
    // The page stops a share with track.stop(), which fires no `ended`: looked for here, or our copy would keep the screen captured.
    const tick = () => {
      if (stopped) return;
      if (source.readyState === "ended") { opts.onEnded(); return; }
      if (latest && !wait && now() - seenAt >= 90 && now() - doneAt >= 90 && now() >= until()) process(latest, false);   // counted from when we finished, or ticks pile up behind a slow picture
      // a still picture: a new one is asked for before the page is taken to be off it
      if (st.quiet !== null && now() - st.quiet >= R.AWAY_MS && now() - seenAt >= 200) ask();
    };
    // a new reader of the capture makes the browser hand over a newly captured picture
    function ask() {
      if (asking) return;
      asking = true;
      let copy = null, one = null;
      const done = () => { asking = false; clearTimeout(give); try { one.cancel().catch(() => {}); } catch (_) {} try { copy.stop(); } catch (_) {} };
      const give = setTimeout(done, 800);
      try {
        copy = source.clone(); one = new root.MediaStreamTrackProcessor({ track: copy }).readable.getReader();
        one.read().then((r) => {
          if (r.value) { if (stopped) r.value.close(); else { seenAt = now(); try { if (latest) latest.close(); } catch (_) {} latest = r.value; next(); } }
          done();
        }, done);
      } catch (_) { done(); }
    }
    pace = R.paceStart();
    ticker = ticking(tick);

    function stop() {
      if (ticker) { ticker.terminate(); ticker = null; }
      clearTimeout(wait);
      stopped = true;
      try { reader.cancel().catch(() => {}); } catch (_) {}
      try { input.stop(); } catch (_) {}
      try { if (latest) latest.close(); if (sent) sent.close(); } catch (_) {}
      latest = sent = null;
      try { writer.close().catch(() => {}); } catch (_) {}
      try { out.stop(); } catch (_) {}
    }
    read();
    return {
      source, track: out, stop, stats,
      get words() { return words; }, get away() { return away; }, get off() { return off; }, get seen() { return st.seen; },
      // the page looks recoloured: by its own styles, or by a mark seen only by its shape
      get odd() { return odd; },
      get carded() { return carded; },   // the last new picture that went was the card over this page
      still(on) {
        if (held === on) return;
        held = on;
        // pictures taken while held may show the file window: a new one is asked for
        if (!on) { try { if (latest) latest.close(); } catch (_) {} latest = null; ask(); }
      },
      // the words were just taken off by the page itself (it was hidden). Where the page was is kept.
      blank() { st = Object.assign({}, st, { phase: "blank", since: now(), front: null, quiet: null, spoke: false, offAt: st.spoke ? now() : st.offAt }); words = away = off = false; },
    };
  }

  // opts: { chooseMs (tests), send(msg) -> bool, soundShared() (the computer's sound goes out too), button, onCount(n), onChange() -> promise (put cover(track) on every outgoing path again),
  //         audience() -> null, or while an audience screen is in use { rect: {left,top,width,height} or null },
  //         platform(), screens() ({ list, current } once the browser has told of them), line (the words on the page about what the audience sees) }
  function create(opts) {
    R = root.GreenroomHostChatRules;
    const doc = root.document, button = opts.button;
    if (doc.head && !doc.querySelector('link[href^="' + CSS + '"]')) {
      const css = doc.createElement("link"); css.rel = "stylesheet"; css.href = fresh(CSS); doc.head.appendChild(css);
    }
    if (doc.head && !doc.querySelector('link[href^="/shared/composer.css"]')) {
      const css = doc.createElement("link"); css.rel = "stylesheet"; css.href = fresh("/shared/composer.css"); doc.head.appendChild(css);
    }
    // The shared writing box: without it (not loaded yet, or not at all) the panel keeps its plain Send.
    if (!root.GrComposer && doc.head && !doc.querySelector('script[src^="/shared/composer.js"]')) {
      const script = doc.createElement("script"); script.src = fresh("/shared/composer.js"); doc.head.appendChild(script);
    }
    let can = false, open = false, lines = [], unread = 0, ui = null, job = null, failed = false, applied = false, told = false, timer = 0, frontSince = 0;
    let shared = null;   // the last track the page passed to cover()
    const timers = new Map();
    const store = { get(k) { try { return root.sessionStorage.getItem(k) || ""; } catch (_) { return ""; } }, set(k, v) { try { if (v) root.sessionStorage.setItem(k, v); else root.sessionStorage.removeItem(k); } catch (_) {} } };
    // This tab's own random id, said with `chat-can`: the Mac hands the earlier lines back to it alone. A reload keeps it; leaving drops it.
    const PAGE = "gr.chatpage";
    const newPage = () => (root.crypto && root.crypto.randomUUID ? root.crypto.randomUUID() : R.newId() + R.newId());
    function pageId() { let id = store.get(PAGE); if (!id) { id = newPage(); store.set(PAGE, id); } return id; }
    const sayCan = () => { told = true; opts.send(Object.assign({ type: "chat-can", on: true, page: pageId() }, media ? { files: true } : null)); };
    const label = button.textContent.trim() || "Chat with the team";
    button.hidden = true;

    const hidden = () => doc.visibilityState === "hidden";
    const front = () => !hidden() && (!doc.hasFocus || doc.hasFocus());
    const live = () => !!shared && shared.readyState === "live";
    // may what is shared hold this page? Another tab never does (the picker leaves this one out).
    const captured = () => live() && surfaceOf(shared) !== "browser";
    const onAudience = () => { const a = opts.audience ? opts.audience() : null; return !!a && R.over(root, a.rect); };
    // ---------- may words be on the page now?
    function shows() {
      if (!open || onAudience()) return false;
      if (!captured()) return true;
      return !failed && applied && !!job && job.source === shared && job.words && (surfaceOf(shared) === "window" || !hidden());
    }
    function note() {
      if (onAudience()) return "Move this page to your laptop screen to read the chat.";
      if (!captured()) return "";
      if (!canCover()) return "To chat while you share, use Ulaa, Chrome or Edge.";
      if (failed || !job) return "Stop sharing to read the chat.";
      if (shows()) return "Not shown to the audience or in the recording.";
      if (job.odd) return "Turn off dark mode for this page to read the chat while you share.";
      // in front all this while and never found in the picture: it cannot be kept off it
      return !job.seen && frontSince && now() - frontSince > NEVER_MS ? "Stop sharing to read the chat." : "";
    }
    // notifications, the dots (hostchat-notify.js); without that file the chat is as before
    const notify = root.GreenroomHostChatNotify ? root.GreenroomHostChatNotify.create({ button, platform: () => (opts.platform ? opts.platform() : ""),
      sharing: () => captured(), open: () => setOpen(true), changed: () => draw() }) : null;
    // how the card is doing, for the Mac's log (hostchat-status.js); paused long: a line on the page itself
    const status = root.GreenroomHostChatStatus ? root.GreenroomHostChatStatus.create({ now, send: (m) => { if (can) opts.send(m); },
      browser: () => (opts.browser ? opts.browser() : ""), size: () => ({ w: root.innerWidth, h: root.innerHeight }),
      screens: () => { const s = opts.screens && opts.screens(); return s && s.list ? s.list.length : root.screen && root.screen.isExtended ? 2 : 1; },
      paused: (on) => { if (opts.paused) opts.paused.hidden = !on; } }) : null;
    const plain = opts.line ? opts.line.textContent : "";
    let marked;
    function draw() {
      if (opts.line) {
        const text = choosing ? STILL : plain;
        if (opts.line.textContent !== text) opts.line.textContent = text;
        const was = opts.line.hidden;
        const hide = !job || (!choosing && (job.away || surfaceOf(shared) === "window" || !job.carded));
        if (was !== hide) opts.line.hidden = hide;
        if (was !== opts.line.hidden && opts.onCard) opts.onCard();
      }
      frontSince = front() ? frontSince || now() : 0;
      const show = shows();
      // no words to show and a reason why: no empty panel, the reason in one line on the page
      const why = open && !show ? note() : "";
      if (ui) {
        ui.box.hidden = !!why;
        if (why) delete doc.body.dataset.chat; else doc.body.dataset.chat = "open";
        ui.draw(lines, show, choosing ? STILL : note(), (notify && notify.tip(ui)) || "", !!notify && notify.offer(), !!choosing && choosing.late);
      }
      if (opts.said) { const line = why; if (opts.said.textContent !== line) opts.said.textContent = line; if (opts.said.hidden !== !line) opts.said.hidden = !line; }
      if (show && front()) count(0);   // read
      const says = unread ? label + " (" + unread + ")" : label;   // written only when it changes: this runs on a timer
      if (button.textContent !== says) button.textContent = says;
      if (marked !== open) { marked = open; button.setAttribute("aria-expanded", open ? "true" : "false"); }
      if (notify) notify.count(unread);
    }
    function count(n) {
      if (n === unread) return;
      unread = n; doc.title = R.title(doc.title, n);
      if (opts.onCount) opts.onCount(n);
      button.textContent = n ? label + " (" + n + ")" : label;
      if (notify) notify.count(n);
    }
    // pictures and videos (hostchat-media.js); without those files the chat is words only, as before
    let macFiles = false, channel = null;
    const media = root.GreenroomHostChatMedia && root.GreenroomHostChatFiles ? root.GreenroomHostChatMedia.create(doc, {
      lines: () => lines, setLines: (l) => { const before = lines; lines = l; media.prune(before); },
      add(l) { const made = R.filed(l), before = lines, r = R.add(lines, made); lines = r.lines; media.prune(before); return r.added ? made : null; },
      seen() { if (!(shows() && front())) { count(unread + 1); if (notify) notify.arrived(); } },
      draw: () => draw(), shows: () => shows(), newId: () => R.newId(), soundShared: () => !!opts.soundShared && opts.soundShared(),
      changed: () => page.stale(), choosing: (input) => choose(input),
    }) : null;
    let choosing = null;   // { late, blurred, done, shutting }: the computer's file window is open over a whole shared screen
    function shut(c, wait) {
      if (choosing !== c || c.shutting) return;
      c.shutting = setTimeout(() => { if (choosing === c) stopChoosing(); }, wait);
    }
    function stopChoosing() {
      const c = choosing; if (!c) return;
      choosing = null; clearTimeout(c.late_); clearTimeout(c.shutting);
      if (root.removeEventListener) { root.removeEventListener("blur", c.blur); root.removeEventListener("focus", c.focus); }
      if (job) job.still(false);
      draw();
    }
    function choose(input) {
      if (!captured() || surfaceOf(shared) === "window") return;   // a tab or a window never holds the file window
      stopChoosing();
      const c = choosing = { late: false, blurred: false, shutting: 0, late_: 0 };
      if (job) job.still(true);
      const done = () => shut(c, SHUT_MS);
      ["change", "cancel"].forEach((n) => input.addEventListener(n, done, { once: true }));
      // should neither come: the page had lost the focus to the window, and has it again
      c.blur = () => { c.blurred = true; };
      c.focus = () => { if (c.blurred) done(); };
      if (root.addEventListener) { root.addEventListener("blur", c.blur); root.addEventListener("focus", c.focus); }
      c.late_ = setTimeout(() => { if (choosing === c) { c.late = true; draw(); } }, opts.chooseMs || CHOOSE_MS);
      draw();
    }
    const offers = () => { if (media) media.set(can && macFiles && !!channel && channel.readyState === "open"); };
    function put(l) {
      clearTimeout(timers.get(l.id));
      if (opts.send(R.wire(l)) === false) { lines = R.setState(lines, l.id, "failed"); draw(); return; }
      timers.set(l.id, setTimeout(() => { lines = R.setState(lines, l.id, "failed"); draw(); }, R.ACK_MS));
    }
    const acts = {
      send(value) {
        const text = R.cleanText(value); if (!shows()) return false;
        const files = media ? media.send(text) : false;
        if (files) return files === true;
        if (!text) return false;
        const l = R.outgoing(R.newId(), text, Date.now());
        lines = R.add(lines, l).lines; put(l); draw(); return true;
      },
      notifications() { notify.askNow(); },
      showAgain() { if (choosing) shut(choosing, SHUT_MS); },
      retry(id) {
        lines = R.setState(lines, id, "sending");
        const l = lines.find((x) => x.id === id);
        if (l && l.file) { l.file.progress = 0; l.file.id = R.newId(); media.pipe.send(l, l.file); } else if (l) put(l);
        draw();
      },
      close() { setOpen(false); },
    };

    // ---------- the card: white, the logo in the middle, drawn once per size
    let logo = null, painted = null;
    function card(x, left, top, w, h, s) {
      if (!logo && root.Image) { logo = new root.Image(); logo.onload = () => { painted = null; }; logo.src = LOGO; }
      x.fillStyle = "#fff"; x.fillRect(left, top, w, h);
      if (!logo || !logo.complete || !(logo.naturalWidth > 0)) return;
      const wide = Math.round(Math.min(w / 4, 280 * s)), tall = Math.round(wide * logo.naturalHeight / logo.naturalWidth);
      if (wide < 60 * s || tall >= h / 2) return;
      // drawn once for each size: a card on the move changes size with every picture
      if (!painted || painted.c.width !== wide || painted.c.height !== tall) { painted = canvas(wide, tall); painted.x.drawImage(logo, 0, 0, wide, tall); }
      x.drawImage(painted.c, left + Math.round((w - wide) / 2), top + Math.round((h - tall) / 2));
    }
    const page = root.GreenroomHostChatLook.create(doc, (list) => { if (job) job.stats.points = list; });
    const here = (W, H) => { const s = opts.screens && opts.screens(); return !!s && R.onCaptured(s.list, s.current, W, H); };

    // ---------- the marks, in the page's four corners while a whole screen is shared
    let corners = null;
    function marks(on) {
      if (on && !corners) { corners = ["tl", "tr", "bl", "br"].map((c) => root.GreenroomHostChatLook.mark(doc, c)); doc.body.append(...corners); }
      else if (!on && corners) { corners.forEach((m) => m.remove()); corners = null; }
    }

    // ---------- the copy of the shared picture
    const changed = () => {   // every outgoing path is asked to take its track again
 try { return Promise.resolve(opts.onChange && opts.onChange()); } catch (e) { return Promise.reject(e); } };
    // words come only once the page has taken the covered picture
    function apply(j) {
      j.taken = false;
      changed().then(() => { if (job === j && j.taken) { applied = true; draw(); } }, () => {});
    }
    // back to the captured track, and the copy ends
    function drop() {
      if (status) status.end();
      const j = job; job = null; applied = false; marks(false); clearInterval(look);
      if (j) { changed().catch(() => {}).then(() => j.stop()); draw(); }
    }
    function ended(j) {
      j.stop();
      if (job !== j) return;
      if (shared === j.source) shared = null;
      drop();
    }
    // the chat is over: the card stays until the words are surely out of the picture
    function dropSoon() {
      const j = job;
      // never to the captured track while the file window may still be up
      const go = () => { if (job !== j || can) return; if (choosing) setTimeout(go, SHUT_MS); else drop(); };
      setTimeout(go, OFF_MS);
    }
    let look = 0;
    // a copy for the share in use, whenever a whole screen is shared and the chat is on: chat open or closed
    function newJob(blank) {
      if (job || failed || !can || !captured() || !canCover()) return;
      marks(true);
      const j = job = cover(shared, {
        window: surfaceOf(shared) === "window",
        size: () => ({ w: root.innerWidth, h: root.innerHeight }),
        state: () => ({ hidden: hidden(), focused: doc.hasFocus ? doc.hasFocus() : !hidden(), two: !!root.screen && root.screen.isExtended === true,
          place: R.placed(root) ? [root.screenX, root.screenY, root.outerWidth, root.outerHeight].join(",") : "" }),
        free: () => front() && !!root.screen && root.screen.isExtended === true && !onAudience(),
        points: page.points, card, recoloured: page.recoloured, here,
        note: (info) => { if (job === j && status) status.frame(info); },
        onState: () => { if (job === j) draw(); },
        onEnded: () => ended(j),
        onFail: (why) => {
          if (job !== j || failed) return;
          console.info("greenroom: the chat could not be kept off the shared screen:", why);
          failed = true; if (status) status.gaveUp(why); draw();   // the words go first
          const go = () => { if (job !== j) return; if (choosing) setTimeout(go, SHUT_MS); else drop(); };
          setTimeout(go, OFF_MS);
        },
      }, blank);
      if (choosing) j.still(true);
      look = setInterval(draw, 500);
      shared.addEventListener("ended", () => ended(j));
      // the page takes it: at once when this is its own asking (cover), else it is asked to
      Promise.resolve().then(() => { if (job === j) apply(j); });
      draw();
    }

    function setOpen(on, keep) {
      if (on && !can) return;
      if (!keep) store.set(OPEN, on ? "1" : "");
      if (on === open) return;
      open = on;
      page.stale();
      if (on) {
        ui = root.GreenroomHostChatPanel.create(doc, acts, R, media);
        doc.body.appendChild(ui.box); doc.body.dataset.chat = "open";
        timer = setInterval(draw, 500);
      } else {
        clearInterval(timer);
        if (ui) { ui.draw(lines, false, "", ""); ui.box.remove(); ui = null; if (media) media.closed(); }
        if (opts.said) opts.said.hidden = true;
        delete doc.body.dataset.chat;
      }
      draw();
    }
    button.addEventListener("click", () => setOpen(!open));
    // hidden: the words go at once, before the next picture
    doc.addEventListener("visibilitychange", () => { if (hidden() && job && surfaceOf(shared) !== "window") job.blank(); page.stale(); draw(); });
    if (root.addEventListener) { root.addEventListener("focus", () => draw()); root.addEventListener("blur", () => draw()); }

    return {
      // the control channel opened (every time)
      opened() { told = false; if (can) sayCan(); },
      // the `files` channel of the link in use (null: gone), and what comes on it
      files(ch) { channel = ch; if (media) { media.pipe.use(ch); offers(); draw(); } },
      fileData(data) { if (media && can) media.pipe.heard(data); },
      caps(m) {
        const was = can; can = !!m && m.chat === true; macFiles = can && m.files === true; offers();
        button.hidden = !can;
        if (notify) notify.chat(can);
        if (can && !told) sayCan();
        if (can) { newJob(); if (!open && store.get(OPEN) === "1") setOpen(true, true); }
        else if (was) { setOpen(false, true); dropSoon(); }
      },
      heard(m) {
        if (!m || typeof m.type !== "string") return false;
        if (m.type === "chat") {
          const r = R.incoming(lines, m, Date.now());
          lines = r.lines;
          if (r.ack) opts.send(r.ack);
          if (r.added && !(shows() && front())) { count(unread + 1); if (notify) notify.arrived(); }
          if (r.added) draw();
        } else if (m.type === "chat-ack") {
          clearTimeout(timers.get(m.id)); lines = R.setState(lines, m.id, "sent"); draw();
        } else if (m.type === "chat-log") { lines = R.log(lines, m); draw(); }
        else return false;
        return true;
      },
      // The track to send instead of `track`. The same object while nothing changes; `track` itself unless a whole screen (or a
      // window) is shared in a room with chat.
      cover(track) {
        const swapped = shared !== (track || null);
        const had = !!ui && shows();
        shared = track || null;
        if (swapped && !captured()) stopChoosing();
        if (swapped) {
          failed = false;
          if (job && job.source !== shared) { if (status) status.end(); const j = job; job = null; applied = false; clearInterval(look); j.stop(); if (!captured()) marks(false); }
          if (track) draw();   // words from before are off the page before anything of the new share goes out
          newJob(had || surfaceOf(shared) === "window");
          if (!job) marks(false);
          draw();
        }
        if (!job || job.source !== track) return track;
        job.taken = true;
        return job.track;
      },
      // left, or the room is over: the panel goes, the lines with it, and the next join is a new page to the Mac
      close() {
        setOpen(false, true);
        if (media) media.end();
        channel = null; macFiles = false;
        store.set(PAGE, ""); store.set(OPEN, "");
        timers.forEach(clearTimeout); timers.clear();
        lines = []; can = false; told = false; count(0); button.hidden = true; if (notify) notify.chat(false); draw();
        dropSoon();
      },
      // inside a press the presenter makes for something else ("Allow screens")
      askNotify() { if (notify) notify.ask(); },
      // for tests and the console
      media, state: () => ({ open, shows: shows(), covering: !!job, failed, lines: lines.slice(), unread, stats: job && job.stats }),
    };
  }

  root.GreenroomHostChat = { create };
})(window);
