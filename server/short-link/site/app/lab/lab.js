// /app/lab/ Greenroom Lab recordings (docs/specs/lab-web.md LW7): mine and the ones shared with me, then my own Recently deleted.
// Data from GET /api/lab/sessions and ?trashed=1. A plain list; the full Lab pages come with their design.
"use strict";
(function () {
  const S = window.GreenroomSignin, R = window.AppRules, Sh = window.GreenroomShell, el = S.el;
  const PURGE_WORDS = "Delete this recording from the cloud for good? Copies on your Macs stay there. This cannot be undone.";

  async function start() {
    const ctx = await Sh.boot({ page: "lab", search: false });
    const c = ctx.content, now = Date.now();
    c.classList.add("deleted-page");
    const out = el("div", null, el("div", { class: "skeleton", role: "status", "aria-label": "Loading" }));
    c.append(el("div", { class: "sec" }, el("h2", null, "Recordings")), out); c.focus({ preventScroll: true });
    let rows = [], deleted = [];

    const href = (s) => "/app/lab/session/?id=" + encodeURIComponent(s.id);
    const facts = (s) => el("div", { class: "facts" }, [R.dayLabel(s.started, now), R.lengthLabel(s.started, s.ended)].filter(Boolean).join(" · "));
    const table = (label, heads, body) => el("table", { class: "table" }, el("caption", { class: "sr" }, label),
      el("thead", null, el("tr", null, ...heads.map((h) => el("th", { scope: "col" }, h)))), body);

    function drawList() {
      if (!rows.length) return Sh.empty("video", "No Lab recordings", "A recording you upload from Greenroom Lab, or one that is shared with you, is listed here.");
      const body = el("tbody", null, ...rows.map((s) => el("tr", null,
        el("td", null, el("a", { class: "name", href: href(s) }, s.title), facts(s), s.hasPackage ? null : el("span", { class: "badge warn" }, "Not uploaded yet")),
        el("td", { class: "num" }, s.mine ? "You" : s.owner.name),
        el("td", { class: "num" }, s.mine ? "" : s.canEdit ? "Can edit" : "Can view"))));
      return table("Lab recordings", ["Recording", "Owner", "Your access"], body);
    }
    function drawDeleted() {
      const body = el("tbody");
      for (const s of deleted) {
        const restore = el("button", { class: "btn small", type: "button" }, "Restore"), kill = el("button", { class: "btn small danger", type: "button" }, "Delete now");
        restore.addEventListener("click", () => doRestore(s, restore));
        kill.addEventListener("click", () => purgeDialog(s, kill));
        body.append(el("tr", { class: "binrow" },
          el("td", null, el("div", { class: "name" }, s.title), facts(s)),
          el("td", { class: "num" }, el("div", null, "Deleted " + R.dayLabel(Date.parse(s.trashed), now)), el("div", { class: "when" }, R.deletesOn(s.purgeAt, now))),
          el("td", null, el("div", { class: "btns" }, restore, kill))));
      }
      const sr = el("span", { class: "sr" }, "Actions");
      return [el("div", { class: "sec" }, el("h2", null, "Recently deleted")),
        el("p", { class: "sub bin-note" }, "A deleted recording stays here for 30 days. Restore it and it comes back for everyone it was shared with. After that it is gone from the cloud for good. Copies on your Macs stay there."),
        table("Recently deleted Lab recordings", ["Recording", "When", sr], body)];
    }
    const draw = () => out.replaceChildren(...[drawList(), ...(deleted.length ? drawDeleted() : [])]);

    async function load() {
      const [a, b] = await Promise.all([S.api("/api/lab/sessions"), S.api("/api/lab/sessions?trashed=1")]);
      if (a.status !== 200 || b.status !== 200) return false;
      rows = a.body.sessions || []; deleted = b.body.sessions || [];
      ctx.labSeen(rows.length + deleted.length > 0);
      draw(); return true;
    }
    async function doRestore(s, btn) {
      btn.disabled = true;
      const r = await S.api("/api/lab/sessions/" + encodeURIComponent(s.id) + "/restore", "POST", { cid: R.cid() });
      if (r.status !== 200) { btn.disabled = false; Sh.toast("Couldn\u2019t restore. Check your connection and try again.", true); return; }
      await load(); Sh.toast("\u201c" + s.title + "\u201d is back.");
    }
    function purgeDialog(s, opener) {
      Sh.dialog("Delete now?", (body, close) => {
        const msg = el("p", { class: "msg", role: "status" });
        const go = el("button", { class: "btn danger", type: "button" }, "Delete for good"), cancel = el("button", { class: "btn", type: "button" }, "Cancel");
        cancel.addEventListener("click", close);
        go.addEventListener("click", async () => {
          go.disabled = true;
          const r = await S.api("/api/lab/sessions/" + encodeURIComponent(s.id), "DELETE");
          if (r.status !== 200 && r.status !== 404) { go.disabled = false; msg.textContent = r.status === 503 ? "The cloud copy could not be removed yet. Try again in a moment." : "Couldn\u2019t delete. Check your connection and try again."; msg.className = "msg err"; return; }
          deleted = deleted.filter((x) => x.id !== s.id); close(); draw(); Sh.toast("Deleted for good.");
        });
        body.append(el("p", null, PURGE_WORDS), msg, el("div", { class: "row" }, cancel, go));
        setTimeout(() => cancel.focus(), 0);
      }, opener);
    }

    if (!(await load())) {
      const again = el("button", { class: "btn", type: "button" }, "Reload");
      again.addEventListener("click", () => location.reload());
      out.replaceChildren(Sh.empty("video", "Couldn\u2019t load your Lab recordings", "Check your connection, then try again.", again));
    }
    // Another tab, or the Mac: read again when the page is looked at, never under an open dialog.
    document.addEventListener("visibilitychange", () => { if (!document.hidden && !document.querySelector("dialog[open]")) load(); });
  }
  start();
})();
