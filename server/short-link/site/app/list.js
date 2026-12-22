// /app/sessions/ (mine) and /app/shared/ (shared with me): a table with sort by date and the top bar's search as a live filter; each row opens the session.
"use strict";
(function () {
  const S = window.GreenroomSignin, R = window.AppRules, Sh = window.GreenroomShell, el = S.el;
  const view = /^\/app\/shared\/?$/.test(location.pathname) ? "shared" : "mine";
  const RELEASES = "https://github.com/Sibhimanyu/greenroom/releases/latest";

  async function start() {
    const q0 = new URLSearchParams(location.search).get("q") || "";
    let q = q0, dir = "new", all = [], cloud = false;
    const ctx = await Sh.boot({ page: view === "shared" ? "shared" : "sessions", search: { placeholder: "Search sessions", value: q0, live: (v) => { q = v; draw(); } } });
    const now = Date.now(), c = ctx.content;
    c.classList.add(view === "mine" ? "sessions-page" : "shared-page");
    const count = el("p", { class: "muted", role: "status", "aria-live": "polite" });
    const sort = el("button", { class: "btn small", type: "button" });
    sort.addEventListener("click", () => { dir = dir === "new" ? "old" : "new"; draw(); });
    const segAll = el("button", { type: "button", "aria-pressed": "true" }), segCloud = el("button", { type: "button", "aria-pressed": "false" });
    for (const [b, v] of [[segAll, false], [segCloud, true]]) b.addEventListener("click", () => { cloud = v; draw(); });
    const seg = el("div", { class: "seg", role: "group", "aria-label": "Show" }, segAll, segCloud);
    const tools = el("div", { class: "tools" }, seg, count, el("div", { class: "right" }, sort));
    const out = el("div", null, el("div", { class: "skeleton", role: "status", "aria-label": "Loading sessions" }));
    let upData = null;
    const liveBox = el("section", { class: "livenow", "aria-labelledby": "livenow-h" });
    liveBox.hidden = true;
    const upBox = el("div", { class: "upbox" });
    const binBox = el("p", { class: "binlink" });
    let binCount = 0;
    const add = view === "mine" ? el("button", { class: "btn primary", type: "button" }, Sh.icon("plus"), "Schedule a Stage session") : null;
    c.append(el("header", { class: "library-heading" }, el("h2", null, view === "shared" ? "Shared with me" : "Sessions"), add, view === "shared" ? el("p", { class: "sub" }, "Sessions shared with you, all in one place.") : null), liveBox, upBox, el("h2", { class: "past-heading" }, view === "mine" ? "Past" : ""), tools, out, binBox); c.focus({ preventScroll: true });
    // Upcoming sits under Live now, above the past sessions.
    const GU = window.GreenroomUpcoming, G = window.GreenroomSchedule;
    const upSection = (...kids) => upBox.replaceChildren(el("section", { class: "upcoming", id: "upcoming", "aria-labelledby": "up-h" }, el("div", { class: "sec" }, el("h2", { id: "up-h" }, "Upcoming")), ...kids));
    function drawUp() {
      if (view !== "mine") return;
      if (!upData) return upSection(el("div", { class: "skeleton", role: "status", "aria-label": "Loading upcoming sessions" }));
      upSection(...GU.list(upData, R.splitUpcoming(upData.items, R.liveNow(all)).upcoming, loadUp));
    }
    async function loadUp() { upData = await GU.load(); drawUp(); drawLive(); }
    // A new session: open the invite dialog for it straight away.
    const scheduled = async (s) => { await loadUp(); Sh.toast("Session scheduled. Now invite your crew."); G.inviteDialog(s, ["operator", "moderator", "presenter"], null, loadUp); };
    if (view === "mine") {
      add.addEventListener("click", () => G.scheduleDialog(null, add, scheduled));
      drawUp();
      loadUp().then(() => { if (location.hash === "#upcoming") upBox.scrollIntoView(); });
      Changes.on("plans", () => { loadUp(); });   // a scheduled session or an invite moved
      if (/^#schedule\b/.test(location.hash)) G.scheduleDialog(null, add, scheduled);   // Home's "Schedule a Stage session"
    }
    tools.hidden = true;

    // L11 "Live now": the sessions in progress at the top, a pulsing Live tag, and one button (Open console for the owner, Join as crew for crew).
    const liveTag = () => el("span", { class: "livetag" }, el("i", { class: "pulse", "aria-hidden": "true" }), "Live");
    function drawLive() {
      const live = R.liveNow(view === "shared" ? all.filter((s) => !s.mine) : all);
      // Scheduled sessions that are live and are not already a card above: the ones I am invited to, or planned or host.
      const more = view === "mine" && upData ? R.splitUpcoming(upData.items, live).live : [];
      liveBox.hidden = !live.length && !more.length;
      if (liveBox.hidden) { liveBox.replaceChildren(); return; }
      const tag = (mode) => el("span", { class: "badge pl-plain" }, R.modeTag(mode));
      const liveCard = (mode, since, title, facts, people, action) => el("li", { class: "livecard" },
        el("div", { class: "lc-main" }, el("div", { class: "lc-top" }, liveTag(), tag(mode), since ? el("span", { class: "lc-for num" }, since) : null), title, el("div", { class: "facts" }, facts)),
        people, action);
      const link = (s, id) => el("a", { class: "name lc-name", href: "/app/session/?id=" + encodeURIComponent(id) }, s.title);
      const cards = live.map((s) => {
        const a = R.liveAction(s), where = R.liveWhere(s);
        const crew = [{ name: s.owner && s.owner.name }].concat(s.crew || []);
        return liveCard(s.mode, R.liveFor(s, Date.now()), link(s, s.id), where || (s.crewCount ? R.plural(s.crewCount, "person", "people") + " on the crew" : "Started " + R.timeOf(s.started)),
          Sh.avatars(crew, 4, "People: " + crew.map((p) => p.name).filter(Boolean).join(", ")), a ? el("a", { class: "btn primary", href: a.href, "data-live-action": a.kind }, a.label) : null);
      }).concat(more.map((i) => (i.relation === "invited"
        ? liveCard(i.mode, "", el("span", { class: "name lc-name" }, i.title), "You’re invited as " + R.roleName(i.role) + (i.ownerName ? ", hosted by " + i.ownerName : ""), null, GU.joinButton(i))
        : liveCard(i.mode, "", link(i, i.id), i.relation === "hosting" ? "Planned by " + (i.ownerName || "someone") : R.inviteSummary(i.invites || []), null, null))));
      liveBox.replaceChildren(el("h2", { id: "livenow-h", class: "lc-h" }, "Live now"), el("ul", { class: "livelist" }, ...cards));
    }

    // L13 to L24: a row's menu: Rename (the owner and people who can edit), Delete (the owner).
    function rowMenu(s) {
      const items = [];
      if (R.canRename(s)) items.push({ label: "Rename", run: (b, opener) => Sh.renameDialog(s, opener, (o) => { s.title = o.title || s.title; s.rev = o.rev; draw(); if (o.kind === "ok") Sh.toast("Renamed."); }) });
      if (R.canDelete(s)) items.push({ label: "Delete", danger: true, run: (b, opener) => Sh.deleteDialog(s, opener, () => { all = all.filter((x) => x.id !== s.id); binCount++; draw(); drawBin(); Sh.undoToast(s, () => reloadAll()); }) });
      return items.length ? Sh.rowMenu("Actions for " + s.title, items) : null;
    }
    function drawBin() {
      if (view !== "mine") { binBox.hidden = true; return; }
      binBox.replaceChildren(el("a", { href: "/app/deleted/" }, Sh.icon("clock"), "Recently deleted" + (binCount > 0 ? " (" + binCount + ")" : "")));
    }
    async function reloadAll() {
      const r2 = await S.api("/api/library/sessions");
      if (r2.status === 200) { all = r2.body.sessions || []; draw(); }
      await loadBin();
    }
    async function loadBin() {
      if (view !== "mine") return;
      const b = await S.api("/api/library/sessions?trashed=1");
      if (b.status === 200) { binCount = (b.body.sessions || []).length; drawBin(); }
    }

    function draw() {
      drawLive();
      const rows = R.past(all, { view, q, dir, cloud });
      const inView = R.past(all, { view });
      const total = inView.length, nCloud = R.counts(inView).cloud;
      tools.hidden = !total;
      seg.hidden = !nCloud;
      if (!nCloud) cloud = false;
      segAll.replaceChildren("All", el("span", { class: "n" }, String(total))); segCloud.replaceChildren("In the cloud", el("span", { class: "n" }, String(nCloud)));
      segAll.setAttribute("aria-pressed", cloud ? "false" : "true"); segCloud.setAttribute("aria-pressed", cloud ? "true" : "false");
      count.textContent = q ? R.plural(rows.length, "session") + " matching “" + q + "”" : (nCloud ? "" : R.plural(total, "session"));   // the All tab already counts them
      sort.replaceChildren(Sh.icon("sort"), dir === "new" ? "Newest first" : "Oldest first");
      sort.setAttribute("aria-label", "Sort by date, " + (dir === "new" ? "newest first" : "oldest first") + ". Press to reverse.");
      if (!total) {
        out.replaceChildren(view === "mine"
          ? Sh.empty("film", "No past sessions yet", "Run a session in the Greenroom Mac app while you are signed in. When it ends, it is saved here with its video, feedback, questions and reactions.", el("a", { class: "btn primary", href: RELEASES, target: "_blank", rel: "noopener" }, "Download Greenroom for Mac"))
          : Sh.empty("people", "Nothing shared with you yet", "When someone shares a session with " + (ctx.me.email || "your email address") + ", it appears here. They can share with Can view or Can edit."));
        return;
      }
      if (!rows.length) {
        const clear = el("button", { class: "btn", type: "button" }, q ? "Clear search" : "Show all sessions");
        clear.addEventListener("click", () => { q = ""; cloud = false; ctx.input.value = ""; draw(); ctx.input.focus(); });
        out.replaceChildren(Sh.empty("search", "No sessions match", "Try a different word. Search looks at titles, owners and crew names.", clear));
        return;
      }
      const th = (t, extra) => el("th", { scope: "col", class: extra || "" }, t);
      const head = el("tr", null, th("Session"), th("Date"), th("Length", "hide-sm"), th("People", "hide-sm"), th(view === "shared" ? "Access" : "Activity", "hide-sm"), el("th", { scope: "col" }, el("span", { class: "sr" }, "Actions")));
      const body = el("tbody");
      for (const s of rows) {
        const people = [{ name: s.owner && s.owner.name }].concat(s.crew || []);
        const info = R.cloudInfo(s);
        const only = R.cloudOnly(s);
        const live = [s.noteCount !== undefined ? R.plural(s.noteCount, "piece of feedback", "pieces of feedback") : "", s.questionCount !== undefined ? R.plural(s.questionCount, "question") : ""].filter(Boolean).join(", ");
        const act = el("div", { class: "cloudline" });
        const never = R.isPlanOnly(s);
        if (never) act.append(el("span", { class: "num muted" }, "–"));
        else if (R.notRecorded(s)) act.append(el("span", { class: "num" }, live || "–"));
        else if (view === "shared") act.append(el("span", { class: "badge" }, s.hasPackage ? (s.canEdit ? "Can edit" : "Can view") : R.roleLabel(s.role)));
        else if (live) act.append(el("span", { class: "num" }, live));
        else if (only && info && info.ready) act.append(el("span", { class: "num" }, "Saved from the Mac app"));
        else act.append(el("span", { class: "num" }, s.youtubeId ? "Video added" : "No video yet"));
        if (info) {
          act.append(Sh.cloudBadge(s));
          if (info.ready && info.versionsLabel) act.append(el("span", { class: "num" }, info.versionsLabel));
          if (info.ready && view !== "shared") act.append(el("span", { class: "num" }, s.sharedCount > 0 ? "Shared with " + s.sharedCount : "Only you"));
        }
        const th2 = Sh.thumb(s, "th");
        const len = R.lengthLabel(s.started, s.ended);
        if (len && s.ended) th2.append(el("span", { class: "len" }, len.replace(" min", "m").replace(" h ", "h ").replace(/ h$/, "h")));
        body.append(el("tr", null,
          el("td", null, el("div", { class: "ttl" }, th2, el("div", null, el("a", { class: "name", href: "/app/session/?id=" + encodeURIComponent(s.id) }, s.title), el("div", { class: "rowtags" }, el("span", { class: "badge pl-plain" }, R.modeTag(s.mode)), R.chipWord(s) ? el("span", { class: "badge pl-" + R.stateTone(s) }, R.chipWord(s)) : null, view === "shared" ? el("span", { class: "facts" }, "by " + ((s.owner && s.owner.name) || "someone")) : null)))),
          el("td", { class: "num" }, R.dayLabel(R.when(s), now), el("span", { class: "muted" }, " · " + R.timeOf(R.when(s))), R.lengthLabel(s.started, s.ended) ? el("span", { class: "muted show-sm" }, " · " + R.lengthLabel(s.started, s.ended)) : null),
          el("td", { class: "num hide-sm" }, R.lengthLabel(s.started, s.ended) || "–"),
          el("td", { class: "hide-sm" }, Sh.avatars(people, 4, "People: " + people.map((p) => p.name).filter(Boolean).join(", "))),
          el("td", { class: "hide-sm" }, act),
          el("td", { class: "act" }, rowMenu(s))));
      }
      out.replaceChildren(el("table", { class: "table" }, el("caption", { class: "sr" }, view === "shared" ? "Sessions shared with me" : "My sessions"), el("thead", null, head), body));
    }

    const r = await S.api("/api/library/sessions");
    if (r.status !== 200) { out.replaceChildren(Sh.empty("clock", "Couldn’t load your sessions", "Check your connection, then try again.", el("button", { class: "btn", type: "button", id: "again" }, "Reload"))); document.getElementById("again").addEventListener("click", () => location.reload()); return; }
    all = r.body.sessions || []; draw(); drawUp(); drawBin();
    // Live: the list reads again when the change feed says "sessions" moved and re-draws only when something differs.
    Sh.pollLive({ topic: "sessions", path: "/api/library/sessions", read: (b) => (b && Array.isArray(b.sessions) ? b.sessions : null), first: all, signature: R.listSignature, onChange: (list) => { all = list; draw(); drawUp(); } });
    Changes.on("trash", () => { loadBin(); });   // trashed or restored on the Mac: the bin count
    await loadBin();
    // A delete made on the session page: its Undo comes here (the page it went back to).
    try { const k = sessionStorage.getItem("gr.deleted"); if (k) { sessionStorage.removeItem("gr.deleted"); const j = JSON.parse(k); if (j && j.id) Sh.undoToast({ id: j.id, title: j.title || "Session" }, () => reloadAll()); } } catch (_) { /* no toast */ }
  }
  start();
})();
