// "/" (docs/specs/lab-admin.md LA6). With nothing to use: each lab and its laptops, with Ask to use. With a role, or a laptop allowed now: today's laptops, what is coming and my
// recordings; labs others a role follow. My open live sessions, and Start a session (/live/). Data: GET /api/labs, /api/labs/live, /api/labs/<place>/mine, /api/lab/sessions.
"use strict";
(function () {
  const S = window.GreenroomSignin, R = window.AppRules, Sh = window.GreenroomShell, L = window.LabRules, U = window.LabUI, el = S.el;
  const askHref = (place, laptop) => "/request/?place=" + U.enc(place) + (laptop ? "&laptop=" + U.enc(laptop) : "");

  async function start() {
    // No bar links for somebody with no role (screen 1); they are in the account menu.
    const ctx = await Sh.boot({ page: "home", title: "Today", nav: undefined });
    const c = ctx.content;
    c.classList.add("lb-page");
    let labs = ctx.labs, offers = (ctx.data && ctx.data.offers) || [], mine = {}, sessions = null, live = [], error = ctx.labsError, said = "";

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
      if (labs.some(L.usable)) { const s = await S.api("/api/lab/sessions"); sessions = s.status === 200 ? (s.body.sessions || []).filter((x) => x.mine) : null; }
      const active = labs.filter(L.usable);
      ctx.bar.setLab(active.length === 1 ? active[0].name : "");
    }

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

    // ---- a laptop as somebody others it sees it: name, kind, state and when. Never who.
    function laptopRow(lab, p, now) {
      const state = L.state(p.state);
      return el("li", { class: "lb-row lb-lap" }, U.laptopBox(), U.named(p.name, p.kind), el("div", { class: "st" }, U.tag(state.word, state.dot)),
        el("p", { class: "lb-sub line" }, L.freeLine(p, now)),
        el("div", { class: "acts" }, U.link("Ask to use", askHref(lab.place, p.laptop), "white small")));
    }
    // My requests that are still to be answered, or were declined.
    function waiting(lab) {
      const list = (mine[lab.place] || []).filter((q) => q.rows.some((r) => r.state !== "held"));
      return list.map((q) => {
        const rows = q.rows.filter((r) => r.state !== "held"), no = rows.every((r) => r.state === "declined");
        return el("a", { class: "lb-card lb-wait", href: askHref(lab.place) + "&request=" + U.enc(q.request) },
          U.tag(no ? "Declined" : "Waiting for an answer", no ? "r" : "a", no ? "bad" : "amber"),
          el("span", null, L.list(L.laptopNames(rows)) + ", " + L.dateRange(rows.map((r) => r.starts)) + ", " + L.hoursLabel(rows)));
      });
    }
    function labSection(lab, alone, now) {
      const n = lab.laptops.length;
      const head = el("div", { class: "lb-head" }, el("div", { class: "t" }, el(alone ? "h1" : "h2", null, lab.name),
        el("p", null, n ? n + (n === 1 ? " laptop." : " laptops. Pick one, or ask for several at once.") : "No laptops yet.")),
        n ? U.link("Ask to use laptops", askHref(lab.place), "primary") : null);
      return el("section", { class: "lb-lab", "aria-label": lab.name }, head, ...waiting(lab),
        n ? el("ul", { class: "lb-rows" }, ...lab.laptops.map((p) => laptopRow(lab, p, now))) : null);
    }

    // ---- screen 8
    function todayCard(lab, several, now) {
      const rows = (mine[lab.place] || []).flatMap((q) => q.rows).filter((r) => r.state === "held");
      const end = L.addDays(L.dayStart(now), 1);
      const today = rows.filter((r) => r.starts < end && r.ends > now);
      const byLaptop = new Map();
      for (const r of today) byLaptop.set(r.laptop, [...(byLaptop.get(r.laptop) || []), r]);
      const items = [...byLaptop].map(([id, list]) => {
        const p = lab.laptops.find((x) => x.laptop === id) || { name: list[0].laptopName, kind: "", state: "not_ready" };
        const online = p.state !== "not_ready";
        return el("li", { class: "lb-row lb-mine" }, U.laptopBox(), U.named(p.name, [list.map((r) => L.time(r.starts) + " to " + L.time(r.ends)).join(", "), L.needs(p.missing)].filter(Boolean).join(". "), p.kind ? el("span", { class: "kind" }, " · " + p.kind) : null),
          U.tag(online ? "Online" : "Not ready", online ? "g" : "off", "sand"));
      });
      const next = rows.filter((r) => r.starts >= end).sort((a, b) => a.starts - b.starts)[0];
      return el("section", { class: "lb-card lb-today", "aria-label": "My laptops today" + (several ? " in " + lab.name : "") },
        el("h3", null, several ? "My laptops today in " + lab.name : "My laptops today"),
        mine[lab.place] === null ? el("p", { class: "lb-muted" }, "Couldn’t read your bookings. Reload to try again.")
          : items.length ? el("ul", { class: "lb-two" }, ...items)
          : el("p", { class: "lb-muted none" }, "Nothing booked today." + (next ? " Next: " + next.laptopName + ", " + L.day(next.starts) + ", " + L.time(next.starts) + " to " + L.time(next.ends) + "." : "")));
    }
    // Everything of mine that is not over, so that it can be cancelled.
    function bookings(lab, several) {
      const list = mine[lab.place] || [];
      if (!list.length) return null;
      return el("section", { class: "lb-block", "aria-label": "My bookings" + (several ? " in " + lab.name : "") }, el("h3", null, several ? "My bookings in " + lab.name : "My bookings"),
        el("ul", { class: "lb-rows" }, ...list.map((q) => {
          const states = new Set(q.rows.map((r) => r.state));
          const tag = states.has("asked") ? U.tag("Waiting", "a", "amber") : states.has("held") ? U.tag("Booked", "g") : U.tag("Declined", "r", "bad");
          const names = L.list(L.laptopNames(q.rows)), when = L.dateRange(q.rows.map((r) => r.starts)) + ", " + L.hoursLabel(q.rows);
          const cancel = states.has("asked") || states.has("held") ? U.btn("Cancel", "white small", (b) => U.confirm({
            title: states.has("held") ? "Cancel this booking?" : "Cancel your request?", words: names + ", " + when + ". All of it is cancelled" + (states.has("held") ? ", and somebody else can then book the time." : ". The admins will no longer see it."),
            yes: states.has("held") ? "Cancel booking" : "Cancel request", opener: b,
            run: async () => {
              const r = await U.call(ctx.me, "/" + U.enc(lab.place) + "/requests/" + U.enc(q.request), "DELETE");
              if (r.status !== 200 && r.status !== 404) return U.why(r);
              Sh.toast(r.status === 404 ? "That was already cancelled or over." : "Cancelled."); await load(); return "";
            },
          }), { "aria-label": "Cancel " + names + ", " + when }) : null;
          const by = L.scheduledBy(q.rows.find((r) => r.scheduledBy));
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
      const list = (sessions || []).slice(0, 4);
      return el("section", { class: "lb-block", "aria-label": "My recordings" },
        el("div", { class: "lb-blockhead" }, el("h3", null, "My recordings"), sessions && sessions.length ? el("a", { class: "lb-plain", href: "/recordings/" }, "All recordings") : null),
        sessions === null ? el("p", { class: "lb-muted" }, "Couldn’t read your recordings. Reload to try again.")
          : !list.length ? el("p", { class: "lb-muted" }, "Your recordings show here after you upload one from Greenroom Lab.")
          : el("ul", { class: "lb-recs" }, ...list.map((s) => {
            const th = el("div", { class: "th" }, U.icon("film"));
            const src = L.thumb(s);
            if (src) { const img = el("img", { alt: "", loading: "lazy", src }); img.addEventListener("error", () => img.remove()); th.append(img); }
            if (L.length(s)) th.append(el("em", null, L.length(s)));
            return el("li", null, el("a", { href: "/session/?id=" + U.enc(s.id) }, th, el("span", { class: "lb-name" }, s.title), el("span", { class: "lb-sub" }, R.dayLabel(s.started, now))));
          })));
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
    const createLink = () => el("p", { class: "lb-create" }, "Have your own test laptops? ", el("a", { href: "/new/" }, "Create a lab"));

    function draw() {
      const now = Date.now();
      if (error && !labs.length) return c.replaceChildren(U.failed(error, "the labs", load));
      const current = labs.filter(L.usable), others = labs.filter((l) => !L.usable(l));
      const parts = offers.map(offerCard);
      const running = liveNow();
      if (running && !current.length) parts.push(running);
      if (!labs.length) {
        ctx.setTitle("Greenroom Lab");
        parts.push(U.empty("laptop", "There is no lab yet", "A lab is a set of test laptops and the people who use them. Create one and you are its owner.", U.link("Create a lab", "/new/", "primary")));
      } else if (!current.length) {
        ctx.setTitle("Labs");
        parts.push(...others.map((l) => labSection(l, others.length === 1, now)), createLink());
      } else {
        parts.push(U.head("Today", L.longDay(now), U.link("Ask for more time", askHref(current[0].place), "soft"),
          // Only with a laptop that may be used now: a host's is theirs in the booked hours only.
          current.some((l) => l.laptops.some((p) => p.allowed)) ? U.link("Start a session", "/live/" + (current.length === 1 ? "?place=" + U.enc(current[0].place) : ""), "primary") : null), running);
        for (const l of current) parts.push(todayCard(l, current.length > 1, now));
        for (const l of current) parts.push(bookings(l, current.length > 1));
        parts.push(recordings(now));
        parts.push(...others.map((l) => labSection(l, false, now)));
        const leavers = current.filter((l) => l.role && l.role !== "owner");
        parts.push(createLink(), leavers.length ? el("p", { class: "lb-leave" }, ...leavers.map(leaveLink)) : null);
      }
      c.replaceChildren(...parts.filter(Boolean));
      c.classList.toggle("lb-first", !current.length);
    }

    // The bar has its links only for somebody with something to do here.
    const nav = document.querySelector(".lb-nav");
    if (nav && !labs.some(L.usable)) nav.hidden = true;
    c.append(U.loading());
    if (!error) await details();
    draw();
    U.onReturn(load);
  }
  start();
})();
