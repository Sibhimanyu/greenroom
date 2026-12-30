// The control page's panels: which are open (kept in this browser for each role), where they stand, and how they move there.
// A panel keeps its nodes while it is closed, so what was typed and where it was read to are still there when it comes back.
"use strict";
(function (root) {
  const KEY = "greenroom.rooms.panels.";
  const still = () => root.matchMedia("(prefers-reduced-motion: reduce)").matches;
  const MOVE = { duration: 220, easing: "cubic-bezier(.2, .7, .3, 1)" };

  root.RoomsPanels = ({ el, icon, R, demo }) => {
    const role = (op) => (op ? "op" : "mod");
    // A demo address says what is open (&panel=chatpeople, &panel=none) and keeps nothing.
    const fixed = demo && demo.panel ? R.dock(true).concat("controls").filter((id) => demo.panel.indexOf(id) >= 0) : null;
    const load = (op) => {
      if (fixed) return fixed.slice();
      try { const kept = JSON.parse(root.localStorage.getItem(KEY + role(op))); if (Array.isArray(kept)) return kept; } catch (_) {}
      return undefined;
    };
    const keep = (op, open) => { if (fixed) return; try { root.localStorage.setItem(KEY + role(op), JSON.stringify(open)); } catch (_) {} };

    let nodes = {}, stage = null, was = [], laid = "";
    const places = {};   // a closed panel's place in its list
    const build = (stageNode, panels) => { stage = stageNode; nodes = panels; was = []; laid = ""; };
    const list = (id) => nodes[id].querySelector(".pbody");

    // The panel on its way out: a copy fades where it stood.
    function ghost(node, at) {
      if (still() || !at.width) return;
      const copy = node.cloneNode(true);
      copy.hidden = false; copy.inert = true; copy.setAttribute("aria-hidden", "true"); copy.classList.add("ghost");
      copy.querySelectorAll("[data-key]").forEach((x) => x.removeAttribute("data-key"));
      Object.assign(copy.style, { left: at.left + "px", top: at.top + "px", width: at.width + "px", height: at.height + "px" });
      stage.parentNode.append(copy);
      copy.animate([{ opacity: 1, transform: "none" }, { opacity: 0, transform: "translateY(10px)" }], MOVE).finished.finally(() => copy.remove());
    }

    // Shows `open` (ids, in the dock's order). `wide`: a laptop, several at once; else one, with no X. `draw` fills them.
    // `settled`: the panels have come to rest after moving, so what is in view can be measured.
    function arrange({ op, wide, open }, draw, settled) {
      const ids = Object.keys(nodes), moving = was.length > 0 || laid !== "";
      const before = {};
      for (const id of ids) if (!nodes[id].hidden) before[id] = nodes[id].getBoundingClientRect();
      for (const id of was) if (open.indexOf(id) < 0) {
        const body = list(id);
        if (body) places[id] = { top: body.scrollTop, end: body.scrollHeight - body.scrollTop - body.clientHeight < 24 };
        if (wide) ghost(nodes[id], before[id] || { width: 0 });
      }
      for (const id of ids) nodes[id].hidden = open.indexOf(id) < 0;
      layout(op, wide, open);
      draw();
      for (const id of open) {
        const body = list(id);
        if (was.indexOf(id) < 0 && places[id] && body) { body.scrollTop = places[id].end && id === "chat" ? body.scrollHeight : places[id].top; delete places[id]; }
      }
      const sig = [wide, open].join();
      if (sig !== laid && moving && wide && !still()) {
        const moves = open.map((id) => {
          const now = nodes[id].getBoundingClientRect(), from = before[id];
          return nodes[id].animate(from ? [{ transform: "translate(" + (from.left - now.left) + "px," + (from.top - now.top) + "px)" }, { transform: "none" }]
            : [{ opacity: 0, transform: "translateY(10px)" }, { opacity: 1, transform: "none" }], MOVE);
        });
        if (settled) Promise.all(moves.map((a) => a.finished)).then(settled, () => {});
      }
      laid = sig; was = open.slice();
    }

    // Runs on every draw, so nothing is unset on the way: a panel unstyled for a moment would be measured tall, and a long
    // list read near its end would be thrown back.
    function layout(op, wide, open) {
      const panels = stage.querySelector(".panels"), n = open.length;
      panels.hidden = wide && !n;
      // The room's picture takes what the panels leave, so the stage is measured, not the panels.
      const g = wide && n ? R.stage(op, n, stage.clientWidth, stage.clientHeight) : null;
      stage.classList.toggle("below", !!(g && g.below));
      Object.assign(panels.style, {
        gridTemplateColumns: g ? "repeat(" + g.cols + ", minmax(0, 1fr))" : "",
        // No panel is squeezed to make room for another: each keeps room for three messages, and the area scrolls.
        gridTemplateRows: g ? "repeat(" + g.rows + ", minmax(340px, 1fr))" : "",
        width: g && g.width ? g.width + "px" : "", maxWidth: g && g.max ? g.max + "px" : "",
      });
      for (const id of open) nodes[id].style.gridRow = g && g.span > 1 && id === open[0] ? "span " + g.span : "";
    }

    // The page: the head (no way "back": the owner has All rooms, a helper has Leave at the dock's end, at the top right on a
    // phone), what waits, the picture and the panels, and the dock. Returns the parts control.js draws into.
    function frame(app, { own, leave }) {
      const parts = {}, part = (name, tag, attrs, ...kids) => (parts[name] = el(tag, attrs, ...kids));
      const out = (cls) => !own && el("button", { type: "button", class: "leave at-" + cls, "data-key": "leave " + cls, onclick: leave }, icon("leave"), el("span", {}, "Leave"));
      const panels = {};
      const sheet = (id) => (panels[id] = el("section", { class: "card", "data-id": id, "aria-label": id === "controls" ? "Controls" : R.TABS[id], hidden: true },
        el("div", { class: "sheet" }, part(id + "Top", "div", { class: "ptop" }), part(id + "Body", "div", { class: "pbody" }), id === "chat" && part("newer", "button", { type: "button", class: "grc-new", hidden: true }, "New messages"), part(id + "Foot", "div", { class: "pfoot" }))));
      app.replaceChildren(
        el("header", { class: "roomtop" }, el("img", { class: "mark", src: "/favicon.svg?v=2", alt: "Greenroom", width: 34, height: 34 }), own && el("a", { class: "allrooms", href: "/rooms/" }, "All rooms"),
          part("title", "h1", {}), part("where", "h2", { class: "where" }), part("role", "p", { class: "role" }), part("link", "p", { class: "link", role: "status" }), part("take", "button", { type: "button", class: "rec", "data-key": "take", hidden: true, disabled: true }), out("top")),
        el("div", { class: "notes" },
          part("alert", "p", { class: "alertline", role: "alert", hidden: true }),
          part("waits", "div", { class: "waits", hidden: true }),
          part("saved", "p", { class: "savedline", role: "status", hidden: true }),
          part("quiet", "p", { class: "quietline", role: "status", hidden: true })),
        part("stage", "div", { class: "stage" },
          part("lead", "div", { class: "lead" }, part("show", "div", { class: "picture" }), part("bar", "div", { class: "tools", role: "group", "aria-label": "Room controls" })),
          el("div", { class: "panels" }, R.dock(true).concat("controls").map(sheet)),
          part("nothing", "p", { class: "nothing", hidden: true }, "Nothing is open. Pick one below.")),
        part("dock", "nav", { class: "dock", "aria-label": "Room" }, part("rule", "i", { class: "rule", "aria-hidden": "true" }), part("tabs", "div", { class: "tabs" }), out("end"), own && part("shut", "div", { class: "shut" })),
        part("toast", "p", { class: "toast", role: "status", hidden: true }),
        part("heard", "p", { class: "visually", "aria-live": "polite" }),
        part("ask", "div", { class: "dialog", hidden: true }));
      build(parts.stage, panels);
      return parts;
    }

    return { load, keep, frame, arrange };
  };
})(window);
