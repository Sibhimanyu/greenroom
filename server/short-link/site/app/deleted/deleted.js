// /app/deleted/ Recently deleted (docs/specs/session-ledger.md L14, L17, L20): the owner's own deleted sessions, each with the day it goes for good,
// Restore, and Delete now. Data from GET /api/library/sessions?trashed=1; restore and purge are the same calls the Mac makes.
"use strict";
(function () {
  const S = window.GreenroomSignin, R = window.AppRules, Sh = window.GreenroomShell, el = S.el;

  async function start() {
    const ctx = await Sh.boot({ page: "deleted", search: false });
    const c = ctx.content, now = Date.now();
    c.classList.add("deleted-page");
    const head = el("div", { class: "sec" }, el("h2", null, "Recently deleted"), el("a", { href: "/app/sessions/" }, "Back to Sessions"));
    const note = el("p", { class: "sub bin-note" }, "A deleted session stays here for 30 days. Restore it and it comes back for everyone it was shared with. After that it is gone from the cloud for good. Copies on your Macs stay there.");
    const out = el("div", null, el("div", { class: "skeleton", role: "status", "aria-label": "Loading" }));
    c.append(head, note, out); c.focus({ preventScroll: true });
    let rows = [];

    function draw() {
      if (!rows.length) { out.replaceChildren(Sh.empty("clock", "Nothing deleted", "A session you delete moves here for 30 days.", el("a", { class: "btn", href: "/app/sessions/" }, "Back to Sessions"))); return; }
      const body = el("tbody");
      for (const s of rows) {
        const restore = el("button", { class: "btn small", type: "button" }, "Restore"), kill = el("button", { class: "btn small danger", type: "button" }, "Delete now");
        restore.addEventListener("click", () => doRestore(s, restore));
        kill.addEventListener("click", () => purgeDialog(s, kill));
        body.append(el("tr", { class: "binrow" },
          el("td", null, el("div", { class: "name" }, s.title), el("div", { class: "facts" }, [R.dayLabel(s.started, now), R.lengthLabel(s.started, s.ended), R.modeLabel(s)].filter(Boolean).join(" · "))),
          el("td", { class: "num" }, el("div", null, "Deleted " + R.dayLabel(Date.parse(s.trashed), now)), el("div", { class: "when" }, R.deletesOn(s.purgeAt, now))),
          el("td", null, el("div", { class: "btns" }, restore, kill))));
      }
      out.replaceChildren(el("table", { class: "table" }, el("caption", { class: "sr" }, "Recently deleted sessions"),
        el("thead", null, el("tr", null, el("th", { scope: "col" }, "Session"), el("th", { scope: "col" }, "When"), el("th", { scope: "col" }, el("span", { class: "sr" }, "Actions")))), body));
    }

    async function doRestore(s, btn) {
      btn.disabled = true;
      const r = await S.api("/api/library/sessions/" + encodeURIComponent(s.id) + "/restore", "POST", { cid: R.cid() });
      if (r.status !== 200) { btn.disabled = false; Sh.toast("Couldn\u2019t restore. Check your connection and try again.", true); return; }
      rows = rows.filter((x) => x.id !== s.id); draw(); Sh.toast("\u201c" + s.title + "\u201d is back in Sessions.");
    }
    function purgeDialog(s, opener) {
      Sh.dialog("Delete now?", (body, close) => {
        const msg = el("p", { class: "msg", role: "status" });
        const go = el("button", { class: "btn danger", type: "button" }, "Delete for good"), cancel = el("button", { class: "btn", type: "button" }, "Cancel");
        cancel.addEventListener("click", close);
        go.addEventListener("click", async () => {
          go.disabled = true;
          const r = await S.api("/api/library/sessions/" + encodeURIComponent(s.id), "DELETE");
          if (r.status !== 200) { go.disabled = false; msg.textContent = r.status === 503 ? "The cloud copy could not be removed yet. Try again in a moment." : r.status === 404 ? "This session is already gone." : "Couldn\u2019t delete. Check your connection and try again."; msg.className = "msg err"; if (r.status === 404) { rows = rows.filter((x) => x.id !== s.id); draw(); } return; }
          rows = rows.filter((x) => x.id !== s.id); close(); draw(); Sh.toast("Deleted for good.");
        });
        body.append(el("p", null, R.PURGE_WORDS), msg, el("div", { class: "row" }, cancel, go));
        setTimeout(() => cancel.focus(), 0);
      }, opener);
    }

    const r = await S.api("/api/library/sessions?trashed=1");
    if (r.status !== 200) { out.replaceChildren(Sh.empty("clock", "Couldn\u2019t load Recently deleted", "Check your connection, then try again.", el("button", { class: "btn", type: "button", id: "again" }, "Reload"))); document.getElementById("again").addEventListener("click", () => location.reload()); return; }
    rows = r.body.sessions || []; draw();
    Changes.on("trash", async () => {   // trashed or restored on the Mac or in another tab
      if (document.querySelector("dialog[open]")) return;
      const x = await S.api("/api/library/sessions?trashed=1");
      if (x.status === 200) { rows = x.body.sessions || []; draw(); }
    });
  }
  start();
})();
