// /app/lab/session/?id= one Lab recording (docs/specs/lab-web.md LW7): the screen video, its title, Share (the same dialog as a session), rename and
// Delete. A plain page; the full Lab player comes with its design.
"use strict";
(function () {
  const S = window.GreenroomSignin, R = window.AppRules, Sh = window.GreenroomShell, el = S.el;
  const id = new URLSearchParams(location.search).get("id") || "";
  const url = "/api/lab/sessions/" + encodeURIComponent(id);
  const here = "/app/lab/session/?id=" + encodeURIComponent(id);
  const DELETE_WORDS = "Delete this recording from the cloud? It moves to Recently deleted for 30 days. Copies on your Macs stay there.";
  let ctx = null, d = null, head = null, frame = null, retried = false, shareFn = null;

  async function reload() { const r = await S.api(url); if (r.status === 200) { d = r.body; drawHead(); } return r.status; }
  const shareDialog = (opener, pre) => (shareFn || (shareFn = window.GreenroomShare.dialog({
    id, ctx, data: () => d, reload, next: () => here, api: "/api/lab", link: () => location.origin + here, resumeId: "lab-" + id,
  })))(opener, pre);

  function renameDialog(opener) {
    Sh.dialog("Rename", (body, close) => {
      const input = el("input", { class: "field", type: "text", maxlength: "80", "aria-label": "Name of this recording", value: d.session.title });
      const msg = el("p", { class: "msg", role: "status" });
      const save = el("button", { class: "btn primary", type: "submit" }, "Save"), cancel = el("button", { class: "btn", type: "button" }, "Cancel");
      cancel.addEventListener("click", close);
      const form = el("form", { novalidate: true }, input, msg, el("div", { class: "row" }, cancel, save));
      form.addEventListener("submit", async (e) => {
        e.preventDefault();
        const title = input.value.trim();
        if (!title) { msg.textContent = "Give the recording a name."; msg.className = "msg err"; return; }
        save.disabled = true;
        const r = await S.api(url, "PATCH", { title, baseRev: d.session.rev, cid: R.cid() });
        if (r.status === 200) { close(); await reload(); return; }
        save.disabled = false; msg.className = "msg err";
        if (r.status === 409) { await reload(); msg.textContent = "Someone else renamed it to \u201c" + d.session.title + "\u201d. Save again to use yours."; }
        else msg.textContent = r.status === 403 ? "Only the owner and people who can edit can rename a recording." : "Couldn\u2019t rename. Check your connection and try again.";
      });
      body.append(form);
      setTimeout(() => { input.focus(); input.select(); }, 0);
    }, opener);
  }
  function deleteDialog(opener) {
    Sh.dialog("Delete this recording?", (body, close) => {
      const msg = el("p", { class: "msg", role: "status" });
      const go = el("button", { class: "btn danger", type: "button" }, "Delete"), cancel = el("button", { class: "btn", type: "button" }, "Cancel");
      cancel.addEventListener("click", close);
      go.addEventListener("click", async () => {
        go.disabled = true;
        const r = await S.api(url + "/trash", "POST", { cid: R.cid() });
        if (r.status !== 200) { go.disabled = false; msg.textContent = r.status === 403 ? "Only the owner can delete a recording." : "Couldn\u2019t delete. Check your connection and try again."; msg.className = "msg err"; return; }
        location.href = "/app/lab/";   // it is under Recently deleted there, with Restore
      });
      body.append(el("p", null, DELETE_WORDS), msg, el("div", { class: "row" }, cancel, go));
      setTimeout(() => cancel.focus(), 0);
    }, opener);
  }

  function drawHead() {
    const s = d.session, now = Date.now();
    const action = (label, run, cls, icon) => { const b = el("button", { class: cls || "btn", type: "button" }, icon ? ctx.icon(icon) : null, label); b.addEventListener("click", () => run(b)); return b; };
    const group = el("div", { class: "actions", role: "group", "aria-label": "Recording actions" },
      d.canShare ? action("Share", (b) => shareDialog(b), "btn primary", "share") : null,
      s.canEdit ? action("Rename", renameDialog) : null,
      s.mine ? action("Delete", deleteDialog, "btn ghost") : null);
    head.replaceChildren(
      el("nav", { class: "crumbs", "aria-label": "Breadcrumb" }, el("a", { href: "/app/lab/" }, "Lab"), ctx.icon("chev"), el("span", null, "Recording")),
      el("div", { class: "shead" }, el("div", { class: "t" }, el("h1", null, s.title),
        el("div", { class: "meta" }, el("span", null, [R.dayLabel(s.started, now), R.lengthLabel(s.started, s.ended)].filter(Boolean).join(" · ")), s.mine ? null : el("span", null, "Shared by " + s.owner.name), s.mine ? null : el("span", { class: "badge" }, s.canEdit ? "Can edit" : "Can view"))),
        el("div", { class: "acts" }, group)));
    ctx.setTitle(s.title);
  }

  // The screen video. A signed address works for an hour: when the player fails, a new one is asked for once, at the same place.
  async function play(at) {
    const r = await S.api(url + "/preview");
    const say = (title, text) => {
      const again = el("button", { class: "btn small", type: "button" }, "Try again");
      again.addEventListener("click", () => { retried = false; play(0); });
      frame.replaceChildren(el("div", { class: "vmsg", role: "status" }, el("b", null, title), text ? el("p", null, text) : null, again));
    };
    if (r.status !== 200) {
      const code = r.body && r.body.code;
      if (code === "no_package") return say("Not uploaded yet", "The recording plays here once Greenroom Lab has finished uploading it.");
      return say("The video can\u2019t play", (r.body && r.body.error) || "Check your connection, then try again.");
    }
    const v = el("video", { controls: true, playsinline: true, preload: "metadata", "aria-label": "Screen recording", ...(r.body.poster ? { poster: r.body.poster } : {}) });
    v.addEventListener("loadedmetadata", () => { if (at) v.currentTime = at; });
    v.addEventListener("error", () => { const t = v.currentTime || at; if (retried) return say("The video can\u2019t play", "Check your connection, then try again."); retried = true; play(t); });
    v.addEventListener("playing", () => { retried = false; });
    v.src = r.body.url;
    frame.replaceChildren(v);
  }

  async function start() {
    ctx = await Sh.boot({ page: "lab", titled: true, title: "Lab recording", search: false });
    const c = ctx.content;
    c.classList.add("session-page");
    c.append(el("div", { class: "skeleton", role: "status", "aria-label": "Loading" }));
    const status = id ? await reload0() : 404;
    if (status !== 200) {
      const back = el("a", { class: "btn", href: "/app/lab/" }, "Back to Lab");
      c.replaceChildren(status === 404
        ? Sh.empty("video", "Recording not found", "It may have been deleted, or it is not shared with " + ctx.me.email + ".", back)
        : Sh.empty("video", "Couldn\u2019t load this recording", "Check your connection, then reload.", back));
      return;
    }
    ctx.labSeen(true);
    // Only its owner still reads a deleted one (a saved link): say where it is and offer it back.
    if (d.session.trashed) {
      const restore = el("button", { class: "btn primary", type: "button" }, "Restore");
      restore.addEventListener("click", async () => {
        restore.disabled = true;
        const r = await S.api(url + "/restore", "POST", { cid: R.cid() });
        if (r.status === 200) location.reload(); else { restore.disabled = false; Sh.toast("Couldn\u2019t restore. Check your connection and try again.", true); }
      });
      c.replaceChildren(Sh.empty("clock", "In Recently deleted", "\u201c" + d.session.title + "\u201d was deleted. " + R.deletesOn(d.session.purgeAt, Date.now()) + ".", restore, el("a", { class: "btn", href: "/app/lab/" }, "Back to Lab")));
      return;
    }
    head = el("div", null); frame = el("div", { class: "frame" });
    c.replaceChildren(head, frame);
    drawHead();
    c.focus({ preventScroll: true });
    play(0);
    // Back from connecting Zoho Mail in this tab: the share dialog opens and sends again the invites that went from Greenroom's address.
    const back = d.canShare ? R.resumeTake(sessionStorage, "lab-" + id, "share-resend", Date.now()) : null;
    if (back) shareDialog(null, { resend: (back.data && back.data.people) || [] });
  }
  async function reload0() { const r = await S.api(url); if (r.status === 200) d = r.body; return r.status; }
  start();
})();
