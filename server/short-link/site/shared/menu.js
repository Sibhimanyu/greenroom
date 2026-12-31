// Our own menus and small dialogs on the web, never the browser's (a standing rule, day 27). GrMenu.open: a list of choices
// next to the button that opened it (a sheet from the bottom on a phone). GrMenu.suggest: the same list under a text box.
// GrMenu.copy: a link to copy by hand when the clipboard is not allowed. Looks: menu.css. Nothing here talks to a server.
"use strict";
(function (root) {
  const doc = root.document;
  const sheet = () => root.matchMedia("(max-width: 700px), (max-height: 500px)").matches;
  const el = (tag, attrs, ...kids) => {
    const n = doc.createElement(tag);
    for (const [k, v] of Object.entries(attrs || {})) if (v !== null && v !== undefined && v !== false) { if (k === "class") n.className = v; else n.setAttribute(k, v === true ? "" : v); }
    for (const c of kids.flat()) if (c !== null && c !== undefined && c !== false) n.append(c);
    return n;
  };
  const initials = (name) => String(name || "?").trim().split(/\s+/).map((w) => w[0]).slice(0, 2).join("").toUpperCase();
  let open = null, seq = 0;

  // Where it goes: under what opened it, over it when there is more room there, and never outside the window.
  function place(box, anchor) {
    if (sheet()) { box.style.cssText = ""; return; }
    const r = anchor.getBoundingClientRect(), W = root.innerWidth, H = root.innerHeight, gap = 8;
    const width = Math.min(Math.max(r.width, 260), 340, W - 16);
    box.style.width = width + "px";
    box.style.maxHeight = "";
    const want = Math.min(box.scrollHeight, 420), below = H - r.bottom - gap - 8, above = r.top - gap - 8;
    const up = below < want && above > below;
    const room = Math.min(420, Math.max(120, up ? above : below));
    box.style.maxHeight = room + "px";
    box.style.left = Math.max(8, Math.min(r.left, W - width - 8)) + "px";
    box.style.top = Math.max(8, up ? r.top - gap - Math.min(want, room) : Math.min(r.bottom + gap, H - Math.min(want, room) - 8)) + "px";
    box.classList.toggle("up", up);
  }

  function row(item, id, selectable) {
    if (item.head) return el("p", { class: "grm-group", role: "presentation" }, item.head);
    return el("button", { type: "button", class: "grm-row", id, role: selectable ? "option" : "menuitem", tabindex: "-1", "aria-selected": selectable ? String(!!item.chosen) : null, "data-id": item.id, "data-danger": item.danger ? "" : null },
      item.picture ? el("img", { class: "grm-face", src: item.picture, alt: "" }) : item.face === false ? null : el("span", { class: "grm-face", "aria-hidden": "true" }, item.initials || initials(item.name)),
      el("span", { class: "grm-words" }, el("b", {}, item.name), item.line ? el("small", {}, item.line) : null),
      item.chosen ? el("span", { class: "grm-tick", "aria-hidden": "true" }, "\u2713") : null);
  }

  // A sheet is one step the phone's Back takes: it closes the sheet and nothing else. The step is given back a moment
  // after closing, so a sheet that opens another keeps the one step.
  let giving = 0;
  const stepped = () => !!(root.history && root.history.state && root.history.state.grm);
  function step() {
    root.clearTimeout(giving);
    if (!stepped()) root.history.pushState(Object.assign({}, root.history.state, { grm: true }), "");
  }
  function giveBack() { giving = root.setTimeout(() => { if (stepped()) root.history.back(); }, 0); }
  if (root.addEventListener) root.addEventListener("popstate", () => { if (open && open.sheet && !stepped()) { open.sheet = false; close(true); } });

  function close(back) {
    if (!open) return;
    const o = open; open = null;
    o.undo.forEach((f) => f());
    o.box.remove(); if (o.veil) o.veil.remove();
    if (o.anchor.isConnected) o.anchor.removeAttribute("aria-expanded");
    if (o.combo && o.anchor.isConnected) o.anchor.removeAttribute("aria-activedescendant");
    if (!back) return;
    // The button may have been drawn again since: `again` finds it.
    if (o.sheet) giveBack();
    const to = o.anchor.isConnected ? o.anchor : o.again && o.again();
    if (to && to.focus) to.focus({ preventScroll: true });
  }

  const listen = (undo, target, type, fn, capture) => { target.addEventListener(type, fn, capture); undo.push(() => target.removeEventListener(type, fn, capture)); };
  function follow(o) {
    listen(o.undo, root, "resize", () => { if (o.anchor.isConnected) place(o.box, o.anchor); else close(false); });
    listen(o.undo, doc, "scroll", (e) => { if (!o.box.contains(e.target) && o.anchor.isConnected) place(o.box, o.anchor); }, true);
    listen(o.undo, doc, "pointerdown", (e) => { if (!o.box.contains(e.target) && !o.anchor.contains(e.target) && !(o.again && o.again() && o.again().contains(e.target))) close(false); }, true);
  }

  // {anchor, again?: () => node, label, items: [{id, name, line, picture, chosen}], onPick(id)}
  function menu(opts) {
    if (open && (open.anchor === opts.anchor || (opts.again && open.key === opts.label))) return close(true);
    close(false);
    const items = opts.items, search = items.filter((i) => !i.head).length > 8, selectable = search || items.some((i) => i.chosen), base = "grm" + ++seq;
    const list = el("div", { class: "grm-list", role: selectable ? "listbox" : "menu", id: base, "aria-label": opts.label });
    const find = search ? el("input", { type: "text", class: "grm-find", placeholder: "Search", "aria-label": "Search", role: "combobox", "aria-controls": base, "aria-expanded": "true", autocomplete: "off" }) : null;
    const shutter = sheet() ? el("button", { type: "button", class: "grm-x", "aria-label": "Close" }, "\u00d7") : null;
    const box = el("div", { class: "grm" }, el("div", { class: "grm-head" }, el("p", { "aria-hidden": "true" }, opts.label), shutter), find, list);
    if (shutter) shutter.addEventListener("click", () => close(true));
    const veil = sheet() ? el("div", { class: "grm-veil" }) : null;
    let shown = [], at = 0, typed = "", typedAt = 0;
    const rows = () => [...list.querySelectorAll(".grm-row")];
    function mark(i, focus) {
      const all = rows();
      if (!all.length) { if (find) find.removeAttribute("aria-activedescendant"); return; }
      at = (i + all.length) % all.length;
      all.forEach((b, n) => b.classList.toggle("at", n === at));
      if (find) find.setAttribute("aria-activedescendant", all[at].id);
      if (focus && !find) all[at].focus({ preventScroll: true });
      all[at].scrollIntoView({ block: "nearest" });
    }
    function fill(q) {
      const want = q.trim().toLowerCase();
      const found = items.filter((i) => !want || (!i.head && (i.name + " " + (i.line || "")).toLowerCase().includes(want)));
      shown = found.filter((i) => !i.head);
      list.replaceChildren(...found.map((i, n) => row(i, base + "-" + n, selectable)), ...(shown.length ? [] : [el("p", { class: "grm-none" }, "Nothing by that name.")]));
    }
    const pick = (id) => { close(true); opts.onPick(id); };
    list.addEventListener("click", (e) => { const b = e.target.closest(".grm-row"); if (b) pick(b.getAttribute("data-id")); });
    list.addEventListener("pointermove", (e) => { const b = e.target.closest(".grm-row"); if (b) { const n = rows().indexOf(b); if (n !== at) mark(n, true); } });
    if (find) find.addEventListener("input", () => { fill(find.value); mark(0); });
    fill("");
    const o = open = { box, veil, anchor: opts.anchor, again: opts.again, key: opts.label, undo: [] };
    listen(o.undo, doc, "keydown", (e) => {
      const k = e.key, take = () => { e.preventDefault(); e.stopImmediatePropagation(); };
      if (k === "Escape") { take(); return close(true); }
      if (k === "Tab") { take(); return close(true); }
      if (k === "ArrowDown" || k === "ArrowUp") { take(); return mark(at + (k === "ArrowDown" ? 1 : -1), true); }
      if (k === "Home" || k === "End") { take(); return mark(k === "Home" ? 0 : rows().length - 1, true); }
      if (k === "Enter" || (k === " " && !find)) { take(); const b = rows()[at]; return b && pick(b.getAttribute("data-id")); }
      if (find || k.length !== 1 || e.metaKey || e.ctrlKey || e.altKey) return;
      take();
      typed = (Date.now() - typedAt > 700 ? "" : typed) + k.toLowerCase(); typedAt = Date.now();
      const n = shown.findIndex((i) => i.name.toLowerCase().startsWith(typed));
      if (n >= 0) mark(n, true);
    }, true);
    if (veil) { doc.body.append(veil); o.sheet = true; step(); }
    doc.body.append(box);
    box.classList.toggle("sheet", sheet());
    opts.anchor.setAttribute("aria-expanded", "true");
    place(box, opts.anchor);
    follow(o);
    const first = Math.max(0, shown.findIndex((i) => i.chosen));
    if (find && !sheet()) find.focus({ preventScroll: true });
    mark(first, true);
    if (!find) rows()[at] && rows()[at].focus({ preventScroll: true });
  }

  // Suggestions under a text box. The box keeps the typing; the arrows mark a row, Enter takes it, Esc puts the list away.
  // items(typed) -> [{id, name, line}]; onPick(item).
  function suggest(input, items, onPick) {
    const base = "grm" + ++seq;
    input.setAttribute("role", "combobox"); input.setAttribute("aria-autocomplete", "list"); input.setAttribute("autocomplete", "off");
    let found = [], at = -1, list = null;
    const mine = () => open && open.anchor === input;
    function draw() {
      found = items(input.value);
      if (!found.length || doc.activeElement !== input) { if (mine()) close(false); return; }
      if (!mine()) {
        close(false);
        list = el("div", { class: "grm-list", role: "listbox", id: base, "aria-label": "Suggestions" });
        const box = el("div", { class: "grm under" }, list);
        const o = open = { box, anchor: input, combo: true, undo: [] };
        // A press on a row must not take the typing away first.
        box.addEventListener("pointerdown", (e) => e.preventDefault());
        box.addEventListener("click", (e) => { const b = e.target.closest(".grm-row"); if (b) take(found[Number(b.getAttribute("data-n"))]); });
        doc.body.append(box);
        input.setAttribute("aria-controls", base); input.setAttribute("aria-expanded", "true");
        follow(o);
      }
      at = Math.min(at, found.length - 1);
      list.replaceChildren(...found.map((i, n) => { const b = row(i, base + "-" + n, true); b.setAttribute("data-n", n); b.classList.toggle("at", n === at); return b; }));
      if (at >= 0) input.setAttribute("aria-activedescendant", base + "-" + at); else input.removeAttribute("aria-activedescendant");
      place(open.box, input);
      open.box.classList.remove("sheet");
    }
    function take(item) { close(false); onPick(item); input.focus({ preventScroll: true }); }
    input.addEventListener("input", () => { at = -1; draw(); });
    input.addEventListener("focus", () => { at = -1; draw(); });
    input.addEventListener("blur", () => { if (mine()) close(false); });
    input.addEventListener("keydown", (e) => {
      if (!mine()) return;
      if (e.key === "Escape") { e.preventDefault(); e.stopPropagation(); close(false); }
      else if (e.key === "ArrowDown" || e.key === "ArrowUp") { e.preventDefault(); at = (at + (e.key === "ArrowDown" ? 1 : at < 0 ? 0 : -1) + found.length) % found.length; draw(); }
      else if (e.key === "Enter" && at >= 0) { e.preventDefault(); take(found[at]); }
      else if (e.key === "Tab") close(false);
    });
  }

  // The link, selected, with a Copy button: for a browser that would not write to the clipboard by itself.
  function copy(link, title) {
    const before = doc.activeElement;
    const box = el("input", { class: "grm-link", type: "text", readonly: true, value: link, "aria-label": "Link" });
    const done = el("button", { type: "button", class: "grm-main" }, "Copy"), out = el("button", { type: "button", class: "grm-other" }, "Close");
    const veil = el("div", { class: "grm-ask", role: "dialog", "aria-modal": "true", "aria-label": title || "Copy this link" },
      el("div", {}, el("h2", {}, title || "Copy this link"), box, el("div", { class: "grm-acts" }, done, out)));
    const shut = () => { veil.remove(); doc.removeEventListener("keydown", keys, true); if (before && before.isConnected) before.focus(); };
    const keys = (e) => {
      if (e.key === "Escape") { e.preventDefault(); e.stopImmediatePropagation(); return shut(); }
      if (e.key !== "Tab") return;
      const all = [box, done, out], n = all.indexOf(doc.activeElement);
      e.preventDefault(); all[(n + (e.shiftKey ? 2 : 1)) % 3].focus();
    };
    done.addEventListener("click", async () => {
      box.select();
      let ok = false;
      try { await root.navigator.clipboard.writeText(link); ok = true; } catch (_) { try { ok = doc.execCommand("copy"); } catch (__) {} }
      done.textContent = ok ? "Copied" : "Press \u2318C or Ctrl+C";
    });
    out.addEventListener("click", shut);
    veil.addEventListener("click", (e) => { if (e.target === veil) shut(); });
    doc.addEventListener("keydown", keys, true);
    doc.body.append(veil);
    box.focus(); box.select();
  }

  root.GrMenu = { open: menu, suggest, copy, close: () => close(false), isOpen: () => !!open };
})(window);
