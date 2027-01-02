// /admin/?place=&tab= the lab's own pages, for its admins and owner (screens 4 to 7b): Requests, Calendar, Laptops, People, History.
"use strict";
(function () {
  const S = window.GreenroomSignin, Sh = window.GreenroomShell, L = window.LabRules, U = window.LabUI, el = S.el;
  const q = new URLSearchParams(location.search), place = q.get("place") || "";
  const TABS = [["requests", "Requests"], ["calendar", "Calendar"], ["laptops", "Laptops"], ["people", "People"], ["history", "History"]];
  const tab = TABS.some((t) => t[0] === q.get("tab")) ? q.get("tab") : "requests";
  const href = (t, p) => "/admin/?place=" + U.enc(p || place) + (t === "requests" ? "" : "&tab=" + t);
  const tz = () => Intl.DateTimeFormat().resolvedOptions().timeZone;
  const ICONS = { requests: "inbox", calendar: "calendar", laptops: "laptop", people: "people", history: "clock" };

  async function start() {
    const admins = (labs) => labs.filter((l) => l.role === "owner" || l.role === "admin");
    const ctx = await Sh.boot({ page: "admin", title: "Admin", nav: "admin", adminPlace: place, lab: (labs) => (admins(labs).find((l) => l.place === place) || {}).name || "" });
    const c = ctx.content;
    c.classList.add("lb-page", "lb-admin", "lb-" + tab);
    if (ctx.labsError) return c.replaceChildren(U.failed(ctx.labsError, "this page", () => location.reload()));
    const lab = admins(ctx.labs).find((l) => l.place === place);
    if (!lab && !place && admins(ctx.labs).length) return location.replace(href(tab, admins(ctx.labs)[0].place));
    if (!lab) return c.replaceChildren(U.empty("help", "Page not found", "Only the admins of a lab can open this.", U.link("Back to the labs", "/", "soft")));
    const owner = lab.role === "owner", base = "/" + U.enc(place);
    const call = (path, method, data) => U.call(ctx.me, base + path, method, data);
    ctx.setTitle(TABS.find((t) => t[0] === tab)[1]);

    const count = el("span", { class: "lb-count", hidden: true });
    const setCount = (n) => { count.hidden = !(n > 0); count.textContent = String(n); };
    const sub = el("nav", { class: "lb-seg small", "aria-label": "Admin" }, ...TABS.map(([id, label]) => el("a", { href: href(id), "aria-current": id === tab ? "page" : null }, U.icon(ICONS[id]), label, id === "requests" ? count : null)));
    const switcher = admins(ctx.labs).length > 1 ? Sh.choiceMenu({ label: "Lab: " + lab.name, items: admins(ctx.labs).map((l) => ({ value: l.place, label: l.name })), current: place, onPick: (it) => { location.href = href(tab, it.value); } }) : null;
    const out = el("div", { class: "lb-tabbody" });
    const settings = el("button", { type: "button", class: "lb-settings" }, U.icon("pencil"), "Lab settings");
    settings.addEventListener("click", () => labSettings(settings));
    c.append(el("div", { class: "lb-frame" }, el("div", { class: "lb-subnav" }, switcher ? switcher.host : null, sub, settings), out));
    if (tab !== "requests") call("/requests").then((r) => { if (r.status === 200) setCount((r.body.requests || []).length); });

    let loaded = false;
    // Draws from the server's answer; a page that already shows something keeps it when a later read fails.
    function view(load) {
      const run = async () => {
        if (!loaded) out.replaceChildren(U.loading());
        const r = await load();
        if (r === true) { loaded = true; return; }
        if (loaded) Sh.toast(U.why(r, "Couldn’t read this again."), true);
        else if (r.status === 404) out.replaceChildren(U.empty("help", "Page not found", "This lab was deleted, or you are no longer one of its admins.", U.link("Back to the labs", "/", "soft")));
        else out.replaceChildren(U.failed(r, "this page", run));
      };
      run();
      return run;
    }

    // ---- Lab settings (LA14): the same three things as the Mac app's.
    function labSettings(opener) {
      U.dialog("Lab settings", (body, close) => {
        const msg = el("p", { class: "msg", role: "status" });
        const name = el("input", { class: "field", type: "text", maxlength: "80", value: lab.name, "aria-label": "Lab name", autocomplete: "off", spellcheck: "false" });
        const rename = U.btn("Rename", "soft", async () => {
          const t = name.value.trim();
          if (!t) { msg.textContent = "Give the lab a name."; msg.className = "msg err"; return; }
          if (t === lab.name) return;
          rename.disabled = true;
          const r = await call("", "PATCH", { name: t });
          rename.disabled = false;
          if (r.status !== 200) { msg.textContent = U.why(r, "Couldn’t rename."); msg.className = "msg err"; return; }
          lab.name = r.body.name; ctx.bar.setLab(lab.name); msg.textContent = "Renamed."; msg.className = "msg";
        });
        name.addEventListener("keydown", (e) => { if (e.key === "Enter") { e.preventDefault(); rename.click(); } });
        const row = (title, words, button) => el("div", { class: "lb-setrow" }, el("div", null, el("b", null, title), el("span", { class: "lb-sub" }, words)), button);
        const leave = owner ? null : U.btn("Leave", "white small", (b) => U.confirm({
          title: "Leave " + lab.name + "?", words: "Your bookings there are cancelled. To come back you have to ask again.", yes: "Leave", opener: b,
          run: async () => {
            const r = await call("/leave", "POST", {});
            if (r.status !== 200 && r.status !== 404) return U.why(r, "Couldn’t leave.");
            location.href = "/"; return "";
          },
        }));
        const del = owner ? U.btn("Delete lab", "white small danger", (b) => deleteLab(b)) : null;
        body.append(el("div", null, el("span", { class: "label" }, "Name"), owner ? el("div", { class: "lb-setname" }, name, rename) : el("p", null, lab.name)), msg,
          row("Leave this lab", owner ? "The owner hands over ownership first." : "You stop being one of its admins.", leave),
          ...(owner ? [row("Delete this lab", "Removes its laptops and cancels every booking.", del)] : []),
          el("div", { class: "lb-foot end" }, U.btn("Done", "primary", close)));
      }, opener);
    }
    async function deleteLab(b) {
      b.disabled = true;
      const u = await call("/unsent");
      b.disabled = false;
      const waiting = u.status === 200 ? L.unsentWords(u.body.unsent) : "";
      U.ask({
        title: "Delete " + lab.name + "?", label: "Type the lab’s name to delete it", yes: "Delete lab", cls: "stop", opener: b,
        hint: [waiting, "Its laptops are unlinked and its bookings cancelled. " + (waiting ? "Uploaded recordings" : "Recordings") + " stay with their hosts. Type " + lab.name + " to delete it."].filter(Boolean),
        run: async (t) => {
          if (t !== lab.name) return "That is not the lab’s name.";
          const r = await call("", "DELETE", { name: t });
          if (r.status === 409) return "The lab’s name changed. Reload and type the new name.";
          if (r.status !== 200 && r.status !== 404) return U.why(r, "Couldn’t delete the lab.");
          location.href = "/"; return "";
        },
      });
    }

    // ---- requests (screen 4)
    function requests() {
      const notice = el("div", { class: "lb-said", role: "status" });
      let list = [];
      const run = view(async () => {
        const r = await call("/requests");
        if (r.status !== 200) return r;
        list = r.body.requests || []; draw(); return true;
      });
      const say = (text) => { notice.replaceChildren(el("p", { class: "lb-notice" }, text)); };
      const again = async () => { await run(); ctx.bar.counts(); };
      const GONE = "Someone else already answered this request, or it was cancelled.";

      // What an approval did, in words: what was held, and what was not and why.
      function outcome(q2, body) {
        const nameOf = (id) => (q2.rows.find((x) => x.laptop === id) || {}).laptopName || "a laptop";
        const held = (body.held || []).map((h) => nameOf(h.laptop));
        const parts = [];
        if (held.length) parts.push("Approved " + L.list(held) + " for " + (q2.name || q2.email) + ".");
        for (const n of body.notHeld || []) parts.push(nameOf(n.laptop) + " was not booked: it is taken on " + L.dateRange((n.taken || []).map((t) => t.starts)) + ". It is still waiting.");
        if (body.mail === "not_sent") parts.push("The email to them could not be sent.");
        return parts.join(" ");
      }
      async function approve(q2, data) {
        const r = await call("/requests/" + U.enc(q2.request) + "/approve", "POST", data || {});
        if (r.status === 404) { say(GONE); again(); return ""; }
        if (r.status !== 200) return r.status === 409 && r.body.code === "not_waiting" ? (q2.name || q2.email) + " can no longer use labs. Decline the request." : U.why(r, "Couldn’t approve.");
        say(outcome(q2, r.body)); await again();
        return (r.body.held || []).length ? "" : "nothing";
      }

      function changeDates(q2, opener) {
        U.dialog("Change dates", (body, close) => {
          const laps = [...new Map(q2.rows.map((x) => [x.laptop, x.laptopName]))];
          const boxes = laps.map(([id, n]) => ({ id, ...U.check("lb-line", true, n, el("span", null, n)) }));
          const starts = q2.rows.map((x) => x.starts);
          const to = U.dateField("To", Math.max(...starts));
          const from = U.dateField("From", Math.min(...starts), { onChange: (t) => { if (to.value() < t) to.set(t); } });
          const hours = U.hoursField("Hours each day", L.minutes(q2.rows[0].starts), L.minutes(q2.rows[0].ends));
          const msg = el("p", { class: "msg", role: "alert" });
          const go = U.btn("Approve these dates", "primary", async () => {
            const ids = boxes.filter((b) => b.input.checked).map((b) => b.id);
            const d = L.days(from.value(), to.value(), hours.start(), hours.end(), Date.now());
            msg.className = "msg err";
            if (!ids.length) { msg.textContent = "Choose at least one laptop."; return; }
            if (d.error) { msg.textContent = d.error; return; }
            go.disabled = true; msg.textContent = "";
            const said = await approve(q2, { laptops: ids, days: d.days, tz: tz() });
            if (said === "nothing") { go.disabled = false; msg.textContent = "Nothing was booked: that time is taken."; return; }
            if (said) { go.disabled = false; msg.textContent = said; return; }
            close();
          });
          body.append(el("p", { class: "lb-muted" }, (q2.name || q2.email) + " gets an email with the new dates."),
            laps.length > 1 ? el("fieldset", null, el("legend", { class: "label" }, "Laptops"), ...boxes.map((b) => b.node)) : null,
            el("div", { class: "lb-when two" }, from.node, to.node), hours.node, msg, el("div", { class: "lb-foot end" }, U.btn("Cancel", "soft", close), go));
        }, opener);
      }

      function card(q2) {
        const who = q2.name || q2.email, taken = [...new Set(q2.rows.filter((x) => x.taken).map((x) => x.laptopName))];
        const fact = (k, v) => el("div", null, el("p", { class: "lb-cap" }, k), el("p", { class: "b" }, v));
        const yes = U.btn("Approve", "primary", async (b) => {
          b.disabled = true;
          const said = await approve(q2);
          b.disabled = false;
          if (said && said !== "nothing") Sh.toast(said, true);
        }, { "aria-label": "Approve the request from " + who });
        const change = U.btn(L.laptopNames(q2.rows).length > 1 ? "Change dates or laptops" : "Change dates", "white", (b) => changeDates(q2, b), { "aria-label": "Change dates for " + who });
        const no = U.btn("Decline", "white danger", (b) => U.confirm({
          title: "Decline this request?", words: who + " gets an email that says no.", yes: "Decline", opener: b,
          run: async () => {
            const r = await call("/requests/" + U.enc(q2.request) + "/decline", "POST", {});
            if (r.status === 404) { say(GONE); again(); return ""; }
            if (r.status !== 200) return U.why(r, "Couldn’t decline.");
            say("Declined " + who + "." + (r.body.mail === "not_sent" ? " The email to them could not be sent." : "")); again(); return "";
          },
        }), { "aria-label": "Decline the request from " + who });
        return el("li", null, el("article", { class: "lb-card lb-req", "aria-label": "Request from " + who },
          el("div", { class: "who" }, U.avatar(q2.name, q2.email), U.named(who, q2.name ? q2.email : ""), el("span", { class: "lb-sub" }, "Asked " + L.when(q2.asked, Date.now()))),
          el("div", { class: "facts3" }, fact("Laptops", L.laptopNames(q2.rows).join(", ")), fact("Dates", L.dateRange(q2.rows.map((x) => x.starts))), fact("Hours each day", L.hoursLabel(q2.rows).replace(/^d/, "D"))),
          q2.about ? el("div", { class: "about" }, el("p", { class: "lb-cap" }, "Testing"), el("p", null, q2.about)) : null,
          taken.length ? el("p", { class: "lb-warn" }, "Some of this time is already booked on " + L.list(taken) + ".") : null,
          el("div", { class: "lb-actions" }, yes, change, el("span", { class: "sp" }), no)));
      }
      function draw() {
        setCount(list.length);
        out.replaceChildren(el("div", { class: "lb-narrow mid2" },
          U.head("Requests", list.length ? list.length + " waiting. Approving gives the laptops in those hours only." : ""), notice,
          list.length ? el("ul", { class: "lb-rows gap" }, ...list.map(card)) : U.empty("check", "Nothing is waiting", "New requests show here, and you get an email.")));
      }
      U.onReturn(again);
    }

    // ---- one booking, from the calendar or from People
    // An approved booking that has not started can be cancelled; one that is running is freed up instead.
    function cancelBooking(b, lapName, opener, run) {
      U.confirm({
        title: "Cancel this booking?", words: L.cancelWords(b, lapName, ctx.me.email), yes: "Cancel booking", opener,
        run: async () => {
          const r = await U.call(ctx.me, base + "/requests/" + U.enc(b.request), "DELETE", { booking: b.booking });
          if (r.status === 409 && r.body.code === "running") { run(); setTimeout(() => freeInstead(b, lapName, opener, run), 0); return ""; }
          if (r.status === 404) Sh.toast("That booking had already ended, or was declined or cancelled.");
          else if (r.status !== 200) return U.why(r, "Couldn’t cancel it.");
          else Sh.toast("Booking cancelled." + window.LabPeople.sent(r.body.mail), r.body.mail === "not_sent");
          run(); return "";
        },
      });
    }
    // It started before the press reached the server.
    function freeInstead(b, lapName, opener, run) {
      freeUp(b, lapName, opener, run, "Free up " + lapName + " instead?", "That booking is running now, so it cannot be cancelled. Freeing up the laptop ends it now.");
    }
    function freeUp(b, lapName, opener, run, title, words) {
      U.confirm({
        title, words, yes: "Free up", opener,
        run: async () => {
          const r = await U.call(ctx.me, base + "/laptops/" + U.enc(b.laptop) + "/free", "POST", {});
          if (r.status === 409) Sh.toast("Nobody is using it now.");
          else if (r.status !== 200) return U.why(r, "Couldn’t free it up.");
          else Sh.toast(lapName + " is free." + window.LabPeople.sent(r.body.mail), r.body.mail === "not_sent");
          run(); return "";
        },
      });
    }
    // ---- the week (screen 5)
    function calendar() {
      let from = L.weekStart(Date.now()), laptops = [], bookings = [], shown = 0;
      let members = [];   // for the names in the words of scheduling and giving
      const run = view(async () => {
        const at = from;
        const [a, b, people] = await Promise.all([call("/calendar?from=" + at), call("/laptops"), call("/people")]);
        if (a.status !== 200) return a;
        if (b.status !== 200) return b;
        if (at !== from) return true;   // a later week was asked for meanwhile
        bookings = a.body.bookings || []; laptops = b.body.laptops || []; members = people.status === 200 ? people.body.people || [] : []; shown = at; draw(); return true;
      });
      const go = async (t, which) => { from = t; await run(); const b = out.querySelector("[data-go='" + which + "']"); if (b && shown === t) b.focus(); };
      // Scheduling and giving (LA8, admin/schedule.js).
      const booking = window.LabSchedule.create({
        me: ctx.me, call, tz, laptops: () => laptops,
        nameOf: (email) => (members.find((m) => m.email === email) || {}).name || "",
        shownWeek: () => from,
        // The week the new booking starts in, when it is not the one on screen.
        done: (first) => { if (first && (first < from || first >= L.addDays(from, 7))) from = L.weekStart(first); run(); },
        reload: run,
      });
      function detail(b, lapName, opener) {
        U.dialog(b.name || b.email, (body, close) => {
          const upcoming = L.canCancel(b, Date.now());
          const cancel = upcoming ? U.btn("Cancel booking", "soft danger", () => { close(); cancelBooking(b, lapName, opener, run); }) : null;
          const admins = members.some((m) => m.email === b.email && (m.role === "owner" || m.role === "admin"));
          const move = upcoming && b.whole && !admins ? U.btn("Change time or laptop", "soft", () => { close(); booking.change(b, opener); }) : null;
          const give = upcoming && b.whole && !admins ? U.btn("Give to somebody else", "soft", () => { close(); booking.give(b, opener); }) : null;
          const running = b.state === "held" && b.starts <= Date.now() && b.ends > Date.now();
          const freed = running ? U.btn("Free up", "soft danger", () => { close(); freeUp(b, lapName, opener, run, "Free up " + lapName + "?", (b.name || b.email) + " loses the laptop now. A recording that is running is finished first."); }) : null;
          body.append(el("dl", { class: "lb-facts plain" }, ...[["Laptop", lapName], ["When", L.day(b.starts) + ", " + L.time(b.starts) + " to " + L.end(b.ends)], ["State", b.state === "held" ? "Booked" : "Asked, not yet approved"], ["Email", b.email], ["Testing", b.about], ["Booked", L.scheduledBy(b)]]
            .filter((f) => f[1]).flatMap((f) => [el("dt", null, f[0]), el("dd", null, f[1])])),
            move || give || cancel || freed ? el("div", { class: "lb-foot stack" }, move, give, freed, cancel)
              : el("div", { class: "lb-foot end" }, b.state === "asked" ? U.link("Open requests", href("requests"), "primary") : null, U.btn("Close", "soft", close)));
        }, opener);
      }
      const block = (b, lapName) => {
        const x = el("button", { type: "button", class: "lb-bk t-" + L.tone(b.email) + (b.state === "asked" ? " asked" : ""), "aria-label": (b.name || b.email) + ", " + L.time(b.starts) + " to " + L.end(b.ends) + ", " + lapName + ", " + L.longDay(b.starts) + (b.state === "asked" ? ", asked, not yet approved" : "") },
          el("b", null, b.name || b.email), el("span", null, L.time(b.starts) + " – " + L.end(b.ends)));
        x.addEventListener("click", () => detail(b, lapName, x));
        return x;
      };
      function draw() {
        const now = Date.now(), days = [0, 1, 2, 3, 4, 5, 6].map((i) => L.addDays(from, i));
        const inDay = (lap, t) => bookings.filter((b) => b.laptop === lap.laptop && b.starts < L.addDays(t, 1) && b.ends > t).sort((a, b) => a.starts - b.starts);
        const busy = laptops.filter((p) => bookings.some((b) => b.laptop === p.laptop)), idle = laptops.filter((p) => !busy.includes(p));
        const today = L.dayStart(now);
        const arrow = (label, which, by) => U.btn(U.icon("chev"), "soft round " + which, () => go(L.addDays(from, by), which), { "aria-label": label, "data-go": which });
        const head = el("div", { class: "lb-head" }, el("h1", null, "Calendar"), el("span", { class: "lb-muted", role: "status" }, L.weekLabel(from)), el("span", { class: "sp" }),
          arrow("Week before", "prev", -7), U.btn("Today", "soft", () => go(L.weekStart(Date.now()), "now"), { "data-go": "now" }), arrow("Week after", "next", 7),
          laptops.length ? U.btn("Schedule", "primary", (b) => booking.schedule(b), { "data-go": "schedule" }) : null);
        const grid = el("table", { class: "lb-cal" }, el("caption", { class: "sr" }, "Bookings, " + L.weekLabel(from)),
          el("thead", null, el("tr", null, el("td"), ...days.map((t) => el("th", { scope: "col", class: t === today ? "today" : "" }, el("span", null, el("span", { class: "wd" }, L.day(t).split(" ")[0]), " ", el("b", null, String(new Date(t).getDate()))))))),
          el("tbody", null, ...busy.map((p) => el("tr", null, el("th", { scope: "row" }, U.named(p.name, p.kind)), ...days.map((t) => el("td", { class: t === today ? "today" : "" }, el("div", null, ...inDay(p, t).map((b) => block(b, p.name)))))))));
        const agenda = el("div", { class: "lb-agenda" }, ...days.map((t) => {
          const rows = busy.flatMap((p) => inDay(p, t).map((b) => [p, b]));
          return rows.length ? el("section", null, el("h3", null, L.longDay(t) + (t === today ? " (today)" : "")), ...rows.map(([p, b]) => el("div", { class: "a" }, el("span", { class: "lb-name" }, p.name), block(b, p.name)))) : null;
        }).filter(Boolean));
        const idleLine = !laptops.length ? "This lab has no laptops yet." : !busy.length ? "No bookings this week." : idle.length ? L.list(idle.map((p) => p.name)) + (idle.length === 1 ? " has" : " have") + " no bookings this week." : "";
        out.replaceChildren(el("div", { class: "lb-wide" }, head, busy.length ? grid : null, busy.length ? agenda : null, idleLine ? el("p", { class: "lb-muted idle" }, idleLine) : null));
      }
      U.onReturn(run);
    }

    // ---- laptops (screen 6), and one laptop's own page (screens 6b to 6g, admin/laptop.js)
    function laptops() {
      const id = q.get("laptop");
      if (id) return window.LabLaptop.page({ me: ctx.me, lab, id, out, view, call, back: href("laptops") });
      if (q.get("add") === "1") {
        out.classList.add("lb-new");
        const join = window.LabJoin.create({
          me: ctx.me, lab, first: false,
          foot: () => el("div", { class: "lb-foot" }, U.link("Back", href("laptops"), "ghost")),
          done: () => [U.link("Done", href("laptops"), "primary")],
        });
        return out.replaceChildren(el("div", { class: "lb-narrow wide" }, join.node));
      }
      let list = [], joining = [], newest = "";
      const keep = window.LabLaptop.keeper(out);
      const run = view(async () => {
        const a = await call("/laptops");
        if (a.status !== 200) return a;
        list = a.body.laptops || []; joining = a.body.joining || []; newest = a.body.newest || "";
        keep.draw([a.body], draw);
        keep.again(run, window.LabLaptop.pace(list.flatMap((p) => (p.requests || []).map((r) => ({ state: r.state, online: p.online }))), joining.some((j) => j.state === "claimed")));
        return true;
      });
      const path = (p) => "/laptops/" + U.enc(p.laptop);
      const open = (p) => href("laptops") + "&laptop=" + U.enc(p.laptop);
      function row(p) {
        const s = L.adminLaptop(p, Date.now());
        const named = { "aria-label": "Open " + p.name, "data-k": "open-" + p.laptop };
        const look = U.link("Open", open(p), "white small"), start = s.start ? U.link("Start session", "/live/?place=" + U.enc(place) + "&laptop=" + U.enc(p.laptop), "white small") : null;
        for (const [k, v] of Object.entries(named)) look.setAttribute(k, v);
        if (start) { start.setAttribute("aria-label", "Start session on " + p.name); start.setAttribute("data-k", "start-" + p.laptop); }
        return el("li", { class: "lb-row lb-lap" }, U.laptopBox(), U.named(p.name, p.kind), el("div", { class: "st" }, U.tag(s.tag.word, s.tag.dot), s.battery ? el("span", { class: "lb-batt" }, s.battery) : null),
          el("p", { class: "lb-sub line" }, s.line, s.warn ? " " : null, s.warn ? el("span", { class: "lb-amber" }, s.warn) : null),
          el("div", { class: "ver" }, p.version ? el("p", { class: "lb-sub" }, "Agent " + p.version) : null, p.behind ? el("p", { class: "lb-amber lb-small" }, "Update available") : null),
          el("div", { class: "acts" }, start, look));
      }
      const pending = (j) => el("li", { class: "lb-row lb-lap" }, U.laptopBox(), U.named(j.name, j.kind), el("div", { class: "st" }, j.state === "refused" ? U.tag("Said no", "r", "bad") : U.tag("Joining", "a", "amber")),
        el("p", { class: "lb-sub line" }, j.state === "refused" ? "The laptop refused to join. Run the join command again for a new code." : "Waiting for the yes on the laptop."));
      function updateAll(opener) {
        const due = L.updatable(list);
        U.confirm({
          title: "Update " + due.length + (due.length === 1 ? " laptop?" : " laptops?"), words: L.updateAllWords(due), yes: "Update all", cls: "primary", opener,
          run: async () => {
            const r = await call("/care/update-all", "POST", {});
            if (r.status !== 200) return U.why(r, "Couldn’t ask for the updates.");
            const n = (r.body.asked || []).length;
            Sh.toast(n ? "Asked " + n + (n === 1 ? " laptop" : " laptops") + " to update." : "No laptop could be asked. Open one to see why.", !n); run(); return "";
          },
        });
      }
      function draw() {
        const add = U.link("", href("laptops") + "&add=1", "primary");
        add.append(U.icon("plus"), "Add laptop");
        const due = newest ? L.updatable(list).length : 0;
        const all = due ? U.btn("Update all (" + due + ")", "soft", updateAll, { "data-k": "update-all" }) : null;
        out.replaceChildren(el("div", { class: "lb-wide std" }, el("div", { class: "lb-head" }, el("h1", null, "Laptops"), el("span", { class: "lb-muted" }, list.length + " in this lab"), el("span", { class: "sp" }), all, add),
          list.length || joining.length ? el("ul", { class: "lb-rows" }, ...list.map(row), ...joining.map(pending)) : U.empty("laptop", "No laptops yet", "Add the first one with the laptop next to you.")));
      }
      U.onReturn(run);
    }

    // ---- people (screen 7), and for the owner the lab's name and its end
    function people() {
      let list = [], laps = [];
      const run = view(async () => {
        const [a, b] = await Promise.all([call("/people"), call("/laptops")]);
        if (a.status !== 200) return a;
        list = a.body.people || []; laps = b.status === 200 ? b.body.laptops || [] : []; draw(); return true;
      });
      // A host's actions are those of their booking (LA9).
      const booking = window.LabSchedule.create({
        me: ctx.me, call, tz, laptops: () => laps,
        nameOf: (email) => (list.find((m) => m.email === email) || {}).name || "",
        shownWeek: () => L.weekStart(Date.now()), done: () => run(), reload: run,
      });
      const path = (p) => "/people/" + U.enc(p.email);
      // One change to one person. Resolves "" when it is done (or the person is gone), else what to say.
      async function change(p, data, done) {
        const r = await call(path(p), "PATCH", data);
        if (r.status === 404) { Sh.toast(L.person(p) + " is no longer in the lab."); run(); return ""; }
        if (r.status !== 200) {
          if (r.status === 409 && r.body.code === "not_admin") return L.person(p) + " is not an admin any more.";
          return U.why(r, "Couldn’t change that.");
        }
        Sh.toast(done + window.LabPeople.sent(r.body.mail), r.body.mail === "not_sent"); run(); return "";
      }
      const press = (label, p, run2, cls) => U.btn(label, cls || "white small", run2, { "aria-label": label + ": " + L.person(p) });

      function addAdmin(opener) {
        U.dialog("Add admin", (body, close) => {
          const adder = window.LabPeople.adder({ me: ctx.me, place, added: (p, mail, words) => { close(); Sh.toast(words, mail === "not_sent"); run(); } });
          body.append(el("p", { class: "lb-muted" }, "An admin can manage the lab’s laptops, people and bookings. They have to accept."), adder.form, el("div", { class: "lb-foot end" }, U.btn("Cancel", "soft", close)));
          setTimeout(() => adder.field.focus(), 0);
        }, opener);
      }
      function handOver(opener) {
        const admins = list.filter((p) => p.role === "admin" && p.offered !== "owner");
        U.dialog("Hand over ownership", (body, close) => {
          if (!admins.length) {
            body.append(el("p", { class: "lb-muted" }, "Only an admin can become the owner. Make somebody an admin first; they have to accept."), el("div", { class: "lb-foot end" }, U.btn("Close", "soft", close)));
            return;
          }
          let chosen = admins[0];
          const pick = U.seg("New owner", admins.map((p) => ({ value: p.email, label: L.person(p) })), chosen.email, (v) => { chosen = admins.find((p) => p.email === v); words(); });
          const msg = el("p", { class: "msg", role: "alert" }), said = el("p", { class: "lb-muted" });
          const go = U.btn("", "primary", async () => {
            go.disabled = true;
            const x = await change(chosen, { role: "owner" }, L.person(chosen) + " was asked.");
            if (!x) return close();
            go.disabled = false; msg.textContent = x; msg.className = "msg err";
          });
          function words() { said.textContent = "Choose an admin. " + L.person(chosen) + " must accept. Until then you stay the owner."; go.textContent = "Ask " + L.person(chosen); }
          words();
          pick.node.classList.add("stack");
          body.append(said, pick.node, msg, el("div", { class: "lb-foot end" }, U.btn("Cancel", "soft", close), go));
        }, opener);
      }

      const offeredTag = (p) => (p.offered === "owner" ? "Asked to be owner" : p.offered === "admin" ? "Asked to be admin" : "");
      // The owner's: taking an offer back.
      const takeBack = (p) => press("Take back the offer", p, async (b) => { b.disabled = true; const x = await change(p, { role: p.role === "admin" ? "admin" : "host" }, "The offer was taken back."); if (x) { b.disabled = false; Sh.toast(x, true); } });
      const remove = (p) => press("Remove", p, (b) => U.confirm({
        title: "Remove this person?", words: L.person(p) + " loses access at once, also in a running session. Their bookings are cancelled.", yes: "Remove", opener: b,
        run: async () => {
          const r = await call(path(p), "DELETE");
          if (r.status !== 200 && r.status !== 404) return U.why(r, "Couldn’t remove them.");
          Sh.toast(r.status === 404 ? "Someone already removed them." : L.person(p) + " was removed."); run(); return "";
        },
      }), "white small danger");
      const item = (p, tags, line, acts) => el("li", { class: "lb-row lb-person" }, U.avatar(p.name, p.email), U.named(L.person(p), p.name ? p.email : ""), el("div", { class: "st" }, ...tags),
        el("p", { class: "lb-sub line" }, line), el("div", { class: "acts" }, ...acts));

      // The owner, the admins, and who is asked to be one.
      function memberRow(p) {
        const me = p.email === ctx.me.email, acts = [];
        if (p.role === "owner") { if (owner) acts.push(press("Hand over ownership", p, (b) => handOver(b))); }
        else if (owner) {
          if (p.offered) acts.push(takeBack(p));
          if (p.role === "admin" && !me) acts.push(press("Remove as admin", p, (b) => U.confirm({ title: "Remove " + L.person(p) + " as admin?", words: "They can no longer manage the lab. Bookings they hold stay.", yes: "Remove as admin", opener: b, run: () => change(p, { role: "host" }, L.person(p) + " is not an admin any more.") })));
          if (!me) acts.push(remove(p));
        }
        const offered = offeredTag(p);
        return item(p, [p.role ? U.tag(L.ROLE[p.role]) : null, offered ? U.tag(offered, "a", "amber") : null], L.adminLine(p), acts);
      }
      function hostRow(p) {
        const n = p.next, names = Object.fromEntries(laps.map((l) => [l.laptop, l.name]));
        const acts = [];
        if (n) {
          const b = Object.assign({}, n, { email: p.email, name: p.name }), lapName = names[n.laptop] || "a laptop";
          if (n.running) acts.push(press("Free up", p, (x) => freeUp(b, lapName, x, run, "Free up " + lapName + "?", L.person(p) + " loses the laptop now. A recording that is running is finished first.")));
          else acts.push(press("Change", p, (x) => booking.change(b, x)), press("Give", p, (x) => booking.give(b, x)), press("Cancel booking", p, (x) => cancelBooking(b, lapName, x, run)));
        }
        if (owner && p.offered) acts.push(takeBack(p));
        if (p.email !== ctx.me.email && (owner || !p.offered)) acts.push(remove(p));
        const offered = offeredTag(p);
        return item(p, [U.tag(L.ROLE.host), offered ? U.tag(offered, "a", "amber") : null], L.hostLine(p, names, Date.now()), acts);
      }
      function hosts() {
        const rows = list.filter((p) => p.role === "host");
        const head = el("div", { class: "lb-head lb-hosts" }, el("h2", null, "Hosts"), el("span", { class: "lb-muted" }, "Everybody with a booking that has not ended"));
        if (rows.length) return [head, el("ul", { class: "lb-rows" }, ...rows.map(hostRow))];
        const next = laps.length ? U.btn("Schedule for somebody", "primary", (b) => booking.schedule(b)) : U.link("Add a laptop", href("laptops") + "&add=1", "soft");
        return [head, U.empty("clock", "No hosts", laps.length ? "A booking makes somebody a host. Schedule a time for them, or they ask for one." : "A booking makes somebody a host. Add a laptop first, then schedule a time.", next)];
      }
      function draw() {
        const add = owner ? U.btn("", "primary", addAdmin) : null;
        if (add) add.append(U.icon("personplus"), "Add admin");
        out.replaceChildren(el("div", { class: "lb-wide std" }, el("div", { class: "lb-head" }, el("h1", null, "People"), el("span", { class: "lb-muted" }, list.length + " in this lab"), el("span", { class: "sp" }), add),
          el("ul", { class: "lb-rows" }, ...list.filter((p) => p.role !== "host").map(memberRow)), ...hosts()));
      }
      U.onReturn(run);
    }

    // ---- history (screen 7b)
    function history2() {
      const items = [];
      let next = 0, names = {};
      const run = view(async () => {
        const [a, p] = await Promise.all([call("/history"), call("/people")]);
        if (a.status !== 200) return a;
        names = p.status === 200 ? Object.fromEntries((p.body.people || []).filter((x) => x.name).map((x) => [x.email, x.name])) : {};
        items.length = 0; items.push(...(a.body.items || [])); next = a.body.next || 0; draw(); return true;
      });
      function row(it) {
        const name = it.who ? names[it.who] || it.who : "";
        return el("li", { class: "lb-row lb-hist" }, el("span", { class: "lb-sub" }, L.cap(L.when(it.at, Date.now()))), name ? U.avatar(names[it.who], it.who, true) : el("span"),
          el("p", null, name ? el("b", null, name) : null, (name ? " " : "") + L.history(it)));
      }
      function draw(focusAt) {
        const list = el("ul", { class: "lb-rows" }, ...items.map(row));
        const more = next ? U.btn("Show older", "soft", async (b) => {
          b.disabled = true;
          const r = await call("/history?before=" + U.enc(next));
          if (r.status !== 200) { b.disabled = false; return Sh.toast(U.why(r, "Couldn’t read more."), true); }
          const at = items.length;
          items.push(...(r.body.items || [])); next = r.body.next || 0; draw(at);
        }) : null;
        out.replaceChildren(el("div", { class: "lb-narrow mid2" }, U.head("History", "What admins did, newest first."),
          items.length ? list : U.empty("clock", "Nothing yet", "What admins do in this lab is listed here."), more ? el("div", { class: "lb-actions center" }, more) : null));
        const first = focusAt !== undefined && list.children[focusAt];
        if (first) { first.setAttribute("tabindex", "-1"); first.focus({ preventScroll: true }); }
      }
      U.onReturn(run);
    }

    ({ requests, calendar, laptops, people, history: history2 })[tab]();
  }
  start();
})();
