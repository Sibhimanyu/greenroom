// The covered copy itself (hostchat.js): which picture is looked at when, what goes out of it, and the card. It runs in the
// cover's worker (hostchat-worker.js), and on the page where a browser cannot hand a worker the pictures. No page here: what
// the page knows comes through `opts`. No decisions either: hostchat-rules.js has them.
"use strict";
(function (root) {
  // a rest after each picture on a slow computer
  const REST_MS = 20;
  const now = () => performance.now();
  const epoch = () => performance.timeOrigin + now();   // the same clock on the page and in the worker
  const canvas = (w, h) => { const c = new OffscreenCanvas(w, h); return { c, x: c.getContext("2d", { alpha: true, willReadFrequently: false }) }; };

  // The card: white, the logo in the middle, drawn once per size. logo(): an Image or ImageBitmap, or null while it loads.
  function painter(logo) {
    let painted = null, from = null;
    return (x, left, top, w, h, s) => {
      x.fillStyle = "#fff"; x.fillRect(left, top, w, h);
      const img = logo(), iw = img ? img.naturalWidth || img.width : 0, ih = img ? img.naturalHeight || img.height : 0;
      if (!(iw > 0) || img.complete === false) return;
      const wide = Math.round(Math.min(w / 4, 280 * s)), tall = Math.round(wide * ih / iw);
      if (wide < 60 * s || tall >= h / 2) return;
      // drawn once for each size: a card on the move changes size with every picture
      if (!painted || from !== img || painted.c.width !== wide || painted.c.height !== tall) { painted = canvas(wide, tall); painted.x.drawImage(img, 0, 0, wide, tall); from = img; }
      x.drawImage(painted.c, left + Math.round((w - wide) / 2), top + Math.round((h - tall) / 2));
    };
  }

  // env: { R, writer, blank, ask() (a newly captured picture is wanted), opts: { window, free(), state(), points(), size(),
  //        recoloured(), here(W, H), card(x, left, top, w, h, s), note(info), onState(), onFail(why) } }
  function create(env) {
    const R = env.R, opts = env.opts, writer = env.writer;
    let st = R.start(now(), env.blank), latest = null, sent = null, sentAt = 0, stamp = 0, stopped = false, seenAt = 0, words = false, away = false, off = false, where = "", odd = false, hiddenAt = 0, blurAt = 0, readAs = null;
    let held = false;   // nothing new goes out: the last clean picture again and again
    let carded = false, lookedAt = -1e9, main = null, pace = R.paceStart(), startedAt = -1e9, doneAt = -1e9, wait = 0, last4 = null, fullAt = -1e9, noted = null;
    let unsaid = false;   // words taken off here, the page not yet known to have taken them off: counted as still there
    const stats = { frames: 0, sent: 0, ms: [], search: 0, action: "", level: 0 };
    // how fast, since last asked: pictures captured, looked at and sent new, and from capture to sent
    const came = new WeakMap();   // picture -> when it came
    let count = { captured: 0, looked: 0, sent: 0, sum: 0, worst: 0, at: now() }, fresher = null, sentCame = 0;
    const find = root.GreenroomHostChatFind.create(R, stats);

    function emit(src) {
      // never a queue: a slow reader loses frames, it does not get old ones late
      if (writer.desiredSize !== null && writer.desiredSize <= 0) return;
      if (held && src !== sent) return;
      stamp = Math.max(stamp + 1000, Math.round(now() * 1000));
      const f = new root.VideoFrame(src, { timestamp: stamp });
      try { if (sent) sent.close(); } catch (_) {}
      sent = f.clone(); sentAt = now(); stats.sent++;
      if (src !== sent && fresher !== null) { const ms = epoch() - fresher; sentCame = fresher; fresher = null; count.sent++; count.sum += ms; if (ms > count.worst) count.worst = ms; }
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
      if (unsaid) st = Object.assign({}, st, { spoke: true });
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
      count.looked++;
      fresher = fresh && came.has(frame) ? came.get(frame) : null;
      if (fresher !== null) came.delete(frame);
      try {
        whole = handle(frame, fresh);
      } catch (e) { console.info("greenroom: chat cover failed", e && e.message); opts.onFail("error " + ((e && e.name) || "")); return; }
      const t1 = doneAt = now(), ms = t1 - t0;
      if (stats.ms.push(ms) > 600) stats.ms.shift();
      pace = R.pace(pace, ms, whole, t1); stats.level = pace.level;
      if (opts.note) opts.note(Object.assign(noted, { ms, step: pace.level, came: sentCame }));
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
    return {
      stats,
      get words() { return words; }, get away() { return away; }, get off() { return off; }, get seen() { return st.seen; },
      get odd() { return odd; }, get carded() { return carded; },
      // a newly captured picture: ours to close from here
      take(f) {
        if (stopped) { f.close(); return; }
        stats.frames++; count.captured++; came.set(f, epoch()); seenAt = now();
        try { if (latest) latest.close(); } catch (_) {}
        latest = f;
        next();
      },
      // ten times a second: a still screen sends no frames, the newest one is looked at again, so waiting times end
      tick() {
        if (stopped) return;
        if (latest && !wait && now() - seenAt >= 90 && now() - doneAt >= 90 && now() >= until()) process(latest, false);   // counted from when we finished, or ticks pile up behind a slow picture
        // a still picture: a new one is asked for before the page is taken to be off it
        if (st.quiet !== null && now() - st.quiet >= R.AWAY_MS && now() - seenAt >= 200) env.ask();
      },
      still(on) {
        if (held === on) return;
        held = on;
        // pictures taken while held may show the file window: a new one is asked for
        if (!on) { try { if (latest) latest.close(); } catch (_) {} latest = null; env.ask(); }
      },
      // the words were just taken off by the page itself (it was hidden). Where the page was is kept.
      blank() { st = Object.assign({}, st, { phase: "blank", since: now(), front: null, quiet: null, spoke: false, offAt: st.spoke ? now() : st.offAt }); words = away = off = false; },
      // the page has taken the words off (worker only): the wait for them to leave the capture starts now
      unsaid(on) { unsaid = on; },
      // since the last call: per second, and from capture to sent in ms
      speed() {
        const t = now(), s = Math.max(0.001, (t - count.at) / 1000), c = count;
        count = { captured: 0, looked: 0, sent: 0, sum: 0, worst: 0, at: t };
        return { frames: c.captured, captured: c.captured / s, looked: c.looked / s, sent: c.sent / s, ms: c.sent ? c.sum / c.sent : 0, worst: c.worst };
      },
      stop() {
        stopped = true;
        clearTimeout(wait);
        try { if (latest) latest.close(); if (sent) sent.close(); } catch (_) {}
        latest = sent = null;
        try { writer.close().catch(() => {}); } catch (_) {}
      },
    };
  }

  root.GreenroomHostChatCore = { create, painter };
})(typeof window !== "undefined" ? window : globalThis);
