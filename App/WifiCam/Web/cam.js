// Greenroom phone camera: streams this phone's camera to the Mac over local wifi.
// Protocol: .context/wificam/PROTOCOL.md. One file, no libraries.
"use strict";
(function () {
  // ---------- constants ----------
  const QUALITY = { 720: { w: 1280, h: 720, bitrate: 3e6 }, 1080: { w: 1920, h: 1080, bitrate: 6e6 } };
  const BUF_LIMIT = 2 * 1024 * 1024;   // backpressure: drop delta frames above this
  const KEY_EVERY_MS = 2000;
  const JPEG_FPS = 15;
  const token = new URLSearchParams(location.search).get("k") || "";

  // ---------- elements ----------
  const $ = (id) => document.getElementById(id);
  const startScreen = $("start"), liveScreen = $("live"), startBtn = $("startBtn"), errorEl = $("error");
  const video = $("preview"), pill = $("pill"), pillText = $("pillText");
  const notice = $("notice"), noticeText = $("noticeText"), noticeBtn = $("noticeBtn");
  const flipBtn = $("flipBtn"), stopBtn = $("stopBtn"), q720 = $("q720"), q1080 = $("q1080");

  // ---------- state ----------
  let facing = "environment", quality = 1080;
  let stream = null, track = null, running = false, hidden = document.hidden;
  let ws = null, ended = "", welcomed = false, macName = "", inUse = false, connState = "connecting";
  let retry = 0, quickFails = 0, reconnectTimer = 0, pingTimer = 0;
  let pipe = null;          // current encode pipeline {codec,width,height,fps,stop()}
  let gen = 0;              // bumps whenever the pipeline is rebuilt; old loops check it
  let forceKey = true, droppingDelta = true, lastKeyAt = 0, lastConfigMsg = null;
  let encErrors = 0, preferJpeg = false, restartTimer = 0, wakeLock = null, noticeTimer = 0, camBusy = false;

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
        stream = await gum({ facingMode: { ideal: facing }, width: { ideal: q.w }, height: { ideal: q.h }, frameRate: { ideal: 30 } });
      } catch (e) {
        if (e && e.name === "OverconstrainedError") stream = await gum({ facingMode: { ideal: facing } });
        else throw e;
      }
      track = stream.getVideoTracks()[0];
      track.onended = () => { if (running && !document.hidden) setTimeout(() => { if (running && !stream) startCamera().catch(() => {}); }, 500); };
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
  function teardownPipeline() {
    gen++; clearTimeout(restartTimer);
    if (pipe) { try { pipe.stop(); } catch (_) {} pipe = null; }
  }
  function scheduleRestart() {                            // size changed (rotation): rebuild once
    clearTimeout(restartTimer);
    restartTimer = setTimeout(() => { if (running && track && !camBusy) setupPipeline(); }, 300);
  }
  async function pickH264(w, h, bitrate) {
    if (preferJpeg || typeof VideoEncoder === "undefined" || typeof VideoFrame === "undefined") return null;
    const small = w * h <= 1280 * 720;
    const fbW = small ? w : (w >= h ? 1280 : 720), fbH = small ? h : (w >= h ? 720 : 1280);
    const tries = [
      { codec: "avc1.640028", width: w, height: h, bitrate },
      { codec: "avc1.42E01F", width: fbW, height: fbH, bitrate: Math.min(bitrate, 3e6) },
    ];
    for (const t of tries) {
      for (const hw of ["prefer-hardware", "no-preference"]) {
        const cfg = { codec: t.codec, width: t.width, height: t.height, bitrate: t.bitrate, framerate: 30,
          latencyMode: "realtime", avc: { format: "avc" }, hardwareAcceleration: hw };
        try { const r = await VideoEncoder.isConfigSupported(cfg); if (r && r.supported) return cfg; } catch (_) {}
      }
    }
    return null;
  }
  async function setupPipeline() {
    teardownPipeline();
    const myGen = gen, { w, h, fps } = pixelSize();
    const cfg = await pickH264(w, h, w * h > 1280 * 720 ? QUALITY[1080].bitrate : QUALITY[720].bitrate);
    if (myGen !== gen) return;
    lastConfigMsg = null; forceKey = true; droppingDelta = true;
    pipe = cfg ? startH264(cfg, w, h, fps, myGen) : startJpeg(w, h, myGen);
    sendHello();
  }

  function canSend() { return running && !hidden && ws && ws.readyState === 1; }
  function backedUp() { return ws && ws.bufferedAmount > BUF_LIMIT; }
  function sendFrame(kind, tsMicros, payload) {           // header: kind + 8-byte big-endian microseconds
    const buf = new ArrayBuffer(9 + payload.byteLength);
    const dv = new DataView(buf);
    dv.setUint8(0, kind); dv.setBigUint64(1, BigInt(Math.max(0, Math.round(tsMicros))), false);
    new Uint8Array(buf, 9).set(payload);
    ws.send(buf);
  }
  const b64 = (u8) => { let s = ""; for (let i = 0; i < u8.length; i++) s += String.fromCharCode(u8[i]); return btoa(s); };

  function startH264(cfg, w, h, fps, myGen) {
    let enc, reader = null, vfcId = 0, rafId = 0, stopped = false, lastFeed = 0;
    const sameSize = cfg.width === w && cfg.height === h;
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
        if (!isKey && (droppingDelta || backedUp())) { droppingDelta = true; forceKey = true; return; }
        if (isKey) droppingDelta = false;
        const data = new Uint8Array(chunk.byteLength); chunk.copyTo(data);
        sendFrame(isKey ? 1 : 2, chunk.timestamp, data);
      },
      error: () => {
        if (stopped || myGen !== gen) return;
        if (++encErrors >= 3) preferJpeg = true;
        scheduleRestart();
      },
    });
    enc.configure(cfg);

    // Feed one frame; always closes it.
    function feed(frame) {
      try {
        if (!canSend() || enc.state !== "configured" || enc.encodeQueueSize > 4) return;
        if (backedUp()) { droppingDelta = true; forceKey = true; return; }
        const t = nowMs(), key = forceKey || t - lastKeyAt >= KEY_EVERY_MS;
        if (key) { forceKey = false; lastKeyAt = t; }
        enc.encode(frame, { keyFrame: key });
      } catch (_) { scheduleRestart(); } finally { frame.close(); }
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
            if (even(f.displayWidth) !== cfg.width || even(f.displayHeight) !== cfg.height) { f.close(); scheduleRestart(); continue; }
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
        if (even(video.videoWidth) !== w || even(video.videoHeight) !== h) { scheduleRestart(); return; }
        ctx.drawImage(video, 0, 0, cfg.width, cfg.height);
        feed(new VideoFrame(cv, { timestamp: Math.round(t * 1000) }));
      };
      const schedule = () => { if (hasVfc) vfcId = video.requestVideoFrameCallback(tick); else rafId = requestAnimationFrame(tick); };
      schedule();
    }
    return {
      codec: "h264", width: cfg.width, height: cfg.height, fps: Math.min(fps, 30),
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
      if (even(video.videoWidth) !== w || even(video.videoHeight) !== h) { scheduleRestart(); return; }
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
    if (ws) { ws.onclose = null; ws.onmessage = null; try { ws.close(); } catch (_) {} }
    connState = retry || quickFails ? "reconnecting" : "connecting"; updatePill();
    let sock;
    try { sock = new WebSocket("wss://" + location.host + "/ws?k=" + encodeURIComponent(token)); }
    catch (_) { return scheduleReconnect(); }
    sock.binaryType = "arraybuffer"; ws = sock; welcomed = false;
    sock.onopen = () => {
      forceKey = true; droppingDelta = true;              // new socket: start from a key frame
      sendHello();
      clearInterval(pingTimer);
      pingTimer = setInterval(() => { if (ws === sock && sock.readyState === 1) sock.send('{"type":"ping"}'); }, 5000);
    };
    sock.onmessage = (ev) => {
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
    const delay = Math.min(10, Math.pow(2, retry++));
    reconnectTimer = setTimeout(() => { if (running) connect(); }, delay * 1000);
  }

  // ---------- wake lock and visibility ----------
  async function requestWake() {
    try { if (navigator.wakeLock && !wakeLock) { wakeLock = await navigator.wakeLock.request("screen"); wakeLock.addEventListener("release", () => { wakeLock = null; }); } }
    catch (_) { wakeLock = null; }
  }
  document.addEventListener("visibilitychange", async () => {
    hidden = document.hidden;
    if (!running) return;
    if (hidden) { forceKey = true; droppingDelta = true; sendAway(true); return; }      // sending is gated by `hidden`
    sendAway(false);
    showNotice("Paused: keep this page open", 2500);
    requestWake();
    const dead = !track || track.readyState === "ended" || video.paused;
    if (dead) { try { await startCamera(); } catch (e) { fail(e); } }
    else forceKey = true;
    if (!ws || ws.readyState > 1) { retry = 0; quickFails = 0; connect(); }
  });
  video.addEventListener("resize", () => { if (running && pipe) scheduleRestart(); });

  // ---------- start / stop ----------
  function fail(e) {                                      // back to the start screen with a plain message
    stopAll(); showError(cameraErrorText(e));
  }
  function stopAll() {
    running = false; clearTimeout(reconnectTimer); clearInterval(pingTimer); clearTimeout(noticeTimer);
    teardownPipeline(); stopCamera();
    if (ws) { ws.onclose = null; try { ws.close(1000); } catch (_) {} ws = null; }
    if (wakeLock) { wakeLock.release().catch(() => {}); wakeLock = null; }
    showNotice(""); showScreen(false);
  }
  async function begin() {
    showError("");
    if (!window.isSecureContext || !navigator.mediaDevices || !navigator.mediaDevices.getUserMedia) {
      return showError("Open the link from the QR code again. It must start with https.");
    }
    running = true; ended = ""; retry = 0; quickFails = 0; inUse = false;
    requestWake();                                        // needs this tap on iOS
    showScreen(true); syncQualityUI(); connState = "connecting"; updatePill();
    try { await startCamera(); } catch (e) { return fail(e); }
    showNotice("Keep this screen open. Turn the phone sideways for a wide picture.", 8000);
    connect();
  }
  async function changeCamera() {
    if (!running || camBusy) return;
    syncQualityUI();
    try { await startCamera(); } catch (e) { fail(e); }   // hello, config and a key frame follow from setupPipeline
  }

  startBtn.addEventListener("click", begin);
  stopBtn.addEventListener("click", stopAll);
  flipBtn.addEventListener("click", () => { facing = facing === "environment" ? "user" : "environment"; changeCamera(); });
  q720.addEventListener("click", () => { if (quality !== 720) { quality = 720; changeCamera(); } });
  q1080.addEventListener("click", () => { if (quality !== 1080) { quality = 1080; changeCamera(); } });
  window.addEventListener("pagehide", () => { if (ws) try { ws.close(1000); } catch (_) {} });

  if (!window.isSecureContext) showError("Open the link from the QR code again. It must start with https.");
  syncQualityUI();
})();
