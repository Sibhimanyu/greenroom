// What the Your rooms pages draw alike: a layout's small picture, and the one way to ask.
"use strict";
(function (root) {
  const SVG = "http://www.w3.org/2000/svg";
  const TINTS = ["#2F6118", "#EBC183", "#B7C9AC", "#D8A58B", "#7E9C86"];
  const node = (tag, attrs) => { const e = document.createElementNS(SVG, tag); for (const [k, v] of Object.entries(attrs)) e.setAttribute(k, v); return e; };

  const MARKS = {
    eye: "M52 45s11-15 28-15 28 15 28 15-11 15-28 15-28-15-28-15zm28-6a6 6 0 1 0 .1 0z",
    record: "M80 27a18 18 0 1 0 .1 0zm0 10a8 8 0 1 0 .1 0z",
    person: "M80 22a12 12 0 1 0 .1 0zM55 68c2-16 12-24 25-24s23 8 25 24",
    chat: "M54 26h52v30H78l-14 12V56H54zM66 36h28M66 46h18",
    question: "M68 34c2-16 26-14 24 0-1 8-12 9-12 20M80 66v1",
    picture: "M52 24h56v42H52zM52 60l18-18 14 14 8-8 16 16M94 34v1",
    plus: "M80 28v34M63 45h34",
  };
  // parts: {x, y, w, h} as shares of a 16:9 picture; `kind` "screen" or "auto"; `round` for a circle. No parts: your own view.
  // `mark`: one icon on a pale ground, instead of the parts.
  const layout = (parts, own, mark) => {
    const s = node("svg", { viewBox: "0 0 160 90", class: "drawing", "aria-hidden": "true", focusable: "false" });
    s.append(node("rect", { x: 0, y: 0, width: 160, height: 90, fill: "#FFFFFF" }));
    let person = 0;
    if (mark) {
      s.append(node("rect", { x: 0, y: 0, width: 160, height: 90, fill: "#E3EBDD" }));
      s.append(node("path", { d: MARKS[mark], fill: "none", stroke: "#00401C", "stroke-width": 4.5, "stroke-linecap": "round", "stroke-linejoin": "round" }));
    }
    for (const p of mark ? [] : parts || []) {
      if (p.kind === "auto" || p.auto) {
        s.append(node("rect", { x: 0, y: 0, width: 160, height: 90, fill: "#F6E3C4" }));
        s.append(node("path", { d: "M80 24l6 15 15 6-15 6-6 15-6-15-15-6 15-6z", fill: "#00401C" }));
        continue;
      }
      const x = p.x * 160, y = p.y * 90, w = p.w * 160, h = p.h * 90;
      if (p.kind === "screen" || p.screen) {
        s.append(node("rect", { x, y, width: w, height: h, rx: 6, fill: "#0E2416" }));
        for (let i = 0; i < 3; i++) s.append(node("rect", { x: x + w * 0.14, y: y + h * (0.24 + i * 0.2), width: w * (i === 2 ? 0.44 : 0.72), height: Math.max(3, h * 0.07), rx: 2, fill: "#FFFFFF" }));
        continue;
      }
      const tint = TINTS[person++ % TINTS.length];
      s.append(node("rect", { x, y, width: w, height: h, rx: p.round ? Math.min(w, h) / 2 : 5, fill: tint }));
    }
    if (!mark && (!parts || !parts.length)) s.append(node("path", { d: "M20 45s22-24 60-24 60 24 60 24-22 24-60 24S20 45 20 45zm60-11a11 11 0 1 0 .1 0z", fill: "none", stroke: "#5A6A5E", "stroke-width": 4, "stroke-linejoin": "round" }));
    if (own) {
      s.append(node("circle", { cx: 143, cy: 17, r: 14, fill: "#FFFFFF", stroke: "#E8E1D5" }));
      s.append(node("path", { d: "M137 23l1.500-6 8-8 4.500 4.500-8 8z", fill: "#00401C" }));
    }
    return s;
  };

  // A layout or a display as the Mac draws it, from its tiles ({x, y, w, h} as shares of 16:9, `k` what is there, `r` round):
  // a small true picture of the result, never a symbol. No tiles: an empty screen.
  const TINTS_OF = { you: "#EBC183", screen: "#FFFFFF", chat: "#FFFFFF", questions: "#FFFFFF", picture: "#D2DCB2" };
  const PEOPLE = ["#EBC183", "#E8A88A", "#D2DCB2", "#DCCBA8"];
  const tiles = (list) => {
    const s = node("svg", { viewBox: "0 0 160 90", class: "drawing", "aria-hidden": "true", focusable: "false" });
    const box = (x, y, width, height, rx, fill) => s.append(node("rect", { x: +x.toFixed(2), y: +y.toFixed(2), width: +width.toFixed(2), height: +height.toFixed(2), rx: +rx.toFixed(2), fill }));
    box(0, 0, 160, 90, 0, "#1C2A20");
    let person = 0;
    for (const t of list || []) {
      let x = t.x * 160, y = t.y * 90, w = t.w * 160, h = t.h * 90;
      const round = t.r === "round";
      if (round) { const d = Math.min(w, h); x += (w - d) / 2; y += (h - d) / 2; w = h = d; }
      box(x, y, w, h, round ? w / 2 : Math.min(5, w / 4, h / 4), TINTS_OF[t.k] || PEOPLE[person++ % PEOPLE.length]);
      if (t.k === "chat" || t.k === "questions") for (let i = 0; i < 4; i++) { const at = y + h * 0.14 + i * h * 0.21; box(x + w * 0.14, at, w * (i % 2 ? 0.5 : 0.72), Math.min(5, h * 0.08), 2, "#B7C9AC"); }
    }
    return s;
  };

  // One question at a time: `prompt` from RoomsCards.PROMPTS. Escape, and a press outside, is the way out.
  const ask = (el, prompt, act) => {
    const before = document.activeElement;
    const close = (yes) => { box.remove(); document.removeEventListener("keydown", keys); if (yes) act(); else if (before && before.focus) before.focus(); };
    const buttons = prompt.presses.map((x) => el("button", { type: "button", class: x.kind === "destructive" ? "danger" : x.kind === "main" ? "primary" : "quiet", onclick: () => close(x.kind !== "wayOut") }, x.words));
    const box = el("div", { class: "dialog", role: "dialog", "aria-modal": "true", "aria-label": prompt.title },
      el("div", { class: "card" }, el("h2", {}, prompt.title), el("p", {}, prompt.text), el("div", { class: "acts" }, buttons)));
    const keys = (e) => {
      if (e.key === "Escape") return close(false);
      if (e.key !== "Tab") return;
      const at = buttons.indexOf(document.activeElement);
      e.preventDefault();
      buttons[(at + (e.shiftKey ? buttons.length - 1 : 1)) % buttons.length].focus();
    };
    box.addEventListener("click", (e) => { if (e.target === box) close(false); });
    document.addEventListener("keydown", keys);
    document.body.append(box);
    buttons[prompt.presses.findIndex((x) => x.kind === "wayOut")].focus();
  };

  // The keys while a question is up: Tab stays on its presses, and when it goes they are back on what was pressed.
  const trap = (box, e) => {
    const list = e.key === "Tab" ? [...box.querySelectorAll("button:not(:disabled)")] : [];
    if (!list.length) return;
    e.preventDefault();
    list[(Math.max(0, list.indexOf(document.activeElement)) + (e.shiftKey ? list.length - 1 : 1)) % list.length].focus();
  };
  const giveBack = (app, key) => {
    const at = document.activeElement;
    if (at && at !== document.body && !at.closest(".dialog")) return;
    const to = [...app.querySelectorAll('[data-key="' + key + '"]')].find((x) => x.offsetParent && !x.disabled);
    if (to) to.focus();
  };
  // Tab onto something half out of its row or list brings all of it in (Chrome only moves for what is wholly out).
  if (root.document && root.document.addEventListener) root.document.addEventListener("focusin", (e) => {
    const x = e.target;
    if (x.closest && x.closest(".chips, .pbody") && x.matches(":focus-visible")) x.scrollIntoView({ block: "nearest", inline: "nearest" });
  });

  // "‹ Your rooms", at the head of a page.
  const back = (el) => {
    const icon = node("svg", { viewBox: "0 0 24 24", "aria-hidden": "true" });
    icon.append(node("path", { d: "M15 5l-7 7 7 7" }));
    return el("a", { class: "backlink", href: "/rooms/" }, icon, "Your rooms");
  };

  root.RoomsDraw = { layout, tiles, ask, back, trap, giveBack };
})(window);
