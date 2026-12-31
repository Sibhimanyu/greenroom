// The video player of /rooms/recording/ and /watch/: the picture in a box of exactly its own shape, a sand pill under it;
// in full screen the pill lies over the picture and goes away while it plays. A page limits the height with
// --grp-max-h (the width follows) and learns the shape from opts.shape(width / height). How a page uses it:
// plans/rooms/briefs/day-28-watch-web-player.md. No dependency and no style attribute in markup (the rooms pages' CSP).
// Its menu and cards live inside it, so they show in full screen. The top half is data only and runs under node.
"use strict";
(function (root) {
  const P = {};
  P.SPEEDS = [0.5, 1, 1.25, 1.5, 2];
  P.clock = (sec) => {
    const n = Math.max(0, Math.floor(Number(sec) || 0)), h = Math.floor(n / 3600), m = Math.floor(n / 60) % 60, s = String(n % 60).padStart(2, "0");
    return h ? h + ":" + String(m).padStart(2, "0") + ":" + s : m + ":" + s;
  };
  const KIND = { chat: "Chat", question: "Question", feedback: "Feedback", mark: "Marked moment" };
  P.who = (m) => KIND[m.kind] + (m.by ? " from " + m.by : "");
  // Marks closer than `gap` seconds become one, at the first one's time. Only what is inside the video.
  P.join = (marks, total, gap) => {
    const out = [];
    for (const m of (marks || []).filter((x) => KIND[x.kind] && x.at >= 0 && x.at <= total).sort((a, b) => a.at - b.at)) {
      const last = out[out.length - 1];
      if (last && m.at - last.at < gap) last.items.push(m); else out.push({ at: m.at, items: [m] });
    }
    for (const g of out) g.kind = g.items.every((x) => x.kind === g.items[0].kind) ? g.items[0].kind : "mixed";
    return out;
  };
  // The reactions graph, by the Mac's rules (App/UI/Rooms/Store/RoomWatchReactionRules.swift). The service sends counts for
  // ten-second stretches ({step, steps: [{take, counts}]}). The shape has 60 to 120 points whatever the length; each stretch
  // counts at its middle, smoothed (Gaussian), heights against the tallest. Null when there is nothing to show.
  P.graph = (data, total) => {
    const size = (data && Number(data.step)) || 10;
    const steps = (data && Array.isArray(data.steps) && total > 0 ? data.steps : []).filter((s) => s && s.take >= 0 && s.take < total)
      .map((s) => ({ at: s.take, counts: s.counts || {}, sum: Object.values(s.counts || {}).reduce((a, c) => a + (Number(c) || 0), 0) }))
      .filter((s) => s.sum > 0).sort((a, b) => a.at - b.at);
    if (!steps.length) return null;
    const n = Math.min(120, Math.max(60, Math.floor(total / size))), bins = new Array(n).fill(0);
    for (const s of steps) bins[Math.min(n - 1, Math.floor((Math.min(s.at + size / 2, total) / total) * n))] += s.sum;
    // Wider for a short recording, where one stretch is several points long.
    const sigma = Math.max(1, ((0.6 * size) / total) * n), reach = Math.ceil(sigma * 3);
    const smooth = bins.map((_, i) => {
      let sum = 0;
      for (let d = -reach; d <= reach; d++) sum += (bins[i + d] || 0) * Math.exp(-(d * d) / (2 * sigma * sigma));
      return sum;
    });
    const top = Math.max(...smooth);
    let best = steps[0];
    for (const s of steps) if (s.sum > best.sum) best = s;
    // What is at a second: the stretches within half a point of it, added up, at the fullest one's time.
    const half = Math.max(size, total / n) / 2;
    const at = (sec) => {
      const near = steps.filter((s) => Math.abs(s.at + size / 2 - sec) <= half);
      if (!near.length) return null;
      const counts = {};
      let full = near[0];
      for (const s of near) {
        if (s.sum > full.sum) full = s;
        for (const [e, c] of Object.entries(s.counts)) counts[e] = (counts[e] || 0) + c;
      }
      return { at: full.at, counts };
    };
    return { total: steps.reduce((a, s) => a + s.sum, 0), heights: smooth.map((h) => (top > 0 ? h / top : 0)), steps, busiest: best.at, at };
  };
  P.counts = (counts) => Object.entries(counts).sort((a, b) => b[1] - a[1] || (a[0] < b[0] ? -1 : 1));
  P.sentence = (g) => g.total + (g.total === 1 ? " reaction." : " reactions.") + " The most at " + P.clock(g.busiest) + ".";

  if (typeof module !== "undefined" && module.exports) { module.exports = P; return; }

  const doc = root.document, SVG = "http://www.w3.org/2000/svg", REMEMBER = "gr.player.reactions";
  const ICONS = {
    play: "M8 5.5v13l11-6.500z", pause: "M8 5h2.500v14H8zM13.500 5H16v14h-2.500z",
    sound: "M4 9.500h3.500L12 6v12l-4.500-3.500H4zM15.500 9a4 4 0 0 1 0 6M18 6.500a7.500 7.500 0 0 1 0 11", quiet: "M4 9.500h3.500L12 6v12l-4.500-3.500H4zM15.500 9.500l5 5M20.500 9.500l-5 5",
    full: "M14 4h6v6M20 4l-7 7M10 20H4v-6M4 20l7-7", small: "M19 11h-6V5M13 11l7-7M5 13h6v6M11 13l-7 7",
    more: "M5.500 12h.01M12 12h.01M18.500 12h.01",
    smile: "M12 3.500a8.500 8.500 0 1 0 .01 0zM8.500 14c1 1.500 2.200 2.200 3.500 2.200s2.500-.7 3.500-2.200M9 9.500v.5M15 9.500v.5",
  };
  const el = (tag, attrs, ...kids) => {
    const n = doc.createElement(tag);
    for (const [k, v] of Object.entries(attrs || {})) if (v !== null && v !== undefined && v !== false) n.setAttribute(k, v === true ? "" : v);
    for (const c of kids.flat()) if (c !== null && c !== undefined && c !== false) n.append(c);
    return n;
  };
  const svg = (tag, attrs) => { const n = doc.createElementNS(SVG, tag); for (const [k, v] of Object.entries(attrs)) n.setAttribute(k, v); return n; };
  const icon = (name) => {
    const s = svg("svg", { viewBox: "0 0 24 24", class: "grp-i gi-" + name, "aria-hidden": "true", focusable: "false" });
    s.append(svg("path", { d: ICONS[name] }));
    return s;
  };
  const clamp = (v, a, b) => Math.min(b, Math.max(a, v));
  const stored = (v) => { try { if (v === undefined) return root.localStorage.getItem(REMEMBER) === "open"; root.localStorage.setItem(REMEMBER, v ? "open" : "shut"); } catch (_) {} return false; };

  // {label, shape?(ratio), source: async () => ({url, poster?, expiresAt?, captions?} | {words, line?, retry?} | null)}
  P.make = (opts) => {
    const undo = [];
    const listen = (target, type, fn, how) => { target.addEventListener(type, fn, how); undo.push(() => target.removeEventListener(type, fn, how)); };
    const button = (cls, name, press, ...kids) => {
      const b = el("button", { type: "button", class: "grp-b " + cls, "aria-label": name }, ...kids);
      b.addEventListener("click", press);
      return b;
    };

    // ---------- the parts
    const video = el("video", { class: "grp-video", playsinline: true, preload: "metadata", "aria-label": opts.label || "Video",
      disablepictureinpicture: true, controlslist: "nodownload noremoteplayback noplaybackrate" });
    video.addEventListener("contextmenu", (e) => e.preventDefault());   // the browser's menu offers a download
    const wait = el("div", { class: "grp-wait", role: "status", hidden: true }, el("span", { class: "grp-sr" }, "Loading the video"));
    const failTitle = el("h2", {}), failLine = el("p", {}), again = el("button", { type: "button", class: "grp-again" }, "Try again");
    const fail = el("div", { class: "grp-fail", role: "alert", hidden: true }, failTitle, failLine, again);
    const playB = button("grp-play", "Play", () => toggle(), icon("play"), icon("pause"));
    const now = el("span", { class: "grp-now", "aria-hidden": "true" }, "0:00"), end = el("span", { class: "grp-end", "aria-hidden": "true" }, "0:00");
    const buffered = el("span", { class: "grp-buffered" }), played = el("span", { class: "grp-played" }), knob = el("span", { class: "grp-knob" });
    const slider = el("div", { class: "grp-slider", role: "slider", tabindex: "0", "aria-label": "Timeline", "aria-valuemin": "0", "aria-valuemax": "0", "aria-valuenow": "0" },
      el("span", { class: "grp-rail" }, buffered, played), knob);
    const under = el("span", { class: "grp-hover", "aria-hidden": "true", hidden: true });   // the time under the pointer
    const marksBox = el("div", { class: "grp-marks" });
    const track = el("div", { class: "grp-track" }, slider, marksBox, under);
    const strip = el("div", { class: "grp-rx", role: "slider", tabindex: "0", "aria-label": "Reactions over time", "aria-valuemin": "0", "aria-valuemax": "0", "aria-valuenow": "0", hidden: true });
    const said = el("p", { class: "grp-sr" });
    const line = el("div", { class: "grp-line" }, strip, track);
    const rxCount = el("b", {});
    const rxB = button("grp-rxb", "Reactions", () => openGraph(strip.hidden, true), icon("smile"), rxCount);
    rxB.hidden = true;
    const speedB = button("grp-speed", "Speed, 1 times", () => (menu.hidden ? showMenu() : hideMenu(true)), "1\u00d7");
    speedB.setAttribute("aria-haspopup", "menu"); speedB.setAttribute("aria-expanded", "false");
    const muteB = button("grp-mute", "Sound off", () => mute(), icon("sound"), icon("quiet"));
    const level = el("input", { type: "range", class: "grp-level", min: "0", max: "1", step: "0.05", value: "1", "aria-label": "Sound level" });
    const ccB = button("grp-cc", "Captions", () => captions(), "CC");
    ccB.hidden = true; ccB.setAttribute("aria-pressed", "false");
    const fullB = button("grp-full", "Full screen", () => fullscreen(), icon("full"), icon("small"));
    // A narrow bar (compact): the timeline on a row of its own, and under it play, time, sound, "More" and full screen.
    const moreB = button("grp-more", "More", () => (menu.hidden ? showMore() : hideMenu(true)), icon("more"));
    moreB.setAttribute("aria-haspopup", "menu"); moreB.setAttribute("aria-expanded", "false");
    const bar = el("div", { class: "grp-bar" }, playB, now, line, end, ccB, rxB, speedB, muteB, level, fullB, moreB);
    const bigB = button("grp-big", "Play", () => { toggle(); box.focus({ preventScroll: true }); }, icon("play"));
    const card = el("div", { class: "grp-card", hidden: true, "aria-hidden": "true" });
    const menu = el("div", { class: "grp-menu", role: "menu", "aria-label": "Speed", hidden: true });
    const stage = el("div", { class: "grp-stage" }, video, wait, bigB, fail);
    const box = el("div", { class: "grp", role: "group", "aria-label": "Video player", tabindex: "-1" }, stage, bar, card, menu, said);
    // Until it has played or been moved, the picture has one big Play on it.
    box.classList.add("fresh");
    // Full screen is the whole player, so the bar, the reactions and the captions come too. A phone's Safari has none for a
    // page's own box: the video's own there. Where there is neither, no button.
    const boxFull = (box.requestFullscreen || box.webkitRequestFullscreen) && doc.fullscreenEnabled !== false && doc.webkitFullscreenEnabled !== false;
    if (!boxFull && !video.webkitEnterFullscreen) fullB.remove();

    // iOS ignores a level set by a page: no slider where setting it does nothing.
    const probe = doc.createElement("video");
    probe.volume = 0.5;
    if (probe.volume === 1) level.remove();

    let expires = 0, asked = 0, asking = false, at = 0, wanted = false, ready = false, gone = false, marks = [], rx = null, graph = null, hideAt = 0, dragging = false;
    const length = () => (isFinite(video.duration) && video.duration > 0 ? video.duration : 0);

    // ---------- the address
    async function load(resume) {
      if (asking) return;
      asking = true; asked = Date.now(); ready = false;
      fail.hidden = true; wait.hidden = false;
      let got;
      try { got = await opts.source(); } catch (_) { got = { words: "Can\u2019t play it here", line: "Check your connection.", retry: true }; }
      asking = false;
      if (gone) return;
      if (!got) { wait.hidden = true; return; }
      if (!got.url) return stop(got.words, got.line, got.retry);
      wanted = resume;
      expires = Number(got.expiresAt) || 0;
      if (got.poster) video.poster = got.poster; else video.removeAttribute("poster");
      for (const t of video.querySelectorAll("track")) t.remove();
      for (const c of got.captions || []) video.append(el("track", { kind: "captions", src: c.src, label: c.label, srclang: c.lang }));
      ccB.hidden = !(got.captions || []).length;
      video.src = got.url;
      video.playbackRate = rate;
      video.load();
    }
    function stop(words, more, retry) {
      video.removeAttribute("src"); video.load();
      wait.hidden = true; fail.hidden = false;
      failTitle.textContent = words || "Can\u2019t play it here";
      failLine.textContent = more || ""; failLine.hidden = !more;
      again.hidden = !retry;
      box.classList.add("failed");
      wake();
    }
    again.addEventListener("click", () => { box.classList.remove("failed"); load(true).then(() => box.focus({ preventScroll: true })); });
    // The box takes the video's own shape as soon as it is known (16:9 until then), and the page is told.
    function shape() {
      const w = video.videoWidth, h = video.videoHeight;
      if (!(w > 0 && h > 0)) return;
      box.style.setProperty("--grp-ratio", String(w / h));
      box.classList.add("shaped");
      if (opts.shape) opts.shape(w / h);
    }
    video.addEventListener("resize", shape);
    video.addEventListener("loadedmetadata", () => {
      ready = true;
      shape();
      if (at > 0) video.currentTime = Math.min(at, length() || at);
      if (wanted) video.play().catch(() => {});
      wanted = false;
      drawAll();
    });
    video.addEventListener("error", async () => {
      if (!video.getAttribute("src") || asking) return;
      const playing = wanted || !video.paused;
      if (Date.now() - asked > 30000) return load(playing);
      // Twice in half a minute: ask why, and if the page still has an address, leave the next try to the person.
      asking = true;
      let got;
      try { got = await opts.source(); } catch (_) { got = { words: "Can\u2019t play it here", line: "Check your connection.", retry: true }; }
      asking = false;
      if (gone || !got) return;
      stop(got.url ? "The video stopped" : got.words, got.url ? "" : got.line, got.url ? true : got.retry);
    });

    // ---------- doing
    const ranOut = () => expires && Date.now() > expires - 5000;
    function play() {
      if (box.classList.contains("failed")) return;
      if (ranOut()) return void load(true);
      video.play().catch(() => {});
    }
    function toggle() { if (video.paused) play(); else video.pause(); wake(); }
    function seek(sec, thenPlay) {
      box.classList.remove("fresh");
      at = Math.max(0, Number(sec) || 0);
      if (ready) { video.currentTime = Math.min(at, length()); drawTime(); }
      if (thenPlay) { if (ready) play(); else wanted = true; }
      wake();
    }
    const skip = (by) => seek((ready ? video.currentTime : at) + by);
    const setLevel = (v) => { video.volume = clamp(v, 0, 1); video.muted = video.volume === 0; };
    function mute() { video.muted = !video.muted; if (!video.muted && video.volume === 0) video.volume = 0.5; wake(); }
    let rate = 1;
    function speed(s) {
      rate = s; video.playbackRate = s;
      speedB.textContent = s + "\u00d7"; speedB.setAttribute("aria-label", "Speed, " + s + " times");
    }
    let compact = false;
    function fit() {
      box.classList.toggle("tight", bar.clientWidth > 0 && bar.clientWidth < 640);
      const small = bar.clientWidth > 0 && bar.clientWidth < 440;
      if (small === compact) return;
      compact = small;
      box.classList.toggle("compact", small);
      hideMenu(false); hideCard(); drawMarks();
    }
    let opener = speedB;
    const item = (role, words, on, press, label) => {
      const b = el("button", { type: "button", role, "aria-checked": on === null ? null : String(on), "aria-label": label, tabindex: "-1" }, words);
      b.addEventListener("click", () => { press(); hideMenu(true); });
      return b;
    };
    const speeds = () => P.SPEEDS.map((s) => item("menuitemradio", s + "\u00d7", s === rate, () => speed(s)));
    // Opens above what opened it. Under a short picture there is little room, and the list scrolls.
    function openMenu(from, name, right, kids) {
      opener = from;
      menu.setAttribute("aria-label", name);
      menu.replaceChildren(...kids);
      menu.hidden = false; from.setAttribute("aria-expanded", "true");
      const top = (from === moreB ? bar : from).getBoundingClientRect(), all = box.getBoundingClientRect();
      const bottom = Math.min(all.bottom - top.top + 6, all.height - 80);
      menu.style.right = right + "px";
      menu.style.bottom = bottom + "px";
      menu.style.maxHeight = Math.max(72, all.height - bottom - 6) + "px";
      (menu.querySelector('[role="menuitemradio"][aria-checked="true"]') || menu.querySelector("button")).focus({ preventScroll: true });
    }
    function showMenu() {
      openMenu(speedB, "Speed", Math.max(8, box.getBoundingClientRect().right - speedB.getBoundingClientRect().right - 20), speeds());
    }
    function showMore() {
      openMenu(moreB, "More", Math.max(8, box.getBoundingClientRect().right - bar.getBoundingClientRect().right + 8), [el("div", { class: "grp-menu-row", role: "none" },
        graph && item("menuitemcheckbox", "Reactions, " + graph.total, !strip.hidden, () => openGraph(strip.hidden, true)),
        !ccB.hidden && item("menuitemcheckbox", "Captions", ccB.getAttribute("aria-pressed") === "true", captions)),
        el("div", { class: "grp-menu-row", role: "none" }, speeds())]);
    }
    function hideMenu(back) { if (menu.hidden) return; menu.hidden = true; opener.setAttribute("aria-expanded", "false"); if (back) opener.focus({ preventScroll: true }); wake(); }
    menu.addEventListener("keydown", (e) => {
      const all = [...menu.querySelectorAll("button")], n = all.indexOf(doc.activeElement);
      if (e.key === "Escape" || e.key === "Tab") { e.preventDefault(); e.stopPropagation(); return hideMenu(true); }
      const to = e.key === "ArrowDown" || e.key === "ArrowRight" ? n + 1 : e.key === "ArrowUp" || e.key === "ArrowLeft" ? n - 1 : e.key === "Home" ? 0 : e.key === "End" ? all.length - 1 : null;
      if (to === null) return;
      e.preventDefault(); e.stopPropagation();
      all[(to + all.length) % all.length].focus({ preventScroll: true });
    });
    function captions() {
      const t = video.textTracks[0];
      if (!t) return;
      t.mode = t.mode === "showing" ? "disabled" : "showing";
      ccB.setAttribute("aria-pressed", String(t.mode === "showing"));
    }
    const fullNow = () => (doc.fullscreenElement || doc.webkitFullscreenElement) === box;
    function fullscreen() {
      if (fullNow()) return (doc.exitFullscreen || doc.webkitExitFullscreen).call(doc);
      if (!boxFull) { if (video.webkitEnterFullscreen && ready) video.webkitEnterFullscreen(); return; }
      const p = (box.requestFullscreen || box.webkitRequestFullscreen).call(box);
      if (p && p.catch) p.catch(() => {});
    }
    for (const name of ["fullscreenchange", "webkitfullscreenchange"]) listen(doc, name, () => {
      box.classList.toggle("is-full", fullNow());
      fullB.setAttribute("aria-label", fullNow() ? "Leave full screen" : "Full screen");
      // The keys stay with the player, and no ring left on a button keeps the bar from going away.
      if (fullNow()) box.focus({ preventScroll: true });
      hideMenu(false); hideCard(); fit(); drawAll(); wake();
    });

    // ---------- what is drawn
    function drawTime() {
      const total = length(), t = ready ? video.currentTime : at, part = total ? clamp(t / total, 0, 1) * 100 : 0;
      now.textContent = P.clock(t); end.textContent = P.clock(total);
      played.style.width = part + "%"; knob.style.left = part + "%";
      slider.setAttribute("aria-valuemax", String(Math.floor(total)));
      slider.setAttribute("aria-valuenow", String(Math.floor(t)));
      slider.setAttribute("aria-valuetext", P.clock(t) + " of " + P.clock(total));
      let to = 0;
      for (let i = 0; i < video.buffered.length; i++) if (video.buffered.start(i) <= t + 1) to = Math.max(to, video.buffered.end(i));
      buffered.style.width = (total ? clamp(to / total, 0, 1) * 100 : 0) + "%";
    }
    function drawMarks() {
      const total = length(), width = track.clientWidth;
      marksBox.replaceChildren();
      if (!total || !width) return;
      for (const g of P.join(marks, total, (16 / width) * total)) {
        const first = g.items[0];
        const b = el("button", { type: "button", class: "grp-mark " + g.kind + (g.items.length > 1 ? " many" : ""),
          "aria-label": g.items.length > 1 ? g.items.length + " marks from " + P.clock(g.at) + ". " + g.items.map(P.who).join(", ")
            : P.who(first) + " at " + P.clock(g.at) + (first.words ? ": " + first.words : "") }, el("i", {}));
        b.style.left = (g.at / total) * 100 + "%";
        const show = () => showCard(g.at / total, g.items.slice(0, 3).map((m) => el("p", {}, el("b", {}, P.who(m) + " \u00b7 " + P.clock(m.at)), m.words && el("span", {}, m.words)))
          .concat(g.items.length > 3 ? [el("p", {}, "and " + (g.items.length - 3) + " more")] : []));
        b.addEventListener("pointerenter", show); b.addEventListener("focus", show);
        b.addEventListener("pointerleave", hideCard); b.addEventListener("blur", hideCard);
        b.addEventListener("click", () => { seek(g.at); show(); });
        marksBox.append(b);
      }
    }
    // The card above the pill, centred over `part` of the timeline and kept inside the picture.
    let cardTimer = 0;
    function showCard(part, kids) {
      clearTimeout(cardTimer);
      card.replaceChildren(...kids);
      card.hidden = false;
      const all = box.getBoundingClientRect(), t = track.getBoundingClientRect(), pill = bar.getBoundingClientRect();
      card.style.left = clamp(t.left - all.left + part * t.width - card.offsetWidth / 2, 8, Math.max(8, all.width - card.offsetWidth - 8)) + "px";
      card.style.bottom = Math.min(all.bottom - pill.top + 8, Math.max(8, all.height - card.offsetHeight - 8)) + "px";
      cardTimer = setTimeout(hideCard, 6000);
    }
    function hideCard() { clearTimeout(cardTimer); card.hidden = true; }

    // ---------- reactions
    let cursor = 0;
    function drawGraph() {
      graph = P.graph(rx, length());
      rxB.hidden = !graph;
      if (!graph) { strip.hidden = true; said.textContent = ""; box.classList.remove("with-rx"); return; }
      rxCount.textContent = String(graph.total);
      rxB.setAttribute("aria-label", "Reactions, " + graph.total);
      said.textContent = P.sentence(graph);
      openGraph(stored(), false);
      const n = graph.heights.length, pts = graph.heights.map((h, i) => [i + 0.5, 38 - h * 34]);
      let d = "M0 40L0 " + pts[0][1].toFixed(1);
      // Level at every step and through it: soft, and each peak keeps its height over its moment.
      d += "L" + pts[0][0] + " " + pts[0][1].toFixed(1);
      for (let i = 1; i < n; i++) d += "C" + i + " " + pts[i - 1][1].toFixed(1) + " " + i + " " + pts[i][1].toFixed(1) + " " + pts[i][0] + " " + pts[i][1].toFixed(1);
      d += "L" + n + " " + pts[n - 1][1].toFixed(1) + "L" + n + " 40Z";
      const s = svg("svg", { viewBox: "0 0 " + n + " 40", preserveAspectRatio: "none", "aria-hidden": "true", focusable: "false" });
      s.append(svg("path", { d }));
      strip.replaceChildren(s);
      strip.setAttribute("aria-valuemax", String(Math.floor(length())));
      strip.setAttribute("aria-description", P.sentence(graph));
      moveCursor(cursor, false);
    }
    function openGraph(open, keep) {
      if (keep) stored(open);
      strip.hidden = !open || !graph;
      box.classList.toggle("with-rx", !strip.hidden);
      rxB.setAttribute("aria-expanded", String(!strip.hidden));
      hideCard(); wake();
    }
    // `cursor` is a stretch with something in it; the card adds up what is close to it.
    const words = (b) => P.clock(b.at) + ", " + P.counts(b.counts).slice(0, 6).map(([e, c]) => e + " " + c).join(", ");
    let near = null;
    function point(sec, show) {
      if (!graph) return;
      near = graph.at(sec);
      if (!near) return void (show && hideCard());
      strip.setAttribute("aria-valuenow", String(Math.floor(near.at)));
      strip.setAttribute("aria-valuetext", words(near));
      if (show) showCard(sec / length(), [el("p", { class: "grp-counts" }, el("b", {}, P.clock(near.at)),
        P.counts(near.counts).slice(0, 6).map(([e, c]) => el("span", {}, e + " " + c)))]);
    }
    const middle = (i) => graph.steps[i].at + 5;
    function moveCursor(i, show) {
      if (!graph) return;
      cursor = clamp(i, 0, graph.steps.length - 1);
      point(middle(cursor), show);
    }
    const secAt = (e) => { const r = strip.getBoundingClientRect(); return clamp((e.clientX - r.left) / r.width, 0, 1) * length(); };
    const go = () => { if (near) seek(near.at); };
    strip.addEventListener("pointerdown", (e) => { e.preventDefault(); strip.setPointerCapture(e.pointerId); point(secAt(e), true); go(); });
    strip.addEventListener("pointermove", (e) => { if (!graph) return; point(secAt(e), true); if (strip.hasPointerCapture(e.pointerId)) go(); });
    strip.addEventListener("pointerleave", hideCard);
    strip.addEventListener("focus", () => moveCursor(cursor, true));
    strip.addEventListener("blur", hideCard);
    strip.addEventListener("keydown", (e) => {
      const to = e.key === "ArrowLeft" || e.key === "ArrowDown" ? cursor - 1 : e.key === "ArrowRight" || e.key === "ArrowUp" ? cursor + 1 : e.key === "Home" ? 0 : e.key === "End" ? 1e9 : null;
      if (to !== null) { e.preventDefault(); e.stopPropagation(); return moveCursor(to, true); }
      if (e.key === "Enter" || e.key === " ") { e.preventDefault(); e.stopPropagation(); moveCursor(cursor, true); go(); }
    });

    function drawAll() { drawTime(); drawGraph(); drawMarks(); }

    // ---------- the timeline
    const secondsAt = (e) => { const r = slider.getBoundingClientRect(); return clamp((e.clientX - r.left) / r.width, 0, 1) * length(); };
    slider.addEventListener("pointerdown", (e) => { if (!length()) return; e.preventDefault(); slider.focus({ preventScroll: true }); dragging = true; slider.setPointerCapture(e.pointerId); seek(secondsAt(e)); });
    const hover = (e) => {
      if (!length()) return;
      const r = slider.getBoundingClientRect(), x = clamp(e.clientX - r.left, 0, r.width);
      under.textContent = P.clock(secondsAt(e));
      under.hidden = false;
      under.style.left = clamp(x, under.offsetWidth / 2, Math.max(under.offsetWidth / 2, r.width - under.offsetWidth / 2)) + "px";
    };
    slider.addEventListener("pointermove", (e) => { if (dragging) seek(secondsAt(e)); if (dragging || e.pointerType !== "touch") hover(e); });
    slider.addEventListener("pointerleave", () => { if (!dragging) under.hidden = true; });
    for (const name of ["pointerup", "pointercancel"]) slider.addEventListener(name, (e) => { dragging = false; if (e.pointerType === "touch") under.hidden = true; wake(); });
    slider.addEventListener("keydown", (e) => {
      const by = { ArrowLeft: -5, ArrowRight: 5, ArrowDown: -5, ArrowUp: 5, PageDown: -30, PageUp: 30 }[e.key];
      if (by) { e.preventDefault(); e.stopPropagation(); return skip(by); }
      if (e.key === "Home" || e.key === "End") { e.preventDefault(); e.stopPropagation(); seek(e.key === "Home" ? 0 : length()); }
    });

    // ---------- showing and hiding the controls, in full screen only: on the page the bar is under the picture and stays
    const idle = (on) => box.classList.toggle("idle", on);
    function wake() { hideAt = Date.now() + 2500; idle(false); }
    const tick = setInterval(() => {
      if (fullNow() && !box.classList.contains("idle") && !video.paused && !dragging && menu.hidden && card.hidden && Date.now() > hideAt && !box.querySelector(":focus-visible")) idle(true);
    }, 250);
    undo.push(() => clearInterval(tick), () => clearTimeout(cardTimer), () => clearTimeout(pressTimer));
    for (const name of ["pointermove", "pointerdown", "focusin", "keydown"]) box.addEventListener(name, (e) => { if (!(name === "pointerdown" && e.target === video)) wake(); });
    // A press on the picture plays or pauses; two are full screen. A mouse's press waits a moment to see which it is, so a
    // double press never flickers. A finger on a full screen with its controls away brings them back first.
    let touched = false, pointer = "", pressTimer = 0, pressed = false;
    video.addEventListener("pointerdown", (e) => { pointer = e.pointerType; touched = e.pointerType !== "mouse" && box.classList.contains("idle"); });
    video.addEventListener("click", (e) => {
      box.focus({ preventScroll: true });
      if (!menu.hidden) return hideMenu(false);
      hideCard();
      if (touched) return wake();
      if (pointer !== "mouse") return toggle();
      if (e.detail > 1) { clearTimeout(pressTimer); pressTimer = 0; return; }
      pressed = false;
      pressTimer = setTimeout(() => { pressTimer = 0; pressed = true; toggle(); }, 250);
    });
    // A slow double press has already played or paused: put that back.
    video.addEventListener("dblclick", () => { if (pointer !== "mouse" || fullB.isConnected === false) return; clearTimeout(pressTimer); pressTimer = 0; if (pressed) toggle(); pressed = false; fullscreen(); });
    listen(doc, "pointerdown", (e) => { if (!menu.hidden && !menu.contains(e.target) && !opener.contains(e.target)) hideMenu(false); if (!card.hidden && !bar.contains(e.target)) hideCard(); }, true);

    const state = () => {
      box.classList.toggle("playing", !video.paused);
      playB.setAttribute("aria-label", video.paused ? "Play" : "Pause");
    };
    video.addEventListener("play", () => { box.classList.remove("fresh"); state(); wake(); });
    video.addEventListener("pause", () => { state(); wake(); });
    video.addEventListener("ended", () => { state(); wake(); });
    for (const name of ["waiting", "seeking", "stalled"]) video.addEventListener(name, () => { if (!video.paused && video.readyState < 3) wait.hidden = false; });
    for (const name of ["canplay", "playing", "seeked", "loadeddata", "loadedmetadata"]) video.addEventListener(name, () => { wait.hidden = true; });
    video.addEventListener("timeupdate", () => { if (ready) { at = video.currentTime; drawTime(); } });
    video.addEventListener("progress", drawTime);
    video.addEventListener("durationchange", drawAll);
    const sound = () => {
      const off = video.muted || video.volume === 0;
      box.classList.toggle("muted", off);
      muteB.setAttribute("aria-label", off ? "Sound on" : "Sound off");
      level.value = String(off ? 0 : video.volume);
    };
    video.addEventListener("volumechange", sound);
    level.addEventListener("input", () => setLevel(Number(level.value)));

    // ---------- the keys, while the page is not using them
    listen(doc, "keydown", (e) => {
      if (e.defaultPrevented || e.metaKey || e.ctrlKey || e.altKey || !box.isConnected || box.classList.contains("failed")) return;
      const t = e.target && e.target.closest ? e.target : null;
      if (doc.querySelector(".dialog, .grm, .grm-ask")) return;
      if (t && t !== level && t.closest("input, textarea, select, [contenteditable='true'], [role=menu], [role=listbox]")) return;
      const inside = t && box.contains(t), k = e.key.length === 1 ? e.key.toLowerCase() : e.key;
      // A button keeps Space, and a list that can be scrolled keeps the arrows too.
      if (k === " " && t && t.closest("button, a, summary")) return;
      if (!inside && /^( |Arrow)/.test(k) && t && t.closest("[tabindex]")) return;
      if (t === level && /^Arrow/.test(k)) return;
      if (k === " ") toggle();
      else if (k === "ArrowLeft") skip(-5);
      else if (k === "ArrowRight") skip(5);
      else if (k === "ArrowUp") setLevel((video.muted ? 0 : video.volume) + 0.1);
      else if (k === "ArrowDown") setLevel((video.muted ? 0 : video.volume) - 0.1);
      else if (k === "k") toggle();
      else if (k === "f" && fullB.isConnected) fullscreen();
      else if (k === "m") mute();
      else return;
      e.preventDefault();
      wake();
    });

    if (root.ResizeObserver) {
      let was = 0;
      const seen = new root.ResizeObserver(() => { if (track.clientWidth !== was) { was = track.clientWidth; hideCard(); drawMarks(); } });
      seen.observe(track);
      const sized = new root.ResizeObserver(fit);
      sized.observe(bar);
      undo.push(() => seen.disconnect(), () => sized.disconnect());
    }
    drawTime(); sound(); wake();

    return {
      el: box, video,
      start: () => load(false),
      seek,
      setMarks: (list) => { marks = list || []; drawMarks(); },
      setReactions: (data) => { if (JSON.stringify(data || null) === JSON.stringify(rx)) return; rx = data || null; drawGraph(); drawMarks(); },
      destroy: () => {
        gone = true;
        undo.splice(0).forEach((f) => f());
        if (fullNow()) fullscreen();
        video.pause(); video.removeAttribute("src"); video.load();
        box.remove();
      },
    };
  };
  root.GrPlayer = P;
})(typeof window !== "undefined" ? window : this);
