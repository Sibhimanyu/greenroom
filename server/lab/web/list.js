// Greenroom Lab recordings (docs/specs/lab-web.md LW7, LW12): mine and the ones shared with me. A recording still on its way is listed from the
// moment it stops, with where it is; the page asks again while one is on its way and the page is looked at, and a row turns playable by itself.
// Data from GET /api/lab/sessions and its `?onway=`.
"use strict";
(function () {
  const S = window.GreenroomSignin, Sh = window.GreenroomShell, W = window.LabUpload, el = S.el;
  const MOVING = 4000, STUCK = 15000, SLOWEST = 60000;

  async function start() {
    const ctx = await Sh.boot({ page: "lab", search: false });
    const c = ctx.content;
    c.classList.add("lb-page", "lb-recordings");
    const rows = window.LabRows("Recordings");
    const out = el("div", null, el("div", { class: "lb-loading", role: "status", "aria-label": "Loading" }, el("div", { class: "skeleton" }), el("div", { class: "skeleton" })));

    let sessions = [], waiting = [], order = [], timer = 0, failures = 0, turn = 0, scope = "all", loaded = false;
    // All / Mine / Shared with me and the search, shown once there is anything to narrow.
    const find = el("input", { type: "search", "aria-label": "Search names and notes", placeholder: "Search names and notes", autocomplete: "off", spellcheck: "false" });
    const whose = window.LabUI.seg("Whose", [{ value: "all", label: "All" }, { value: "mine", label: "Mine" }, { value: "shared", label: "Shared with me" }], scope, (v) => { scope = v; if (loaded) draw(); });
    const tools = el("div", { class: "lb-find", hidden: true }, whose.node, el("div", { class: "lb-search" }, Sh.icon("search"), find));
    find.addEventListener("input", () => draw());
    c.append(el("div", { class: "lb-head" }, el("div", { class: "t" }, el("h1", null, "Recordings")), tools), out, el("p", { class: "binlink" }, el("a", { href: "/deleted/" }, "Recently deleted"))); c.focus({ preventScroll: true });
    const first = (name) => String(name || "").trim().split(/\s+/)[0];
    const onWay = (s) => !s.hasPackage;
    const keyOf = (x) => "s" + x.id;

    async function allow(button) {
      button.disabled = true;
      const r = await S.api("/api/labs/upload-permission/start", "POST", { lasting: true, next: "/recordings/" });
      if (r.status === 200 && r.body && r.body.url) return location.assign(r.body.url);
      button.disabled = false;
      Sh.toast((r.body && r.body.error) || "That didn’t work. Try again.", true);
    }

    function item(x, now) {
      const mine = x.mine !== false, waitingOne = x.mine === undefined;
      const owner = mine ? "" : first(x.owner && x.owner.name);
      const length = x.length || (x.ended > x.started ? (x.ended - x.started) / 1000 : 0);
      const sub = [x.device, W.when(x.started, now), length ? clock(length) : "", mine && x.sections ? x.sections + (x.sections === 1 ? " section" : " sections") : "", mine ? "" : "Shared by " + ((x.owner && x.owner.name) || "someone")].filter(Boolean).join(" · ");
      const ready = !waitingOne && x.hasPackage;
      const href = waitingOne ? null : "/session/?id=" + encodeURIComponent(x.id);
      const u = ready ? null : x.upload;
      const words = ready ? null : W.words(u, { laptop: x.device || "", mine, owner, now });
      const action = words && mine && words.need === "workdrive" ? { label: "Connect", href: "/app/account/#connections" }
        : words && mine && words.need === "permission" ? { label: "Allow uploads", run: allow } : null;
      // CR33: one of mine that is still only on its laptop can be deleted; one that has begun to upload is deleted from its own page.
      const remove = waitingOne ? (opener) => askDelete(x, opener) : null;
      return { key: keyOf(x), title: x.title, href, sub, thumb: ready && x.cloud ? x.cloud.thumb : "", ready, words, watch: ready ? href : null, action, remove };
    }
    function askDelete(x, opener) {
      const device = x.device || "its laptop";
      const there = x.upload && x.upload.removed ? device + " is no longer in the lab, so its copy stays on that computer." : device + " removes it the next time it is online.";
      Sh.dialog("Delete this recording?", (body, close) => {
        const msg = el("p", { class: "msg", role: "status" });
        const go = el("button", { class: "btn danger", type: "button" }, "Delete recording"), keep = el("button", { class: "btn", type: "button" }, "Keep it");
        keep.addEventListener("click", close);
        go.addEventListener("click", async () => {
          go.disabled = true;
          const r = await S.api("/api/lab/sessions/" + encodeURIComponent(x.id), "DELETE");
          if (r.status !== 200 && r.status !== 404) { go.disabled = false; msg.textContent = (r.body && r.body.code === "uploading" && r.body.error) || "Couldn\u2019t delete. Check your connection and try again."; msg.className = "msg err"; return; }
          close(); await load(); Sh.toast("Deleted.");
        });
        body.append(el("p", null, x.title + " has not been uploaded, so there is no other copy. " + there + " This cannot be undone."), msg, el("div", { class: "row" }, keep, go));
        setTimeout(() => keep.focus(), 0);
      }, opener);
    }
    const clock = (sec) => { const n = Math.floor(sec), h = Math.floor(n / 3600), m = Math.floor(n / 60) % 60, s = String(n % 60).padStart(2, "0"); return h ? h + ":" + String(m).padStart(2, "0") + ":" + s : m + ":" + s; };

    const all = () => [...waiting, ...sessions];
    // On the way first, oldest first, then the rest, newest first. Kept while the page is open: a row does not jump when it becomes ready.
    function arrange() {
      const known = new Set(order);
      const list = all();
      const fresh = list.filter((x) => !known.has(keyOf(x)));
      const way = fresh.filter((x) => x.mine === undefined || onWay(x)).sort((a, b) => a.started - b.started);
      const done = fresh.filter((x) => !(x.mine === undefined || onWay(x))).sort((a, b) => b.started - a.started);
      order = [...way.map(keyOf), ...order, ...done.map(keyOf)];
    }
    function draw() {
      const now = Date.now(), any = all().length > 0, byKey = new Map(all().filter((x) => window.LabRules.recMatches(x, scope, find.value)).map((x) => [keyOf(x), x]));
      tools.hidden = !any;
      if (any && !byKey.size) { const [head, words] = window.LabRules.recNone(scope, find.value); return out.replaceChildren(Sh.empty("search", head, words)); }
      if (!byKey.size) return out.replaceChildren(Sh.empty("video", "No Lab recordings", "A recording you make, or one that is shared with you, is listed here."));
      if (out.firstChild !== rows.node) out.replaceChildren(rows.node);
      rows.draw(order.filter((k) => byKey.has(k)).map((k) => item(byKey.get(k), now)));
    }
    function schedule() {
      clearTimeout(timer);
      const pending = [...waiting, ...sessions.filter(onWay)];
      if (!pending.length || document.hidden) return;
      const base = pending.some((x) => W.moving(x.upload)) ? MOVING : STUCK;
      timer = setTimeout(poll, Math.min(SLOWEST, base * 2 ** failures));
    }

    async function load() {
      const mine = ++turn;
      const r = await S.api("/api/lab/sessions");
      if (mine !== turn) return true;
      if (r.status !== 200) return false;
      sessions = r.body.sessions || []; waiting = r.body.waiting || [];
      failures = 0; loaded = true; arrange(); draw(); schedule();
      return true;
    }
    async function poll() {
      if (document.hidden) return;
      const mine = ++turn;
      const ids = sessions.filter(onWay).map((s) => s.id);
      const r = await S.api("/api/lab/sessions?onway=" + ids.join(","));
      if (mine !== turn) return;
      if (r.status !== 200) { failures = Math.min(failures + 1, 4); return schedule(); }
      failures = 0;
      const got = new Map((r.body.sessions || []).map((s) => [s.id, s]));
      const now = r.body.waiting || [];
      // A row that came or went (an upload has begun, one was deleted): read the whole list again.
      const changed = ids.some((id) => !got.has(id)) || now.length !== waiting.length || now.some((w) => !waiting.some((x) => x.id === w.id));
      if (changed) { if (!(await load())) { failures = 1; schedule(); } return; }
      sessions = sessions.map((s) => got.get(s.id) || s); waiting = now;
      draw(); schedule();
    }

    // Back from Zoho's page (upload-permission.js).
    const q = new URLSearchParams(location.search), back = q.get("allow");
    if (back) {
      history.replaceState(null, "", "/recordings/");
      if (back === "finish") {
        const r = await S.api("/api/labs/upload-permission/finish", "POST", {});
        Sh.toast(r.status === 200 ? "Uploads allowed." : (r.body && r.body.error) || "That didn’t work. Press Allow uploads again.", r.status !== 200);
      } else Sh.toast(back === "declined" ? "Uploads were not allowed." : back === "blocked" ? "Your Zoho admin blocks this. Ask them to allow Greenroom Lab." : "That didn’t work. Press Allow uploads again.", true);
    }
    if (!(await load())) {
      const again = el("button", { class: "btn", type: "button" }, "Reload");
      again.addEventListener("click", () => location.reload());
      out.replaceChildren(Sh.empty("video", "Couldn’t load your Lab recordings", "Check your connection, then try again.", again));
    }
    // Another tab, or the Mac: read again when the page is looked at.
    document.addEventListener("visibilitychange", () => { if (document.hidden) clearTimeout(timer); else load(); });
  }
  start();
})();
