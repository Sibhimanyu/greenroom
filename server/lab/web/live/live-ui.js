// Small parts of the live pages: icons the shell lacks, a node redrawn only when what it shows changes (the focus stays), and a video element.
"use strict";
(function () {
  const S = window.GreenroomSignin, Sh = window.GreenroomShell, el = S.el;
  const SVG = "http://www.w3.org/2000/svg";
  const P = {};
  // Ask Zoho for the create-only permission laptops upload with (CR40). `next`: the live page to come back to. tab: keep this page.
  // -> "" (on the way) or what went wrong.
  P.allowUploads = async (me, next, tab) => {
    let w = null;
    if (tab) { try { w = window.open("", "_blank"); if (w) w.opener = null; } catch (_) { w = null; } }
    const U = window.LabUI;
    const r = await U.call(me, "/upload-permission/start", "POST", { lasting: true, next });
    if (r.status === 200 && r.body && r.body.url) { if (w) w.location.href = r.body.url; else location.assign(r.body.url); return ""; }
    if (w) w.close();
    return U.why(r, "That didn’t work. Try again.");
  };
  const PATHS = {
    back: "M15 6l-6 6 6 6", headphones: "M4 15v-3a8 8 0 0 1 16 0v3|M4 14h3v6H5a1 1 0 0 1-1-1z|M20 14h-3v6h2a1 1 0 0 0 1-1z", point: "M6 3l12 10h-7l-4 7z", full: "M4 9V4h5|M20 9V4h-5|M4 15v5h5|M20 15v5h-5", unfull: "M9 4v5H4|M15 4v5h5|M9 20v-5H4|M15 20v-5h5", more: "M5 12h.01|M12 12h.01|M19 12h.01", warn: "M12 4L2.5 20h19z|M12 10v4|M12 17v.01", x: "M6 6l12 12|M18 6L6 18", check: "M5 13l4 4L19 7", pen: "M4 20l4-1L19 8l-3-3L5 16z|M14 7l3 3",
    move: "M12 3v18|M3 12h18|M9 6l3-3 3 3|M9 18l3 3 3-3|M6 9l-3 3 3 3|M18 9l3 3-3 3",
    flask: "M10 3v6L4.5 18a2 2 0 0 0 1.7 3h11.6a2 2 0 0 0 1.7-3L14 9V3|M8 3h8|M7 15h10",
    user: "M12 11a3.5 3.5 0 1 0 0-7 3.5 3.5 0 0 0 0 7z|M6 20a6 6 0 0 1 12 0",
    person: "M9 11a3.5 3.5 0 1 0 0-7 3.5 3.5 0 0 0 0 7z|M3 20a6 6 0 0 1 12 0|M18 8v6|M15 11h6", eye: "M2 12s3.5-6 10-6 10 6 10 6-3.5 6-10 6S2 12 2 12z|M12 15a3 3 0 1 0 0-6 3 3 0 0 0 0 6z",
    send: "M5 12h14|M13 6l6 6-6 6", plus: "M12 5v14|M5 12h14", sound: "M4 10v4h4l5 4V6l-5 4z|M17 9a4 4 0 0 1 0 6",
    highlighter: "M9 15l-2-2 9-9 4 4-9 9z|M7 13l-2 5 5-2|M4 21h8", arrow: "M6 18L18 6|M9 6h9v9", eraser: "M9 20l-5-5L14 5l6 6-9 9z|M9 10l6 6|M11 20h9",
    undo: "M9 7L4 12l5 5|M4 12h11a5 5 0 0 1 0 10", trash: "M5 7h14|M10 7V4h4v3|M7 7l1 13h8l1-13",
    sun: "M12 16a4 4 0 1 0 0-8 4 4 0 0 0 0 8z|M12 2v2|M12 20v2|M2 12h2|M20 12h2|M5 5l1.5 1.5|M17.5 17.5L19 19|M19 5l-1.5 1.5|M6.5 17.5L5 19",
  };
  P.icon = (name) => {
    if (!PATHS[name]) return Sh.icon(name);
    const s = document.createElementNS(SVG, "svg");
    for (const [k, v] of Object.entries({ viewBox: "0 0 24 24", class: "icon", "aria-hidden": "true", focusable: "false" })) s.setAttribute(k, v);
    for (const d of PATHS[name].split("|")) { const p = document.createElementNS(SVG, "path"); p.setAttribute("d", d); s.append(p); }
    return s;
  };

  const shown = new WeakMap();
  // Draws `node` again only when `key` differs. A control that had the focus gets it back by its data-k.
  P.patch = (node, key, build) => {
    if (shown.get(node) === key) return false;
    shown.set(node, key);
    const a = document.activeElement, k = a && node.contains(a) ? a.getAttribute("data-k") : null;
    node.replaceChildren(...[].concat(build()).filter(Boolean));
    if (k) { const next = node.querySelector('[data-k="' + CSS.escape(k) + '"]'); if (next) next.focus({ preventScroll: true }); }
    return true;
  };

  P.video = (cls) => {
    const v = el("video", { class: cls, playsinline: true, "aria-hidden": "true" });
    v.muted = true; v.autoplay = true;
    return v;
  };
  P.attach = (node, stream) => {
    if (node.srcObject === (stream || null)) return;
    node.srcObject = stream || null;
    if (stream) node.play().catch(() => {});
  };
  P.btn = (label, cls, k, run, attrs) => {
    const b = el("button", Object.assign({ class: "btn " + cls, type: "button", "data-k": k }, attrs || {}), ...[].concat(label));
    if (run) b.addEventListener("click", () => run(b));
    return b;
  };

  // setTimeout that keeps its time in a hidden tab (tick.js). Falls back to the page's own.
  let worker = null, next = 0;
  const waiting = new Map();
  try {
    worker = new Worker("/live/tick.js");
    worker.onmessage = (e) => { const fn = waiting.get(e.data); waiting.delete(e.data); if (fn) fn(); };
  } catch (_) { worker = null; }
  P.wait = (ms, fn) => {
    if (!worker) { const t = setTimeout(fn, ms); return () => clearTimeout(t); }
    const id = ++next;
    waiting.set(id, fn); worker.postMessage({ id, ms });
    return () => { waiting.delete(id); worker.postMessage({ id, stop: true }); };
  };

  window.LiveParts = P;
})();
