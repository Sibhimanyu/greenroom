// "Chat with the team" on the presenter's page (day-27-chat-in-tab.md): a panel docked beside the page. While a whole screen is
// shared, chat open or closed, every outgoing frame goes through here first: this page is found in the picture by the marks in its
// four corners, and the audience gets a plain card with the logo in its place. Words are on the page only while the card is on, or
// while nothing captured can hold the page. Nothing goes out that was not looked at. Needs hostchat-rules.js (loaded before
// create()); decisions are there.
"use strict";
(function (root) {
  let R = null;   // hostchat-rules.js, taken at create(): the two scripts may arrive in either order
  // words out of the capture this long before the page goes as captured (the chat is over, or failed)
  const OFF_MS = 1500;
  // the computer's file window, while a whole screen is shared: a still picture from the press until this long after it closed,
  // and after CHOOSE_MS with no word of that, until the presenter says so
  const SHUT_MS = 300, CHOOSE_MS = 60000, STILL = "Your audience sees a still picture while you choose.";
  const CSS = "/present/hostchat.css", NEVER_MS = 3000, LOGO = "/logo.svg", WORKER = "/present/hostchat-worker.js";
  const OPEN = "gr.chatopen";
  const now = () => performance.now();
  const fresh = (path) => path + "?t=" + Date.now();   // as the page loads its other files: the site is cached for a year
  const canCover = () => typeof root.MediaStreamTrackProcessor === "function" && typeof root.MediaStreamTrackGenerator === "function" && typeof root.VideoFrame === "function" && typeof root.OffscreenCanvas === "function";
  const surfaceOf = (track) => (track && track.getSettings ? track.getSettings().displaySurface || "" : "");

  function ticking(fn) {   // ten times a second, from a worker (a hidden tab does not slow it)
    try {
      const w = new Worker(URL.createObjectURL(new Blob(["setInterval(()=>postMessage(0),100)"], { type: "text/javascript" })));
      w.onmessage = fn;
      return w;
    } catch (_) { const t = setInterval(fn, 100); return { terminate: () => clearInterval(t) }; }
  }

  // ---------- one covered copy of one shared screen
  // opts: { window (one window is shared), free() (rules.js step), place() (where and how big the window says it is),
  //         points() -> { w, h, list: [[x, y]] } bare background of this page, CSS px, or null, logo() (the card's),
  //         recoloured(), screens() ({ list, current } or null), size() -> { w, h } of the page in CSS px,
  //         state() -> { hidden, focused, two (screens), place ("" not told) },
  //         onState() (words, away or off changed), onEnded(), onFail(why), speed(numbers) }
  // The work is hostchat-core.js, in `worker` (ready, ours alone) where the browser can hand it the pictures, else here.
  function cover(source, opts, blank, worker) {
    const input = source.clone(), out = new root.MediaStreamTrackGenerator({ kind: "video" });
    const readable = new root.MediaStreamTrackProcessor({ track: input, maxBufferSize: 1 }).readable;
    const settings = () => (source.getSettings ? source.getSettings() : {});
    // what goes out is no larger than the page's encoder sends: it asks this track its size
    const sized = () => { const s = settings(), f = R.fit(s.width, s.height); return f ? Object.assign({}, s, { width: f.w, height: f.h }) : s; };
    try { out.getSettings = sized; out.contentHint = "text"; } catch (_) {}
    const here = (W, H) => { const s = opts.screens(); return !!s && R.onCaptured(s.list, s.current, W, H); };
    let core = null, reader = null, stopped = false, asking = false, ticker = null, speedTimer = 0;
    // a new reader of the capture makes the browser hand over a newly captured picture
    function ask(take) {
      if (asking) return;
      asking = true;
      let copy = null, one = null;
      const done = () => { asking = false; clearTimeout(give); try { one.cancel().catch(() => {}); } catch (_) {} try { copy.stop(); } catch (_) {} };
      const give = setTimeout(() => { take(null); done(); }, 800);
      try {
        copy = source.clone(); one = new root.MediaStreamTrackProcessor({ track: copy }).readable.getReader();
        one.read().then((r) => { if (r.value) { if (stopped) r.value.close(); else take(r.value); } done(); }, done);
      } catch (_) { take(null); done(); }
    }
    // The page stops a share with track.stop(), which fires no `ended`: looked for here, or our copy would keep the screen captured.
    const gone = () => { if (source.readyState !== "ended") return false; opts.onEnded(); return true; };

    function stop() {
      if (ticker) { ticker.terminate(); ticker = null; }
      clearInterval(speedTimer);
      stopped = true;
      if (worker) {
        const w = worker;
        try { w.postMessage({ stop: 1 }); } catch (_) {}
        setTimeout(() => { try { w.terminate(); } catch (_) {} }, 200);
      } else {
        try { reader.cancel().catch(() => {}); } catch (_) {}
        core.stop();
      }
      try { input.stop(); } catch (_) {}
      try { out.stop(); } catch (_) {}
    }

    // ----- in the worker
    let remote = null, page = null;
    if (worker) {
      remote = { words: false, away: false, off: false, seen: false, odd: false, carded: false, stats: { frames: 0, sent: 0, ms: [], search: 0, action: "", level: 0, worker: true } };
      // what only the page can know, as it is now
      page = () => {
        const s = opts.screens(), st = opts.state();
        return { state: st, free: opts.free(), recoloured: opts.recoloured(), points: opts.points(), size: opts.size(),
          screens: s && s.list ? { list: Array.from(s.list, (x) => ({ width: x.width, height: x.height })), current: s.current ? { width: s.current.width, height: s.current.height } : null } : null };
      };
      const writable = out.writable;
      try {
        worker.postMessage({ start: { readable, writable, blank, window: opts.window, page: page(), speedMs: opts.speedMs } }, [readable, writable]);
      } catch (_) { try { worker.terminate(); } catch (_e) {} worker = null; }   // this browser cannot: here, as before
    }
    if (worker) {
      worker.onmessage = (e) => {
        const m = e.data || {};
        if (stopped) return;
        if (m.page) { if (!gone()) worker.postMessage({ page: page() }); }
        else if (m.said) { Object.assign(remote, m.said); opts.onState(); if (m.id) worker.postMessage({ heard: m.id }); }
        else if (m.note) { const ms = remote.stats.ms; Object.assign(remote.stats, m.stats); if (ms.push(m.note.ms) > 600) ms.shift(); if (opts.note) opts.note(m.note); }
        else if (m.ask) ask((f) => { if (f) worker.postMessage({ frame: f }, [f]); else worker.postMessage({ frame: null }); });
        else if (m.speed) opts.speed(m.speed);
        else if (m.fail) opts.onFail(m.fail);
        else if (m.done) stop();
      };
      worker.onerror = () => opts.onFail("error worker");
      opts.logo((image) => { if (!stopped) { try { worker.postMessage({ logo: image }); } catch (_) {} } }, true);
      const tellNow = () => { if (!stopped) worker.postMessage({ page: page() }); };
      return {
        source, track: out, stop, stats: remote.stats, tell: tellNow,
        get words() { return remote.words; }, get away() { return remote.away; }, get off() { return remote.off; }, get seen() { return remote.seen; },
        get odd() { return remote.odd; }, get carded() { return remote.carded; },
        still(on) { if (!stopped) worker.postMessage({ still: !!on }); },
        blank() { remote.words = remote.away = remote.off = false; if (!stopped) worker.postMessage({ blank: 1 }); },
      };
    }

    // ----- here
    let logo = null;
    core = root.GreenroomHostChatCore.create({ R, writer: out.writable.getWriter(), blank, ask: () => ask((f) => { if (f) core.take(f); }), opts: {
      window: opts.window, state: opts.state, free: opts.free, points: opts.points, recoloured: opts.recoloured, size: opts.size, here,
      card: root.GreenroomHostChatCore.painter(() => logo), note: opts.note, onState: opts.onState, onFail: opts.onFail,
    } });
    opts.logo((image) => { logo = image; });
    reader = readable.getReader();
    (async () => {
      for (;;) {
        const r = await reader.read().catch(() => ({ done: true }));
        if (r.done || !r.value) break;
        core.take(r.value);   // (ended meanwhile: it closes it)
      }
      stop();
    })();
    ticker = ticking(() => { if (!stopped && !gone()) core.tick(); });
    speedTimer = setInterval(() => opts.speed(core.speed()), opts.speedMs || 6000);
    return {
      source, track: out, stop, stats: core.stats, tell() {},
      get words() { return core.words; }, get away() { return core.away; }, get off() { return core.off; }, get seen() { return core.seen; },
      // the page looks recoloured: by its own styles, or by a mark seen only by its shape
      get odd() { return core.odd; },
      get carded() { return core.carded; },   // the last new picture that went was the card over this page
      still: (on) => core.still(on),
      blank: () => core.blank(),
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

    // ---------- the card's logo: the picture itself, and for a worker (which cannot read an SVG) a copy drawn large
    let logo = null, bitmap = null;
    function logoImage() {
      if (!logo && root.Image) { logo = new root.Image(); logo.src = LOGO; }
      return logo;
    }
    function withLogo(give, forWorker) {
      const img = logoImage();
      if (!img) return;
      if (!forWorker) { give(img); return; }
      const copy = () => {
        if (!bitmap) {
          const c = doc.createElement("canvas");
          c.width = 1200; c.height = Math.max(1, Math.round(1200 * img.naturalHeight / img.naturalWidth));
          c.getContext("2d").drawImage(img, 0, 0, c.width, c.height);
          bitmap = c;
        }
        root.createImageBitmap(bitmap).then(give, () => {});
      };
      if (img.complete && img.naturalWidth > 0) copy(); else if (img.addEventListener) img.addEventListener("load", copy, { once: true });
    }
    // ---------- the worker the next copy runs in, loaded beforehand: one not yet loaded (or never) means the copy runs here
    let spare = null;
    function hire() {
      if (spare || !root.Worker || !root.createImageBitmap || !canCover()) return;
      try {
        const w = new root.Worker(fresh(WORKER)), one = spare = { w, ready: false };
        w.onmessage = (e) => { if (e.data && e.data.ready) one.ready = true; };
        w.onerror = () => { one.ready = false; };
      } catch (_) {}
    }
    function hired() {
      const one = spare;
      if (!one || !one.ready) { hire(); return null; }
      spare = null;
      setTimeout(hire, 1000);
      return one.w;
    }
    // ---------- how fast the covered picture goes, to the Mac's log while the screen moves: numbers only
    function speed(s, mine) {
      if (s.frames < 12) return;
      const lap = root.GreenroomLaptopPicture && root.GreenroomLaptopPicture.speed ? root.GreenroomLaptopPicture.speed() : null;
      const n = Math.round;
      opts.send({ type: "timing", ms: {}, path: "picture speed (" + (mine ? "worker" : "page") + "): read " + n(s.captured) + ", looked at " + n(s.looked) + ", sent " + n(s.sent) + " a second, capture to sent " + n(s.ms) + " ms (worst " + n(s.worst) + ")"
        + (lap ? ", audience screen painted " + n(lap.painted) + " a second, capture to paint " + n(lap.ms) + " ms (worst " + n(lap.worst) + ")" : "") });
    }
    const page = root.GreenroomHostChatLook.create(doc, (list) => { if (job) job.stats.points = list; });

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
      const worker = hired();
      const j = job = cover(shared, {
        window: surfaceOf(shared) === "window",
        size: () => ({ w: root.innerWidth, h: root.innerHeight }),
        state: () => ({ hidden: hidden(), focused: doc.hasFocus ? doc.hasFocus() : !hidden(), two: !!root.screen && root.screen.isExtended === true,
          place: R.placed(root) ? [root.screenX, root.screenY, root.outerWidth, root.outerHeight].join(",") : "" }),
        free: () => front() && !!root.screen && root.screen.isExtended === true && !onAudience(),
        points: page.points, recoloured: page.recoloured, screens: () => (opts.screens ? opts.screens() || null : null),
        logo: withLogo, speedMs: opts.speedMs,
        speed: (numbers) => { if (job === j) speed(numbers, !!j.stats.worker); },
        note: (info) => { if (job === j) { if (info.came) root.GreenroomHostChatCame = info.came; if (status) status.frame(info); } },
        onState: () => { if (job === j) draw(); },
        onEnded: () => ended(j),
        onFail: (why) => {
          if (job !== j || failed) return;
          console.info("greenroom: the chat could not be kept off the shared screen:", why);
          failed = true; if (status) status.gaveUp(why); draw();   // the words go first
          const go = () => { if (job !== j) return; if (choosing) setTimeout(go, SHUT_MS); else drop(); };
          setTimeout(go, OFF_MS);
        },
      }, blank, worker);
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
    doc.addEventListener("visibilitychange", () => { if (hidden() && job && surfaceOf(shared) !== "window") job.blank(); page.stale(); draw(); if (job) job.tell(); });
    if (root.addEventListener) { const moved = () => { draw(); if (job) job.tell(); }; root.addEventListener("focus", moved); root.addEventListener("blur", moved); }
    hire();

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
