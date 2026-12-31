// Greenroom presenter page (docs/specs/stage-mode.md S3, S6). Plain JS, no libraries, nothing from the internet.
// Two ways in: a PDF (uploaded; the Mac draws the slides and this page shows the Mac's pictures and says which
// slide) or a link (shown in this tab, the tab is captured and sent as H.264 over the socket, same frame format as
// the phone camera). Pure decisions are in rules.js (tested by scripts/test-wificam-page.js).
"use strict";
(function () {
  const Rules = window.GreenroomRules;
  const $ = (id) => document.getElementById(id);
  const token = new URLSearchParams(location.search).get("k") || "";
  const MAX_UPLOAD = 200 * 1024 * 1024;     // the Mac refuses more (PresenterRules.maxUploadBytes)
  const BUF_LIMIT = 256 * 1024;
  const KEY_EVERY_MS = 2000;
  const BASE_BITRATE = 5e6;                 // 1080p
  const SCALE_STEPS = [1, 0.7, 0.5, 0.35];
  const el = {
    start: $("start"), deck: $("deck"), web: $("web"), slide: $("slide"), wait: $("wait"), frame: $("frame"), webNote: $("webNote"),
    controls: $("controls"), pill: $("pill"), pillText: $("pillText"), count: $("count"), stop: $("stopBtn"), fs: $("fsBtn"), ovCard: $("ovCard"), ovTitle: $("ovTitle"), ovBody: $("ovBody"),
    ovQuestion: $("ovQuestion"), qText: $("qText"), qName: $("qName"), ovJoin: $("ovJoin"), jQr: $("jQr"), jAddr: $("jAddr"), jCode: $("jCode"),
    drop: $("drop"), file: $("file"), pick: $("pickBtn"), form: $("linkForm"), link: $("link"), linkNote: $("linkNote"),
    helper: $("helper"), helperTitle: $("helperTitle"), helperBrowser: $("helperBrowser"), helperWays: $("helperWays"), helperRetry: $("helperRetry"), helperPdf: $("helperPdf"),
    startGate: $("startGate"), startBtn: $("startBtn"),
    progress: $("progress"), fill: $("progressFill"), progressText: $("progressText"), ready: $("readyBtn"), error: $("error"), hot: $("hot"),
  };

  let mode = null;                          // null | "pdf" | "link"
  let ws = null, wsGen = 0, retryTimer = 0, retryMs = 500, replaced = false;
  let deckCount = 0, cur = 0, deckTimer = 0;
  let linkURL = "", stream = null, pipe = null, pipeGen = 0, lastConfigMsg = null, forceKey = true, scaleStep = 0, calmSecs = 0, adaptTimer = 0;
  let idleTimer = 0;
  let presenting = false, everOpened = false, failedOpens = 0;   // link mode: Start presenting was clicked / the socket ever opened

  // ---------- small helpers
  function showError(text) { el.error.textContent = text; el.error.hidden = !text; }
  function setPill(state, text) { el.pill.dataset.state = state; el.pillText.textContent = text; }
  const canFullscreen = !!(document.documentElement.requestFullscreen || document.documentElement.webkitRequestFullscreen);
  const canCapture = !!(navigator.mediaDevices && navigator.mediaDevices.getDisplayMedia);
  function enterFullscreen() {
    try { const r = document.documentElement.requestFullscreen ? document.documentElement.requestFullscreen() : document.documentElement.webkitRequestFullscreen(); if (r && r.catch) r.catch(() => {}); return r; } catch (_) { return null; }
  }
  function inFullscreen() { return !!(document.fullscreenElement || document.webkitFullscreenElement); }
  function leaveFullscreen() { try { if (inFullscreen()) (document.exitFullscreen || document.webkitExitFullscreen).call(document); } catch (_) {} }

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
  });

  // ---------- the socket
  function send(obj) { if (ws && ws.readyState === 1) { ws.send(typeof obj === "string" ? obj : JSON.stringify(obj)); return true; } return false; }
  function note(text) { send({ type: "note", text: String(text).slice(0, 280) }); }
  function connect() {
    clearTimeout(retryTimer);
    const my = ++wsGen;
    let sock;
    try { sock = new WebSocket("wss://" + location.host + "/present/ws?k=" + encodeURIComponent(token)); } catch (_) { retryLater(); return; }
    sock.binaryType = "arraybuffer";
    ws = sock;
    sock.onopen = () => {
      if (my !== wsGen) return;
      retryMs = 500; everOpened = true; failedOpens = 0;
      setPill("live", mode === "link" ? "Streaming" : "Connected");
      if (mode === "pdf" && deckCount > 0) send({ type: "goto", slide: cur });
      if (mode === "link") { if (lastConfigMsg) send(lastConfigMsg); forceKey = true; }
    };
    sock.onmessage = (ev) => {
      if (my !== wsGen || typeof ev.data !== "string") return;
      let m; try { m = JSON.parse(ev.data); } catch (_) { return; }
      if (m.type === "deck") gotDeck(m.count | 0);
      else if (m.type === "keyframe") forceKey = true;
      else if (m.type === "overlay") setOverlay(m.kind, m.card);
    };
    sock.onclose = (ev) => {
      if (my !== wsGen) return;
      if (ev.code === 4000) { replaced = true; finish("Another presenter took over."); return; }
      if (ev.code === 4001) { finish("This presenter link was replaced. Open the new link from Greenroom."); return; }
      if (!everOpened && ++failedOpens >= 6) { finish("Could not connect to the Mac. Open the presenter link from Greenroom again."); return; }
      if (mode) { setPill("connecting", "Reconnecting…"); retryLater(); }
    };
    sock.onerror = () => {};
  }
  function retryLater() { if (!mode) return; clearTimeout(retryTimer); retryTimer = setTimeout(connect, retryMs); retryMs = Math.min(retryMs * 2, 5000); }

  // The top layer: cards the Mac pushes over the slides (or the framed page); a null card clears that kind. Text only,
  // never HTML. Kinds are independent: a question and the join card can both be up. The look is present.css.
  const reduceMotion = window.matchMedia && window.matchMedia("(prefers-reduced-motion: reduce)");
  function setShown(node, on) {
    clearTimeout(node._hideTimer);
    if (on) {
      node.hidden = false;
      void node.offsetWidth;                // the fade starts from the hidden state
      node.classList.add("show");
    } else {
      node.classList.remove("show");
      const wait = reduceMotion && reduceMotion.matches ? 0 : 280;
      node._hideTimer = setTimeout(() => { node.hidden = true; }, wait);
    }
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
  window.addEventListener("resize", function () { if (!el.ovJoin.hidden) fitLine(el.jAddr); });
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
      if (card) fitLine(el.jAddr);
    } else {
      if (card) { el.ovTitle.textContent = String(card.title || ""); el.ovTitle.hidden = !card.title; el.ovBody.textContent = String(card.body || ""); }
      setShown(el.ovCard, !!card);
    }
  }
  function clearOverlays() { setOverlay("card", null); setOverlay("question", null); setOverlay("join", null); }

  // ---------- leaving
  function finish(message) {
    mode = null; presenting = false; everOpened = false; failedOpens = 0;
    el.startGate.hidden = true;
    clearTimeout(deckTimer); clearTimeout(retryTimer); clearInterval(adaptTimer);
    stopPipeline();
    if (stream) { stream.getTracks().forEach((t) => t.stop()); stream = null; }
    wsGen++; if (ws) { try { ws.close(1000); } catch (_) {} ws = null; }
    leaveFullscreen();
    el.frame.src = "about:blank"; el.webNote.hidden = true; el.helper.hidden = true;
    el.deck.hidden = true; el.web.hidden = true; el.controls.hidden = true; el.start.hidden = false;
    el.progress.hidden = true; el.ready.hidden = true; el.pick.disabled = false; $("linkBtn").disabled = !canCapture; clearOverlays();
    el.slide.removeAttribute("src"); deckCount = 0; cur = 0;
    showError(message || "");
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
    upload(file);
  }
  function upload(file) {
    el.progress.hidden = false; el.ready.hidden = true; el.fill.style.width = "0%"; el.progressText.textContent = "Sending " + file.name + "\u2026";
    el.pick.disabled = true;
    const xhr = new XMLHttpRequest();
    xhr.open("POST", "/present/upload?k=" + encodeURIComponent(token) + "&n=" + encodeURIComponent(file.name));
    xhr.setRequestHeader("Content-Type", "application/octet-stream");
    xhr.upload.onprogress = (e) => {
      if (!e.lengthComputable) return;
      const p = Math.round(100 * e.loaded / e.total);
      el.fill.style.width = p + "%"; el.progressText.textContent = "Sending " + file.name + ": " + p + "%";
    };
    xhr.onerror = () => { el.progress.hidden = true; el.pick.disabled = false; showError("The upload failed. Check you are on the same wifi as the Mac."); };
    xhr.onload = () => {
      el.pick.disabled = false;
      let m = null; try { m = JSON.parse(xhr.responseText); } catch (_) {}
      if (xhr.status !== 200 || !m || !m.ok) {
        el.progress.hidden = true;
        showError(xhr.status === 403 ? "This link is not valid. Open the presenter link from Greenroom again." : ((m && m.error) || xhr.responseText.replace(/<[^>]*>/g, "").trim() || "The upload failed."));
        return;
      }
      if (m.kind === "deck") {
        // An HTML deck plays like a live link: the same two clicks. This one shares the tab, the next one goes full screen.
        el.fill.style.width = "100%"; el.progressText.textContent = "Your deck is ready.";
        el.ready.hidden = false; el.ready.focus();
        el.ready.onclick = () => { el.ready.hidden = true; el.progress.hidden = true; beginShare({ deck: m, hint: Rules_NOTE_DECK }); };
        return;
      }
      el.progressText.textContent = "Getting your slides ready\u2026";
      beginDeck();
    };
    xhr.send(file);
  }
  const Rules_NOTE_DECK = "Click the slide, then use the arrow keys to move through your deck.";
  function beginDeck() {
    mode = "pdf"; deckCount = 0; cur = 0; replaced = false;
    setPill("connecting", "Connecting…");
    el.start.hidden = true; el.deck.hidden = false; el.web.hidden = true; el.controls.hidden = false;
    el.fs.hidden = !canFullscreen || inFullscreen();
    el.wait.hidden = false; el.wait.textContent = "Getting your slides ready…"; el.count.textContent = "";
    connect();
    clearTimeout(deckTimer);
    deckTimer = setTimeout(() => { if (mode === "pdf" && deckCount === 0) finish("That file could not be opened as a PDF."); }, 30000);
    wake();
  }
  function gotDeck(count) {
    if (mode !== "pdf" || count < 1) return;
    clearTimeout(deckTimer);
    const first = deckCount === 0;
    deckCount = count;
    cur = Rules.clampSlide(cur, 0, count);
    if (first) cur = 0;
    el.wait.hidden = true;
    show(cur); send({ type: "goto", slide: cur });
  }
  function slideURL(i) { return "/present/slide/" + i + ".png?k=" + encodeURIComponent(token) + "&w=" + Rules.slideWidth(window.innerWidth, window.devicePixelRatio); }
  function show(i, tries) {
    el.count.textContent = (i + 1) + " / " + deckCount;
    const url = slideURL(i), img = new Image();
    img.onload = () => { if (i === cur) el.slide.src = url; if (i + 1 < deckCount) new Image().src = slideURL(i + 1); };   // swap when ready; then warm the next one
    img.onerror = () => { if (i === cur && (tries || 0) < 8) setTimeout(() => { if (i === cur) show(i, (tries || 0) + 1); }, 600); };
    img.src = url;
  }
  function step(s) {
    if (mode !== "pdf" || deckCount < 1) return;
    const next = Rules.clampSlide(cur, s, deckCount);
    if (next === cur) return;
    cur = next; show(cur); send({ type: "goto", slide: cur });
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

  // ---------- link
  if (!canCapture) { el.linkNote.hidden = false; el.linkNote.textContent = "Links need a laptop browser. Upload a PDF instead."; $("linkBtn").disabled = true; el.link.disabled = true; }
  el.form.addEventListener("submit", (e) => {
    e.preventDefault(); showError("");
    const r = Rules.normalizeLink(el.link.value);
    if (!r) { showError("That does not look like a link."); return; }
    if (!canCapture) { showError("Links need a laptop browser. Upload a PDF instead."); return; }
    beginShare({ url: r.url, hint: r.hint, ask: r.probe || r.look ? r.original : null, site: r.site });
  });

  // Click one (the "Share this tab" button): getDisplayMedia is called first, straight from the click, with nothing
  // awaited before it. The frame loads meanwhile. Click two ("Start presenting", `startPresenting`) goes full screen.
  // `opt`: { url, hint, ask } for a link (`ask`: a link the Mac should look at first: it answers direct, mirror or invalid)
  // or { deck, hint } for an uploaded HTML deck (the Mac's answer to the upload).
  function beginShare(opt) {
    let media;
    // TODO(audio): pass audio: true here (and send an audio track) when the slides' sound should reach the meeting.
    try { media = navigator.mediaDevices.getDisplayMedia({ video: { frameRate: 30 }, audio: false, preferCurrentTab: true, selfBrowserSurface: "include" }); }
    catch (err) { media = Promise.reject(err); }
    mode = "link"; replaced = false; presenting = false; scaleStep = 0; calmSecs = 0; lastConfigMsg = null; forceKey = true;
    el.start.hidden = true; el.deck.hidden = true; el.web.hidden = false; el.controls.hidden = false;
    el.fs.hidden = true; el.count.textContent = "";
    loadFrame(opt);
    el.webNote.hidden = false; el.webNote.textContent = (opt && opt.hint) || "If this site refuses to show here, stop and upload a PDF of your slides instead.";
    setTimeout(() => { if (mode === "link") el.webNote.hidden = true; }, 12000);
    setPill("connecting", "Choose what to share\u2026");
    wake();
    media.then((s) => {
      if (mode !== "link") { s.getTracks().forEach((t) => t.stop()); return; }
      stream = s;
      s.getVideoTracks()[0].addEventListener("ended", () => { if (stream === s && mode === "link") finish("Sharing stopped."); });
      connect(); adaptTimer = setInterval(adapt, 1000);
      showStart();   // nothing is sent until this is clicked, so the button never reaches the meeting
    }).catch((err) => finish(err && err.name === "NotAllowedError" ? "Sharing was not allowed, so nothing was sent. Try again and pick \u201cThis tab\u201d." : "Could not share the tab: " + (err && err.message)));
  }
  // The frame's address. Decks and mirrored sites live on the Mac's second port (their own origin, so they cannot reach
  // this page); `/__enter` there hands the frame a cookie and sends it to the first page.
  function loadFrame(opt) {
    el.frame.setAttribute("sandbox", Rules.frameSandbox(opt.site));
    el.frame.setAttribute("allow", Rules.frameAllow(opt.site));
    lastOpt = opt;
    const open = (src) => { if (mode === "link") el.frame.src = src; };
    const onDeckOrigin = (m) => {
      const base = "https://" + location.hostname + ":" + m.port;
      fetch(base + "/__ping", { mode: "no-cors" }).catch(() => {
        if (mode === "link") { el.webNote.hidden = false; el.webNote.textContent = "Your browser does not trust the slides\u2019 address yet. Open " + base + "/__ping once, accept the warning, then present again."; }
      });
      open(base + m.src);
    };
    if (opt.deck) { onDeckOrigin(opt.deck); return; }
    if (opt.ask) {
      fetch("/present/link?k=" + encodeURIComponent(token) + "&u=" + encodeURIComponent(opt.ask), { method: "POST" })
        .then((r) => r.json()).then((m) => {
          if (m && m.mode === "invalid") { finish(m.error); return; }
          showHelper(m && m.mode === "blocked" ? m.reason : null);
          if (m && m.mode === "mirror") onDeckOrigin(m); else open(m && m.src ? m.src : opt.url);
        }).catch(() => open(opt.url));
    } else open(opt.url);
  }
  // The frame loads even for a private deck (a browser that lets Google's frame use the presenter's sign-in shows it); the
  // strip above it says what to do if Google shows its own error. It goes when "Start presenting" is pressed.
  let lastOpt = null;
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
    presenting = false;
    stopPipeline();
    el.startGate.hidden = false; el.startBtn.focus();
    setPill(ws && ws.readyState === 1 ? "live" : "connecting", "Ready");
  }
  // Click two: full screen in its own click, then the frame gets the keys and the tab starts streaming.
  function startPresenting() {
    enterFullscreen();
    el.startGate.hidden = true;
    presenting = true; el.helper.hidden = true;
    if (stream && !pipe) attach(stream);
    focusFrame();
    setTimeout(focusFrame, 150);
  }
  el.startBtn.addEventListener("click", startPresenting);
  // Keys go to the deck: the frame takes focus when it loads and when full screen changes.
  function focusFrame() { if (mode !== "link") return; try { el.frame.focus(); if (el.frame.contentWindow) el.frame.contentWindow.focus(); } catch (_) {} }
  el.frame.addEventListener("load", () => { if (el.frame.src && el.frame.src !== "about:blank") focusFrame(); });
  document.addEventListener("fullscreenchange", () => setTimeout(focusFrame, 100));
  function attach(s) {
    stopPipeline();
    stream = s;
    const track = s.getVideoTracks()[0];
    pipe = startPipeline(track, ++pipeGen);
    setPill(ws && ws.readyState === 1 ? "live" : "connecting", ws && ws.readyState === 1 ? "Streaming" : "Connecting…");
  }

  // ---------- encoder (the phone page's, with a tab as the source)
  async function pickH264(w, h, bitrate) {
    if (typeof VideoEncoder === "undefined" || typeof VideoFrame === "undefined") return null;
    const tries = w * h > 1280 * 720 ? ["avc1.640028", "avc1.42E028"] : ["avc1.64001F", "avc1.42E01F"];
    for (const codec of tries) for (const hw of ["prefer-hardware", "no-preference"]) {
      const cfg = { codec, width: w, height: h, bitrate, framerate: 30, latencyMode: "realtime", avc: { format: "avc" }, hardwareAcceleration: hw };
      try { const r = await VideoEncoder.isConfigSupported(cfg); if (r && r.supported) return cfg; } catch (_) {}
    }
    return null;
  }
  const b64 = (u8) => { let s = ""; for (let i = 0; i < u8.length; i++) s += String.fromCharCode(u8[i]); return btoa(s); };
  function sendFrame(kind, tsMicros, payload) {
    const buf = new ArrayBuffer(9 + payload.byteLength), dv = new DataView(buf);
    dv.setUint8(0, kind); dv.setBigUint64(1, BigInt(Number.isFinite(tsMicros) ? Math.max(0, Math.round(tsMicros)) : 0), false);
    new Uint8Array(buf, 9).set(payload);
    ws.send(buf);
  }
  function canSend() { return ws && ws.readyState === 1; }
  function bitrate() { return BASE_BITRATE * SCALE_STEPS[scaleStep]; }

  // Reads the track's frames, keeps one encoder for the picture's settled size, and sends. Returns { stop, setBitrate }.
  function startPipeline(track, myGen) {
    let stopped = false, enc = null, cfg = null, srcW = 0, srcH = 0, outW = 0, outH = 0, building = false, differ = 0;
    let lastKeyAt = 0, lastFeed = 0, droppingDelta = true, canvas = null, reader = null, video = null, jpegTimer = 0;

    async function build(w, h) {
      building = true;
      try {
        const e = Rules.encodeSize(w, h, 1920);
        const c = await pickH264(e.w, e.h, bitrate());
        if (stopped || myGen !== pipeGen) return;
        if (enc) { try { enc.close(); } catch (_) {} enc = null; }
        srcW = w; srcH = h; differ = 0; canvas = null;
        if (!c) { cfg = null; outW = e.w; outH = e.h; note("no H.264 encoder: sending JPEG"); return; }
        cfg = c; outW = e.w; outH = e.h;
        droppingDelta = true; forceKey = true; lastConfigMsg = null;
        enc = new VideoEncoder({
          output: (chunk, meta) => {
            if (stopped || myGen !== pipeGen) return;
            if (meta && meta.decoderConfig && meta.decoderConfig.description) {
              const d = meta.decoderConfig.description;
              lastConfigMsg = JSON.stringify({ type: "config", codec: c.codec, width: c.width, height: c.height,
                description: b64(new Uint8Array(d.buffer ? d.buffer.slice(d.byteOffset, d.byteOffset + d.byteLength) : d)) });
              if (canSend()) ws.send(lastConfigMsg);                 // always before the key frame that follows
            }
            if (!canSend()) return;
            const isKey = chunk.type === "key";
            if (Rules.outputAction({ isKey: isKey, droppingDelta: droppingDelta, buffered: ws.bufferedAmount, limit: BUF_LIMIT }) === "drop") { droppingDelta = true; forceKey = true; return; }
            if (isKey) droppingDelta = false;
            const data = new Uint8Array(chunk.byteLength); chunk.copyTo(data);
            sendFrame(isKey ? 1 : 2, chunk.timestamp, data);
          },
          error: (er) => { note("encoder error: " + (er && er.message)); if (!stopped && myGen === pipeGen) { const w2 = srcW, h2 = srcH; enc = null; srcW = 0; setTimeout(() => { if (!stopped && !enc) build(w2, h2); }, 300); } },
        });
        enc.configure(c);
        note("encoder " + c.codec + " " + c.width + "x" + c.height + " from " + w + "x" + h);
      } finally { building = false; }
    }

    function onFrame(frame) {
      try {
        if (stopped || myGen !== pipeGen) return;
        const w = frame.displayWidth || frame.codedWidth, h = frame.displayHeight || frame.codedHeight, t = performance.now();
        if (!srcW) { if (!building) build(w, h); return; }
        // A new picture size (full screen on, a window resized) must stay for a moment before the encoder is rebuilt.
        if (w !== srcW || h !== srcH) { if (++differ >= 12 && !building) build(w, h); } else differ = 0;
        if (building || t - lastFeed < 30) return;
        if (!cfg) { jpeg(frame, w, h, t); return; }
        if (!enc || enc.state !== "configured" || !canSend()) return;
        const key = forceKey || t - lastKeyAt >= KEY_EVERY_MS;
        if (Rules.feedAction({ keyDue: key, buffered: ws.bufferedAmount, limit: BUF_LIMIT, queue: enc.encodeQueueSize }) === "skip") {
          if (!key && ws.bufferedAmount > BUF_LIMIT) { droppingDelta = true; forceKey = true; }
          return;
        }
        lastFeed = t;
        if (key) { forceKey = false; lastKeyAt = t; }
        let f = frame, own = null;
        if (w !== outW || h !== outH) {                           // drawn at the encoded size first
          if (!canvas) canvas = new OffscreenCanvas(outW, outH);
          canvas.getContext("2d").drawImage(frame, 0, 0, outW, outH);
          own = f = new VideoFrame(canvas, { timestamp: frame.timestamp });
        }
        enc.encode(f, { keyFrame: key });
        if (own) own.close();
      } catch (e) { note("encode threw: " + (e && e.message)); } finally { frame.close(); }
    }

    let jpegBusy = false;
    function jpeg(frame, w, h, t) {                                 // slow, but works without WebCodecs video
      if (jpegBusy || t - lastFeed < 250 || !canSend()) return;
      lastFeed = t; jpegBusy = true;
      if (!canvas) canvas = new OffscreenCanvas(outW, outH);
      canvas.getContext("2d").drawImage(frame, 0, 0, outW, outH);
      const ts = frame.timestamp;
      canvas.convertToBlob({ type: "image/jpeg", quality: 0.8 }).then((b) => b.arrayBuffer())
        .then((ab) => { if (canSend() && !stopped) sendFrame(3, ts, new Uint8Array(ab)); }).catch(() => {}).finally(() => { jpegBusy = false; });
    }

    if (typeof MediaStreamTrackProcessor !== "undefined") {
      reader = new MediaStreamTrackProcessor({ track }).readable.getReader();
      (async () => { for (;;) { const r = await reader.read(); if (r.done || stopped) break; onFrame(r.value); } })().catch(() => {});
    } else {
      video = document.createElement("video"); video.muted = true; video.playsInline = true; video.srcObject = new MediaStream([track]);
      video.play().catch(() => {});
      const tick = () => { if (stopped) return; if (video.videoWidth) { try { onFrame(new VideoFrame(video, { timestamp: Math.round(performance.now() * 1000) })); } catch (_) {} } requestAnimationFrame(tick); };
      requestAnimationFrame(tick);
    }
    return {
      setBitrate(b) { try { if (enc && enc.state === "configured" && cfg) { cfg = Object.assign({}, cfg, { bitrate: b }); enc.configure(cfg); forceKey = true; } } catch (_) {} },
      stop() { stopped = true; clearInterval(jpegTimer); try { if (reader) reader.cancel(); } catch (_) {} try { if (enc) enc.close(); } catch (_) {} if (video) { video.srcObject = null; } },
    };
  }
  function stopPipeline() { if (pipe) { pipe.stop(); pipe = null; } pipeGen++; }

  // Once a second: a socket that stays backed up lowers the bitrate a step; after 15 calm seconds it goes back up.
  function adapt() {
    if (!pipe || !ws) return;
    if (ws.bufferedAmount > BUF_LIMIT) {
      calmSecs = 0;
      if (scaleStep < SCALE_STEPS.length - 1) { scaleStep++; pipe.setBitrate(bitrate()); note("wifi is slow: bitrate " + Math.round(bitrate() / 1000) + " kbps"); }
    } else if (scaleStep > 0 && ++calmSecs >= 15) {
      calmSecs = 0; scaleStep--; pipe.setBitrate(bitrate()); note("wifi is better: bitrate " + Math.round(bitrate() / 1000) + " kbps");
    }
  }

  window.addEventListener("pagehide", () => { if (ws) try { ws.close(1000); } catch (_) {} });
})();
