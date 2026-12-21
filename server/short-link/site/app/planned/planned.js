// /app/planned/ (docs/specs/crew-invites.md): the owner's planned sessions and their crew invites. New plan, Invite (by email, with a role), Copy link,
// New link (resend), Revoke, Cancel. The server keeps only a hash of each link, so a link is shown right after it is made and never again (I9).
"use strict";
(function () {
  const S = window.GreenroomSignin, R = window.AppRules, Sh = window.GreenroomShell, U = window.GreenroomUpcoming, IU = window.GreenroomInviteUI, el = S.el;
  let mailState = "";   // the sender\u2019s own Zoho Mail: "on" once allowed (a resend then goes from their address)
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
  // The pending list is the shared one (shared/invite-ui.js): avatar, role chip, status, when and by whom, Resend and Revoke (with a confirm).
  function peopleList(p, list) {
    return IU.inviteRows({
      invites: list, canAct: () => true, onChange: load,
      resend: async (i) => {
        const r = await S.api("/api/plans/" + p.id + "/invites/" + i.id + "/resend", "POST", {});
        if (r.status === 200 && r.body.invite.mail !== "sent" && r.body.invite.link) copy(r.body.invite.link, "Email not sent. The new link is copied.");   // the old link stopped working
        return r;
      },
      revoke: (i) => S.api("/api/plans/" + p.id + "/invites/" + i.id + "/revoke", "POST", {}),
    });
  }

  function planCard(p) {
    const tag = R.planTag(p), can = R.planActions(p);
    const acts = el("div", { class: "pl-head-acts" });
    if (can.invite) { const b = el("button", { class: "btn small primary", type: "button" }, Sh.icon("plus"), "Invite"); b.addEventListener("click", () => inviteDialog(p, b)); acts.append(b); }
    if (can.edit) { const b = el("button", { class: "btn small ghost", type: "button" }, "Edit"); b.addEventListener("click", () => planDialog(p, b)); acts.append(b); }
    if (can.cancel) { const b = el("button", { class: "btn small ghost danger", type: "button" }, "Cancel session"); b.addEventListener("click", () => cancelDialog(p, b)); acts.append(b); }
    const n = p.invites.length;
    const g = R.splitInvites(p.invites);   // I44: crew and presenters are listed apart
    const group = (title, list) => [title ? el("h3", { class: "pl-group" }, title) : null, el("div", { class: "pl-rows" }, peopleList(p, list))].filter(Boolean);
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
      const mn = Sh.mailNote((m) => { mailState = m; });   // where the invite will come from: one small line when the sender has no Mail permission (I12)
      const f = IU.inviteForm({
        id: "pinv", roles: ["operator", "moderator", "presenter"], mailNote: mn.node, onCancel: close, copy: (t) => navigator.clipboard.writeText(t),
        send: (email, role, wanted) => S.api("/api/plans/" + p.id + "/invites", "POST", { email, role, send: wanted }),
        onSent: () => load(),
      });
      body.append(f.form); setTimeout(() => f.focus(), 0);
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
    if (/[#&]blur/.test(location.hash) && R.isLocal(location.hostname)) setTimeout(() => { const a = document.activeElement; if (a && a.blur) a.blur(); }, 500);   // demo only, to see the dialog without the suggestions
    // One list for everyone (I46): the server is the source; read it again every 15 s while visible and when the tab is focused again. Never while a dialog is open.
    const again = () => { if (!document.hidden && !document.querySelector("dialog[open]")) load(); };
    setInterval(again, 15000); window.addEventListener("focus", again); document.addEventListener("visibilitychange", again);
  }
  start();
})();
