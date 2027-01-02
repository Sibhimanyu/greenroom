// A recording's row, on the ended page and in Recordings (docs/specs/lab-web.md LW12): picture, name, where it is, and Watch. Rows are kept
// between draws and remade only when what they show changes, so the focus and the pictures stay; a screen reader is told when a row's state
// changes (not each step of a percentage).
"use strict";
(function () {
  const S = window.GreenroomSignin, Sh = window.GreenroomShell, el = S.el;
  const SVG = "http://www.w3.org/2000/svg";
  const play = () => {
    const s = document.createElementNS(SVG, "svg");
    for (const [k, v] of Object.entries({ viewBox: "0 0 24 24", class: "icon", "aria-hidden": "true", focusable: "false" })) s.setAttribute(k, v);
    const p = document.createElementNS(SVG, "path"); p.setAttribute("d", "M8 5.5v13l10.5-6.5z"); s.append(p);
    return s;
  };

  function status(w) {
    if (!w) return el("div", { class: "lb-up" });
    const bar = w.percent === null ? null : el("div", { class: "lb-bar", role: "progressbar", "aria-label": "Uploaded", "aria-valuemin": "0", "aria-valuemax": "100", "aria-valuenow": String(w.percent) }, el("i"));
    if (bar) bar.firstChild.style.width = w.percent + "%";
    return el("div", { class: "lb-up" + (w.warn ? " warn" : "") }, el("p", { class: "t" }, w.title), bar, w.line ? el("p", { class: "l" }, w.line) : null);
  }

  // item: {key, title, href?, sub, thumb?, ready, words? (LabUpload.words, or {title, line, percent: null}), watch?, action?: {label, href?, run?},
  // remove?: fn(button), a Delete beside the action}
  function row(item) {
    const picture = el("span", { class: "th" + (item.ready ? "" : " q"), "aria-hidden": "true" }, Sh.icon("film"));
    if (item.thumb) {
      const img = el("img", { src: item.thumb, alt: "" });
      img.addEventListener("error", () => img.remove());
      picture.append(img);
    }
    const act = item.action
      ? item.action.href ? el("a", { class: "btn white", href: item.action.href, "data-k": "act" }, item.action.label) : el("button", { type: "button", class: "btn white", "data-k": "act" }, item.action.label)
      : item.watch ? el("a", { class: "btn primary", href: item.watch, "data-k": "watch", "aria-label": "Watch " + item.title }, play(), "Watch") : el("span");
    if (item.action && item.action.run) act.addEventListener("click", () => item.action.run(act));
    let last = act;
    if (item.remove) {
      const del = el("button", { type: "button", class: "btn white", "data-k": "del", "aria-label": "Delete " + item.title }, "Delete");
      del.addEventListener("click", () => item.remove(del));
      last = el("div", { class: "acts" }, item.action ? act : null, del);
    }
    return el("li", { class: "lb-rc" + (item.words ? "" : " plain") }, picture,
      el("div", { class: "n" }, el("h2", null, item.href ? el("a", { href: item.href, "data-k": "name" }, item.title) : item.title), el("p", null, item.sub)),
      status(item.words), last);
  }

  window.LabRows = (label) => {
    const list = el("ul", { class: "lb-rcs", "aria-label": label });
    const live = el("p", { class: "sr", role: "status", "aria-live": "polite" });
    const kept = new Map();   // key -> {node, sig, said}
    const node = el("div", null, list, live);
    function draw(items) {
      const news = [];
      const nodes = items.map((item) => {
        // A signed picture address is new each time it is asked for: a row is not remade for that alone.
        const sig = JSON.stringify([item.title, item.href, item.sub, !!item.thumb, item.ready, item.words, item.watch, item.action && item.action.label, !!item.remove]);
        const said = item.words ? item.words.title.replace(/ [0-9]+%$/, "") : item.watch ? "Ready to watch" : "";
        const had = kept.get(item.key);
        if (had && had.sig === sig) return had.node;
        const made = row(item);
        if (had) {
          const k = had.node.contains(document.activeElement) ? document.activeElement.getAttribute("data-k") : null;
          had.node.replaceWith(made);
          if (k) { const again = made.querySelector('[data-k="' + k + '"]') || made.querySelector("a, button"); if (again) again.focus({ preventScroll: true }); }
          if (had.said !== said) news.push(item.title + ": " + said);
        }
        kept.set(item.key, { node: made, sig, said });
        return made;
      });
      const keys = new Set(items.map((i) => i.key));
      for (const [key, x] of kept) if (!keys.has(key)) { x.node.remove(); kept.delete(key); }
      nodes.forEach((n, i) => { if (list.children[i] !== n) list.insertBefore(n, list.children[i] || null); });
      if (news.length) live.textContent = news.join(". ");
    }
    return { node, draw };
  };
})();
