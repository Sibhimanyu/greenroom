// Greenroom hop device page (docs/specs/stage-hop.md). Plain JS, no libraries; works in any modern desktop browser.
// The laptop plugged into the room screen opens the link from Greenroom, knocks, is let in by the host, then receives the
// Projector's picture from the Mac over WebRTC on the same Wi-Fi and shows it full screen. The Mac and this page meet through the
// Greenroom AppSail app exactly as the presenter page does (join, knock, SSE signals with a polling fallback), with role "hop".
// Every decision (words, timings, which state) is in rules.js.
"use strict";
(function () {
  const Rules = window.GreenroomHopRules;
  const Api = window.GreenroomApi;
  const $ = (id) => document.getElementById(id);
  const el = {
    chip: $("chip"), chipText: $("chipText"), knockMark: $("knockMark"), chrome: $("chrome"),
    screens: { code: $("codeScreen"), start: $("start"), knock: $("knock"), connect: $("connect"), ended: $("ended"), trouble: $("trouble") },
    heads: { code: $("codeTitle"), start: $("startTitle"), knock: $("knockHead"), connect: $("connectTitle"), ended: $("endedTitle"), trouble: $("troubleTitle") },
    codeForm: $("codeForm"), codeInput: $("codeInput"), codeBtn: $("codeBtn"), codeMsg: $("codeMsg"),
    startLine: $("startLine"), startBtn: $("startBtn"), startOther: $("startOther"),
    knockAgain: $("knockAgain"), knockCancel: $("knockCancel"), knockCode: $("knockCode"),
    connectLeave: $("connectLeave"), connectLine: $("connectLine"), endedLine: $("endedLine"), endedAgain: $("endedAgain"),
    troubleLine: $("troubleLine"), troubleAgain: $("troubleAgain"), troubleOther: $("troubleOther"),
    stage: $("stage"), video: $("video"), veil: $("veil"), veilText: $("veilText"), fsBtn: $("fsBtn"),
  };
  const ICE_SERVERS = [{ urls: ["stun:stun.l.google.com:19302", "stun:stun1.l.google.com:19302"] }];
  const BROWSER = Rules.browserLabel(navigator.userAgent);
  const mobile = !!(navigator.userAgentData && navigator.userAgentData.mobile) || /Android|iPhone|iPad/.test(navigator.userAgent);
  const CAN_HOP = Rules.canHopHere({ hasRTC: typeof RTCPeerConnection === "function", hasVideo: !!document.createElement("video").play, mobile });
  const store = { get(k) { try { return sessionStorage.getItem(k); } catch (_) { return null; } }, set(k, v) { try { sessionStorage.setItem(k, v); } catch (_) {} }, del(k) { try { sessionStorage.removeItem(k); } catch (_) {} } };
  const demo = Rules.demoMode(location.hostname, location.hash);

  // The server a code lives on (production first, then development; a page served by an AppSail app uses that one only).
  let STAGE = Api.DEFAULT + "/api/stage";
  const useOrigin = (o) => { STAGE = o + "/api/stage"; };

  let phase = "code", code = "", token = "", ended = false, connGen = 0, knockGen = 0, knockTimer = 0, retryN = 0, retryTimer = 0, lostTimer = 0, connectTimer = 0;
  let es = null, esOpen = false, pollTimer = 0, lastSeq = 0, pc = null, chan = null, haveRemote = false, pendingIce = [], sigQueue = Promise.resolve();
  let pictureOk = false, pictureTimer = 0, pictureSince = 0, pictureAsks = 0, statsAt = 0;
  let firstJoin = null, vanishedUntil = 0, lastBeat = 0, watchdog = 0, controlOpen = false, everLive = false, lastMove = Date.now();

  // ---------- what shows
  function screen(which) {
    Object.keys(el.screens).forEach((k) => { el.screens[k].hidden = k !== which; });
    const h = el.heads[which]; if (h && h.focus) { try { h.focus({ preventScroll: true }); } catch (_) {} }
  }
  function setPhase(p) {
    phase = p;
    const onStage = p === "live" || p === "reconnecting";
    el.chrome.hidden = onStage; el.stage.hidden = !onStage;
    document.body.classList.toggle("onstage", onStage);
    el.veilText.textContent = Rules.veilText(p); el.veil.hidden = !Rules.veilText(p);
    syncStage();
  }
  function setChip(state, text) { el.chip.hidden = false; el.chip.dataset.state = state; el.chipText.textContent = text; }
  function codeMsg(text, bad) { el.codeMsg.textContent = text; el.codeMsg.className = "msg" + (bad ? " err" : ""); el.codeInput.classList.toggle("bad", !!bad); }
  function busy(btn, on, text) { btn.disabled = !!on; if (on) btn.setAttribute("aria-busy", "true"); else btn.removeAttribute("aria-busy"); const t = btn.querySelector(".t"); if (t) t.textContent = on && text ? text : "Ask to show it"; }
  const inFullscreen = () => !!(document.fullscreenElement || document.webkitFullscreenElement);
  function syncStage() {
    el.fsBtn.hidden = !Rules.fsButtonShown(phase, inFullscreen());
    el.stage.classList.toggle("nocursor", Rules.cursorHidden(inFullscreen(), Date.now() - lastMove));
  }
  function goFullscreen() {
    const s = el.stage, f = s.requestFullscreen || s.webkitRequestFullscreen;
    if (f) { try { const r = f.call(s); if (r && r.catch) r.catch(() => {}); } catch (_) {} }
  }
  function leaveFullscreen() { try { if (inFullscreen()) (document.exitFullscreen || document.webkitExitFullscreen).call(document); } catch (_) {} }
  el.fsBtn.addEventListener("click", goFullscreen);
  document.addEventListener("fullscreenchange", syncStage); document.addEventListener("webkitfullscreenchange", syncStage);
  document.addEventListener("keydown", (e) => { if ((phase === "live" || phase === "reconnecting") && (e.key === "f" || e.key === "F") && !inFullscreen()) goFullscreen(); });
  document.addEventListener("mousemove", () => { lastMove = Date.now(); syncStage(); });
  setInterval(syncStage, 500);

  // ---------- the screens before the picture
  function showCode(message) {
    ended = true; connGen++; knockGen++; code = ""; token = ""; store.del("gr.hoptoken");
    teardown(); leaveFullscreen(); setPhase("code"); screen("code"); busy(el.codeBtn, false);
    el.chip.hidden = true; codeMsg(message || "", !!message); el.codeInput.value = "";
    try { el.codeInput.focus({ preventScroll: true }); } catch (_) {}
  }
  function showStart(c) { code = c; el.startLine.textContent = "Code " + Rules.groupCode(c) + ". This laptop will show what the room sees."; setPhase("code"); screen("start"); }
  function showTrouble(message) { ended = true; connGen++; teardown(); leaveFullscreen(); setPhase("code"); el.troubleLine.textContent = message; screen("trouble"); setChip("problem", "Problem"); }
  function showConnecting() { if (everLive) { setPhase("reconnecting"); setChip("connecting", "Reconnecting…"); } else { connectWords(Rules.connectingView); setPhase("code"); screen("connect"); setChip("connecting", "Connecting"); } }
  function connectWords(v) { el.heads.connect.textContent = v.title; el.connectLine.textContent = v.line; }
  function showEnded(reason) {
    const v = Rules.byeView(reason);
    ended = true; connGen++; knockGen++; clearTimeout(retryTimer); token = ""; store.del("gr.hoptoken");
    teardown(); leaveFullscreen(); setPhase("code");
    el.screens.ended.dataset.kind = v.kind; el.heads.ended.textContent = v.title; el.endedLine.textContent = v.line;
    el.endedAgain.hidden = v.kind === "ended" || v.kind === "closed";
    screen("ended"); el.chip.hidden = true;
  }

  el.codeForm.addEventListener("submit", (e) => {
    e.preventDefault();
    const c = Rules.cleanCode(el.codeInput.value);
    if (!Rules.isCode(c)) { codeMsg("Enter the six digits from Greenroom.", true); return; }
    begin(c);
  });
  el.codeInput.addEventListener("input", () => { el.codeInput.value = Rules.groupCode(el.codeInput.value); codeMsg(""); });
  el.startBtn.addEventListener("click", () => begin(code));
  el.startOther.addEventListener("click", () => showCode(""));
  el.knockCancel.addEventListener("click", () => showCode(""));
  el.knockAgain.addEventListener("click", () => begin(code));
  el.connectLeave.addEventListener("click", () => { byeNow(); showCode(""); });
  el.troubleAgain.addEventListener("click", () => begin(code));
  el.troubleOther.addEventListener("click", () => showCode(""));
  el.endedAgain.addEventListener("click", () => showCode(""));

  // ---------- the knock: waiting for the host
  function showKnock(state) {
    const v = Rules.knockView(state);
    el.heads.knock.textContent = v.title; el.knockAgain.hidden = !v.again;
    el.knockCancel.textContent = v.again ? "Use a different code" : "Cancel";
    el.knockMark.classList.toggle("pulse", !v.again); el.knockMark.classList.toggle("still", v.again);
    if (v.again) { knockGen++; clearTimeout(knockTimer); busy(el.codeBtn, false); firstJoin = null; ended = true; connGen++; }
  }
  function waitForHost(gen, pendingToken) {
    const my = ++knockGen, started = Date.now();
    el.knockCode.textContent = Rules.groupCode(code); setPhase("code"); screen("knock"); showKnock("pending"); setChip("connecting", "Waiting for the host");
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
    token = t; store.set("gr.hoptoken", JSON.stringify({ code, token }));
    if (firstJoin) firstJoin(true);
    showConnecting(); openSignals(gen); makePeer(gen);
  }

  // ---------- begin / connect (the join, with the allowed token when there is one)
  function begin(c) {
    if (!CAN_HOP) { showTrouble(Rules.unsupportedLine); return; }
    Api.originFor(c).then((o) => { useOrigin(o); beginOn(c); });
  }
  function beginOn(c) {
    code = c; ended = false; retryN = 0; everLive = false; busy(el.codeBtn, true, "Contacting Greenroom…"); codeMsg("");
    firstJoin = (ok, message) => {
      firstJoin = null; busy(el.codeBtn, false);
      if (!ok) { ended = true; if (el.screens.code.hidden) showTrouble(message); else codeMsg(message, true); return; }
      codeMsg("");
    };
    connect();
  }
  function timeoutSignal(ms) { try { return AbortSignal.timeout(ms); } catch (_) { return undefined; } }
  // Cross-origin from here to the AppSail app, so every call is a "simple" request (text/plain body, no custom headers, the token in ?t=).
  function apiPost(path, body, withToken) {
    return fetch(STAGE + path + (withToken ? "?t=" + encodeURIComponent(withToken) : ""), { method: "POST", cache: "no-store", signal: timeoutSignal(15000), headers: { "Content-Type": "text/plain;charset=UTF-8" }, body: JSON.stringify(body) })
      .then((r) => r.json().catch(() => ({})).then((j) => ({ status: r.status, body: j })));
  }
  function sendSignal(type, data) {
    const t = token, c = code;
    sigQueue = sigQueue.then(() => apiPost("/" + c + "/signal", { to: "host", type, data: data || {} }, t)).catch(() => {});
    return sigQueue;
  }
  function connect() {
    const gen = ++connGen;
    teardown();
    const join = { presenterCode: code, kind: "hop" };
    if (token) join.presenterToken = token;
    if (BROWSER) join.browser = BROWSER;
    apiPost("/join", join).then((r) => {
      if (gen !== connGen || ended) return;
      if (r.status === 404 && Rules.vanishedStillWaiting(vanishedUntil, Date.now())) { clearTimeout(retryTimer); retryTimer = setTimeout(() => { if (!ended) connect(); }, Rules.vanishRetryMs); return; }
      if (r.status === 404) { vanishedUntil = 0; const f = firstJoin; if (f) f(false, "That code is not valid, or the host is not in Stage right now."); else showEnded("gone"); return; }
      if (r.status === 200 && r.body && r.body.knockId && r.body.presenterToken) {
        vanishedUntil = 0;
        if (firstJoin) { token = ""; waitForHost(gen, r.body.presenterToken); }
        else showEnded("gone");
        return;
      }
      if (r.status !== 200 || !r.body || !r.body.presenterToken) {
        if (firstJoin && r.status === 429) { firstJoin(false, (r.body && r.body.error) || "Too many tries. Wait a minute, then try again."); return; }
        retryLater(gen); return;
      }
      token = r.body.presenterToken; store.set("gr.hoptoken", JSON.stringify({ code, token }));
      if (firstJoin) firstJoin(true);
      showConnecting(); openSignals(gen); makePeer(gen);
    }).catch(() => { if (gen !== connGen || ended) return; if (firstJoin) firstJoin(false, "Could not reach Greenroom. Check the internet connection, then try again."); else retryLater(gen); });
  }
  // A reload keeps the allowed token for the visit: rejoin without knocking while it is still valid.
  function resume(c) {
    const kept = Rules.keptToken(store.get("gr.hoptoken"), c);
    if (!kept) return Promise.resolve(false);
    return Api.originFor(c).then((o) => { useOrigin(o); return fetch(STAGE + "/" + c + "/knock?t=" + encodeURIComponent(kept), { cache: "no-store", signal: timeoutSignal(10000) }); })
      .then((r) => r.json().catch(() => ({})).then((j) => ({ status: r.status, body: j })))
      .then((r) => { if (r.status === 200 && r.body && r.body.state === "allowed") { token = kept; return true; } store.del("gr.hoptoken"); return false; })
      .catch(() => false);
  }
  function retryLater(gen) {
    if (ended || gen !== connGen) return;
    clearTimeout(retryTimer);
    if (everLive) { setPhase("reconnecting"); setChip("connecting", "Reconnecting…"); }
    else setChip(retryN >= 3 ? "problem" : "connecting", retryN >= 3 ? "Can’t reach the Mac" : "Reconnecting…");
    retryTimer = setTimeout(() => { if (!ended) connect(); }, Rules.backoff(retryN++));
  }
  function lost(why) {
    if (ended) return;
    const gen = connGen;
    clearTimeout(connectTimer); clearTimeout(lostTimer);
    if (why) console.info("greenroom hop: reconnecting:", why);
    retryLater(gen);
  }

  // ---------- signalling (SSE with a polling fallback, like the presenter page)
  function openSignals(gen) {
    closeSignals(); lastSeq = 0; pendingIce = []; haveRemote = false;
    if (typeof EventSource !== "undefined") {
      es = new EventSource(STAGE + "/" + code + "/stream?role=hop&t=" + encodeURIComponent(token));
      es.onopen = () => { esOpen = true; };
      es.onerror = () => { esOpen = false; };
      es.addEventListener("signal", (ev) => { if (gen !== connGen) return; let m; try { m = JSON.parse(ev.data); } catch (_) { return; } onSignal(m); });
    }
    let ticks = 0;
    pollTimer = setInterval(() => { if (gen !== connGen) return; if (!esOpen || ++ticks % 5 === 0) poll(gen); }, 1500);
  }
  function closeSignals() { if (es) { es.onerror = es.onopen = null; es.close(); es = null; } esOpen = false; clearInterval(pollTimer); pollTimer = 0; }
  function poll(gen) {
    fetch(STAGE + "/" + code + "/signals?role=hop&after=" + lastSeq + "&t=" + encodeURIComponent(token), { cache: "no-store" })
      .then((r) => { if (gen !== connGen) return null; if (r.status === 403) { showEnded("gone"); return null; } if (r.status === 404) { roomVanished(gen); return null; } return r.ok ? r.json() : null; })
      .then((j) => { if (j && gen === connGen) j.signals.forEach(onSignal); }).catch(() => {});
  }
  // The service forgot the room (a restart): the Mac makes it again under the same code; this page knocks again with it and waits
  // to be let in (the host presses Allow once more), for a minute and a half, then says it is no longer connected.
  function roomVanished(gen) {
    if (ended || gen !== connGen || vanishedUntil) return;
    vanishedUntil = Date.now() + Rules.vanishGraceMs;
    token = ""; store.del("gr.hoptoken");
    teardown(); showConnecting();
    firstJoin = (ok) => { firstJoin = null; if (!ok) showEnded("gone"); };
    connect();
  }
  function onSignal(m) {
    if (!m || typeof m.seq !== "number") return;
    // A bye is final whatever its number (the service's own bye reuses the last number the page already has).
    if (m.type === "bye") { showEnded(m.data && m.data.reason); return; }
    if (m.seq <= lastSeq) return;
    lastSeq = m.seq;
    if (m.type === "answer" && pc && m.data && m.data.sdp) {
      pc.setRemoteDescription({ type: "answer", sdp: m.data.sdp }).then(() => { haveRemote = true; const q = pendingIce; pendingIce = []; q.forEach(addIce); }).catch(() => lost("the Mac's answer did not fit"));
    } else if (m.type === "ice") {
      if (!m.data || !m.data.candidate) return;
      if (haveRemote) addIce(m.data); else pendingIce.push(m.data);
    }
  }
  function addIce(c) { if (pc) pc.addIceCandidate(c).catch(() => {}); }
  function byeNow() {
    if (!token || !code) return;
    try { fetch(STAGE + "/" + code + "/signal?t=" + encodeURIComponent(token), { method: "POST", keepalive: true, headers: { "Content-Type": "text/plain;charset=UTF-8" }, body: JSON.stringify({ to: "host", type: "bye", data: {} }) }).catch(() => {}); } catch (_) {}
  }
  window.addEventListener("pagehide", () => { if (!ended && token) byeNow(); });

  // ---------- the connection: a receive-only video line and the control channel, then offer
  function teardown() {
    clearInterval(pictureTimer); pictureTimer = 0; pictureOk = false;
    clearTimeout(connectTimer); clearTimeout(lostTimer); clearInterval(watchdog); watchdog = 0; closeSignals();
    controlOpen = false; lastBeat = 0;
    const old = pc; pc = null; chan = null; haveRemote = false; pendingIce = [];
    if (old) { old.onicecandidate = old.onconnectionstatechange = old.ontrack = null; try { old.close(); } catch (_) {} }
  }
  function makePeer(gen) {
    const conn = new RTCPeerConnection({ iceServers: ICE_SERVERS });
    pc = conn;
    const channel = conn.createDataChannel("control", { ordered: true });
    chan = channel;
    const tx = conn.addTransceiver("video", { direction: "recvonly" });
    try {
      const caps = RTCRtpReceiver.getCapabilities("video");
      if (caps && tx.setCodecPreferences) tx.setCodecPreferences(Rules.preferH264(caps.codecs));
    } catch (_) {}
    conn.ontrack = (e) => {
      if (gen !== connGen) return;
      console.info("greenroom hop: the Mac's video line arrived (" + (e.track && e.track.readyState) + ", muted=" + (e.track && e.track.muted) + ")");
      el.video.srcObject = (e.streams && e.streams[0]) || new MediaStream([e.track]);
      const p = el.video.play(); if (p && p.catch) p.catch(() => {});
    };
    conn.onicecandidate = (e) => { if (e.candidate && gen === connGen) sendSignal("ice", e.candidate.toJSON()); };
    conn.onconnectionstatechange = () => {
      if (gen !== connGen) return;
      const s = conn.connectionState;
      clearTimeout(lostTimer);
      if (s === "failed" || s === "closed") lost("peer " + s);
      else if (s === "disconnected") lostTimer = setTimeout(() => { if (gen === connGen && conn.connectionState === "disconnected") lost("peer disconnected"); }, Rules.DISCONNECT_GRACE_MS);
    };
    channel.onopen = () => {
      if (gen !== connGen) return;
      controlOpen = true; lastBeat = Date.now(); retryN = 0;
      try { channel.send(JSON.stringify({ type: "hello", page: "hop" })); } catch (_) {}
      startWatchdog(gen); waitForPicture(gen);
    };
    channel.onclose = () => { if (gen === connGen && controlOpen) lost("control closed"); };
    channel.onmessage = (ev) => { if (gen === connGen && typeof ev.data === "string") onControl(ev.data); };
    connectTimer = setTimeout(() => { if (gen === connGen && !controlOpen) lost("no answer from the Mac"); }, Rules.CONNECT_TIMEOUT_MS);
    conn.createOffer().then((offer) => conn.setLocalDescription(offer)).then(() => {
      if (gen !== connGen) return;
      sendSignal("offer", { type: "offer", sdp: conn.localDescription.sdp });
    }).catch(() => lost("could not make an offer"));
  }
  // The control channel is open: the Mac is there. Say so, then watch for the first picture; ask the Mac for a fresh frame, and
  // after a while make a new connection (H14). Every few seconds one console line says where the media stops.
  function waitForPicture(gen) {
    if (pictureOk) return;
    pictureSince = Date.now(); pictureAsks = 0; statsAt = 0;
    if (!everLive) { connectWords(Rules.connectedView); setChip("connecting", "Connected"); }
    console.info("greenroom hop: control channel open; waiting for the picture");
    clearInterval(pictureTimer);
    pictureTimer = setInterval(() => {
      if (gen !== connGen || pictureOk || ended) { clearInterval(pictureTimer); pictureTimer = 0; return; }
      const since = Date.now() - pictureSince, step = Rules.pictureStep(since, pictureAsks);
      if (Date.now() - statsAt >= Rules.STATS_EVERY_MS) { statsAt = Date.now(); logInbound(gen, since); }
      if (step === "ask") { pictureAsks++; try { chan.send(Rules.frameRequest); console.info("greenroom hop: asked the Mac for a fresh frame"); } catch (_) {} }
      else if (step === "reconnect") { clearInterval(pictureTimer); pictureTimer = 0; lost("no picture " + Math.round(since / 1000) + " s after the link opened"); }
    }, 1000);
  }
  function logInbound(gen, since) {
    if (!pc || !pc.getStats) return;
    const conn = pc;
    conn.getStats().then((report) => {
      if (gen !== connGen) return;
      const entries = []; report.forEach((v) => entries.push(v));
      const s = Rules.inboundSummary(entries);
      console.info("greenroom hop: " + Math.round(since / 1000) + " s, " + (s ? s.packets + " packets, " + s.received + " frames received, " + s.decoded + " decoded" + (s.width ? ", " + s.width + "x" + s.height : "") + (s.codec ? ", " + s.codec : "") + (s.decoder ? ", decoder " + s.decoder : "") : "no inbound video") +
        "; video " + el.video.videoWidth + "x" + el.video.videoHeight + " paused=" + el.video.paused + " ready=" + el.video.readyState + ". " + Rules.pictureDiagnosis(s));
    }).catch(() => {});
  }
  function onControl(text) {
    let m; try { m = JSON.parse(text); } catch (_) { return; }
    if (m.type === "beat" || m.type === "hello") lastBeat = Date.now();
  }
  // The watchdog: the Mac says `beat` every 2 s. Silence for 7 s while the link claims to be up (the Mac's network blipped, the
  // Wi-Fi roamed) is a dead link: rejoin by ourselves, with the backoff, keeping the last picture dimmed under "Reconnecting…".
  function startWatchdog(gen) {
    clearInterval(watchdog);
    watchdog = setInterval(() => { if (gen !== connGen) { clearInterval(watchdog); return; } if (Rules.beatStale(lastBeat, Date.now())) lost("no heartbeat from the Mac"); }, 1000);
  }
  // The first real picture: the stage replaces the set-up screens.
  // Not only `playing`: a decoded frame (loadeddata, resize, a video-frame callback) with a real size counts too.
  function gotPicture(why) {
    if (ended || !pc || !el.video.videoWidth) return;
    if (!pictureOk) console.info("greenroom hop: the picture is here (" + why + ", " + el.video.videoWidth + "x" + el.video.videoHeight + ")");
    pictureOk = true; clearInterval(pictureTimer); pictureTimer = 0;
    everLive = true; retryN = 0; setPhase("live"); setChip("live", "Connected");
    if (el.video.paused) { const p = el.video.play(); if (p && p.catch) p.catch(() => {}); }
  }
  el.video.addEventListener("playing", () => gotPicture("playing"));
  el.video.addEventListener("loadeddata", () => gotPicture("loadeddata"));
  el.video.addEventListener("resize", () => gotPicture("resize"));
  if (el.video.requestVideoFrameCallback) { const onFrame = () => { gotPicture("frame"); el.video.requestVideoFrameCallback(onFrame); }; el.video.requestVideoFrameCallback(onFrame); }

  // ---------- the local demo (localhost only): a pretend picture and one state at a time, no network
  function demoPicture() {
    const c = document.createElement("canvas"); c.width = 1920; c.height = 1080;
    const g = c.getContext("2d");
    const draw = () => {
      g.fillStyle = "#101828"; g.fillRect(0, 0, 1920, 1080);
      g.fillStyle = "#F9FAFB"; g.fillRect(160, 120, 1600, 800);
      g.fillStyle = "#101828"; g.font = "700 88px -apple-system, Segoe UI, sans-serif"; g.fillText("Quarterly results", 240, 290);
      g.fillStyle = "#475467"; g.font = "400 46px -apple-system, Segoe UI, sans-serif";
      ["Revenue up 12 percent", "Two new regions opened", "Hiring plan for next quarter"].forEach((t, i) => g.fillText("•  " + t, 260, 420 + i * 90));
      g.fillStyle = "#78C000"; g.fillRect(240, 770, 220, 12);
      g.fillStyle = "#101828"; g.fillRect(1180, 760, 520, 120);
      g.fillStyle = "#fff"; g.font = "600 34px -apple-system, Segoe UI, sans-serif"; g.fillText("Join: greenroom.catalystappsail.in", 1210, 810);
      g.fillStyle = "#98A2B3"; g.font = "400 28px -apple-system, Segoe UI, sans-serif"; g.fillText("Code 483 920 · " + new Date().toLocaleTimeString(), 1210, 850);
    };
    draw(); setInterval(draw, 500);
    return c;
  }
  function runDemo(state) {
    ended = false;
    if (state === "code") { showCode(""); return; }
    if (state === "start") { showStart("483920"); return; }
    if (state === "knock") { code = "483920"; el.knockCode.textContent = Rules.groupCode(code); setPhase("code"); screen("knock"); showKnock("pending"); setChip("connecting", "Waiting for the host"); return; }
    if (state === "connecting") { setPhase("code"); screen("connect"); setChip("connecting", "Connecting"); return; }
    if (state === "ended" || state === "taken" || state === "removed" || state === "closed") { showEnded({ ended: "ended", taken: "replaced", removed: "removed", closed: "closed" }[state]); return; }
    // live and reconnecting: a canvas stream in the real video element, so the fitting and the full screen are the real thing.
    el.video.srcObject = demoPicture().captureStream(10);
    const p = el.video.play(); if (p && p.catch) p.catch(() => {});
    everLive = true; setPhase(state === "reconnecting" ? "reconnecting" : "live");
  }

  // ---------- start
  (function start() {
    if (demo) { runDemo(demo); return; }
    const c = Rules.codeFromHash(location.hash);
    if (!CAN_HOP) { showTrouble(Rules.unsupportedLine); return; }
    if (!c) { showCode(""); return; }
    // A reload within the visit rejoins without knocking; otherwise the link's code waits for one press.
    resume(c).then((ok) => { if (ok) begin(c); else showStart(c); });
  })();
})();
