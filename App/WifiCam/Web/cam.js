// Greenroom phone camera: streams this phone's camera to the Mac over local wifi.
// Protocol: .context/wificam/PROTOCOL.md. One file, no libraries.
"use strict";
(function () {
  // ---------- constants ----------
  // R50.5: 720p at 30 fps, key frame every 2 s, about 2.5 Mbps that steps down when the wifi cannot keep up.
  // `long` is the long side of the picture, whichever way the phone is held.
  const QUALITY = { 720: { long: 1280, bitrate: 2.5e6 }, 1080: { long: 1920, bitrate: 5e6 } };
  const BUF_LIMIT = 256 * 1024;        // R50.3: backpressure: above this many unsent bytes, frames are dropped, not queued
  const KEY_EVERY_MS = 2000;
  const JPEG_FPS = 15;
  const PING_EVERY_MS = 2000;          // R50.3: both sides ping; the Mac answers with a "pong" message
  const MAC_SILENT_MS = 10000;         // no message from the Mac for this long: the socket is dead, reconnect
  const ORIENT_DEBOUNCE_MS = 300;      // R50.2: a turn settles before the encoder is rebuilt
  const SCALE_STEPS = [1, 0.7, 0.5, 0.35];  // R50.3: bitrate steps when the socket stays backed up
  const token = new URLSearchParams(location.search).get("k") || "";

  // ---------- elements ----------
  const $ = (id) => document.getElementById(id);
  const startScreen = $("start"), liveScreen = $("live"), startBtn = $("startBtn"), errorEl = $("error");
  const video = $("preview"), pill = $("pill"), pillText = $("pillText");
  const notice = $("notice"), noticeText = $("noticeText"), noticeBtn = $("noticeBtn");
  const flipBtn = $("flipBtn"), stopBtn = $("stopBtn"), q720 = $("q720"), q1080 = $("q1080");

  // ---------- state ----------
  let facing = "environment", quality = 720;
  let stream = null, track = null, running = false, hidden = document.hidden;
  let ws = null, ended = "", welcomed = false, macName = "", inUse = false, connState = "connecting";
  let retry = 0, quickFails = 0, reconnectTimer = 0, pingTimer = 0;
  let pipe = null;          // current encode pipeline {codec,width,height,fps,stop()}
  let gen = 0;              // bumps whenever the pipeline is rebuilt; old loops check it
  let forceKey = true, droppingDelta = true, lastKeyAt = 0, lastConfigMsg = null;
  let encErrors = 0, errorSince = 0, preferJpeg = false, restartTimer = 0, wakeLock = null, noticeTimer = 0, camBusy = false;
  let lastMacMsg = 0, lastClose = null, openedAt = 0, notesQueue = [], statTimer = 0;
  let scaleStep = 0, dropsSec = 0, calmSecs = 0, sentFrames = 0, droppedFrames = 0, sentBytes = 0, recheckTimer = 0;

  const ua = navigator.userAgent || "";
  const isApple = /iPhone|iPad|iPod/i.test(ua) || (/Macintosh/.test(ua) && navigator.maxTouchPoints > 1);
  const isAndroid = /Android/i.test(ua);
  const isMobile = isApple || isAndroid;
  const kind = isMobile ? "phone" : "browser";           // R47.1: a phone (or tablet) or a computer's browser
  const deviceLabel = /iPad/i.test(ua) ? "iPad" : isApple ? "iPhone" : isAndroid ? "Android"
    : /Edg\//.test(ua) ? "Edge" : /Firefox\//.test(ua) ? "Firefox" : /Chrome\//.test(ua) ? "Chrome" : /Safari\//.test(ua) ? "Safari" : "Browser";

  // R47.1: this page's own id, kept in localStorage so the Mac remembers it. A page that cannot store it uses one for this visit.
  function deviceId() {
    const key = "greenroomDeviceId";
    try { const known = localStorage.getItem(key); if (known) return known; } catch (_) {}
    let id;
    try { id = crypto.randomUUID(); } catch (_) { id = Array.from({ length: 16 }, () => Math.floor(Math.random() * 256).toString(16).padStart(2, "0")).join(""); }
    try { localStorage.setItem(key, id); } catch (_) {}
    return id;
  }
  const myId = deviceId();

  // R50.1: lines for the Mac's log (it writes them as "phone says: ..."). Kept briefly while the socket is down.
  function note(text) {
    try {
      const msg = JSON.stringify({ type: "note", text: String(text).slice(0, 280) });
      if (ws && ws.readyState === 1) ws.send(msg);
      else { notesQueue.push(msg); if (notesQueue.length > 12) notesQueue.shift(); }
    } catch (_) {}
  }
  // R50.1: always say why before closing, so the Mac can log it.
  function closeWith(sock, code, reason) {
    if (!sock) return;
    try { if (sock.readyState === 1) sock.send(JSON.stringify({ type: "bye", reason: reason })); } catch (_) {}
    try { sock.close(code, reason); } catch (_) {}
  }
  // R50.2: a script error never closes the socket; it is reported and the page carries on.
  window.addEventListener("error", (e) => note("script error: " + (e && e.message) + " @" + (e && e.lineno)));
  window.addEventListener("unhandledrejection", (e) => note("unhandled rejection: " + (e && e.reason && (e.reason.message || e.reason))));

  // ---------- small UI helpers ----------
  function showError(msg) { errorEl.textContent = msg; errorEl.hidden = !msg; }
  function showNotice(msg, ms, btnLabel, btnFn) {
    clearTimeout(noticeTimer);
    noticeText.textContent = msg; notice.hidden = !msg;
    noticeBtn.hidden = !btnLabel;
    if (btnLabel) { noticeBtn.textContent = btnLabel; noticeBtn.onclick = btnFn; }
    if (msg && ms) noticeTimer = setTimeout(() => { notice.hidden = true; }, ms);
  }
  function setPill(state, text) { pill.dataset.state = state; pillText.textContent = text; }
  function updatePill() {
    if (connState === "unreachable") return setPill("problem", "Can\u2019t reach " + (macName || "the Mac") + ". Same wifi?");
    if (connState === "notpaired") return setPill("problem", "Not paired: scan the code on the Mac");
    if (connState === "busy") return setPill("problem", "Another phone is the camera right now");
    if (connState === "replaced") return setPill("problem", "Another phone took over");
    if (connState === "open") return inUse ? setPill("recording", "In the recording") : setPill("live", "Live on " + (macName || "the Mac"));
    setPill(connState === "reconnecting" ? "reconnecting" : "connecting", connState === "reconnecting" ? "Reconnecting…" : "Connecting…");
  }
  function showScreen(live) { startScreen.hidden = live; liveScreen.hidden = !live; }
  function syncQualityUI() {
    q720.setAttribute("aria-pressed", String(quality === 720));
    q1080.setAttribute("aria-pressed", String(quality === 1080));
    flipBtn.textContent = facing === "environment" ? "Back" : "Front";
    video.classList.toggle("mirror", facing === "user");   // preview only; the stream is not mirrored
  }

  // ---------- camera ----------
  function cameraErrorText(e) {
    const name = (e && e.name) || "";
    if (name === "NotAllowedError" || name === "SecurityError") {
      return isApple
        ? "The camera is blocked. Open Settings > Safari > Camera, choose Ask or Allow, then reload this page."
        : "The camera is blocked. Tap the lock icon next to the address, choose Permissions, allow Camera, then reload this page.";
    }
    if (name === "NotFoundError" || name === "DevicesNotFoundError") return "This phone has no camera Greenroom can use.";
    if (name === "NotReadableError" || name === "TrackStartError") return "The camera is busy. Close other apps that use it, then try again.";
    return "The camera did not start (" + (name || "unknown error") + "). Try again.";
  }
  function stopCamera() {
    if (track) track.onended = null;
    if (stream) stream.getTracks().forEach((t) => t.stop());
    stream = null; track = null; video.srcObject = null;
  }
  async function gum(videoConstraints) { return navigator.mediaDevices.getUserMedia({ audio: false, video: videoConstraints }); }
  async function startCamera() {
    if (camBusy) return; camBusy = true;
    try {
      teardownPipeline(); stopCamera();                   // iOS wants the old track gone first
      const q = QUALITY[quality];
      try {
        stream = await gum({ facingMode: { ideal: facing }, width: { ideal: q.long }, height: { ideal: Math.round(q.long * 9 / 16) }, frameRate: { ideal: 30 } });
      } catch (e) {
        if (e && e.name === "OverconstrainedError") stream = await gum({ facingMode: { ideal: facing } });
        else throw e;
      }
      track = stream.getVideoTracks()[0];
      track.onended = () => {                             // another app took the camera, or the phone stopped it
        note("camera track ended");
        if (!running) return;
        showNotice("The camera stopped. Another app may be using it.", 0, "Try again", () => { showNotice(""); startCamera().catch(fail); });
        if (!document.hidden) setTimeout(() => { if (running && (!track || track.readyState === "ended")) startCamera().then(() => showNotice("")).catch(() => {}); }, 800);
      };
      track.onmute = () => { note("camera muted by the phone"); if (running) showNotice("The phone paused the camera. Keep this page open and in front."); };
      track.onunmute = () => { note("camera running again"); showNotice(""); forceKey = true; droppingDelta = true; scheduleCheck(); };
      note("camera " + JSON.stringify(track.getSettings ? { w: track.getSettings().width, h: track.getSettings().height, fps: track.getSettings().frameRate, facing } : {}));
      video.srcObject = stream;
      try { await video.play(); } catch (_) { /* autoplay muted is normally allowed */ }
      if (!video.videoWidth) await new Promise((res) => { video.onloadedmetadata = res; setTimeout(res, 2000); });
      await setupPipeline();
    } finally { camBusy = false; }
  }

  // ---------- encode pipeline ----------
  const even = (n) => Math.max(2, Math.floor(n / 2) * 2);
  function pixelSize() {                                  // the pixels actually delivered (rotation-correct)
    const s = track ? track.getSettings() : {};
    const w = video.videoWidth || s.width || 1280, h = video.videoHeight || s.height || 720;
    return { w: even(w), h: even(h), fps: Math.round(s.frameRate || 30) };
  }
  // R50.2, R50.5: the picture is sent the way the phone is held, shrunk to fit the quality's long side; never stretched.
  function encodeSize(w, h) {
    const k = Math.min(1, QUALITY[quality].long / Math.max(w, h));
    return { w: even(w * k), h: even(h * k) };
  }
  function teardownPipeline() {
    gen++; clearTimeout(restartTimer);
    if (pipe) { try { pipe.stop(); } catch (_) {} pipe = null; }
  }
  // R50.2: one debounced place decides whether the picture changed shape (a turn, a resize); `force` rebuilds anyway.
  function scheduleCheck(force) {
    clearTimeout(restartTimer);
    restartTimer = setTimeout(() => {
      if (!running || !track || camBusy) return;
      const p = pixelSize();
      if (!force && pipe && pipe.srcW === p.w && pipe.srcH === p.h) return;
      note("picture " + (pipe ? pipe.srcW + "x" + pipe.srcH : "none") + " -> " + p.w + "x" + p.h + (force ? " (forced)" : ""));
      setupPipeline().catch((e) => { note("rebuild failed: " + (e && e.message)); scheduleCheck(true); });
    }, force ? 150 : ORIENT_DEBOUNCE_MS);
  }
  function onTurn() {                                     // the phone turned: iOS reports the new size a moment late
    scheduleCheck();
    clearTimeout(recheckTimer);
    recheckTimer = setTimeout(scheduleCheck, 1200);
  }
  async function pickH264(w, h, bitrate) {
    if (preferJpeg || typeof VideoEncoder === "undefined" || typeof VideoFrame === "undefined") return null;
    const big = w * h > 1280 * 720;
    const tries = big ? ["avc1.640028", "avc1.42E028"] : ["avc1.64001F", "avc1.42E01F"];   // High then Baseline
    for (const codec of tries) {
      for (const hw of ["prefer-hardware", "no-preference"]) {
        const cfg = { codec, width: w, height: h, bitrate, framerate: 30, latencyMode: "realtime", avc: { format: "avc" }, hardwareAcceleration: hw };
        try { const r = await VideoEncoder.isConfigSupported(cfg); if (r && r.supported) return cfg; } catch (_) {}
      }
    }
    return null;
  }
  async function setupPipeline() {
    teardownPipeline();
    const myGen = gen, src = pixelSize(), e = encodeSize(src.w, src.h);
    const cfg = await pickH264(e.w, e.h, QUALITY[quality].bitrate * SCALE_STEPS[scaleStep]);
    if (myGen !== gen) return;
    lastConfigMsg = null; forceKey = true; droppingDelta = true;
    pipe = cfg ? startH264(cfg, src.w, src.h, src.fps, myGen) : startJpeg(src.w, src.h, myGen);
    pipe.srcW = src.w; pipe.srcH = src.h;
    note("encoder " + pipe.codec + " " + pipe.width + "x" + pipe.height + " from " + src.w + "x" + src.h + (cfg ? " " + cfg.codec + " " + cfg.hardwareAcceleration + " " + Math.round(cfg.bitrate / 1000) + " kbps" : ""));
    sendHello();
  }

  function canSend() { return running && !hidden && ws && ws.readyState === 1; }
  function backedUp() { return ws && ws.bufferedAmount > BUF_LIMIT; }
  function sendFrame(kind, tsMicros, payload) {           // header: kind + 8-byte big-endian microseconds
    const buf = new ArrayBuffer(9 + payload.byteLength);
    const dv = new DataView(buf);
    dv.setUint8(0, kind); dv.setBigUint64(1, BigInt(Number.isFinite(tsMicros) ? Math.max(0, Math.round(tsMicros)) : 0), false);
    new Uint8Array(buf, 9).set(payload);
    ws.send(buf);
    sentFrames++; sentBytes += buf.byteLength;
  }
  const b64 = (u8) => { let s = ""; for (let i = 0; i < u8.length; i++) s += String.fromCharCode(u8[i]); return btoa(s); };

  function startH264(cfg, w, h, fps, myGen) {
    let enc, reader = null, vfcId = 0, rafId = 0, stopped = false, lastFeed = 0;
    const sameSize = cfg.width === w && cfg.height === h;   // else the picture is drawn smaller on a canvas first
    const nowMs = () => performance.now();
    enc = new VideoEncoder({
      output: (chunk, meta) => {
        if (stopped || myGen !== gen) return;
        if (meta && meta.decoderConfig && meta.decoderConfig.description) {
          const d = meta.decoderConfig.description;
          lastConfigMsg = JSON.stringify({ type: "config", codec: cfg.codec, width: cfg.width, height: cfg.height,
            description: b64(new Uint8Array(d.buffer ? d.buffer.slice(d.byteOffset, d.byteOffset + d.byteLength) : d)) });
          if (canSend()) ws.send(lastConfigMsg);           // always before the key frame that follows
        }
        if (!canSend()) return;
        const isKey = chunk.type === "key";
        if (!isKey && (droppingDelta || backedUp())) { if (backedUp()) { dropsSec++; droppedFrames++; } droppingDelta = true; forceKey = true; return; }
        if (isKey) droppingDelta = false;
        const data = new Uint8Array(chunk.byteLength); chunk.copyTo(data);
        sendFrame(isKey ? 1 : 2, chunk.timestamp, data);
      },
      error: (e) => {
        if (stopped || myGen !== gen) return;
        const now = performance.now();
        if (now - errorSince > 20000) { errorSince = now; encErrors = 0; }
        encErrors++;
        note("encoder error #" + encErrors + ": " + (e && (e.name + " " + e.message)));
        if (encErrors >= 3) { preferJpeg = true; note("falling back to JPEG"); }
        scheduleCheck(true);                              // rebuild; the socket stays open
      },
    });
    enc.configure(cfg);

    // Feed one frame; always closes it.
    function feed(frame) {
      try {
        if (!canSend() || enc.state !== "configured" || enc.encodeQueueSize > 4) return;
        if (backedUp()) { dropsSec++; droppedFrames++; droppingDelta = true; forceKey = true; return; }
        const t = nowMs(), key = forceKey || t - lastKeyAt >= KEY_EVERY_MS;
        if (key) { forceKey = false; lastKeyAt = t; }
        enc.encode(frame, { keyFrame: key });
      } catch (e) { note("encode threw: " + (e && e.message)); scheduleCheck(true); } finally { frame.close(); }
    }

    const useProcessor = sameSize && typeof MediaStreamTrackProcessor !== "undefined";
    let started = false;
    if (useProcessor) {
      try {
        const proc = new MediaStreamTrackProcessor({ track });
        reader = proc.readable.getReader(); started = true;
        (async () => {
          while (!stopped && myGen === gen) {
            const r = await reader.read().catch(() => ({ done: true }));
            if (r.done || !r.value) break;
            const f = r.value;
            if (even(f.displayWidth) !== w || even(f.displayHeight) !== h) { f.close(); scheduleCheck(); continue; }
            feed(f);
          }
        })();
      } catch (_) { started = false; }
    }
    if (!started) {                                       // iOS Safari: draw the <video> into a canvas
      const cv = document.createElement("canvas"); cv.width = cfg.width; cv.height = cfg.height;
      const ctx = cv.getContext("2d", { alpha: false });
      const hasVfc = "requestVideoFrameCallback" in video;
      const tick = () => {
        if (stopped || myGen !== gen) return;
        schedule();
        const t = nowMs();
        if (!hasVfc && t - lastFeed < 28) return;         // rAF runs at display rate; hold to ~30 fps
        lastFeed = t;
        if (!canSend()) return;
        if (even(video.videoWidth) !== w || even(video.videoHeight) !== h) { scheduleCheck(); return; }
        ctx.drawImage(video, 0, 0, cfg.width, cfg.height);
        feed(new VideoFrame(cv, { timestamp: Math.round(t * 1000) }));
      };
      const schedule = () => { if (hasVfc) vfcId = video.requestVideoFrameCallback(tick); else rafId = requestAnimationFrame(tick); };
      schedule();
    }
    return {
      codec: "h264", width: cfg.width, height: cfg.height, fps: Math.min(fps, 30),
      setBitrate(b) {                                     // R50.3: same size, lower bitrate; the Mac's decoder is unaffected
        try { if (enc.state === "configured") { enc.configure(Object.assign({}, cfg, { bitrate: b })); forceKey = true; } } catch (_) {}
      },
      stop() {
        stopped = true;
        if (reader) reader.cancel().catch(() => {});
        if (vfcId && video.cancelVideoFrameCallback) video.cancelVideoFrameCallback(vfcId);
        if (rafId) cancelAnimationFrame(rafId);
        try { if (enc.state !== "closed") enc.close(); } catch (_) {}
      },
    };
  }

  // JPEG fallback: about 15 fps, long side 1280, quality 0.7, kind 3.
  function startJpeg(w, h, myGen) {
    const scale = Math.min(1, 1280 / Math.max(w, h));
    const cw = even(w * scale), ch = even(h * scale);
    const cv = document.createElement("canvas"); cv.width = cw; cv.height = ch;
    const ctx = cv.getContext("2d", { alpha: false });
    let busy = false;
    const timer = setInterval(() => {
      if (myGen !== gen || busy || !canSend() || backedUp()) return;
      if (even(video.videoWidth) !== w || even(video.videoHeight) !== h) { scheduleCheck(); return; }
      busy = true;
      const ts = performance.now() * 1000;
      ctx.drawImage(video, 0, 0, cw, ch);
      cv.toBlob(async (blob) => {
        try { if (blob && myGen === gen && canSend()) sendFrame(3, ts, new Uint8Array(await blob.arrayBuffer())); }
        catch (_) {} finally { busy = false; }
      }, "image/jpeg", 0.7);
    }, 1000 / JPEG_FPS);
    return { codec: "jpeg", width: cw, height: ch, fps: JPEG_FPS, stop() { clearInterval(timer); } };
  }

  // ---------- websocket ----------
  function sendHello() {
    if (!pipe || !ws || ws.readyState !== 1) return;
    ws.send(JSON.stringify({ type: "hello", id: myId, token: token, kind: kind, device: deviceLabel, codec: pipe.codec, width: pipe.width, height: pipe.height, fps: pipe.fps }));
    if (lastConfigMsg) ws.send(lastConfigMsg);
  }
  function sendAway(on) { try { if (ws && ws.readyState === 1) ws.send(JSON.stringify({ type: "away", on: on })); } catch (_) {} }   // R47.7
  function connect() {
    clearTimeout(reconnectTimer);
    if (ws) { const old = ws; old.onclose = null; old.onmessage = null; closeWith(old, 1000, "page is reconnecting"); }
    connState = retry || quickFails ? "reconnecting" : "connecting"; updatePill();
    let sock;
    try { sock = new WebSocket("wss://" + location.host + "/ws?k=" + encodeURIComponent(token)); }
    catch (_) { return scheduleReconnect(); }
    sock.binaryType = "arraybuffer"; ws = sock; welcomed = false;
    sock.onopen = () => {
      forceKey = true; droppingDelta = true;              // new socket: start from a key frame
      openedAt = Date.now(); lastMacMsg = openedAt;
      sendHello();
      if (lastClose) { note("previous socket closed: code " + lastClose.code + " \"" + lastClose.reason + "\" clean=" + lastClose.clean + " after " + lastClose.secs + " s"); lastClose = null; }
      notesQueue.splice(0).forEach((m) => { try { sock.send(m); } catch (_) {} });
      clearInterval(pingTimer);
      pingTimer = setInterval(() => {
        if (ws !== sock || sock.readyState !== 1) return;
        if (!hidden && Date.now() - lastMacMsg > MAC_SILENT_MS) {     // R50.3: the Mac stopped answering: this socket is dead; reconnect
          note("no answer from the Mac for " + Math.round((Date.now() - lastMacMsg) / 1000) + " s");
          closeWith(sock, 4100, "no answer from the Mac");
          return;
        }
        sock.send('{"type":"ping"}');
      }, PING_EVERY_MS);
    };
    sock.onmessage = (ev) => {
      lastMacMsg = Date.now();
      if (typeof ev.data !== "string") return;
      let m; try { m = JSON.parse(ev.data); } catch (_) { return; }
      if (m.mac) macName = m.mac;
      if (m.type === "welcome") { welcomed = true; ended = ""; retry = 0; quickFails = 0; connState = "open"; updatePill(); }
      else if (m.type === "removed") endedByMac("removed");
      else if (m.type === "paused") endedByMac("paused");
      else if (m.type === "refused") endedByMac("notpaired");
      else if (m.type === "busy") endedByMac("busy");
      else if (m.type === "keyframe") { forceKey = true; }
      else if (m.type === "inUse") { inUse = !!m.on; updatePill(); }
    };
    sock.onclose = (ev) => {
      if (sock !== ws) return;
      lastClose = { code: ev.code, reason: ev.reason || "", clean: ev.wasClean, secs: Math.round((Date.now() - openedAt) / 1000) };
      clearInterval(pingTimer); inUse = false;
      if (!running) return;
      if (ended) return;                                  // the Mac said why (removed, paused, busy, not paired): no retry loop
      if (ev.code === 4000) {
        connState = "replaced"; updatePill();
        showNotice("Another phone took over the Mac's camera.", 0, "Use this phone again", () => { quickFails = 0; retry = 0; showNotice(""); connect(); });
        return;
      }
      if (!welcomed && ++quickFails >= 3) { connState = "unreachable"; updatePill(); }   // R47.8: keeps trying, and says so
      scheduleReconnect();
    };
  }
  // R47.4, R47.5, R47.6: the Mac says why it closed the socket. The page shows it and does not reconnect by itself.
  function endedByMac(why) {
    ended = why; clearTimeout(reconnectTimer);
    const mac = macName || "the Mac";
    if (why === "removed") { stopAll(); showError("Removed from " + mac + ". Scan the code again to reconnect."); return; }
    if (why === "paused") { stopAll(); showError("Paused by " + mac + ". Tap Start camera to connect again."); return; }
    if (why === "notpaired") { stopAll(); showError(mac + " doesn\u2019t know this phone. Scan the code on the Mac to connect."); return; }
    connState = "busy"; updatePill();                    // busy: the camera keeps running, nothing is sent
    showNotice("Try again when the other phone stops.", 0, "Try again", () => { ended = ""; quickFails = 0; retry = 0; showNotice(""); connect(); });
  }
  function scheduleReconnect() {
    connState = "reconnecting"; updatePill();
    const delay = Math.min(8, 0.5 * Math.pow(2, retry++));   // R50.3: 0.5, 1, 2, 4, 8 s; keeps the same device id
    reconnectTimer = setTimeout(() => { if (running) connect(); }, delay * 1000);
  }

  // ---------- wake lock and visibility ----------
  async function requestWake() {
    try { if (navigator.wakeLock && !wakeLock) { wakeLock = await navigator.wakeLock.request("screen"); wakeLock.addEventListener("release", () => { wakeLock = null; note("screen wake lock released"); if (running && !document.hidden) requestWake(); }); } }
    catch (_) { wakeLock = null; }
  }
  document.addEventListener("visibilitychange", async () => {
    hidden = document.hidden;
    if (!running) return;
    if (hidden) { forceKey = true; droppingDelta = true; sendAway(true); note("page hidden: sending pauses"); return; }      // sending is gated by `hidden`
    sendAway(false); lastMacMsg = Date.now();
    note("page visible again");
    showNotice("Sending paused while this page was in the background. Keep it open and in front.", 4000);
    requestWake();
    const dead = !track || track.readyState === "ended" || video.paused;
    if (dead) { try { await startCamera(); } catch (e) { fail(e); } }
    else forceKey = true;
    if (!ws || ws.readyState > 1) { retry = 0; quickFails = 0; connect(); }
  });
  video.addEventListener("resize", () => { if (running && pipe) onTurn(); });
  window.addEventListener("orientationchange", () => { if (running) onTurn(); });
  if (window.screen && screen.orientation && screen.orientation.addEventListener) screen.orientation.addEventListener("change", () => { if (running) onTurn(); });

  // R50.3: once a second: if the socket stayed backed up (frames dropped), lower the bitrate a step; after 15 calm
  // seconds raise it again. Every 10 s the page also says how it is doing, next to the Mac's own line.
  let tickN = 0;
  function adapt() {
    if (!running) return;
    tickN++;
    if (dropsSec >= 8 && scaleStep < SCALE_STEPS.length - 1) {
      scaleStep++; calmSecs = 0;
      if (pipe && pipe.setBitrate) pipe.setBitrate(QUALITY[quality].bitrate * SCALE_STEPS[scaleStep]);
      note("wifi is slow: bitrate down to " + Math.round(QUALITY[quality].bitrate * SCALE_STEPS[scaleStep] / 1000) + " kbps");
      showNotice("Slow wifi: lowering the picture quality.", 4000);
    } else if (dropsSec === 0 && scaleStep > 0 && ++calmSecs >= 15) {
      scaleStep--; calmSecs = 0;
      if (pipe && pipe.setBitrate) pipe.setBitrate(QUALITY[quality].bitrate * SCALE_STEPS[scaleStep]);
      note("wifi is better: bitrate up to " + Math.round(QUALITY[quality].bitrate * SCALE_STEPS[scaleStep] / 1000) + " kbps");
    }
    if (dropsSec > 0) calmSecs = 0;
    dropsSec = 0;
    if (tickN % 10 === 0) {
      note("sent " + sentFrames + " frames, " + Math.round(sentBytes * 8 / 10000) + " kbps, dropped " + droppedFrames + ", buffered " + (ws ? ws.bufferedAmount : 0) + " B, step " + scaleStep);
      sentFrames = 0; sentBytes = 0; droppedFrames = 0;
    }
  }

  // ---------- start / stop ----------
  function fail(e) {                                      // back to the start screen with a plain message
    stopAll(); showError(cameraErrorText(e));
  }
  function stopAll() {
    running = false; clearTimeout(reconnectTimer); clearInterval(pingTimer); clearTimeout(noticeTimer); clearInterval(statTimer);
    teardownPipeline(); stopCamera();
    if (ws) { const old = ws; old.onclose = null; closeWith(old, 1000, "stopped on the phone"); ws = null; }
    if (wakeLock) { wakeLock.release().catch(() => {}); wakeLock = null; }
    showNotice(""); showScreen(false);
  }
  async function begin() {
    showError("");
    if (!window.isSecureContext || !navigator.mediaDevices || !navigator.mediaDevices.getUserMedia) {
      return showError("Open the link from the QR code again. It must start with https.");
    }
    running = true; ended = ""; retry = 0; quickFails = 0; inUse = false; scaleStep = 0;
    clearInterval(statTimer); statTimer = setInterval(adapt, 1000);
    requestWake();                                        // needs this tap on iOS
    showScreen(true); syncQualityUI(); connState = "connecting"; updatePill();
    try { await startCamera(); } catch (e) { return fail(e); }
    showNotice(navigator.wakeLock
      ? "Keep this page open. The screen stays on while the camera is sending. Turn the phone sideways for a wide picture."
      : "Keep this page open. This browser cannot keep the screen awake, so turn off Auto-Lock or the picture stops when the screen sleeps.", 9000);
    connect();
  }
  async function changeCamera() {
    if (!running || camBusy) return;
    scaleStep = 0; syncQualityUI();
    try { await startCamera(); } catch (e) { fail(e); }   // hello, config and a key frame follow from setupPipeline
  }

  startBtn.addEventListener("click", begin);
  stopBtn.addEventListener("click", stopAll);
  flipBtn.addEventListener("click", () => { facing = facing === "environment" ? "user" : "environment"; changeCamera(); });
  q720.addEventListener("click", () => { if (quality !== 720) { quality = 720; changeCamera(); } });
  q1080.addEventListener("click", () => { if (quality !== 1080) { quality = 1080; changeCamera(); } });
  window.addEventListener("pagehide", () => { if (ws) closeWith(ws, 1001, "page closed or left"); });

  if (!window.isSecureContext) showError("Open the link from the QR code again. It must start with https.");
  syncQualityUI();
})();
