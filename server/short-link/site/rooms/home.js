// /rooms/: what is open now, the code boxes, your rooms and your recordings. #rooms and #recordings are the whole lists,
// #find=… what a search found.
"use strict";
(function () {
  const R = window.RoomsRules, C = window.RoomsCards, S = window.RoomsShell, app = document.getElementById("app");
  window.RoomsNet.start((net) => {
    const el = net.el;
    const kind = () => (location.hash ? "list" : "home");
    let me = null, home = null, homeAt = 0, problem = "", drawn = "", loading = false, again = false;
    let cards = null, cat = null, links = null, library = null, trashed = 0, cardsDown = false, recsDown = false, copied = "", term = "", head = null, main = null, join = null;

    // Where a sign-in was headed, when it is somewhere else than here. It is used up only once somebody is signed in.
    const Si = window.GreenroomSignin;
    const onward = (n) => (n && !/^\/(((app|rooms)\/)?(index\.html)?)([?#]|$)/.test(n) ? n : "");
    const next = () => onward(Si.peek(location.search));
    // On the way somewhere else: the mark alone, never a glimpse of Your rooms.
    if (next()) app.replaceChildren(window.GrLoad.mark());
    else S.boot(el, app, location.hash === "#rooms" || location.hash === "#recordings" ? location.hash.slice(1) : "home", kind());

    async function start() {
      me = await Si.sure(() => net.me(), (a) => !a.signedIn && !a.error);
      if (me.error) { down(); return setTimeout(start, 8000); }
      if (!me.signedIn) return signin();
      const to = onward(Si.takeNext(location.search));
      if (to) return location.replace(to);
      draw();
      await load();
      net.changes(load);
      setInterval(() => { if (!document.hidden) load(); }, 20000);
      document.addEventListener("visibilitychange", () => { if (document.hidden) return timing(false); draw(); load(); });   // back: one refresh at once
      setInterval(look, 4000);   // a room just opened or closed on the Mac
    }

    async function look() {
      if (problem && !document.hidden) return load();
      if (document.hidden || loading || !home) return;
      const a = await net.look();
      if (a.status === 200 && R.openSig(a.body.open) !== R.openSig(home.open)) load();
    }

    async function load() {
      if (loading) { again = true; return; }
      loading = true;
      const past = where().page === "recordings" || where().page === "find";
      const [a, c, k, n, l, t] = await Promise.all([net.home(), net.cards(), cat || net.catalogue(), net.names(), past ? net.library() : null, past ? net.trashed() : null]);
      // The quiet line to Recently deleted is there only when something is in it.
      if (t && t.status === 200 && Array.isArray(t.body.sessions)) trashed = t.body.sessions.length;
      loading = false;
      if (l && l.status === 200 && Array.isArray(l.body.sessions)) library = l.body.sessions;
      cat = k;
      if (c.status === 200 && Array.isArray(c.body.cards)) cards = c.body.cards;
      cardsDown = !cards;
      recsDown = past && !library;
      if (n.status === 200 && Array.isArray(n.body.names)) links = n.body;
      if (a.status === 401) return signin();
      // What was on the page stays when it cannot be read again, under one line.
      if (a.status === 200) { home = a.body; homeAt = Date.now(); }
      const lost = (x) => !!x && x.status !== 200;
      problem = lost(a) || (lost(c) && !!cards) || (lost(l) && !!library) ? "Can\u2019t reach Greenroom. Trying again." : "";
      draw();
      if (again) { again = false; load(); }
    }

    // The recording's time is the only thing here that moves by itself: a beat only while one is on the page and seen.
    let beat = 0;
    function timing(on) {
      if (on && !beat) beat = setInterval(draw, 1000);
      else if (!on && beat) { clearInterval(beat); beat = 0; }
    }

    const down = () => { timing(false); drawn = ""; head = null; S.arrived(); app.replaceChildren(S.full(el, "empty-room", el("h1", {}, "Can\u2019t reach Greenroom"), el("p", {}, "Check your connection. This page tries again by itself."))); };
    async function signin() {
      timing(false); drawn = ""; head = null; S.arrived();
      app.replaceChildren(S.full(el, "speaker", el("h1", {}, "Sign in"), el("p", {}, "Use the account that is on your Mac."), el("div", { class: "box" }, el("div", { id: "signinBox", class: "signin" }))));
      try { await net.signin("signinBox", next() || "/rooms/"); } catch (_) { app.querySelector("main").append(el("p", {}, "Couldn\u2019t load the sign-in form. Check your connection.")); }
    }

    // ---------- the pieces
    // The link a room gives out, if it has one.
    const linkOf = (saved) => { const n = links && (links.names || []).find((x) => x.room === saved && x.current); return n ? links.base + n.name : ""; };
    async function copy(link) {
      try { await navigator.clipboard.writeText(link); copied = link; } catch (_) { copied = ""; window.GrMenu.copy(link); }
      draw();
      setTimeout(() => { copied = ""; draw(); }, 2500);
    }

    const byId = () => new Map((cards || []).map((c) => [c.room, C.card(c.card)]));
    const photoFor = (saved, id) => R.photo(saved || id, (byId().get(saved) || {}).fields);

    function hero(v) {
      const raw = (home.open || [])[0], first = v.open[0];
      if (!first) {
        const g = R.greeting(new Date().getHours()), name = R.first(me);
        return S.photo(el, "section", g.photo, { class: "live" }, el("h1", {}, g.words + (name ? ", " + name : "")),
          el("p", {}, "Open a room on your Mac and it shows here."), el("div", { class: "row" }, el("a", { class: "pill white", href: "/rooms/setup/#new" }, "New room")));
      }
      const link = raw.saved ? linkOf(raw.saved) : "";
      return S.photo(el, "section", "speaker", { class: "live" },
        first.recording && el("span", { class: "tag glass" }, el("i", { class: "dot", "aria-hidden": "true" }), first.recording),
        el("h1", {}, first.title, " ", el("br"), "is open"), el("p", {}, first.line.replace("On your Mac. ", "On your Mac, with ").replace(" in the room.", ".")),
        el("div", { class: "row" }, el("a", { class: "pill white", href: first.href, "data-key": "control" }, "Control this room"),
          link && el("button", { type: "button", class: "pill glass", "data-key": "copy", onclick: () => copy(link) }, copied === link ? "Copied" : "Copy link")));
    }

    // Six boxes. The code is checked as on the front page, in the same words (code.js).
    function joining() {
      if (join) return join;
      const boxes = [], said = el("p", { class: "said", role: "alert", hidden: true });
      const code = () => boxes.map((b) => b.value).join("");
      const say = (words, wait) => { said.textContent = words; said.className = wait ? "said wait" : "said"; said.hidden = false; };
      let looking = "";
      const go = () => {
        const Code = window.RoomsCode, asked = code();
        if (problem || looking === asked) return;
        if (asked.length !== 6) { say(Code.SHORT); return (boxes[asked.length] || boxes[0]).focus(); }
        looking = asked; say("Checking\u2026", true);
        Code.check(asked).then((a) => {
          looking = "";
          if (code() !== asked) return;
          if (a.error) return say(a.error);
          said.hidden = true;
          // A helper code has its own page; a session's code goes on from the front page.
          location.assign(a.helper ? "/rooms/control/#helper=" + asked : "/?c=" + asked);
        });
      };
      const fill = (text, from) => {
        const digits = text.replace(/\D/g, "").slice(0, 6 - from);
        for (let k = 0; k < digits.length; k++) boxes[from + k].value = digits[k];
        boxes[Math.min(from + digits.length, 5)].focus();
        if (code().length === 6) go();
      };
      for (let i = 0; i < 6; i++) {
        const b = el("input", { type: "text", inputmode: "numeric", autocomplete: i ? "off" : "one-time-code", "aria-label": "Digit " + (i + 1), "data-key": "digit" + i });
        b.addEventListener("input", () => { const v = b.value.replace(/\D/g, ""); b.value = ""; said.hidden = true; if (v) fill(v, i); });
        b.addEventListener("keydown", (e) => { if (e.key === "Backspace" && !b.value && i) { e.preventDefault(); boxes[i - 1].value = ""; boxes[i - 1].focus(); } });
        b.addEventListener("focus", () => b.select());
        boxes.push(b);
      }
      join = el("form", { class: "join", "aria-label": "Join a room" }, el("h2", {}, "Join a room"), el("p", {}, "Type the six-digit code on the screen."), said,
        el("div", { class: "boxes" }, boxes), el("button", { type: "submit", class: "pill" }, "Continue"));
      join.addEventListener("submit", (e) => { e.preventDefault(); go(); });
      return join;
    }

    // Every room as a card: the open ones first. `control` is where an open one leads.
    function roomList(v) {
      const open = new Map(), extra = [];
      (home.open || []).forEach((r, i) => {
        const at = { href: v.open[i].href, saved: r.saved, title: v.open[i].title, id: String(r.saved || r.id || r.here) };
        if (r.saved && byId().has(r.saved)) open.set(r.saved, at); else extra.push(at);
      });
      const all = C.rooms(cards, extra, cat).map((c) => ({ id: c.id, title: c.title, line: C.blurb(byId().get(c.id), cat), href: c.href, open: false, photo: photoFor(c.id) }));
      const listed = new Set(all.map((c) => c.id));
      const top = [];
      for (const r of open.values()) {
        const card = byId().get(r.saved);
        if (listed.has(r.saved)) all.splice(all.findIndex((c) => c.id === r.saved), 1);
        top.push({ id: r.saved, title: r.title, line: C.blurb(card, cat), href: r.href, open: true, photo: photoFor(r.saved) });
      }
      // Open rooms this page has no card for: still shown.
      const list = top.concat(extra.map((r) => ({ id: r.id, title: r.title, line: "On your Mac", href: r.href, open: true, photo: photoFor(r.saved, r.id) })), all);
      // Your own room first, open or not.
      return list.sort((a, b) => C.personal(byId().get(b.id)) - C.personal(byId().get(a.id)));
    }

    const roomCard = (r) => S.photo(el, "a", r.photo, { class: "room", href: r.href }, r.open && el("span", { class: "chip glass" }, r.chip || "Open now"), el("h3", {}, r.title), r.line && el("p", {}, r.line));
    const newCard = () => el("a", { class: "room new", href: "/rooms/setup/#new" }, el("span", { class: "plus" }, S.icon("plus")), el("div", {}, el("h3", {}, "New room"), el("p", {}, "Set it up here, open it on your Mac")));

    // The whole list also has what was recorded outside a room, and what others shared.
    function recordingList(v) {
      const all = (where().page === "recordings" || term) && library;
      const raw = new Map((all || (home && home.recordings) || []).map((s) => [String(s.id), s]));
      return (all ? R.recordings(all, Date.now()) : v.recordings).map((r) => {
        const s = raw.get(r.id) || {};
        return { id: r.id, title: r.title, href: r.href, thumb: r.thumb || R.picture(R.photo(r.id)), when: R.day(s.started, Date.now()), length: R.length(s.ended - s.started) };
      });
    }
    const recCard = (r) => el("a", { class: "rec", href: r.href }, el("span", { class: "thumb" }, el("img", { src: r.thumb, alt: "", loading: "lazy", width: 320, height: 180 }), el("b", {}, r.length)), el("h3", {}, r.title), el("p", {}, r.when));

    const section = (title, more, body, note) => el("section", {}, el("div", { class: "sec" }, el("h2", {}, title), more), body, note && el("p", { class: "note" }, note));
    const seeAll = (n, hash) => el("a", { class: "more", href: "/rooms/#" + hash }, "See all " + n);
    const where = () => { const m = /^#(rooms|recordings|find)(?:=(.*))?$/.exec(location.hash); return m ? { page: m[1], term: decodeSafe(m[2]) } : { page: "home", term: "" }; };
    const decodeSafe = (t) => { try { return decodeURIComponent(t || ""); } catch (_) { return ""; } };

    function body(v) {
      const at = where(), rooms = roomList(v), recs = recordingList(v);
      // A list that could not be read is never called empty.
      const noRooms = cardsDown ? "Can\u2019t load your rooms. Trying again." : !rooms.length && C.NO_ROOMS;
      const noRecs = recsDown && at.page === "recordings" ? "Can\u2019t load your recordings. Trying again." : !recs.length && "No recordings yet.";
      const helping = v.helping.map((h) => ({ id: h.id, title: h.title, line: h.line, href: h.href, open: true, chip: h.recording || "You help here", photo: R.photo(h.id) }));
      const has = (x) => x.title.toLowerCase().includes(term.trim().toLowerCase());
      if (term.trim()) {
        const a = rooms.concat(helping).filter(has), b = recs.filter(has);
        return [a.length > 0 && section("Rooms", null, el("div", { class: "rooms" }, a.map(roomCard))), b.length > 0 && section("Recordings", null, el("div", { class: "recs" }, b.map(recCard))),
          !a.length && !b.length && section("Nothing found", null, null, "No room or recording is called that.")];
      }
      if (at.page === "rooms") return [section("Your rooms", null, el("div", { class: "rooms" }, rooms.map(roomCard), newCard()), noRooms),
        helping.length > 0 && section("Rooms you help in", null, el("div", { class: "rooms" }, helping.map(roomCard)))];
      if (at.page === "recordings") return [section("Recordings", null, el("div", { class: "recs" }, recs.map(recCard)), noRecs),
        trashed > 0 && el("a", { class: "deleted-line", href: "/rooms/deleted/" }, "Recently deleted")];
      return [el("div", { class: "hero" }, hero(v), joining()),
        (cards || cardsDown) && section("Your rooms", rooms.length > 3 && seeAll(rooms.length, "rooms"), el("div", { class: "rooms" }, rooms.slice(0, 3).map(roomCard), newCard()), noRooms),
        helping.length > 0 && section("Rooms you help in", null, el("div", { class: "rooms" }, helping.map(roomCard))),
        section("Recordings", el("a", { class: "more", href: "/rooms/#recordings" }, "All recordings"), el("div", { class: "recs" }, recs.slice(0, 4).map(recCard)), !recs.length && "No recordings yet.")];
    }

    // The search is in the address, so a reload keeps it; cleared, the address is the list it was typed over.
    let under = "";
    function find(t) {
      if (where().page !== "find") under = location.hash;
      term = t;
      history.replaceState(null, "", t ? "#find=" + encodeURIComponent(t) : location.pathname + under);
      draw();
    }

    function draw() {
      if (!me || !me.signedIn) return;
      if (!head) {
        window.GrLoad.ready();
        term = where().page === "find" ? where().term : term;
        head = S.header(el, { on: "home", who: me, signOut: () => net.signOut(), term, find });
        main = el("main", { class: "page" });
        app.replaceChildren(head, main);
      }
      head.on(where().page === "find" || term ? "" : where().page);
      const v = R.homeView(home, home && home.recordings, Date.now(), homeAt);
      // The recording time ticks by itself, so the rest of the page is not rebuilt under the hand.
      const sig = JSON.stringify([library, trashed, cardsDown, recsDown, v.open.map((o) => Object.assign({}, o, { recording: !!o.recording })), v.helping.map((h) => h.id), v.recordings, cards, links, problem, !!home, !!cat, copied, term, location.hash, new Date().getHours()]);
      S.measure(main);
      const tag = main.querySelector(".tag"), time = v.open[0] ? v.open[0].recording : "";
      if (tag && time && tag.lastChild.textContent !== time) tag.lastChild.textContent = time;
      if (sig === drawn) return timing(!!tag && /^Recording /.test(time) && !document.hidden);
      drawn = sig;
      const focus = document.activeElement && main.contains(document.activeElement) && (document.activeElement.getAttribute("data-key") || document.activeElement.getAttribute("href"));
      main.replaceChildren(...[problem && el("p", { class: "bad", role: "status" }, problem), ...(home ? body(v) : [!problem && S.ghost(el, kind())])].flat().filter(Boolean));
      if (home) S.arrived();
      // Nothing that needs the service is offered while it cannot be reached; the page's own lists (#) still work.
      if (problem && home) {
        for (const x of main.querySelectorAll("a.room.new, .hero a.pill")) x.remove();
        for (const x of main.querySelectorAll('a[href]:not([href^="/rooms/#"])')) x.removeAttribute("href");
      }
      if (join) join.querySelector("button").disabled = !!problem;
      S.measure(main);
      if (focus) { const a = main.querySelector('[data-key="' + CSS.escape(focus) + '"], a[href="' + focus + '"]'); if (a) a.focus({ preventScroll: true }); }
      timing(!!main.querySelector(".tag") && /^Recording /.test(time) && !document.hidden);
    }
    addEventListener("hashchange", () => { if (where().page === "recordings") load(); term = where().term; if (head) head.querySelector('input[type="search"]').value = term; draw(); scrollTo(0, 0); });
    start();
  });
})();
