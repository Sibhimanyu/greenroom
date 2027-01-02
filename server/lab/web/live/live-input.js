// Input to a laptop and the messages that carry it (Lab/Agent/PROTOCOL-live.md), with no page and no network. Key names are those of
// Lab/Agent/PROTOCOL.md 6.7. Nothing here is ever logged or stored. Runs in the browser (window.LiveInput) and under node.
"use strict";
(function (root) {
  const I = {};

  // By the key's place (event.code), as the laptop types it on an ANSI keyboard.
  const NAMED = {
    Enter: "Return", NumpadEnter: "Return", Tab: "Tab", Space: "Space", Backspace: "Backspace", Escape: "Escape", Delete: "Delete", Insert: "Insert",
    Home: "Home", End: "End", PageUp: "PageUp", PageDown: "PageDown", ArrowLeft: "ArrowLeft", ArrowRight: "ArrowRight", ArrowUp: "ArrowUp", ArrowDown: "ArrowDown",
    Equal: "=", Minus: "-", BracketLeft: "[", BracketRight: "]", Quote: "'", Semicolon: ";", Backslash: "\\", Comma: ",", Slash: "/", Period: ".", Backquote: "`",
    NumpadAdd: "=", NumpadSubtract: "-", NumpadDivide: "/", NumpadDecimal: ".",
  };
  I.keyName = (code) => {
    const c = String(code || "");
    let m;
    if ((m = /^Key([A-Z])$/.exec(c))) return m[1].toLowerCase();
    if ((m = /^(?:Digit|Numpad)([0-9])$/.exec(c))) return m[1];
    if (/^F([1-9]|1[0-2])$/.test(c)) return c;
    return Object.hasOwn(NAMED, c) ? NAMED[c] : "";
  };
  I.modifiers = (e) => [["shift", e.shiftKey], ["control", e.ctrlKey], ["alt", e.altKey], ["command", e.metaKey]].filter((x) => x[1]).map((x) => x[0]);

  // Where a pointer is on the picture: 0..1 of the video inside its box (object-fit: contain). null: outside, unless `clamp`.
  I.point = (clientX, clientY, box, videoW, videoH, clamp) => {
    if (!(box.width > 0 && box.height > 0)) return null;
    let w = box.width, h = box.height;
    if (videoW > 0 && videoH > 0) {
      const scale = Math.min(box.width / videoW, box.height / videoH);
      w = videoW * scale; h = videoH * scale;
    }
    let x = (clientX - box.left - (box.width - w) / 2) / w, y = (clientY - box.top - (box.height - h) / 2) / h;
    if (clamp) { x = Math.min(1, Math.max(0, x)); y = Math.min(1, Math.max(0, y)); }
    else if (x < 0 || x > 1 || y < 0 || y > 1) return null;
    return { x: Math.round(x * 10000) / 10000, y: Math.round(y * 10000) / 10000 };
  };

  // The wheel in lines, keeping what is left over. mode: the event's deltaMode.
  I.wheel = (left, dx, dy, mode) => {
    const per = mode === 1 ? 1 : mode === 2 ? 0.05 : 40;
    const x = left.x + dx / per, y = left.y + dy / per, cap = (v) => Math.max(-20, Math.min(20, Math.trunc(v)));
    return { dx: cap(x), dy: cap(y), left: { x: x - Math.trunc(x), y: y - Math.trunc(y) } };
  };

  // Stamps each message for one channel of one connection: `n` counts up, `at` is this page's own milliseconds (PROTOCOL-live.md "Late input").
  I.stamper = (clock) => { let n = 0; return (msg) => ({ ...msg, n: ++n, at: Math.round(clock()) }); };

  // What is held down on the laptop, so that all of it can be let go. send(msg, channel).
  I.holder = (send) => {
    const keys = new Map(), buttons = new Map(); // name -> where
    const h = {
      held: () => keys.size + buttons.size > 0,
      key(name, down, modifiers) {
        if (!name) return false;
        if (!down && !keys.has(name)) return false;
        if (down) keys.set(name, modifiers || []); else keys.delete(name);
        send({ type: "control.key", key: name, down, modifiers: modifiers || [] }, "keys");
        return true;
      },
      button(button, down, p, modifiers) {
        if (!down && !buttons.has(button)) return false;
        const at = p || buttons.get(button);
        if (down) buttons.set(button, at); else buttons.delete(button);
        send({ type: "control.click", x: at.x, y: at.y, button, action: down ? "down" : "up", modifiers: modifiers || [] }, "keys");
        return true;
      },
      // While a button is down this is a drag: its moves go on the ordered channel, so that none is lost or arrives after the release.
      move(p) {
        for (const b of buttons.keys()) buttons.set(b, p);
        const msg = { type: "control.move", x: p.x, y: p.y };
        if (buttons.size) send(msg, "keys", "pointer"); else send(msg, "pointer");
      },
      scroll(p, dx, dy) { if (dx || dy) send({ type: "control.scroll", x: p.x, y: p.y, dx, dy }, "keys"); },
      // Repeated while anything is held: the laptop lets go of what is not listed, and of everything when these stop.
      beat() { if (h.held()) send({ type: "control.hold", keys: [...keys.keys()], buttons: [...buttons.keys()] }, "keys"); },
      // Stall, close, blur, or control changed hands: everything goes up.
      releaseAll() {
        const had = h.held();
        for (const name of [...keys.keys()]) h.key(name, false, []);
        for (const b of [...buttons.keys()]) h.button(b, false);
        if (had) send({ type: "control.release_all" }, "keys");
      },
      // The connection is gone: nothing can be sent, and the laptop lets go by itself.
      forget() { keys.clear(); buttons.clear(); },
    };
    return h;
  };

  // Point (CR45, PROTOCOL.md 6.5): a dot on the laptop where this person points, never input. At most 30 moves a second, the newest.
  I.POINT_EVERY = 34;
  I.pointer = (send, o) => {
    const now = (o && o.now) || (() => Date.now()), later = (o && o.later) || ((fn, ms) => setTimeout(fn, ms)), cancel = (o && o.cancel) || ((t) => clearTimeout(t));
    let sent = -Infinity, next = null, timer = null, shown = false;
    const stop = () => { if (timer !== null) cancel(timer); timer = null; next = null; };
    const out = (p) => { sent = now(); shown = true; send({ type: "pointer.move", x: p.x, y: p.y }, "pointer"); };
    return {
      move(p) {
        if (timer !== null) { next = p; return; }
        const wait = I.POINT_EVERY - (now() - sent);
        if (wait <= 0) return out(p);
        next = p;
        timer = later(() => { timer = null; const q = next; next = null; if (q) out(q); }, wait);
      },
      click(p) { stop(); shown = true; send({ type: "pointer.click", x: p.x, y: p.y }, "keys"); },
      hide() { stop(); if (shown) { shown = false; send({ type: "pointer.hide" }, "keys"); } },
    };
  };

  // The ways out of control, so that no key can keep somebody in: Control and Alt together with nothing else, or Escape held 1.5 s.
  I.ESC_HOLD = 1500;
  I.isExitChord = (e) => e.ctrlKey && e.altKey && !e.metaKey && !e.shiftKey && (e.key === "Control" || e.key === "Alt");

  // ---- drawing: the Mac's tools, colours and order (Lab/App/LabDrawRules.swift), as the stroke messages of PROTOCOL.md 6.4
  I.TOOLS = [{ tool: "pen", name: "Pen", key: "p" }, { tool: "highlighter", name: "Highlighter", key: "h" }, { tool: "arrow", name: "Arrow", key: "a" }, { tool: "eraser", name: "Eraser", key: "e" }];
  // Inks on the laptop's screen, the same six as Greenroom's (Shared/Recording/ScreenAnnotation.swift).
  I.COLORS = [{ name: "Red", hex: "#FF4A4F" }, { name: "Yellow", hex: "#FFCC26" }, { name: "Green", hex: "#33D166" }, { name: "Blue", hex: "#4A8FFF" }, { name: "White", hex: "#FFFFFF" }, { name: "Black", hex: "#121724" }];

  // The strokes this page has on one laptop. Undo takes back the last of its own, whatever the tool (an eraser's too).
  I.marks = (send, newId) => {
    let id = "", waiting = [], strokes = [];
    const flush = () => { if (id && waiting.length) send({ type: "mark.points", id, points: waiting.splice(0, 4096) }, "keys"); };
    const end = () => { if (!id) return; flush(); send({ type: "mark.end", id }, "keys"); id = ""; };
    return {
      begin(p, tool, color) { end(); id = newId(); waiting = []; strokes.push({ id, tool, color, points: [p] }); send({ type: "mark.begin", id, tool, color, points: [p] }, "keys"); },
      add(p) { if (!id) return; waiting.push(p); strokes[strokes.length - 1].points.push(p); },
      flush,
      end,
      undo() { end(); const last = strokes.pop(); if (last) send({ type: "mark.erase", id: last.id }, "keys"); },
      clear() { id = ""; waiting = []; strokes = []; send({ type: "mark.clear" }, "keys"); },
      strokes: () => strokes,
      drawing: () => !!id,
    };
  };

  // What those strokes look like on a picture `w` by `h`, as the laptop paints them: an eraser rubs out what came before it (a line loses
  // that stretch, an arrow goes whole). Sizes are the laptop's display points, taken as a screen about 1440 across.
  const WIDTH = { pen: 4, highlighter: 22, arrow: 5 }, REACH = 14;
  const rub = (points, c, radius) => {
    const dense = [points[0]], step = Math.max(1, radius / 3);
    for (const q of points.slice(1)) {
      const from = dense[dense.length - 1], n = Math.floor(Math.hypot(q.x - from.x, q.y - from.y) / step);
      for (let i = 1; i <= n; i++) { const t = i / (n + 1); dense.push({ x: from.x + (q.x - from.x) * t, y: from.y + (q.y - from.y) * t }); }
      dense.push(q);
    }
    const pieces = [];
    let run = [], cut = false;
    for (const q of dense) {
      if (Math.hypot(q.x - c.x, q.y - c.y) <= radius) { cut = true; if (run.length > 1) pieces.push(run); run = []; } else run.push(q);
    }
    if (run.length > 1) pieces.push(run);
    return cut ? pieces : [points];
  };
  const toSegment = (c, a, b) => {
    const dx = b.x - a.x, dy = b.y - a.y, len = dx * dx + dy * dy, t = len ? Math.max(0, Math.min(1, ((c.x - a.x) * dx + (c.y - a.y) * dy) / len)) : 0;
    return Math.hypot(c.x - a.x - t * dx, c.y - a.y - t * dy);
  };
  I.picture = (strokes, w, h) => {
    const k = w / 1440;
    let out = [];
    for (const s of strokes) {
      const points = s.points.map((p) => ({ x: p.x * w, y: p.y * h }));
      if (s.tool !== "eraser") { out.push({ tool: s.tool, color: s.color, width: WIDTH[s.tool] * k, points }); continue; }
      for (const c of points) {
        out = out.flatMap((m) => {
          const radius = REACH * k + m.width / 2;
          if (m.tool === "arrow") return toSegment(c, m.points[0], m.points[m.points.length - 1]) <= radius ? [] : [m];
          return rub(m.points, c, radius).map((piece) => ({ ...m, points: piece }));
        });
      }
    }
    return out;
  };

  root.LiveInput = I;
  if (typeof module !== "undefined") module.exports = I;
})(typeof window !== "undefined" ? window : globalThis);
