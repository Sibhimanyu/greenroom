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
    const count = el("p", { class: "muted", role: "status", "aria-live": "polite" });
    const sort = el("button", { class: "btn small", type: "button" });
    sort.addEventListener("click", () => { dir = dir === "new" ? "old" : "new"; draw(); });
    const segAll = el("button", { type: "button", "aria-pressed": "true" }), segCloud = el("button", { type: "button", "aria-pressed": "false" });
    for (const [b, v] of [[segAll, false], [segCloud, true]]) b.addEventListener("click", () => { cloud = v; draw(); });
    const seg = el("div", { class: "seg", role: "group", "aria-label": "Show" }, segAll, segCloud);
    const tools = el("div", { class: "tools" }, seg, count, el("div", { class: "right" }, sort));
    const out = el("div", null, el("div", { class: "skeleton", role: "status", "aria-label": "Loading sessions" }));
    const liveBox = el("section", { class: "livenow", "aria-labelledby": "livenow-h" });
    liveBox.hidden = true;
    const upBox = el("div", { class: "upbox" });
    c.append(liveBox, upBox, tools, out); c.focus({ preventScroll: true });
    if (view === "mine") window.GreenroomUpcoming.load().then((d) => { const sec = window.GreenroomUpcoming.section(d); if (sec) upBox.replaceChildren(sec); });   // Upcoming sits under Live now, above the past sessions
    tools.hidden = true;

    // L11 "Live now": the sessions in progress at the top, a pulsing Live tag, and one button (Open console for the owner, Join as crew for crew).
    const liveTag = () => el("span", { class: "livetag" }, el("i", { class: "pulse", "aria-hidden": "true" }), "Live");
    function drawLive() {
      const live = R.liveNow(all);
      liveBox.hidden = !live.length;
      if (!live.length) { liveBox.replaceChildren(); return; }
      const cards = live.map((s) => {
        const a = R.liveAction(s), where = R.liveWhere(s);
        const crew = [{ name: s.owner && s.owner.name }].concat(s.crew || []);
        return el("li", { class: "livecard" },
          el("div", { class: "lc-main" },
            el("div", { class: "lc-top" }, liveTag(), el("span", { class: "lc-for num" }, R.liveFor(s, Date.now()))),
            el("a", { class: "name lc-name", href: "/app/session/?id=" + encodeURIComponent(s.id) }, s.title),
            el("div", { class: "facts" }, where || (s.crewCount ? R.plural(s.crewCount, "person", "people") + " on the crew" : "Started " + R.timeOf(s.started)))),
          Sh.avatars(crew, 4, "People: " + crew.map((p) => p.name).filter(Boolean).join(", ")),
          a ? el("a", { class: "btn primary", href: a.href, "data-live-action": a.kind }, a.label) : null);
      });
      liveBox.replaceChildren(el("h2", { id: "livenow-h", class: "lc-h" }, "Live now"), el("ul", { class: "livelist" }, ...cards));
    }

    function draw() {
      drawLive();
      const rows = R.view(all, { view, q, dir, cloud });
      const inView = all.filter((s) => (view === "mine" ? s.mine : !s.mine));
      const total = inView.length, nCloud = R.counts(inView).cloud;
      tools.hidden = !total;
      seg.hidden = !nCloud;
      if (!nCloud) cloud = false;
      segAll.replaceChildren("All", el("span", { class: "n" }, String(total))); segCloud.replaceChildren("In the cloud", el("span", { class: "n" }, String(nCloud)));
      segAll.setAttribute("aria-pressed", cloud ? "false" : "true"); segCloud.setAttribute("aria-pressed", cloud ? "true" : "false");
      count.textContent = q ? R.plural(rows.length, "session") + " matching “" + q + "”" : R.plural(total, "session");
      sort.replaceChildren(Sh.icon("sort"), dir === "new" ? "Newest first" : "Oldest first");
      sort.setAttribute("aria-label", "Sort by date, " + (dir === "new" ? "newest first" : "oldest first") + ". Press to reverse.");
      if (!total) {
        out.replaceChildren(view === "mine"
          ? Sh.empty("film", "No sessions yet", "Run a session in the Greenroom Mac app while you are signed in. When it ends, it is saved here with its video, feedback, questions and reactions.", el("a", { class: "btn primary", href: RELEASES, target: "_blank", rel: "noopener" }, "Download Greenroom for Mac"))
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
      const head = el("tr", null, th("Session"), th("Date"), th("Length", "hide-sm"), th("People", "hide-sm"), th(view === "shared" ? "Access" : "Activity", "hide-sm"));
      const body = el("tbody");
      for (const s of rows) {
        const people = [{ name: s.owner && s.owner.name }].concat(s.crew || []);
        const info = R.cloudInfo(s);
        const only = R.cloudOnly(s);
        const live = [s.noteCount !== undefined ? R.plural(s.noteCount, "piece of feedback", "pieces of feedback") : "", s.questionCount !== undefined ? R.plural(s.questionCount, "question") : ""].filter(Boolean).join(", ");
        const act = el("div", { class: "cloudline" });
        if (view === "shared") act.append(el("span", { class: "badge" }, s.hasPackage ? (s.canEdit ? "Can edit" : "Can view") : R.roleLabel(s.role)));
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
          el("td", null, el("div", { class: "ttl" }, th2, el("div", null, el("a", { class: "name", href: "/app/session/?id=" + encodeURIComponent(s.id) }, s.title), R.isLive(s) ? liveTag() : null, el("div", { class: "facts" }, [R.modeLabel(s), view === "shared" ? "by " + ((s.owner && s.owner.name) || "someone") : ""].filter(Boolean).join(" · "))))),
          el("td", { class: "num" }, R.dayLabel(s.started, now), el("span", { class: "muted" }, " · " + R.timeOf(s.started))),
          el("td", { class: "num hide-sm" }, R.lengthLabel(s.started, s.ended) || "–"),
          el("td", { class: "hide-sm" }, Sh.avatars(people, 4, "People: " + people.map((p) => p.name).filter(Boolean).join(", "))),
          el("td", { class: "hide-sm" }, act)));
      }
      out.replaceChildren(el("table", { class: "table" }, el("caption", { class: "sr" }, view === "shared" ? "Sessions shared with me" : "My sessions"), el("thead", null, head), body));
    }

    const r = await S.api("/api/library/sessions");
    if (r.status !== 200) { out.replaceChildren(Sh.empty("clock", "Couldn’t load your sessions", "Check your connection, then try again.", el("button", { class: "btn", type: "button", id: "again" }, "Reload"))); document.getElementById("again").addEventListener("click", () => location.reload()); return; }
    all = r.body.sessions || []; draw();
  }
  start();
})();
