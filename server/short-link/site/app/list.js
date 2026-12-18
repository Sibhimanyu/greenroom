// /app/sessions/ (mine) and /app/shared/ (shared with me): a table with sort by date and the top bar's search as a live filter; each row opens the session.
"use strict";
(function () {
  const S = window.GreenroomSignin, R = window.AppRules, Sh = window.GreenroomShell, el = S.el;
  const view = /^\/app\/shared\/?$/.test(location.pathname) ? "shared" : "mine";
  const RELEASES = "https://github.com/Sibhimanyu/greenroom/releases/latest";

  async function start() {
    const q0 = new URLSearchParams(location.search).get("q") || "";
    let q = q0, dir = "new", all = [];
    const ctx = await Sh.boot({ page: view === "shared" ? "shared" : "sessions", search: { placeholder: "Search sessions", value: q0, live: (v) => { q = v; draw(); } } });
    const now = Date.now(), c = ctx.content;
    const count = el("p", { class: "muted", role: "status", "aria-live": "polite" });
    const sort = el("button", { class: "btn small", type: "button" });
    sort.addEventListener("click", () => { dir = dir === "new" ? "old" : "new"; draw(); });
    const tools = el("div", { class: "tools" }, count, el("div", { class: "right" }, sort));
    const out = el("div", null, el("div", { class: "skeleton", role: "status", "aria-label": "Loading sessions" }));
    c.append(tools, out); c.focus({ preventScroll: true });
    tools.hidden = true;

    function draw() {
      const rows = R.view(all, { view, q, dir });
      const total = all.filter((s) => (view === "mine" ? s.mine : !s.mine)).length;
      tools.hidden = !total;
      count.textContent = q ? R.plural(rows.length, "session") + " matching “" + q + "”" : R.plural(total, "session");
      sort.replaceChildren(Sh.icon("sort"), dir === "new" ? "Newest first" : "Oldest first");
      sort.setAttribute("aria-label", "Sort by date, " + (dir === "new" ? "newest first" : "oldest first") + ". Press to reverse.");
      if (!total) {
        out.replaceChildren(view === "mine"
          ? Sh.empty("film", "No sessions yet", "Run a session in the Greenroom Mac app while you are signed in. When it ends, it is saved here with its video, notes, questions and reactions.", el("a", { class: "btn primary", href: RELEASES, target: "_blank", rel: "noopener" }, "Download Greenroom for Mac"))
          : Sh.empty("people", "Nothing shared with you yet", "When someone shares a session with " + (ctx.me.email || "your email address") + ", it appears here. They can share with Can view or Can edit."));
        return;
      }
      if (!rows.length) {
        const clear = el("button", { class: "btn", type: "button" }, "Clear search");
        clear.addEventListener("click", () => { q = ""; ctx.input.value = ""; draw(); ctx.input.focus(); });
        out.replaceChildren(Sh.empty("search", "No sessions match", "Try a different word. Search looks at titles, owners and crew names.", clear));
        return;
      }
      const th = (t, extra) => el("th", { scope: "col", class: extra || "" }, t);
      const head = el("tr", null, th("Session"), th("Date"), th("Length", "hide-sm"), th("People", "hide-sm"), th(view === "shared" ? "Access" : "Activity", "hide-sm"));
      const body = el("tbody");
      for (const s of rows) {
        const people = [{ name: s.owner && s.owner.name }].concat(s.crew || []);
        const act = view === "shared"
          ? el("span", { class: "badge" }, s.hasPackage ? (s.canEdit ? "Can edit" : "Can view") : R.roleLabel(s.role))
          : el("span", { class: "num" }, [s.noteCount !== undefined ? R.plural(s.noteCount, "note") : "", s.questionCount !== undefined ? R.plural(s.questionCount, "question") : ""].filter(Boolean).join(", ") || (s.youtubeId ? "Video added" : "No video yet"));
        const th2 = Sh.thumb(s, "th");
        body.append(el("tr", null,
          el("td", null, el("div", { class: "ttl" }, th2, el("div", null, el("a", { class: "name", href: "/app/session/?id=" + encodeURIComponent(s.id) }, s.title), view === "shared" ? el("div", { class: "facts" }, "by " + ((s.owner && s.owner.name) || "someone")) : null))),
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
