// /app/planned/ (docs/specs/crew-invites.md): the owner's planned sessions and their crew invites. New plan, Invite (by email, with a role), Copy link,
// New link (resend), Revoke, Cancel. The server keeps only a hash of each link, so a link is shown right after it is made and never again (I9).
"use strict";
(function () {
  const S = window.GreenroomSignin, R = window.AppRules, Sh = window.GreenroomShell, U = window.GreenroomUpcoming, el = S.el;
  let mailState = "";   // the sender\u2019s own Zoho Mail: "on" once allowed (a resend then goes from their address)
  const links = new Map();   // invite id -> the link, from this page's own create or resend answers
  let plans = [], box = null, ctx = null;

  const badge = (text, tone) => el("span", { class: "badge pl-" + tone }, text);
  const say = (r, fallback) => Sh.toast((r.body && r.body.error) || fallback, true);

  async function copy(text, note) {
    try { await navigator.clipboard.writeText(text); Sh.toast(note || "Link copied."); }
    catch (_) { window.prompt("Copy this link", text); }
  }

  async function load() {
    const r = await S.api("/api/plans");
    if (r.status !== 200) { box.replaceChildren(Sh.empty("clock", "Couldn’t load your scheduled sessions", "Check your connection, then try again.", Object.assign(el("button", { class: "btn", type: "button" }, "Reload"), {}))); box.querySelector("button").addEventListener("click", () => location.reload()); return; }
    plans = (r.body.plans || []).concat((r.body.hosting || []).map((h) => ({ ...h, hostingFor: true })));
    draw();
  }

  // ---- a plan and its people
  function inviteRow(p, i) {
    const line = R.inviteLine(i), link = links.get(i.id);
    const acts = el("div", { class: "pl-acts" });
    if (link) { const b = el("button", { class: "btn small", type: "button" }, Sh.icon("link"), "Copy link"); b.addEventListener("click", () => copy(link)); acts.append(b); }
    if (i.state === "pending") {
      const again = el("button", { class: "btn small ghost", type: "button" }, R.resendLabel(mailState, link ? "New link" : line.copy ? "Get a new link" : "Resend"));
      again.addEventListener("click", async () => {
        again.disabled = true;
        const r = await S.api("/api/plans/" + p.id + "/invites/" + i.id + "/resend", "POST", {});
        if (r.status !== 200) { again.disabled = false; return say(r, "Couldn’t make a new link."); }
        links.set(String(r.body.invite.id), r.body.invite.link);
        Sh.toast(r.body.invite.mail === "sent" ? "New link sent. The old one stopped working." : "New link made. The old one stopped working.");
        await load();
      });
      acts.append(again);
    }
    const out = el("button", { class: "btn small ghost danger", type: "button", "aria-label": "Withdraw the invite for " + i.email }, "Revoke");
    out.addEventListener("click", async () => {
      out.disabled = true;
      const r = await S.api("/api/plans/" + p.id + "/invites/" + i.id + "/revoke", "POST", {});
      if (r.status !== 200) { out.disabled = false; return say(r, "Couldn’t withdraw it."); }
      links.delete(i.id); await load();
    });
    acts.append(out);
    return el("li", { class: "pl-person" }, Sh.avatar("", i.email, "sm"), el("div", { class: "grow" }, el("b", null, i.email), el("span", null, R.roleName(i.role))), badge(line.label, line.tone), acts);
  }

  function planCard(p) {
    const tag = R.planTag(p), can = R.planActions(p);
    const acts = el("div", { class: "pl-head-acts" });
    if (can.invite) { const b = el("button", { class: "btn small primary", type: "button" }, Sh.icon("plus"), "Invite"); b.addEventListener("click", () => inviteDialog(p, b)); acts.append(b); }
    if (can.edit) { const b = el("button", { class: "btn small ghost", type: "button" }, "Edit"); b.addEventListener("click", () => planDialog(p, b)); acts.append(b); }
    if (can.cancel) { const b = el("button", { class: "btn small ghost danger", type: "button" }, "Cancel session"); b.addEventListener("click", () => cancelDialog(p, b)); acts.append(b); }
    const n = p.invites.length;
    const g = R.splitInvites(p.invites);   // I44: crew and presenters are listed apart
    const group = (title, list) => [title ? el("h3", { class: "pl-group" }, title) : null, el("ul", { class: "list pl-people" }, ...list.map((i) => inviteRow(p, i)))].filter(Boolean);
    const who = n ? el("div", { class: "pl-groups" }, ...(g.presenters.length ? [].concat(g.crew.length ? group("Crew", g.crew) : [], group("Presenters", g.presenters)) : group(null, g.crew))) : el("p", { class: "pl-none" }, can.invite ? "Nobody invited yet. Invite the people who will run this with you." : "Nobody was invited.");
    return el("section", { class: "card pl" + (p.state === "live" ? " live" : ""), "aria-label": p.title },
      el("div", { class: "pl-head" }, el("div", { class: "pl-t" }, el("h2", null, p.title), el("p", { class: "facts" }, U.when(p.plannedAt, p.state), n ? " · " + R.inviteSummary(p.invites) : "", R.hostLine(p) ? " · " + R.hostLine(p) : "", p.hostingFor ? " · You’re hosting, planned by " + (p.ownerName || "someone") : "")), badge(tag.label, tag.tone), acts), who);
  }

  function draw() {
    const list = R.planOrder(plans);
    if (!list.length) {
      const b = el("button", { class: "btn primary", type: "button" }, Sh.icon("plus"), "Schedule a session");
      b.addEventListener("click", () => planDialog(null, b));
      box.replaceChildren(Sh.empty("calendar", "No scheduled sessions yet", "Schedule a session, invite your crew by email, and they walk straight in with their role when you start it from Greenroom on your Mac.", b));
      return;
    }
    box.replaceChildren(...list.map(planCard));
  }

  // ---- dialogs
  function planDialog(p, opener) {
    Sh.dialog(p ? "Edit" : "Schedule a session", (body, close) => {
      const title = el("input", { class: "field", id: "pt", type: "text", maxlength: "120", value: p ? p.title : "", placeholder: "Optics, week 3", autocomplete: "off" });
      const day = new Date(); day.setDate(day.getDate() + 1); day.setMinutes(0, 0, 0);
      const at = el("input", { class: "field", id: "pa", type: "datetime-local", value: R.toLocalInput(p && p.plannedAt ? p.plannedAt : day.getTime()) });
      const hostF = window.GreenroomPeopleField.create({ id: "ph", label: "Host", placeholder: "You, or type a name", value: p && p.host ? p.host.email : "" }), host = hostF.input;   // people-picker.md P13
      const msg = el("p", { class: "msg", role: "status" });
      const go = el("button", { class: "btn primary", type: "submit" }, p ? "Save" : "Schedule");
      const form = el("form", { class: "pl-form", novalidate: true },
        el("div", null, el("label", { class: "label", for: "pt" }, "Name"), title), el("div", null, el("label", { class: "label", for: "pa" }, "Date and time"), at), el("div", null, el("label", { class: "label", for: "ph" }, "Host"), hostF.root, el("p", { class: "pl-help" }, "Leave it empty and you host. Or type the email of the person who will start it from Greenroom on their Mac. They get an email, and can invite people and see who is coming.")), msg,
        el("div", { class: "row end" }, el("button", { class: "btn ghost", type: "button", id: "px" }, "Not now"), go));
      form.querySelector("#px").addEventListener("click", close);
      form.addEventListener("submit", async (e) => {
        e.preventDefault();
        const ms = R.fromLocalInput(at.value);
        if (!ms) { msg.textContent = "Pick a date and time."; msg.className = "msg err"; return; }
        go.disabled = true; msg.textContent = ""; msg.className = "msg";
        const r = p ? await S.api("/api/plans/" + p.id + "/rename", "POST", { title: title.value, plannedAt: ms, host: host.value.trim() }) : await S.api("/api/plans", "POST", { title: title.value, plannedAt: ms, host: host.value.trim() });
        if (r.status !== 200) { go.disabled = false; msg.textContent = (r.body && r.body.error) || "Couldn’t save. Try again."; msg.className = "msg err"; return; }
        close(); await load();
        if (!p) { Sh.toast("Session scheduled. Now invite your crew."); const made = plans.find((x) => x.id === r.body.plan.id); if (made) inviteDialog(made, null); }
      });
      body.append(form); setTimeout(() => title.focus(), 0);
    }, opener);
  }

  function cancelDialog(p, opener) {
    Sh.dialog("Cancel this scheduled session?", (body, close) => {
      const go = el("button", { class: "btn danger", type: "button" }, "Cancel session");
      go.addEventListener("click", async () => {
        go.disabled = true;
        const r = await S.api("/api/plans/" + p.id + "/cancel", "POST", {});
        if (r.status !== 200) { go.disabled = false; return say(r, "Couldn’t cancel it."); }
        close(); await load(); Sh.toast("Scheduled session cancelled. Its invite links stopped working.");
      });
      const no = el("button", { class: "btn ghost", type: "button" }, "Keep it"); no.addEventListener("click", close);
      body.append(el("p", null, "“" + p.title + "” will not start, and the " + R.plural(p.invites.length, "invite link", "invite links") + " will say it was cancelled."), el("div", { class: "row end" }, no, go));
    }, opener);
  }

  function inviteDialog(p, opener) {
    Sh.dialog("Invite to " + p.title, (body, close) => {
      const emailF = window.GreenroomPeopleField.create({ id: "ie", label: "Person", placeholder: "Add people by name or email" }), email = emailF.input;   // people-picker.md P13
      const role = el("select", { class: "field", id: "ir", "aria-label": "Role" }, el("option", { value: "operator" }, "Operator"), el("option", { value: "moderator" }, "Moderator"), el("option", { value: "presenter" }, "Presenter"));
      const send = el("input", { type: "checkbox", id: "is", checked: true });
      const msg = el("p", { class: "msg", role: "status" });
      const go = el("button", { class: "btn primary", type: "submit" }, "Send invite");
      const help = el("p", { class: "pl-help" }, "An operator runs the show with you (two at most). A moderator looks after questions and notes. A presenter shows their screen and is not part of the crew. They sign in with this email and walk straight in.");
      const form = el("form", { class: "pl-form", novalidate: true },
        el("div", { class: "row" }, el("div", { class: "grow" }, el("label", { class: "label", for: "ie" }, "Person"), emailF.root), el("div", null, el("label", { class: "label", for: "ir" }, "Role"), role)),
        help, el("label", { class: "pl-check" }, send, "Email them the link"), msg, el("div", { class: "row end" }, el("button", { class: "btn ghost", type: "button", id: "ix" }, "Done"), go));
      form.querySelector("#ix").addEventListener("click", close);
      // Where the invite will come from: one small line when the sender has no Mail permission (I12).
      const mn = Sh.mailNote((m) => { mailState = m; }); form.insertBefore(mn.node, msg);
      const result = el("div", { class: "pl-result", hidden: true });
      form.addEventListener("submit", async (e) => {
        e.preventDefault();
        if (!email.value.trim()) { msg.textContent = "Type an email address."; msg.className = "msg err"; email.focus(); return; }
        go.disabled = true; msg.textContent = ""; msg.className = "msg";
        const r = await S.api("/api/plans/" + p.id + "/invites", "POST", { email: email.value, role: role.value, send: send.checked });
        go.disabled = false;
        if (r.status !== 200) { msg.textContent = (r.body && r.body.error) || "Couldn’t invite. Try again."; msg.className = "msg err"; return; }
        const i = r.body.invite; links.set(String(i.id), i.link);
        const res = R.mailResult(i, send.checked);
        const cp = el("button", { class: "btn small", type: "button" }, Sh.icon("link"), "Copy link"); cp.addEventListener("click", () => copy(i.link));
        result.hidden = false; result.replaceChildren(el("b", null, i.email + " · " + R.roleName(i.role)), el("span", { class: "muted" }, res.text), el("div", { class: "pl-linkrow" }, el("input", { class: "field mono", readonly: true, value: i.link, "aria-label": "Invite link" }), cp));
        emailF.setValue(""); email.focus(); await load();
      });
      body.append(form, result); setTimeout(() => email.focus(), 0);
    }, opener);
  }

  async function start() {
    ctx = await Sh.boot({ page: "planned", search: false });
    const c = ctx.content;
    const add = el("button", { class: "btn primary", type: "button" }, Sh.icon("plus"), "Schedule a session");
    add.addEventListener("click", () => planDialog(null, add));
    box = el("div", { class: "pl-list" }, el("div", { class: "skeleton", role: "status", "aria-label": "Loading scheduled sessions" }));
    c.append(el("div", { class: "pl-top" }, el("div", null, el("h2", { class: "hello" }, "Scheduled sessions"), el("p", { class: "sub" }, "Schedule a session and invite your crew by email. They sign in and walk straight in with their role when you start it.")), add), box);
    c.focus({ preventScroll: true });
    await load();
    // Localhost demo only: #demo&dialog=new | edit | invite opens that dialog, for looking at it.
    const dlg = /[#&]dialog=(new|edit|invite)/.exec(location.hash);
    if (dlg && R.isLocal(location.hostname)) { const next = plans.find((p) => p.state === "planned" && !p.expired && !p.hostingFor); if (dlg[1] === "new") planDialog(null, add); else if (next) (dlg[1] === "edit" ? planDialog : inviteDialog)(next, add); }
    setInterval(() => { if (!document.hidden && !document.querySelector("dialog[open]")) load(); }, 20000);   // "Joined" shows up by itself
  }
  start();
})();
