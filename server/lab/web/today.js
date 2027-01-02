// "/", Today (docs/specs/lab-admin.md LA13, LA14). One's own bookings and recordings, and the sessions running now. Somebody who books sees
// today's laptop with its hours; the owner and admins of a lab see who has booked today there, and start from Admin, Laptops.
// Data: GET /api/labs, /api/labs/live, /api/labs/<place>/mine, /api/labs/<place>/calendar, /api/lab/sessions.
"use strict";
(function () {
  const S = window.GreenroomSignin, R = window.AppRules, Sh = window.GreenroomShell, L = window.LabRules, U = window.LabUI, el = S.el;
  const askHref = (place) => "/request/?place=" + U.enc(place);
  const admin = (lab) => lab.role === "owner" || lab.role === "admin";

  async function start() {
    const ctx = await Sh.boot({ page: "home", title: "Today", nav: "today" });
    const c = ctx.content;
    c.classList.add("lb-page");
    let labs = ctx.labs, offers = (ctx.data && ctx.data.offers) || [], mine = {}, booked = {}, sessions = null, live = [], error = ctx.labsError, said = "";

    async function load() {
      const r = await U.call(ctx.me, "", "GET");
      if (r.status !== 200) { error = r; if (!labs.length) draw(); return; }
      error = null; labs = r.body.labs || []; offers = r.body.offers || [];
      await details(); draw();
    }
    async function details() {
      const [running, ...got] = await Promise.all([U.api("/live"), ...labs.map((l) => U.api("/" + U.enc(l.place) + "/mine"))]);
      live = running.status === 200 ? running.body.sessions || [] : [];
      mine = {};
      got.forEach((r, i) => { mine[labs[i].place] = r.status === 200 ? r.body.requests || [] : null; });
      const run = labs.filter(admin);
      const weeks = await Promise.all(run.map((l) => U.api("/" + U.enc(l.place) + "/calendar?from=" + L.dayStart(Date.now()))));
      booked = {};
      weeks.forEach((r, i) => { booked[run[i].place] = r.status === 200 ? r.body.bookings || [] : null; });
      if (labs.length) sessions = await recorded();
      ctx.bar.setLab(labs.length === 1 ? labs[0].name : "");
    }

    // Mine, with those still only on their laptop (LW12: from the moment one stops). null: they could not be read.
    async function recorded() {
      const r = await S.api("/api/lab/sessions");
      if (r.status !== 200) return null;
      const waiting = (r.body.waiting || []).map((x) => Object.assign({ length: x.ended > x.started ? (x.ended - x.started) / 1000 : 0 }, x));
      return (r.body.sessions || []).filter((x) => x.mine).concat(waiting);
    }
    const latest = () => [...(sessions || [])].sort((a, b) => b.started - a.started).slice(0, 3);

    // While one of the three is on its way, only that part of the page is read again, as the Recordings list does.
    let timer = 0;
    function follow() {
      clearTimeout(timer);
      const onWay = latest().filter((s) => s.upload);
      if (!onWay.length) return;
      timer = setTimeout(async () => {
        if (document.hidden) return;   // coming back reads the whole page
        const before = JSON.stringify(shown()), got = await recorded();
        if (got) sessions = got;
        const old = c.querySelector('section[aria-label="My recordings"]');
        if (old && before !== JSON.stringify(shown())) {
          const focused = old.contains(document.activeElement) ? document.activeElement.getAttribute("href") : null, made = recordings(Date.now());
          old.replaceWith(made);
          const again = focused && made.querySelector('a[href="' + focused + '"]');
          if (again) again.focus({ preventScroll: true });
        }
        follow();
      }, onWay.some((s) => window.LabUpload.moving(s.upload)) ? 5000 : 30000);
    }
    const shown = () => latest().map((s) => [s.id, s.title, !!s.upload && words(s, Date.now()).title]);

    // ---- an admin or the owner role waiting for my yes
    function offerCard(o) {
      const what = o.role === "owner" ? "take over " + o.name + " as its owner" : "become an admin of " + o.name;
      const answer = async (path) => {
        const r = await U.call(ctx.me, "/" + U.enc(o.place) + "/" + path, "POST", {});
        if (r.status === 404) return { gone: true };
        return { r };
      };
      const yes = U.btn("Accept", "primary", async (b) => {
        b.disabled = true;
        const a = await answer("accept");
        if (a.r && a.r.status !== 200) { b.disabled = false; return Sh.toast(U.why(a.r), true); }
        Sh.toast(a.gone ? "That offer was taken back." : o.role === "owner" ? "You are now the owner." : "You are now an admin.");
        location.reload();
      });
      const no = U.btn("Say no", "white", (b) => U.confirm({
        title: "Say no to this?", words: (o.by ? o.by : "Somebody") + " asked you to " + what + ". They would have to ask again.", yes: "Say no", opener: b,
        run: async () => { const a = await answer("refuse"); if (a.r && a.r.status !== 200) return U.why(a.r); Sh.toast(a.gone ? "That offer was already taken back." : "You said no."); await load(); return ""; },
      }));
      return el("section", { class: "lb-card lb-offer", "aria-label": "An offer for you" }, el("p", null, (o.by || "Somebody") + " asks you to " + what + "."), el("div", { class: "lb-actions" }, yes, no));
    }

    const heldRows = (lab) => (mine[lab.place] || []).flatMap((q) => q.rows.filter((r) => r.state === "held").map((r) => Object.assign({}, r, { request: q.request })));
    // Cancel is for one booking (`row`); a request still waiting is cancelled whole.
    function cancelRequest(lab, q, cls, row) {
      const rows = row ? [row] : q.rows, held = !!row || q.rows.some((r) => r.state === "held");
      const names = L.list(L.laptopNames(rows)), when = L.dateRange(rows.map((r) => r.starts)) + ", " + L.hoursLabel(rows);
      const running = !!row && row.starts <= Date.now();
      return U.btn(held ? "Cancel booking" : "Cancel request", cls, (b) => U.confirm({
        title: held ? "Cancel this booking?" : "Cancel your request?", words: names + ", " + when + ". " + (running ? "It is running now, so you lose the laptop at once." : held ? "Only this one time is cancelled, and somebody else can then book it." : "All of it is cancelled. The admins will no longer see it."),
        yes: held ? "Cancel booking" : "Cancel request", opener: b,
        run: async () => {
          const r = await U.call(ctx.me, "/" + U.enc(lab.place) + "/requests/" + U.enc(q.request), "DELETE", row ? { booking: row.booking } : undefined);
          if (r.status !== 200 && r.status !== 404) return U.why(r);
          Sh.toast(r.status === 404 ? "That was already cancelled or over." : "Cancelled."); await load(); return "";
        },
      }), { "aria-label": "Cancel " + names + ", " + when });
    }

    // ---- the big card (LA13): my laptop today, its hours, and what can be done with it now
    function lead(title, sub, tag, action, box) {
      return el("section", { class: "lb-card lb-lead", "aria-label": box ? "My laptop today" : "Today" }, box ? U.laptopBox() : null,
        el("div", { class: "w" }, el("h2", null, title), el("p", { class: "lb-muted" }, sub)), tag || null, action.length ? el("div", { class: "acts" }, ...action) : null);
    }
    function laptopCard(lab, card, several) {
      const r = card.row, p = lab.laptops.find((x) => x.laptop === r.laptop) || { laptop: r.laptop, name: r.laptopName, state: "not_ready" };
      const needs = p.asleep ? L.asleep(p.name) : L.needs(p.missing), battery = p.onBattery ? " " + L.ON_BATTERY : "", where = several ? lab.name + ". " : "";
      if (!card.running) {
        const q = (mine[lab.place] || []).find((x) => x.request === r.request);
        return lead(p.name, where + L.time(r.starts) + " to " + L.end(r.ends) + ". You can start at " + L.time(r.starts) + "." + (needs ? " " + needs + "." : "") + battery,
          U.tag("Booked", "g"), q ? [cancelRequest(lab, q, "white", r)] : [], true);
      }
      // Already in my own session: that is opened from "Live now".
      const busy = live.some((s) => s.role === "host" && s.lab === lab.name && (s.laptops || []).includes(p.name));
      const wrong = needs || (p.state === "not_ready" ? "Not heard" : "");
      const tag = busy ? U.tag("In a session", "r") : wrong ? U.tag(p.asleep ? "Asleep" : wrong, "off", "amber") : U.tag("Ready", "g");
      const start = !busy && !wrong && p.allowed ? [U.link("Start session", "/live/?place=" + U.enc(lab.place) + "&laptop=" + U.enc(p.laptop), "primary")] : [];
      const mineNow = (mine[lab.place] || []).find((x) => x.request === r.request);
      return lead(p.name, where + "Yours until " + L.end(r.ends) + (p.asleep ? ". " + L.asleep(p.name) + "." : battery ? "." + battery : ""), tag, start.concat(mineNow ? [cancelRequest(lab, mineNow, "white", r)] : []), true);
    }
    function nothing(labs, next) {
      const ask = labs.filter((l) => l.laptops.length);
      const sub = !ask.length ? "There are no laptops to ask for yet."
        : next ? "Next: " + next.laptopName + ", " + L.day(next.starts) + ", " + L.time(next.starts) + " to " + L.end(next.ends) + "." : "Book a laptop to run a test.";
      return lead("Nothing booked today", sub, null, ask.map((l) => U.link(ask.length > 1 ? "Book a laptop in " + l.name : "Book a laptop", askHref(l.place), "primary")), false);
    }

    // ---- for the owner and admins: who has booked today
    function bookedToday(lab, several, now) {
      const name = (id) => (lab.laptops.find((p) => p.laptop === id) || {}).name || "a laptop";
      const rows = booked[lab.place] && L.bookedToday(booked[lab.place], now);
      const head = several ? "Booked today in " + lab.name : "Booked today";
      return el("section", { class: "lb-block", "aria-label": head },
        el("div", { class: "lb-blockhead" }, el("h3", null, head), U.link("Open laptops", "/admin/?place=" + U.enc(lab.place) + "&tab=laptops", "soft small")),
        !rows ? el("p", { class: "lb-muted" }, "Couldn’t read the bookings. Reload to try again.")
          : !rows.length ? el("p", { class: "lb-muted" }, "Nobody has booked a laptop today.")
          : el("ul", { class: "lb-rows" }, ...rows.map((b) => el("li", { class: "lb-row lb-book" },
            U.named(b.name || b.email, name(b.laptop)), el("span", { class: "lb-sub" }, L.time(b.starts) + " to " + L.end(b.ends))))));
    }
    // Everything of mine that the cards above do not already show, so that it can be cancelled.
    function bookings(lab, several, cards) {
      if (mine[lab.place] === null) return el("p", { class: "lb-block lb-muted" }, "Couldn’t read your bookings. Reload to try again.");
      // One line for each booking; a request that waits or was declined is one line.
      const list = (mine[lab.place] || []).flatMap((q) => {
        const held = q.rows.filter((r) => r.state === "held"), rest = q.rows.filter((r) => r.state !== "held");
        return held.filter((r) => !cards.some((c) => c.row.booking === r.booking)).map((r) => ({ q, rows: [r], row: r })).concat(rest.length ? [{ q, rows: rest }] : []);
      });
      if (!list.length) return null;
      const head = several ? "My bookings in " + lab.name : "My bookings";
      return el("section", { class: "lb-block", "aria-label": head }, el("h3", null, head),
        el("ul", { class: "lb-rows" }, ...list.map(({ q, rows, row }) => {
          const states = new Set(rows.map((r) => r.state));
          const tag = states.has("asked") ? U.tag("Waiting", "a", "amber") : states.has("held") ? U.tag("Booked", "g") : U.tag("Declined", "r", "bad");
          const names = L.list(L.laptopNames(rows)), when = L.dateRange(rows.map((r) => r.starts)) + ", " + L.hoursLabel(rows);
          const cancel = states.has("asked") || states.has("held") ? cancelRequest(lab, q, "white small", row) : null;
          const by = L.scheduledBy(rows.find((r) => r.scheduledBy));
          const named = U.named(names, when);
          if (by) named.append(el("p", { class: "lb-sub" }, by));
          return el("li", { class: "lb-row lb-book" }, named, tag, el("div", { class: "acts" }, cancel));
        })));
    }
    // Sessions I am in that are running now: mine to host or invited to.
    function liveNow() {
      if (!live.length) return null;
      return el("section", { class: "lb-block", "aria-label": "Live now" }, el("h3", null, "Live now"),
        el("ul", { class: "lb-rows" }, ...live.map((s) => el("li", { class: "lb-row lb-book" },
          U.named(s.name, [s.lab, "hosted by " + (s.host || "somebody"), (s.laptops || []).join(", ")].filter(Boolean).join(" · ")),
          U.tag(s.role === "host" ? "You host" : s.role === "operator" ? "Operator" : "Moderator", "g"),
          el("div", { class: "acts" }, U.link("Open", "/live/?id=" + U.enc(s.session), "white small"))))));
    }
    function recordings(now) {
      const list = latest();
      return el("section", { class: "lb-block", "aria-label": "My recordings" },
        el("div", { class: "lb-blockhead" }, el("h3", null, "My recordings"), sessions && sessions.length ? el("a", { class: "lb-plain", href: "/recordings/" }, "All recordings") : null),
        sessions === null ? el("p", { class: "lb-muted" }, "Couldn’t read your recordings. Reload to try again.")
          : !list.length ? el("p", { class: "lb-muted" }, "Recordings of your sessions show here.")
          : el("ul", { class: "lb-recs" }, ...list.map((s) => {
            // One that is still only on its laptop has no page of its own: its row in Recordings is where it can be deleted.
            const waiting = s.mine === undefined;
            // Where the picture will be, the Mac card's words.
            const coming = s.upload ? (s.upload.state === "uploading" && !s.upload.offline && !s.upload.removed ? (s.device ? "Coming from " + s.device : "Coming soon") : "The picture comes with the upload") : "";
            const th = el("div", { class: "th" }, coming ? el("b", null, coming) : U.icon("film"));
            const src = !s.upload && L.thumb(s);
            if (src) { const img = el("img", { alt: "", loading: "lazy", src }); img.addEventListener("error", () => img.remove()); th.append(img); }
            if (L.length(s)) th.append(el("em", null, L.length(s)));
            return el("li", null, el("a", { href: waiting ? "/recordings/" : "/session/?id=" + U.enc(s.id) }, th, el("span", { class: "lb-name" }, s.title), el("span", { class: "lb-sub" }, L.recLine(s, now)),
              s.upload ? uploading(s, now) : null));
          })));
    }
    // The state, in the words of its row in Recordings, with the bar once a piece has arrived.
    const words = (s, now) => window.LabUpload.words(s.upload, { laptop: s.device || "", mine: true, owner: "", now });
    function uploading(s, now) {
      const w = words(s, now);
      let bar = null;
      if (w.percent !== null) {
        bar = el("span", { class: "lb-bar", role: "progressbar", "aria-label": "Uploaded", "aria-valuemin": "0", "aria-valuemax": "100", "aria-valuenow": String(w.percent) }, el("i"));
        bar.firstChild.style.width = w.percent + "%";
      }
      return el("span", { class: "lb-sub lb-recup" }, el("span", null, w.title), bar);
    }
    function leaveLink(lab) {
      return U.btn("Leave " + lab.name, "ghost small", (b) => U.confirm({
        title: "Leave " + lab.name + "?", words: "Your bookings there are cancelled. To come back you have to ask again.", yes: "Leave", opener: b,
        run: async () => {
          const r = await U.call(ctx.me, "/" + U.enc(lab.place) + "/leave", "POST", {});
          if (r.status !== 200 && r.status !== 404) return U.why(r);
          Sh.toast("You left " + lab.name + "."); location.reload(); return "";
        },
      }));
    }

    function draw() {
      const now = Date.now();
      if (error && !labs.length) return c.replaceChildren(U.failed(error, "the labs", load));
      const parts = offers.map(offerCard);
      if (!labs.length) {
        ctx.setTitle("Greenroom Lab");
        parts.push(liveNow(), U.empty("laptop", "There is no lab yet.", ""));
      } else {
        const books = labs.filter((l) => !admin(l)), runs = labs.filter(admin), several = labs.length > 1;
        parts.push(U.head("Today", L.longDay(now)), liveNow());
        const days = new Map(books.map((l) => [l, L.today(heldRows(l), now)]));
        const cards = books.flatMap((l) => days.get(l).cards.map((card) => laptopCard(l, card, several)));
        const next = books.map((l) => days.get(l).next).filter(Boolean).sort((a, b) => a.starts - b.starts)[0];
        // Bookings that could not be read are not "nothing booked".
        if (!cards.length && books.length && books.every((l) => mine[l.place] !== null)) parts.push(nothing(books, next));
        parts.push(...cards);
        // With a laptop today the card has no Ask of its own.
        const more = cards.length ? books.filter((l) => l.laptops.length) : [];
        if (more.length) parts.push(el("p", { class: "lb-more" }, ...more.map((l) => U.link(more.length > 1 ? "Book a laptop in " + l.name : "Book a laptop", askHref(l.place), "ghost small"))));
        parts.push(...runs.map((l) => bookedToday(l, runs.length > 1, now)));
        parts.push(...labs.map((l) => bookings(l, several, days.has(l) ? days.get(l).cards : [])));
        parts.push(recordings(now));
        const leavers = labs.filter((l) => l.role && l.role !== "owner");
        parts.push(leavers.length ? el("p", { class: "lb-leave" }, ...leavers.map(leaveLink)) : null);
      }
      c.replaceChildren(...parts.filter(Boolean));
      c.classList.toggle("lb-first", !labs.length);
      follow();
    }

    c.append(U.loading());
    if (!error) await details();
    draw();
    U.onReturn(load);
  }
  start();
})();
