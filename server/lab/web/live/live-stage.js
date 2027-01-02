// The picture of the open laptop as something to act on: its mouse and keyboard while you control it, drawing, pointing, and full screen.
// live.js draws the page and reads `drawing`, `tool`, `ink`, `pointing`, `fullWhy` and `keysHeld` here. Nothing is logged or stored.
"use strict";
(function () {
  const R = window.LiveRules, I = window.LiveInput;
  const SVG = "http://www.w3.org/2000/svg";

  // o: {view, open() -> the laptop on screen, lap(), link(), holder(), pen(), pointer(), you(), narrow(), mine(l), may(what), render(), press(...)}
  window.LiveStage = (o) => {
    const { view, narrow, mine, may } = o;
    // The draw bar: the chosen tool ("" while paused, and the pointer is the laptop's again) and ink.
    let drawing = false, tool = "arrow", ink = I.COLORS[0].hex;
    // CR45: Point shows where I point; full screen is the whole page with only the picture on it.
    let pointing = false, fullWhy = "", keysHeld = false;
    // ---- control: keys and the pointer go to the laptop only while it is mine and the picture has the focus
    const input = { last: 0, sent: 0, wheel: { x: 0, y: 0 }, moveTo: null, frame: 0, down: false, esc: 0 };
    const canSend = () => !narrow() && mine(o.lap()) && document.activeElement === view.pic && o.link() && o.link().state === "on";
    const canDraw = () => !narrow() && !!o.lap() && o.lap().finishing !== "freed" && may("operate") && o.link() && o.link().state === "on" && o.link().caps.includes("draw");
    const inking = () => drawing && !!tool && canDraw();
    const canPoint = () => !!o.lap() && o.lap().connected && o.lap().finishing !== "freed" && may("operate") && !!o.link() && o.link().state === "on" && o.link().caps.includes("point");
    const pointingNow = () => pointing && canPoint();
    function setPointing(on) {
      if (on && drawing) stopDrawing();
      pointing = on;
      if (!on && o.pointer()) o.pointer().hide();
      o.render();
    }
    function setDrawing(on) {
      letGo();
      if (!on) return stopDrawing();
      if (pointing) setPointing(false);
      drawing = true; tool = "arrow"; o.render();
    }
    // ---- full screen: the whole page goes full, so that dialogs, notices and toasts are still seen, and CSS leaves only the picture
    const canFull = () => !narrow() && !!document.documentElement.requestFullscreen;
    const isFull = () => !!fullWhy && !!document.fullscreenElement;
    // Called inside the press itself: browsers give full screen to nothing else.
    function enterFull(why) {
      if (!canFull()) return;
      fullWhy = why;
      if (document.fullscreenElement) return o.render();
      document.documentElement.requestFullscreen({ navigationUI: "hide" }).then(() => {
        // Chrome and Edge let a page hold the keys, so that Escape and the system's shortcuts reach the laptop.
        if (fullWhy === "control" && navigator.keyboard && navigator.keyboard.lock) navigator.keyboard.lock().then(() => { keysHeld = true; o.render(); }, () => {});
      }, () => { fullWhy = ""; o.render(); });
    }
    function exitFull() {
      fullWhy = "";
      if (document.fullscreenElement) document.exitFullscreen().catch(() => {});
    }
    function fullChanged() {
      if (!document.fullscreenElement) {
        fullWhy = ""; keysHeld = false;
        if (navigator.keyboard && navigator.keyboard.unlock) navigator.keyboard.unlock();
      }
      o.render();
    }
    // The Control half of the switch: take it (full screen at once), ask for it, or go full again when it is mine already.
    function takeControl() {
      const l = o.lap();
      if (!l) return;
      if (mine(l)) { enterFull("control"); view.pic.focus(); return; }
      const bar = R.controlBar(l, o.you()), laptop = l.laptop, what = bar.takeDo;
      if (!what || bar.disabled) return;
      letGo();
      if (pointing) setPointing(false);
      if (what === "take") enterFull("control");
      o.press(null, "/control", { laptop, do: what }).then((ok) => { if (what !== "take") return; if (ok) view.wantFocus = laptop; else exitFull(); });
    }
    const at = (e, clamp) => I.point(e.clientX, e.clientY, view.screen.getBoundingClientRect(), view.screen.videoWidth, view.screen.videoHeight, clamp);
    function letGo() {
      clearTimeout(input.esc); input.esc = 0; input.down = false; input.moveTo = null;
      const h = o.holder();
      if (h) h.releaseAll();
      if (o.pen()) o.pen().end();
    }
    function release() { letGo(); exitFull(); if (mine(o.lap())) o.press(null, "/control", { laptop: o.open(), do: "release" }); if (view.pic) view.pic.blur(); }
    const used = () => { input.last = Date.now(); };

    // What this page has drawn on the open laptop, over its picture.
    function drawInk() {
      const pen = o.pen(), w = view.screen.videoWidth || 16, h = view.screen.videoHeight || 10;
      const shape = (name, attrs) => { const n = document.createElementNS(SVG, name); for (const [k, v] of Object.entries(attrs)) n.setAttribute(k, v); return n; };
      const line = (points) => points.map((p) => p.x + "," + p.y).join(" ");
      view.ink.setAttribute("viewBox", "0 0 " + w + " " + h);
      view.ink.replaceChildren(...(pen ? I.picture(pen.strokes(), w, h) : []).flatMap((m) => {
        const stroke = { fill: "none", stroke: m.color, "stroke-width": m.width, "stroke-linecap": m.tool === "highlighter" ? "square" : "round", "stroke-linejoin": "round" };
        if (m.tool === "highlighter") stroke.opacity = 0.35;
        if (m.tool !== "arrow") return [shape("polyline", Object.assign(stroke, { points: line(m.points.length > 1 ? m.points : [m.points[0], m.points[0]]) }))];
        const from = m.points[0], to = m.points[m.points.length - 1], length = Math.hypot(to.x - from.x, to.y - from.y);
        if (length < 1) return [];
        const angle = Math.atan2(to.y - from.y, to.x - from.x), head = Math.min(m.width * 22 / 5, length), side = (turn) => ({ x: to.x - head * Math.cos(angle + turn), y: to.y - head * Math.sin(angle + turn) });
        const base = { x: to.x - head * 0.8 * Math.cos(angle), y: to.y - head * 0.8 * Math.sin(angle) };
        return [shape("polyline", Object.assign(stroke, { points: line([from, base]) })), shape("polygon", { fill: m.color, points: line([to, side(-Math.PI / 7), side(Math.PI / 7)]) })];
      }));
    }
    function pickTool(next) { if (o.pen()) o.pen().end(); input.down = false; tool = next; o.render(); }
    function undo() { input.down = false; if (o.pen() && o.pen().strokes().length && o.link().caps.includes("undo")) o.pen().undo(); o.render(); }
    function clearMarks() { input.down = false; if (o.pen() && canDraw()) o.pen().clear(); o.render(); }
    function stopDrawing() { clearMarks(); drawing = false; o.render(); }
    function listen(pic) {
      pic.addEventListener("pointerdown", (e) => {
        if (pointingNow()) {
          const p = at(e);
          e.preventDefault();
          if (p && e.button === 0) { used(); o.pointer().click(p); }
          return;
        }
        if (inking()) {
          const p = at(e);
          if (!p || e.button !== 0) return;
          e.preventDefault(); pic.setPointerCapture(e.pointerId); used();
          o.pen().begin(p, tool, ink); input.down = true; o.render(); drawInk();
          return;
        }
        if (narrow() || !mine(o.lap())) return;
        e.preventDefault();
        pic.focus();
        const p = at(e), h = o.holder();
        if (!p || !h || !canSend()) return;
        pic.setPointerCapture(e.pointerId); used();
        h.button(["left", "middle", "right"][e.button] || "left", true, p, I.modifiers(e));
      });
      pic.addEventListener("pointerleave", () => { if (pointing && o.pointer()) o.pointer().hide(); });
      pic.addEventListener("pointermove", (e) => {
        if (pointingNow()) { const q = at(e); if (q) o.pointer().move(q); else o.pointer().hide(); return; }
        const p = at(e, input.down || (o.holder() && o.holder().held()));
        if (!p) return;
        if (input.down) { o.pen().add(p); drawInk(); } else if (canSend() && !inking()) input.moveTo = p; else return;
        used();
        if (!input.frame) input.frame = requestAnimationFrame(() => {
          input.frame = 0;
          if (input.down && o.pen()) o.pen().flush();
          if (input.moveTo && canSend()) o.holder().move(input.moveTo);
          input.moveTo = null;
        });
      });
      const up = (e) => {
        if (input.down) { input.down = false; if (o.pen()) o.pen().end(); return; }
        const h = o.holder();
        if (!h) return;
        // Where the drag ends goes first, on the same channel as the release.
        const end = at(e, true);
        input.moveTo = null;
        if (end && h.held() && canSend()) h.move(end);
        if (h.button(["left", "middle", "right"][e.button] || "left", false, end, I.modifiers(e))) used();
      };
      pic.addEventListener("pointerup", up);
      pic.addEventListener("pointercancel", letGo);
      pic.addEventListener("lostpointercapture", () => { if (o.holder() && o.holder().held() && !input.down) letGo(); });
      pic.addEventListener("contextmenu", (e) => { if (mine(o.lap())) e.preventDefault(); });
      pic.addEventListener("wheel", (e) => {
        if (!canSend() || inking()) return;
        e.preventDefault();
        const w = I.wheel(input.wheel, e.deltaX, e.deltaY, e.deltaMode), p = at(e);
        input.wheel = w.left;
        if (p) { used(); o.holder().scroll(p, w.dx, w.dy); }
      }, { passive: false });
      pic.addEventListener("keydown", (e) => {
        if (!canSend()) return;
        e.preventDefault(); e.stopPropagation();
        if (I.isExitChord(e)) return release();
        if (e.key === "Escape" && !e.repeat) input.esc = setTimeout(release, I.ESC_HOLD);
        used();
        o.holder().key(I.keyName(e.code), true, I.modifiers(e));
      });
      pic.addEventListener("keyup", (e) => {
        if (e.key === "Escape") { clearTimeout(input.esc); input.esc = 0; }
        const h = o.holder();
        if (!h) return;
        e.preventDefault();
        h.key(I.keyName(e.code), false, I.modifiers(e));
        // A Mac browser says nothing about the keys let go while Command was down.
        if (e.key === "Meta") h.releaseAll();
      });
      pic.addEventListener("blur", letGo);
    }

    return {
      input, letGo, release, listen, canPoint, pointingNow, pointerNow: () => o.pointer(), setPointing, setDrawing, stopDrawing, canDraw,
      penNow: () => o.pen(), pickTool, undo, clearMarks, drawInk, canFull, isFull, enterFull, exitFull, fullChanged, takeControl,
      get drawing() { return drawing; }, set drawing(v) { drawing = v; },
      get tool() { return tool; },
      get ink() { return ink; }, set ink(v) { ink = v; },
      get pointing() { return pointing; }, set pointing(v) { pointing = v; },
      get fullWhy() { return fullWhy; },
      get keysHeld() { return keysHeld; },
    };
  };
})();
