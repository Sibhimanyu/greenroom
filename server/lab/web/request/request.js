// /request/?place=&laptop= asks for laptops (or books them, for a host with no end date); &request= shows what became of one (screens 3a, 3b).
"use strict";
(function () {
  const S = window.GreenroomSignin, Sh = window.GreenroomShell, L = window.LabRules, U = window.LabUI, el = S.el;
  const q = new URLSearchParams(location.search), place = q.get("place") || "";

  async function start() {
    const find = (labs) => labs.find((l) => l.place === place);
    const ctx = await Sh.boot({ page: "request", title: "Ask to use a lab", nav: "", lab: (labs) => (find(labs) || {}).name || "" });
    const c = ctx.content;
    c.classList.add("lb-page");
    const lab = find(ctx.labs);
    const back = () => U.link("Back to the labs", "/", "soft");
    if (ctx.labsError) return c.replaceChildren(U.failed(ctx.labsError, "this lab", () => location.reload()));
    if (!lab) return c.replaceChildren(U.empty("laptop", "That lab is not there", "It may have been deleted.", back()));
    const nameOf = (id) => (lab.laptops.find((p) => p.laptop === id) || {}).name || "a laptop";
    const here = "/request/?place=" + U.enc(place);

    // ---- what became of a request
    async function status(id, mail) {
      ctx.setTitle("Your request");
      c.replaceChildren(U.loading());
      const r = await U.call(ctx.me, "/" + U.enc(place) + "/mine");
      if (r.status !== 200) return c.replaceChildren(U.failed(r, "your request", () => status(id, mail)));
      const mine = (r.body.requests || []).find((x) => x.request === id);
      if (!mine) return c.replaceChildren(U.empty("clock", "That request is gone", "It was cancelled, or its time is over.", back()));
      const asked = mine.rows.filter((x) => x.state === "asked"), held = mine.rows.filter((x) => x.state === "held");
      const rows = asked.length ? asked : held.length ? held : mine.rows;
      const kind = asked.length ? "wait" : held.length ? "yes" : "no";
      const title = { wait: "Waiting for an answer", yes: "The time is yours", no: "Your request was declined" }[kind];
      const h = el("h1", { tabindex: "-1" }, title);
      const words = kind === "wait"
        ? el("p", { class: "lb-muted" }, mail === "not_sent" ? "Your request is waiting for the admins of " + lab.name + "." : "We sent your request to the admins of " + lab.name + ".",
          el("br"), mail === "not_sent" ? "The email to them could not be sent, so you may want to tell them." : "You will get an email at " + ctx.me.email + ".")
        : el("p", { class: "lb-muted" }, kind === "yes" ? "It is booked in " + lab.name + "." : "You can ask again for another time.");
      const facts = el("dl", { class: "lb-card lb-facts" }, ...[["Laptops", L.list(L.laptopNames(rows))], ["Dates", L.dateRange(rows.map((x) => x.starts)) + ", " + L.hoursLabel(rows)], ["Testing", mine.about], ["Booked", L.scheduledBy(rows.find((x) => x.scheduledBy)).replace(/^Scheduled by /, "by ")]]
        .filter((f) => f[1]).flatMap((f) => [el("dt", null, f[0]), el("dd", null, f[1])]));
      const cancel = kind !== "no" ? U.btn(kind === "wait" ? "Cancel request" : "Cancel booking", "soft", (b) => U.confirm({
        title: kind === "wait" ? "Cancel your request?" : "Cancel this booking?", words: kind === "wait" ? "The admins will no longer see it." : "Somebody else can then book the time.",
        yes: kind === "wait" ? "Cancel request" : "Cancel booking", opener: b,
        run: async () => {
          const x = await U.call(ctx.me, "/" + U.enc(place) + "/requests/" + U.enc(id), "DELETE");
          if (x.status !== 200 && x.status !== 404) return U.why(x);
          Sh.toast(x.status === 404 ? "That was already cancelled or over." : "Cancelled.");
          history.replaceState(null, "", here); form(); return "";
        },
      })) : null;
      c.replaceChildren(el("div", { class: "lb-mid lb-answer " + kind },
        el("span", { class: "lb-circle", "aria-hidden": "true" }, U.icon(kind === "yes" ? "check" : kind === "no" ? "x" : "clock")), h, words, facts,
        el("div", { class: "lb-actions" }, cancel, kind !== "wait" ? U.link("Back to the labs", "/", "primary") : U.link("Back to the labs", "/", "ghost"))));
      h.focus({ preventScroll: true });
    }

    // ---- the form
    function form() {
      if (!lab.laptops.length) return c.replaceChildren(U.empty("laptop", "No laptops yet", "There is nothing to ask for in " + lab.name + " yet.", back()));
      const now = Date.now();
      const choices = lab.laptops.map((p, i) => {
        const wanted = q.get("laptop") ? q.get("laptop") === p.laptop : lab.laptops.length === 1 && i === 0;
        const x = U.check("lb-choice", wanted, p.name + ", " + p.kind, U.laptopBox(), U.named(p.name, p.kind));
        x.input.addEventListener("change", words);
        return { p, ...x };
      });
      let tomorrow = L.addDays(L.dayStart(now), 1);
      const to = U.dateField("To", tomorrow);
      const from = U.dateField("From", tomorrow, { onChange: (t) => { if (to.value() < t) to.set(t); } });
      const hours = U.hoursField("Hours each day", 10 * 60, 13 * 60);
      const about = el("textarea", { class: "field", maxlength: "1000", id: "about", rows: "3" });
      const msg = el("p", { class: "msg", role: "alert" });
      const send = el("button", { class: "btn primary", type: "submit" }, "Send request");
      const h = el("h1", null), sub = el("p", { class: "lb-muted" });
      const picked = () => choices.filter((x) => x.input.checked).map((x) => x.p);
      // A host with no end date books free time at once on the laptops their role covers (CR23); everyone else asks.
      const direct = () => !!lab.role && !lab.until && picked().length > 0 && picked().every((p) => p.allowed);
      function words() {
        const d = direct();
        h.textContent = (d ? "Book laptops in " : "Ask to use ") + lab.name;
        sub.textContent = d ? "You can book free time yourself." : "An admin reads this and answers by email.";
        send.textContent = d ? "Book" : "Send request";
      }
      words();
      const f = el("form", { novalidate: true, class: "lb-mid lb-ask" }, el("div", null, h, sub),
        el("div", { class: "lb-card pad" },
          el("fieldset", null, el("legend", { class: "label" }, "Laptops"), el("div", { class: "lb-choices" }, ...choices.map((x) => x.node))),
          el("div", { class: "lb-when" }, from.node, to.node, hours.node),
          el("div", null, el("label", { class: "label", for: "about" }, "What are you testing?"), about)),
        msg,
        el("div", { class: "lb-foot" }, U.link("Back", "/", "ghost"), send));
      const fail = (text) => { msg.textContent = text; msg.className = "msg err"; send.disabled = false; msg.scrollIntoView({ block: "nearest" }); };
      f.addEventListener("submit", async (e) => {
        e.preventDefault();
        msg.textContent = "";
        const laps = picked();
        if (!laps.length) return fail("Choose at least one laptop.");
        if (laps.length > 20) return fail("Ask for 20 laptops at most.");
        const d = L.days(from.value(), to.value(), hours.start(), hours.end(), Date.now());
        if (d.error) return fail(d.error);
        if (!direct() && !about.value.trim()) { about.focus(); return fail("Say what you are testing, so an admin can decide."); }
        send.disabled = true;
        const r = await U.call(ctx.me, "/" + U.enc(place) + "/requests", "POST", { laptops: laps.map((p) => p.laptop), days: d.days, about: about.value.trim(), tz: Intl.DateTimeFormat().resolvedOptions().timeZone });
        if (r.status === 200) { history.replaceState(null, "", here + "&request=" + U.enc(r.body.request)); return status(r.body.request, r.body.mail); }
        if (r.status === 409 && r.body.code === "taken") {
          const taken = r.body.taken || [];
          const names = [...new Set(taken.map((t) => nameOf(t.laptop)))];
          return fail("Nothing was booked. " + names.map((n) => n + " is taken on " + L.dateRange(taken.filter((t) => nameOf(t.laptop) === n).map((t) => t.starts))).join(". ") + ". Choose other days or hours.");
        }
        fail(U.why(r, "Couldn’t send your request."));
      });
      c.replaceChildren(f);
    }

    if (q.get("request")) status(q.get("request")); else form();
  }
  start();
})();
