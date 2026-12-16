// Greenroom presenter page on greenroom.onslate.in (docs/specs/stage-webrtc.md). Plain JS, no libraries.
// The page and the Mac meet through the Greenroom AppSail app (presenter code -> token, WebRTC signals over SSE), then talk
// straight over the local Wi-Fi: data channels `control`, `video`, `still`, `probe`, and one video track.
// One way to present (owner, 2026-12-16): "Present on the room screen". The presenter's laptop screen is captured with
// getDisplayMedia, played full bleed on the room display, and streamed to the Mac. Stop tells the Mac, ends the capture and goes
// back to the Ready screen without dropping the WebRTC link; "Present it again" resumes. Pure decisions are in rules.js.
"use strict";
(function () {
  // The server a code lives on (production first, then development) comes from shared/api.js, loaded here with a fresh ?t=.
  if (window.GreenroomApi) return main();
  var s = document.createElement("script"); s.src = "/shared/api.js?t=" + Date.now(); s.onload = main;
  s.onerror = function () { var a = document.getElementById("app"); if (a) a.innerHTML = '<p id="boot-msg">Couldn\u2019t load the page. Check your connection and reload.</p>'; };
  document.body.appendChild(s);
  function main() {
  const Rules = window.GreenroomRules;
  const $ = (id) => document.getElementById(id);
  const Api = window.GreenroomApi;
  // Production unless the code is only known to development (shared/api.js); set before any call with a code.
  let API = Api.PROD;
  let STAGE = API + "/api/stage";
  const useOrigin = (o) => { API = o; STAGE = o + "/api/stage"; };
  const ICE_SERVERS = [{ urls: ["stun:stun.l.google.com:19302", "stun:stun1.l.google.com:19302"] }];
  const CONNECT_TIMEOUT = 20000;
  const el = {
    chrome: $("chrome"), stage: $("stage"), chip: $("chip"), chipText: $("chipText"), orb: $("orb"), knockMark: $("knockMark"), boxes: $("boxes"),
    screens: { code: $("codeScreen"), knock: $("knock"), connect: $("connect"), ready: $("ready") },
    heads: { knock: $("knockHead"), connect: $("connectTitle"), ready: $("readyTitle") },
    codeForm: $("codeForm"), pcode: $("pcode"), codeBtn: $("codeBtn"), codeMsg: $("codeMsg"), pname: $("pname"),
    knockHead: $("knockHead"), knockAgain: $("knockAgain"), knockCancel: $("knockCancel"), knockCode: $("knockCode"), knockName: $("knockName"),
    connectTitle: $("connectTitle"), connectLine: $("connectLine"), connectAgain: $("connectAgain"), connectLeave: $("connectLeave"),
    leave: $("leaveBtn"), readyTitle: $("readyTitle"), readyLine: $("readyLine"), stoppedLine: $("stoppedLine"), safariHint: $("safariScreenHint"),
    controls: $("controls"), pill: $("pill"), pillText: $("pillText"), stop: $("stopBtn"), fs: $("fsBtn"),
    ovCard: $("ovCard"), ovTitle: $("ovTitle"), ovBody: $("ovBody"), ovQuestion: $("ovQuestion"), qText: $("qText"), qName: $("qName"),
    ovJoin: $("ovJoin"), ovScrim: $("ovScrim"), jQr: $("jQr"), jAddr: $("jAddr"), jCode: $("jCode"),
    error: $("error"), errorAgain: $("errorAgain"),
    roomBtn: $("roomBtn"), room: $("room"), roomVideo: $("roomVideo"), roomProbe: $("roomProbe"), roomGate: $("roomGate"), roomGateText: $("roomGateText"), roomPut: $("roomPut"), roomStop: $("roomStop"),
    hsStage: $("hsStage"), hsInline: $("hsInline"), hsInlineBox: $("hsInlineBox"), hsCaption: $("hsCaption"),
    check: $("check"), checkText: $("checkText"), checkLine: $("checkLine"), checkAgain: $("checkAgain"),
  };
  const BROWSER = Rules.browserOf(navigator.userAgent);
  const canFullscreen = !!(document.documentElement.requestFullscreen || document.documentElement.webkitRequestFullscreen);
  // Safari's own picker has no Share button in its top bar: you click the screen you want to share.
  el.safariHint.hidden = BROWSER !== "safari";
  const canCapture = !!(navigator.mediaDevices && navigator.mediaDevices.getDisplayMedia);
  const store = { get(k) { try { return sessionStorage.getItem(k); } catch (_) { return null; } }, set(k, v) { try { sessionStorage.setItem(k, v); } catch (_) {} }, del(k) { try { sessionStorage.removeItem(k); } catch (_) {} } };

  // ---------- state
  const reduceMotion = window.matchMedia && window.matchMedia("(prefers-reduced-motion: reduce)");
  const hs = { wanted: null, recv: null, parts: [], keys: [], urls: new Map() };   // the host's slide (see below)
  let code = "", token = "", ended = true;                  // ended: no session (before the code is accepted, or it was ended on purpose)
  let connGen = 0, retryN = 0, retryTimer = 0, connectTimer = 0, lostTimer = 0, firstJoin = null;
  let es = null, esOpen = false, pollTimer = 0, lastSeq = 0, sigQueue = Promise.resolve(), pendingIce = [], haveRemote = false;
  let pc = null, videoTx = null, chan = { control: null, video: null, still: null, probe: null }, controlOpen = false;
  let macFps = 30, chkVerdict = "";               // the Mac's frame rate ask in `caps` (60 only while its Projector is open) / the connection check's verdict (S18)
  let macStill = false, macCheck = false;         // the Mac said it takes sharp stills (S16) / answers the connection check (S17)
  let macDataVideo = false, dataVideoOK = true;   // the Mac said it can decode the data path / it said it cannot (until the page reloads)
  let mode = null;                                          // null | "room" (the laptop screen is on the room screen)
  let scr = "code", shareGen = 0, told = false;             // the screen shown; which share question is current; the Mac has been sent `hello`
  let advanceTimer = 0;
  let stream = null, presenting = false, tuneTimer = 0, lastTune = "", idleTimer = 0;
  let sf = null;                                            // the sharp-still watcher of the live picture (S16)
  // First-start timing (owner, 2026-12-15: slow connection start): ms since the code was entered, sent once as `timing`.
  const T = { t0: 0, marks: {}, sent: false, pair: "" };
  function tMark(k) { if (T.t0 && T.marks[k] == null) T.marks[k] = performance.now() - T.t0; }
  function tShare() { ["picked", "hello", "firstFrame", "config", "firstEncoded"].forEach((k) => { delete T.marks[k]; }); T.sent = false; }
  function tFlush(path) {
    if (T.sent || T.marks.firstEncoded == null) return;
    T.sent = true;
    const msg = Rules.timingMessage(T.marks, { pair: T.pair, path });
    sendControl(msg); console.info("greenroom: timing", JSON.stringify(msg.ms), T.pair, path);
  }
  function tPair() {
    if (!pc) return;
    pc.getStats().then((rep) => {
      const byId = {}; let pair = null;
      rep.forEach((r) => { byId[r.id] = r; });
      rep.forEach((r) => { if (r.type === "transport" && r.selectedCandidatePairId && byId[r.selectedCandidatePairId]) pair = byId[r.selectedCandidatePairId]; });
      if (pair) { const l = byId[pair.localCandidateId] || {}, r = byId[pair.remoteCandidateId] || {}; T.pair = (l.candidateType || "?") + "/" + (r.candidateType || "?"); }
    }).catch(() => {});
  }
  const chk = { run: 0, running: false, done: false, pingId: 0, pings: new Map(), probeId: 0, probeWait: null };   // the connection check (S17)

  // ---------- small helpers
  function showError(text) { el.error.textContent = text; el.error.hidden = !text; if (el.errorAgain) el.errorAgain.hidden = true; }
  // A button that starts work: disabled with a spinner and its own words until it ends. Safe to call twice.
  function busy(btn, on, text) {
    const t = btn.querySelector(".t");
    btn.disabled = !!on; btn.setAttribute("aria-busy", on ? "true" : "false");
    if (!t) return;
    if (on) { if (btn._t == null) btn._t = t.textContent; if (text) t.textContent = text; }
    else if (btn._t != null) { t.textContent = btn._t; btn._t = null; }
  }
  // The connection, in three places: the chip in the header, the strip on the stage, and the Connecting screen.
  function setConn(state, text) {
    el.chip.dataset.state = state; el.chipText.textContent = text;
    setPill(state, state === "live" ? "Connected" : text);
    if (scr === "connect") showConnect(state === "connecting" && retryN > 0 ? "reconnecting" : state);
  }
  function setPill(state, text) { el.pill.dataset.state = state; el.pillText.textContent = text; }
  function showConnect(state) {
    const v = Rules.connectView(state);
    el.connectTitle.textContent = v.title; el.connectLine.textContent = v.line; el.connectAgain.hidden = !v.again;
    el.orb.dataset.s = state === "live" ? "done" : state === "problem" ? "bad" : "busy";
    el.connectLeave.hidden = state === "live";
    clearTimeout(advanceTimer);
    // Connected stays on screen for a moment, steady, then the page moves on by itself.
    if (state === "live") advanceTimer = setTimeout(() => { if (scr === "connect") toReady("", false); }, 1000);
  }
  function inFullscreen() { return !!(document.fullscreenElement || document.webkitFullscreenElement); }
  // The Full screen button shows on the room picture; its words follow whether the page is full screen. Leaving full screen never
  // pauses anything (owner, 2026-12-15).
  function syncFs() {
    if (scr === "room") { el.fs.hidden = !canFullscreen; el.fs.textContent = Rules.roomFsLabel(inFullscreen()); return; }
    el.fs.textContent = Rules.ROOM.enter; el.fs.hidden = true;
  }
  function leaveFullscreen() { try { if (inFullscreen()) (document.exitFullscreen || document.webkitExitFullscreen).call(document); } catch (_) {} }
  function screen(which) {                                  // "code" | "knock" | "connect" | "ready" | "room"
    scr = which;
    if (which !== "ready") checkAbort();   // the check's filler must never compete with a share
    const onStage = which === "room";
    el.chrome.hidden = onStage; el.stage.hidden = !onStage; document.body.classList.toggle("staging", onStage);
    Object.keys(el.screens).forEach((k) => { el.screens[k].hidden = k !== which; });
    el.room.hidden = which !== "room"; el.controls.hidden = !onStage;
    el.chip.hidden = which !== "ready";   // a small dot, once connected
    const h = el.heads[which]; if (h && !onStage) { try { h.focus({ preventScroll: true }); } catch (_) {} }
    window.scrollTo(0, 0);
    hostSlideRender();
  }

  // The strip hides in full screen until the mouse moves.
  function wake() {
    el.controls.classList.remove("idle");
    clearTimeout(idleTimer);
    if (inFullscreen() && mode) idleTimer = setTimeout(() => el.controls.classList.add("idle"), 2500);
  }
  ["mousemove", "pointerdown", "keydown", "touchstart"].forEach((n) => document.addEventListener(n, wake, { passive: true }));
  document.addEventListener("fullscreenchange", () => { syncFs(); wake(); roomFullscreenChanged(); });

  // ---------- the code: six boxes (the audience page's behaviour: typing advances, paste fills all, digits only).
  // The hidden #pcode holds the joined value.
  const boxes = [];
  for (let i = 0; i < 6; i++) {
    const b = document.createElement("input");
    b.type = "text"; b.maxLength = 6; b.inputMode = "numeric"; b.autocomplete = i === 0 ? "one-time-code" : "off"; b.spellcheck = false;
    b.setAttribute("pattern", "[0-9 ]*"); b.setAttribute("autocorrect", "off");
    b.setAttribute("aria-label", "Character " + (i + 1) + " of 6");
    el.boxes.appendChild(b); boxes.push(b);
  }
  function getCode() { return boxes.map((x) => x.value).join(""); }
  function syncCode() { el.pcode.value = getCode(); boxes.forEach((x) => x.classList.toggle("has", !!x.value)); el.boxes.classList.remove("bad"); }
  function setBox(i, ch) { boxes[i].value = ch; }
  function fillBoxes(str, from) {
    const c = Rules.cleanCode(str);
    for (let k = 0; k < c.length && from + k < 6; k++) boxes[from + k].value = c[k];
    syncCode(); boxes[Math.min(from + c.length, 5)].focus();
  }
  function setCodeValue(c) { const v = Rules.cleanCode(c); boxes.forEach((x, k) => { x.value = v[k] || ""; }); syncCode(); }
  boxes.forEach((b, i) => {
    b.addEventListener("input", () => {
      const v = Rules.cleanCode(b.value); b.value = ""; codeMsg("");
      if (!v) { setBox(i, ""); syncCode(); return; }
      if (v.length === 1) setBox(i, "");
      fillBoxes(v, i);
    });
    b.addEventListener("keydown", (e) => {
      if (e.key === "Backspace" && !b.value && i > 0) { e.preventDefault(); setBox(i - 1, ""); syncCode(); boxes[i - 1].focus(); }
      else if (e.key === "ArrowLeft" && i > 0) { e.preventDefault(); boxes[i - 1].focus(); }
      else if (e.key === "ArrowRight" && i < 5) { e.preventDefault(); boxes[i + 1].focus(); }
    });
    b.addEventListener("focus", () => b.select());
    b.addEventListener("paste", (e) => {
      const t = (e.clipboardData || window.clipboardData).getData("text"); e.preventDefault();
      if (Rules.cleanCode(t).length === 6) { setCodeValue(""); fillBoxes(t, 0); } else fillBoxes(t, i);
    });
  });
  // Setting #pcode from outside (a script, autofill) fills the boxes.
  el.pcode.addEventListener("input", () => { const c = Rules.cleanCode(el.pcode.value); setCodeValue(c); codeMsg(""); });
  { const saved = store.get("gr.pcode") || ""; const fromLink = (location.hash || "").replace(/^#/, ""); setCodeValue(Rules.isCode(fromLink) ? fromLink : Rules.isCode(saved) ? saved : ""); }   // /present/#CODE comes from the home page or the team QR
  function codeMsg(text, bad) { el.codeMsg.textContent = text; el.codeMsg.className = "msg" + (bad ? " err" : ""); el.boxes.classList.toggle("bad", !!bad); }
  el.pname.value = store.get("gr.pname") || "";
  el.codeForm.addEventListener("submit", (e) => {
    e.preventDefault();
    const c = Rules.cleanCode(getCode());
    if (!Rules.isCode(c)) { codeMsg("The code has six digits.", true); boxes[Math.min(c.length, 5)].focus(); return; }
    store.set("gr.pname", Rules.cleanName(el.pname.value));
    begin(c);
  });
  // Ask to join with this code: the host sees a knock and answers Allow or Decline (docs/specs/stage-webrtc.md, S12).
  function begin(c) { Api.originFor(c).then((o) => { useOrigin(o); beginOn(c); }); }
  function beginOn(c) {
    code = c; ended = false; retryN = 0; busy(el.codeBtn, true, "Contacting Greenroom…"); codeMsg("");
    T.t0 = performance.now(); T.marks = {}; T.sent = false; T.pair = ""; tMark("entered");
    el.knockCode.textContent = Rules.groupCode(c); el.knockName.textContent = Rules.cleanName(el.pname.value) || "Your browser";
    firstJoin = (ok, message) => {
      firstJoin = null; busy(el.codeBtn, false);
      if (!ok) { ended = true; screen("code"); codeMsg(message, true); return; }
      store.set("gr.pcode", code); codeMsg(""); showError("");
      screen("connect"); setConn("connecting", "Connecting");
    };
    connect();
  }

  // ---------- the knock: waiting for the host
  let knockGen = 0, knockTimer = 0;
  function showKnock(state) {
    const v = Rules.knockView(state);
    el.knockHead.textContent = v.title; el.knockAgain.hidden = !v.again;
    el.knockCancel.textContent = v.again ? "Use a different code" : "Cancel";
    el.knockMark.classList.toggle("pulse", !v.again); el.knockMark.classList.toggle("still", v.again);
    if (v.again) { knockGen++; clearTimeout(knockTimer); busy(el.codeBtn, false); firstJoin = null; ended = true; connGen++; }
  }
  function waitForHost(gen, pendingToken) {
    const my = ++knockGen, started = Date.now();
    screen("knock"); showKnock("pending");
    const stale = () => my !== knockGen || gen !== connGen || ended;
    const again = () => { knockTimer = setTimeout(tick, 2000); };
    const tick = () => {
      if (stale()) return;
      if (Date.now() - started > Rules.KNOCK_WAIT_MS) { showKnock("expired"); return; }
      fetch(STAGE + "/" + code + "/knock?t=" + encodeURIComponent(pendingToken), { cache: "no-store" })
        .then((r) => r.json().catch(() => ({})).then((j) => ({ status: r.status, body: j })))
        .then((r) => {
          if (stale()) return;
          const state = r.status === 200 && r.body ? r.body.state : "";
          if (state === "allowed") { clearTimeout(knockTimer); knockGen++; admitted(gen, pendingToken); }
          else if (state === "declined" || state === "expired") showKnock(state);
          else if (r.status === 403 || r.status === 404) showKnock("expired");
          else again();
        }).catch(() => { if (!stale()) again(); });
    };
    tick();
  }
  function admitted(gen, t) {
    tMark("allowed");
    token = t; store.set("gr.ptoken", JSON.stringify({ code, token }));
    if (firstJoin) firstJoin(true);
    openSignals(gen); makePeer(gen);
  }
  el.knockAgain.addEventListener("click", () => { begin(code); });
  el.knockCancel.addEventListener("click", () => {
    if (el.knockCancel.dataset.home) { location.href = "/"; return; }   // a link's code that was wrong or over: the home page, not a code box
    knockGen++; clearTimeout(knockTimer); connGen++; ended = true; firstJoin = null;
    busy(el.codeBtn, false); screen("code"); codeMsg(""); boxes[0].focus();
  });
  // A reload keeps the allowed token for the visit (sessionStorage): rejoin without knocking while it is still valid.
  (function resume() {
    let kept = null;
    try { kept = JSON.parse(store.get("gr.ptoken") || "null"); } catch (_) {}
    if (!kept || !Rules.isCode(kept.code) || typeof kept.token !== "string" || !kept.token) { store.del("gr.ptoken"); return; }
    setCodeValue(kept.code); busy(el.codeBtn, true, "Reconnecting…");
    Api.originFor(kept.code).then((o) => { useOrigin(o); return fetch(STAGE + "/" + kept.code + "/knock?t=" + encodeURIComponent(kept.token), { cache: "no-store", signal: timeoutSignal(10000) }); })
      .then((r) => r.json().catch(() => ({})).then((j) => ({ status: r.status, body: j })))
      .then((r) => {
        busy(el.codeBtn, false);
        if (r.status === 200 && r.body && r.body.state === "allowed") { token = kept.token; begin(kept.code); }
        else store.del("gr.ptoken");
      }).catch(() => { busy(el.codeBtn, false); });
  })();
  el.leave.addEventListener("click", () => endSession(""));

  // ---------- signalling (AppSail)
  // Cross-origin from here to the AppSail app, so every call is a "simple" request (text/plain body, no custom headers, the
  // presenter token in ?t=): a custom header would need a CORS preflight, and AppSail's gateway answers that without CORS headers.
  function timeoutSignal(ms) { try { return AbortSignal.timeout(ms); } catch (_) { return undefined; } }
  function apiPost(path, body, withToken) {
    return fetch(STAGE + path + (withToken ? "?t=" + encodeURIComponent(withToken) : ""), { method: "POST", cache: "no-store", signal: timeoutSignal(15000), headers: { "Content-Type": "text/plain;charset=UTF-8" }, body: JSON.stringify(body) })
      .then((r) => r.json().catch(() => ({})).then((j) => ({ status: r.status, body: j })));
  }
  // One at a time and in order: the offer must reach the Mac before the first ICE candidate.
  function sendSignal(type, data) {
    const t = token, c = code;
    sigQueue = sigQueue.then(() => apiPost("/" + c + "/signal", { to: "host", type, data: data || {} }, t)).catch(() => {});
    return sigQueue;
  }
  function openSignals(gen) {
    closeSignals();
    lastSeq = 0; pendingIce = []; haveRemote = false;
    if (typeof EventSource !== "undefined") {
      es = new EventSource(STAGE + "/" + code + "/stream?role=presenter&t=" + encodeURIComponent(token));
      es.onopen = () => { esOpen = true; };
      es.onerror = () => { esOpen = false; };
      es.addEventListener("signal", (ev) => { if (gen !== connGen) return; let m; try { m = JSON.parse(ev.data); } catch (_) { return; } onSignal(m); });
    }
    // The polling fallback: runs whenever the stream is not open (and as a safety net it asks anyway every few seconds).
    let ticks = 0;
    pollTimer = setInterval(() => { if (gen !== connGen) return; if (!esOpen || ++ticks % 5 === 0) poll(gen); }, 1500);
  }
  function closeSignals() { if (es) { es.onerror = es.onopen = null; es.close(); es = null; } esOpen = false; clearInterval(pollTimer); pollTimer = 0; }
  function poll(gen) {
    fetch(STAGE + "/" + code + "/signals?role=presenter&after=" + lastSeq + "&t=" + encodeURIComponent(token), { cache: "no-store" })
      .then((r) => { if (gen !== connGen) return null; if (r.status === 403) { endSession("Another presenter took over, or this code was replaced. Type the code again."); return null; } if (r.status === 404) { endSession("That code no longer works. Type the new one from Greenroom."); return null; } return r.ok ? r.json() : null; })
      .then((j) => { if (j && gen === connGen) j.signals.forEach(onSignal); }).catch(() => {});
  }
  function onSignal(m) {
    if (!m || typeof m.seq !== "number" || m.seq <= lastSeq) return;
    lastSeq = m.seq;
    if (m.type === "answer" && pc && m.data && m.data.sdp) {
      pc.setRemoteDescription({ type: "answer", sdp: m.data.sdp }).then(() => { haveRemote = true; const q = pendingIce; pendingIce = []; q.forEach(addIce); }).catch(() => lost("The Mac's answer did not fit."));
    } else if (m.type === "ice") {
      if (!m.data || !m.data.candidate) return;
      if (haveRemote) addIce(m.data); else pendingIce.push(m.data);
    } else if (m.type === "bye") {
      endSession(Rules.byeAction(m.data).message, true);
    }
  }
  function addIce(c) { if (pc) pc.addIceCandidate(c).catch(() => {}); }

  // ---------- the connection: join, then offer
  function connect() {
    const gen = ++connGen;
    teardownPeer();
    if (firstJoin === null) setConn("connecting", retryN ? "Reconnecting…" : "Connecting");
    const join = { presenterCode: code };
    if (token) join.presenterToken = token;                // a reconnect or reload with the allowed token does not knock again
    const nm = Rules.cleanName(el.pname.value); if (nm) join.name = nm;
    apiPost("/join", join).then((r) => {
      if (gen !== connGen || ended) return;
      if (r.status === 404) { const f = firstJoin; if (f) f(false, "That code is not valid, or the host is not in Stage right now."); else endSession("That code no longer works. Ask the host for the code."); return; }
      if (r.status === 200 && r.body && r.body.knockId && r.body.presenterToken) {
        tMark("knock");
        if (firstJoin) { token = ""; waitForHost(gen, r.body.presenterToken); }
        else endSession("The host needs to let you in again. Enter the code to ask again.");
        return;
      }
      if (r.status !== 200 || !r.body || !r.body.presenterToken) {
        if (firstJoin && r.status === 429) { firstJoin(false, (r.body && r.body.error) || "Too many tries. Wait a minute, then try again."); return; }
        retryLater(gen); return;
      }
      tMark("allowed");
      token = r.body.presenterToken; store.set("gr.ptoken", JSON.stringify({ code, token }));
      if (firstJoin) firstJoin(true);
      openSignals(gen);
      makePeer(gen);
    }).catch(() => { if (gen !== connGen || ended) return; if (firstJoin) firstJoin(false, "Could not reach Greenroom. Check your internet connection, then press Ask to present again."); else retryLater(gen); });
  }
  function retryLater(gen) {
    if (ended || gen !== connGen) return;
    clearTimeout(retryTimer);
    // On the first connection one failed try is already a problem to show (with Try again); later ones get three.
    const problem = retryN >= 3 || (scr === "connect" && retryN >= 1);
    setConn(problem ? "problem" : "connecting", problem ? "Can’t reach the Mac" : "Reconnecting…");
    retryTimer = setTimeout(() => { if (!ended) connect(); }, Rules.backoff(retryN++));
  }
  function lost(why) {
    if (ended) return;
    const gen = connGen;
    clearTimeout(connectTimer); clearTimeout(lostTimer);
    controlOpen = false; hostSlideDrop();
    retryLater(gen);
    if (why) console.info("greenroom: reconnecting:", why);
  }
  function teardownPeer() {
    clearTimeout(connectTimer); clearTimeout(lostTimer); closeSignals();
    controlOpen = false; hostSlideDrop();
    dvStop(); stillStop(); macDataVideo = false; macStill = false; macCheck = false; macFps = 30; chkVerdict = ""; checkReset();
    const old = pc; pc = null; videoTx = null; haveRemote = false; pendingIce = [];
    Object.keys(chan).forEach((k) => { const c = chan[k]; chan[k] = null; if (c) { c.onopen = c.onclose = c.onmessage = c.onerror = null; try { c.close(); } catch (_) {} } });
    if (old) { old.onicecandidate = old.onconnectionstatechange = null; try { old.close(); } catch (_) {} }
  }
  function makePeer(gen) {
    const conn = new RTCPeerConnection({ iceServers: ICE_SERVERS });
    pc = conn;
    chan.control = conn.createDataChannel("control", { ordered: true });
    chan.video = conn.createDataChannel("video", { ordered: true });   // steady H.264 (S15); an older Mac ignores it
    chan.still = conn.createDataChannel("still", { ordered: true });   // sharp stills when the picture stops moving (S16)
    chan.probe = conn.createDataChannel("probe", { ordered: true });   // filler for the connection check (S17)
    chan.video.binaryType = "arraybuffer"; chan.still.binaryType = "arraybuffer"; chan.probe.binaryType = "arraybuffer";
    chan.video.onmessage = (ev) => { if (gen === connGen && typeof ev.data === "string") onVideoControl(ev.data); };
    chan.still.onmessage = (ev) => { if (gen === connGen && typeof ev.data === "string") onStillControl(ev.data); };
    // The first offer already carries a send-only video line, with no picture yet: the room-screen click later puts the shared
    // screen on it (replaceTrack), so nothing has to be negotiated again and nothing reaches the Mac before that click.
    if (canCapture) {
      videoTx = conn.addTransceiver("video", { direction: "sendonly" });
      try {
        const caps = RTCRtpSender.getCapabilities("video");
        if (caps && videoTx.setCodecPreferences) {
          const h264 = caps.codecs.filter((c) => /h264/i.test(c.mimeType)), rest = caps.codecs.filter((c) => !/h264/i.test(c.mimeType));
          if (h264.length) videoTx.setCodecPreferences(h264.concat(rest));
        }
      } catch (_) {}
    }
    conn.onicecandidate = (e) => { if (e.candidate && gen === connGen) sendSignal("ice", e.candidate.toJSON()); };
    conn.onconnectionstatechange = () => {
      if (gen !== connGen) return;
      const s = conn.connectionState;
      clearTimeout(lostTimer);
      if (s === "connected") { tMark("ice"); tPair(); }
      if (s === "failed" || s === "closed") lost("peer " + s);
      else if (s === "disconnected") lostTimer = setTimeout(() => { if (gen === connGen && conn.connectionState === "disconnected") lost("peer disconnected"); }, 4000);
    };
    const c = chan.control;
    c.onopen = () => { if (gen === connGen) onControlOpen(); };
    c.onclose = () => { if (gen === connGen && controlOpen) lost("control closed"); };
    c.onmessage = (ev) => { if (gen !== connGen) return; if (typeof ev.data === "string") onControl(ev.data); else hostSlideChunk(ev.data); };
    chan.control.binaryType = "arraybuffer";   // the host's slide arrives in chunks on `control` (an older page ignores them)
    connectTimer = setTimeout(() => { if (gen === connGen && !controlOpen) lost("no answer from the Mac"); }, CONNECT_TIMEOUT);
    conn.createOffer().then((offer) => conn.setLocalDescription(offer)).then(() => {
      if (gen !== connGen) return;
      sendSignal("offer", { type: "offer", sdp: conn.localDescription.sdp });
    }).catch(() => lost("could not make an offer"));
  }
  function onControlOpen() {
    clearTimeout(connectTimer);
    controlOpen = true; retryN = 0; tMark("channels");
    setConn("live", "Connected to Greenroom");
    sendControl(Rules.hostSlideFeatures());   // the Mac sends the host's slide only to a page that says it can show it
    if (mode === "room") applyStream();       // after a reconnect, the same shared screen keeps going
  }
  // Every hello and stop is followed by `{"type":"share","kind":...}` so the Mac knows who must draw the question and join cards
  // (stage-webrtc.md: the share message; here `roomScreen`, then `none` after a stop). It rides on the hello, so it is also sent
  // again after every reconnect.
  function sendControl(obj) {
    const c = chan.control; if (!(c && c.readyState === "open")) return false;
    c.send(JSON.stringify(obj));
    const kind = Rules.shareKindFor(obj, mode);
    if (kind) c.send(JSON.stringify({ type: "share", kind }));
    return true;
  }
  function onControl(text) {
    let m; try { m = JSON.parse(text); } catch (_) { return; }
    if (m.type === "caps") {
      macDataVideo = !!m.videoData; macStill = !!m.still; macCheck = !!m.check;
      const before = targetFps(); macFps = (m.fps | 0) >= 60 ? 60 : 30; if (targetFps() !== before) fpsChanged(before);   // live: the Projector opened or closed
      if (macDataVideo && mode && presenting && stream && !dv) startVideo();
      checkMaybe();
    }
    else if (m.type === "pong") { const f = chk.pings.get(m.id | 0); if (f) { chk.pings.delete(m.id | 0); f(); } }
    else if (m.type === "probeResult") { const w = chk.probeWait; if (w && w.id === (m.id | 0)) { chk.probeWait = null; w.res(m); } }
    else if (m.type === "overlay") setOverlay(m.kind, m.card);
    else if (m.type === "hostslide" || m.type === "hostslideData") hostSlideControl(m);
    else if (m.type === "error") {
      if (mode) roomSay(String(m.message || "The Mac reported a problem."), true);
      else showError(String(m.message || "The Mac reported a problem."));
    }
  }

  function byeNow() {
    try { fetch(STAGE + "/" + code + "/signal?t=" + encodeURIComponent(token), { method: "POST", keepalive: true, headers: { "Content-Type": "text/plain;charset=UTF-8" }, body: JSON.stringify({ to: "host", type: "bye", data: {} }) }).catch(() => {}); } catch (_) {}
  }

  // The session is over for good (the Mac or another presenter ended it, or the code died): back to the code screen.
  function endSession(message, quiet) {
    ended = true; connGen++; clearTimeout(retryTimer);
    if (!quiet && token && code) { byeNow(); }
    teardownPeer(); token = ""; store.del("gr.ptoken");
    resetPresenting();
    busy(el.codeBtn, false); screen("code"); codeMsg(message || "", !!message); showError("");
  }

  // The top layer: cards the Mac pushes over the slides (or the framed page); a null card clears that kind. Text only,
  // never HTML. Kinds are independent: a question and the join card can both be up. The look is present.css.
  function setShown(node, on) {
    clearTimeout(node._hideTimer);
    if (on) { node.hidden = false; void node.offsetWidth; node.classList.add("show"); }
    else {
      node.classList.remove("show");
      const wait = reduceMotion && reduceMotion.matches ? 0 : 280;
      node._hideTimer = setTimeout(() => { node.hidden = true; }, wait);
    }
  }
  const cardsUp = { question: false, join: false };
  function setOverlay(kind, card) {
    if (kind in cardsUp) { cardsUp[kind] = !!card; setShown(el.ovScrim, Rules.dims(cardsUp)); }
    if (kind === "question") {
      if (card) { el.qText.textContent = String(card.text || ""); el.qName.textContent = String(card.name || ""); }
      setShown(el.ovQuestion, !!card);
    } else if (kind === "join") {
      if (card) {
        el.jAddr.textContent = String(card.address || ""); el.jCode.textContent = Rules.groupCode(card.code || "");
        const qr = String(card.qr || "");
        if (qr.indexOf("data:image/png;base64,") === 0) el.jQr.src = qr; else el.jQr.removeAttribute("src");
      }
      setShown(el.ovJoin, !!card);
    } else {
      if (card) { el.ovTitle.textContent = String(card.title || ""); el.ovTitle.hidden = !card.title; el.ovBody.textContent = String(card.body || ""); }
      setShown(el.ovCard, !!card);
    }
  }
  // ---------- The host's slide (stage-webrtc.md "The host's slide"): the Mac has one of its own slides on air. It shows full bleed above
  // the room picture (below the cards), or, on the Ready screen, small inside the page with one line. Pictures
  // arrive on `control`, once each (kept by id: a few); the newest wish wins and a half-sent older picture never shows.
  function hostSlideDrop() { hs.wanted = null; hs.recv = null; hs.parts = []; hostSlideRender(); }
  function hostSlideControl(m) {
    const h = Rules.hostSlideMessage(m);
    if (!h) return;
    if (h.kind === "clear") { hostSlideDrop(); return; }
    if (h.kind === "show") {
      hs.wanted = h.id;
      if (!Rules.hostSlideKeepsReceiving(hs.recv, h.id)) { hs.recv = null; hs.parts = []; }   // the Mac cut the older picture short
      if (hs.urls.has(h.id)) hs.keys = Rules.hostSlideCache(hs.keys, h.id).keys;
      else if (Rules.hostSlideNeeds(h.id, hs.keys, hs.recv && hs.recv.id)) sendControl(Rules.hostSlideAsk(h.id));
      hostSlideRender(); return;
    }
    hs.recv = Rules.hostSlideBegin(h); hs.parts = [];   // a picture half sent before is dropped here
  }
  function hostSlideChunk(buf) {
    const r = Rules.hostSlideChunk(hs.recv, buf.byteLength || 0);
    if (!hs.recv) return;
    if (r.bad) { hs.recv = null; hs.parts = []; return; }
    hs.parts.push(buf);
    const got = hs.recv; hs.recv = r.recv;
    if (!r.done) return;
    const url = URL.createObjectURL(new Blob(hs.parts, { type: got.mime }));
    hs.parts = []; hs.recv = null;
    const c = Rules.hostSlideCache(hs.keys, got.id); hs.keys = c.keys;
    c.evict.forEach((k) => { const u = hs.urls.get(k); if (u && !el.hsStage.querySelector('img[src="' + u + '"]') && !el.hsInlineBox.querySelector('img[src="' + u + '"]')) URL.revokeObjectURL(u); hs.urls.delete(k); });
    hs.urls.set(got.id, url);
    if (Rules.hostSlideShows(hs.wanted, got.id)) hostSlideRender();
  }
  // One picture on one box: a new one fades in over the one before (a plain swap with reduced motion); none fades the box out.
  function hostSlidePaint(box, id, url) {
    const ms = Rules.hostSlideFade(!!(reduceMotion && reduceMotion.matches));
    clearTimeout(box._t);
    if (!url) {
      if (box.hidden) return;
      box._id = null;
      box.querySelectorAll("img").forEach((i) => { i.style.opacity = "0"; });
      box._t = setTimeout(() => { box.textContent = ""; box.hidden = true; }, ms);
      return;
    }
    if (box._id === id && !box.hidden) return;
    box._id = id; box.hidden = false;
    const img = document.createElement("img");
    img.alt = ""; img.draggable = false; img.src = url;
    img.style.transition = ms ? "opacity " + ms + "ms ease" : "none";
    const old = Array.from(box.querySelectorAll("img"));
    box.appendChild(img); void img.offsetWidth; img.style.opacity = "1";
    box._t = setTimeout(() => old.forEach((i) => i.remove()), ms);
  }
  function hostSlideRender() {
    const place = Rules.hostSlidePlace(scr), id = hs.wanted, url = id && hs.urls.get(id) || null;
    hostSlidePaint(el.hsStage, id, place === "stage" ? url : null);
    hostSlidePaint(el.hsInlineBox, id, place === "inline" ? url : null);
    el.hsInline.hidden = !(place === "inline" && url);
    el.hsCaption.textContent = Rules.HOST_SLIDE.caption;
  }
  function clearOverlays() { setOverlay("card", null); setOverlay("question", null); setOverlay("join", null); }

  // ---------- leaving a presentation
  // Everything on the stage goes quiet: no capture, no full screen, no cards.
  function clearStage() {
    presenting = false; clearInterval(tuneTimer); clearInterval(statsTimer); clearTimeout(idleTimer);
    stopCapture();
    leaveFullscreen();
    clearOverlays();
  }
  // The end of the session: forget everything.
  function resetPresenting() {
    shareGen++; mode = null; told = false;
    clearStage();
    updateReady(false);
  }

  // ---------- Stop and Present it again
  // Stop is a real stop, and the WebRTC link is kept: the Mac is told {"type":"stop"} on `control` first (it draws its own
  // "stopped" card, S13.5), then the capture ends, full screen is left, and the page is back at Ready to present. Dropping the
  // link (the old bye and rejoin) cost seconds and a fresh offer for nothing: presenting again would need Connected again, and a
  // bye cannot be told apart from leaving.
  // `failed`: a message instead of a stop (the share was refused): nothing was being shown, so there is no "stopped" line.
  function stopPresenting(message, failed) {
    if (mode === null && !told && !message && !failed) return;
    if (told) sendControl({ type: "stop" });
    const had = told || mode !== null;
    shareGen++; mode = null; told = false;
    clearStage();
    toReady(message || "", had && !failed);
  }
  function toReady(message, stopped) {
    clearTimeout(advanceTimer);
    screen("ready"); showError(message || "");
    updateReady(stopped);
    checkMaybe();
  }
  // The Ready screen's words: the button, or (a phone or tablet, which cannot capture a screen) only the plain reason.
  function updateReady(stopped) {
    busy(el.roomBtn, false);
    const v = Rules.readyView(canCapture, stopped);
    el.readyTitle.textContent = v.title; el.readyLine.textContent = v.line;
    el.roomBtn.hidden = !v.button; if (v.button) el.roomBtn.querySelector(".t").textContent = v.button;
    el.stoppedLine.textContent = v.note; el.stoppedLine.hidden = !v.note;
    el.safariHint.hidden = !v.button || BROWSER !== "safari";
  }
  el.stop.addEventListener("click", () => stopPresenting(""));
  el.connectAgain.addEventListener("click", () => { retryN = 0; clearTimeout(retryTimer); setConn("connecting", "Connecting"); connect(); });
  el.connectLeave.addEventListener("click", () => endSession(""));
  el.fs.addEventListener("click", () => { if (inFullscreen()) leaveFullscreen(); else putOnRoom(); });
  // A file dropped off the page must not navigate away from it (and end the session).
  window.addEventListener("dragover", (e) => e.preventDefault());
  window.addEventListener("drop", (e) => e.preventDefault());

  // The shared screen goes onto the send-only video line, once the Mac is there. Runs again after a reconnect (the same shared
  // screen keeps going).
  function applyStream() {
    if (mode !== "room" || !presenting || !stream) return;
    if (!controlOpen || !videoTx) { setPill("connecting", "Connecting…"); return; }
    sendControl({ type: "hello", mode: "stream" }); told = true; tMark("hello");
    const track = stream.getVideoTracks()[0];
    if (!track || track.readyState !== "live") { stopPresenting("Sharing stopped. Present again to share it.", true); return; }
    try { track.contentHint = Rules.CONTENT_HINT; } catch (_) {}   // the room-screen capture ends here
    if (dv && dv.track === track && dv.channel === chan.video && !dv.stopped) return;   // already sending it
    startVideo();
  }
  // Which path carries the picture: steady H.264 over the "video" data channel when this browser can encode it and the Mac can
  // decode it, else the media track as before. Only one at a time.
  function startVideo() {
    const track = stream && stream.getVideoTracks()[0]; if (!track) return;
    dvStop();
    const env = { videoEncoder: typeof VideoEncoder !== "undefined", videoFrame: typeof VideoFrame !== "undefined", trackProcessor: typeof MediaStreamTrackProcessor !== "undefined", videoElement: typeof HTMLVideoElement !== "undefined" };
    const src = Rules.frameSource(env), ch = chan.video;
    if (src && macDataVideo && dataVideoOK && ch && ch.readyState === "open") dvStart(track, src, ch); else useTrack(track);
  }
  function useTrack(track) {
    dvStop(); stillStop(); clearInterval(statsTimer);
    sendControl({ type: "video", path: "track" });
    videoTx.sender.replaceTrack(track).then(() => { tMark("firstEncoded"); tFlush("track"); tune(true); clearInterval(tuneTimer); tuneTimer = setInterval(() => tune(false), 2000); startStats(); stillWatchTrack(track); setPill("live", "Streaming"); })
      .catch(() => { setPill("problem", "Could not send the picture"); });
  }
  // The Mac asks for a key frame, or says it cannot decode this stream (then the track path takes over for this page load).
  function onVideoControl(text) {
    let m; try { m = JSON.parse(text); } catch (_) { return; }
    if (m.type === "keyframe" && dv) dv.forceKey = true;
    else if (m.type === "unusable") { dataVideoOK = false; console.info("greenroom: the Mac cannot decode the data video; using the track"); if (dv) dvFail("the Mac cannot decode it"); }
  }

  // ---------- S18: 60 fps only while the Mac's Projector wants it
  function targetFps() { return Rules.targetFps(macFps, chkVerdict); }
  // The target changed (the Mac's `caps`, or the connection verdict): the steady encoder moves along the ladder at once, the
  // capture follows (a lower rate is not captured for nothing), and the track fallback is tuned again.
  function fpsChanged(before) {
    const now = targetFps();
    console.info("greenroom: frame rate target", before, "->", now);
    if (dv) { dv.step = Rules.stepAfterTarget(dv.step, before, now); dv.forceKey = true; dvApplyStep(dv); }
    const track = stream && stream.getVideoTracks()[0];
    // the size asks stay (applyConstraints replaces the whole set: a frame rate alone would drop them and the browser may hand over a smaller picture)
    if (track && track.applyConstraints) track.applyConstraints(Rules.captureVideo({ frameRate: { ideal: now, max: now } })).catch(() => {});
    tune(true);
  }

  // ---------- steady video over the data link (S15): WebCodecs H.264 at a fixed bitrate, ordered and reliable
  let dv = null, encFrom = 0;   // encFrom: the first encoder settings worth trying (earlier ones gave no picture on this page load)
  function dvStart(track, source, channel) {
    stillStop();
    const d = dv = { track, channel, source, stopped: false, step: Rules.startStep(targetFps()), st: { backedSince: 0, calmSince: 0 }, seq: 0, enc: null, cfg: null, size: null, srcSize: "", configuring: false,
      forceKey: true, lastKeyAt: 0, lastFeedAt: 0, lastConfig: null, last: null, lastAt: 0, sawFrame: false, reader: null, video: null, vfc: 0, canvas: null, ctx: null, timer: 0, houseTimer: 0, frames: 0, bytes: 0, backedNow: false, codec: "", announced: false, tries: 0, cfgAt: 0, silentTimer: 0 };
    d.timer = setTimeout(() => { if (dv === d && !d.cfg) dvFail("no picture from the capture"); }, 4000);
    d.houseTimer = setInterval(() => {
      if (dv !== d) return;
      // A still screen sends no frames: a key frame (asked for, or due) is made from the kept picture instead of waiting.
      if (d.last && d.enc && d.enc.state === "configured" && !d.configuring && performance.now() - d.lastAt >= 250 && Rules.keyDue(d.forceKey, d.lastKeyAt, performance.now())) encodeKept(d);
      const r = Rules.stepDecision(d.st, channel.bufferedAmount, performance.now(), d.step, Rules.startStep(targetFps()));
      d.st = r.state; d.backedNow = channel.bufferedAmount > Rules.VIDEO.BUFFER_LIMIT;
      if (r.move === "down" || r.move === "up") { d.step += r.move === "down" ? 1 : -1; d.forceKey = true; console.info("greenroom: video step", d.step); dvApplyStep(d); }
    }, 250);
    setPill("live", "Streaming");
    const feedFrame = (f) => dvFrame(d, f);
    if (source === "processor") {
      try {
        d.reader = new MediaStreamTrackProcessor({ track }).readable.getReader();
        (async () => { for (;;) { const r = await d.reader.read().catch(() => ({ done: true })); if (r.done || !r.value) break; if (d.stopped) { r.value.close(); break; } feedFrame(r.value); } })();
      } catch (_) { dvFail("no frames from the capture"); }
    } else {
      const v = d.video = document.createElement("video");
      v.muted = true; v.playsInline = true; v.srcObject = new MediaStream([track]);
      // Full-size and off screen, not 2 px: Safari may size the capture to the element that shows it (2026-12-16: 640x412 from a 1496x966 screen).
      v.style.cssText = "position:fixed;left:-99999px;top:0;width:1920px;height:1080px;opacity:0;pointer-events:none";
      document.body.appendChild(v);
      const hasVfc = "requestVideoFrameCallback" in v;
      const tick = () => {
        if (d.stopped) return;
        schedule();
        if (v.videoWidth > 0 && v.readyState >= 2) { try { feedFrame(new VideoFrame(v, { timestamp: Math.round(performance.now() * 1000) })); } catch (_) {} }
      };
      const schedule = () => { if (hasVfc) d.vfc = v.requestVideoFrameCallback(tick); else d.vfc = requestAnimationFrame(tick); };
      v.play().then(schedule).catch(() => dvFail("the capture would not play"));
    }
  }
  function dvFrame(d, frame) {
    try {
      if (d.stopped || dv !== d) return;
      if (!d.sawFrame) { d.sawFrame = true; tMark("firstFrame"); }
      stillObserve(frame, frame.displayWidth, frame.displayHeight);
      keepFrame(d, frame);
      dvEncode(d, frame, false);
    } catch (e) { dvFail("encode failed: " + (e && e.message)); } finally { frame.close(); }
  }
  // The newest captured frame is kept (a clone), so a key frame can be made at once when the screen is still: a capture of a
  // still window sends no frames for seconds, and the Mac's key frame request (or the 2 s key) would wait for the next one.
  function keepFrame(d, frame) {
    try { const c = frame.clone(); if (d.last) d.last.close(); d.last = c; d.lastAt = performance.now(); } catch (_) {}
  }
  // Encodes the kept frame as a key frame now (a fresh timestamp; the picture is the same).
  function encodeKept(d) {
    if (!d.last || d.stopped || dv !== d) return;
    let f = null;
    try { f = new VideoFrame(d.last, { timestamp: Math.round(performance.now() * 1000) }); dvEncode(d, f, true); }
    catch (e) { dvFail("encode failed: " + (e && e.message)); } finally { if (f) f.close(); }
  }
  // Does not close `frame` (the caller does). `force`: a key frame for the kept picture, whatever the frame rate.
  function dvEncode(d, frame, force) {
    const now = performance.now(), l = Rules.videoStep(d.step);
    const key = force || Rules.keyDue(d.forceKey, d.lastKeyAt, now);
    if (!d.configuring && (!d.enc || d.srcSize !== frame.displayWidth + "x" + frame.displayHeight)) { dvConfigure(d, frame.displayWidth, frame.displayHeight); return; }
    if (!d.enc || d.configuring || d.enc.state !== "configured") return;
    if (!Rules.frameDue(d.lastFeedAt, now, l.fps) && !key) return;
    if (Rules.feedAction({ key, buffered: d.channel.bufferedAmount }) === "skip") return;
    if (d.enc.encodeQueueSize > 4 && !key) return;
    let input = frame;
    if (d.size.w !== frame.displayWidth || d.size.h !== frame.displayHeight) {   // a smaller step: drawn smaller first
      if (!d.canvas || d.canvas.width !== d.size.w || d.canvas.height !== d.size.h) { d.canvas = document.createElement("canvas"); d.canvas.width = d.size.w; d.canvas.height = d.size.h; d.ctx = d.canvas.getContext("2d", { alpha: false }); }
      d.ctx.drawImage(frame, 0, 0, d.size.w, d.size.h);
      input = new VideoFrame(d.canvas, { timestamp: frame.timestamp });
    }
    d.lastFeedAt = now; if (key) { d.forceKey = false; d.lastKeyAt = now; }
    try { d.enc.encode(input, { keyFrame: key }); } finally { if (input !== frame) input.close(); }
  }
  // What the browser really captured (the track's settings and the frames seen) against what the encoder was set to.
  function captureNow(d) {
    const track = d && d.track || (stream && stream.getVideoTracks()[0]), st = track && track.getSettings ? track.getSettings() : {};
    const fw = d && d.srcSize ? parseInt(d.srcSize, 10) : 0, fh = d && d.srcSize ? parseInt(d.srcSize.split("x")[1], 10) : 0;
    return { w: st.width || 0, h: st.height || 0, fps: st.frameRate || 0, surface: st.displaySurface || "", frameW: fw || st.width || 0, frameH: fh || st.height || 0 };
  }
  // A capture that is small is shown small: the Mac's card says so (from `stats`); a whole screen that arrives well under the
  // screen's size is asked for at full size again.
  function smallCheck(d) { regrabCheck(captureNow(d)); }
  // A whole screen that arrives well under the screen's size: ask for full size again (a couple of times, then quietly stop).
  // The encoder follows by itself: a frame of a new size is a new configuration (dvEncode), so no frame is lost to the old one.
  let regrabTries = 0, regrabAt = 0;
  function regrabCheck(cap) {
    const track = stream && stream.getVideoTracks()[0];
    if (!track || !track.applyConstraints) return;
    const act = Rules.regrab({ surface: cap.surface, capW: cap.frameW, capH: cap.frameH, screenW: window.screen.width, screenH: window.screen.height, dpr: window.devicePixelRatio || 1, tries: regrabTries });
    if (act.action === "ok") { regrabTries = 0; return; }
    if (act.action !== "ask" || performance.now() - regrabAt < Rules.REGRAB_WAIT_MS) return;
    regrabTries++; regrabAt = performance.now();
    console.info("greenroom: the screen capture is small (" + cap.frameW + "x" + cap.frameH + "); asking for " + act.size.w + "x" + act.size.h, "try", regrabTries);
    track.applyConstraints(Rules.regrabConstraints(act.size, targetFps())).catch(() => {});
  }
  async function dvConfigure(d, srcW, srcH) {
    d.configuring = true; d.srcSize = srcW + "x" + srcH;
    try {
      const l = Rules.videoStep(d.step), size = Rules.fitSize(srcW, srcH, l.scale);
      if (!size) throw new Error("no size");
      const bitrate = Rules.videoBitrate(size.w, size.h, d.step);
      let cfg = null;
      const list = Rules.encoderConfigs(size.w, size.h, bitrate, l.fps);   // sharp text first (variable bitrate, quality latency), then plainer
      for (let i = encFrom; i < list.length; i++) {
        try { const r = await VideoEncoder.isConfigSupported(list[i]); if (r && r.supported) { cfg = list[i]; d.cfgAt = i; break; } } catch (_) {}
      }
      if (d.stopped || dv !== d) return;
      if (!cfg) throw new Error("no H.264 encoder");
      if (d.enc) { try { d.enc.close(); } catch (_) {} }
      d.enc = new VideoEncoder({
        output: (chunk, meta) => dvOutput(d, chunk, meta),
        error: (e) => dvFail("encoder error " + (e && e.message)),
      });
      d.enc.configure(cfg); d.cfg = cfg; d.size = size; d.codec = cfg.codec + " " + cfg.hardwareAcceleration; d.forceKey = true; d.lastConfig = null;
      tMark("config");
      console.info("greenroom: data video", size.w + "x" + size.h, "from capture", srcW + "x" + srcH, Math.round(bitrate / 1000) + " kbps", cfg.codec, cfg.hardwareAcceleration, cfg.latencyMode, cfg.bitrateMode, JSON.stringify(captureNow(d)));
      smallCheck(d);
      // The frame that made us configure is not thrown away: a still screen may not send another for seconds.
      d.configuring = false;
      watchSilent(d);
      if (d.last) encodeKept(d);
    } catch (e) { dvFail((e && e.message) || "could not set up the encoder"); }
    finally { d.configuring = false; }
  }
  // Set up, fed, and nothing comes out (no error either): the next settings, then the media track. The room must get a picture.
  function watchSilent(d) {
    clearTimeout(d.silentTimer);
    if (d.announced) return;
    d.silentTimer = setTimeout(() => {
      if (dv !== d || d.stopped || d.announced) return;
      d.tries++;
      console.info("greenroom: the encoder gave no picture", d.codec, d.cfg && d.cfg.latencyMode, "try", d.tries);
      if (Rules.silentEncoder(d.tries) === "track") { dvFail("the encoder gave no picture"); return; }
      encFrom = d.cfgAt + 1;
      const at = d.srcSize.split("x");
      if (!d.configuring && at.length === 2) dvConfigure(d, +at[0], +at[1]);
    }, Rules.SILENT_MS);
  }
  function dvApplyStep(d) {      // frame rate is the feed's; bitrate changes in place; a new size is a new configuration
    const l = Rules.videoStep(d.step), size = d.size && Rules.fitSize(parseInt(d.srcSize, 10), parseInt(d.srcSize.split("x")[1], 10), l.scale);
    if (!size || !d.cfg) return;
    if (size.w !== d.size.w || size.h !== d.size.h) { d.srcSize = ""; return; }   // the next frame reconfigures
    try { if (d.enc.state === "configured") { d.cfg = Object.assign({}, d.cfg, { bitrate: Rules.videoBitrate(size.w, size.h, d.step), framerate: l.fps }); d.enc.configure(d.cfg); } } catch (_) {}
  }
  function dvOutput(d, chunk, meta) {
    if (d.stopped || dv !== d || d.channel.readyState !== "open") return;
    const key = chunk.type === "key";
    if (meta && meta.decoderConfig && meta.decoderConfig.description) {
      const x = meta.decoderConfig.description, u8 = new Uint8Array(x.buffer ? x.buffer.slice(x.byteOffset, x.byteOffset + x.byteLength) : x);
      let b = ""; for (let i = 0; i < u8.length; i++) b += String.fromCharCode(u8[i]);
      d.lastConfig = JSON.stringify({ type: "config", codec: d.cfg.codec, width: d.cfg.width, height: d.cfg.height, description: btoa(b) });
    }
    if (!d.lastConfig) return;   // a delta before any config cannot be decoded; the encoder starts with a key frame
    if (!d.announced) { d.announced = true; tMark("firstEncoded"); sendControl({ type: "video", path: "data", codec: d.cfg.codec, w: d.cfg.width, h: d.cfg.height }); startStats(); tFlush("data"); }
    const data = new Uint8Array(chunk.byteLength); chunk.copyTo(data);
    try {
      if (key) d.channel.send(d.lastConfig);   // the config always precedes a key frame (the Mac keeps its decoder when it is unchanged)
      Rules.videoChunks(d.seq++ >>> 0, key, Math.round(chunk.timestamp), data).forEach((m) => d.channel.send(m));
    } catch (e) { dvFail("send failed: " + (e && e.message)); return; }
    d.frames++; d.bytes += data.byteLength;
  }
  function dvStop() {
    const d = dv; if (!d) return; dv = null; d.stopped = true;
    clearTimeout(d.timer); clearTimeout(d.silentTimer); clearInterval(d.houseTimer);
    try { if (d.reader) d.reader.cancel().catch(() => {}); } catch (_) {}
    if (d.video) { try { if (d.video.cancelVideoFrameCallback && d.vfc) d.video.cancelVideoFrameCallback(d.vfc); else cancelAnimationFrame(d.vfc); d.video.pause(); d.video.srcObject = null; d.video.remove(); } catch (_) {} }
    try { if (d.enc && d.enc.state !== "closed") d.enc.close(); } catch (_) {}
    try { if (d.last) d.last.close(); d.last = null; } catch (_) {}
  }
  // Anything wrong with the data path: this page load goes on with the media track instead.
  function dvFail(why) {
    console.info("greenroom: data video failed, using the track:", why);
    const d = dv; if (!d) return;
    const track = d.track; dvStop(); dataVideoOK = false;
    if (stream && presenting && track && track.readyState === "live") useTrack(track);
  }
  function shareFailure(err, again) {
    return Rules.shareFailureText(err, again);   // "" when the person only cancelled the picker: no error
  }
  // Present on the room screen (owner, 2026-12-15): the whole laptop screen, asked for straight from the click (nothing awaited
  // before getDisplayMedia: browsers only allow it from a user click, and the host's Allow comes seconds later). The SAME capture
  // plays full bleed in this page (one capture, two consumers: the local picture and the encoder), and the Mac is told `roomScreen`.
  function shareScreen() {
    const btn = el.roomBtn;
    if (mode || btn.disabled) return;
    checkAbort();
    showError("");
    if (!controlOpen) { showError("Still connecting to the Mac. Wait a moment, then try again."); return; }
    let media;
    // TODO(audio): pass audio: true here (and send an audio track) when the slides' sound should reach the meeting.
    try { media = navigator.mediaDevices.getDisplayMedia(Rules.screenOptions({ width: window.screen.width, height: window.screen.height, dpr: window.devicePixelRatio })); } catch (err) { media = Promise.reject(err); }
    const my = ++shareGen;
    busy(btn, true, "Waiting for your browser…");
    media.then((s) => {
      busy(btn, false);
      if (my !== shareGen || mode) { s.getTracks().forEach((t) => t.stop()); return; }
      const track = s.getVideoTracks()[0];
      const verdict = Rules.screenSurfaceVerdict((track.getSettings() || {}).displaySurface);
      if (!verdict.ok) {   // a tab or window when the whole screen is needed: stop it, say so, offer another go
        s.getTracks().forEach((t) => t.stop());
        showError(verdict.note); el.errorAgain.textContent = verdict.again; el.errorAgain.hidden = false;
        el.errorAgain.onclick = () => shareScreen();
        return;
      }
      stream = s; regrabTries = 0; tShare(); tMark("picked"); mode = "room"; presenting = true;
      track.addEventListener("ended", () => { if (stream === s && mode === "room") stopPresenting(""); });   // the browser's "Stop sharing"
      showRoom(s, track);
      applyStream();
    }).catch((err) => { busy(btn, false); if (my === shareGen) showError(shareFailure(err, "Press Present on the room screen and pick your laptop screen in the list.")); });
  }
  el.roomBtn.addEventListener("click", () => shareScreen());

  // ---------- Present on the room screen (owner, 2026-12-15)
  // The picture the room sees is this page's own <video> of the capture (no network, full resolution). Chrome and Edge move it to
  // the other display with the Window Management API; Safari and Firefox have none, so the tab is dragged over and the picture
  // double-clicked. The question and join cards are this page's (the room watches the page); the Mac draws them for the recording.
  const roomWay = Rules.roomFullscreenWay({ getScreenDetails: typeof window.getScreenDetails === "function" });
  let roomDetails = null, roomKnown = false, roomProblem = false, roomProbeTimer = 0, roomProbeGen = 0;
  function roomSay(text, problem) {
    roomProblem = !!problem; el.roomGateText.textContent = text;
    el.roomGate.hidden = inFullscreen() && !roomProblem;
  }
  function showRoom(s, track) {
    roomKnown = false; el.roomVideo.srcObject = s; el.roomVideo.muted = true;
    try { const p = el.roomVideo.play(); if (p && p.catch) p.catch(() => {}); } catch (_) {}
    screen("room");
    el.roomPut.hidden = roomWay !== "window-management";
    el.roomVideo.ondblclick = () => { if (!inFullscreen()) putOnRoom(); };
    el.roomMove = -1; el.roomPut.textContent = Rules.ROOM.put;
    roomSay(roomWay === "window-management" ? "Press the button to put this on the room screen." : Rules.roomInstruction(roomWay), false);
    syncFs();
  }
  function plainScreens(details) { return details.screens.map((sc) => ({ isPrimary: !!sc.isPrimary, isInternal: sc.isInternal, left: sc.left, top: sc.top, width: sc.width, height: sc.height })); }
  // The button (or double-click on the picture). Full screen is requested inside the click, never after an await and never behind
  // a guard: with the screen list already loaded it goes straight to the room display, otherwise to the display the tab is on
  // (as Safari does) while the list is asked for; a second display found then is offered as "Move to the room screen".
  let roomGranted = false;
  function roomPlan(details, already) {
    const screens = details ? plainScreens(details) : [];
    const track = stream && stream.getVideoTracks()[0];
    const captured = details ? Rules.capturedScreenIndex(track && track.getSettings ? track.getSettings() : null, screens, window.devicePixelRatio) : -1;
    roomKnown = details ? !Rules.needsProbe(captured) : false;
    return Rules.roomFullscreenPlan({ detailsKnown: !!details, screens, current: details ? details.screens.indexOf(details.currentScreen) : -1, captured, already });
  }
  function fsStage(opts) {
    try {
      const r = el.stage.requestFullscreen ? el.stage.requestFullscreen(opts) : el.stage.webkitRequestFullscreen && el.stage.webkitRequestFullscreen();
      return r && r.then ? r : Promise.resolve();
    } catch (err) { return Promise.reject(err); }
  }
  function putOnRoom() {
    if (mode !== "room") return;
    if (roomWay !== "window-management") {
      if (Rules.roomMirroredDisplays(window.screen)) { roomSay(Rules.ROOM.extended, true); return; }
      roomSay(Rules.roomInstruction(roomWay), false);
      fsStage().catch(() => {}); return;
    }
    if (roomDetails) {
      const plan = roomPlan(roomDetails, inFullscreen());
      roomSay(plan.note || "Putting this on the room screen.", !!plan.note);
      fsStage(plan.now === "target" ? { screen: roomDetails.screens[plan.target] } : undefined).catch((err) => {
        if (plan.now === "target") fsStage().catch(() => {}); else roomSay(Rules.ROOM.manual, false);
      });
      return;
    }
    // Details not loaded: full screen here now, from this click; the list (and its permission prompt) is asked for in parallel.
    roomSay("Putting this on the screen.", false);
    fsStage().catch(() => {});
    let p; try { p = window.getScreenDetails(); } catch (err) { p = Promise.reject(err); }
    p.then((d) => {
      roomDetails = d; roomGranted = true;
      const plan = roomPlan(d, true);
      if (plan.note) { roomSay(plan.note, true); return; }
      if (plan.offerMove) { el.roomMove = plan.target; roomSay("Your other display is ready. Move this to the room screen.", true); el.roomPut.textContent = "Move to the room screen"; }
    }, () => { roomSay(Rules.ROOM.denied, false); });
  }
  // A fresh click moves a full-screen page to the other display.
  function moveToRoom() {
    const t = el.roomMove;
    if (!(t >= 0) || !roomDetails || !roomDetails.screens[t]) { putOnRoom(); return; }
    roomSay("Putting this on the room screen.", false); el.roomGate.hidden = true;
    fsStage({ screen: roomDetails.screens[t] }).catch(() => { roomSay(Rules.ROOM.manual, false); });
  }
  // Already granted: load the list now (no prompt), so the click can go straight to the room display.
  if (roomWay === "window-management") {
    try {
      navigator.permissions.query({ name: "window-management" }).then((st) => {
        const load = () => { if (st.state === "granted" && !roomDetails) { try { window.getScreenDetails().then((d) => { roomDetails = d; roomGranted = true; }, () => {}); } catch (_) {} } };
        load(); st.onchange = load;
      }, () => {});
    } catch (_) {}
  }
  // On the way into full screen the hall of mirrors is looked for (the capture shows this very page); on the way out the set-up
  // card comes back.
  function roomFullscreenChanged() {
    if (scr !== "room" || mode !== "room") return;
    clearTimeout(roomProbeTimer); roomProbeGen++;
    if (!inFullscreen()) { el.roomProbe.hidden = true; el.roomVideo.style.visibility = ""; roomSay(el.roomGateText.textContent, roomProblem); el.roomGate.hidden = false; return; }
    el.roomGate.hidden = !roomProblem;
    if (roomKnown) return;   // the size and shape match already told which screen it is
    el.roomVideo.style.visibility = "hidden";   // black while the probe runs: the room sees nothing of it
    const gen = roomProbeGen;
    roomProbeTimer = setTimeout(() => roomProbe(gen), 350);
  }
  // A 24 px pattern in the top-left corner for about 200 ms on the black page; if the capture holds this page, the same pattern
  // shows up in the top-left corner of the captured picture (Rules.probeVerdict).
  function roomProbe(gen) {
    const restore = () => { el.roomProbe.hidden = true; el.roomVideo.style.visibility = ""; };
    if (gen !== roomProbeGen || scr !== "room" || !inFullscreen()) { restore(); return; }
    const v = el.roomVideo, P = Rules.PROBE;
    if (!(v.videoWidth > 0)) { restore(); return; }
    const pc = el.roomProbe, pctx = pc.getContext("2d"), want = Rules.probePattern();
    for (let i = 0; i < 16; i++) { const g = want[i]; pctx.fillStyle = "rgb(" + g + "," + g + "," + g + ")"; pctx.fillRect((i % 4) * P.CELL, Math.floor(i / 4) * P.CELL, P.CELL, P.CELL); }
    const c = document.createElement("canvas"); c.width = P.PX; c.height = P.PX;
    const ctx = c.getContext("2d", { willReadFrequently: true });
    const side = Math.max(4, Math.round(P.PX * v.videoWidth / Math.max(1, window.innerWidth)));   // capture px per page px
    const samples = [];
    const sample = () => { try { ctx.drawImage(v, 0, 0, side, side, 0, 0, P.PX, P.PX); samples.push(Rules.patternCells(ctx.getImageData(0, 0, P.PX, P.PX).data, P.PX, P.PX)); } catch (_) {} };
    pc.hidden = false;
    [60, 100, 140, 190].forEach((t) => setTimeout(() => { if (gen === roomProbeGen) sample(); }, t));
    roomProbeTimer = setTimeout(() => {
      restore();
      if (gen !== roomProbeGen || scr !== "room") return;
      if (Rules.probeVerdict(samples)) roomSay(Rules.ROOM.mirror, true);
    }, 200);
  }
  el.roomPut.addEventListener("click", () => { if (el.roomMove >= 0 && inFullscreen()) moveToRoom(); else putOnRoom(); });
  el.roomStop.addEventListener("click", () => stopPresenting(""));
  // Every 5 s while video is sent: what the encoder is really doing, to the Mac's session log (nothing shown here).
  let statsTimer = 0, lastOut = null, lastOutAt = 0;
  function startStats() {
    clearInterval(statsTimer); lastOut = null; lastOutAt = 0;
    statsTimer = setInterval(() => {
      if (dv && dv.cfg) {   // the data path: counted here, from what was sent in the last 5 s
        const d = dv, now = Date.now(), secs = lastOutAt ? (now - lastOutAt) / 1000 : 5;
        sendControl(Rules.dataStatsMessage({ w: d.size.w, h: d.size.h, frames: d.frames, bytes: d.bytes, seconds: secs, bitrate: d.cfg.bitrate, backedUp: d.backedNow, encoder: d.codec, scale: Rules.scaleDown(parseInt(d.srcSize, 10), parseInt(d.srcSize.split("x")[1], 10)), cap: captureNow(d), cfgW: d.cfg.width, cfgH: d.cfg.height, latency: d.cfg.latencyMode, bitrateMode: d.cfg.bitrateMode }));
        smallCheck(d);
        d.frames = 0; d.bytes = 0; lastOutAt = now; return;
      }
      const sender = videoTx && videoTx.sender; if (!sender || !stream || !sender.getStats) return;
      sender.getStats().then((rep) => {
        let out = null; rep.forEach((r) => { if (r.type === "outbound-rtp" && r.kind === "video") out = r; });
        const now = Date.now(), msg = Rules.statsMessage(out, lastOut, lastOutAt ? (now - lastOutAt) / 1000 : 5, scaleNow(), captureNow(null));
        lastOut = out; lastOutAt = now;
        if (msg) sendControl(msg);
      }).catch(() => {});
    }, 5000);
  }
  function scaleNow() {
    const track = stream && stream.getVideoTracks()[0], st = track && track.getSettings ? track.getSettings() : {};
    return Rules.scaleDown(st.width, st.height);
  }
  function detachTrack() { dvStop(); stillStop(); clearInterval(statsTimer); clearInterval(tuneTimer); lastTune = ""; try { if (videoTx && videoTx.sender) videoTx.sender.replaceTrack(null).catch(() => {}); } catch (_) {} }
  function stopCapture() { detachTrack(); try { el.roomVideo.srcObject = null; } catch (_) {} if (stream) { stream.getTracks().forEach((t) => t.stop()); stream = null; } }
  // 1080p30 (60 while the Mac asks for it) at most, 6 Mbps (9 at 60), whatever the tab's real size: the picture is scaled down, never up.
  function tune(force) {
    const sender = videoTx && videoTx.sender, track = stream && stream.getVideoTracks()[0];
    if (!sender || !track) return;
    const st = track.getSettings ? track.getSettings() : {};
    const scale = Rules.scaleDown(st.width, st.height), fps = targetFps(), sig = scale + "|" + (st.frameRate || 0) + "|" + fps;
    if (!force && sig === lastTune) return;
    const p = sender.getParameters();
    if (!p.encodings || !p.encodings.length) p.encodings = [{}];
    const t = Rules.trackTune(fps); p.encodings[0].maxBitrate = t.maxBitrate; p.encodings[0].maxFramerate = t.maxFramerate; p.encodings[0].scaleResolutionDownBy = scale;
    p.degradationPreference = Rules.DEGRADATION;   // under a thin link, drop frames, not pixels
    sender.setParameters(p).then(() => { lastTune = sig; }).catch(() => {});
  }

  // Waits until a data channel's send buffer is low again (or 250 ms, so a missed event never stalls it).
  function waitLow(c) {
    return new Promise((resolve) => { const t = setTimeout(resolve, 250); c.onbufferedamountlow = () => { clearTimeout(t); c.onbufferedamountlow = null; resolve(); }; });
  }

  // ---------- S16: a sharp still when the picture stops moving
  // Both roads give frames: the data path hands every captured frame to dvFrame, the track path is watched through a hidden
  // <video>. Ten times a second a 64x36 grey signature of the frame is compared with the last (Rules.stillStep); after 500 ms of
  // the same picture one full-size still (PNG, or JPEG at 0.95 over 3 MB) goes on the "still" channel. The video keeps running.
  // When the picture changes the page says `motion` on the same channel; the Mac keeps the still until then.
  function stillAllowed() {
    const track = stream && stream.getVideoTracks()[0];
    return Rules.stillAllowed({ macStill, presenting, channelOpen: !!(chan.still && chan.still.readyState === "open"), pathLive: !!(track && track.readyState === "live") });
  }
  function drawCanvas(w, h) {
    if (typeof OffscreenCanvas !== "undefined") return new OffscreenCanvas(w, h);
    const c = document.createElement("canvas"); c.width = w; c.height = h; return c;
  }
  function canvasBlob(c, type, quality) {
    if (c.convertToBlob) return c.convertToBlob({ type, quality });
    return new Promise((resolve) => c.toBlob(resolve, type, quality));
  }
  function stillObserve(src, w, h) {
    if (!(w > 0 && h > 0) || !stillAllowed()) return;
    const S = Rules.STILL, now = performance.now();
    if (!sf) sf = { st: Rules.stillNew(), lastAt: 0, seq: 0, small: null, ctx: null, timer: 0, video: null };
    if (now - sf.lastAt < S.SAMPLE_MS - 4) return;
    sf.lastAt = now;
    let sig = null;
    try {
      if (!sf.small) { sf.small = drawCanvas(S.RENDER_W, S.RENDER_H); sf.ctx = sf.small.getContext("2d", { willReadFrequently: true }); }
      sf.ctx.drawImage(src, 0, 0, S.RENDER_W, S.RENDER_H);
      sig = Rules.stillSignature(sf.ctx.getImageData(0, 0, S.RENDER_W, S.RENDER_H).data, S.RENDER_W, S.RENDER_H);
    } catch (_) { return; }
    if (!sig) return;
    const before = sf.st.ref, r = Rules.stillStep(sf.st, sig, now);
    sf.st = r.state;
    if (r.state.ref !== before) sf.seq++;   // the picture changed: a still still being sent is out of date
    if (r.action === "motion") stillMotion();
    else if (r.action === "capture") stillCapture(src, w, h);
  }
  // The picture changed while a still is up (or on its way): the Mac goes back to the video. The page is the one authority on this.
  function stillMotion() {
    const ch = chan.still;
    if (ch && ch.readyState === "open") { try { ch.send(JSON.stringify({ type: "motion" })); } catch (_) {} }
  }
  function stillCapture(src, w, h) {
    const size = Rules.stillSize(w, h), mine = sf, seq = ++sf.seq;
    if (!size) return;
    let big;
    try { big = drawCanvas(size.w, size.h); big.getContext("2d", { alpha: false }).drawImage(src, 0, 0, size.w, size.h); } catch (_) { return; }   // copied now: the frame closes right after
    (async () => {
      let blob = await canvasBlob(big, "image/png");
      const f = Rules.stillFormat(blob && blob.size);
      if (blob && f.mime !== "image/png") blob = await canvasBlob(big, f.mime, f.quality);
      if (!blob || sf !== mine || mine.seq !== seq) return;
      await stillSend(mine, seq, size, blob);
    })().catch(() => {});
  }
  async function stillSend(mine, seq, size, blob) {
    const ch = chan.still;
    if (!ch || ch.readyState !== "open" || blob.size > Rules.STILL.MAX_BYTES) return;
    const bytes = new Uint8Array(await blob.arrayBuffer()), live = () => sf === mine && mine.seq === seq && ch.readyState === "open";
    if (!live()) return;
    ch.bufferedAmountLowThreshold = Rules.STILL.BUFFER_LIMIT / 2;
    ch.send(JSON.stringify(Rules.stillHeader(seq, size.w, size.h, bytes.length, blob.type)));
    for (const range of Rules.chunks(bytes.length, Rules.STILL.CHUNK)) {
      while (live() && ch.bufferedAmount > Rules.STILL.BUFFER_LIMIT) await waitLow(ch);
      if (!live()) return;
      ch.send(bytes.subarray(range[0], range[1]));
    }
    mine.st = Rules.stillSent(mine.st);   // the Mac shows it until we say `motion`
    console.info("greenroom: sharp still", size.w + "x" + size.h, blob.type, Math.round(bytes.length / 1024) + " KB");
  }
  // The Mac no longer decides anything about stills (an old Mac's `stillDropped` is ignored): nothing to read on this channel.
  function onStillControl() {}
  // The track path has no frames of its own: a hidden <video> on the captured track, sampled ten times a second.
  function stillWatchTrack(track) {
    stillStop();
    if (typeof HTMLVideoElement === "undefined") return;
    const v = document.createElement("video");
    v.muted = true; v.playsInline = true; v.srcObject = new MediaStream([track]);
    v.style.cssText = "position:fixed;left:-9999px;top:0;width:2px;height:2px;opacity:0;pointer-events:none";
    document.body.appendChild(v);
    sf = { st: Rules.stillNew(), lastAt: 0, seq: 0, small: null, ctx: null, timer: 0, video: v };
    const mine = sf;
    v.play().then(() => {
      if (sf !== mine) return;
      mine.timer = setInterval(() => { if (sf === mine && v.videoWidth > 0 && v.readyState >= 2) stillObserve(v, v.videoWidth, v.videoHeight); }, Rules.STILL.SAMPLE_MS);
    }).catch(() => {});
  }
  function stillStop() {
    const x = sf; if (!x) return; sf = null;
    clearInterval(x.timer);
    if (x.video) { try { x.video.pause(); x.video.srcObject = null; x.video.remove(); } catch (_) {} }
  }

  // ---------- S17: the connection check before sharing (about 5 s over the data link, never blocks)
  const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
  function checkReset() { chk.run++; chk.running = false; chk.done = false; chk.pings.clear(); chk.probeWait = null; el.check.hidden = true; }
  function checkRender(state, view) {
    const c = el.check;
    if (state === "hidden") { c.hidden = true; return; }
    c.hidden = false; c.dataset.state = state;
    if (state === "busy") { el.checkText.textContent = "Checking your connection…"; el.checkLine.hidden = true; el.checkAgain.hidden = true; return; }
    if (state === "failed") { el.checkText.textContent = "Could not check your connection. You can still present."; el.checkLine.hidden = true; el.checkAgain.hidden = false; return; }
    el.checkText.textContent = view.title; el.checkLine.textContent = view.line; el.checkLine.hidden = false; el.checkAgain.hidden = false;
  }
  function checkMaybe() { if (macCheck && controlOpen && scr === "ready" && !mode && !chk.done && !chk.running) runCheck(); }
  function checkAbort() { if (!chk.running) return; chk.run++; chk.running = false; if (!chk.done) checkRender("hidden"); }
  function pingOnce() {
    return new Promise((resolve) => {
      const id = ++chk.pingId, t0 = performance.now();
      const to = setTimeout(() => { chk.pings.delete(id); resolve(-1); }, Rules.CHECK.PING_TIMEOUT_MS);
      chk.pings.set(id, () => { clearTimeout(to); resolve(performance.now() - t0); });
      if (!sendControl({ type: "ping", id })) { clearTimeout(to); chk.pings.delete(id); resolve(-1); }
    });
  }
  // Filler on "probe" for PROBE_MS with a small queue; the Mac counts from the first byte to the last and answers on control.
  async function probeRun(live) {
    const C = Rules.CHECK, ch = chan.probe;
    if (!ch || ch.readyState !== "open") return null;
    const id = ++chk.probeId, filler = new Uint8Array(C.CHUNK);
    const answer = new Promise((res) => { chk.probeWait = { id, res }; setTimeout(() => { if (chk.probeWait && chk.probeWait.id === id) { chk.probeWait = null; res(null); } }, C.PROBE_MS + C.PROBE_WAIT_MS); });
    ch.bufferedAmountLowThreshold = C.FILLER_LOW;
    ch.send(JSON.stringify({ type: "probe", id }));
    const t0 = performance.now(); let sent = 0;
    while (live() && performance.now() - t0 < C.PROBE_MS && ch.readyState === "open") {
      if (ch.bufferedAmount > C.FILLER_HIGH) { await waitLow(ch); continue; }
      ch.send(filler); sent += filler.length;
    }
    const secs = performance.now() - t0, queued = ch.readyState === "open" ? ch.bufferedAmount : 0;
    if (ch.readyState === "open") ch.send(JSON.stringify({ type: "probeEnd", id }));
    const r = await answer;
    return r && r.bytes > 0 ? Rules.mbpsOf(r.bytes, r.ms) : Rules.mbpsOf(Math.max(0, sent - queued), secs);   // the Mac's count, else what left this page
  }
  // The ICE path of the selected candidate pair (host to host is the same network, anything reflected is the internet).
  async function selectedPath() {
    try {
      const rep = await pc.getStats(), byId = {}; let pair = null;
      rep.forEach((r) => { byId[r.id] = r; });
      rep.forEach((r) => { if (r.type === "transport" && r.selectedCandidatePairId && byId[r.selectedCandidatePairId]) pair = byId[r.selectedCandidatePairId]; });
      if (!pair) rep.forEach((r) => { if (r.type === "candidate-pair" && (r.selected || (r.nominated && r.state === "succeeded"))) pair = r; });
      const side = (id) => { const c = byId[id] || {}; return { type: c.candidateType, address: c.address || c.ip }; };
      return pair ? Rules.pathKind(side(pair.localCandidateId), side(pair.remoteCandidateId)) : "internet";
    } catch (_) { return "internet"; }
  }
  async function runCheck() {
    const C = Rules.CHECK, run = ++chk.run, gen = connGen;
    const live = () => chk.run === run && gen === connGen && controlOpen;
    chk.running = true; checkRender("busy");
    try {
      const rtts = [];
      for (let i = 0; i < C.PINGS && live(); i++) {
        const ms = await pingOnce(); if (ms >= 0) rtts.push(ms);
        if (i === 1 && !rtts.length) break;   // no answers: an older Mac
        await sleep(C.PING_GAP_MS);
      }
      if (!live()) return;
      if (!rtts.length) throw new Error("no answer to ping");
      const rtt = Rules.median(rtts), mbps = await probeRun(live);
      if (!live()) return;
      const path = await selectedPath();
      if (!live()) return;
      chk.done = true;
      const view = Rules.checkView(mbps, rtt, path);
      { const before = targetFps(); chkVerdict = view.verdict; if (targetFps() !== before) fpsChanged(before); }
      checkRender(view.verdict, view); sendControl(Rules.checkMessage(mbps, rtt, path));
      console.info("greenroom: connection check", view.verdict, Rules.mbpsText(mbps), Math.round(rtt) + " ms", path);
    } catch (e) {
      if (live()) { chk.done = true; checkRender("failed"); console.info("greenroom: connection check failed:", e && e.message); }
    } finally { if (chk.run === run) chk.running = false; }
  }
  el.checkAgain.addEventListener("click", () => { if (chk.running || mode || scr !== "ready") return; chk.done = false; checkMaybe(); });

  window.addEventListener("pagehide", () => { if (!ended && token) { byeNow(); } });
  updateReady(false);
  screen("code");
  // A link or QR to /present/#CODE: check the code with the server and knock at once, no code boxes (the name is optional).
  // A wrong-kind or ended code says so, with "Use a different code" (back to the home page).
  { const given = Rules.cleanCode((location.hash || "").replace(/^#/, ""));
    if (window.RTCPeerConnection && Rules.isCode(given)) {
      store.del("gr.ptoken"); setCodeValue(given); screen("knock");
      el.knockHead.textContent = "Checking the code\u2026"; el.knockAgain.hidden = true; el.knockCancel.hidden = true;
      el.knockCode.textContent = Rules.groupCode(given); el.knockName.textContent = Rules.cleanName(el.pname.value) || "Your browser";
      Api.find(given)
        .then((r) => {
          if (r.status === 200) useOrigin(r.origin);
          const bad = Rules.codeProblem("team", r.status, r.body);
          if (!bad) { el.knockCancel.hidden = false; showKnock("pending"); begin(given); return; }
          el.knockHead.textContent = bad; el.knockCancel.hidden = false; el.knockCancel.textContent = "Use a different code";
          el.knockCancel.dataset.home = "1";
        }).catch(() => { el.knockHead.textContent = "Can\u2019t reach Greenroom. Check your connection."; el.knockCancel.hidden = false; el.knockCancel.textContent = "Use a different code"; el.knockCancel.dataset.home = "1"; });
    } }
  if (!window.RTCPeerConnection) { busy(el.codeBtn, true); codeMsg("This browser cannot present. Use a recent Chrome, Edge, Safari or Firefox.", true); }
  }
})();
