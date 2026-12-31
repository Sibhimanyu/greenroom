// Start a session (drawing 9c): the laptops I may use now, the name, the website, the tasks and the crew. Data: /api/labs/live/laptops and
// POST /api/labs/live. window.LiveStart(ctx, place, started(id, mail)).
"use strict";
(function () {
  const S = window.GreenroomSignin, Sh = window.GreenroomShell, U = window.LabUI, L = window.LabRules, R = window.LiveRules, P = window.LiveParts, el = S.el;

  window.LiveStart = async (ctx, place, started) => {
    const c = ctx.content;
    c.classList.add("lb-page");
    ctx.setTitle("Start a session");
    const back = el("a", { class: "btn soft round", href: "/", "aria-label": "Back" }, P.icon("back"));
    const usable = ctx.labs.filter(L.usable);
    if (!place && usable.length === 1) place = usable[0].place;
    if (!place) {
      c.replaceChildren(el("div", { class: "lb-narrow mid" }, el("div", { class: "lb-head lb-one" }, back, el("div", { class: "t" }, el("h1", null, "Start a session"))),
        usable.length ? el("ul", { class: "lb-rows" }, ...usable.map((l) => el("li", { class: "lb-row lb-book" }, U.named(l.name), U.link("Start in this lab", "/live/?place=" + U.enc(l.place), "white small"))))
          : U.empty("laptop", "No laptops to start on", "Ask a lab’s admins for a booking first.", U.link("Back to Today", "/", "primary"))));
      return;
    }
    const lab = ctx.labs.find((l) => l.place === place);
    if (lab) ctx.bar.setLab(lab.name);

    let laptops = [], workdrive = true, crew = [], busy = false;
    const chosen = new Set(), domain = String(ctx.me.email || "").split("@")[1] || "";
    const lapCard = el("section", { class: "lb-card lv-box", "aria-label": "Laptops" });
    const drive = el("div", null);
    const msg = el("p", { class: "msg err lv-say", role: "alert" });
    const nameIn = el("input", { class: "field", id: "lv-name", type: "text", maxlength: "80", autocomplete: "off" });
    const siteIn = el("input", { class: "field", id: "lv-site", type: "url", maxlength: "500", autocomplete: "off", placeholder: "https://", spellcheck: "false" });

    // ---- tasks
    const taskList = el("ol", { class: "lv-tasks" });
    const addTask = P.btn([P.icon("plus"), "Add task"], "white small", "addtask", () => { if (taskList.children.length < 20) { taskList.append(taskRow()); number(); taskList.lastChild.querySelector("input").focus(); } });
    const number = () => { [...taskList.children].forEach((li, i) => { li.querySelector(".num").textContent = String(i + 1); li.querySelector("input").setAttribute("aria-label", "Task " + (i + 1)); li.querySelector("button").setAttribute("aria-label", "Remove task " + (i + 1)); }); addTask.disabled = taskList.children.length >= 20; };
    function taskRow() {
      const li = el("li", null, el("span", { class: "num" }), el("input", { class: "field", type: "text", maxlength: "200", autocomplete: "off" }));
      li.append(P.btn(P.icon("x"), "white lv-x", "rmtask", () => { li.remove(); number(); addTask.focus(); }));
      li.querySelector("input").addEventListener("keydown", (e) => { if (e.key === "Enter") { e.preventDefault(); addTask.click(); } });
      return li;
    }
    taskList.append(taskRow()); number();

    // ---- crew
    const people = el("ul", { class: "lv-people" });
    const emailIn = el("input", { class: "field", type: "email", maxlength: "254", autocomplete: "off", placeholder: domain ? "Email at " + domain : "Email", "aria-label": "Email of a crew member", spellcheck: "false" });
    const crewMsg = el("p", { class: "msg err", role: "alert" });
    const drawCrew = () => people.replaceChildren(...crew.map((p, i) => {
      const role = U.seg("Role of " + p.email, [{ value: "operator", label: "Operator" }, { value: "moderator", label: "Moderator" }], p.role, (v) => { p.role = v; });
      role.node.classList.add("small");
      return el("li", { class: "lv-person" }, U.avatar("", p.email), U.named(p.email.split("@")[0], p.email), role.node,
        P.btn(P.icon("x"), "soft lv-x", "rm" + i, () => { crew.splice(i, 1); drawCrew(); emailIn.focus(); }, { "aria-label": "Remove " + p.email }));
    }));
    const addPerson = () => {
      const email = emailIn.value.trim().toLowerCase();
      crewMsg.textContent = "";
      if (!email) return true;
      if (!/^[^\s@,]+@[^\s@,]+\.[^\s@,]+$/.test(email)) { crewMsg.textContent = "Type one email address."; return false; }
      if (email === String(ctx.me.email || "").toLowerCase()) { crewMsg.textContent = "You are the host already."; return false; }
      if (crew.length >= 12) { crewMsg.textContent = "At most 12 people."; return false; }
      if (!crew.some((p) => p.email === email)) crew.push({ email, role: "moderator" });
      emailIn.value = ""; drawCrew(); return true;
    };
    emailIn.addEventListener("keydown", (e) => { if (e.key === "Enter") { e.preventDefault(); addPerson(); } });

    // ---- the laptops
    function drawLaptops() {
      const ready = laptops.filter((l) => l.ready);
      for (const id of [...chosen]) if (!ready.some((l) => l.laptop === id)) chosen.delete(id);
      P.patch(lapCard, JSON.stringify([laptops, [...chosen]]), () => [
        el("h2", { class: "lv-h" }, laptops.some((l) => l.until) ? "Laptops booked now" : "Laptops you can use now"),
        laptops.length ? el("ul", { class: "lv-people" }, ...laptops.map((l) => {
          const box = U.check("lv-pick" + (l.ready ? "" : " off"), chosen.has(l.laptop), "Use " + l.name,
            U.named(l.name, [R.laptopLine(l), R.why(l.why)].filter(Boolean).join(" · ")), U.tag(l.online ? "Online" : "Not connected", l.online ? "g" : "off", "sand"));
          box.input.disabled = !l.ready;
          box.input.setAttribute("data-k", "lap" + l.laptop);
          box.input.addEventListener("change", () => { if (box.input.checked) chosen.add(l.laptop); else chosen.delete(l.laptop); msg.textContent = ""; });
          return el("li", null, box.node);
        })) : el("p", { class: "lb-muted" }, "You have no laptop to use right now. Book one, or ask its admins."),
      ]);
      P.patch(drive, String(workdrive), () => (workdrive ? null : el("div", { class: "lb-note" }, el("p", null, "Connect WorkDrive before you record. Recordings go to the host’s WorkDrive."),
        el("div", { class: "lb-actions lb-gap" }, P.btn("Connect WorkDrive", "white small", "drive", () => Sh.connect.open("workdrive"))))));
    }
    let first = true;
    async function load() {
      const r = await U.call(ctx.me, "/live/laptops?place=" + U.enc(place), "GET");
      if (r.status !== 200) {
        if (first) c.replaceChildren(U.failed(r, "the laptops", () => location.reload()));
        return false;
      }
      laptops = r.body.laptops || []; workdrive = r.body.workdrive !== false;
      if (first) for (const l of laptops.filter((l) => l.ready).slice(0, 10)) chosen.add(l.laptop);
      first = false; drawLaptops(); return true;
    }

    const go = el("button", { class: "btn primary", type: "submit" }, "Start session");
    const form = el("form", { novalidate: true, class: "lv-start", autocomplete: "off" },
      el("div", { class: "lb-head lv-starthead" }, back, el("div", { class: "t" }, el("h1", null, "Start a session")), U.link("Cancel", "/", "soft"), go),
      msg,
      el("div", { class: "lv-cols" },
        el("div", null, lapCard, el("section", { class: "lb-card lv-box", "aria-label": "About the session" },
          el("label", { class: "label", for: "lv-name" }, "Name"), nameIn, el("label", { class: "label", for: "lv-site" }, "Website to test"), siteIn), drive),
        el("div", null,
          el("section", { class: "lb-card lv-box", "aria-label": "Tasks" }, el("h2", { class: "lv-h" }, "Tasks"), taskList, el("div", null, addTask)),
          el("section", { class: "lb-card lv-box", "aria-label": "Crew" }, el("h2", { class: "lv-h" }, "Crew"),
            el("p", { class: "lb-sub" }, "You host. Operators can control and record. Moderators watch, talk and write."), people,
            el("div", { class: "lv-add" }, emailIn, P.btn("Add", "white", "addperson", addPerson)), crewMsg))));
    form.addEventListener("submit", async (e) => {
      e.preventDefault();
      if (busy) return;
      // An address typed but not yet added is meant.
      if (!addPerson()) return emailIn.focus();
      const name = nameIn.value.trim(), website = siteIn.value.trim(), ids = laptops.map((l) => l.laptop).filter((id) => chosen.has(id));
      const wrong = R.startProblem({ laptops: ids, name, website });
      msg.textContent = wrong;
      if (wrong) return;
      busy = true; go.disabled = true;
      const tasks = [...taskList.querySelectorAll("input")].map((i) => i.value.trim()).filter(Boolean);
      const r = await U.call(ctx.me, "/live", "POST", { place, name, website, tasks, laptops: ids, crew, tz: Intl.DateTimeFormat().resolvedOptions().timeZone });
      busy = false; go.disabled = false;
      if (r.status === 200) return started(r.body.session, r.body.mail);
      msg.textContent = R.startError(r.body, laptops) || U.why(r, "Couldn’t start the session.");
      await load();
    });

    c.replaceChildren(U.loading());
    if (!(await load())) return;
    c.replaceChildren(form);
    // A laptop may come online or be taken while the form is filled in.
    const again = setInterval(() => { if (!form.isConnected) return clearInterval(again); if (!document.hidden && !busy) load(); }, 10000);
  };
})();
