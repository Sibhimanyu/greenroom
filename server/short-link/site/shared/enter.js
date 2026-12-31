// One page, no load between states (day 21): from the code, the Present or Ask page is drawn into this document and the address
// changes with history. It loads what that page's own index.html loads (those files never change; an old address still opens
// them). Anything goes wrong: an ordinary page load to the same address.
"use strict";
(function (root) {
  if (root.GreenroomEnter) return;
  const PAGES = {
    present: { title: "Present with Greenroom", shell: "/present/shell.html", css: "/present/present.css", js: ["/present/rules.js", "/present/unzip.js", "/present/present.js"] },
    ask: { title: "Ask a question", shell: "/ask/shell.html", css: "/ask/ask.css", js: ["/ask/qrparse.js", "/ask/page.js"] },
  };
  let going = false;
  root.GreenroomEnter = function (path) {
    const m = /^\/(present|ask)\/#[0-9]{6}$/.exec(path), page = m && PAGES[m[1]], app = document.getElementById("app");
    if (going) return;
    going = true;
    if (!page || !app || !window.history.pushState) { location.href = path; return; }
    const t = "?t=" + Date.now();
    const old = Array.prototype.slice.call(document.querySelectorAll('link[rel="stylesheet"]'));
    const css = document.createElement("link");
    css.rel = "stylesheet"; css.href = page.css + t; css.media = "not all";   // fetched now, applied with the markup: no unstyled frame
    const styled = new Promise((ok, no) => { css.onload = ok; css.onerror = no; });
    document.head.appendChild(css);
    const script = (src) => new Promise((ok, no) => { const s = document.createElement("script"); s.src = src + t; s.async = false; s.onload = ok; s.onerror = no; document.body.appendChild(s); });
    Promise.all([fetch(page.shell + t, { cache: "no-store" }).then((r) => { if (!r.ok) throw new Error(r.status); return r.text(); }), styled])
      .then(([html]) => {
        history.pushState(null, "", path);
        window.addEventListener("popstate", () => location.reload());   // Back: the page that address names, from the start
        app.innerHTML = html; css.media = "all"; old.forEach((l) => l.remove()); document.title = page.title;
        return page.js.reduce((p, src) => p.then(() => script(src)), Promise.resolve());
      })
      .catch(() => { location.href = path; });
  };
})(window);
