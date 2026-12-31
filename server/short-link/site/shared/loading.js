// The loading mark and the page shapes (shared/loading.css says what each is). Written for old phones too.
"use strict";
(function (root) {
  var PEN = "M660,117 H262 Q117,117 117,262 V738 Q117,883 262,883 H703 Q848,883 848,738 V420";
  var ROOM = "M0,240C0,107.452 107.452,0 240,0L585,0C623.66,0 655,31.34 655,70L655,165C655,203.66 623.66,235 585,235L275,235C252.909,235 235,252.909 235,275L235,725C235,747.091 252.909,765 275,765L690,765C712.091,765 730,747.091 730,725L730,430L910,430C940.376,430 965,454.624 965,485L965,860C965,937.32 902.32,1000 825,1000L240,1000C107.452,1000 0,892.548 0,760Z";
  var ARM = "M740,430C735,430 731,429.8 726.768,430.722L521.73,476.554C484.001,484.987 460.252,522.409 468.686,560.138C477.119,597.867 514.541,621.616 552.27,613.182L705.637,578.901C718.134,576.107 730,585.614 730,598.419L740,598.419L810,500C810,461.34 778.66,430 740,430Z";
  var SVG = "http://www.w3.org/2000/svg", made = 0, first = 0;
  function node(name, attrs) { var e = document.createElementNS(SVG, name); for (var k in attrs) e.setAttribute(k, attrs[k]); return e; }
  function box(tag, cls, kids) { var e = document.createElement(tag); if (cls) e.className = cls; for (var i = 0; kids && i < kids.length; i++) e.appendChild(kids[i]); return e; }

  // The mark, each with a mask of its own. `small` inside a card. "Still trying…" shows by itself after 8 s.
  function mark(small) {
    var id = "grm" + (++made), wrap = box("div", "grload" + (small ? " small" : ""));
    wrap.setAttribute("role", "status");
    wrap.setAttribute("aria-label", "Loading");
    wrap.grBorn = Date.now();
    var svg = node("svg", { viewBox: "0 0 965 1000", "aria-hidden": "true" });
    var mask = node("mask", { id: id, maskUnits: "userSpaceOnUse", x: -20, y: -20, width: 1005, height: 1040 });
    mask.appendChild(node("path", { "class": "pen", pathLength: 1, d: PEN }));
    svg.appendChild(mask);
    svg.appendChild(node("path", { "class": "room", mask: "url(#" + id + ")", d: ROOM }));
    svg.appendChild(node("rect", { "class": "screen", x: 280, y: 280, width: 222, height: 136, rx: 34 }));
    svg.appendChild(node("path", { "class": "arm", d: ARM }));
    svg.appendChild(node("rect", { "class": "head", x: 730, y: 155, width: 235, height: 235, rx: 75 }));
    wrap.appendChild(svg);
    var still = box("p", "still");
    still.textContent = "Still trying\u2026";
    wrap.appendChild(still);
    return wrap;
  }

  // The answer is here: draw the page now; this takes the mark (if it had shown) away over it. Never holds anything back.
  function ready(el) {
    el = el || document.querySelector(".grload:not(.small):not(.leaving)");
    if (!el || !el.parentNode) return;
    var age = el.grBorn ? Date.now() - el.grBorn : root.performance ? root.performance.now() : 1000;
    el.parentNode.removeChild(el);
    if (age < 300) return;
    el.className += " leaving";
    document.body.appendChild(el);
    setTimeout(function () { if (el.parentNode) el.parentNode.removeChild(el); }, 200);
  }

  // Shapes where the real things will be, in the pages' own boxes, so nothing jumps. kind: home | list | setup | rows.
  function ghost(kind) {
    function g(cls, i) { return box("div", "ghost " + cls + (i ? " d" + (i % 4) : "")); }
    function head() { var h = box("div", "sec", [g("bar")]); return h; }
    function grid(cls, n) { var out = []; for (var i = 0; i < n; i++) out.push(cls === "recs" ? box("div", "rec", [g("thumb", i), g("line", i)]) : g("room", i)); return box("div", cls, out); }
    var kids = [];
    if (kind === "home") kids = [box("div", "hero", [g("gh-hero"), g("gh-join", 1)]), head(), grid("rooms", 4), head(), grid("recs", 4)];
    else if (kind === "list") kids = [head(), grid("rooms", 8)];
    else if (kind === "setup") kids = [g("gh-head"), box("div", "four", [g("gh-tog"), g("gh-tog", 1), g("gh-tog", 2), g("gh-tog", 3)]), box("div", "two", [g("gh-panel"), g("gh-panel", 1)])];
    else kids = [g("gh-row"), g("gh-row", 1), g("gh-row", 2)];
    first = first || Date.now();
    var page = box("div", Date.now() - first > 300 ? "ghosts shown" : "ghosts", kids);
    page.setAttribute("role", "status");
    page.setAttribute("aria-label", "Loading");
    return page;
  }

  root.GrLoad = { mark: mark, ready: ready, ghost: ghost };
})(window);
