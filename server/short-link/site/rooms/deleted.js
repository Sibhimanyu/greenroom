// /rooms/deleted/: your recordings deleted in the last 30 days. Restore, or delete for good.
"use strict";
(function () {
  const L = window.RoomsLibrary, R = window.RoomsRules;
  window.RoomsNet.start((net) => window.RoomsPage(net, (p) => {
    const { el, D, api } = p;
    const LOST = "Can\u2019t reach Greenroom. Trying again.";
    let rows = [], said = "", shown = false, lost = false, next = 0;
    async function load() {
      const r = await api("/api/library/sessions?trashed=1");
      if (r.status === 401) return p.signin();
      clearTimeout(next);
      // What was listed stays, with nothing to press, until it can be read again.
      if (r.status !== 200) { if (!shown) return p.retry(); lost = true; next = setTimeout(load, 4000); return draw(); }
      if (lost) said = "";
      lost = false; shown = true;
      rows = r.body.sessions || [];
      draw();
    }
    async function act(press, done) {
      const r = await press();
      if (r.status === 401) return p.signin();
      said = r.status === 200 ? done : L.said(r.body.message || r.body.error, r.status === 0 ? "Can\u2019t reach Greenroom. Try again." : "");
      await load();
    }
    function draw() {
      const one = (s) => {
        const title = R.title(s.title, "Recording"), at = encodeURIComponent(s.id);
        const gone = () => D.ask(el, L.ask("Delete for good?", "\u201c" + title + "\u201d and its cloud copy are removed. Copies on your Macs stay.", "Delete for good"),
          () => act(() => api("/api/library/sessions/" + at, "DELETE"), "Deleted for good."));
        return el("div", { class: "item person" }, el("span", {}, title, el("small", { class: "faint" }, "Goes on " + p.when(Date.parse(s.purgeAt)))),
          !lost && el("span", { class: "acts" }, el("button", { type: "button", class: "quiet", onclick: () => act(() => api("/api/library/sessions/" + at + "/restore", "POST", { cid: L.cid() }), "Restored.") }, "Restore"),
            el("button", { type: "button", class: "quiet", onclick: gone }, "Delete")));
      };
      p.main(el("h1", { class: "rectitle" }, "Recently deleted"), el("p", { class: "faint" }, "A deleted recording stays here for 30 days."),
        (lost || said) && el("p", { class: "status-line said-line", role: "status" }, lost ? LOST : said),
        rows.length ? el("div", { class: "setcard" }, rows.map(one)) : el("p", { class: "nothing" }, "Nothing deleted."));
    }
    load();
  }, "recordings"));
})();
