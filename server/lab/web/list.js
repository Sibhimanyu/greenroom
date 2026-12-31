// / Greenroom Lab recordings (docs/specs/lab-web.md LW7): mine and the ones shared with me. Data from GET /api/lab/sessions.
// A plain list; the full Lab pages come with their design.
"use strict";
(function () {
  const S = window.GreenroomSignin, R = window.AppRules, Sh = window.GreenroomShell, el = S.el;

  async function start() {
    const ctx = await Sh.boot({ page: "lab", search: false });
    const c = ctx.content, now = Date.now();
    c.classList.add("deleted-page");
    const out = el("div", null, el("div", { class: "skeleton", role: "status", "aria-label": "Loading" }));
    c.append(el("div", { class: "sec" }, el("h2", null, "Recordings")), out, el("p", { class: "binlink" }, el("a", { href: "/deleted/" }, "Recently deleted"))); c.focus({ preventScroll: true });

    const href = (s) => "/session/?id=" + encodeURIComponent(s.id);
    const facts = (s) => el("div", { class: "facts" }, [R.dayLabel(s.started, now), R.lengthLabel(s.started, s.ended)].filter(Boolean).join(" · "));

    function draw(rows) {
      if (!rows.length) return Sh.empty("video", "No Lab recordings", "A recording you upload from Greenroom Lab, or one that is shared with you, is listed here.");
      const body = el("tbody", null, ...rows.map((s) => el("tr", null,
        el("td", null, el("a", { class: "name", href: href(s) }, s.title), facts(s), s.hasPackage ? null : el("span", { class: "badge warn" }, "Not uploaded yet")),
        el("td", { class: "num" }, s.mine ? "You" : s.owner.name),
        el("td", { class: "num" }, s.mine ? "" : s.canEdit ? "Can edit" : "Can view"))));
      return el("table", { class: "table" }, el("caption", { class: "sr" }, "Lab recordings"),
        el("thead", null, el("tr", null, ...["Recording", "Owner", "Your access"].map((h) => el("th", { scope: "col" }, h)))), body);
    }
    async function load() {
      const r = await S.api("/api/lab/sessions");
      if (r.status !== 200) return false;
      out.replaceChildren(draw(r.body.sessions || [])); return true;
    }
    if (!(await load())) {
      const again = el("button", { class: "btn", type: "button" }, "Reload");
      again.addEventListener("click", () => location.reload());
      out.replaceChildren(Sh.empty("video", "Couldn\u2019t load your Lab recordings", "Check your connection, then try again.", again));
    }
    // Another tab, or the Mac: read again when the page is looked at.
    document.addEventListener("visibilitychange", () => { if (!document.hidden) load(); });
  }
  start();
})();
