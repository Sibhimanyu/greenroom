// /admin/?place=&tab=laptops&laptop= : one laptop (screens 6b to 6g, docs/specs/lab-admin.md LA7): its agent, what it can be asked to do,
// what it reports and what was asked of it lately. What shows in which state is LabRules.laptopPage; here it is only drawn.
"use strict";
(function () {
  const S = window.GreenroomSignin, Sh = window.GreenroomShell, L = window.LabRules, U = window.LabUI, el = S.el;

  // Keeps a page that reads itself again from jumping: draws only what changed, never under a dialog, and gives the focus back.
  function keeper(out) {
    let shown = "", timer = 0;
    return {
      draw(data, draw) {
        const next = JSON.stringify(data) + Math.floor(Date.now() / 60000);
        if (next === shown) return;
        shown = next;
        const on = out.contains(document.activeElement) ? document.activeElement.getAttribute("data-k") : null;
        const inside = out.contains(document.activeElement);
        draw();
        if (!inside) return;
        const again = on && out.querySelector("[data-k='" + on + "']");
        const to = again || out.querySelector("h1");
        if (to) { if (!again) to.setAttribute("tabindex", "-1"); to.focus({ preventScroll: true }); }
      },
      // Read again in `ms` (0: not until the page is looked at again).
      again(run, ms) {
        clearTimeout(timer);
        if (ms) timer = setTimeout(() => { if (document.hidden || document.querySelector("dialog[open], [role=menu]")) return this.again(run, ms); run(); }, ms);
      },
    };
  }
  // How soon to read again: soon while a laptop that can answer has something to do, slowly while something only waits, else not at all.
  function pace(requests, joining) {
    if (joining || requests.some((r) => r.state === "started" || (r.state === "waiting" && r.online))) return 5000;
    return requests.some((r) => r.state === "waiting") ? 30000 : 0;
  }

  const WORDS = {
    reset: { name: "Reset for next tester", what: "Quits open apps and empties the clipboard. No files are deleted.", yes: "Reset" },
    lock: { name: "Lock", what: "Locks the screen. The password is needed to get back in.", yes: "Lock" },
    sleep: { name: "Sleep", what: "Puts it to sleep. It takes no requests until it wakes.", yes: "Sleep" },
    restart: { name: "Restart laptop", what: "Closes everything and starts the laptop again.", yes: "Restart" },
  };
  // The requests that ask first.
  const ASKS = {
    reset: (n) => ({ title: "Reset " + n + " for the next tester?", words: ["Open apps are quit. An app with unsaved work is left open, and this page names it.", "The clipboard is emptied.", "No files are deleted."], yes: "Reset", cls: "primary" }),
    restart: (n) => ({ title: "Restart " + n + "?", words: "Everything open on it closes, and work that is not saved may be lost. It is offline for a few minutes.", yes: "Restart", cls: "stop" }),
    restart_agent: (n) => ({ title: "Restart the agent on " + n + "?", words: "The laptop stays on. It may show as offline for a moment.", yes: "Restart agent", cls: "primary" }),
  };

  // o: {me, lab, id, out, view(load), call(path, method, data), back}
  function page(o) {
    const { out, call } = o;
    const path = "/laptops/" + U.enc(o.id);
    const keep = keeper(out);
    let data = null, gone = false;
    const run = o.view(async () => {
      const r = await call(path);
      if (r.status === 404) {
        gone = true; keep.again(run, 0);
        out.replaceChildren(U.empty("laptop", "Laptop not found", "It was removed from " + o.lab.name + ", or the address is wrong.", U.link("Back to laptops", o.back, "soft")));
        return true;
      }
      if (r.status !== 200) return r;
      data = r.body;
      keep.draw(data, draw);
      keep.again(run, data.laptop.waking === "trying" ? 5000 : pace((data.requests || []).map((x) => ({ state: x.state, online: data.laptop.online })), false));
      return true;
    });

    const key = (k) => ({ "data-k": k });
    // The page is read again only after a dialog has closed and given the focus back, so that the focus is not lost with its button.
    // A button that is busy is not disabled: that would drop the focus too.
    const later = () => setTimeout(run, 0);
    let busy = false;
    async function send(verb) {
      if (busy) return "";
      busy = true;
      const r = await call(path + "/care", "POST", { verb });
      busy = false;
      later();
      if (r.status === 404) return "This laptop was removed.";
      if (r.status !== 200) return U.why(r, "Couldn’t ask the laptop.");
      // A wake says on the page how it goes.
      if (verb !== "wake") Sh.toast(verb === "screen_on" ? "Asked " + data.laptop.name + " to turn its screen on." : "Asked " + data.laptop.name + " for " + L.verb(verb).a + "."); return "";
    }
    // A button for a request: the ones that can lose work ask first.
    function ask(verb, label, cls, k) {
      return U.btn(label, cls, async (b) => {
        const lapName = data.laptop.name;
        if (ASKS[verb]) return U.confirm({ ...ASKS[verb](lapName), opener: b, run: () => send(verb) });
        const said = await send(verb);
        if (said) Sh.toast(said, true);
      }, Object.assign({ "aria-label": verb === "update" ? label + " " + data.laptop.name : WORDS[verb] ? WORDS[verb].name : label }, key(k || verb)));
    }
    const cancel = (q) => U.btn(q.button, "white small", async () => {
      if (busy) return;
      busy = true;
      const r = await call(path + "/care/" + U.enc(q.id), "DELETE", {});
      if (r.status !== 200) Sh.toast(U.why(r, "It is not waiting any more."), true);
      else Sh.toast("Cancelled.");
      busy = false;
      run();
    }, key("cancel-" + q.id));

    const card = (label, ...kids) => el("section", { class: "lb-card pad", "aria-label": label }, ...kids);
    const note = (n) => el("div", { class: "lb-note" + (n.bad ? " bad" : ""), role: "status" }, el("p", { class: "b" }, n.title), el("p", null, n.text));
    const rename = (p) => U.btn("Rename", "soft", (b) => U.ask({
      title: "Rename laptop", label: "Laptop name", value: p.name, yes: "Rename", opener: b,
      run: async (t) => {
        if (!t) return "Give the laptop a name.";
        const r = await call(path, "PATCH", { name: t });
        if (r.status === 404) { run(); return ""; }
        if (r.status !== 200) return U.why(r, "Couldn’t rename.");
        run(); return "";
      },
    }), key("rename"));
    const remove = (p) => U.btn("Remove from lab", "ghost small danger", async (b) => {
      b.disabled = true;
      const u = await call(path + "/unsent");
      b.disabled = false;
      const waiting = u.status === 200 ? L.unsentWords(u.body.unsent, p.name) : "";
      U.confirm({
        title: "Remove " + p.name + " from the lab?", words: [waiting, "It leaves " + o.lab.name + " and its bookings are cancelled. To use it again you add it with a new code."].filter(Boolean), yes: "Remove", opener: b,
        run: async () => {
          const r = await call(path, "DELETE");
          if (r.status !== 200 && r.status !== 404) return U.why(r, "Couldn’t remove it.");
          keep.again(run, 0); location.href = o.back; return "";
        },
      });
    }, key("remove"));
    const press = (verb, label) => U.btn(label, "white small", async () => { const said = await send(verb); if (said) Sh.toast(said, true); }, key(verb));
    // LA15: whether it is held awake while plugged in.
    function stays(p, on) {
      const s = U.check("lb-line switch", on, "Stay online when plugged in", "Stay online when plugged in");
      s.input.setAttribute("data-k", "stay");
      s.input.addEventListener("change", async () => {
        const r = await call(path, "PATCH", { stayOnline: s.input.checked });
        if (r.status !== 200) { s.input.checked = !s.input.checked; Sh.toast(U.why(r, "That cannot be saved."), true); }
        run();
      });
      return card("Stays online", el("h3", null, "Stays online"), s.node, el("p", { class: "lb-sub" }, on ? "Its screen still turns off and locks as its own settings say." : "It may go to sleep when nothing is running."));
    }
    const free = (p, who) => U.btn("Free up", "white", (b) => U.confirm({
      title: "Free up " + p.name + "?", words: who + " loses the laptop now. A recording that is running is finished first.", yes: "Free up", opener: b,
      run: async () => {
        const r = await call(path + "/free", "POST", {});
        if (r.status === 409) { Sh.toast(p.name + " is already free."); run(); return ""; }
        if (r.status !== 200) return U.why(r, "Couldn’t free it up.");
        Sh.toast(p.name + " is free." + window.LabPeople.sent(r.body.mail), r.body.mail === "not_sent"); run(); return "";
      },
    }), key("free"));

    function draw() {
      if (gone) return;
      const p = data.laptop, now = Date.now(), m = L.laptopPage(data, now);
      const left = [];
      if (m.needs) left.push(U.notice(m.needs + ". Nothing can be started on it until then.", true));
      if (m.states.length) left.push(card("Now", ...m.states.map((t) => el("p", { class: "b" }, t)), m.wakeScreen ? el("div", { class: "lb-actions lb-gap2" }, press("screen_on", "Wake screen")) : null));
      if (p.asleep || m.tryWake || m.waking) left.push(card("Wake", el("h3", null, p.asleep ? "Asleep" : "Offline"), p.asleep ? el("p", { class: "lb-sub lb-gap" }, L.asleep(p.name) + ".") : null,
        m.waking ? el("p", { class: "lb-sub", role: "status" }, m.waking) : null,
        m.tryWake ? el("div", { class: "lb-actions lb-gap2" }, press("wake", "Try to wake it")) : null));
      if (m.using) left.push(card("Booking", el("div", { class: "lb-split" }, el("div", null, el("h3", null, m.using.title), el("p", { class: "lb-sub" }, m.using.line)), free(p, m.using.name))));

      if (m.progress) {
        left.push(card("Agent", el("h3", null, m.progress.title), el("p", { class: "b lb-gap", role: "status" }, m.progress.line),
          m.progress.steps.length ? el("p", { class: "lb-sub" }, "What the laptop does now:") : null,
          m.progress.steps.length ? el("ol", { class: "lb-todo" }, ...m.progress.steps.map((t, i) => el("li", null, el("span", { "aria-hidden": "true" }, String(i + 1)), t))) : null));
      } else {
        const buttons = [m.update ? ask("update", m.update, "primary", "update") : null, m.restartAgent ? ask("restart_agent", "Restart agent", "white") : null].filter(Boolean);
        left.push(card("Agent", el("h3", null, "Agent"),
          el("p", { class: "b lb-gap" }, p.version ? "Version " + p.version : "Version not known", m.behind ? el("span", { class: "lb-amber lb-small lb-beside" }, m.behind) : null),
          m.words ? el("p", { class: "lb-sub" }, m.words) : null,
          m.unknown ? el("p", { class: "lb-sub" }, "Nothing known yet. It shows once the laptop checks in.") : null,
          m.install ? el("p", { class: "lb-sub" }, "This agent is too old to take requests. Run the install command on the laptop once. After that it can be updated from here.") : null,
          ...(m.install ? window.LabJoin.install(p.os) : []),
          ...m.notes.filter((n) => n.update).map(note),
          buttons.length ? el("div", { class: "lb-actions lb-gap2" }, ...buttons) : null));
      }
      for (const q of m.queued) left.push(card(q.title, el("h3", null, q.title), el("p", { class: "lb-sub lb-gap", role: "status" }, q.text), el("div", { class: "lb-actions lb-gap2" }, cancel(q))));

      // What became of the last other request is said beside the actions.
      const said = m.notes.filter((n) => !n.update).map(note);
      left.push(m.actions.length
        ? card("Actions", el("h3", null, "Actions"), ...said, el("ul", { class: "lb-rows lb-acts" }, ...m.actions.map((v) => el("li", null, el("div", null, el("p", { class: "b" }, WORDS[v].name), el("p", { class: "lb-sub" }, WORDS[v].what)), ask(v, WORDS[v].yes, "soft small")))))
        : card("Actions", el("h3", null, m.blockedTitle), ...said, el("p", { class: "lb-muted lb-gap" }, m.blocked)));

      const h = m.health;
      const health = card("Health", el("div", { class: "lb-split" }, el("h3", null, "Health"), m.healthOld ? U.tag(m.healthOld, null, "amber") : null),
        h.items.length ? el("ul", { class: "lb-rows lb-health" + (m.healthOld ? " old" : "") }, ...h.items.map((x) => el("li", null, el("span", null, x.label), el("span", { class: x.on ? "on" : "off" }, x.on && !m.healthOld ? U.icon("check") : null, x.on ? "On" : "Off")))) : null,
        m.lowDisk ? el("p", { class: "lb-err lb-gap2" }, m.lowDisk) : null,
        h.summary ? el("p", { class: "lb-sub lb-gap2" }, h.summary) : null,
        h.items.length || h.summary ? null : el("p", { class: "lb-muted lb-gap" }, m.install ? "This agent does not report its health." : m.unknown ? "Nothing known yet." : "The laptop reports nothing here."));

      const rows = (data.requests || []).slice().sort((a, b) => b.asked - a.asked).slice(0, 5);
      const history = card("Recent history", el("h3", null, "Recent history"), rows.length
        ? el("ul", { class: "lb-rows lb-past" }, ...rows.map((r) => el("li", null, el("span", { class: "lb-sub" }, L.cap(L.when(r.done || r.asked, now))), U.avatar(r.name, r.by, true),
          el("p", null, el("b", null, r.name || r.by), " " + L.careSaid(r)))))
        : el("p", { class: "lb-muted lb-gap" }, "Nothing has been asked of this laptop yet."));

      const back = U.link("", o.back, "soft round prev");
      back.append(U.icon("chev")); back.setAttribute("aria-label", "Back to laptops"); back.setAttribute("data-k", "back");
      out.replaceChildren(el("div", { class: "lb-wide std" },
        el("div", { class: "lb-head lb-one" }, back, el("div", { class: "t" }, el("div", { class: "lb-title" }, el("h1", null, p.name), U.tag(m.tag.word, m.tag.dot, m.tag.cls || "sand")), el("p", null, m.sub)), rename(p)),
        el("div", { class: "lb-cols" }, el("div", null, ...left), el("div", null, health, m.stayOnline === null ? null : stays(p, m.stayOnline), m.windows ? el("p", { class: "lb-sub" }, m.windows) : null, history,
          el("div", { class: "lb-apart" }, el("p", { class: "lb-sub" }, "Takes this laptop out of " + o.lab.name + "."), remove(p))))));
      document.title = p.name + " - Greenroom Lab";
    }
    U.onReturn(run);
  }

  window.LabLaptop = { page, keeper, pace };
})();
