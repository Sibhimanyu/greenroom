// Greenroom presenter page on greenroom.onslate.in (docs/specs/stage-webrtc.md). Plain JS, no libraries.
// The page and the Mac meet through the Greenroom AppSail app (presenter code -> token, WebRTC signals over SSE), then talk
// straight over the local Wi-Fi: data channels `control`, `upload`, `slides`, and one video track for links and HTML decks.
// Two ways in: a PDF (sent to the Mac, which draws the slides; this page shows the Mac's pictures and says which slide) or a
// link / HTML deck (shown in this tab, the tab is captured and sent as video). Pure decisions are in rules.js and unzip.js.
"use strict";
(function () {
  const Rules = window.GreenroomRules, Unzip = window.GreenroomUnzip;
  const $ = (id) => document.getElementById(id);
  const API = "https://greenroom-50047860247.development.catalystappsail.in";
  const STAGE = API + "/api/stage";
  const ICE_SERVERS = [{ urls: ["stun:stun.l.google.com:19302", "stun:stun1.l.google.com:19302"] }];
  const MAX_UPLOAD = 200 * 1024 * 1024;     // the Mac refuses more
  const CHUNK = 16 * 1024;                  // upload and slide chunks on the data channels
  const CONNECT_TIMEOUT = 20000;
  const el = {
    chrome: $("chrome"), stage: $("stage"), codeScreen: $("codeScreen"), codeForm: $("codeForm"), pcode: $("pcode"), codeBtn: $("codeBtn"), codeMsg: $("codeMsg"), pname: $("pname"),
    knock: $("knock"), knockTitle: $("knockTitle"), knockHint: $("knockHint"), knockAgain: $("knockAgain"), knockCancel: $("knockCancel"),
    start: $("start"), conn: $("conn"), connText: $("connText"), leave: $("leaveBtn"),
    deck: $("deck"), web: $("web"), slide: $("slide"), wait: $("wait"), frame: $("frame"), webNote: $("webNote"),
    controls: $("controls"), pill: $("pill"), pillText: $("pillText"), count: $("count"), stop: $("stopBtn"), fs: $("fsBtn"),
    ovCard: $("ovCard"), ovTitle: $("ovTitle"), ovBody: $("ovBody"), ovQuestion: $("ovQuestion"), qText: $("qText"), qName: $("qName"),
    ovJoin: $("ovJoin"), jQr: $("jQr"), jAddr: $("jAddr"), jCode: $("jCode"),
    drop: $("drop"), file: $("file"), pick: $("pickBtn"), form: $("linkForm"), link: $("link"), linkBtn: $("linkBtn"), linkNote: $("linkNote"),
    helper: $("helper"), helperTitle: $("helperTitle"), helperBrowser: $("helperBrowser"), helperWays: $("helperWays"), helperRetry: $("helperRetry"), helperPdf: $("helperPdf"),
    startGate: $("startGate"), startBtn: $("startBtn"),
    progress: $("progress"), fill: $("progressFill"), progressText: $("progressText"), ready: $("readyBtn"), error: $("error"), hot: $("hot"),
  };
  const canFullscreen = !!(document.documentElement.requestFullscreen || document.documentElement.webkitRequestFullscreen);
  const canCapture = !!(navigator.mediaDevices && navigator.mediaDevices.getDisplayMedia);
  const store = { get(k) { try { return sessionStorage.getItem(k); } catch (_) { return null; } }, set(k, v) { try { sessionStorage.setItem(k, v); } catch (_) {} }, del(k) { try { sessionStorage.removeItem(k); } catch (_) {} } };

  // ---------- state
  let code = "", token = "", ended = true;                  // ended: no session (before the code is accepted, or it was ended on purpose)
  let connGen = 0, retryN = 0, retryTimer = 0, connectTimer = 0, lostTimer = 0, firstJoin = null;
  let es = null, esOpen = false, pollTimer = 0, lastSeq = 0, sigQueue = Promise.resolve(), pendingIce = [], haveRemote = false;
  let pc = null, videoTx = null, chan = { control: null, upload: null, slides: null }, controlOpen = false;
  let mode = null;                                          // null | "pdf" | "link"
  let deckCount = 0, cur = 0, deckTimer = 0, lastFile = null, uploadWait = null;
  let stream = null, presenting = false, lastOpt = null, tuneTimer = 0, lastTune = "", idleTimer = 0;
  let localDeck = null;                                     // { url } of a blob deck to revoke, or { id } of a cached zip deck

  // ---------- small helpers
  function showError(text) { el.error.textContent = text; el.error.hidden = !text; }
  function setConn(state, text) { el.conn.dataset.state = state; el.connText.textContent = text; setPill(state, text.replace(/^Connected to your Mac$/, "Connected")); }
  function setPill(state, text) { el.pill.dataset.state = state; el.pillText.textContent = text; }
  function enterFullscreen() {
    try { const r = document.documentElement.requestFullscreen ? document.documentElement.requestFullscreen() : document.documentElement.webkitRequestFullscreen(); if (r && r.catch) r.catch(() => {}); return r; } catch (_) { return null; }
  }
  function inFullscreen() { return !!(document.fullscreenElement || document.webkitFullscreenElement); }
  function leaveFullscreen() { try { if (inFullscreen()) (document.exitFullscreen || document.webkitExitFullscreen).call(document); } catch (_) {} }
  function screen(which) {                                  // "code" | "knock" | "start" | "deck" | "web"
    const onStage = which === "deck" || which === "web";
    el.chrome.hidden = onStage; el.stage.hidden = !onStage; document.body.classList.toggle("staging", onStage);
    el.codeScreen.hidden = which !== "code"; el.knock.hidden = which !== "knock"; el.start.hidden = which !== "start";
    el.deck.hidden = which !== "deck"; el.web.hidden = which !== "web"; el.controls.hidden = !onStage;
  }

  // The strip hides in full screen until the mouse moves.
  function wake() {
    el.controls.classList.remove("idle");
    clearTimeout(idleTimer);
    if (inFullscreen() && mode) idleTimer = setTimeout(() => el.controls.classList.add("idle"), 2500);
  }
  ["mousemove", "pointerdown", "keydown", "touchstart"].forEach((n) => document.addEventListener(n, wake, { passive: true }));
  el.hot.addEventListener("mousemove", wake);
  document.addEventListener("fullscreenchange", () => {
    el.fs.hidden = !canFullscreen || inFullscreen() || mode !== "pdf"; wake();
    // Some browsers leave full screen when sharing starts (or the presenter pressed Esc): ask again with a click.
    if (mode === "link" && stream && presenting && !inFullscreen()) showStart();
    setTimeout(focusFrame, 100);
  });

  // ---------- the code
  el.pcode.value = Rules.cleanCode(store.get("gr.pcode") || "");
  el.pcode.addEventListener("input", () => { const c = Rules.cleanCode(el.pcode.value); if (el.pcode.value !== c) el.pcode.value = c; codeMsg(""); });
  function codeMsg(text, bad) { el.codeMsg.textContent = text; el.codeMsg.className = "msg" + (bad ? " err" : ""); }
  el.pname.value = store.get("gr.pname") || "";
  el.codeForm.addEventListener("submit", (e) => {
    e.preventDefault();
    const c = Rules.cleanCode(el.pcode.value);
    if (!Rules.isCode(c)) { codeMsg("The code has six characters.", true); el.pcode.focus(); return; }
    store.set("gr.pname", Rules.cleanName(el.pname.value));
    begin(c);
  });
  // Ask to join with this code: the host sees a knock and answers Allow or Decline (docs/specs/stage-webrtc.md, S12).
  function begin(c) {
    code = c; ended = false; retryN = 0; el.codeBtn.disabled = true; codeMsg("Connecting…");
    firstJoin = (ok, message) => {
      firstJoin = null; el.codeBtn.disabled = false;
      if (!ok) { ended = true; screen("code"); codeMsg(message, true); return; }
      store.set("gr.pcode", code); codeMsg(""); showError(""); screen("start");
    };
    connect();
  }

  // ---------- the knock: waiting for the host
  let knockGen = 0, knockTimer = 0;
  function showKnock(state) {
    const v = Rules.knockView(state);
    el.knockTitle.textContent = v.title; el.knockAgain.hidden = !v.again; el.knockCancel.hidden = v.again;
    el.knockHint.hidden = v.again;
    if (v.again) { knockGen++; clearTimeout(knockTimer); el.codeBtn.disabled = false; firstJoin = null; ended = true; connGen++; }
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
    token = t; store.set("gr.ptoken", JSON.stringify({ code, token }));
    if (firstJoin) firstJoin(true);
    openSignals(gen); makePeer(gen);
  }
  el.knockAgain.addEventListener("click", () => { begin(code); });
  el.knockCancel.addEventListener("click", () => {
    knockGen++; clearTimeout(knockTimer); connGen++; ended = true; firstJoin = null;
    el.codeBtn.disabled = false; screen("code"); codeMsg(""); el.pcode.focus();
  });
  // A reload keeps the allowed token for the visit (sessionStorage): rejoin without knocking while it is still valid.
  (function resume() {
    let saved = null;
    try { saved = JSON.parse(store.get("gr.ptoken") || "null"); } catch (_) {}
    if (!saved || !Rules.isCode(saved.code) || typeof saved.token !== "string" || !saved.token) { store.del("gr.ptoken"); return; }
    el.pcode.value = saved.code; el.codeBtn.disabled = true; codeMsg("Reconnecting…");
    fetch(STAGE + "/" + saved.code + "/knock?t=" + encodeURIComponent(saved.token), { cache: "no-store" })
      .then((r) => r.json().catch(() => ({})).then((j) => ({ status: r.status, body: j })))
      .then((r) => {
        el.codeBtn.disabled = false; codeMsg("");
        if (r.status === 200 && r.body && r.body.state === "allowed") { token = saved.token; el.codeBtn.disabled = true; codeMsg("Reconnecting…"); begin(saved.code); }
        else store.del("gr.ptoken");
      }).catch(() => { el.codeBtn.disabled = false; codeMsg(""); });
  })();
  el.leave.addEventListener("click", () => endSession(""));

  // ---------- signalling (AppSail)
  // Cross-origin from here to the AppSail app, so every call is a "simple" request (text/plain body, no custom headers, the
  // presenter token in ?t=): a custom header would need a CORS preflight, and AppSail's gateway answers that without CORS headers.
  function apiPost(path, body, withToken) {
    return fetch(STAGE + path + (withToken ? "?t=" + encodeURIComponent(withToken) : ""), { method: "POST", cache: "no-store", headers: { "Content-Type": "text/plain;charset=UTF-8" }, body: JSON.stringify(body) })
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
    if (firstJoin === null) setConn("connecting", retryN ? "Reconnecting…" : "Connecting to your Mac…");
    const join = { presenterCode: code };
    if (token) join.presenterToken = token;                // a reconnect or reload with the allowed token does not knock again
    const nm = Rules.cleanName(el.pname.value); if (nm) join.name = nm;
    apiPost("/join", join).then((r) => {
      if (gen !== connGen || ended) return;
      if (r.status === 404) { const f = firstJoin; if (f) f(false, "That code is not valid, or the host is not in Stage right now."); else endSession("That code no longer works. Ask the host for the code."); return; }
      if (r.status === 200 && r.body && r.body.knockId && r.body.presenterToken) {
        if (firstJoin) { token = ""; waitForHost(gen, r.body.presenterToken); }
        else endSession("The host needs to let you in again. Enter the code to ask again.");
        return;
      }
      if (r.status !== 200 || !r.body || !r.body.presenterToken) {
        if (firstJoin && r.status === 429) { firstJoin(false, (r.body && r.body.error) || "Too many tries. Wait a minute, then try again."); return; }
        retryLater(gen); return;
      }
      token = r.body.presenterToken; store.set("gr.ptoken", JSON.stringify({ code, token }));
      if (firstJoin) firstJoin(true);
      openSignals(gen);
      makePeer(gen);
    }).catch(() => { if (gen !== connGen || ended) return; if (firstJoin) firstJoin(false, "Could not reach Greenroom. Check your internet connection."); else retryLater(gen); });
  }
  function retryLater(gen) {
    if (ended || gen !== connGen) return;
    clearTimeout(retryTimer);
    setConn(retryN >= 3 ? "problem" : "connecting", retryN >= 3 ? "Can’t reach your Mac. Same Wi-Fi? Is Greenroom on Stage?" : "Reconnecting…");
    retryTimer = setTimeout(() => { if (!ended) connect(); }, Rules.backoff(retryN++));
  }
  function lost(why) {
    if (ended) return;
    const gen = connGen;
    clearTimeout(connectTimer); clearTimeout(lostTimer);
    controlOpen = false; failPending("The connection to your Mac was lost.");
    retryLater(gen);
    if (why) console.info("greenroom: reconnecting:", why);
  }
  function teardownPeer() {
    clearTimeout(connectTimer); clearTimeout(lostTimer); closeSignals();
    controlOpen = false; failPending("The connection to your Mac was lost.");
    const old = pc; pc = null; videoTx = null; haveRemote = false; pendingIce = []; slideState.reset();
    Object.keys(chan).forEach((k) => { const c = chan[k]; chan[k] = null; if (c) { c.onopen = c.onclose = c.onmessage = c.onerror = null; try { c.close(); } catch (_) {} } });
    if (old) { old.onicecandidate = old.onconnectionstatechange = null; try { old.close(); } catch (_) {} }
  }
  function makePeer(gen) {
    const conn = new RTCPeerConnection({ iceServers: ICE_SERVERS });
    pc = conn;
    chan.control = conn.createDataChannel("control", { ordered: true });
    chan.upload = conn.createDataChannel("upload", { ordered: true });
    chan.slides = conn.createDataChannel("slides", { ordered: true });
    chan.upload.binaryType = "arraybuffer"; chan.slides.binaryType = "arraybuffer";
    // The first offer already carries a send-only video line, with no picture yet: "Start presenting" later puts the shared tab
    // on it (replaceTrack), so nothing has to be negotiated again and nothing reaches the Mac before that click.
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
      if (s === "failed" || s === "closed") lost("peer " + s);
      else if (s === "disconnected") lostTimer = setTimeout(() => { if (gen === connGen && conn.connectionState === "disconnected") lost("peer disconnected"); }, 4000);
    };
    const c = chan.control;
    c.onopen = () => { if (gen === connGen) onControlOpen(); };
    c.onclose = () => { if (gen === connGen && controlOpen) lost("control closed"); };
    c.onmessage = (ev) => { if (gen === connGen && typeof ev.data === "string") onControl(ev.data); };
    chan.slides.onmessage = (ev) => { if (gen === connGen) slideState.onMessage(ev.data); };
    connectTimer = setTimeout(() => { if (gen === connGen && !controlOpen) lost("no answer from the Mac"); }, CONNECT_TIMEOUT);
    conn.createOffer().then((offer) => conn.setLocalDescription(offer)).then(() => {
      if (gen !== connGen) return;
      sendSignal("offer", { type: "offer", sdp: conn.localDescription.sdp });
    }).catch(() => lost("could not make an offer"));
  }
  function onControlOpen() {
    clearTimeout(connectTimer);
    controlOpen = true; retryN = 0;
    setConn("live", "Connected to your Mac");
    // After a reconnect, carry on where we were: the last slide stays on screen the whole time.
    if (mode === "pdf") { sendControl({ type: "hello", mode: "pdf" }); if (deckCount > 0) { sendControl({ type: "goto", slide: cur }); show(cur); resyncDeck(); } }
    if (mode === "link") applyStream();
  }
  function sendControl(obj) { const c = chan.control; if (c && c.readyState === "open") { c.send(JSON.stringify(obj)); return true; } return false; }
  function onControl(text) {
    let m; try { m = JSON.parse(text); } catch (_) { return; }
    if (m.type === "deck") gotDeck(m.count | 0);
    else if (m.type === "loaded") { const w = uploadWait; uploadWait = null; if (w) w.resolve(m.count | 0); else gotDeck(m.count | 0); }
    else if (m.type === "overlay") setOverlay(m.kind, m.card);
    else if (m.type === "error") {
      const w = uploadWait; uploadWait = null;
      if (w) w.reject(new Error(String(m.message || "The Mac could not open that file.")));
      else if (mode) showStageNote(String(m.message || "The Mac reported a problem."));
      else showError(String(m.message || "The Mac reported a problem."));
    }
  }
  function failPending(message) {
    const w = uploadWait; uploadWait = null; if (w) w.reject(new Error(message));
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
    el.codeBtn.disabled = false; screen("code"); codeMsg(message || "", !!message); showError("");
  }

  // The top layer: cards the Mac pushes over the slides (or the framed page); a null card clears that kind. Text only,
  // never HTML. Kinds are independent: a question and the join card can both be up. The look is present.css.
  const reduceMotion = window.matchMedia && window.matchMedia("(prefers-reduced-motion: reduce)");
  function setShown(node, on) {
    clearTimeout(node._hideTimer);
    if (on) { node.hidden = false; void node.offsetWidth; node.classList.add("show"); }
    else {
      node.classList.remove("show");
      const wait = reduceMotion && reduceMotion.matches ? 0 : 280;
      node._hideTimer = setTimeout(() => { node.hidden = true; }, wait);
    }
  }
  function setOverlay(kind, card) {
    if (kind === "question") {
      if (card) { el.qText.textContent = String(card.text || ""); el.qName.textContent = String(card.name || ""); }
      setShown(el.ovQuestion, !!card);
    } else if (kind === "join") {
      if (card) {
        el.jAddr.textContent = String(card.address || ""); el.jCode.textContent = String(card.code || "");
        const qr = String(card.qr || "");
        if (qr.indexOf("data:image/png;base64,") === 0) el.jQr.src = qr; else el.jQr.removeAttribute("src");
      }
      setShown(el.ovJoin, !!card);
    } else {
      if (card) { el.ovTitle.textContent = String(card.title || ""); el.ovTitle.hidden = !card.title; el.ovBody.textContent = String(card.body || ""); }
      setShown(el.ovCard, !!card);
    }
  }
  function clearOverlays() { setOverlay("card", null); setOverlay("question", null); setOverlay("join", null); }
  function showStageNote(text) { el.webNote.hidden = false; el.webNote.textContent = text; setTimeout(() => { if (el.webNote.textContent === text) el.webNote.hidden = true; }, 8000); }

  // ---------- leaving a presentation (the session stays: back to the start screen)
  function resetPresenting() {
    mode = null; presenting = false; lastFile = null; lastOpt = null; deckCount = 0; cur = 0;
    clearTimeout(deckTimer); clearInterval(tuneTimer);
    el.startGate.hidden = true;
    stopCapture();
    leaveFullscreen();
    el.frame.src = "about:blank"; el.webNote.hidden = true; el.helper.hidden = true;
    dropLocalDeck();
    el.progress.hidden = true; el.ready.hidden = true; el.pick.disabled = false; el.linkBtn.disabled = !canCapture; clearOverlays();
    el.slide.removeAttribute("src"); slideState.reset(); slideState.clearCache();
  }
  // `finish`: Stop presenting, or a failure. The Mac is told (bye, then a fresh offer) so both sides start clean.
  function finish(message) {
    if (ended) return;
    resetPresenting();
    screen("start"); showError(message || "");
    sendSignal("bye").then(() => { if (!ended) { retryN = 0; connect(); } });
    setConn("connecting", "Reconnecting…");
  }
  el.stop.addEventListener("click", () => finish(""));

  // ---------- PDF
  function chooseFile(file) {
    showError("");
    if (!file) return;
    const name = (file.name || "").toLowerCase();
    if (/\.(key|keynote|pptx?|pages|odp)$/.test(name)) { showError("Export it as a PDF first, then upload the PDF."); return; }
    if (!(file.type === "application/pdf" || /\.(pdf|html?|zip)$/.test(name))) { showError("Upload a PDF, or an HTML deck (.html or .zip)."); return; }
    if (file.size > MAX_UPLOAD) { showError("That file is over 200 MB. Export a smaller one."); return; }
    if (file.size === 0) { showError("That file is empty."); return; }
    if (/\.html?$/.test(name)) { prepareHtmlDeck(file); return; }
    if (/\.zip$/.test(name) && file.type !== "application/pdf") { prepareZipDeck(file); return; }
    if (!controlOpen) { showError("Still connecting to your Mac. Wait for “Connected”, then try again."); return; }
    uploadPdf(file);
  }
  function waitLow(c) {
    return new Promise((resolve) => { const t = setTimeout(resolve, 250); c.onbufferedamountlow = () => { clearTimeout(t); c.onbufferedamountlow = null; resolve(); }; });
  }
  async function sendFile(file, onProgress) {
    const up = chan.upload;
    if (!up || up.readyState !== "open") throw new Error("The connection to your Mac was lost.");
    up.bufferedAmountLowThreshold = 256 * 1024;
    up.send(JSON.stringify({ type: "file", name: file.name, size: file.size, mime: file.type || "application/pdf" }));
    let sent = 0;
    for (let at = 0; at < file.size; at += 1 << 20) {
      const buf = new Uint8Array(await file.slice(at, Math.min(file.size, at + (1 << 20))).arrayBuffer());
      for (const range of Rules.chunks(buf.length, CHUNK)) {
        while (up.readyState === "open" && up.bufferedAmount > (1 << 20)) await waitLow(up);
        if (up.readyState !== "open") throw new Error("The connection to your Mac was lost.");
        up.send(buf.subarray(range[0], range[1]));
        sent += range[1] - range[0];
      }
      onProgress(sent / file.size);
    }
    up.send(JSON.stringify({ type: "end" }));
  }
  function uploadPdf(file) {
    el.progress.hidden = false; el.ready.hidden = true; el.fill.style.width = "0%"; el.progressText.textContent = "Sending " + file.name + "…";
    el.pick.disabled = true;
    sendControl({ type: "hello", mode: "pdf" });
    const loaded = new Promise((resolve, reject) => { uploadWait = { resolve, reject }; });
    const timeout = setTimeout(() => { const w = uploadWait; uploadWait = null; if (w) w.reject(new Error("The Mac took too long to open that file.")); }, 180000);
    sendFile(file, (p) => { const n = Math.round(100 * p); el.fill.style.width = n + "%"; el.progressText.textContent = "Sending " + file.name + ": " + n + "%"; })
      .then(() => { el.progressText.textContent = "Getting your slides ready…"; return loaded; })
      .then((count) => { clearTimeout(timeout); lastFile = file; beginDeck(count); })
      .catch((err) => { clearTimeout(timeout); uploadWait = null; el.pick.disabled = false; el.progress.hidden = true; showError(err && err.message ? err.message : "The upload failed."); });
  }
  function beginDeck(count) {
    mode = "pdf"; deckCount = 0; cur = 0;
    el.pick.disabled = false; el.progress.hidden = true;
    screen("deck");
    setPill(controlOpen ? "live" : "connecting", controlOpen ? "Connected" : "Reconnecting…");
    el.fs.hidden = !canFullscreen || inFullscreen();
    el.wait.hidden = false; el.wait.textContent = "Getting your slides ready…"; el.count.textContent = "";
    wake();
    gotDeck(count);
  }
  function gotDeck(count) {
    if (mode !== "pdf" || count < 1) return;
    clearTimeout(deckTimer);
    const first = deckCount === 0;
    deckCount = count;
    cur = first ? 0 : Rules.clampSlide(cur, 0, count);
    el.wait.hidden = true;
    show(cur); sendControl({ type: "goto", slide: cur });
  }
  // After a reconnect the Mac may have lost the deck. If it does not say so itself, send the file again.
  function resyncDeck() {
    clearTimeout(deckTimer);
    deckTimer = setTimeout(() => {
      if (mode !== "pdf" || !lastFile || !controlOpen) return;
      slideState.probe(cur).catch(() => { if (mode === "pdf" && lastFile && controlOpen) reupload(); });
    }, 4000);
  }
  function reupload() {
    const file = lastFile;
    sendControl({ type: "hello", mode: "pdf" });
    sendFile(file, () => {}).catch(() => {});
  }
  function step(s) {
    if (mode !== "pdf" || deckCount < 1) return;
    const next = Rules.clampSlide(cur, s, deckCount);
    if (next === cur) return;
    cur = next; show(cur); sendControl({ type: "goto", slide: cur });
  }

  // ---------- slide pictures over the `slides` channel: one request at a time, a few kept, the next one warmed
  const slideState = (function () {
    const cache = new Map();     // "n@w" -> object URL (insertion order = least recently used first)
    let inflight = null, queue = [], timer = 0;
    const KEEP = 12;
    const key = (n, w) => n + "@" + w;
    function touch(k) { const u = cache.get(k); cache.delete(k); cache.set(k, u); return u; }
    function remember(k, url) {
      cache.set(k, url);
      while (cache.size > KEEP) { const old = cache.keys().next().value; URL.revokeObjectURL(cache.get(old)); cache.delete(old); }
    }
    function pump() {
      const c = chan.slides;
      if (inflight || !c || c.readyState !== "open" || !queue.length) return;
      const next = queue.shift();
      inflight = { n: next.n, w: next.w, size: -1, got: 0, parts: [], resolve: next.resolve, reject: next.reject };
      c.send(JSON.stringify({ type: "slide", n: next.n, w: next.w }));
      clearTimeout(timer);
      timer = setTimeout(() => { const f = inflight; inflight = null; if (f) f.reject(new Error("The Mac did not send slide " + (f.n + 1) + ".")); pump(); }, 15000);
    }
    function fetchSlide(n, w, front) {
      const k = key(n, w);
      if (cache.has(k)) return Promise.resolve(touch(k));
      if (inflight && inflight.n === n && inflight.w === w) return new Promise((res, rej) => { const a = inflight.resolve, b = inflight.reject; inflight.resolve = (u) => { a(u); res(u); }; inflight.reject = (e) => { b(e); rej(e); }; });
      return new Promise((resolve, reject) => {
        const item = { n, w, resolve, reject, front };
        // The newest wanted slide goes first; older wanted ones nobody is looking at any more are dropped (warm-ups stay).
        if (front) { queue = queue.filter((q) => { if (q.front) { q.reject(new Error("reset")); return false; } return true; }); queue.unshift(item); } else queue.push(item);
        pump();
      });
    }
    function onMessage(data) {
      const f = inflight;
      if (!f) return;
      if (typeof data === "string") {
        let m; try { m = JSON.parse(data); } catch (_) { return; }
        if (m.type === "png" && m.n === f.n) { f.size = m.size | 0; if (f.size === 0) done(null, new Error("Slide " + (f.n + 1) + " could not be drawn.")); }
        else if (m.type === "error") done(null, new Error(String(m.message || "Slide could not be drawn.")));
        return;
      }
      if (f.size < 0) return;
      f.parts.push(data); f.got += data.byteLength;
      if (f.got >= f.size) done(new Blob(f.parts, { type: "image/png" }));
    }
    function done(blob, err) {
      const f = inflight; inflight = null; clearTimeout(timer);
      if (!f) return;
      if (blob) { const url = URL.createObjectURL(blob); remember(key(f.n, f.w), url); f.resolve(url); } else f.reject(err);
      pump();
    }
    return {
      fetchSlide, onMessage,
      // A picture the cache cannot already hold (one pixel narrower): proves the Mac still has the deck.
      probe(n) { return fetchSlide(n, Math.max(200, Rules.slideWidth(window.innerWidth, window.devicePixelRatio) - 1), true); },
      has(n, w) { return cache.has(key(n, w)); },
      reset() { clearTimeout(timer); const f = inflight; inflight = null; queue.forEach((q) => q.reject(new Error("reset"))); queue = []; if (f) f.reject(new Error("reset")); },
      clearCache() { cache.forEach((u) => URL.revokeObjectURL(u)); cache.clear(); },
    };
  })();
  // Shows slide i when its picture is here (the old picture stays until then), then warms the next one.
  function show(i, tries) {
    el.count.textContent = (i + 1) + " / " + deckCount;
    const w = Rules.slideWidth(window.innerWidth, window.devicePixelRatio);
    slideState.fetchSlide(i, w, true).then((url) => {
      if (i === cur && mode === "pdf") el.slide.src = url;
      if (i + 1 < deckCount) slideState.fetchSlide(i + 1, w, false).catch(() => {});
    }).catch((err) => {
      if (err && err.message === "reset") return;
      if (i === cur && mode === "pdf" && (tries || 0) < 8) setTimeout(() => { if (i === cur && mode === "pdf") show(i, (tries || 0) + 1); }, 800);
    });
  }
  document.addEventListener("keydown", (e) => {
    if (mode !== "pdf" || e.metaKey || e.ctrlKey || e.altKey) return;
    const s = Rules.keyStep(e.key, e.shiftKey);
    if (s) { e.preventDefault(); step(s); }
  });
  (function gestures() {
    let sx = 0, sy = 0, down = false;
    el.deck.addEventListener("pointerdown", (e) => { down = true; sx = e.clientX; sy = e.clientY; });
    el.deck.addEventListener("pointercancel", () => { down = false; });
    el.deck.addEventListener("pointerup", (e) => {
      if (!down) return; down = false;
      const dx = e.clientX - sx, dy = e.clientY - sy;
      const sw = Rules.swipeStep(dx, dy);
      if (sw) { step(sw); return; }
      if (Math.abs(dx) < 12 && Math.abs(dy) < 12) step(Rules.tapStep(e.clientX, window.innerWidth));
    });
  })();
  el.fs.addEventListener("click", () => enterFullscreen());
  el.pick.addEventListener("click", () => el.file.click());
  el.file.addEventListener("change", () => { chooseFile(el.file.files[0]); el.file.value = ""; });
  ["dragenter", "dragover"].forEach((n) => el.drop.addEventListener(n, (e) => { e.preventDefault(); el.drop.classList.add("over"); }));
  ["dragleave", "drop"].forEach((n) => el.drop.addEventListener(n, (e) => { e.preventDefault(); el.drop.classList.remove("over"); }));
  el.drop.addEventListener("drop", (e) => chooseFile(e.dataTransfer && e.dataTransfer.files[0]));
  el.drop.addEventListener("keydown", (e) => { if (e.target === el.drop && (e.key === "Enter" || e.key === " ")) { e.preventDefault(); el.file.click(); } });
  window.addEventListener("dragover", (e) => e.preventDefault());   // a file dropped off the box must not navigate away
  window.addEventListener("drop", (e) => e.preventDefault());

  // ---------- HTML decks, played from this computer
  const NOTE_DECK = "Click the slide, then use the arrow keys to move through your deck.";
  function readyToShare(opt) {
    el.progress.hidden = false; el.fill.style.width = "100%"; el.progressText.textContent = "Your deck is ready.";
    el.ready.hidden = false; el.ready.focus();
    el.ready.onclick = () => { el.ready.hidden = true; el.progress.hidden = true; beginShare(opt); };
  }
  function dropLocalDeck() {
    if (localDeck && localDeck.url) URL.revokeObjectURL(localDeck.url);
    if (localDeck && localDeck.id && window.caches) caches.delete("gr-deck").catch(() => {});
    localDeck = null;
  }
  function prepareHtmlDeck(file) {
    if (!canCapture) { showError("HTML decks need a laptop browser. Upload a PDF instead."); return; }
    dropLocalDeck();
    // A single page lives in its own blob address, in a frame with no access to this page.
    const url = URL.createObjectURL(new Blob([file], { type: "text/html" }));
    localDeck = { url };
    readyToShare({ deckSrc: url, site: "deckFile", hint: NOTE_DECK });
  }
  async function prepareZipDeck(file) {
    if (!canCapture) { showError("HTML decks need a laptop browser. Upload a PDF instead."); return; }
    if (!("serviceWorker" in navigator) || !window.caches || typeof DecompressionStream === "undefined") { showError("This browser cannot open a zip deck. Upload a single .html or a PDF."); return; }
    el.progress.hidden = false; el.ready.hidden = true; el.fill.style.width = "0%"; el.progressText.textContent = "Unpacking " + file.name + "…"; el.pick.disabled = true;
    try {
      dropLocalDeck();
      const buf = new Uint8Array(await file.arrayBuffer());
      const list = Unzip.list(buf).filter((e) => !e.dir);
      const root = Unzip.commonRoot(list.map((e) => e.name));
      const names = list.map((e) => e.name.slice(root.length));
      const entry = Unzip.entryPage(names);
      if (!entry) throw new Error("There is no .html page in that zip.");
      const id = Array.from(crypto.getRandomValues(new Uint8Array(8)), (b) => (b < 16 ? "0" : "") + b.toString(16)).join("");
      const prefix = "/present/deck/" + id + "/";
      const reg = await navigator.serviceWorker.register("/present/deck/sw.js", { scope: "/present/deck/" });
      await activated(reg);
      await caches.delete("gr-deck");
      const cache = await caches.open("gr-deck");
      let total = 0;
      for (let i = 0; i < list.length; i++) {
        const e = list[i], name = names[i];
        let bytes = await Unzip.read(buf, e);
        total += bytes.length;
        if (total > Unzip.MAX_BYTES) throw new Error("That zip unpacks to more than 1 GB.");
        const type = Unzip.mimeFor(name);
        if (/^text\/(html|css)/.test(type)) { const text = new TextDecoder("utf-8").decode(bytes); bytes = new TextEncoder().encode(/^text\/html/.test(type) ? Unzip.rewriteHtml(text, prefix) : Unzip.rewriteCss(text, prefix)); }
        await cache.put(new Request(location.origin + enc(prefix + name)), new Response(bytes, { headers: { "Content-Type": type } }));
        el.fill.style.width = Math.round(100 * (i + 1) / list.length) + "%";
      }
      localDeck = { id };
      el.pick.disabled = false;
      readyToShare({ deckSrc: enc(prefix + entry), site: "deckZip", hint: NOTE_DECK });
    } catch (err) {
      el.pick.disabled = false; el.progress.hidden = true;
      showError(err && err.message ? err.message : "That zip could not be opened.");
    }
  }
  // One spelling of a deck path, shared with deck/sw.js, so what was stored is what is looked up.
  function enc(p) { return encodeURI(p).replace(/[?#]/g, (c) => encodeURIComponent(c)); }
  function activated(reg) {
    return new Promise((resolve, reject) => {
      const sw = reg.active || reg.waiting || reg.installing;
      if (!sw) { reject(new Error("The deck player could not start.")); return; }
      if (sw.state === "activated") { resolve(); return; }
      const t = setTimeout(() => reject(new Error("The deck player could not start.")), 10000);
      sw.addEventListener("statechange", () => { if (sw.state === "activated") { clearTimeout(t); resolve(); } else if (sw.state === "redundant") { clearTimeout(t); reject(new Error("The deck player could not start.")); } });
    });
  }

  // ---------- link (and HTML deck) : the tab is shared and sent as video
  if (!canCapture) { el.linkNote.hidden = false; el.linkNote.textContent = "Links need a laptop browser. Upload a PDF instead."; el.linkBtn.disabled = true; el.link.disabled = true; }
  el.form.addEventListener("submit", (e) => {
    e.preventDefault(); showError("");
    const r = Rules.normalizeLink(el.link.value);
    if (!r) { showError("That does not look like a link."); return; }
    if (!canCapture) { showError("Links need a laptop browser. Upload a PDF instead."); return; }
    beginShare({ url: r.url, hint: r.hint, ask: r.probe || r.look ? r.original : null, site: r.site });
  });

  // Click one (the "Share this tab" button): getDisplayMedia is called first, straight from the click, with nothing awaited
  // before it. The frame loads meanwhile. Click two ("Start presenting", `startPresenting`) goes full screen and only then does
  // anything reach the Mac. `opt`: { url, hint, ask, site } for a link, or { deckSrc, site, hint } for an HTML deck.
  function beginShare(opt) {
    let media;
    // TODO(audio): pass audio: true here (and send an audio track) when the slides' sound should reach the meeting.
    try { media = navigator.mediaDevices.getDisplayMedia({ video: { frameRate: { ideal: 30, max: 30 }, width: { max: 1920 }, height: { max: 1080 } }, audio: false, preferCurrentTab: true, selfBrowserSurface: "include" }); }
    catch (err) { media = Promise.reject(err); }
    mode = "link"; presenting = false; lastOpt = opt;
    screen("web"); el.fs.hidden = true; el.count.textContent = "";
    loadFrame(opt);
    el.webNote.hidden = false; el.webNote.textContent = (opt && opt.hint) || "If this site refuses to show here, stop and upload a PDF of your slides instead.";
    setTimeout(() => { if (mode === "link") el.webNote.hidden = true; }, 12000);
    setPill("connecting", "Choose what to share…");
    wake();
    media.then((s) => {
      if (mode !== "link") { s.getTracks().forEach((t) => t.stop()); return; }
      stream = s;
      s.getVideoTracks()[0].addEventListener("ended", () => { if (stream === s && mode === "link") finish("Sharing stopped."); });
      showStart();   // nothing is sent until this is clicked, so the button never reaches the meeting
    }).catch((err) => finish(err && err.name === "NotAllowedError" ? "Sharing was not allowed, so nothing was sent. Try again and pick “This tab”." : "Could not share the tab: " + (err && err.message)));
  }
  function loadFrame(opt) {
    el.frame.setAttribute("sandbox", Rules.frameSandbox(opt.site));
    el.frame.setAttribute("allow", Rules.frameAllow(opt.site));
    lastOpt = opt;
    const open = (src) => { if (mode === "link") el.frame.src = src; };
    if (opt.deckSrc) { open(opt.deckSrc); return; }
    if (opt.ask) {
      apiPost("/link", { url: opt.ask }, token)
        .then((r) => {
          const m = r.body;
          if (r.status !== 200 || !m) { open(opt.url); return; }
          if (m.mode === "invalid") { finish(m.error); return; }
          showHelper(m.mode === "blocked" ? m.reason : null);
          if (m.mode === "mirror" && m.src) open(API + m.src); else open(m.src || opt.url);
        }).catch(() => open(opt.url));
    } else open(opt.url);
  }
  // The frame loads even for a private deck (a browser that lets Google's frame use the presenter's sign-in shows it); the
  // strip above it says what to do if Google shows its own error. It goes when "Start presenting" is pressed.
  function showHelper(reason) {
    const card = reason ? Rules.blockCard(reason, Rules.browserOf(navigator.userAgent)) : null;
    if (!card || mode !== "link" || presenting) { el.helper.hidden = true; return; }
    el.helperTitle.textContent = card.title;
    el.helperBrowser.textContent = card.browserStep; el.helperBrowser.hidden = !card.browserStep;
    el.helperWays.textContent = "";
    card.ways.forEach((w) => { const li = document.createElement("li"); li.textContent = w; el.helperWays.appendChild(li); });
    el.helper.hidden = false;
  }
  el.helperRetry.addEventListener("click", () => { if (mode === "link" && lastOpt) { el.frame.src = "about:blank"; loadFrame(lastOpt); } });
  el.helperPdf.addEventListener("click", () => { finish(""); el.file.click(); });
  function showStart() {
    presenting = false; detachTrack();
    el.startGate.hidden = false; el.startBtn.focus();
    setPill(controlOpen ? "live" : "connecting", "Ready");
  }
  // Click two: full screen in its own click, then the frame gets the keys and the tab starts streaming.
  function startPresenting() {
    enterFullscreen();
    el.startGate.hidden = true;
    presenting = true; el.helper.hidden = true;
    applyStream();
    focusFrame(); setTimeout(focusFrame, 150);
  }
  el.startBtn.addEventListener("click", startPresenting);
  // Keys go to the deck: the frame takes focus when it loads and when full screen changes.
  function focusFrame() { if (mode !== "link") return; try { el.frame.focus(); if (el.frame.contentWindow) el.frame.contentWindow.focus(); } catch (_) {} }
  el.frame.addEventListener("load", () => { if (el.frame.src && el.frame.src !== "about:blank") focusFrame(); });

  // The shared tab goes onto the send-only video line, once the Mac is there and "Start presenting" was clicked. Runs again after
  // a reconnect (the same shared tab keeps going).
  function applyStream() {
    if (mode !== "link" || !presenting || !stream) return;
    if (!controlOpen || !videoTx) { setPill("connecting", "Connecting…"); return; }
    sendControl({ type: "hello", mode: "stream" });
    const track = stream.getVideoTracks()[0];
    if (!track || track.readyState !== "live") { finish("Sharing stopped."); return; }
    track.contentHint = "detail";
    videoTx.sender.replaceTrack(track).then(() => { tune(true); clearInterval(tuneTimer); tuneTimer = setInterval(() => tune(false), 2000); setPill("live", "Streaming"); })
      .catch(() => setPill("problem", "Could not send the picture"));
  }
  function detachTrack() { clearInterval(tuneTimer); lastTune = ""; try { if (videoTx && videoTx.sender) videoTx.sender.replaceTrack(null).catch(() => {}); } catch (_) {} }
  function stopCapture() { detachTrack(); if (stream) { stream.getTracks().forEach((t) => t.stop()); stream = null; } }
  // 1080p30 at most, 6 Mbps, whatever the tab's real size: the picture is scaled down, never up.
  function tune(force) {
    const sender = videoTx && videoTx.sender, track = stream && stream.getVideoTracks()[0];
    if (!sender || !track) return;
    const st = track.getSettings ? track.getSettings() : {};
    const scale = Rules.scaleDown(st.width, st.height), sig = scale + "|" + (st.frameRate || 0);
    if (!force && sig === lastTune) return;
    const p = sender.getParameters();
    if (!p.encodings || !p.encodings.length) p.encodings = [{}];
    p.encodings[0].maxBitrate = 6000000; p.encodings[0].maxFramerate = 30; p.encodings[0].scaleResolutionDownBy = scale;
    sender.setParameters(p).then(() => { lastTune = sig; }).catch(() => {});
  }

  window.addEventListener("pagehide", () => { if (!ended && token) { byeNow(); } });
  screen("code");
  if (!window.RTCPeerConnection) { el.codeBtn.disabled = true; codeMsg("This browser cannot present. Use a recent Chrome, Edge, Safari or Firefox.", true); }
})();
