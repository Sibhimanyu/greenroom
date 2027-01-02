// /session/?id= one Lab recording (docs/specs/lab-web.md LW8): the screen with the camera and the voices on one clock, the timeline, the panel
// (notes, transcript, activity, heatmap), and what a recording's page always had: Share (the same dialog as a session), rename, Delete,
// Recently deleted, not uploaded yet. Words and sums are player-rules.js; the parts are media.js, timeline.js, panel.js and heat.js.
"use strict";
(function () {
  const S = window.GreenroomSignin, R = window.AppRules, Sh = window.GreenroomShell, U = window.LabUI, P = window.LabPlayerRules, H = window.LabHeat, el = S.el;
  const id = new URLSearchParams(location.search).get("id") || "";
  const url = "/api/lab/sessions/" + encodeURIComponent(id);
  const here = "/session/?id=" + encodeURIComponent(id);
  let heatTurn = Promise.resolve();   // the server draws up one map at a time for this page
  let ctx = null, d = null, view = null, takes = [], takeNo = 0, deviceAt = 0, headBox = null, main = null, player = null, shareFn = null, run = 0, poll = 0;

  // ---- small parts
  const SVG = "http://www.w3.org/2000/svg";
  const PATHS = {
    play: ["M8 5.5v13l10.5-6.5z"], pause: ["M9 6v12", "M15 6v12"], full: ["M4 9V4h5", "M15 4h5v5", "M20 15v5h-5", "M9 20H4v-5"], grip: ["M9 7h.01", "M15 7h.01", "M9 12h.01", "M15 12h.01", "M9 17h.01", "M15 17h.01"],
    back: ["M15 5l-7 7 7 7"], eye: ["M2.5 12S6 5.5 12 5.5 21.5 12 21.5 12 18 18.5 12 18.5 2.5 12 2.5 12z", "M12 15a3 3 0 1 0 0-6 3 3 0 0 0 0 6z"],
    invite: ["M10 11.5a3.5 3.5 0 1 0 0-7 3.5 3.5 0 0 0 0 7z", "M3.5 20a6.5 6.5 0 0 1 13 0", "M18.5 8v6", "M15.5 11h6"],
  };
  const icon = (name) => {
    if (!PATHS[name]) return Sh.icon(name);
    const s = document.createElementNS(SVG, "svg");
    s.setAttribute("viewBox", "0 0 24 24"); s.setAttribute("class", "icon"); s.setAttribute("aria-hidden", "true"); s.setAttribute("focusable", "false");
    for (const d2 of PATHS[name]) { const p = document.createElementNS(SVG, "path"); p.setAttribute("d", d2); s.append(p); }
    return s;
  };
  const btn = (cls, run2, attrs, ...kids) => { const b = el("button", Object.assign({ type: "button", class: cls }, attrs || {}), ...kids); if (run2) b.addEventListener("click", (e) => run2(b, e)); return b; };
  const choice = (label, items, current, onPick, text) => {
    const c = Sh.choiceMenu({ label, items, current, alignRight: false, onPick: (it) => { c.setCurrent(it.value); onPick(it.value); } });
    const b = c.host.querySelector("button");
    b.classList.add("soft");
    const name = () => b.setAttribute("aria-label", label + ": " + text(b.firstChild.textContent));
    name();
    b.addEventListener("click", name);
    return c.host;
  };

  // ---- the session and its actions
  async function reload() { const r = await S.api(url); if (r.status === 200) { d = r.body; drawHead(); ctx.setTitle(d.session.title); } return r.status; }
  function share(opener, pre) {
    (shareFn || (shareFn = window.GreenroomShare.dialog({ id, ctx, data: () => d, reload, next: () => here, api: "/api/lab", link: () => location.origin + here, resumeId: "lab-" + id })))(opener, pre);
    const dlg = document.querySelector("dialog.sharedlg");
    if (dlg) dlg.classList.add("lb");
  }
  function renameDialog(opener) {
    U.ask({
      title: "Rename", label: "Name of this recording", value: d.session.title, yes: "Save", opener,
      run: async (title) => {
        if (!title) return "Give the recording a name.";
        const r = await S.api(url, "PATCH", { title, baseRev: d.session.rev, cid: R.cid() });
        if (r.status === 200) { await reload(); return ""; }
        if (r.status === 409) { await reload(); return "Someone else renamed it to \u201c" + d.session.title + "\u201d. Save again to use yours."; }
        return r.status === 403 ? "Only the owner and people who can edit can rename a recording." : "Couldn\u2019t rename. Check your connection and try again.";
      },
    });
  }
  function deleteDialog(opener) {
    U.confirm({
      title: "Delete this recording?", words: "It moves to Recently deleted for 30 days. Copies on your Macs stay there.", yes: "Delete", opener,
      run: async () => {
        const r = await S.api(url + "/trash", "POST", { cid: R.cid() });
        if (r.status !== 200) return r.status === 403 ? "Only the owner can delete a recording." : "Couldn\u2019t delete. Check your connection and try again.";
        location.href = "/deleted/";   // it is there, with Restore
        return "";
      },
    });
  }

  // ---- the line over the page
  const take = () => takes.find((t) => t.no === takeNo) || takes[0] || null;
  const device = () => { const t = take(); return (t && t.devices[deviceAt]) || null; };
  function drawHead(extraTag) {
    const s = d.session, now = Date.now(), t = take(), dev = device();
    const seconds = t && t.seconds ? t.seconds : s.ended > s.started ? (s.ended - s.started) / 1000 : 0;
    const length = seconds > 0 ? P.clock(seconds * 1000) : "";
    const sub = (short) => [dev && dev.name, P.day(s.started, now, short), length].filter(Boolean).join(" \u00b7 ");
    const tags = [];
    if (!s.mine) tags.push(el("span", { class: "rp-badge" }, "Shared by " + ((s.owner && s.owner.name) || "someone")));
    if (extraTag !== undefined) headBox.tag = extraTag;
    if (headBox.tag) tags.push(el("span", { class: "rp-badge amber" }, el("span", { class: "rp-dot", "aria-hidden": "true" }), headBox.tag));
    else if (!s.mine) tags.push(el("span", { class: "rp-badge" }, s.canEdit ? null : icon("eye"), s.canEdit ? "Can edit" : "Can view"));
    const actions = [
      d.canShare ? btn("btn primary rp-share", (b) => share(b), null, icon("invite"), "Share") : null,
      s.canEdit ? btn("btn soft rp-wide", renameDialog, null, "Rename") : null,
      s.mine ? btn("btn ghost danger rp-wide", deleteDialog, null, "Delete") : null,
    ];
    // On a phone, Rename and Delete sit behind one button.
    if (s.canEdit || s.mine) {
      const host = Sh.rowMenu("More for this recording", [s.canEdit ? { label: "Rename", run: (b, opener) => renameDialog(opener) } : null, s.mine ? { label: "Delete", danger: true, run: (b, opener) => deleteDialog(opener) } : null].filter(Boolean));
      host.classList.add("rp-more");
      actions.push(host);
    }
    const choosers = [];
    if (takes.length > 1) choosers.push(choice("Take", takes.map((x) => ({ value: x.no, label: x.name })), t.no, (v) => { takeNo = v; deviceAt = 0; openTake(); }, (w) => w));
    if (t && t.devices.length > 1) choosers.push(choice("Screen", t.devices.map((x, i) => ({ value: i, label: x.name })), deviceAt, (v) => { deviceAt = v; openTake(); }, (w) => w));
    const focused = document.activeElement && headBox.contains(document.activeElement) ? document.activeElement.getAttribute("aria-label") || document.activeElement.textContent : null;
    headBox.replaceChildren(
      el("a", { class: "btn soft round", href: "/recordings/", "aria-label": "Back to recordings" }, icon("back")),
      el("div", { class: "t" }, el("h1", null, s.title), el("p", null, el("span", { class: "full" }, sub(false)), el("span", { class: "short" }, sub(true)))),
      choosers.length ? el("div", { class: "rp-choosers" }, ...choosers) : "",
      el("span", { class: "sp" }), ...tags, ...actions.filter(Boolean));
    if (focused) { const again = [...headBox.querySelectorAll("button,a")].find((x) => (x.getAttribute("aria-label") || x.textContent) === focused); if (again) again.focus(); }
  }

  // ---- states with no player
  function stop() { run++; clearTimeout(poll); if (player) { player.destroy(); player = null; } if (frames) { frames.release(); frames = null; } document.body.classList.remove("rp-playing"); }
  function message(node) { stop(); main.replaceChildren(headBox, node); }
  const back = () => el("a", { class: "btn soft", href: "/recordings/" }, "Back to recordings");
  function failed(words) {
    message(el("div", { class: "rp-state" }, el("div", { class: "rp-card", role: "alert" }, el("h2", null, "The recording can\u2019t be opened"), el("p", null, words || "Check your connection, then try again.")),
      el("div", { class: "rp-acts" }, btn("btn primary", () => load(), null, "Try again"), back())));
  }
  // 11f. The page asks again by itself while it is being looked at.
  function notReady() {
    const n = P.notReady(d.session.cloud, (d.session.owner && d.session.owner.name) || "", d.session.mine);
    drawHead(n.tag);
    const bar = n.percent === null ? null : el("div", { class: "rp-progress", role: "progressbar", "aria-label": "Uploaded", "aria-valuemin": "0", "aria-valuemax": "100", "aria-valuenow": String(Math.round(n.percent)) }, el("span"));
    if (bar) bar.firstChild.style.width = P.clamp(n.percent, 0, 100) + "%";
    message(el("div", { class: "rp-state" }, el("div", { class: "rp-card", role: "status" }, el("h2", null, n.heading), el("p", null, n.words), bar), el("div", { class: "rp-acts" }, back())));
    const mine = run;
    poll = setTimeout(async function again() {
      if (mine !== run) return;
      if (!document.hidden && !document.querySelector("dialog[open], [role=menu]")) {
        const r = await S.api(url);
        if (mine !== run) return;
        if (r.status === 200) { d = r.body; if (d.session.hasPackage) return load(); return notReady(); }
      }
      poll = setTimeout(again, 10000);
    }, 10000);
  }

  // ---- what there is to play. A recording from before lab-web.json plays its one video, as the plain page did.
  async function ask() {
    const r = await S.api(url + "/view");
    if (r.status === 200) {
      const list = (r.body.takes || []).filter((t) => t.devices && t.devices.length);
      if (list.length) return { view: r.body, takes: list };
    } else if (r.status !== 404 || (r.body.code !== "no_view" && r.body.code !== "no_package")) return { error: r };
    const p = await S.api(url + "/preview");
    if (p.status !== 200) return { error: p };
    return { view: { takes: [], canEdit: d.session.canEdit }, takes: [{ no: 1, name: "Take 1", devices: [{ name: "", screen: { url: p.body.url, type: p.body.type } }], plain: true }] };
  }
  async function load() {
    stop();
    headBox.tag = null;
    drawHead();
    main.replaceChildren(headBox, el("div", { class: "rp-state" }, el("div", { class: "skeleton", role: "status", "aria-label": "Loading" })));
    const mine = run;
    const got = await ask();
    if (mine !== run) return;
    if (got.error) {
      if (got.error.body.code === "no_package") return notReady();
      return failed(got.error.body.error);
    }
    view = got.view; takes = got.takes;
    if (!takes.some((t) => t.no === takeNo)) { takeNo = takes[0].no; deviceAt = 0; }
    openTake();
  }

  // ---- one take on one screen
  const sources = (dev, t) => {
    const out = [];
    const add = (key, kind, m) => { if (m && m.url) out.push({ key, kind, url: m.url, offset: m.offset || 0 }); };
    add("screen", "video", dev.screen); add("camera", "video", dev.camera); add("mic", "audio", dev.mic); add("sound", "audio", dev.sound); add("room", "audio", t.controlRoom);
    return out;
  };
  const read = async (ref, again) => {
    if (!ref || !ref.url) return "";
    try {
      const r = await fetch(ref.url, { credentials: "include", cache: "no-store", signal: AbortSignal.timeout(60000) });
      if (r.status === 429 && !again) { await new Promise((ok) => setTimeout(ok, 1200)); return read(ref, true); }
      return r.ok ? await r.text() : null;
    } catch (_) { return null; }
  };
  let frames = null;

  // GET …/heat, one at a time. "Too many at once" (429) is waited out quietly; wanted() says whether anyone still cares.
  function askHeat(query, wanted) {
    const go = async () => {
      for (let n = 0; wanted(); n++) {
        let r;
        try { r = await fetch(url + "/heat?" + query, { credentials: "include", cache: "no-store", signal: AbortSignal.timeout(60000) }); } catch (_) { return { status: 0 }; }
        if (r.status !== 429 || n >= 20) return { status: r.status, body: r.ok ? await r.json().catch(() => null) : null };
        const after = Number(r.headers.get("retry-after"));
        await new Promise((ok) => setTimeout(ok, P.clamp(after > 0 ? after : 2, 1, 30) * 1000));
      }
      return null;
    };
    const next = heatTurn.then(go, go);
    heatTurn = next;
    return next;
  }

  function openTake() {
    stop();
    drawHead();
    const mine = run, t = take(), dev = device();
    const tracks = sources(dev, t);
    if (!tracks.length) return failed("This take has nothing to play.");
    document.body.classList.add("rp-playing");

    let timeline = null, extra = { notes: [], lines: [], activity: null, tasks: [], voices: [], heat: null, gaze: null, heatError: "" }, total = 0, now = 0;
    let shown = null, lastHeat = 0;
    const heat = { mode: "clicks", upTo: false, place: null, at: 0, token: 0 };

    // ---- the stage
    const stage = el("div", { class: "rp-stage" });
    const fit = el("div", { class: "rp-fit" });
    const frame = el("div", { class: "rp-frame" });
    const overlay = el("div", { class: "rp-over", hidden: true });
    const trouble = el("div", { class: "rp-trouble", role: "alert", hidden: true });

    player = window.LabPlayer(tracks, t.seconds || 0, {
      time: (s) => tick(s * 1000),
      state: () => drawPlay(),
      expired: async () => {
        const got = await ask();
        if (mine !== run || got.error) return null;
        view = got.view; takes = got.takes;
        const t2 = take(), dev2 = t2 && t2.devices[deviceAt];
        if (!dev2) return null;
        if (frames) frames.release();
        trouble.hidden = true;
        return Object.fromEntries(sources(dev2, t2).map((x) => [x.key, x.url]));
      },
      failed: (key) => {
        if (mine !== run) return;
        if (key !== player.items[0].key) return Sh.toast("Part of the sound or the camera can\u2019t play.", true);
        trouble.hidden = false;
        trouble.replaceChildren(el("b", null, "The video can\u2019t play"), el("p", null, "Check your connection, then try again."), btn("btn small white", () => { trouble.hidden = true; player.retry(); }, null, "Try again"));
      },
    });
    const media = (key) => { const i = player.find(key); return i ? i.node : null; };
    const screen = media("screen"), camera = media("camera");
    total = player.total() * 1000;

    const still = el("canvas", { class: "rp-still", role: "img", hidden: true });
    if (screen) {
      screen.setAttribute("aria-label", "Screen recording");
      screen.addEventListener("click", () => player.toggle());
      screen.addEventListener("loadedmetadata", () => { if (screen.videoWidth) stage.style.setProperty("--ar", String(screen.videoWidth / screen.videoHeight)); });
      frame.append(screen);
    } else frame.append(el("p", { class: "rp-none" }, "No screen was recorded for this take."));
    frame.append(still);
    fit.append(frame);
    stage.append(fit);

    // ---- the camera: dragged, hidden, shown again
    let pip = null, camOn = !!camera;
    const pos = { x: null, y: null };
    function placePip() {
      if (!pip || pos.x === null || !pip.offsetWidth) return;
      const W = stage.clientWidth, H2 = stage.clientHeight;
      const at = P.keepInside(pos.x * W, pos.y * H2, pip.offsetWidth, pip.offsetHeight, W, H2);
      pip.style.left = at.x + "px"; pip.style.top = at.y + "px"; pip.style.right = "auto"; pip.style.bottom = "auto";
    }
    function moveTo(x, y) {
      const W = stage.clientWidth, H2 = stage.clientHeight;
      const at = P.keepInside(x, y, pip.offsetWidth, pip.offsetHeight, W, H2);
      pos.x = at.x / W; pos.y = at.y / H2; placePip();
    }
    if (camera) {
      camera.muted = true;
      camera.setAttribute("aria-label", "Camera");
      const grip = btn("rp-tool grip", null, { "aria-label": "Move the camera. Use the arrow keys" }, icon("grip"));
      const hide = btn("rp-tool hide", () => { setCamera(false); camButton.focus(); }, { "aria-label": "Hide the camera" }, icon("x"));
      pip = el("div", { class: "rp-pip" }, camera, grip, hide);
      stage.append(pip);
      let from = null;
      pip.addEventListener("pointerdown", (e) => {
        if (e.button !== 0 || e.target.closest(".hide")) return;
        from = { x: e.clientX - pip.offsetLeft, y: e.clientY - pip.offsetTop };
        pip.setPointerCapture(e.pointerId); e.preventDefault();
      });
      pip.addEventListener("pointermove", (e) => { if (from) moveTo(e.clientX - from.x, e.clientY - from.y); });
      const done = () => { from = null; };
      pip.addEventListener("pointerup", done); pip.addEventListener("pointercancel", done);
      grip.addEventListener("keydown", (e) => {
        const by = { ArrowLeft: [-1, 0], ArrowRight: [1, 0], ArrowUp: [0, -1], ArrowDown: [0, 1] }[e.key];
        if (!by) return;
        e.preventDefault(); e.stopPropagation();
        const step = e.shiftKey ? 64 : 16;
        moveTo(pip.offsetLeft + by[0] * step, pip.offsetTop + by[1] * step);
      });
    }
    stage.append(overlay, trouble);

    // ---- the controls
    const playBtn = btn("btn primary round rp-play", () => player.toggle(), { "aria-label": "Play" }, icon("play"));
    const timeNow = el("span", null, "0:00"), timeAll = el("span", { class: "of" }, " / " + P.clock(total));
    const speed = choice("Speed", P.SPEEDS.map((r) => ({ value: r, label: P.speedWord(r) })), 1, (r) => player.setRate(r), (w) => w);
    speed.classList.add("rp-speed");
    const camButton = btn("btn white rp-cam", () => setCamera(!camOn), { "aria-pressed": "true" }, "Camera on");
    camButton.hidden = !camera;
    function setCamera(on) {
      camOn = on;
      player.setOff("camera", !on || !!shown);
      if (pip) pip.hidden = !on || !!shown;
      camButton.textContent = on ? "Camera on" : "Camera off";
      camButton.setAttribute("aria-pressed", String(on));
      camButton.classList.toggle("off", !on);
      placePip();
    }

    // Sound: each voice can be turned off. The screen video's own sound is listed once it is known to have any.
    const muted = new Set();
    const SOUNDS = [["mic", "Microphone"], ["sound", "Computer sound"], ["screen", "Computer sound"], ["room", "Control room"]];
    const hasOwnSound = () => !!screen && !player.find("sound") && (screen.webkitAudioDecodedByteCount > 0 || !!(screen.audioTracks && screen.audioTracks.length) || screen.mozHasAudio === true);
    const soundKeys = () => SOUNDS.filter(([k]) => (k === "screen" ? hasOwnSound() : player.find(k) && !player.find(k).dead));
    const soundBtn = btn("btn white rp-sound", null, { "aria-haspopup": "menu", "aria-expanded": "false" }, icon("mic"), "Sound", icon("down"));
    const soundHost = el("div", { class: "rowmenu" }, soundBtn);
    let soundMenu = null;
    const closeSound = (focus) => { if (!soundMenu) return; soundMenu.remove(); soundMenu = null; soundBtn.setAttribute("aria-expanded", "false"); if (focus) soundBtn.focus(); };
    soundBtn.addEventListener("click", () => {
      if (soundMenu) return closeSound(true);
      soundMenu = el("div", { class: "menu choicemenu", role: "menu", "aria-label": "Sound" }, ...soundKeys().map(([key, label]) => {
        const tick = el("span", { class: "tick" }, muted.has(key) ? null : icon("check"));
        const item = btn("", () => {
          if (muted.has(key)) muted.delete(key); else muted.add(key);
          player.find(key).node.muted = muted.has(key);
          item.setAttribute("aria-checked", String(!muted.has(key)));
          tick.replaceChildren(...(muted.has(key) ? [] : [icon("check")]));
        }, { role: "menuitemcheckbox", "aria-checked": String(!muted.has(key)) }, tick, el("span", { class: "ct" }, el("b", null, label)));
        return item;
      }));
      soundHost.append(soundMenu); soundBtn.setAttribute("aria-expanded", "true");
      const r = soundBtn.getBoundingClientRect(), mw = soundMenu.offsetWidth, mh = soundMenu.offsetHeight;
      Object.assign(soundMenu.style, { position: "fixed", right: "auto", left: Math.max(8, Math.min(window.innerWidth - mw - 8, r.left)) + "px", top: (r.bottom + 4 + mh > window.innerHeight - 8 && r.top - 4 - mh > 8 ? r.top - 4 - mh : r.bottom + 4) + "px" });
      soundMenu.querySelector("button").focus();
    });
    soundHost.addEventListener("keydown", (e) => {
      if (!soundMenu) return;
      const items = [...soundMenu.querySelectorAll("button")], i = items.indexOf(document.activeElement);
      if (e.key === "Escape") { e.preventDefault(); e.stopPropagation(); closeSound(true); }
      else if (e.key === "ArrowDown" || e.key === "ArrowUp") { e.preventDefault(); e.stopPropagation(); items[(i + (e.key === "ArrowDown" ? 1 : -1) + items.length) % items.length].focus(); }
      else if (e.key === "Tab") closeSound(false);
    });
    soundHost.addEventListener("focusout", (e) => { if (soundMenu && e.relatedTarget && !soundHost.contains(e.relatedTarget)) closeSound(false); });
    stage.addEventListener("pointerdown", () => closeSound(false));
    const offerSound = () => { soundHost.hidden = !soundKeys().length; };

    const left = el("div", { class: "rp-left" });
    const canFull = !!(left.requestFullscreen || left.webkitRequestFullscreen) || !!(screen && screen.webkitEnterFullscreen);
    function full() {
      const on = document.fullscreenElement || document.webkitFullscreenElement;
      if (on) return (document.exitFullscreen || document.webkitExitFullscreen).call(document);
      const go = left.requestFullscreen || left.webkitRequestFullscreen;
      if (go) go.call(left); else if (screen && screen.webkitEnterFullscreen) screen.webkitEnterFullscreen();
    }
    const fullBtn = canFull ? btn("btn white round", full, { "aria-label": "Full screen" }, icon("full")) : null;
    const lanes = el("div", { class: "rp-lanesbox" });
    const controls = el("div", { class: "rp-ctl" },
      el("div", { class: "rp-row" }, playBtn, el("span", { class: "rp-time" }, timeNow, timeAll), el("span", { class: "sp" }), speed, soundHost, camButton, fullBtn),
      lanes, ...player.items.filter((i) => i.node.tagName === "AUDIO").map((i) => i.node));
    left.append(stage, controls);

    function drawPlay() {
      playBtn.replaceChildren(icon(player.playing ? "pause" : "play"));
      playBtn.setAttribute("aria-label", player.playing ? "Pause" : "Play");
    }
    const seek = (ms) => { player.seek(ms / 1000); };
    function drawLanes() {
      timeline = window.LabTimeline({ total, tasks: extra.tasks, notes: extra.notes, voices: extra.voices, seek });
      lanes.replaceChildren(timeline.node);
      timeline.update(now);
    }

    // ---- the panel
    const grid = el("main", { class: "rp-grid nopanel" });
    const panel = window.LabPanel({
      seek, viewer: !view.canEdit, owner: !!d.session.mine,
      onClose: (closed) => grid.classList.toggle("shut", closed),
      onTab: (tab) => showHeat(tab === "heat"),
    });
    grid.append(left, panel.node);
    main.replaceChildren(headBox, grid);

    function tick(ms) {
      now = ms;
      if (!total && player.total() > 0) { total = player.total() * 1000; timeAll.textContent = " / " + P.clock(total); drawLanes(); }
      timeNow.textContent = P.clock(ms);
      if (timeline) timeline.update(ms);
      panel.update(ms, P.taskAt(extra.tasks, ms));
      if (shown && heat.upTo && Math.abs(ms - lastHeat) >= 500) drawStill();
      if (soundHost.hidden) offerSound();
    }
    offerSound();
    drawLanes();
    if (screen) screen.addEventListener("loadeddata", offerSound);

    // ---- the heatmap
    const points = () => (heat.mode === "gaze" ? extra.gaze.points : (extra.heat && extra.heat[heat.mode]) || []);
    const modes = () => P.HEAT.filter(([k]) => (k === "gaze" ? extra.gaze && extra.gaze.points.length : extra.heat && extra.heat[k].length));
    const place = () => (extra.heat && extra.heat.places.find((p) => p.id === heat.place)) || null;
    const frameAt = () => { const p = place(); return p ? p.stillMs : heat.at; };
    function pickPlace() {
      const places = extra.heat ? extra.heat.places : [];
      const at = places.find((p) => p.spans.some((s) => now >= s[0] && now < s[1])) || places[0];
      heat.place = at ? at.id : null;
    }
    function showHeat(on) {
      if (!screen) return;
      const want = on && !!modes().length;
      if (!want) {
        shown = null; still.hidden = true; overlay.hidden = true; screen.classList.remove("under"); stage.classList.remove("mapped");
        setCamera(camOn);
        return;
      }
      if (!modes().some((m) => m[0] === heat.mode)) heat.mode = modes()[0][0];
      if (!shown) { heat.at = Math.round(now / 1000) * 1000; if (!place()) pickPlace(); }
      shown = true;
      overlay.hidden = false; stage.classList.add("mapped"); setCamera(camOn);
      drawOverlay(); drawStill();
    }
    function drawOverlay() {
      const p = place();
      const seg = U.seg("What the map shows", modes().map(([value, label]) => ({ value, label: value === "gaze" ? "Gaze" : label })), heat.mode, null);
      const gazeAt = [...seg.node.children][modes().findIndex((m) => m[0] === "gaze")];
      if (gazeAt) gazeAt.append(el("span", { class: "rp-exp" }, "Experimental"));
      // The segment says its choice by being checked; the map follows the click or the arrow keys.
      const follow = () => { if (seg.value() !== heat.mode) { heat.mode = seg.value(); drawStill(); panel.redraw(); } };
      seg.node.addEventListener("click", follow);
      seg.node.addEventListener("keyup", follow);
      seg.node.classList.add("rp-modes");
      const save = btn("btn white rp-save", async (b) => {
        b.disabled = true;
        try {
          const pic = await frames.at(frameAt()), pl = place();
          const ok = await H.save(pic, shownPoints(), heat.mode, P.caption(t.name, dev.name, heat.mode, pl && pl.name), P.exportName(t.name, dev.name, heat.mode, pl && pl.name));
          if (!ok) throw new Error("save");
        } catch (_) { Sh.toast("Couldn\u2019t save the picture. Try again.", true); }
        b.disabled = false;
      }, null, "Save picture");
      overlay.replaceChildren(seg.node, el("span", { class: "sp" }), el("span", { class: "rp-badge white rp-of" }, "Picture " + (p ? "of " + p.name + " " : "") + "at " + P.clock(frameAt())), save);
    }
    const shownPoints = () => P.heatPoints(points(), place(), heat.upTo ? now : null);
    async function drawStill() {
      lastHeat = now;
      const token = ++heat.token;
      if (!frames) frames = H.frames(() => player.find("screen").url);
      try {
        const pic = await frames.at(frameAt());
        if (mine !== run || token !== heat.token || !shown) return;
        const pts = shownPoints();
        H.draw(still, pic, pts, heat.mode);
        const p = place();
        still.setAttribute("aria-label", "Heatmap of " + heat.mode + " over " + (p ? p.name : "the screen") + " at " + P.clock(frameAt()));
        still.hidden = false; screen.classList.add("under");
      } catch (_) {
        if (mine === run && token === heat.token && shown) Sh.toast("Couldn\u2019t draw the heatmap. Try again.", true);
      }
    }
    function heatTab() {
      const why = extra.heatError === "large"
        ? el("div", { class: "rp-plain", role: "status" }, el("p", null, "The map of clicks and the pointer is too large to make here."))
        : extra.heatError ? el("div", { class: "rp-plain", role: "alert" }, el("p", null, "Couldn\u2019t load the heatmap."), btn("btn small soft", () => loadHeat(), null, "Try again")) : null;
      // Gaze comes from its own file, so it is still there when the rest is not.
      if (why && !modes().length) return why;
      const h = extra.heat, box = el("div", { class: "rp-heat" }, why);
      const scope = (label, upTo) => btn("rp-chip", () => { heat.upTo = upTo; panel.redraw(); drawStill(); const b = panel.node.querySelector(".rp-heat [aria-pressed=true]"); if (b) b.focus(); }, { "aria-pressed": String(heat.upTo === upTo) }, label);
      box.append(el("div", { class: "rp-chips", role: "group", "aria-label": "How much of the recording" }, scope("Whole recording", false), scope("Up to now", true)));
      const places = h ? h.places : [];
      if (places.length) {
        box.append(el("ul", { class: "rp-rows", "aria-label": "Pages" }, ...places.map((p) => {
          const thumb = el("canvas", { class: "rp-thumb", "aria-hidden": "true", width: "160", height: "100" });
          if (screen) {
            if (!frames) frames = H.frames(() => player.find("screen").url);
            frames.at(p.stillMs).then((pic) => { thumb.height = Math.round(160 * pic.height / pic.width); thumb.getContext("2d").drawImage(pic, 0, 0, 160, thumb.height); }).catch(() => {});
          }
          const row = btn("rp-page", () => { heat.place = p.id; panel.redraw(); drawOverlay(); drawStill(); const b = panel.node.querySelector(".rp-page[aria-pressed=true]"); if (b) b.focus(); }, { "aria-pressed": String(p.id === heat.place) },
            thumb, el("span", null, el("b", null, p.name), el("small", null, p.clicks + (p.clicks === 1 ? " click" : " clicks") + " \u00b7 " + P.clock(P.stayed(p)))));
          return el("li", null, row);
        })));
        if (new Set(places.map((p) => p.name)).size < places.length) box.append(el("p", { class: "rp-plain" }, "A page scrolled far is listed again, for the part further down."));
      }
      if (heat.mode === "gaze") { const n = P.gazeNote(extra.gaze); box.append(el("p", { class: "rp-plain" + (n.warn ? " warn" : "") }, n.text)); }
      if (h && h.inputOff) box.append(el("p", { class: "rp-plain warn" }, "Clicks and the pointer were not being read for part of this recording."));
      return box;
    }

    // ---- what the take says, read once
    function fill() {
      const tabs = [];
      if (extra.notes.length) tabs.push({ id: "notes", label: "Notes", notes: extra.notes });
      if (extra.lines.length) tabs.push({ id: "transcript", label: "Transcript", lines: extra.lines });
      if (view.canEdit && extra.activity && !extra.activity.empty) tabs.push({ id: "activity", label: "Activity", activity: extra.activity });
      if (screen && (extra.heatError || modes().length)) tabs.push({ id: "heat", label: "Heatmap", node: heatTab });
      grid.classList.toggle("nopanel", !tabs.length);
      panel.set(tabs);
      panel.update(now, P.taskAt(extra.tasks, now));
    }
    async function loadHeat() {
      if (t.plain || !screen) return;
      const r = await askHeat("take=" + t.no + "&device=" + deviceAt, () => mine === run);
      if (!r || mine !== run) return;
      extra.heatError = r.status === 200 && r.body ? "" : r.status === 413 ? "large" : r.status === 404 ? "" : "failed";
      extra.heat = r.status === 200 && r.body ? P.heat(r.body) : null;
      if (extra.heat) pickPlace();
      fill();
    }
    (async () => {
      const data = dev.data || {};
      const refs = [view.notes, t.transcript, t.log, view.canEdit ? data.web : null, view.canEdit ? data.activity : null, view.canEdit ? data.events : null, data.gaze];
      const got = [];
      // Two at a time: a server holds only so many files open for one person.
      for (let i = 0; i < refs.length; i += 2) got.push(...await Promise.all(refs.slice(i, i + 2).map((x) => read(x))));
      if (mine !== run) return;
      const [notes, transcript, log, web, apps, raw, gaze] = got;
      if (got.includes(null)) Sh.toast("Some of the recording\u2019s details couldn\u2019t be loaded. Reload to try again.", true);
      extra.notes = P.notes(notes, t.name, takes.length, t.no);
      extra.lines = P.transcript(transcript, dev.name, t.devices.length);
      extra.activity = view.canEdit ? P.activity({ web, apps, raw }) : null;
      extra.gaze = P.gaze(gaze);
      extra.tasks = P.tasks(dev.tasks, total || Infinity);
      extra.voices = P.voices(extra.lines, P.events(log), total);
      drawLanes();
      // The rest of the panel does not wait for the map.
      fill();
      loadHeat();
    })();

    const resize = new ResizeObserver(() => { if (mine !== run) return resize.disconnect(); placePip(); });
    resize.observe(stage);
    if (player) { player.toggleCamera = () => setCamera(!camOn); player.full = full; }
  }

  // Space or K plays and pauses, the arrows skip five seconds, F fills the screen. A control that has the keys keeps them.
  document.addEventListener("keydown", (e) => {
    if (!player || e.defaultPrevented || e.metaKey || e.ctrlKey || e.altKey || document.querySelector("dialog[open]")) return;
    const t = e.target;
    if (t && t.closest && t.closest("input, textarea, [role=menu], [role=tablist], [role=radiogroup], [role=slider]")) return;
    const onControl = t && t.closest && t.closest("button, a");
    if ((e.key === " " && !onControl) || e.key === "k") { e.preventDefault(); player.toggle(); }
    else if (e.key === "ArrowLeft" || e.key === "ArrowRight") { e.preventDefault(); player.skip(e.key === "ArrowLeft" ? -5 : 5); }
    else if (e.key === "f" && player.full) { e.preventDefault(); player.full(); }
  });

  async function start() {
    ctx = await Sh.boot({ page: "lab", titled: true, title: "Lab recording", search: false });
    main = ctx.content;
    main.classList.add("lb-page", "rp");
    main.append(el("div", { class: "rp-state" }, el("div", { class: "skeleton", role: "status", "aria-label": "Loading" })));
    open();
  }
  async function open() {
    const r = id ? await S.api(url) : { status: 404 };
    if (r.status === 404) return main.replaceChildren(Sh.empty("video", "Recording not found", "It may have been deleted, or it is not shared with " + ctx.me.email + ".", back()));
    if (r.status !== 200) return main.replaceChildren(Sh.empty("video", "Couldn\u2019t load this recording", "Check your connection, then try again.", btn("btn primary", () => open(), null, "Try again"), back()));
    d = r.body;
    ctx.setTitle(d.session.title);
    // Only its owner still reads a deleted one (a saved link): say where it is and offer it back.
    if (d.session.trashed) {
      const restore = btn("btn primary", async () => {
        restore.disabled = true;
        const x = await S.api(url + "/restore", "POST", { cid: R.cid() });
        if (x.status === 200) location.reload(); else { restore.disabled = false; Sh.toast("Couldn\u2019t restore. Check your connection and try again.", true); }
      }, null, "Restore");
      return main.replaceChildren(Sh.empty("clock", "In Recently deleted", "\u201c" + d.session.title + "\u201d was deleted. " + R.deletesOn(d.session.purgeAt, Date.now()) + ".", restore, back()));
    }
    headBox = el("div", { class: "rp-headline" });
    if (d.session.hasPackage) await load(); else { drawHead(); notReady(); }
    const h = headBox.querySelector("h1");
    if (h) { h.tabIndex = -1; h.focus({ preventScroll: true }); }
    // Back from connecting Zoho Mail in this tab: the share dialog opens and sends again the invites that went from Greenroom's address.
    const resume = d.canShare ? R.resumeTake(sessionStorage, "lab-" + id, "share-resend", Date.now()) : null;
    if (resume) share(null, { resend: (resume.data && resume.data.people) || [] });
  }
  start();
})();
