// The audience screen as the Mac draws it, on this laptop's display (plans/rooms/briefs/day-29-same-on-laptop.md). The Mac says
// {"type":"picture","on":true}; this page offers a receive-only line, and every frame that comes carries, in eight lines under the
// picture, where this laptop's own screen goes. One canvas: the Mac's picture, and the screen drawn into the place that very frame
// names, so picture and place always change together. Once it is up it stays: pictures that stop, a line that dies or is made
// again, leave the last one there with this screen live in it. It goes only when the Mac says off, or this page takes it down.
// Also the reactions rising over the audience screen ({"type":"floats"}).
"use strict";
(function (root) {
  const CELLS = 96, LINES = 8, LOGO = "/logo.svg";
  const WIDTHS = [3, 2, 1, 1, 1, 12, 12, 12, 12, 8, 8, 16];

  // Only where the pictures can be read and are decoded in hardware; anything else keeps today's picture.
  function can(win) {
    try {
      const v = win.HTMLVideoElement;
      if (!win.RTCPeerConnection || !win.VideoFrame || !win.OffscreenCanvas || !v || !("requestVideoFrameCallback" in v.prototype)) return false;
      return win.RTCRtpReceiver.getCapabilities("video").codecs.some(h264);
    } catch (_) { return false; }
  }
  const h264 = (c) => c.mimeType === "video/H264" && /packetization-mode=1;profile-level-id=42e01f/.test(c.sdpFmtpLine || "");

  function crc(bits) { let c = 0; for (const b of bits) { const top = ((c >> 7) & 1) ^ b; c = (c << 1) & 255; if (top) c ^= 7; } return c; }
  // The 96 cells as 0 and 1. null: not a mark, or one that did not come through whole.
  function mark(bits) {
    if (bits.length !== CELLS) return null;
    const body = bits.slice(0, -8);
    if (bits.slice(-8).reduce((a, b) => (a << 1) | b, 0) !== crc(body)) return null;
    let at = 0;
    const v = WIDTHS.map((n) => body.slice(at, (at += n)).reduce((a, b) => (a << 1) | b, 0));
    if (v[0] !== 5 || v[1] !== 1) return null;
    return { whole: v[2] === 1, holdsYours: v[3] === 1, fit: v[4] === 1, x: v[5] / 4096, y: v[6] / 4096, w: v[7] / 4096, h: v[8] / 4096, radius: v[9] / 4096, picture: v[10], frame: v[11] };
  }
  // The place in canvas pixels, the screen fitted (or filled) in it as the Mac fits it, and what is cut to.
  function placed(m, W, H, vw, vh) {
    const box = { x: m.x * W, y: m.y * H, w: m.w * W, h: m.h * H };
    const k = (m.fit ? Math.min : Math.max)(box.w / vw, box.h / vh);
    const at = { x: box.x + (box.w - vw * k) / 2, y: box.y + (box.h - vh * k) / 2, w: vw * k, h: vh * k };
    return { box, at, clip: m.fit ? at : box, radius: m.radius * W };
  }
  // One reaction, `age` 0 to 1 of its life: its middle and height as shares of the page's height (x of its width). The Mac's numbers.
  function floatAt(f, o, age) {
    const up = o.still ? f.stillUp : 1 - Math.pow(1 - age, o.slowing);
    const swing = o.still ? 0 : Math.sin(age * 4 + f.phase) * f.sway;
    const seen = Math.min(1, age / o.fadeIn) * (age < o.fadeFrom ? 1 : 1 - (age - o.fadeFrom) / (1 - o.fadeFrom));
    return { x: f.x, swing, y: f.bottom - (o.foot + o.rise * up + f.size / 2), size: f.size, opacity: Math.max(0, o.opacity * seen) };
  }

  // This laptop's screen painted into the Mac's picture, for the page's speed line (hostchat.js): new pictures a second, and ms
  // from capture (`GreenroomHostChatCame`, epoch ms of the covered picture last sent) to paint.
  let timed = null;
  const none = () => ({ n: 0, sum: 0, timed: 0, worst: 0, came: 0, at: performance.now() });
  function counted() {
    if (!timed) timed = none();
    const came = root.GreenroomHostChatCame || 0;
    if (came && came === timed.came) return;   // the same picture again
    timed.came = came; timed.n++;
    if (!came) return;
    const ms = performance.timeOrigin + performance.now() - came;
    timed.timed++; timed.sum += ms; if (ms > timed.worst) timed.worst = ms;
  }
  function speed() {
    const t = timed;
    timed = null;
    if (!t || !t.n) return null;
    return { painted: t.n / Math.max(0.001, (performance.now() - t.at) / 1000), ms: t.timed ? t.sum / t.timed : 0, worst: t.worst };
  }

  // o: { win, stage, frame (what the question card moves), local (the video of this laptop's screen), send(obj), hidden(), shown() (the picture came or went), log(words) for the Mac\u2019s log, iceServers }
  function create(o) {
    const win = o.win, doc = win.document, able = can(win);
    const macVideo = doc.createElement("video"), canvas = doc.createElement("canvas"), floats = doc.createElement("div");
    macVideo.className = "lap-mac"; macVideo.muted = true; macVideo.playsInline = true; macVideo.setAttribute("aria-hidden", "true");
    canvas.className = "lap-pic"; canvas.setAttribute("aria-hidden", "true"); canvas.hidden = true;
    floats.className = "lap-floats"; floats.setAttribute("aria-hidden", "true");
    o.frame.insertBefore(macVideo, o.frame.firstChild); o.frame.appendChild(canvas); o.frame.appendChild(floats);   // in the picture: it moves with it, under the cards
    const logo = win.Image ? new win.Image() : null;
    if (logo) { logo.onload = () => paint(); logo.src = LOGO; }
    let strip = null, out = null, pc = null, ice = [], gen = 0, held = null, now = null, painted = false, watch = 0, armed = null, turn = 0, rising = [], raf = null;

    function read(frame) {
      if (!strip) strip = new win.OffscreenCanvas(CELLS, 1).getContext("2d", { willReadFrequently: true });
      strip.imageSmoothingEnabled = false;
      strip.drawImage(frame, 0, frame.displayHeight - LINES + 3, frame.displayWidth, 2, 0, 0, CELLS, 1);
      const px = strip.getImageData(0, 0, CELLS, 1).data, bits = [];
      for (let i = 0; i < CELLS; i++) bits.push(px[i * 4 + 1] > 127 ? 1 : 0);
      return mark(bits);
    }
    const log = (words) => { if (o.log) o.log("picture: " + words); };
    function card(x, y, w, h, radius) {
      out.save(); out.beginPath(); out.roundRect(x, y, w, h, radius); out.clip();
      out.fillStyle = "#fff"; out.fillRect(x, y, w, h);
      if (logo && logo.complete && logo.naturalWidth) { const lw = w * 0.28, lh = lw * logo.naturalHeight / logo.naturalWidth; out.drawImage(logo, x + (w - lw) / 2, y + (h - lh) / 2, lw, lh); }
      out.restore();
    }
    // Every paint asks "hidden?" afresh. Hidden over the Mac's finished picture, the card covers all of it: frames already on their
    // way may still have the screen in them.
    function paint() {
      if (!held || !now) return;
      const W = canvas.width, H = canvas.height, hidden = o.hidden();
      if (hidden && now.whole) { card(0, 0, W, H, 0); return; }
      const v = o.local, ready = !!v.videoWidth && v.readyState >= 2;
      // Their screen is changing hands for a moment: what was last painted stays, rather than an empty place.
      if (!now.whole && !hidden && !ready && painted) return;
      out.drawImage(held, 0, 0, held.displayWidth, held.displayHeight - LINES, 0, 0, W, H);
      if (now.whole) return;
      if (hidden) { card(now.x * W, now.y * H, now.w * W, now.h * H, now.radius * W); return; }
      if (!ready) return;
      painted = true;
      const p = placed(now, W, H, v.videoWidth, v.videoHeight);
      out.save(); out.beginPath(); out.roundRect(p.clip.x, p.clip.y, p.clip.w, p.clip.h, p.radius); out.clip();
      out.drawImage(v, p.at.x, p.at.y, p.at.w, p.at.h);
      out.restore();
    }
    function onFrame() {
      if (!pc || !macVideo.videoWidth) return;
      let frame;
      try { frame = new win.VideoFrame(macVideo); } catch (_) { return; }
      const m = read(frame);
      if (!m) { frame.close(); return; }
      const W = frame.displayWidth, H = frame.displayHeight - LINES;
      if (!out || canvas.width !== W || canvas.height !== H) { canvas.width = W; canvas.height = H; painted = false; out = canvas.getContext("2d", { alpha: false }); }
      if (held) held.close();
      held = frame; now = m;
      paint();
      show(true);
    }
    // Told in the same turn: what the page holds beside its own screen goes and comes with the picture, never both and never neither.
    function show(on) { if (canvas.hidden === !on) return; canvas.hidden = !on; log(on ? "up" : "down"); if (o.shown) o.shown(); }
    // Frame callbacks belong to the window the video is in, and #stage moves between two: asked again whenever it has moved.
    function arm() {
      const my = ++turn;
      armed = macVideo.ownerDocument;
      const mac = () => { if (my !== turn) return; onFrame(); macVideo.requestVideoFrameCallback(mac); };
      const local = () => { if (my !== turn) return; if (!canvas.hidden) { paint(); if (now && !now.whole && !o.hidden()) counted(); } o.local.requestVideoFrameCallback(local); };
      if (macVideo.requestVideoFrameCallback) macVideo.requestVideoFrameCallback(mac);
      if (o.local.requestVideoFrameCallback) o.local.requestVideoFrameCallback(local);
    }
    function tick() {
      if ((pc || !canvas.hidden) && armed !== macVideo.ownerDocument) { try { const p = macVideo.play(); if (p && p.catch) p.catch(() => {}); } catch (_) {} arm(); }
      if (!pc && canvas.hidden) stopWatch();
    }
    // Today's picture: the canvas goes, and nothing of the Mac's is kept.
    function plain() {
      show(false);
      if (held) { held.close(); held = null; }
      now = null; painted = false;
    }
    function close() {
      gen++; turn++; armed = null; ice = [];
      if (pc) { pc.onicecandidate = pc.ontrack = pc.onconnectionstatechange = null; try { pc.close(); } catch (_) {} pc = null; }
      macVideo.srcObject = null;
    }
    function stopWatch() { if (watch) { win.clearInterval(watch); watch = 0; } }
    function off() { close(); plain(); stopWatch(); }
    function open() {
      close();
      log(canvas.hidden ? "line asked" : "line asked again, the last one kept");
      const my = gen, conn = new win.RTCPeerConnection({ iceServers: o.iceServers });
      pc = conn;
      const line = conn.addTransceiver("video", { direction: "recvonly" });
      try { line.setCodecPreferences(win.RTCRtpReceiver.getCapabilities("video").codecs.filter((c) => h264(c) || c.mimeType === "video/rtx")); } catch (_) {}
      conn.onicecandidate = (e) => { if (e.candidate && my === gen) o.send({ type: "picture", ice: e.candidate.toJSON() }); };
      conn.ontrack = (e) => {
        if (my !== gen) return;
        if ("playoutDelayHint" in e.receiver) e.receiver.playoutDelayHint = 0;
        macVideo.srcObject = new win.MediaStream([e.track]);
        try { const p = macVideo.play(); if (p && p.catch) p.catch(() => {}); } catch (_) {}
        arm();
      };
      conn.createOffer().then((offer) => conn.setLocalDescription(offer)).then(() => { if (my === gen) o.send({ type: "picture", offer: conn.localDescription.sdp }); }).catch(() => {});
      if (!watch) watch = win.setInterval(tick, 250);
    }

    function draw() {
      const w = floats.ownerDocument.defaultView || win, at = Date.now();
      const bw = floats.clientWidth, bh = floats.clientHeight;
      rising = rising.filter((f) => { if ((at - f.start) / 1000 < f.o.life) return true; f.el.remove(); return false; });
      rising.forEach((f) => {
        const age = (at - f.start) / 1000 / f.o.life;
        if (age < 0) { f.el.style.opacity = "0"; return; }
        // The page is fitted whole in the display, as the picture is.
        const H = Math.min(bh, bw / f.o.aspect), W = H * f.o.aspect, p = floatAt(f, f.o, age);
        f.el.style.fontSize = p.size * H + "px"; f.el.style.opacity = String(p.opacity);
        f.el.style.transform = "translate(" + ((bw - W) / 2 + p.x * W + p.swing * H) + "px," + ((bh - H) / 2 + p.y * H + p.size * H / 2) + "px) translate(-50%,-50%)";
      });
      raf = rising.length ? { w, id: w.requestAnimationFrame(draw) } : null;
    }
    function rise(m) {
      if (!Array.isArray(m.list)) return;
      const opts = { still: !!m.still, aspect: m.aspect || 16 / 9, life: m.life, rise: m.rise, foot: m.foot, slowing: m.slowing, opacity: m.opacity, fadeIn: m.fadeIn, fadeFrom: m.fadeFrom };
      if (!(opts.life > 0)) return;
      m.list.slice(0, 40).forEach((f) => {
        if (rising.length >= 60 || rising.some((r) => r.id === f.id)) return;
        const el = floats.ownerDocument.createElement("span");
        el.textContent = String(f.emoji).slice(0, 16); el.style.opacity = "0"; floats.appendChild(el);
        rising.push({ id: f.id, el, o: opts, start: Date.now() + f.wait * 1000, x: f.x, bottom: f.bottom, size: f.size, sway: f.sway, phase: f.phase, stillUp: f.stillUp });
      });
      // the window it was asked of may be gone: asked again
      if (raf) { try { raf.w.cancelAnimationFrame(raf.id); } catch (_) {} raf = null; }
      if (rising.length) draw();
    }

    return {
      can: able,
      heard(m) {
        if (m.type === "floats") { rise(m); return; }
        if (!able) return;
        if (m.on === true) open();
        else if (m.on === false) { log("the Mac said off"); off(); }
        else if (typeof m.answer === "string" && pc) {
          const conn = pc;
          conn.setRemoteDescription({ type: "answer", sdp: m.answer }).then(() => { const q = ice; ice = []; q.forEach((c) => conn.addIceCandidate(c).catch(() => {})); }).catch(() => {});
        } else if (m.ice && pc) { if (pc.remoteDescription) pc.addIceCandidate(m.ice).catch(() => {}); else ice.push(m.ice); }
      },
      // The link to the Mac dropped: the last picture stays, the screen in it live (`close` ends the frame callbacks;
      // `tick` asks for them again while the canvas is up).
      lost() { close(); if (canvas.hidden) return; if (!watch) watch = win.setInterval(tick, 250); },
      off() { off(); rising.forEach((f) => f.el.remove()); rising = []; },
      // "Hide my screen" pressed or lifted: painted in that same turn.
      repaint: paint,
      showing: () => !canvas.hidden,
    };
  }
  root.GreenroomLaptopPicture = { create, can, mark, placed, floatAt, speed };
})(window);
