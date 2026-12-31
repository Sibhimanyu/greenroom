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
  const SETTLE_MS = 500;               // R51.3: the picture's size must hold this long before the encoder is rebuilt for it
  const SETTLE_GIVE_UP_MS = 4000;      // ... and a size that keeps changing for this long is left alone until the next frame mismatch
  const WATCHDOG_MS = 500;             // R51.2: how often the page checks that pictures are still coming out of the encoder
  const SCALE_STEPS = [1, 0.7, 0.5, 0.35];  // R50.3: bitrate steps when the socket stays backed up
  const Rules = window.GreenroomRules;
  // R51.1: this page's build, read from the address of its own script (the Mac serves /cam.js?v=<build>).
  const myVersion = (function () { try { return new URL(document.currentScript.src).searchParams.get("v") || ""; } catch (_) { return ""; } })();
  const token = new URLSearchParams(location.search).get("k") || "";
  // Greenroom Rooms: room-cam.js puts its hooks here before this script. Absent on the everyday page, which behaves as before.
  const room = window.GreenroomRoomPage || null;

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
  let lastOutputAt = 0, armedAt = 0, lastActionAt = 0, restartsInRow = 0, fedCount = 0, outCount = 0, watchTimer = 0;
  let settleTimer = 0, settleDeadline = 0;
  const settle = Rules.createSettle(SETTLE_MS);
  let scaleStep = 0, dropsSec = 0, calmSecs = 0, sentFrames = 0, droppedFrames = 0, sentBytes = 0;

  const ua = navigator.userAgent || "";
  const isApple = /iPhone|iPad|iPod/i.test(ua) || (/Macintosh/.test(ua) && navigator.maxTouchPoints > 1);
  const isAndroid = /Android/i.test(ua);
  const isMobile = isApple || isAndroid;
  const kind = isMobile ? "phone" : "browser";           // R47.1: a phone (or tablet) or a computer's browser
  const deviceLabel = /iPad/i.test(ua) ? "iPad" : isApple ? "iPhone" : isAndroid ? "Android"
    : /Edg\//.test(ua) ? "Edge" : /Firefox\//.test(ua) ? "Firefox" : /Chrome\//.test(ua) ? "Chrome" : /Safari\//.test(ua) ? "Safari" : "Browser";

  // R47.1: this page's own id, kept in localStorage so the Mac remembers it. A page that cannot store it uses one for this visit.
  // R57.1: a cookie keeps the id too (the same host, any port), for the days a browser clears script storage but not cookies.
  let idSource = "new", identityNoted = false;
  function deviceId() {
    const key = "greenroomDeviceId";
    let known = "";
    try { known = localStorage.getItem(key) || ""; if (known) idSource = "storage"; } catch (_) {}
    if (!known) {
      try { const m = document.cookie.match(/(?:^|; )greenroomDeviceId=([^;]+)/); if (m) { known = decodeURIComponent(m[1]); idSource = "cookie"; } } catch (_) {}
    }
    let id = known;
    if (!id) {
      try { id = crypto.randomUUID(); } catch (_) { id = Array.from({ length: 16 }, () => Math.floor(Math.random() * 256).toString(16).padStart(2, "0")).join(""); }
    }
    try { localStorage.setItem(key, id); } catch (_) {}
    try { document.cookie = key + "=" + encodeURIComponent(id) + "; max-age=34560000; path=/; SameSite=Lax; Secure"; } catch (_) {}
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
    try { if (sock.readyState === 1) sock.send(JSON.stringify(room && room.leaving() ? { type: "bye", reason: reason, leave: true } : { type: "bye", reason: reason })); } catch (_) {}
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
  // The room keeps its last minutes: said in one line, on the page that has a place for it.
  function keeping(on) { const line = $("keepsLine"); if (line) line.hidden = !on; }

  function updatePill() {
    if (room) room.state(connState, inUse, macName);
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
      track.onunmute = () => { note("camera running again"); showNotice(""); forceKey = true; droppingDelta = true; onTurn(); };
      note("camera " + JSON.stringify(track.getSettings ? { w: track.getSettings().width, h: track.getSettings().height, fps: track.getSettings().frameRate, facing } : {}));
      video.srcObject = stream;
      try { await video.play(); } catch (_) { /* autoplay muted is normally allowed */ }
      if (!video.videoWidth) await new Promise((res) => { video.onloadedmetadata = res; setTimeout(res, 2000); });
      if (room && !running) return;                       // Rooms: the preview before Start; nothing is encoded yet
      await setupPipeline();
    } finally { camBusy = false; }
  }

  // ---------- microphone (R122) ----------
  // The phone's own microphone is sent beside the picture: Opus (WebCodecs AudioEncoder, 48 kHz mono, 64 kbps) when the browser
  // has it, else 16-bit PCM. Each block is a binary message with the picture header (kind 4 = Opus, 5 = PCM, then the capture
  // time in microseconds, the same page clock the pictures use). Refused or missing: the picture goes on without it.
  let mic = null, micCfgMsg = null, micGen = 0;
  function sendAudioConfig() { if (micCfgMsg && ws && ws.readyState === 1) ws.send(micCfgMsg); }
  function micOff(why) {
    micCfgMsg = JSON.stringify({ type: "audioOff", reason: why });
    note("microphone: " + why); sendAudioConfig();
    if (room) room.mic(why);
    if (why !== "none") showNotice(Rules.audioNote(why), 8000);
  }
  function sendAudioBlock(kind, tsMicros, payload) {
    if (!running || !ws || ws.readyState !== 1 || Rules.audioAction({ buffered: ws.bufferedAmount }) === "drop") return;
    const buf = new ArrayBuffer(9 + payload.byteLength), dv = new DataView(buf);
    dv.setUint8(0, kind); dv.setBigUint64(1, BigInt(Number.isFinite(tsMicros) ? Math.max(0, Math.round(tsMicros)) : 0), false);
    new Uint8Array(buf, 9).set(payload);
    ws.send(buf);
  }
  function stopMic() {
    micGen++;
    if (!mic) return;
    const m = mic; mic = null;
    try { m.stop(); } catch (_) {}
  }
  async function startMic() {
    stopMic();
    const myMic = micGen;
    if (!navigator.mediaDevices || !navigator.mediaDevices.getUserMedia) return micOff("unsupported");
    let s;
    try { s = await navigator.mediaDevices.getUserMedia({ audio: Rules.audioConstraints(), video: false }); }
    catch (e) { return micOff(e && (e.name === "NotAllowedError" || e.name === "SecurityError") ? "denied" : "none"); }
    if (myMic !== micGen || !running) { s.getTracks().forEach((t) => t.stop()); return; }
    const track = s.getAudioTracks()[0];
    if (!track) { s.getTracks().forEach((t) => t.stop()); return micOff("none"); }
    const hasProcessor = typeof MediaStreamTrackProcessor !== "undefined";
    const rate = (track.getSettings && track.getSettings().sampleRate) || 48000;
    let enc = null, codec = "pcm16", opusOk = false;
    if (typeof AudioEncoder !== "undefined") {
      try {
        const cfg = { codec: "opus", sampleRate: 48000, numberOfChannels: 1, bitrate: 64000 };
        opusOk = !!(await AudioEncoder.isConfigSupported(cfg)).supported;
        if (opusOk && Rules.audioPlan({ hasEncoder: true, rate: rate, hasProcessor: hasProcessor }).codec === "opus") {
          enc = new AudioEncoder({
            output: (chunk) => { const u8 = new Uint8Array(chunk.byteLength); chunk.copyTo(u8); sendAudioBlock(4, chunk.timestamp, u8); },
            error: (e) => { note("audio encoder: " + (e && e.message)); },
          });
          enc.configure(cfg); codec = "opus";
        }
      } catch (_) { enc = null; codec = "pcm16"; }
    }
    // The format the Mac is told: Opus is always 48 kHz mono here; PCM carries the rate the capture really has.
    const sendRate = codec === "opus" ? 48000 : rate;
    micCfgMsg = JSON.stringify({ type: "audio", codec: codec, rate: sendRate, channels: 1 });
    sendAudioConfig();
    if (room) room.mic("on");
    const stops = [];
    const deliver = (f32, frames, tsMicros) => {         // one mono block, the one path for both ways of capturing
      if (myMic !== micGen) return;
      if (enc) {
        if (enc.state !== "configured") return;
        const ad = new AudioData({ format: "f32-planar", sampleRate: 48000, numberOfFrames: frames, numberOfChannels: 1, timestamp: Math.round(tsMicros), data: f32 });
        try { enc.encode(ad); } finally { ad.close(); }
      } else sendAudioBlock(5, tsMicros, Rules.floatToPcm16(f32));
    };
    if (hasProcessor) {
      const reader = new MediaStreamTrackProcessor({ track }).readable.getReader();
      stops.push(() => { try { reader.cancel(); } catch (_) {} });
      (async () => {
        while (myMic === micGen) {
          const r = await reader.read().catch(() => ({ done: true }));
          if (r.done || !r.value) break;
          const ad = r.value;
          try {
            const f32 = new Float32Array(ad.numberOfFrames);
            ad.copyTo(f32, { planeIndex: 0, format: "f32-planar" });   // the first channel; the track is asked for one
            deliver(f32, ad.numberOfFrames, ad.timestamp);
          } catch (_) { /* a block that will not copy is skipped */ } finally { ad.close(); }
        }
      })();
    } else {                                              // iOS Safari: a script processor on a 48 kHz context
      const Ctx = window.AudioContext || window.webkitAudioContext;
      const ctx = new Ctx({ sampleRate: 48000 });
      const src = ctx.createMediaStreamSource(s), node = ctx.createScriptProcessor(1024, 1, 1), mute = ctx.createGain();
      mute.gain.value = 0;
      node.onaudioprocess = (ev) => {
        const f32 = new Float32Array(ev.inputBuffer.getChannelData(0));
        deliver(f32, f32.length, performance.now() * 1000 - (f32.length / ctx.sampleRate) * 1e6);
      };
      src.connect(node); node.connect(mute); mute.connect(ctx.destination);
      if (ctx.state === "suspended") ctx.resume().catch(() => {});
      stops.push(() => { try { node.disconnect(); src.disconnect(); ctx.close(); } catch (_) {} });
    }
    track.onended = () => { note("microphone track ended"); };
    mic = { stop() { stops.forEach((f) => f()); s.getTracks().forEach((t) => t.stop()); if (enc && enc.state !== "closed") { try { enc.close(); } catch (_) {} } micCfgMsg = null; } };
    note("microphone " + codec + " " + sendRate + " Hz" + (hasProcessor ? " (processor)" : " (script)"));
  }

  // ---------- encode pipeline ----------
  const even = (n) => Math.max(2, Math.floor(n / 2) * 2);
  function pixelSize() {                                  // the pixels actually delivered (rotation-correct)
    const s = track ? track.getSettings() : {};
    const w = video.videoWidth || s.width || 1280, h = video.videoHeight || s.height || 720;
    return { w: even(w), h: even(h), fps: Math.round(s.frameRate || 30) };
  }
  // R50.2, R50.5: the picture is sent the way the phone is held, shrunk to fit the quality's long side; never stretched.
  function encodeSize(w, h) { return Rules.encodeSize(w, h, QUALITY[quality].long); }
  function teardownPipeline() {
    gen++; clearTimeout(restartTimer);
    if (pipe) { try { pipe.stop(); } catch (_) {} pipe = null; }
  }
  // An error or a stall: rebuild the encoder soon, the socket stays open.
  function rebuildSoon(why) {
    clearTimeout(restartTimer);
    restartTimer = setTimeout(() => {
      if (!running || !track || camBusy) return;
      note("rebuilding the encoder: " + why);
      setupPipeline().catch((e) => { note("rebuild failed: " + (e && e.message)); rebuildSoon("after a failed rebuild"); });
    }, 150);
  }
  // R51.3: a turn or a resize. One decision: the size is watched until it has held for SETTLE_MS, then the encoder is
  // rebuilt once if (and only if) that size differs from the one encoding now. Calling this again while watching
  // only extends the watch (every mismatched frame calls it).
  function onTurn() {
    settleDeadline = Date.now() + SETTLE_GIVE_UP_MS;
    if (settleTimer) return;
    settle.reset();
    settleTimer = setInterval(() => {
      if (!running || !track) return stopSettle();
      if (camBusy) return;
      const now = performance.now(), p = pixelSize();
      settle.observe(now, p.w, p.h);
      const done = settle.settled(now);
      if (!done) { if (Date.now() > settleDeadline) stopSettle(); return; }
      stopSettle();
      const cur = pipe ? { w: pipe.srcW, h: pipe.srcH } : null;
      if (!Rules.shouldRebuild(cur, done)) return;
      note("picture " + (cur ? cur.w + "x" + cur.h : "none") + " -> " + done.w + "x" + done.h + " (settled)");
      setupPipeline().catch((e) => { note("rebuild failed: " + (e && e.message)); rebuildSoon("after a failed rebuild"); });
    }, 150);
  }
  function stopSettle() { clearInterval(settleTimer); settleTimer = 0; }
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
    stopSettle();
    const myGen = gen, src = pixelSize(), e = encodeSize(src.w, src.h);
    const cfg = await pickH264(e.w, e.h, QUALITY[quality].bitrate * SCALE_STEPS[scaleStep]);
    if (myGen !== gen) return;
    lastConfigMsg = null; forceKey = true; droppingDelta = true;
    pipe = cfg ? startH264(cfg, src.w, src.h, src.fps, myGen) : startJpeg(src.w, src.h, myGen);
    pipe.srcW = src.w; pipe.srcH = src.h;
    armedAt = performance.now(); lastOutputAt = 0; fedCount = 0; outCount = 0;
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
        lastOutputAt = performance.now(); outCount++; restartsInRow = 0;   // R51.2: the encoder is alive
        if (meta && meta.decoderConfig && meta.decoderConfig.description) {
          const d = meta.decoderConfig.description;
          lastConfigMsg = JSON.stringify({ type: "config", codec: cfg.codec, width: cfg.width, height: cfg.height,
            description: b64(new Uint8Array(d.buffer ? d.buffer.slice(d.byteOffset, d.byteOffset + d.byteLength) : d)) });
          if (canSend()) ws.send(lastConfigMsg);           // always before the key frame that follows
        }
        if (!canSend()) return;
        const isKey = chunk.type === "key";
        // R51.2: a key frame is never dropped for backlog (it is bigger than any limit); deltas are.
        if (Rules.outputAction({ isKey: isKey, droppingDelta: droppingDelta, buffered: ws.bufferedAmount, limit: BUF_LIMIT }) === "drop") {
          if (backedUp()) { dropsSec++; droppedFrames++; }
          droppingDelta = true; forceKey = true; return;
        }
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
        rebuildSoon("error");                              // rebuild; the socket stays open
      },
    });
    enc.configure(cfg);

    // Feed one frame; always closes it.
    function feed(frame) {
      try {
        if (!canSend() || enc.state !== "configured") return;
        const t = nowMs(), key = forceKey || t - lastKeyAt >= KEY_EVERY_MS;
        if (Rules.feedAction({ keyDue: key, buffered: ws.bufferedAmount, limit: BUF_LIMIT, queue: enc.encodeQueueSize }) === "skip") {
          if (!key) { if (backedUp()) { dropsSec++; droppedFrames++; droppingDelta = true; forceKey = true; } }
          return;
        }
        if (key) { forceKey = false; lastKeyAt = t; }
        fedCount++;
        enc.encode(frame, { keyFrame: key });
      } catch (e) { note("encode threw: " + (e && e.message)); rebuildSoon("error"); } finally { frame.close(); }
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
            if (even(f.displayWidth) !== w || even(f.displayHeight) !== h) { f.close(); onTurn(); continue; }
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
        if (even(video.videoWidth) !== w || even(video.videoHeight) !== h) { onTurn(); return; }
        ctx.drawImage(video, 0, 0, cfg.width, cfg.height);
        feed(new VideoFrame(cv, { timestamp: Math.round(t * 1000) }));
      };
      const schedule = () => { if (hasVfc) vfcId = video.requestVideoFrameCallback(tick); else rafId = requestAnimationFrame(tick); };
      schedule();
    }
    return {
      codec: "h264", width: cfg.width, height: cfg.height, fps: Math.min(fps, 30),
      diag() { return "enc " + enc.state + " queue " + enc.encodeQueueSize + " fed " + fedCount + " out " + outCount + " source " + (useProcessor && started ? "processor" : hasVfcLabel()); },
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

  function hasVfcLabel() { return "requestVideoFrameCallback" in video ? "video-callback" : "animation-frame"; }

  // JPEG fallback: about 15 fps, long side 1280, quality 0.7, kind 3.
  function startJpeg(w, h, myGen) {
    const scale = Math.min(1, 1280 / Math.max(w, h));
    const cw = even(w * scale), ch = even(h * scale);
    const cv = document.createElement("canvas"); cv.width = cw; cv.height = ch;
    const ctx = cv.getContext("2d", { alpha: false });
    let busy = false;
    const timer = setInterval(() => {
      if (myGen !== gen || busy || !canSend() || backedUp()) return;
      if (even(video.videoWidth) !== w || even(video.videoHeight) !== h) { onTurn(); return; }
      busy = true;
      const ts = performance.now() * 1000;
      ctx.drawImage(video, 0, 0, cw, ch);
      cv.toBlob(async (blob) => {
        try { if (blob && myGen === gen && canSend()) sendFrame(3, ts, new Uint8Array(await blob.arrayBuffer())); }
        catch (_) {} finally { busy = false; }
      }, "image/jpeg", 0.7);
    }, 1000 / JPEG_FPS);
    return { codec: "jpeg", width: cw, height: ch, fps: JPEG_FPS, diag() { return "jpeg timer"; }, stop() { clearInterval(timer); } };
  }

  // ---------- websocket ----------
  function sendHello() {
    if (!pipe || !ws || ws.readyState !== 1) return;
    ws.send(JSON.stringify({ type: "hello", id: myId, token: token, kind: kind, device: deviceLabel, codec: pipe.codec, width: pipe.width, height: pipe.height, fps: pipe.fps, ver: myVersion }));
    if (lastConfigMsg) ws.send(lastConfigMsg);
    sendAudioConfig();                                    // R122: the microphone's format, after every hello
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
      forceKey = true; droppingDelta = true; armedAt = performance.now();   // new socket: start from a key frame

      openedAt = Date.now(); lastMacMsg = openedAt;
      sendHello();
      if (!identityNoted) { identityNoted = true; note("page identity: origin " + location.origin + ", id " + myId.slice(0, 8) + " from " + idSource + ", " + (ua.match(/(CriOS|FxiOS|EdgiOS|Version)\/[\d.]+/) || ["browser"])[0]); }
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
      if (m.type === "welcome") { checkVersion(m.version); welcomed = true; ended = ""; retry = 0; quickFails = 0; connState = "open"; updatePill(); if (room && hidden) sendAway(true); }
      else if (m.type === "removed") endedByMac("removed");
      else if (m.type === "paused") endedByMac("paused");
      else if (m.type === "closed") endedByMac("closed");   // Rooms only
      else if (m.type === "refused") endedByMac("notpaired");
      else if (m.type === "busy") endedByMac("busy");
      else if (m.type === "keyframe") { forceKey = true; }
      else if (m.type === "restart") restartPump("the Mac asked: no pictures arriving", true);
      else if (m.type === "inUse") { inUse = !!m.on; updatePill(); }
      else if (m.type === "keeps") keeping(!!m.on);                        // Rooms only
    };
    sock.onclose = (ev) => {
      if (sock !== ws) return;
      lastClose = { code: ev.code, reason: ev.reason || "", clean: ev.wasClean, secs: Math.round((Date.now() - openedAt) / 1000) };
      clearInterval(pingTimer); inUse = false; keeping(false);
      if (!running) return;
      if (ended) return;                                  // the Mac said why (removed, paused, busy, not paired): no retry loop
      if (room && ev.code === 4004) return endedByMac("removed");
      if (room && ev.code === 4006) return endedByMac("closed");
      if (ev.code === 4000) {
        connState = "replaced"; updatePill();
        showNotice("Another phone took over the Mac's camera.", 0, "Use this phone again", () => { quickFails = 0; retry = 0; showNotice(""); connect(); });
        return;
      }
      if (!welcomed && ++quickFails >= 3) { connState = "unreachable"; updatePill(); }   // R47.8: keeps trying, and says so
      scheduleReconnect();
    };
    // Rooms: a socket that hangs while opening is given up on, so a short Wi-Fi drop is over before the Mac lets the phone go.
    if (room) setTimeout(() => { if (ws === sock && sock.readyState === 0) sock.close(); }, 4000);
  }
  // R51.1: the Mac says which build of this page it serves; an older page loads the new one, once per Mac build.
  function checkVersion(server) {
    let done = ""; try { done = sessionStorage.getItem("greenroomReloadedFor") || ""; } catch (_) { return; }   // no storage: cannot guard the loop
    const act = Rules.versionAction(myVersion, server, done);
    if (act === "stay-loop-guard") { note("page version " + myVersion + " differs from the Mac's " + server + " after a reload; staying"); return; }
    if (act !== "reload") return;
    note("page is old (" + (myVersion || "none") + ", the Mac has " + server + "): reloading");
    try { sessionStorage.setItem("greenroomReloadedFor", server); } catch (_) { return; }
    if (room) room.reloading(running);
    setTimeout(() => location.reload(), 150);
  }

  // R51.2: the pump (frame source + encoder) stopped producing pictures. Say why, rebuild it, keep the socket.
  function restartPump(reason, fromMac, reopen) {
    if (!running || !track || camBusy) return;
    lastActionAt = performance.now(); restartsInRow++;
    note("restarting the pump (" + (fromMac ? "Mac" : "page") + " #" + restartsInRow + "): " + reason + "; " + (pipe ? pipe.diag() : "no pipeline")
      + "; video " + (video.paused ? "paused" : "playing") + " ready " + video.readyState + " track " + (track && track.readyState) + (track && track.muted ? " muted" : "")
      + "; buffered " + (ws ? ws.bufferedAmount : 0) + " B");
    if (video.paused) { try { video.play(); } catch (_) {} }
    forceKey = true; droppingDelta = true;
    if (reopen) {                  // the pipeline alone did not help: reopen the camera
      note("reopening the camera");
      startCamera().catch((e) => note("camera reopen failed: " + (e && e.message)));
      return;
    }
    setupPipeline().catch((e) => { note("rebuild failed: " + (e && e.message)); rebuildSoon("after a failed rebuild"); });
  }
  function watchdogTick() {
    const now = performance.now();
    const act = Rules.watchdog({ now: now, lastOutputAt: lastOutputAt, armedAt: armedAt, lastActionAt: lastActionAt, restartsInRow: restartsInRow,
      shouldSend: !!(pipe && !camBusy && canSend() && pipe.codec === "h264") });
    if (act === "none") return;
    const quiet = Math.round((now - Math.max(lastOutputAt, armedAt)) / 100) / 10;
    if (backedUp() && ws.bufferedAmount > 4 * BUF_LIMIT && restartsInRow >= 2) {   // the socket itself is jammed: start a new one
      note("socket jammed with " + ws.bufferedAmount + " B unsent: reconnecting");
      lastActionAt = now; restartsInRow = 0; closeWith(ws, 4101, "socket jammed"); return;
    }
    restartPump("no encoded picture for " + quiet + " s", false, act === "camera");
  }

  // R47.4, R47.5, R47.6: the Mac says why it closed the socket. The page shows it and does not reconnect by itself.
  function endedByMac(why) {
    ended = why; clearTimeout(reconnectTimer);
    const mac = macName || "the Mac";
    if (room && why !== "busy") { stopAll(); return room.ended(why); }
    if (why === "removed") { stopAll(); showError("Removed from " + mac + ". Scan the code again to reconnect."); return; }
    if (why === "paused") { stopAll(); showError("Paused by " + mac + ". Tap Start camera to connect again."); return; }
    if (why === "notpaired") { stopAll(); showError(mac + " doesn\u2019t know this phone. Scan the code on the Mac to connect."); return; }
    connState = "busy"; updatePill();                    // busy: the camera keeps running, nothing is sent
    showNotice("Try again when the other phone stops.", 0, "Try again", () => { ended = ""; quickFails = 0; retry = 0; showNotice(""); connect(); });
  }
  function scheduleReconnect() {
    connState = "reconnecting"; updatePill();
    const delay = Math.min(room ? 2 : 8, 0.5 * Math.pow(2, retry++));   // R50.3: 0.5, 1, 2, 4, 8 s; keeps the same device id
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
    sendAway(false); lastMacMsg = Date.now(); armedAt = performance.now();   // the watchdog starts counting from now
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
    if (room) room.failed(e);
  }
  function stopAll() {
    running = false; clearTimeout(reconnectTimer); clearInterval(pingTimer); clearTimeout(noticeTimer); clearInterval(statTimer); clearInterval(watchTimer); stopSettle();
    teardownPipeline(); stopCamera(); stopMic();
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
    clearInterval(watchTimer); watchTimer = setInterval(watchdogTick, WATCHDOG_MS);
    requestWake();                                        // needs this tap on iOS
    showScreen(true); syncQualityUI(); connState = "connecting"; updatePill();
    try { await (room && track && track.readyState === "live" ? setupPipeline() : startCamera()); } catch (e) { return fail(e); }
    if (!room || room.wantsMic()) startMic().catch((e) => micOff("none"));   // R122: after the picture, never in its way
    showNotice(room ? room.tip(!!navigator.wakeLock) : navigator.wakeLock
      ? "Keep this page open. The screen stays on while the camera is sending. Turn the phone sideways for a wide picture."
      : "Keep this page open. This browser cannot keep the screen awake, so turn off Auto-Lock or the picture stops when the screen sleeps.", room ? 5000 : 9000);
    connect();
  }
  async function changeCamera() {
    if ((!running && !(room && track)) || camBusy) return;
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
  // Rooms: what its page may ask of the engine: the picture before Start, a try right now, and the microphone on or off.
  if (room) room.attach({
    peek: () => { syncQualityUI(); return startCamera(); },
    live: () => !!(track && track.readyState === "live"),
    retryNow: () => { if (!running || ended) return; retry = 0; quickFails = 0; connect(); },
    online: () => { if (running && !ended && (!ws || ws.readyState !== 1)) { retry = 0; quickFails = 0; connect(); } },
    setMic: (on) => {
      if (!running) return;
      if (on) return void startMic().catch(() => micOff("none"));
      stopMic(); micCfgMsg = JSON.stringify({ type: "audioOff", reason: "off" }); sendAudioConfig();
    },
  });
})();
