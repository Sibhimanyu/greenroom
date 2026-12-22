// "Upcoming" (docs/specs/one-session.md S28 to S30): GET /api/schedule/upcoming as cards with a live countdown. My scheduled sessions, the ones I host or am
// invited to, and my Zoom meetings. Used by Home and Sessions; the session page uses U.when. Needs shared/countdown.js. Builds elements only. Ticks every 30 seconds.
"use strict";
(function () {
  const S = window.GreenroomSignin, R = window.AppRules, Sh = window.GreenroomShell, C = window.PlanCountdown, el = S.el;
  const U = {};

  // The countdown words and the absolute time, side by side. `data-at` and `data-state` let tick() keep the words right.
  U.when = (at, state) => {
    const words = el("b", { class: "cd", "data-at": String(at), "data-state": state }, C.short(at, Date.now(), state));
    return el("span", { class: "up-when" }, words, el("span", { class: "abs" }, C.absolute(at)));
  };
  U.tick = () => { for (const n of document.querySelectorAll(".cd[data-at]")) n.textContent = C.short(Number(n.dataset.at), Date.now(), n.dataset.state); };
  if (!U.timer) U.timer = setInterval(U.tick, C.TICK_MS);

  const badge = (text, tone) => el("span", { class: "badge pl-" + (tone || "plain") }, text);
  const tags = (i, ...more) => el("div", { class: "up-tags" }, ...more, badge(R.modeTag(i.mode)), i.kind !== "zoom" && R.chipWord(i) ? badge(R.chipWord(i), R.stateTone(i)) : null);
  const href = (id) => "/app/session/?id=" + encodeURIComponent(id);
  const personChip = (i) => { const l = R.inviteLine(i); return el("span", { class: "up-chip up-tone-" + l.tone, title: i.email }, Sh.avatar("", i.email, "sm"), el("span", null, i.email.split("@")[0], el("i", null, " " + R.roleName(i.role) + " · " + l.label))); };
  const chips = (list, id) => (list.length ? el("a", { class: "up-people", href: href(id), title: "See and change who is invited" }, ...list.slice(0, 4).map(personChip), list.length > 4 ? el("span", { class: "muted" }, "+" + (list.length - 4)) : null) : null);
  const onSide = (x) => x.tagName === "BUTTON" || x.classList.contains("up-acts");   // buttons sit at the right of the card
  const card = (cls, attrs, i, at, name, facts, ...rest) => el("li", Object.assign({ class: "up " + cls + (i.state === "live" ? " live" : "") }, attrs),
    el("div", { class: "up-main" }, el("div", { class: "up-top" }, U.when(at, i.state || "scheduled"), tags(i, cls === "hosting" ? badge("You’re hosting") : cls === "invited" ? badge("Invited") : null)), name, el("div", { class: "facts" }, facts.filter(Boolean).join(" · ")), ...rest.filter((x) => x && !onSide(x))),
    ...rest.filter((x) => x && onSide(x)));
  const nameLink = (title, id) => el("a", { class: "name up-name", href: href(id) }, title);

  // Before it starts: Edit (name, time, host) for whoever planned it, Invite for them and the host. The session page has the rest (withdraw, cancel).
  const actions = (i, canEdit, done) => {
    if (i.state !== "scheduled") return null;
    const G = window.GreenroomSchedule, b = (icon, text, open) => { const n = el("button", { class: "btn small", type: "button", "aria-label": text + " " + i.title }, icon ? Sh.icon(icon) : null, text); n.addEventListener("click", () => open(n)); return n; };
    const kids = [canEdit ? b("", "Edit", (n) => G.scheduleDialog(i, n, async () => { Sh.toast("Saved."); if (done) await done(); })) : null,
      R.hasCrew(i) ? b("plus", "Invite", (n) => G.inviteDialog(i, ["operator", "moderator", "presenter"], n, done)) : null].filter(Boolean);
    return kids.length ? el("div", { class: "up-acts" }, ...kids) : null;
  };

  // One of my own: title, when, who is invited and where they are.
  U.ownCard = (p, done) => {
    const invites = p.invites || [], crew = R.hasCrew(p);
    const note = invites.some((i) => i.mail === "needs_mail" && i.state === "pending") ? el("p", { class: "up-note" }, "Some invites were not emailed. " + R.MAIL_ASK_LINE + " ", Sh.connectButton(R.MAIL_ALLOW_LABEL, "workdrive", { mail: true }, "linkbtn")) : null;
    return card("own", { "data-session": p.id }, p, p.plannedAt, nameLink(p.title, p.id), [crew ? R.inviteSummary(invites) : "Start on your Mac", R.hostLine(p), R.hostSeenLine(p)], chips(invites, p.id), note, actions(p, true, done));
  };
  // Someone else's that names me as its Host: I start it from the Mac; here I see who is coming.
  U.hostingCard = (h, done) => card("hosting", { "data-session": h.id }, h, h.plannedAt, nameLink(h.title, h.id), ["Planned by " + (h.ownerName || "someone"), R.hasCrew(h) ? R.inviteSummary(h.invites || []) : ""], chips(h.invites || [], h.id),
    h.canStart ? el("p", { class: "up-note" }, "Start it from Greenroom on your Mac") : null, actions(h, false, done));

  // Join through my own invite, once it is live.
  U.joinButton = (x) => {
    const open = el("button", { class: "btn primary", type: "button" }, x.role === "presenter" ? "Join as presenter" : "Join");
    open.addEventListener("click", async () => {
      open.disabled = true;
      const r = await S.api("/api/invites/" + encodeURIComponent(x.id) + "/join", "POST", {});
      if (r.status === 200 && r.body.presenterToken) { try { location.href = S.savePresenter(sessionStorage, r.body); } catch (_) { location.href = "/present/"; } return; }   // a presenter invite: into the presenter page, admitted
      if (r.status !== 200 || !r.body.cohostToken) { open.disabled = false; return Sh.toast((r.body && r.body.error) || "Couldn’t open it. Try again.", true); }
      try { sessionStorage.setItem("gr.cohost", JSON.stringify({ code: String(r.body.code), token: String(r.body.cohostToken), id: String(r.body.id), role: r.body.role || null, inv: String(x.id), sid: String(r.body.session || x.session) })); } catch (_) {}
      if (r.body.notice) { Sh.toast(r.body.notice); setTimeout(() => { location.href = "/cohost/"; }, 2200); } else location.href = "/cohost/";
    });
    return open;
  };
  // Someone else's session I am invited to. No link: an invite is not access to the session page.
  U.invitedCard = (x) => card("invited", { "data-invite": x.id }, x, x.plannedAt, el("span", { class: "name up-name" }, x.title), ["You’re invited as " + R.roleName(x.role) + (x.ownerName ? ", hosted by " + x.ownerName : "")],
    x.state === "live" ? U.joinButton(x) : null);

  // A meeting from the person's Zoom account. Set up makes it a scheduled Meeting session; only Stage has crew.
  U.meetingCard = (m, done) => {
    let set = null;
    if (m.canSetUp) {
      set = el("button", { class: "btn", type: "button", "aria-label": "Set up " + m.title }, "Set up");
      set.addEventListener("click", async () => {
        set.disabled = true;
        const r = await window.GreenroomSchedule.setUp(m);
        if (r.status !== 200) { set.disabled = false; return Sh.toast((r.body && r.body.error) || "Couldn’t set it up. Try again.", true); }
        Sh.toast("Set up. Open it to choose who gets the recording.");
        if (done) done();
      });
    }
    return card("meeting", { "data-zoom": m.zoomMeetingId }, { mode: "meeting", kind: "zoom" }, m.start, el("span", { class: "name up-name" }, m.title), ["Start on your Mac", m.recurring ? "repeats" : ""], set);
  };

  U.itemCard = (i, done) => (i.kind === "zoom" ? U.meetingCard(i, done) : i.relation === "hosting" ? U.hostingCard(i, done) : i.relation === "invited" ? U.invitedCard(i) : U.ownCard(i, done));
  // Zoom's state is one quiet line.
  U.zoomLine = (z) => (!z || z.status === "ok" ? null : el("p", { class: "muted up-zoom", role: "status" }, z.status === "not_set_up" ? "Add your Zoom app on your Mac to see your Zoom meetings here." : (z.message || "Your Zoom meetings could not be loaded right now.")));
  // GET /api/schedule/upcoming -> {items, zoom}, or {error} when it could not be read.
  U.load = async () => {
    const r = await S.api("/api/schedule/upcoming");
    return r.status === 200 && r.body && Array.isArray(r.body.items) ? r.body : { error: true, items: [] };
  };
  // The list, its empty line and its error, without a heading. `items` default to all of `data`.
  U.list = (data, items, done) => {
    if (data.error) {
      const again = el("button", { class: "btn small", type: "button" }, "Try again"); again.addEventListener("click", () => done && done());
      return [el("p", { class: "muted", role: "alert" }, "Couldn’t load upcoming sessions. Check your connection. "), again];
    }
    const cards = items.map((i) => U.itemCard(i, done));
    return [cards.length ? el("ul", { class: "uplist" }, ...cards) : el("p", { class: "muted up-none" }, "Nothing coming up."), U.zoomLine(data.zoom)].filter(Boolean);
  };
  // Home's section: what is coming up, without what is already shown as live above; null when there is nothing to say.
  U.section = (data, liveRows, done) => {
    const items = R.splitUpcoming(data.items, liveRows).upcoming;   // what is live is in the Live now strip
    if (!data.error && !items.length) return null;
    const head = el("div", { class: "sec" }, el("h2", { id: "up-h" }, "Upcoming"), el("a", { href: "/app/sessions/#schedule" }, "Schedule a Stage session"));
    return el("section", { class: "upcoming", "aria-labelledby": "up-h" }, head, ...U.list(data, items, done));
  };
  window.GreenroomUpcoming = U;
})();
