// The audience window (plans/rooms/briefs/day-27-no-bar.md). A window can never be filled by the press that opened it, and a
// window opened straight onto the audience screen shows the browser's bar there. So it opens SMALL, on the laptop, with one
// button. A press (there, or in this tab, handed over) fills the audience screen; only when it is full AND on that screen does
// #stage move in. This tab keeps the share, the connection and every bit of state. Decisions are in rules.js; this moves things.
// `direct` is the fallback for a browser that twice filled the wrong screen: the window is put on that screen.
// Screen access (day 29): the picture moves in ONLY when this window is proven to be off the laptop's screen. With a screen
// list: its own fresh call says it is on the screen wanted. `hand` (no list to trust): they drag it over, and its own `screen`
// and place say so, or they do.
// Taking it off keeps the window where it is, with the logo (`hide`), so putting it back moves nothing. A cable that returns: the
// window is MOVED onto that display with no press (`comeBack`: placing is not full screen), picture at once, bar and all.
// Day 29 (one press): it may also be full BEFORE there is a picture (the Share press), showing only the logo; and a cable that
// comes out leaves it open, small, waiting for the cable.
"use strict";
(function (root) {
  // v2: the site keeps this file for a year; the first one filled and closed by itself
  const URL_PATH = "/present/audience.html?v=2", NAME = "greenroomAudience", FS = "greenroom-fs";
  // opts: { stage, words() -> { title }, picture() (is there a picture to move in), onReady(), onShown(win),
  //         onLeft(byUs), onDropped() (full with no picture, and not by us), onReturned(details) (a second screen is back, told
  //         inside the window's own `screenschange`), onWrong(), onPress(), onClosed(byUs), onChange(), onPlaced() (direct only),
  //         onDenied() (this window was refused the screens), proof(screen) (not the laptop's), verdict(win) (rules.js handVerdict),
  //         held() (they stopped showing) }
  function create(opts) {
    const stage = opts.stage;
    let win = null, shown = false, details = null, home = null, timer = 0, loaded = false, direct = false, target = null, small = null, card = null, miss = 0, leaving = false, filled = false, alone = false;
    let hand = false, spotSaid = "drag", said = false, onLaptop = 0, at = "", asking = 0, filling = false, why = "", learning = null;
    // `placed`: put on the display by moving it, not full. `parked`: stopped showing, left where it is. `mine`: the tab's press
    // No button anywhere: any press or key here fills it, and so does a press on the tab (handed over).
    let placed = false, parked = false;
    const full = () => !!(win && loaded && win.document.fullscreenElement);
    const onTarget = () => { const s = details && details.currentScreen; return !!s && !!target && Math.abs(s.left - target.left) <= 2 && Math.abs(s.top - target.top) <= 2; };
    const proven = () => onTarget() && opts.proof(details.currentScreen);
    // where the window says it is, with no screen list
    const place = (w) => { const s = w.screen || {}; return [s.availLeft, s.availTop, s.width, s.height, w.screenX, w.screenY].join(); };
    // The window's own call, which always ends.
    function askWindow(w) {
      return new Promise((ok, no) => {
        const t = setTimeout(no, root.GreenroomRules.ACCESS_MS);
        try { w.getScreenDetails().then((d) => { clearTimeout(t); ok(d); }, (e) => { clearTimeout(t); no(e); }); } catch (e) { clearTimeout(t); no(e); }
      });
    }
    function denied(w) { if (w !== win) return; details = null; if (!hand) opts.onDenied(); }
    // Proven afresh at the moment of entering: the list in hand may be from before the permission was taken back.
    function enterProven(w) {
      if (asking || !proven()) return;
      asking = 1;
      askWindow(w).then((d) => {
        asking = 0;
        if (w !== win || shown || hand) return;
        details = d;
        if ((direct || placed || parked || w.document.fullscreenElement) && proven() && opts.picture()) { enter(w); opts.onChange(); }
      }, () => { asking = 0; denied(w); });
    }
    function back() {
      if (!shown) return;
      shown = false;
      try { home.appendChild(root.document.adoptNode(stage)); } catch (_) {}
    }
    function drop(byUs) {
      if (!win) return;
      const w = win; win = null; details = null; loaded = false; card = null; leaving = false; filled = false; alone = false; hand = false; asking = 0; said = false; placed = false; parked = false; filling = false; learning = null; clearInterval(timer); clearTimeout(miss); miss = 0;
      back();
      if (byUs) { try { w.close(); } catch (_) {} }
      opts.onClosed(byUs);
    }
    function enter(w) {
      const d = w.document;
      home = stage.parentNode;
      d.body.classList.remove("waiting");
      if (card) card.box.hidden = true;
      d.body.appendChild(d.adoptNode(stage));
      shown = true; parked = false;
      opts.onShown(w);
    }
    // The small window's own page: the logo and one title. No picture of the share, ever.
    // On the audience display, full or not, it is the logo only.
    function words() {
      if (!card || shown) return;
      // on the audience screen: the logo and nothing else
      const there = !!win.document.fullscreenElement || placed || parked || direct, v = there ? { title: "" } : opts.words();
      if (card.title.textContent !== v.title) card.title.textContent = v.title;
      // A room's audience screen with only the logo: the size and place of the "Hide my screen" card.
      const bare = there && !!opts.room && opts.room();
      card.title.hidden = bare;
      card.box.classList.toggle("bare", bare);
    }
    // The facts changed: the words, and the picture moves in if it has just arrived on a screen already filled.
    function refresh() { words(); if (win && !shown && win.document && (direct || hand || placed || parked || win.document.fullscreenElement)) look(); }
    function waiting(w) {
      const d = w.document;
      if (!card) {
        const make = (tag, cls) => { const e = d.createElement(tag); e.className = cls; return e; };
        const box = make("main", "audwait"), logo = make("img", "audlogo"), title = make("h1", "audtitle");
        logo.src = "/logo.svg"; logo.alt = "Greenroom";
        box.appendChild(logo); box.appendChild(title); d.body.appendChild(box);
        card = { box, title };
      }
      d.body.classList.add("waiting");
      card.box.hidden = false;
      words();
    }
    // Always in answer to a press of this window's own (handed over or not), or where the browser needs none.
    function fill(w, handed) {
      if (w !== win || w.document.fullscreenElement || filling) return;
      if (hand) {
        // still on the laptop: not filled, and said so
        if (opts.verdict(w) === "laptop") { onLaptop += 1; spotSaid = "laptop"; words(); opts.onChange(); return; }
        spotSaid = "drag"; said = false;
      }
      const sc = !direct && !hand && details && target ? details.screens.find((s) => Math.abs(s.left - target.left) <= 2 && Math.abs(s.top - target.top) <= 2) : null;
      // some browsers fire no `fullscreenchange`: looked at when the call answers, too
      const no = (e) => { filling = false; if (w !== win) return; why = (e && (e.message || e.name)) || "refused"; if (hand) { onLaptop += 1; opts.onChange(); } else opts.onRefused(handed); };
      filling = true;
      try { const p = w.document.documentElement.requestFullscreen(sc ? { screen: sc } : undefined); if (p && p.then) p.then(() => { filling = false; if (w === win) changed(); }, no); else filling = false; } catch (e) { no(e); }
    }
    // Full or not, and where: what the small window does about it.
    function look() {
      const w = win;
      if (!w || !loaded) return;
      const isFull = !!w.document.fullscreenElement;
      if (placed && !isFull) {
        // by hand there is no list: the window's own screen and place must stay what they were
        const still = hand ? opts.verdict(w) !== "laptop" && place(w) === at : proven();
        if (shown && !still) { rest(w); opts.onLeft(true); } else if (!shown && !hand && opts.picture()) enterProven(w);
        return;
      }
      if (direct) {
        // the browser's list of screens takes full screen away (asked again after it); their Esc on an emptied screen closes it
        if (isFull) filled = true;
        else if (filled) {
          filled = false;
          const byUs = leaving; leaving = false;
          if (!byUs) { if (!shown && opts.held()) { drop(true); return; } opts.onDropped(); }
        }
        if (!shown && opts.picture()) enterProven(w);
        return;
      }
      if (!isFull) {
        if (parked) { if (opts.picture()) enterProven(w); if (!filled) return; }
        // Esc on the screen they had stopped showing on: the window goes
        if (filled && !shown && !leaving && opts.held()) { drop(true); return; }
        clearTimeout(miss); miss = 0;
        const was = shown, had = filled; filled = false;
        if (was || had) {
          const byUs = leaving; leaving = false; parked = false;   // small again: the next press fills it, emptied or not
          back(); waiting(w);
          try { w.resizeTo(small.width, small.height); if (!hand) w.moveTo(small.left, small.top); } catch (_) {}
          if (was) opts.onLeft(byUs); else if (!byUs) opts.onDropped();
        }
        return;
      }
      filled = true; placed = false;
      if (hand) { lookHand(w); return; }
      if (shown) return;
      if (proven()) { clearTimeout(miss); miss = 0; if (opts.picture()) enterProven(w); else words(); }
      else if (!miss) miss = setTimeout(() => {
        miss = 0;
        if (w !== win || shown || hand || !w.document.fullscreenElement || proven()) return;
        try { w.document.exitFullscreen(); } catch (_) {}
        opts.onWrong();
      }, 1500);
    }
    // Full, by hand: in only off the laptop (or on their word), and out as soon as that stops being so.
    function lookHand(w) {
      const v = opts.verdict(w);
      if (shown ? v === "laptop" || place(w) !== at : v === "laptop") {
        if (!shown) { onLaptop += 1; spotSaid = "laptop"; }
        out(w); return;
      }
      if (shown) return;
      if (v === "other" || said) { if (opts.picture()) { at = place(w); enter(w); opts.onChange(); } }
      else if (spotSaid !== "ask") { spotSaid = "ask"; opts.onChange(); }
    }
    // The picture back to the tab, and the window small on the laptop again, with its logo.
    function rest(w) {
      back(); placed = false; parked = false; waiting(w);
      if (small && !hand) { try { w.resizeTo(small.width, small.height); w.moveTo(small.left, small.top); } catch (_) {} }
    }
    // By our own doing: the picture back first, then out of full screen.
    function out(w) {
      said = false; back(); leaving = true;
      if (w.document.fullscreenElement) { try { const p = w.document.exitFullscreen(); if (p && p.then) p.then(() => { if (w === win) changed(); }, () => {}); } catch (_) {} }
      else if (card) waiting(w);
    }
    const changed = () => { look(); opts.onChange(); };
    // Told at once, not after anything: what the browser allows just after a screen change lasts only a moment.
    const screensChanged = () => {
      const lone = !!details && details.screens.length < 2;
      if (alone && !lone) opts.onReturned(details); else if (!lone) opts.onScreens(details);
      alone = lone;
      changed();
    };
    // audience.html has loaded.
    function ready(w) {
      if (w !== win || loaded) { if (w !== win) { try { w.close(); } catch (_) {} } return; }
      loaded = true;
      const d = w.document;
      Array.from(root.document.querySelectorAll('link[rel="stylesheet"]')).forEach((l) => { const c = d.createElement("link"); c.rel = "stylesheet"; c.href = l.href; d.head.appendChild(c); });
      d.addEventListener("fullscreenchange", changed);
      d.addEventListener("visibilitychange", () => opts.onChange());
      w.addEventListener("resize", () => changed());
      w.addEventListener("pagehide", () => { if (w === win) drop(false); });
      w.addEventListener("message", (e) => {
        if (w !== win || e.origin !== root.location.origin || !e.data || e.data.type !== FS) return;
        if (!hand) target = { left: e.data.left, top: e.data.top };
        // just allowed: the screens are read first, or it would fill the laptop's
        if (!hand && !details) learn(w).then(() => { if (details) fill(w, true); }); else fill(w, true);
      });
      // any press or key in the window fills it; Esc out of the bar closes a window that is over there
      // (without the screens it would fill wherever it is, the laptop: not then)
      const own = () => { if (w !== win || parked || w.document.fullscreenElement || (!hand && !details)) return; opts.onPress(); fill(w); };
      w.addEventListener("pointerdown", own);
      w.addEventListener("keydown", (e) => { if (e.key !== "Escape") own(); else if (direct || placed || parked) w.close(); });
      if (!hand) learn(w);
      waiting(w);
      if (direct) opts.onPlaced();
      opts.onChange();
    }
    // The window's own screen list: at its load, and again once the screens are allowed where they were not then.
    function learn(w) {
      if (learning) return learning;
      learning = askWindow(w).then((sd) => {
        learning = null;
        if (w !== win || details || hand) return;
        details = sd;
        try { sd.addEventListener("currentscreenchange", changed); sd.addEventListener("screenschange", screensChanged); } catch (_) {}
        opts.onReady(); changed();
      }, () => { learning = null; denied(w); });
      return learning;
    }
    root.GreenroomAudienceReady = ready;
    return {
      // Inside a press, or nothing opens (unless this site may open windows): false then. o: { screen (the audience screen),
      // direct, hand, place { left, top, width, height } (the small window's) }
      open(features, o) {
        if (win && !win.closed) return true;
        drop(true);
        why = "";
        let w = null;
        direct = !!o.direct; hand = !!o.hand; target = o.screen || null; small = o.place || null; spotSaid = "drag"; onLaptop = 0;
        try { w = root.open(URL_PATH, NAME, features); } catch (_) {}
        if (!w) return false;
        win = w;
        // the events may never come: looked at (nothing is pressed or moved unless the look finds it wrong)
        timer = setInterval(() => { if (win && win.closed) drop(false); else if (hand || filled || shown) look(); }, 500);
        return true;
      },
      // The screen wanted, where the screens changed since it opened (the cable came back).
      aim(sc) { target = sc; },
      // Once more, now that it is on that screen: with a different scale there (Windows) the first size can come out wrong.
      fit(sc) { try { win.moveTo(sc.availLeft, sc.availTop); win.resizeTo(sc.availWidth, sc.availHeight); } catch (_) {} },
      // Where the window says it is; null until it has loaded.
      spot: () => (win && loaded ? { x: win.screenX, y: win.screenY, current: details ? details.currentScreen : null } : null),
      close() { drop(true); },
      // The screen list is not to be trusted any more: the same window carries on by hand. A picture already up stays only
      // where the window itself shows it is off the laptop.
      toHand() {
        if (!win || hand) return;
        const w = win, keep = shown && opts.verdict(w) === "other";
        placed = false; parked = false;
        hand = true; direct = false; details = null; target = null; spotSaid = "drag"; clearTimeout(miss); miss = 0;
        placed = keep && !w.document.fullscreenElement;
        if (keep) at = place(w); else if (shown || w.document.fullscreenElement) out(w);
        words();
      },
      byHand: () => !!win && hand,
      handSpot: () => spotSaid,
      // how often it was asked to fill while still on the laptop, or refused
      tries: () => onLaptop,
      // "Is it on the audience screen?"
      answer(yes) {
        if (!win || !hand) return;
        if (yes) { said = true; look(); } else { onLaptop += 1; spotSaid = "drag"; out(win); }
      },
      // One try with no press, which says nothing when refused. A promise of whether it was granted; null where there is
      // nothing to ask (no window, full already).
      tryFull(at) {
        if (!win || !loaded || (shown && !placed && !direct) || win.document.fullscreenElement) return null;
        const sc = !direct && details && details.screens.find((s) => Math.abs(s.left - at.left) <= 2 && Math.abs(s.top - at.top) <= 2);
        target = { left: at.left, top: at.top };
        const no = (e) => { why = (e && (e.message || e.name)) || "refused"; return false; };
        try { return Promise.resolve(win.document.documentElement.requestFullscreen(sc ? { screen: sc } : undefined)).then(() => true, no); } catch (e) { return Promise.resolve(no(e)); }
      },
      // Taken off: the picture out, the window left where it is.
      hide() { if (!win || !loaded) return; parked = true; if (shown) { back(); waiting(win); } else words(); },
      // Put it back: in at once where the window still is over there.
      show() { if (win) look(); },
      // over there (or full) with no picture: nothing needs pressing in it
      kept: () => !!(win && loaded && !shown && (parked || win.document.fullscreenElement)),
      placed: () => !!win && shown && placed && !win.document.fullscreenElement,
      // The display is back: moved and sized onto it with no press. `find()`: that screen, or null while the displays settle.
      // Looked at for 5 s, moved twice at most. A promise: is the picture up there?
      comeBack(find) {
        if (!win || !loaded || hand) return Promise.resolve(false);
        const w = win;
        let looks = 0, moves = 0;
        return new Promise((done) => {
          const step = () => {
            if (w !== win) return done(false);
            if (shown) return done(true);
            const sc = opts.picture() ? find() : null;
            if (sc) {
              target = { left: sc.left, top: sc.top };
              const over = onTarget() && root.GreenroomRules.windowCovers({ screen: sc, outerWidth: w.outerWidth, outerHeight: w.outerHeight });
              if (over) { placed = true; direct = false; words(); enterProven(w); }
              else if (moves === 0 || (moves === 1 && looks >= 4)) { moves += 1; this.fit(sc); }
            }
            if (++looks > 10) { if (!shown) rest(w); return done(false); }
            setTimeout(step, 500);
          };
          step();
        });
      },
      // open over here or over there, not full: the next press or key fills it
      waits: () => !!(win && loaded && details && !hand && !parked && !leaving && !win.document.fullscreenElement),
      // why the last full screen was refused ("" none)
      why: () => why,
      // full, with the picture or only the logo
      filled: () => !!(win && loaded && win.document.fullscreenElement),
      // out of full screen, by us: the small window again (with or without the picture in it)
      leave() { if (!win || !loaded) return; if (!win.document.fullscreenElement) { if (shown || placed || parked) { direct = false; rest(win); } return; } leaving = true; parked = false; try { const w = win, p = w.document.exitFullscreen(); if (p && p.then) p.then(() => { if (w === win) changed(); }, () => {}); } catch (_) {} },
      refresh,
      // the small window somewhere else, while it is small
      place(p) { small = p; if (win && loaded && !shown && !placed && !parked && !direct && !win.document.fullscreenElement) { try { win.moveTo(p.left, p.top); } catch (_) {} } },
      isOpen: () => !!win,
      showing: () => !!win && shown,
      full: () => shown && full(),
      // Where no press is needed (allowed by the computer's owner).
      fillNow() { if (win && loaded && !shown) fill(win); },
      // Full screen needs a press made after the window is open: this tab hands its press over, with the screen it wants.
      learn() { if (win && loaded && !hand && !details) learn(win); },
      askFull(screen) {
        if (screen) target = screen;
        const t = hand ? { left: 0, top: 0 } : target;
        try { if (win && loaded && t && !win.document.fullscreenElement) win.postMessage({ type: FS, left: t.left, top: t.top }, { targetOrigin: root.location.origin, delegate: "fullscreen" }); } catch (_) {}
      },
      // What the window knows about itself; null until it can say.
      facts() {
        if (!win || !shown || !details || !details.currentScreen) return null;
        const s = details.currentScreen;
        return { screen: s, hidden: win.document.visibilityState === "hidden", full: !!win.document.fullscreenElement, outerWidth: win.outerWidth, outerHeight: win.outerHeight };
      },
    };
  }
  root.GreenroomAudience = { create };
})(window);
