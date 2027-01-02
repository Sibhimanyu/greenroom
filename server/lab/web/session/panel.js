// The panel beside the picture: Notes, Transcript, Heatmap and Activity. Notes is always first, empty or not (LW12); the others are there when
// the take has something for them. The panel closes and opens again, and every note and row jumps the video. What lies under the list (the
// box for a new note, the map's buttons) is the tab's own node, left in place between draws so that typing and focus stay. All recording text
// is put in as text.
"use strict";
(function () {
  const S = window.GreenroomSignin, Sh = window.GreenroomShell, P = window.LabPlayerRules, el = S.el;

  // o: {seek(ms), viewer, owner, onTab(tab), onClose(closed)}. A tab: {id, label, foot?: node, notes + mayDelete(note) + remove(note, button) +
  // empty | lines | activity | node()}
  window.LabPanel = (o) => {
    const node = el("aside", { class: "rp-panel", "aria-label": "About this recording" });
    const top = el("div", { class: "rp-ptop" }), body = el("div", { class: "rp-body", role: "tabpanel", id: "rp-body" }), foot = el("div", { class: "rp-foot" });
    let tabs = [], cur = null, closed = false, rows = [], at = -2, follow = null, filter = "all", ms = 0;

    const button = (label, cls, run, attrs) => { const b = el("button", Object.assign({ type: "button", class: cls }, attrs || {}), label); b.addEventListener("click", () => run(b)); return b; };

    function mark() {
      const i = P.currentIndex(rows.map((r) => r.row), ms);
      if (i === at) return;
      const first = at === -2;
      at = i;
      rows.forEach((r, k) => { if (k === i) r.node.setAttribute("aria-current", "true"); else r.node.removeAttribute("aria-current"); r.node.classList.toggle("now", k === i); });
      // Keep the row in sight, without moving the page and never under the person's own hand.
      if (i >= 0 && !body.matches(":hover") && !body.contains(document.activeElement) && body.scrollHeight > body.clientHeight + 4) {
        const n = rows[i].node, top = n.offsetTop - body.offsetTop;
        if (first || top < body.scrollTop || top + n.offsetHeight > body.scrollTop + body.clientHeight) body.scrollTop = Math.max(0, top - body.clientHeight / 2);
      }
    }
    const rowList = (items, make) => {
      const box = el("ul", { class: "rp-rows" });
      for (const it of items) { const n = make(it); rows.push({ row: it, node: n }); box.append(el("li", null, n)); }
      return box;
    };
    const jump = (row) => () => o.seek(P.jumpTo(row.ms));

    function notes(tab) {
      const out = [], filters = P.noteFilters(tab.notes);
      if (!filters.some((f) => f.key === filter)) filter = "all";
      if (filters.length) {
        out.push(el("div", { class: "rp-chips", role: "group", "aria-label": "Show" }, ...filters.map((f) => button(f.label + " " + f.count, "rp-chip", () => { filter = f.key; draw(); const b = node.querySelector(".rp-chips [aria-pressed=true]"); if (b) b.focus(); }, { "aria-pressed": String(f.key === filter) }))));
      }
      out.push(el("p", { class: "rp-taskline", hidden: true }));
      if (!tab.notes.length) out.push(el("p", { class: "rp-empty" }, tab.empty));
      else {
        const box = el("ul", { class: "rp-rows" });
        for (const n of tab.notes.filter((x) => filter === "all" || x.tag === filter)) {
          const b = button("", "rp-note", jump(n), { "data-note": n.id });
          b.append(el("span", { class: "m" }, el("b", null, P.clock(n.ms)), n.by ? el("span", null, n.by) : null, n.tag === "note" ? null : el("span", { class: "rp-tag tag-" + n.tag }, n.name)),
            n.text ? el("span", { class: "t" }, n.text) : el("span", { class: "sr" }, n.name));
          rows.push({ row: n, node: b });
          box.append(el("li", tab.mayDelete(n) ? { class: "own" } : null, b, tab.mayDelete(n) ? button(Sh.icon("x"), "rp-del", (x) => tab.remove(n, x), { "aria-label": "Delete the note at " + P.clock(n.ms), title: "Delete" }) : null));
        }
        out.push(box);
      }
      return out;
    }
    function transcript(tab) {
      return [rowList(tab.lines, (l) => {
        const b = button("", "rp-note", jump(l));
        b.append(el("span", { class: "m" }, el("b", null, P.clock(l.ms)), el("span", null, l.who)), el("span", { class: "t" }, l.text));
        return b;
      })];
    }
    function activity(tab) {
      const a = tab.activity, out = [el("p", { class: "rp-say" }, o.owner ? "Seen only by you and people who can edit." : "Seen only by the owner and people who can edit.")];
      const section = (title, items, make) => {
        if (!items.length) return;
        out.push(el("h3", { class: "rp-sect" }, title), el("ul", { class: "rp-rows tight" }, ...items.map((it) => { const b = button("", "rp-line-row", jump(it)); b.append(el("b", null, P.clock(it.ms)), ...make(it)); return el("li", null, b); })));
      };
      section("Pages visited", a.pages, (p) => [el("span", { class: "w" }, p.title), el("span", { class: "d" }, p.address)]);
      section("Clicks and keys", a.inputs, (i) => [el("span", { class: "w" }, i.text, i.key ? " " : null, i.key ? el("kbd", null, i.key) : null)]);
      section("Page problems", a.problems, (p) => [el("span", { class: "w" }, p.text), el("span", { class: "d" }, p.detail)]);
      if (a.hasKeys) out.push(el("p", { class: "rp-say" }, "Keys are shortcuts and special keys only. Typed words are never kept."));
      return out;
    }
    const render = { notes, transcript, activity, heat: (tab) => [tab.node()] };

    function focusTab() { const b = node.querySelector("[role=tab][aria-selected=true]"); if (b) b.focus(); }
    function choose(id, focus) { cur = id; draw(); body.scrollTop = 0; if (focus) focusTab(); o.onTab(active()); }
    function setClosed(v, focus) {
      closed = v; draw(); o.onClose(closed); o.onTab(active());
      if (focus) { const b = node.querySelector(closed ? ".rp-open" : "[role=tab][aria-selected=true]"); if (b) b.focus(); }
    }
    const active = () => (closed ? null : cur);

    function draw() {
      rows = []; at = -2;
      node.classList.toggle("closed", closed);
      if (!tabs.length) return node.replaceChildren();
      if (closed) return node.replaceChildren(button(Sh.icon("chev"), "rp-x rp-open", () => setClosed(false, true), { "aria-label": "Open the panel" }));
      if (!tabs.some((t) => t.id === cur)) cur = tabs[0].id;
      const tab = tabs.find((t) => t.id === cur);
      const bar = el("div", { class: "rp-tabs", role: "tablist", "aria-label": "About this recording" }, ...tabs.map((t) => button(t.label, "", () => choose(t.id, true), { role: "tab", id: "rp-tab-" + t.id, "aria-controls": "rp-body", "aria-selected": String(t.id === cur), tabindex: t.id === cur ? "0" : "-1" })));
      bar.addEventListener("keydown", (e) => {
        const step = e.key === "ArrowRight" ? 1 : e.key === "ArrowLeft" ? -1 : 0;
        if (!step) return;
        e.preventDefault(); e.stopPropagation();
        choose(tabs[(tabs.findIndex((t) => t.id === cur) + step + tabs.length) % tabs.length].id, true);
      });
      // The list and the foot stay the same nodes: only what is in them changes, so a box being typed in is not taken out of the page.
      if (node.firstChild !== top) node.replaceChildren(top, body, foot);
      const barHad = top.contains(document.activeElement);
      top.replaceChildren(bar, button(Sh.icon("x"), "rp-x", () => setClosed(true, true), { "aria-label": "Close the panel" }));
      if (barHad) focusTab();
      body.setAttribute("aria-labelledby", "rp-tab-" + cur);
      const scrolled = body.scrollTop;
      body.replaceChildren(...[o.viewer && cur === tabs[0].id ? el("p", { class: "rp-plain" }, "You can watch and read. Keys and page details are for people who can edit.") : null, ...render[cur](tab)].filter(Boolean));
      body.scrollTop = scrolled;
      if (foot.firstChild !== (tab.foot || null)) foot.replaceChildren(...(tab.foot ? [tab.foot] : []));
      mark(); if (follow) taskLine(follow);
    }
    function taskLine(task) { const n = node.querySelector(".rp-taskline"); if (n) { n.hidden = !task; n.textContent = task ? window.LabPlayerRules.sectionWords(task, ". ") : ""; } }

    return {
      node,
      get tab() { return active(); },
      get closed() { return closed; },
      set(list) { tabs = list; draw(); o.onTab(active()); },
      redraw: draw,
      update(t, task) { ms = t; mark(); if (task !== follow) { follow = task; taskLine(task); } },
    };
  };
})();
