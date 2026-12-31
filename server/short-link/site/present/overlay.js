// The cards over the room picture (a generic card, an audience question, the join card with its QR): what shows, where, and how it
// moves. Used by the presenter page (present.js) and by the motion preview (motion.html), so both run the same code.
// The numbers (timings, positions, the QR's assembly curve) are in rules.js; this file only plays them with the Web Animations API.
// Every animation is a transient: the end state is always in the CSS class / inline style, so cancelling any animation lands
// cleanly on the right picture. A generation counter per card drops late callbacks of a step that has been replaced.
"use strict";
(function (root) {
  const Rules = root.GreenroomRules;
  const ROOMS_CLEAR_MS = 160, ROOMS_GONE_MS = 200;   // as on the Mac (RoomOverlay.clearMs, goneMs)
  const API = { timeScale: 1 };   // the preview's "slow motion" multiplies every duration and delay
  const mm = root.matchMedia ? root.matchMedia("(prefers-reduced-motion: reduce)") : null;
  const reduced = () => document.documentElement.classList.contains("sim-reduced") || !!(mm && mm.matches);
  const K = () => API.timeScale || 1;
  // The stage may be in the audience window (audience.js) while this tab is hidden: frames and sizes are that window's.
  const winOf = (node) => (node.ownerDocument && node.ownerDocument.defaultView) || root;
  const E = Rules.EASE_CSS;

  // One animation on a node. ms/delay are in rules.js time and scaled by the preview's slow motion. null when the browser has none.
  function play(node, keyframes, o, group) {
    if (!node || typeof node.animate !== "function") return null;
    const k = K();
    const a = node.animate(keyframes, { duration: Math.max(0, o.ms) * k, delay: Math.max(0, o.delay || 0) * k, easing: o.easing || E.out, fill: "both" });
    if (group) group.push(a);
    return a;
  }
  function done(a, fn) { if (a) a.finished.then(fn, function () {}); else fn(); }
  function cancelAll(group) { group.splice(0).forEach(function (a) { try { a.cancel(); } catch (e) {} }); }
  const opacityOf = (node) => (node.hidden ? 0 : parseFloat(getComputedStyle(node).opacity) || 0);

  function create(el) {
    const Q = { key: null, card: null, gen: 0, card_a: [], content_a: [] };
    const J = { key: null, card: null, gen: 0, card_a: [], content_a: [], stopQr: null };
    const SC = { gen: 0, a: [] };
    const nodes = { question: el.ovQuestion, join: el.ovJoin };
    const bar = el.ovQuestion.querySelector(".qbar"), qtext = el.ovQuestion.querySelector(".qtext");
    const jhead = el.ovJoin.querySelector(".jhead");
    // A Rooms room's look (present.css [data-look="rooms"]): see `room` below.
    let rooms = false, ground = "";
    // Rooms: a question never dims the picture, only the join card alone does.
    function layoutOf(up) { const L = Rules.cardLayout(up); if (rooms && up.question) L.scrim = 0; return L; }
    // Rooms: sizes are shares of the picture area's middle 16 by 9, as the Mac draws them (--w is one hundredth of it). The area
    // is the screen, or what chat beside the slides leaves of it (present.css --area).
    const across = (x) => (rooms ? "calc(var(--area) / 2 + " + (x - 50) + " * var(--w))" : x + "vw");
    const wide = (w) => (rooms ? "calc(" + w + " * var(--w))" : w + "vw");
    function groundOn(on) {
      if (!el.stage) return;
      if (on && rooms) { el.stage.style.setProperty("--ground", ground); el.stage.setAttribute("data-ground", ""); }
      else el.stage.removeAttribute("data-ground");
    }

    // ---------- where the cards sit (rules.js cardLayout)
    function applyLayout(kind, lay) {
      const n = nodes[kind];
      if (!lay) return;
      if (kind === "question") {
        n.style.left = across(lay.x); n.style.width = wide(lay.w); n.style.top = lay.top + "vh"; n.style.bottom = "auto";
      } else {
        n.style.left = across(lay.x); n.style.setProperty("--u", wide(lay.scale));
        if (lay.anchor === "center") { n.style.top = "50%"; n.style.bottom = "auto"; n.style.translate = "0 -50%"; }
        else { n.style.top = "auto"; n.style.bottom = lay.bottom + "vh"; n.style.translate = "none"; }
      }
    }

    // ---------- the picture's dimming
    function scrimTo(target) {
      const n = el.ovScrim, cur = opacityOf(n), gen = ++SC.gen;
      cancelAll(SC.a);
      if (target > 0) n.hidden = false;
      n.style.opacity = String(target);
      if (cur === target) { if (!target) n.hidden = true; return; }
      const a = play(n, [{ opacity: cur }, { opacity: target }], { ms: Rules.scrimPlan(reduced()).ms, easing: E.out }, SC.a);
      if (!target) done(a, function () { if (SC.gen === gen) { n.hidden = true; cancelAll(SC.a); } });
    }

    // ---------- the slide makes room for the question card at the top (rules.js slideRoom): it eases down and scales into the space
    // below the card, and back to full size when the card goes. The nodes are the pictures under the cards (el.slideNodes).
    const SL = { gen: 0, a: [] };
    const poseStr = (p) => "translateY(" + (p.y * 100) + "%) scale(" + p.scale + ")";
    function poseOf(n) {
      const m = /^matrix\(([^)]+)\)$/.exec(getComputedStyle(n).transform || ""), h = n.offsetHeight || 1;
      if (!m) return { scale: 1, y: 0 };
      const v = m[1].split(",").map(parseFloat);
      return { scale: v[0], y: v[5] / h };
    }
    // on: make room for a card `cardH` tall (fraction of the picture); off: back to full size. Reduced motion: no movement at all.
    function roomTo(on, cardH, o) {
      const nodes = el.slideNodes || [], target = on ? Rules.slideRoom(cardH) : { scale: 1, y: 0 }, gen = ++SL.gen;
      const poses = nodes.map(poseOf);
      cancelAll(SL.a);
      nodes.forEach(function (n, i) {
        n.style.transformOrigin = "50% 0";
        n.style.transform = on ? poseStr(target) : "";
        if (reduced() || !o.ms) return;
        play(n, [{ transform: poseStr(poses[i]) }, { transform: poseStr(target) }], o, SL.a);
      });
      if (!on) done(SL.a[0] || null, function () { if (SL.gen === gen) cancelAll(SL.a); });
    }
    const cardFrac = () => el.ovQuestion.offsetHeight / (winOf(el.ovQuestion).innerHeight || 1);

    // ---------- the question: words in spans, so lines can be measured and revealed one by one
    function setWords(text, name, noName) {
      const p = el.qText; p.textContent = "";
      const sr = document.createElement("span"); sr.className = "sr"; sr.textContent = text;   // the full text, for assistive tech
      const box = document.createElement("span"); box.className = "qwords"; box.setAttribute("aria-hidden", "true");
      const words = [];
      String(text).split(/(\s+)/).forEach(function (tok) {
        if (!tok) return;
        if (/^\s+$/.test(tok)) { box.appendChild(document.createTextNode(tok)); return; }
        const w = document.createElement("span"); w.className = "w"; w.textContent = tok; box.appendChild(w); words.push(w);
      });
      p.appendChild(sr); p.appendChild(box);
      el.qName.textContent = noName ? "" : rooms ? (name || "Someone") + " asks" : name;
      return words;
    }
    // The words grouped by the line they wrapped onto (the card must be showing to measure), then rebuilt as one block per line
    // (folded to the most the card shows) so each line can be unveiled behind its own feathered mask.
    function toLines(words) {
      const tops = [], groups = [];
      words.forEach(function (w) {
        const t = w.offsetTop; let i = tops.findIndex(function (x) { return Math.abs(x - t) < 3; });
        if (i < 0) { tops.push(t); i = tops.length - 1; groups[i] = []; }
        groups[i].push(w);
      });
      const f = Rules.REVEAL.feather, size = (2 + f) * 100 + "% 100%", a = 100 / (2 + f), b = 100 * (1 + f) / (2 + f);
      const img = "linear-gradient(90deg, #000 " + a + "%, transparent " + b + "%)";
      const box = el.qText.querySelector(".qwords"), folded = Rules.foldLines(groups.filter(Boolean)), rows = [];
      const texts = folded.map(function (g) { return g.map(function (w) { return w.textContent; }).join(" "); });
      box.textContent = "";
      texts.forEach(function (tx) {
        const r = document.createElement("span"); r.className = "qln"; r.textContent = tx;
        r.style.webkitMaskImage = r.style.maskImage = img; r.style.webkitMaskSize = r.style.maskSize = size;
        box.appendChild(r); rows.push(r);
      });
      return rows;
    }
    function revealText(rows, plan, group) {
      rows.forEach(function (r, i) {
        const L = plan.lines[i]; if (!L) return;
        play(r, [{ maskPosition: "100% 0", webkitMaskPosition: "100% 0", transform: "translateY(" + L.rise + "px)" }, { maskPosition: "0% 0", webkitMaskPosition: "0% 0", transform: "translateY(0)" }], L, group);
      });
      if (plan.name && el.qName.textContent) play(el.qName, [{ opacity: 0 }, { opacity: 1 }], plan.name, group);
    }
    // Set the question's text for the card's present width, whole (no animation).
    function relayoutText() {
      if (!Q.card) return;
      toLines(setWords(String(Q.card.text || ""), String(Q.card.name || ""), Q.card.noName));
    }
    // A room's font arrives after the first card may have been measured in the fallback: the lines are then wrapped again.
    const fonts = typeof document !== "undefined" ? document.fonts : null;
    if (fonts && fonts.addEventListener) fonts.addEventListener("loadingdone", function () {
      if (!el.ovJoin.hidden) fitLine(el.jAddr);   // the address is measured again in the room's font
      if (!rooms || !Q.card || el.ovQuestion.hidden) return;
      cancelAll(Q.content_a); relayoutText();
      roomTo(true, cardFrac(), { ms: Rules.CARD_MOTION.room.inMs, delay: 0, easing: E.soft });
    });
    function wipeBar(plan) {
      if (plan.bar) play(bar, [{ transform: "scaleY(0)", transformOrigin: "50% 0" }, { transform: "scaleY(1)", transformOrigin: "50% 0" }], plan.bar, Q.content_a);
    }

    // The entrance from nothing: a hop up from below and a soft landing (rules.js cardHop), sampled to keyframes. From a card that is
    // still fading out, a plain fade from where it is.
    function hopFrames() {
      const out = [], N = 14;
      for (let i = 0; i <= N; i++) { const h = Rules.cardHop(i / N); out.push({ opacity: h.a, transform: "translateY(" + h.y + "px) scaleY(" + h.sy + ")", transformOrigin: "50% 0" }); }
      return out;
    }
    function questionIn(card, nextLayout, extra) {
      const n = el.ovQuestion, op = opacityOf(n), red = reduced(); ++Q.gen;
      cancelAll(Q.card_a); cancelAll(Q.content_a);
      applyLayout("question", nextLayout.question);
      groundOn(true);
      const words = setWords(String(card.text || ""), String(card.name || ""), card.noName);
      n.hidden = false; n.classList.add("show");
      const rows = toLines(words), plan = Rules.questionPlan("in", rows.length, red, extra);
      roomTo(true, cardFrac(), { ms: Rules.CARD_MOTION.room.inMs, delay: plan.card.delay, easing: E.soft });
      let a;
      if (!red && op < .05) a = play(n, hopFrames(), { ms: plan.card.ms, delay: plan.card.delay, easing: "linear" }, Q.card_a);
      else a = play(n, [{ opacity: op, transform: "translateY(" + -plan.card.rise * (1 - op) + "px)" }, { opacity: 1, transform: "translateY(0)" }], Object.assign({}, plan.card, { easing: E.soft }), Q.card_a);
      done(a, function () { if (a) a.cancel(); });
      wipeBar(plan);
      revealText(rows, plan, Q.content_a);
    }
    function questionOut() {
      const n = el.ovQuestion, op = opacityOf(n), gen = ++Q.gen, plan = Rules.questionPlan("out", 0, reduced());
      cancelAll(Q.card_a); cancelAll(Q.content_a);
      const a = play(n, [{ opacity: op, transform: "translateY(0)" }, { opacity: 0, transform: "translateY(" + -plan.drop + "px)" }], { ms: plan.ms, easing: E.in }, Q.card_a);
      roomTo(false, 0, { ms: Rules.CARD_MOTION.room.outMs, easing: E.in });
      done(a, function () {
        if (Q.gen !== gen) return;
        n.classList.remove("show"); n.hidden = true; cancelAll(Q.card_a);
        groundOn(false);
      });
    }
    // Another question while one is up: the card stays. Old words fade up and out, the card's height follows to the new text,
    // the new lines reveal, and the bar re-wipes.
    function questionSwitch(card) {
      const n = el.ovQuestion, red = reduced(), gen = ++Q.gen;
      const out = Rules.questionPlan("switchOut", 0, red);
      const op = parseFloat(getComputedStyle(qtext).opacity) || 1;
      cancelAll(Q.content_a);
      const a = play(qtext, [{ opacity: op, transform: "translateY(0)" }, { opacity: 0, transform: "translateY(" + -out.text.rise + "px)" }], { ms: out.text.ms, easing: E.in }, Q.content_a);
      if (out.bar) play(bar, [{ transform: "scaleY(1)", transformOrigin: "50% 100%" }, { transform: "scaleY(0)", transformOrigin: "50% 100%" }], { ms: out.bar.ms, easing: E.in }, Q.content_a);
      done(a, function () {
        if (Q.gen !== gen) return;
        const h0 = n.offsetHeight;
        cancelAll(Q.content_a);
        const words = setWords(String(card.text || ""), String(card.name || ""), card.noName);
        const lines = toLines(words), h1 = n.offsetHeight, plan = Rules.questionPlan("switchIn", lines.length, red);
        roomTo(true, cardFrac(), { ms: Rules.CARD_MOTION.room.heightMs, easing: E.inOut });
        if (plan.fade) play(qtext, [{ opacity: 0 }, { opacity: 1 }], { ms: plan.fade.ms }, Q.content_a);
        else {
          if (h0 !== h1) play(n, [{ height: h0 + "px" }, { height: h1 + "px" }], { ms: plan.height.ms, easing: E.inOut }, Q.content_a);
          wipeBar(plan); revealText(lines, plan, Q.content_a);
        }
      });
    }

    // ---------- the join card: the QR comes in as a flip board (rules.js qrFrame), then the code's digits follow
    function readGrid(img) {
      const w = img.naturalWidth, h = img.naturalHeight;
      if (!w || w !== h) return null;
      const c = document.createElement("canvas"); c.width = w; c.height = h;
      const g = c.getContext("2d", { willReadFrequently: true }); g.drawImage(img, 0, 0);
      let d; try { d = g.getImageData(0, 0, w, h).data; } catch (e) { return null; }
      const dark = (x, y) => d[(y * w + x) * 4 + 3] > 128 && d[(y * w + x) * 4] < 128;
      let x0 = w, y0 = h, x1 = -1;
      for (let y = 0; y < h; y++) for (let x = 0; x < w; x++) if (dark(x, y)) { if (x < x0) x0 = x; if (x > x1) x1 = x; if (y < y0) y0 = y; }
      if (x1 < 0) return null;
      let run = 0; while (x0 + run < w && dark(x0 + run, y0)) run++;
      const total = x1 - x0 + 1, n = Rules.qrGridSize(total, run);
      if (!n) return null;
      const m = total / n, dk = new Uint8Array(n * n);
      for (let y = 0; y < n; y++) for (let x = 0; x < n; x++) dk[y * n + x] = dark(Math.floor(x0 + (x + .5) * m), Math.floor(y0 + (y + .5) * m)) ? 1 : 0;
      const i = (y0 * w + x0) * 4;
      return { w, h, n, m, x0, y0, total, matrix: { n, dark: dk }, color: "rgb(" + d[i] + "," + d[i + 1] + "," + d[i + 2] + ")" };
    }
    // One run of the entrance. Every frame is Rules.qrFrame / digitFrame of the elapsed time (the same pure functions the Mac will
    // play); this only paints them on a canvas laid over the real image, snapped to device pixels, and swaps the image back in.
    const PALE = "rgb(227,231,236)", ROOMS_PALE = "rgb(228,233,229)";   // the pale back of a tile (neutral grey, not a brand colour)
    function entrance(gen, plan, startedAt, grouped, seed, digits) {
      const img = el.jQr, card = el.ovJoin, dpr = Math.max(1, winOf(el.ovJoin).devicePixelRatio || 1);
      let cv = null, g = null, grid = null, buf = null, raf = 0, last = -1;
      const finish = function () {
        winOf(card).cancelAnimationFrame(raf); if (cv) cv.remove(); cv = null; img.style.visibility = "";
        digits.forEach(function (d) { d.style.opacity = ""; d.style.transform = ""; d.textContent = d._ch; });
        if (J.stopQr === finish) J.stopQr = null;
      };
      J.stopQr = finish;
      digits.forEach(function (d) { d.style.opacity = "0"; });
      const canDraw = img.getAttribute("src") && typeof img.decode === "function";
      if (canDraw) {
        img.style.visibility = "hidden";
        img.decode().catch(function () {}).then(function () {
          if (J.gen !== gen) return;
          grid = readGrid(img);
          if (!grid) { img.style.visibility = ""; return; }
          const W = Math.round(img.offsetWidth * dpr), H = Math.round(img.offsetHeight * dpr), cw = card.clientWidth, ch = card.clientHeight;
          cv = document.createElement("canvas"); cv.className = "jqrcv"; cv.width = W; cv.height = H;
          cv.style.left = (img.offsetLeft / cw * 100) + "%"; cv.style.top = (img.offsetTop / ch * 100) + "%";
          cv.style.width = (img.offsetWidth / cw * 100) + "%"; cv.style.height = (img.offsetHeight / ch * 100) + "%";
          card.appendChild(cv); g = cv.getContext("2d");
          buf = Rules.qrBuffers(grid.n);
        });
      }
      const frame = function () {
        if (J.gen !== gen) return;
        const t = (performance.now() - startedAt) / K() - plan.qrStart;
        if (t >= Math.max(plan.qr.total, plan.digits.total)) { finish(); return; }
        const tick = Math.floor(t / 4);   // (digits and the canvas repaint only when something can have changed: every few ms is plenty at 60 fps)
        if (t >= 0 && tick !== last) {
          last = tick;
          const chars = Rules.digitFrame(grouped, seed, t, plan.digits);
          digits.forEach(function (d, k) {
            const c = chars[k];
            d.style.opacity = c.a >= 1 ? "" : String(c.a);
            d.style.transform = c.sy !== 1 ? "scaleY(" + c.sy.toFixed(3) + ")" : "";
            if (d.textContent !== c.ch) d.textContent = c.ch;
          });
          if (g && grid) paint(t);
        }
        raf = winOf(card).requestAnimationFrame(frame);
      };
      const paint = function (t) {
        const f = Rules.qrFrame(grid.matrix, seed, t, plan.qr, buf), n = grid.n, k = cv.width / grid.w, m = grid.m;
        const ex = function (c) { return Math.round((grid.x0 + c * m) * k); }, ey = function (c) { return Math.round((grid.y0 + c * m) * k); };
        g.globalAlpha = 1; g.fillStyle = "#fff"; g.fillRect(0, 0, cv.width, cv.height);
        for (let y = 0; y < n; y++) for (let x = 0; x < n; x++) {
          const i = y * n + x, a = f.a[i];
          if (a <= .002) continue;
          g.globalAlpha = a; g.fillStyle = f.face[i] ? (f.on[i] ? grid.color : "#fff") : rooms ? ROOMS_PALE : PALE;
          const sx = f.sx[i], sy = f.sy[i];
          let l, tp, w, h;
          if (sx === 1 && sy === 1) { l = ex(x); tp = ey(y); w = ex(x + 1) - l; h = ey(y + 1) - tp; }
          else { w = sx * m * k; h = sy * m * k; l = (grid.x0 + (x + .5) * m) * k - w / 2; tp = (grid.y0 + (y + .5) * m) * k - h / 2; }
          g.fillRect(l, tp, w, h);
          if (f.shade[i] > .01) { g.globalAlpha = f.shade[i] * a; g.fillStyle = "#000"; g.fillRect(l, tp, w, h); }
        }
        g.globalAlpha = 1;
      };
      frame();
    }
    // A long address is set smaller, never cut at the card's edge. The card must be laid out (shown) to be measured.
    // Measured again after each step: small letters are spaced wider, so one step can fall short.
    function fitLine(node) {
      let fit = 1;
      node.style.removeProperty("--fit");
      for (let i = 0; i < 5; i++) {
        const needs = node.scrollWidth, room = node.clientWidth;
        if (!(room > 0 && needs > room)) return;
        fit *= room / needs * 0.99;
        node.style.setProperty("--fit", String(fit));
      }
    }
    root.addEventListener("resize", function () { if (!el.ovJoin.hidden) fitLine(el.jAddr); });
    function setJoinContent(card) {
      el.jAddr.textContent = String(card.address || "");
      const grouped = rooms ? String(card.code || "") : Rules.groupCode(card.code || "");   // a room's Mac draws it unbroken
      const p = el.jCode; p.textContent = "";
      const sr = document.createElement("span"); sr.className = "sr"; sr.textContent = grouped;
      const box = document.createElement("span"); box.setAttribute("aria-hidden", "true");
      const digits = [];
      grouped.split("").forEach(function (ch) {
        if (ch === " ") { box.appendChild(document.createTextNode(" ")); return; }
        const d = document.createElement("span"); d.className = "d"; d.textContent = ch; d._ch = ch; box.appendChild(d); digits.push(d);
      });
      p.appendChild(sr); p.appendChild(box);
      const qr = String(card.qr || "");
      if (qr.indexOf("data:image/png;base64,") === 0) el.jQr.src = qr; else el.jQr.removeAttribute("src");
      return { grouped, digits };
    }
    function joinIn(card, nextLayout, quick) {
      const n = el.ovJoin, op = opacityOf(n), red = reduced(), gen = ++J.gen, plan = Rules.joinPlan(red, quick), t0 = performance.now();
      if (J.stopQr) J.stopQr();
      cancelAll(J.card_a); cancelAll(J.content_a);
      applyLayout("join", nextLayout.join);
      const c = setJoinContent(card);
      n.hidden = false; n.classList.add("show");
      fitLine(el.jAddr);
      const a = play(n, [{ opacity: op, transform: "translateY(" + plan.card.rise * (1 - op) + "px)" }, { opacity: 1, transform: "translateY(0)" }], plan.card, J.card_a);
      done(a, function () { if (a) a.cancel(); });
      if (red || !plan.qr) return;
      entrance(gen, plan, t0, c.grouped, Rules.seedOf(card.code || c.grouped), c.digits);
      play(el.jAddr, [{ opacity: 0 }, { opacity: 1 }], { ms: plan.addr.ms, delay: plan.qrStart + plan.addr.start }, J.content_a);
    }
    function joinOut() {
      const n = el.ovJoin, op = opacityOf(n), gen = ++J.gen, plan = Rules.joinPlan(reduced(), false).out;
      if (J.stopQr) J.stopQr();
      cancelAll(J.card_a); cancelAll(J.content_a);
      const a = play(n, [{ opacity: op, transform: "translateY(0)" }, { opacity: 0, transform: "translateY(" + plan.drop + "px)" }], { ms: plan.ms, easing: E.in }, J.card_a);
      done(a, function () { if (J.gen !== gen) return; n.classList.remove("show"); n.hidden = true; cancelAll(J.card_a); });
    }

    // ---------- a card that stays up while the layout changes
    function ghostOf(n) {
      const g = n.cloneNode(true);
      g.removeAttribute("id"); g.querySelectorAll("[id]").forEach(function (x) { x.removeAttribute("id"); });
      g.setAttribute("aria-hidden", "true"); g.hidden = false; n.parentNode.insertBefore(g, n);
      return g;
    }
    // Take the "before" picture of a card that is about to move: where it is now, and (for the question) a copy of its text.
    function glideBefore(kind) {
      const n = nodes[kind], S = kind === "question" ? Q : J, red = reduced();
      const first = n.getBoundingClientRect();
      const first_h = n.offsetHeight;
      let ghost = null, textGhost = null;
      if (red) ghost = ghostOf(n);
      else if (kind === "question") {
        textGhost = qtext.cloneNode(true); textGhost.setAttribute("aria-hidden", "true");
        textGhost.querySelectorAll("[id]").forEach(function (x) { x.removeAttribute("id"); });
        textGhost.style.cssText = "position:absolute;margin:0;left:" + qtext.offsetLeft + "px;top:" + qtext.offsetTop + "px;width:" + qtext.offsetWidth + "px";
        n.appendChild(textGhost);
      }
      cancelAll(S.card_a);
      if (kind === "join" && J.stopQr) { /* the QR keeps assembling inside the card; it scales with it */ }
      return { kind, n, S, first, first_h, ghost, textGhost };
    }
    function glideAfter(G, delay) {
      const plan = Rules.glidePlan(reduced()), n = G.n;
      if (G.kind === "question") { cancelAll(Q.content_a); relayoutText(); }   // the lines wrap for the new width
      const last = n.getBoundingClientRect();
      if (plan.crossfade) {
        play(n, [{ opacity: 0 }, { opacity: 1 }], { ms: plan.ms }, G.S.card_a);
        const a = play(G.ghost, [{ opacity: 1 }, { opacity: 0 }], { ms: plan.ms }, null);
        done(a, function () { G.ghost.remove(); });
        return;
      }
      if (G.kind === "join") {
        const s = G.first.width / last.width, dx = G.first.left - last.left, dy = G.first.top - last.top;
        const a = play(n, [{ transformOrigin: "0 0", transform: "translate(" + dx + "px," + dy + "px) scale(" + s + ")" }, { transformOrigin: "0 0", transform: "none" }],
          { ms: plan.ms, delay: delay, easing: E.inOut }, G.S.card_a);
        done(a, function () { if (a) a.cancel(); });
        return;
      }
      const box = play(n, [{ left: G.first.left + "px", width: G.first.width + "px", height: G.first_h + "px" }, { left: last.left + "px", width: last.width + "px", height: n.offsetHeight + "px" }],
        { ms: plan.ms, easing: E.inOut }, G.S.card_a);
      done(box, function () { if (box) box.cancel(); });
      play(qtext, [{ opacity: 0 }, { opacity: 1 }], { ms: plan.textFadeIn, delay: plan.textFadeInDelay }, G.S.card_a);
      const a = play(G.textGhost, [{ opacity: 1 }, { opacity: 0 }], { ms: plan.textFadeOut }, null);
      done(a, function () { G.textGhost.remove(); });
    }

    // ---------- the entry point
    const up = () => ({ question: Q.key !== null, join: J.key !== null });
    function setCard(kind, card) {
      const S = kind === "question" ? Q : J, key = Rules.cardKey(kind, card), tr = Rules.cardTransition(S.key, key);
      if (tr === "none") return;
      const before = up(), after = Object.assign({}, before); after[kind] = key !== null;
      const prevL = layoutOf(before), nextL = layoutOf(after);
      const other = kind === "question" ? "join" : "question";
      const glide = before[other] && Rules.layoutMoved(prevL[other], nextL[other]) ? glideBefore(other) : null;
      S.key = key; S.card = card;
      if (glide) applyLayout(other, nextL[other]);
      scrimTo(nextL.scrim);
      if (kind === "question") {
        if (tr === "in") questionIn(card, nextL, after.join ? (rooms ? ROOMS_CLEAR_MS : Rules.CARD_MOTION.glide.questionDelay) : 0);
        else if (tr === "switch") questionSwitch(card);
        else questionOut();
      } else {
        if (tr === "in") joinIn(card, nextL, before.question);
        else if (tr === "switch") {   // a new code while one is up: swap it in place, no ceremony
          if (J.stopQr) J.stopQr();
          setJoinContent(card);
          fitLine(el.jAddr);
        } else joinOut();
      }
      // Rooms: the join card comes back only after the question has left.
      if (glide) glideAfter(glide, rooms && kind === "question" && tr === "out" ? ROOMS_GONE_MS : 0);
    }

    // The generic card: a title and a body, a plain fade (CSS).
    function setShown(node, on) {
      clearTimeout(node._hideTimer);
      if (on) { node.hidden = false; void node.offsetWidth; node.classList.add("show"); }
      else {
        node.classList.remove("show");
        node._hideTimer = setTimeout(function () { node.hidden = true; }, reduced() ? 0 : 280);
      }
    }
    function set(kind, card) {
      if (kind === "question" || kind === "join") return setCard(kind, card);
      if (card) { el.ovTitle.textContent = String(card.title || ""); el.ovTitle.hidden = !card.title; el.ovBody.textContent = String(card.body || ""); }
      setShown(el.ovCard, !!card);
    }
    // A room's cards (rules.js roomCards): both as they should now be. A question going goes first; otherwise the join card,
    // so the question can wait for it to make way.
    function room(cards) {
      rooms = true; ground = cards.ground;
      if (fonts && fonts.load) fonts.load('600 16px "Mona Sans"').catch(function () {});   // asked for before the first question
      if (el.stage) el.stage.setAttribute("data-look", "rooms");
      if (!cards.question) { set("question", null); set("join", cards.join); }
      else { set("join", cards.join); set("question", cards.question); if (Q.key !== null) groundOn(true); }
    }
    function everyday() {
      rooms = false;
      if (el.stage) { el.stage.removeAttribute("data-look"); el.stage.removeAttribute("data-ground"); }
    }
    return { set, room, everyday, clear: function () { set("card", null); set("question", null); set("join", null); }, up };
  }

  API.create = create;
  root.GreenroomOverlay = API;
})(window);
