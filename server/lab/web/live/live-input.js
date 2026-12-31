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
      move(p) {
        for (const b of buttons.keys()) buttons.set(b, p);
        send({ type: "control.move", x: p.x, y: p.y }, "pointer");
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

  // The ways out of control, so that no key can keep somebody in: Control and Alt together with nothing else, or Escape held 1.5 s.
  I.ESC_HOLD = 1500;
  I.isExitChord = (e) => e.ctrlKey && e.altKey && !e.metaKey && !e.shiftKey && (e.key === "Control" || e.key === "Alt");

  // The pen: stroke messages of PROTOCOL.md 6.4.
  I.marks = (send, color, newId) => {
    let id = "", waiting = [];
    const flush = () => { if (id && waiting.length) send({ type: "mark.points", id, points: waiting.splice(0, 4096) }, "keys"); };
    return {
      begin(p) { id = newId(); waiting = []; send({ type: "mark.begin", id, tool: "pen", color, points: [p] }, "keys"); },
      add(p) { if (id) waiting.push(p); },
      flush,
      end() { if (!id) return; flush(); send({ type: "mark.end", id }, "keys"); id = ""; },
      clear() { id = ""; waiting = []; send({ type: "mark.clear" }, "keys"); },
      drawing: () => !!id,
    };
  };

  root.LiveInput = I;
  if (typeof module !== "undefined") module.exports = I;
})(typeof window !== "undefined" ? window : globalThis);
