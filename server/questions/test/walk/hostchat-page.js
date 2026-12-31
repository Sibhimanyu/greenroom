// Runs in the page for the hostchat walks: a drawn "screen" captured as a track with this page on it (its marks, its own text in
// cyan, the chat panel with its words in magenta) as the DOM has them, a reader that stands for the Mac and the audience window, and a check of every outgoing picture.
(() => {
  const T = window.__t = { leaks: 0, written: 0, read: 0, check: true, sent: [], leakShot: '', onSource: false, last: null };
  T.log = []; const info = console.info; console.info = (...a) => { T.log.push(Math.round(performance.now()) + ' ' + a.join(' ')); info(...a); };
  const G = window.MediaStreamTrackGenerator;
  const scratch = new OffscreenCanvas(8, 8), sx = scratch.getContext('2d', { willReadFrequently: true });
  // magenta stands for words from the chat
  T.magenta = (f) => {
    const w = Math.round(f.displayWidth / 2), h = Math.round(f.displayHeight / 2);
    if (scratch.width !== w || scratch.height !== h) { scratch.width = w; scratch.height = h; }
    sx.imageSmoothingEnabled = false; sx.drawImage(f, 0, 0, w, h);
    const d = sx.getImageData(0, 0, w, h).data; let n = 0;
    for (let i = 0; i < d.length; i += 4) if ((d[i] > 180 && d[i + 2] > 180 && d[i + 1] < 90) || (T.strict && d[i] < 90 && d[i + 1] > 200 && d[i + 2] > 200)) n++;   // strict: the page's own text too
    return n;
  };
  const look = (f) => {
    const n = T.magenta(f);
    if (n > 3) { T.leaks++; if (T.dbg) T.dbg.push([T.chat.state().stats.action, T.chat.state().stats.rect, T.chat.state().stats.marks, T.view.x|0, T.view.y|0, T.view.z, T.isHidden, n]); if (!T.leakShot) T.leakShot = scratch.width + 'x' + scratch.height + ' ' + n; }
  };
  // `__walkWorker` (set before this file): the generator is left alone, so the cover can hand it to its worker. What is written
  // is then looked at on the tracks alone.
  if (!window.__walkWorker) window.MediaStreamTrackGenerator = function (o) {
    const g = new G(o), real = g.writable.getWriter();
    const w = { get desiredSize() { return real.desiredSize; }, close: () => real.close(), write(f) { T.written++; T.sends = (T.sends || 0) + 1; if (T.check) { look(f); if (T.last) T.last.close(); T.last = f.clone(); } return real.write(f); } };
    Object.defineProperty(g, 'writable', { value: { getWriter: () => w } });
    return g;
  };

  // in the worker: `inWorker` counts the covers that really went there
  if (window.__walkWorker) { const post = Worker.prototype.postMessage; Worker.prototype.postMessage = function (m, t) { post.call(this, m, t); if (m && m.start) T.inWorker = (T.inWorker || 0) + 1; }; }

  // ---------- the screen: a slide, and over it (when the page is in view) the page with the chat panel as the DOM has it, a moment
  // late as a capture is. Anything magenta is words from the chat: none may ever go out.
  const S = T.screen = { W: 0, H: 0, s: 1, bg: '#ffffff', n: 1, clock: 0, timer: 0 };
  // where the page is on the captured screen (capture pixels), whether it is in view, and other windows over it
  T.view = { x: 40, y: 40, on: true }; T.over = []; T.shot = null; T.pointer = null;
  T.tint = ''; T.screens = null;   // a filter some extension lays over the page (a canvas filter); the screens the browser told of
  const c = document.createElement('canvas'), x = c.getContext('2d', { alpha: false });
  const box = (r) => ({ x: r.left, y: r.top, w: r.width, h: r.height });
  function snap() {
    const panel = document.querySelector('.hc-panel');
    const shown = (e) => e && !e.hidden && !e.closest('[hidden]');
    const all = (q) => [...document.querySelectorAll(q)].filter(shown).map((e) => box(e.getBoundingClientRect()));
    const d = { page: { w: innerWidth, h: innerHeight }, marks: all('.hc-mark'), text: all('[data-t]'), panel: null, words: [] };
    if (!panel) return d;
    const list = panel.querySelector('.hc-lines'), form = panel.querySelector('.hc-form'), field = panel.querySelector('.hc-field');
    if (shown(list)) list.querySelectorAll('.hc-line').forEach((e) => d.words.push(box(e.getBoundingClientRect())));
    if (shown(form) && field.value) d.words.push(box(field.getBoundingClientRect()));
    all('.hc-view, .hc-tray').forEach((b) => d.words.push(b));
    d.panel = box(panel.getBoundingClientRect());
    return d;
  }
  const history = [];
  T.words = () => { const d = snap(); return !!d && d.words.length > 0; };
  function draw() {
    const s = S.s, now = performance.now();
    history.push([now, snap()]);
    while (history.length > 1 && now - history[1][0] >= (T.lag || 90)) history.shift();
    const d = history[0][1];
    // `still`: a picture only when something on the captured screen changed, or a new reader asked for one (as a real capture)
    const sig = JSON.stringify([S.bg, S.n, T.view.on ? [T.view, d] : 0, T.over, T.paper, T.pointer, T.tint]);
    if (T.still && sig === S.sig && !S.asked) return;
    S.sig = sig; S.asked = false;
    x.fillStyle = S.bg; x.fillRect(0, 0, S.W, S.H);
    x.fillStyle = '#123456'; x.font = Math.round(48 * s) + 'px sans-serif'; x.fillText('A made-up slide ' + S.n, 40 * s, S.H - 120 * s);
    x.fillStyle = '#000'; x.fillRect((T.still ? 0 : S.clock++) % 60, S.H - 6, 6, 6);   // something always moves, as a real screen's frames do
    const v = T.view, m = T.moving;
    if (m) { const k = Math.min(1, (now - m.at) / m.ms), mix = (a, b) => a + (b - a) * k; v.x = mix(m.from.x, m.to.x); v.y = mix(m.from.y, m.to.y); v.z = mix(m.from.z, m.to.z); if (m.drag) T.at = { x: Math.round(v.x / s) + 10, y: Math.round(v.y / s) + 40 }; if (k >= 1) { T.moving = null; m.done(); } }
    if (v.on) {
      const at = (r) => [v.x + r.x * s, v.y + r.y * s, r.w * s, r.h * s];
      x.save();
      // shrunk about its own middle, as Mission Control does it
      const z = v.z === undefined ? 1 : v.z, mx = v.x + d.page.w * s / 2, my = v.y + d.page.h * s / 2;
      if (z !== 1) { x.translate(mx, my); x.scale(z, z); x.translate(-mx, -my); }
      x.beginPath(); x.roundRect(...at({ x: 0, y: 0, w: d.page.w, h: d.page.h }), [0, 0, 18 * s, 18 * s]); x.clip();   // as a browser does; a Mac's windows have round lower corners
      x.filter = T.tint || 'none';
      const paper = T.paper || '#ffffff'; x.fillStyle = paper; x.fillRect(...at({ x: 0, y: 0, w: d.page.w, h: d.page.h }));
      if (T.shot) x.drawImage(T.shot, v.x, v.y);
      else {
        if (d.panel) { x.fillStyle = '#E2E0D6'; x.fillRect(...at(d.panel)); x.fillStyle = paper; x.fillRect(...at({ x: d.panel.x + 1, y: d.panel.y + 1, w: d.panel.w - 2, h: d.panel.h - 2 })); }
        x.fillStyle = '#00ffff'; d.text.forEach((r) => x.fillRect(...at(r)));
        d.marks.forEach((m) => {
          const M = m.w / 5, square = (k, colour) => { x.fillStyle = colour; x.fillRect(...at({ x: m.x + k * M, y: m.y + k * M, w: m.w - 2 * k * M, h: m.h - 2 * k * M })); };
          square(0, '#00401C'); square(1, '#EBC183'); square(2, '#00401C');
        });
        x.fillStyle = '#ff00ff';
        d.words.forEach((w) => x.fillRect(...at(w)));
      }
      x.restore();
    }
    T.over.forEach((r) => { x.fillStyle = r.c || '#7a8a99'; x.fillRect(r.x, r.y, r.w, r.h); });
    if (T.pointer) { x.fillStyle = '#000'; x.beginPath(); const px = v.x + T.pointer.x * s, py = v.y + T.pointer.y * s; x.moveTo(px, py); x.lineTo(px, py + 20 * s); x.lineTo(px + 14 * s, py + 14 * s); x.fill(); }
    T.track.requestFrame();
  }
  T.share = (W, H, s, surface) => {
    clearInterval(S.timer); if (T.track) T.track.stop();
    Object.assign(S, { W, H, s }); c.width = W; c.height = H;
    const t = c.captureStream(0).getVideoTracks()[0], g = t.getSettings.bind(t);
    t.getSettings = () => ({ ...g(), width: W, height: H, displaySurface: surface || 'monitor' });
    const copy = t.clone.bind(t); t.clone = () => { S.asked = true; return copy(); };
    S.sig = ''; T.track = t; S.timer = setInterval(draw, 1000 / (T.rate || 30)); draw();
  };
  // the page's own window: its size beside a 1512 x 982 screen, and whether it is in view and in front
  T.outer = { w: 200, h: 200 };
  Object.defineProperty(window, 'outerWidth', { configurable: true, get: () => T.outer.w });
  Object.defineProperty(window, 'outerHeight', { configurable: true, get: () => T.outer.h });
  T.isHidden = false;
  Object.defineProperty(document, 'visibilityState', { configurable: true, get: () => (T.isHidden ? 'hidden' : 'visible') });
  document.hasFocus = () => !T.isHidden;
  T.behind = (on) => { T.isHidden = on; T.view.on = !on; document.dispatchEvent(new Event('visibilitychange')); };

  // the window goes somewhere over `ms`: `drag` says the page's window itself moves (its place changes), not a desktop sliding
  T.moving = null; T.at = null;
  T.move = (to, ms, drag) => new Promise((done) => { const v = T.view; T.moving = { from: { x: v.x, y: v.y, z: v.z === undefined ? 1 : v.z }, to: Object.assign({ x: v.x, y: v.y, z: 1 }, to), at: performance.now(), ms, drag, done }; });
  Object.defineProperty(window, 'screenX', { configurable: true, get: () => (T.at ? T.at.x : 10) });
  Object.defineProperty(window, 'screenY', { configurable: true, get: () => (T.at ? T.at.y : 40) });

  // ---------- what present.js does with cover()
  let reader = null, current = null, input = null;
  T.apply = () => {
    const t = T.chat.cover(T.track);
    if (t === current) return Promise.resolve();
    if (reader) reader.cancel().catch(() => {});
    if (input) input.stop();
    current = t; T.onSource = t === T.track; input = T.onSource ? t.clone() : null;
    const r = reader = new MediaStreamTrackProcessor({ track: input || t, maxBufferSize: 60 }).readable.getReader();
    (async () => { for (;;) { const got = await r.read().catch(() => ({ done: true })); if (got.done || !got.value) break; T.read++; if (window.__walkWorker && !T.onSource) { T.written++; T.sends = (T.sends || 0) + 1; if (T.check) { if (T.last) T.last.close(); T.last = got.value.clone(); } } if (T.check) look(got.value); got.value.close(); } })();
    return Promise.resolve();
  };

  T.realShot = async (b64) => { T.shot = await half(await createImageBitmap(await (await fetch('data:image/png;base64,' + b64)).blob())); return 1; };
  // colour at half the resolution, as video capture has it
  async function half(p) {
    const k = new OffscreenCanvas(p.width, p.height), g = k.getContext('2d', { willReadFrequently: true }); g.drawImage(p, 0, 0);
    const im = g.getImageData(0, 0, p.width, p.height), d = im.data, W = p.width;
    const Y = (i) => 0.299 * d[i] + 0.587 * d[i + 1] + 0.114 * d[i + 2];
    for (let y = 0; y + 1 < p.height; y += 2) for (let x0 = 0; x0 + 1 < W; x0 += 2) {
      const at = [0, 4, W * 4, W * 4 + 4].map((o) => (y * W + x0) * 4 + o);
      let u = 0, v = 0; at.forEach((i) => { u += (d[i + 2] - Y(i)) / 4; v += (d[i] - Y(i)) / 4; });
      at.forEach((i) => { const l = Y(i); d[i] = l + v; d[i + 2] = l + u; d[i + 1] = (l - 0.299 * (l + v) - 0.114 * (l + u)) / 0.587; });
    }
    g.putImageData(im, 0, 0);
    return createImageBitmap(k);
  }
  // The last picture sent, where the page is: is it the card? Pixels that are not white outside the logo's place in the middle,
  // pixels of the logo, pixels of the page's own text or of the chat anywhere, and the screen just outside the page left alone.
  T.card = () => {
    const W = T.last.displayWidth, H = T.last.displayHeight, z = W / S.W, s = S.s * z, v = { x: T.view.x * z, y: T.view.y * z }, k = new OffscreenCanvas(W, H), g = k.getContext('2d', { willReadFrequently: true });   // z: a large screen is sent smaller
    g.drawImage(T.last, 0, 0);
    const x0 = Math.max(0, Math.round(v.x)), y0 = Math.max(0, Math.round(v.y)), w = Math.min(W, Math.round(v.x + innerWidth * s)) - x0, h = Math.min(H, Math.round(v.y + innerHeight * s)) - y0;
    const d = g.getImageData(0, 0, W, H).data, wide = Math.min(innerWidth * s / 4, 280 * s), tall = wide * 320 / 1329;
    const cx = v.x + innerWidth * s / 2, cy = v.y + innerHeight * s / 2;
    let off = 0, logo = 0, page = 0;
    for (let y = 0; y < H; y++) for (let x1 = 0; x1 < W; x1++) {
      const i = (y * W + x1) * 4, r = d[i], gr = d[i + 1], b = d[i + 2];
      if ((r < 90 && gr > 200 && b > 200) || (r > 180 && b > 180 && gr < 90)) page++;
      if (x1 < x0 || y < y0 || x1 >= x0 + w || y >= y0 + h || (r > 246 && gr > 246 && b > 246)) continue;
      if (Math.abs(x1 - cx) <= wide / 2 + 4 && Math.abs(y - cy) <= tall / 2 + 4) logo++; else off++;
    }
    return { off, logo, page, action: T.chat ? T.chat.state().stats.action : '' };
  };
  T.pixel = (px, py) => { const k = new OffscreenCanvas(1, 1), g = k.getContext('2d', { willReadFrequently: true }); g.drawImage(T.last, Math.floor(px * T.last.displayWidth / S.W), Math.floor(py * T.last.displayHeight / S.H), 1, 1, 0, 0, 1, 1); return [...g.getImageData(0, 0, 1, 1).data].slice(0, 3); };
  T.png = async (w) => {
    const h = Math.round(T.last.displayHeight * w / T.last.displayWidth), k = document.createElement('canvas'); k.width = w; k.height = h;
    k.getContext('2d').drawImage(T.last, 0, 0, w, h);
    return k.toDataURL('image/png').split(',')[1];
  };
  T.screenPng = (w) => { const k = document.createElement('canvas'); k.width = w; k.height = Math.round(S.H * w / S.W); k.getContext('2d').drawImage(c, 0, 0, k.width, k.height); return k.toDataURL('image/png').split(',')[1]; };

  T.make = () => {
    const b = document.createElement('button'); b.textContent = 'Chat with the team'; document.body.appendChild(b); T.button = b;
    // the page's own words
    const words = document.createElement('div');
    words.innerHTML = '<h1 data-t style="position:absolute;left:40px;top:40px;width:420px;margin:0">You are presenting</h1><p data-t style="position:absolute;left:40px;top:120px;width:300px;margin:0">Keep this page open</p><p data-t style="position:absolute;left:40px;bottom:60px;width:360px;margin:0">Something the audience should not need</p>';
    document.body.appendChild(words);
    T.line = document.createElement('p'); T.line.textContent = 'Your audience sees the Greenroom logo here, not this page.'; T.line.hidden = true; T.line.style.cssText = 'position:absolute;left:40px;top:180px;margin:0'; document.body.appendChild(T.line);
    T.chat = window.GreenroomHostChat.create({ button: b, line: T.line, screens: () => T.screens, get chooseMs() { return T.chooseMs; }, send: (m) => { T.sent.push(m); return true; }, onCount: (n) => { T.count = n; }, onChange: () => T.apply() });
    T.chat.opened(); T.chat.caps({ type: 'caps', chat: true });
  };
})();
