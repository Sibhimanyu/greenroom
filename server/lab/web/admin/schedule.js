// The calendar's two sheets for an owner or admin (docs/specs/lab-admin.md LA8): schedule for somebody, and give a booking to somebody else.
// LabSchedule.create({me, call, tz, laptops(), nameOf(email), shownWeek(), done(firstDayMs), reload()}) -> {schedule(opener), give(booking, opener)}
"use strict";
(function () {
  const S = window.GreenroomSignin, Sh = window.GreenroomShell, L = window.LabRules, U = window.LabUI, el = S.el;
  const EMAIL = /^[^\s@,]+@[^\s@,]+\.[^\s@,]+$/;

  function create(o) {
    const nameOf = (id) => (o.laptops().find((p) => p.laptop === id) || {}).name || "a laptop";
    const person = (email) => o.nameOf(email.toLowerCase()) || email;
    const mine = (email) => email.toLowerCase() === String(o.me.email).toLowerCase();
    // The org's people picker, under a label of its own.
    function who(label, onChange) {
      const field = window.GreenroomPeopleField.create({ id: "lb-who", label, placeholder: "Name or address", onChange });
      return { node: el("div", null, el("label", { class: "label", for: "lb-who" }, label), field.root), field, email: () => field.value().trim() };
    }
    const said = (msg, text) => { msg.textContent = text; msg.className = "msg err"; msg.scrollIntoView({ block: "nearest" }); };

    function schedule(opener) {
      const d = U.dialog("Schedule for somebody", (body, close) => {
        const msg = el("p", { class: "msg", role: "alert" });
        const person0 = who("Who");
        const tiles = o.laptops().map((p) => {
          const under = el("p", { class: "lb-sub" }, p.kind);
          const x = U.check("lb-choice", o.laptops().length === 1, p.name + (p.kind ? ", " + p.kind : ""), U.laptopBox(), el("div", { class: "lb-named" }, el("p", { class: "lb-name" }, p.name), under));
          x.input.addEventListener("change", clear);
          return { p, under, ...x };
        });
        // "Taken by" belongs to what was sent; any change takes it back.
        function clear() {
          for (const t of tiles) { t.node.classList.remove("busy"); t.under.textContent = t.p.kind; t.input.setAttribute("aria-label", t.p.name + (t.p.kind ? ", " + t.p.kind : "")); }
          msg.textContent = "";
        }
        const tomorrow = L.addDays(L.dayStart(Date.now()), 1);
        const first = Math.max(tomorrow, o.shownWeek());
        const to = U.dateField("To", first, { onChange: clear });
        const from = U.dateField("From", first, { onChange: (t) => { if (to.value() < t) to.set(t); clear(); } });
        const hours = U.hoursField("Hours each day", 10 * 60, 13 * 60, clear);
        const about = el("input", { class: "field", type: "text", id: "lb-for", maxlength: "1000", autocomplete: "off", style: "width:100%" });
        const go = el("button", { class: "btn primary", type: "submit" }, "Schedule");
        const form = el("form", { novalidate: true, class: "lb-form" }, person0.node,
          el("fieldset", null, el("legend", { class: "label" }, "Laptops"), el("div", { class: "lb-choices" }, ...tiles.map((t) => t.node))),
          el("div", { class: "lb-two-dates" }, from.node, to.node), hours.node,
          el("div", null, el("label", { class: "label", for: "lb-for" }, "What is it for? (if you like)"), about),
          msg, el("div", { class: "lb-foot end" }, U.btn("Cancel", "soft", close), go));
        form.addEventListener("submit", async (e) => {
          e.preventDefault();
          clear();
          const email = person0.email(), laps = tiles.filter((t) => t.input.checked).map((t) => t.p.laptop);
          if (!EMAIL.test(email)) return said(msg, "Type one email address.");
          if (!laps.length) return said(msg, "Choose at least one laptop.");
          if (laps.length > 20) return said(msg, "Choose 20 laptops at most.");
          const days = L.days(from.value(), to.value(), hours.start(), hours.end(), Date.now());
          if (days.error) return said(msg, days.error);
          go.disabled = true;
          const r = await o.call("/schedule", "POST", { email, laptops: laps, days: days.days, about: about.value.trim(), tz: o.tz() });
          go.disabled = false;
          if (r.status === 409 && r.body.code === "taken") {
            for (const t of r.body.taken || []) {
              const tile = tiles.find((x) => x.p.laptop === t.laptop);
              if (!tile) continue;
              const word = t.held ? "Taken by " + (t.held.name || t.held.email) : "Taken";
              tile.node.classList.add("busy"); tile.under.textContent = word; tile.input.setAttribute("aria-label", tile.p.name + ", " + word);
            }
            return said(msg, L.scheduleTaken(r.body.taken, nameOf));
          }
          if (r.status !== 200) return said(msg, U.why(r, "Couldn’t schedule it."));
          close();
          const name = r.body.name || person(r.body.email);
          Sh.toast("Scheduled." + (r.body.mail === "sent" ? " " + name + " gets an email." : window.LabPeople.sent(r.body.mail)), r.body.mail === "not_sent");
          o.done(days.days[0].starts);
        });
        body.append(form);
        setTimeout(() => person0.field.focus(), 0);
      }, opener);
      d.classList.add("wide");
    }

    // The whole booking of the row that was pressed: every laptop and day that has not ended.
    function give(b, opener) {
      const names = L.list(b.whole.laptops.map(nameOf)), when = L.dateRange(b.whole.days.map((x) => x.starts)) + ", " + L.hoursLabel(b.whole.days);
      const from = b.name || person(b.email);
      U.dialog("Give to somebody else", (body, close) => {
        const msg = el("p", { class: "msg", role: "alert" }), both = el("p", { class: "lb-muted" });
        let next = null;
        const words = () => {
          const email = next ? next.email() : "";
          const to = EMAIL.test(email) ? person(email) : "";
          const told = [mine(b.email) ? "" : from, to && !mine(email) ? to : ""].filter(Boolean);
          both.textContent = !to && !mine(b.email) ? "Both of them get an email." : !told.length ? "" : told.length === 2 ? told[0] + " and " + told[1] + " both get an email." : told[0] + " gets an email.";
        };
        next = who("Give to", words);
        words();
        const go = el("button", { class: "btn primary", type: "submit" }, "Give");
        const form = el("form", { novalidate: true, class: "lb-form" }, el("p", { class: "lb-muted" }, names + ", " + when + ". Booked for " + from + " now."),
          next.node, both, msg, el("div", { class: "lb-foot end" }, U.btn("Cancel", "soft", close), go));
        form.addEventListener("submit", async (e) => {
          e.preventDefault();
          msg.textContent = "";
          const email = next.email();
          if (!EMAIL.test(email)) return said(msg, "Type one email address.");
          go.disabled = true;
          const r = await o.call("/requests/" + U.enc(b.request) + "/give", "POST", { email, tz: o.tz() });
          go.disabled = false;
          if (r.status === 404) { close(); Sh.toast("That booking had already ended, or was cancelled or given on.", true); return o.reload(); }
          if (r.status === 409 && (r.body.code === "running" || r.body.code === "changed")) o.reload();
          if (r.status !== 200) return said(msg, U.why(r, "Couldn’t give it."));
          close();
          const to = r.body.name || person(r.body.email);
          const told = [mine(b.email) ? "" : from, mine(r.body.email) ? "" : to].filter(Boolean);
          const mailed = r.body.mail !== "sent" ? window.LabPeople.sent(r.body.mail) : " " + L.list(told) + (told.length === 1 ? " gets" : " get") + " an email.";
          Sh.toast("Given to " + to + "." + mailed, r.body.mail === "not_sent");
          o.reload();
        });
        body.append(form);
        setTimeout(() => next.field.focus(), 0);
      }, opener);
    }

    return { schedule, give };
  }

  window.LabSchedule = { create };
})();
