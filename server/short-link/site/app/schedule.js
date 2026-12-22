// Scheduled sessions on the one session row (docs/specs/one-session.md S13, S19, S20, S21, S30): schedule, edit, cancel, set up a Zoom meeting, invite, and the
// invite list. Used by the Sessions page (app/list.js, app/upcoming.js) and the session page (app/session/session.js). Needs shell.js, rules.js,
// shared/invite-ui.js and shared/people-field.js. The server keeps only a hash of each invite link, so a link is shown right after it is made and never again (I9).
"use strict";
(function () {
  const S = window.GreenroomSignin, R = window.AppRules, Sh = window.GreenroomShell, IU = window.GreenroomInviteUI, el = S.el;
  const G = {};
  const base = (id) => "/api/library/sessions/" + encodeURIComponent(id);
  const say = (r, fallback) => Sh.toast((r.body && r.body.error) || fallback, true);
  let mailState = "";   // the sender’s own Zoho Mail: "on" once allowed (a resend then goes from their address)

  async function copy(text, note) {
    try { await navigator.clipboard.writeText(text); Sh.toast(note || "Link copied."); }
    catch (_) { window.prompt("Copy this link", text); }
  }

  // New (p = null) or edit. `done(session, isNew)` runs after the server said yes.
  // S34: everyone invited and the host hear about a new time or a cancellation.
  G.savedWords = (n) => (n ? "Saved. " + R.plural(n, "person", "people") + " will be emailed the new time." : "Saved.");
  G.scheduleDialog = (p, opener, done) => Sh.dialog(p ? "Edit" : "Schedule a Stage session", (body, close) => {
    const title = el("input", { class: "field", id: "pt", type: "text", maxlength: "120", value: p ? p.title : "", placeholder: "Optics, week 3", autocomplete: "off" });
    const day = new Date(); day.setDate(day.getDate() + 1); day.setMinutes(0, 0, 0);
    const at = el("input", { class: "field", id: "pa", type: "datetime-local", value: R.toLocalInput(p && p.plannedAt ? p.plannedAt : day.getTime()) });
    const hostF = window.GreenroomPeopleField.create({ id: "ph", label: "Host", placeholder: "Type a name", value: p && p.host ? p.host.email : Sh.myEmail || "" }), host = hostF.input;   // people-picker.md P13
    // You host unless you change it: your own address is shown (the server reads it, or an empty box, as "you"). One click selects it to type over.
    host.addEventListener("focus", () => host.select());
    host.addEventListener("blur", () => { if (!host.value.trim()) hostF.setValue(Sh.myEmail || ""); });
    const msg = el("p", { class: "msg", role: "status" });
    const go = el("button", { class: "btn primary", type: "submit" }, p ? "Save" : "Schedule");
    const form = el("form", { class: "pl-form", novalidate: true },
      el("div", null, el("label", { class: "label", for: "pt" }, "Name"), title), el("div", null, el("label", { class: "label", for: "pa" }, "Date and time"), at), el("div", null, el("label", { class: "label", for: "ph" }, "Host"), hostF.root, el("p", { class: "pl-help" }, "Someone else hosting? They get an email with the details.")), msg,
      el("div", { class: "row end" }, el("button", { class: "btn ghost", type: "button", id: "px" }, "Not now"), go));
    form.querySelector("#px").addEventListener("click", close);
    form.addEventListener("submit", async (e) => {
      e.preventDefault();
      const ms = R.fromLocalInput(at.value);
      if (!ms) { msg.textContent = "Pick a date and time."; msg.className = "msg err"; return; }
      go.disabled = true; msg.textContent = ""; msg.className = "msg";
      const fields = { title: title.value, plannedAt: ms, host: host.value.trim() };
      const r = p ? await S.api(base(p.id), "PATCH", Object.assign(p.rev === undefined ? {} : { baseRev: Number(p.rev) || 0 }, fields)) : await S.api("/api/library/sessions/schedule", "POST", Object.assign({ mode: "stage" }, fields));
      if (r.status !== 200) { go.disabled = false; msg.textContent = r.body && r.body.error === "conflict" ? "Someone else changed it. Close this and try again." : (r.body && r.body.error) || "Couldn’t save. Try again."; msg.className = "msg err"; return; }
      close();
      if (p) Sh.toast(G.savedWords(r.body.emailing));
      if (done) await done(r.body.session, !p);
    });
    body.append(form); setTimeout(() => title.focus(), 0);
  }, opener);

  // S30: a Zoom meeting becomes a scheduled Meeting session with that Zoom id and no crew.
  G.setUp = async (m) => S.api("/api/library/sessions/schedule", "POST", { mode: "meeting", zoomMeetingId: m.zoomMeetingId, title: m.title, plannedAt: m.start });

  G.cancelDialog = (p, links, opener, done) => Sh.dialog("Cancel this scheduled session?", (body, close) => {
    const go = el("button", { class: "btn danger", type: "button" }, "Cancel session");
    go.addEventListener("click", async () => {
      go.disabled = true;
      const r = await S.api(base(p.id) + "/cancel", "POST", {});
      if (r.status !== 200) { go.disabled = false; return say(r, "Couldn’t cancel it."); }
      close(); Sh.toast("Session cancelled." + (r.body.emailing ? " " + R.plural(r.body.emailing, "person", "people") + " will be emailed." : "")); if (done) await done();
    });
    const no = el("button", { class: "btn ghost", type: "button" }, "Keep it"); no.addEventListener("click", close);
    body.append(el("p", null, "“" + p.title + "” will not start" + (links ? ", and the " + R.plural(links, "invite link") + " will say it was cancelled." : ".") + (links || p.host ? " Everyone invited is emailed." : "")), el("div", { class: "row end" }, no, go));
  }, opener);

  // `roles` is the server's own canInvite.
  G.inviteDialog = (p, roles, opener, done) => Sh.dialog("Invite to " + p.title, (body, close) => {
    const mn = Sh.mailNote((m) => { mailState = m; });   // where the invite will come from: one small line when the sender has no Mail permission (I12)
    const f = IU.inviteForm({
      id: "pinv", roles, mailNote: mn.node, onCancel: close, copy: (t) => navigator.clipboard.writeText(t),
      send: (email, role, wanted) => S.api(base(p.id) + "/invites", "POST", { email, role, send: wanted }),
      onSent: () => { if (done) done(); },
    });
    body.append(f.form); setTimeout(() => f.focus(), 0);
  }, opener);

  // The pending, joined, "Didn't join" rows of GET /api/library/sessions/<id>/invites, with their actions (shared/invite-ui.js).
  // Crew and presenters are listed apart (I44) as soon as there is a presenter.
  G.inviteList = (id, view, onChange) => {
    const parts = R.splitInvites(view.invites);
    const rows = (list) => oneList(id, view, list, onChange);
    if (!parts.presenters.length) return rows(view.invites);
    return el("div", { class: "people-groups" }, ...[["Crew", parts.crew], ["Presenters", parts.presenters]].filter(([, l]) => l.length).map(([t, l]) => el("div", null, el("h3", null, t), rows(l))));
  };
  function oneList(id, view, invites, onChange) {
    const inv = (i, verb) => base(id) + "/invites/" + encodeURIComponent(i.id) + "/" + verb;
    return IU.inviteRows({
      invites, sessionState: view.session && view.session.state, recording: view.recording, onChange,
      canAct: (i) => i.mine !== false,   // an operator acts only on the invites they sent (I42)
      shareRecording: (i) => S.api(inv(i, "share-recording"), "POST", {}),
      revoke: (i) => S.api(inv(i, "revoke"), "POST", {}),
      resend: async (i) => {
        const r = await S.api(inv(i, "resend"), "POST", {});
        if (r.status === 200 && r.body.invite.mail !== "sent" && r.body.invite.link) copy(r.body.invite.link, "Email not sent. The new link is copied.");   // the old link stopped working
        return r;
      },
    });
  }
  window.GreenroomSchedule = G;
})();
