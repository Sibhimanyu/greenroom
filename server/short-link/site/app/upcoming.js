// "Upcoming" (docs/specs/crew-invites.md I31, I32): the owner's planned sessions and the ones they are invited to, as cards with a live countdown.
// Used by Home, Sessions and Planned. Needs shared/countdown.js. Builds elements only. Ticks every 30 seconds.
"use strict";
(function () {
  const S = window.GreenroomSignin, R = window.AppRules, Sh = window.GreenroomShell, C = window.PlanCountdown, el = S.el;
  const U = {};

  // The countdown words and the absolute time, side by side. `data-at` and `data-state` let tick() keep the words right.
  U.when = (at, state) => {
    const words = el("b", { class: "cd", "data-at": String(at), "data-state": state }, C.countdown(at, Date.now(), state));
    return el("span", { class: "up-when" }, words, el("span", { class: "abs" }, C.absolute(at)));
  };
  U.tick = () => { for (const n of document.querySelectorAll(".cd[data-at]")) n.textContent = C.countdown(Number(n.dataset.at), Date.now(), n.dataset.state); };
  if (!U.timer) U.timer = setInterval(U.tick, C.TICK_MS);

  const tone = (t) => "up-tone-" + t;
  const personChip = (i) => { const l = R.inviteLine(i); return el("span", { class: "up-chip " + tone(l.tone), title: i.email }, Sh.avatar("", i.email, "sm"), el("span", null, i.email.split("@")[0], el("i", null, " " + R.roleName(i.role) + " · " + l.label))); };

  // One of my own plans: title, when, who is invited and where they are.
  U.ownCard = (p) => {
    const tag = R.planTag(p);
    const people = p.invites.length ? el("div", { class: "up-people" }, ...p.invites.slice(0, 4).map(personChip), p.invites.length > 4 ? el("span", { class: "muted" }, "+" + (p.invites.length - 4)) : null) : null;
    return el("li", { class: "up" + (p.state === "live" ? " live" : ""), "data-plan": p.id },
      el("div", { class: "up-main" }, el("div", { class: "up-top" }, p.state === "live" ? null : el("span", { class: "badge pl-" + tag.tone }, tag.label), el("span", { class: "badge pl-plain" }, "Stage"), U.when(p.plannedAt, p.state)), el("a", { class: "name up-name", href: "/app/planned/" }, p.title), el("div", { class: "facts" }, R.inviteSummary(p.invites) + (R.hostLine(p) ? " · " + R.hostLine(p) : ""))),
      people,
      p.invites.some((i) => i.mail === "needs_mail" && i.state === "pending") ? el("p", { class: "up-note" }, "Some invites were not emailed. " + R.MAIL_ASK_LINE + " ", Sh.connectButton(R.MAIL_ALLOW_LABEL, "workdrive", { mail: true }, "linkbtn")) : null);
  };

  // A plan someone else made that names me as its Host: I start it from the Mac; here I see who is coming.
  U.hostingCard = (h) => {
    const people = h.invites.length ? el("div", { class: "up-people" }, ...h.invites.slice(0, 4).map(personChip), h.invites.length > 4 ? el("span", { class: "muted" }, "+" + (h.invites.length - 4)) : null) : null;
    return el("li", { class: "up hosting" + (h.state === "live" ? " live" : ""), "data-hosting": h.id },
      el("div", { class: "up-main" }, el("div", { class: "up-top" }, el("span", { class: "badge pl-plain" }, "You’re hosting"), el("span", { class: "badge pl-plain" }, "Stage"), U.when(h.plannedAt, h.state)), el("a", { class: "name up-name", href: "/app/planned/" }, h.title), el("div", { class: "facts" }, "Planned by " + (h.ownerName || "someone") + " · " + R.inviteSummary(h.invites)),
        h.canStart ? el("p", { class: "up-note" }, "Start it from Greenroom on your Mac") : null),
      people);
  };

  // A plan someone else made that I am invited to: my role, and Open once it is live.
  U.invitedCard = (x) => {
    const open = x.state === "live" ? el("button", { class: "btn primary", type: "button" }, x.role === "presenter" ? "Join as presenter" : "Open") : null;
    if (open) open.addEventListener("click", async () => {
      open.disabled = true;
      const r = await S.api("/api/plans/invited/" + encodeURIComponent(x.id) + "/join", "POST", {});
      if (r.status === 200 && r.body.presenterToken) { try { location.href = S.savePresenter(sessionStorage, r.body); } catch (_) { location.href = "/present/"; } return; }   // a presenter invite: into the presenter page, admitted
      if (r.status !== 200 || !r.body.cohostToken) { open.disabled = false; return Sh.toast((r.body && r.body.error) || "Couldn’t open it. Try again.", true); }
      try { sessionStorage.setItem("gr.cohost", JSON.stringify({ code: String(r.body.code), token: String(r.body.cohostToken), id: String(r.body.id), role: r.body.role || null, inv: String(x.id) })); } catch (_) {}
      if (r.body.notice) { Sh.toast(r.body.notice); setTimeout(() => { location.href = "/cohost/"; }, 2200); } else location.href = "/cohost/";
    });
    return el("li", { class: "up invited" + (x.state === "live" ? " live" : ""), "data-invite": x.id },
      el("div", { class: "up-main" }, el("div", { class: "up-top" }, x.state === "live" ? null : el("span", { class: "badge pl-plain" }, "Invited"), el("span", { class: "badge pl-plain" }, "Stage"), U.when(x.plannedAt, x.state)), el("span", { class: "name up-name" }, x.title), el("div", { class: "facts" }, "You’re invited as " + R.roleName(x.role) + (x.ownerName ? ", hosted by " + x.ownerName : ""))),
      open);
  };

  // The whole section, or null when there is nothing to show. `data` is GET /api/plans: {plans, invitedTo}.
  U.section = (data, opts) => {
    const own = R.planOrder((data.plans || []).filter((p) => p.state === "live" || (p.state === "planned" && !p.expired)));
    const inv = data.invitedTo || [], host = R.planOrder((data.hosting || []).map((h) => ({ ...h })));
    if (!own.length && !inv.length && !host.length) return null;
    const head = el("div", { class: "sec" }, el("h2", { id: "up-h" }, "Upcoming"), el("a", { href: "/app/planned/" }, "Schedule a session"));
    return el("section", { class: "upcoming", "aria-labelledby": "up-h" }, head, el("ul", { class: "uplist" }, ...own.map(U.ownCard), ...host.map(U.hostingCard), ...inv.map(U.invitedCard)));
  };

  U.load = async () => { const r = await S.api("/api/plans?upcoming=1"); return r.status === 200 ? r.body : { plans: [], invitedTo: [], hosting: [] }; };

  // A meeting from the person's Zoom account (docs/specs/upcoming.md U12): title, time, "Meeting · Zoom", and where to start it. No crew here: only Stage sessions have crew.
  U.meetingCard = (m) => el("li", { class: "up meeting", "data-zoom": m.zoomMeetingId },
    el("div", { class: "up-main" }, el("div", { class: "up-top" }, el("span", { class: "badge pl-plain" }, "Meeting · Zoom"), U.when(m.start, "planned")), el("span", { class: "name up-name" }, m.title), el("div", { class: "facts" }, "Start on your Mac" + (m.recurring ? " · repeats" : ""))));

  // The merged list, GET /api/schedule/upcoming: {items, zoom}. Always drawn (the header carries Schedule a session); Zoom's state is one quiet line.
  U.zoomLine = (z) => (!z || z.status === "ok" ? null : el("p", { class: "muted up-zoom", role: "status" }, z.status === "not_set_up" ? "Add your Zoom app on your Mac to see your Zoom meetings here." : (z.message || "Your Zoom meetings could not be loaded right now.")));
  U.mergedSection = (data) => {
    const cards = (data.items || []).map((i) => i.kind === "zoom" ? U.meetingCard(i) : i.relation === "hosting" ? U.hostingCard(i) : i.relation === "invited" ? U.invitedCard(i) : U.ownCard({ ...i, invites: i.invites || [] }));
    const head = el("div", { class: "sec" }, el("h2", { id: "up-h" }, "Upcoming"), el("a", { href: "/app/planned/" }, "Schedule a session"));
    return el("section", { class: "upcoming", id: "upcoming", "aria-labelledby": "up-h" }, head, cards.length ? el("ul", { class: "uplist" }, ...cards) : el("p", { class: "muted" }, "Nothing coming up."), U.zoomLine(data.zoom));
  };
  U.loadMerged = async () => {
    const r = await S.api("/api/schedule/upcoming");
    if (r.status === 200 && r.body && Array.isArray(r.body.items)) return r.body;
    const d = await U.load();   // the merged route failed: the plans alone
    const rows = [...(d.plans || []).filter((p) => p.state === "live" || (p.state === "planned" && !p.expired)).map((p) => ({ ...p, kind: "plan", relation: "owner", start: p.plannedAt })), ...(d.hosting || []).map((h) => ({ ...h, kind: "plan", relation: "hosting", start: h.plannedAt })), ...(d.invitedTo || []).map((x) => ({ ...x, kind: "plan", relation: "invited", start: x.plannedAt }))].sort((a, b) => a.start - b.start);
    return { items: rows, zoom: { status: "ok" } };
  };
  // Keeps a drawn Upcoming true: `redraw()` fetches and draws again, every 30 s while the tab is visible and the moment it becomes visible
  // (a plan the Mac or the server ended meanwhile goes). `anchor` is a node of the page; once it has left the document the watch stops.
  U.REFRESH_MS = 30000;
  U.keepFresh = (anchor, redraw) => {
    let busy = false;
    const run = async () => {
      if (!anchor.isConnected) { clearInterval(timer); document.removeEventListener("visibilitychange", run); return; }
      if (document.hidden || busy) return;
      busy = true;
      try { await redraw(); } catch (_) { /* keep what is drawn */ } finally { busy = false; }
    };
    const timer = setInterval(run, U.REFRESH_MS);
    document.addEventListener("visibilitychange", run);
    return run;
  };
  window.GreenroomUpcoming = U;
})();
