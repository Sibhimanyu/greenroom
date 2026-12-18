// stage3d.js: one persistent clay-render room for every step of the presenter guide, with a camera that flies to
// whatever the step needs. createStage3D(container, { theme, reducedMotion }) ->
//   { setState(step), setShot(name), setTheme(t), seek(ms), resize(), pause(), resume(), dispose() }
// Steps: extend, allow, share, go, lost, live. Shots: wide, port, screen.
// Colours: every neutral and every accent is read from the page's CSS tokens (present.css, DESIGN.md) through
// getComputedStyle on the container; the fallbacks are the DESIGN.md neutral values only. There is no hardcoded green.
let THREE = null; // loaded lazily by createStage3D, so the page pays for three.js only when a set-up step shows
let V = null;
export function supported() {
  try { const c = document.createElement('canvas'); return !!(c.getContext('webgl2') || c.getContext('webgl')); } catch (e) { return false; }
}

const DARK_FB = { '--bg': '#0F1115', '--soft': '#171A20', '--soft2': '#1F232B', '--band': '#13161B', '--line': '#2A2F38', '--line-strong': '#3A404B', '--ink': '#F2F4F7', '--body': '#C5CBD5', '--faint': '#98A2B3' };
const LIGHT_FB = { '--bg': '#FAFAF7', '--soft': '#FFFFFF', '--soft2': '#F2F4F7', '--band': '#F4F5EF', '--line': '#EAECF0', '--line-strong': '#D0D5DD', '--ink': '#101828', '--body': '#475467', '--faint': '#667085' };
// What a screen shows is always the light UI of the presenter's Mac, so these stay light whatever the page theme is.
const S = { soft: '#FFFFFF', soft2: '#F2F4F7', line: '#EAECF0', strong: '#D0D5DD', ink: '#101828', body: '#475467', faint: '#98A2B3' };
const ease = (t) => (t < 0.5 ? 4 * t * t * t : 1 - Math.pow(-2 * t + 2, 3) / 2);
const clamp01 = (x) => Math.max(0, Math.min(1, x));
const mulberry = (a) => () => { a |= 0; a = (a + 0x6D2B79F5) | 0; let t = Math.imul(a ^ (a >>> 15), 1 | a); t = (t + Math.imul(t ^ (t >>> 7), 61 | t)) ^ t; return ((t ^ (t >>> 14)) >>> 0) / 4294967296; };

// ---- geometry helpers ----
function rrShape(w, h, r) {
  const s = new THREE.Shape(), x = -w / 2, y = -h / 2; r = Math.min(r, w / 2, h / 2);
  s.moveTo(x + r, y); s.lineTo(x + w - r, y); s.quadraticCurveTo(x + w, y, x + w, y + r); s.lineTo(x + w, y + h - r);
  s.quadraticCurveTo(x + w, y + h, x + w - r, y + h); s.lineTo(x + r, y + h); s.quadraticCurveTo(x, y + h, x, y + h - r);
  s.lineTo(x, y + r); s.quadraticCurveTo(x, y, x + r, y); return s;
}
function rbox(w, h, d, r, b = 0.02) {
  const g = new THREE.ExtrudeGeometry(rrShape(w - 2 * b, h - 2 * b, Math.max(0.001, r - b)), { depth: Math.max(0.001, d - 2 * b), bevelEnabled: true, bevelThickness: b, bevelSize: b, bevelSegments: 3, curveSegments: 8 });
  g.center(); return g;
}
function rr(c, x, y, w, h, r) { c.beginPath(); c.roundRect(x, y, w, h, r); }

export async function createStage3D(container, opts = {}) {
  if (!supported()) return null;
  if (!THREE) { THREE = await import('./vendor/three.module.min.js'); V = THREE.Vector3; }
  let theme = opts.theme === 'dark' ? 'dark' : 'light';
  const reduced = () => !!opts.reducedMotion;
  let raf = 0, paused = false, last = 0, disposed = false, width = 1, height = 1; let api = null; let ran = false; let issues = [];
  const disposables = [];
  const track = (o) => { disposables.push(o); return o; };

  // ---- tokens ----
  let T = {};
  function readTokens() {
    const cs = getComputedStyle(container), fb = theme === 'dark' ? DARK_FB : LIGHT_FB;
    const v = (n, d) => (cs.getPropertyValue(n).trim() || d || '');
    T = {};
    for (const k in fb) T[k.slice(2)] = v(k, fb[k]);
    T.lime = v('--accent-lime') || v('--green') || v('--brand-green');
    T.onGreen = v('--on-green', '#101828');
    T.amber = v('--net') || v('--warn-text') || T.faint;
    T.scrOff = v('--scr-off', '#0A0C10');
    T.sans = v('--sans', 'system-ui, sans-serif');
  }
  readTokens();

  // ---- renderer / scene ----
  // quality tier: high = soft shadows (1024), DPR 1.5; medium = one hard shadow (512), DPR 1; low = baked blobs, no glow light, DPR 1
  const TIERS = ['high', 'medium', 'low'];
  let tier = TIERS.includes(opts.tier) ? opts.tier : 'high';
  let renderer = null, snapImg = null, released = false;
  function makeRenderer() {
    renderer = new THREE.WebGLRenderer({ antialias: tier === 'high', alpha: true, powerPreference: 'low-power' });
    renderer.setClearColor(0x000000, 0);
    renderer.domElement.style.cssText = 'display:block;width:100%;height:100%';
    container.appendChild(renderer.domElement);
    if (snapImg) { snapImg.remove(); snapImg = null; }
    released = false;
  }
  makeRenderer();
  const scene = new THREE.Scene();
  const camera = new THREE.OrthographicCamera(-10, 10, 6, -6, 0.1, 120);

  // ---- materials ----
  const mats = {};
  const clay = (key) => (mats[key] = track(new THREE.MeshStandardMaterial({ roughness: 0.9, metalness: 0 })));
  ['floor', 'stage', 'podium', 'lapBase', 'lapLid', 'frame', 'leg', 'seat', 'cable', 'plug', 'presenter', 'p0', 'p1', 'p2', 'p3', 'crowd'].forEach(clay);
  const basic = (color, extra) => track(new THREE.MeshBasicMaterial(Object.assign({ color, toneMapped: false }, extra)));
  const slotMat = track(new THREE.MeshBasicMaterial({ color: 0x000000 }));
  const ringMat = basic(0xffffff, { transparent: true, opacity: 0, side: THREE.DoubleSide, depthWrite: false });
  const dotMat = basic(0xffffff, { transparent: true, opacity: 0 });
  function applyColours() {
    const c = (k, hex) => mats[k].color.set(hex);
    const dk = theme === 'dark';
    c('floor', dk ? T.soft : T.line); c('stage', dk ? T['line-strong'] : T.soft); c('podium', dk ? T.faint : T['line-strong']);
    c('lapBase', dk ? T.faint : T.faint); c('lapLid', dk ? T.body : T.body); c('frame', T.scrOff); c('leg', dk ? T['line-strong'] : T.faint);
    c('seat', dk ? T['line-strong'] : T.faint); c('cable', T.ink); c('plug', dk ? T.body : T.body); c('presenter', T.body);
    c('p0', dk ? T.faint : T['line-strong']); c('p1', dk ? T['line-strong'] : T.faint); c('p2', dk ? T.body : T.body); c('p3', dk ? T.line : T.line);
    if (dk) { c('p3', T['line-strong']); }
    mats.p3.color.set(dk ? T.faint : T.band);
    slotMat.color.set(T.scrOff); ringMat.color.set(T.lime); dotMat.color.set(T.amber);
    colourCrowd(); container.style.background = T.bg;
  }

  // ---- lights ----
  const hemi = new THREE.HemisphereLight(0xffffff, 0xffffff, 1); scene.add(hemi);
  const key = new THREE.DirectionalLight(0xfff0dc, 1); key.position.set(5, 14, 6); key.castShadow = true;
  key.shadow.mapSize.set(2048, 2048); Object.assign(key.shadow.camera, { left: -11, right: 11, top: 11, bottom: -11, near: 1, far: 40 });
  key.shadow.bias = -0.0004; key.shadow.normalBias = 0.03; scene.add(key);
  const fill = new THREE.DirectionalLight(0xdfe8ff, 0.4); fill.position.set(-9, 5, 8); scene.add(fill);
  const rim = new THREE.DirectionalLight(0xdfe8ff, 0.3); rim.position.set(-5, 6, -10); scene.add(rim);
  const glow = new THREE.SpotLight(0xffffff, 0, 0, 0.75, 1, 0); glow.position.set(1.2, 3.4, -2.6); glow.target.position.set(0.8, 0.4, 3.8);
  scene.add(glow, glow.target);
  const LIGHT = {
    light: { hemi: 1.15, sky: 0xffffff, ground: 0xd8d4c8, key: 2.3, fill: 0.5, rim: 0.25, glowK: 2.2 },
    dark: { hemi: 0.45, sky: 0xb8c4e0, ground: 0x20242c, key: 1.6, fill: 0.35, rim: 1.4, glowK: 3.2 },
  };
  function applyLights() {
    const L = LIGHT[theme];
    hemi.intensity = L.hemi; hemi.color.set(L.sky); hemi.groundColor.set(L.ground);
    key.intensity = L.key; fill.intensity = L.fill; rim.intensity = L.rim;
  }

  // ---- floor that fades out to the page ----
  const fadeTex = (() => {
    const c = document.createElement('canvas'); c.width = c.height = 256; const g = c.getContext('2d');
    const gr = g.createRadialGradient(128, 128, 0, 128, 128, 128); gr.addColorStop(0, '#fff'); gr.addColorStop(0.45, '#fff'); gr.addColorStop(1, '#000');
    g.fillStyle = gr; g.fillRect(0, 0, 256, 256); return track(new THREE.CanvasTexture(c));
  })();
  mats.floor.transparent = true; mats.floor.alphaMap = fadeTex; mats.floor.depthWrite = false;
  const floor = new THREE.Mesh(new THREE.PlaneGeometry(34, 34), mats.floor); track(floor.geometry);
  floor.rotation.x = -Math.PI / 2; floor.position.set(0, 0, 1); floor.receiveShadow = true; scene.add(floor);

  const add = (geo, mat, parent = scene, shadows = true) => { track(geo); const m = new THREE.Mesh(geo, mat); m.castShadow = shadows; m.receiveShadow = shadows; parent.add(m); return m; };

  // ---- stage platform (curved front edge) ----
  const ST = 0.35; let stageMesh = null;
  {
    const sh = new THREE.Shape(); sh.moveTo(-6, 4); sh.lineTo(6, 4); sh.lineTo(6, 0.5); sh.quadraticCurveTo(0, -1.1, -6, 0.5); sh.lineTo(-6, 4);
    const g = new THREE.ExtrudeGeometry(sh, { depth: ST - 0.06, bevelEnabled: true, bevelThickness: 0.03, bevelSize: 0.05, bevelSegments: 3, curveSegments: 24 });
    g.rotateX(-Math.PI / 2); g.translate(0, 0.03, 0);
    stageMesh = add(g, mats.stage);
  }

  // ---- big screen: a freestanding display on two posts; their feet sit on the stage top, the panel clears it by GAP ----
  const SW = 5.6, SH = 3.15, GAP = 0.75, SCRX = 1.2, SCRZ = -3.0;
  const SCR = new THREE.Group(); SCR.position.set(SCRX, ST + GAP + SH / 2, SCRZ); scene.add(SCR);
  const panel = add(rbox(SW, SH, 0.14, 0.12, 0.03), mats.frame, SCR);
  const feet = [], posts = [];
  [-1.7, 1.7].forEach((x) => {
    const f = add(rbox(0.22, 0.05, 0.9, 0.02, 0.01), mats.leg); f.position.set(SCRX + x, ST + 0.025, SCRZ - 0.09); feet.push(f);
    const h = GAP + 0.7 - 0.05;
    const q = add(rbox(0.16, h, 0.1, 0.04, 0.015), mats.leg); q.position.set(SCRX + x, ST + 0.05 + h / 2, SCRZ - 0.09); posts.push(q);
  });
  const FW = 5.36, FH = 3.015;

  // ---- displays: two stacked emissive planes that cross-fade between canvas drawings ----
  class Display {
    constructor(cw, ch, pw, ph, parent, z) {
      this.cw = cw; this.ch = ch; this.key = null; this.pending = null; this.draws = {};
      this.a = this.mk(); this.b = this.mk();
      this.ma = basic(0xffffff, { map: this.a.tex }); this.mb = basic(0xffffff, { map: this.b.tex, transparent: true, opacity: 0, depthWrite: false });
      track(this.ma); track(this.mb);
      const ga = track(new THREE.PlaneGeometry(pw, ph));
      this.pa = new THREE.Mesh(ga, this.ma); this.pb = new THREE.Mesh(ga, this.mb);
      this.pa.position.z = z; this.pb.position.z = z + 0.002; this.pb.renderOrder = 2;
      parent.add(this.pa, this.pb);
    }
    mk() { const canvas = document.createElement('canvas'); canvas.width = this.cw; canvas.height = this.ch; const tex = track(new THREE.CanvasTexture(canvas)); tex.colorSpace = THREE.SRGBColorSpace; tex.anisotropy = 4; return { canvas, ctx: canvas.getContext('2d'), tex }; }
    paint(layer, k) { const d = this.draws[k]; if (d) { d(layer.ctx, this.cw, this.ch); layer.tex.needsUpdate = true; } }
    commit() { if (this.pending) { this.key = this.pending; this.pending = null; this.paint(this.a, this.key); this.mb.opacity = 0; } }
    show(k, instant) {
      if (k === this.key && !this.pending) return false;
      if (k === this.pending) return false;
      this.commit();
      if (instant) { this.key = k; this.paint(this.a, k); this.mb.opacity = 0; return false; }
      this.pending = k; this.paint(this.b, k); this.mb.opacity = 0; return true;
    }
    repaint() { this.paint(this.a, this.key); if (this.pending) this.paint(this.b, this.pending); }
    fade(f) { if (this.pending) { this.mb.opacity = f; if (f >= 1) this.commit(); } }
  }

  // ---- screen drawings (always the light Mac UI; lime comes from the page tokens) ----
  const font = (w, px) => `${w} ${px}px ${T.sans}`;
  function wallpaper(c, w, h) { const g = c.createLinearGradient(0, 0, w, h); g.addColorStop(0, S.soft2); g.addColorStop(1, S.line); c.fillStyle = g; c.fillRect(0, 0, w, h); }
  function windowBox(c, x, y, w, h, bars) {
    c.save(); c.shadowColor = 'rgba(16,24,40,.18)'; c.shadowBlur = 22; c.shadowOffsetY = 8; c.fillStyle = S.soft; rr(c, x, y, w, h, 16); c.fill(); c.restore();
    c.strokeStyle = S.strong; c.lineWidth = 2; rr(c, x, y, w, h, 16); c.stroke();
    c.fillStyle = S.line; c.beginPath(); c.roundRect(x + 1, y + 1, w - 2, 44, [15, 15, 0, 0]); c.fill();
    c.fillStyle = S.strong; [0, 1, 2].forEach((i) => { c.beginPath(); c.arc(x + 26 + i * 24, y + 23, 7, 0, 7); c.fill(); });
    c.fillStyle = S.line; for (let i = 0; i < bars; i++) { rr(c, x + 28, y + 76 + i * 38, (w - 56) * (i % 2 ? 0.62 : 0.9), 16, 8); c.fill(); }
  }
  function desk(c, w, h) {
    wallpaper(c, w, h);
    c.fillStyle = 'rgba(255,255,255,.7)'; c.fillRect(0, 0, w, h * 0.05);
    windowBox(c, w * 0.08, h * 0.15, w * 0.5, h * 0.55, 6); windowBox(c, w * 0.42, h * 0.3, w * 0.48, h * 0.5, 5);
    c.fillStyle = 'rgba(255,255,255,.75)'; rr(c, w * 0.32, h * 0.9, w * 0.36, h * 0.075, 18); c.fill();
    c.fillStyle = S.strong; for (let i = 0; i < 6; i++) { rr(c, w * 0.345 + i * w * 0.053, h * 0.912, w * 0.034, w * 0.034, 8); c.fill(); }
  }
  function check(c, w, h) {
    desk(c, w, h); const x = w / 2, y = h / 2, r = h * 0.27;
    c.save(); c.shadowColor = 'rgba(16,24,40,.25)'; c.shadowBlur = 30; c.shadowOffsetY = 10; c.fillStyle = S.soft; c.beginPath(); c.arc(x, y, r + 14, 0, 7); c.fill(); c.restore();
    c.fillStyle = T.lime; c.beginPath(); c.arc(x, y, r, 0, 7); c.fill();
    c.strokeStyle = T.onGreen; c.lineWidth = r * 0.17; c.lineCap = 'round'; c.lineJoin = 'round';
    c.beginPath(); c.moveTo(x - r * 0.42, y + r * 0.02); c.lineTo(x - r * 0.1, y + r * 0.34); c.lineTo(x + r * 0.45, y - r * 0.3); c.stroke();
  }
  const HOST = (typeof location !== 'undefined' && location.host) || 'greenroom.onslate.in';
  function gr(c, w, h, big, label = 'Go') {
    c.fillStyle = S.soft2; c.fillRect(0, 0, w, h);
    const cw = w * 0.56, ch = h * 0.7, x = (w - cw) / 2, y = (h - ch) / 2;
    c.save(); c.shadowColor = 'rgba(16,24,40,.16)'; c.shadowBlur = 24; c.shadowOffsetY = 8; c.fillStyle = S.soft; rr(c, x, y, cw, ch, 28); c.fill(); c.restore();
    c.strokeStyle = S.line; c.lineWidth = 2; rr(c, x, y, cw, ch, 28); c.stroke();
    c.fillStyle = S.ink; rr(c, x + cw * 0.08, y + ch * 0.09, ch * 0.1, ch * 0.1, ch * 0.03); c.fill();
    c.fillStyle = S.ink; rr(c, x + cw * 0.08, y + ch * 0.27, cw * 0.6, ch * 0.075, ch * 0.035); c.fill();
    c.fillStyle = S.strong; rr(c, x + cw * 0.08, y + ch * 0.4, cw * 0.82, ch * 0.04, ch * 0.02); c.fill(); rr(c, x + cw * 0.08, y + ch * 0.48, cw * 0.55, ch * 0.04, ch * 0.02); c.fill();
    const pw = cw * (big ? 0.84 : 0.7), ph = ch * (big ? 0.24 : 0.2), px = x + (cw - pw) / 2, py = y + ch * (big ? 0.64 : 0.67);
    c.fillStyle = T.lime; rr(c, px, py, pw, ph, ph / 2); c.fill();
    c.fillStyle = T.onGreen; c.font = font(800, ph * 0.46); c.textAlign = 'center'; c.textBaseline = 'middle'; c.fillText(label, px + pw / 2, py + ph / 2 + 2);
  }
  function slide(c, w, h) {
    c.fillStyle = S.soft; c.fillRect(0, 0, w, h); c.fillStyle = S.ink; c.fillRect(0, 0, w, h * 0.17);
    c.fillStyle = S.soft; rr(c, w * 0.06, h * 0.06, w * 0.4, h * 0.05, h * 0.025); c.fill();
    c.fillStyle = S.strong; [0.62, 0.8, 0.7, 0.5].forEach((f, i) => { rr(c, w * 0.06, h * (0.3 + i * 0.12), w * 0.5 * f * 1.2, h * 0.04, h * 0.02); c.fill(); });
    c.fillStyle = S.line; rr(c, w * 0.62, h * 0.3, w * 0.32, h * 0.52, 18); c.fill();
    c.fillStyle = S.strong; [0.3, 0.55, 0.42, 0.7].forEach((f, i) => { rr(c, w * (0.65 + i * 0.07), h * (0.8 - f * 0.4), w * 0.04, h * f * 0.4, 6); c.fill(); });
  }
  function dark(c, w, h) { c.fillStyle = T.scrOff; c.fillRect(0, 0, w, h); const g = c.createLinearGradient(0, 0, w, h); g.addColorStop(0, 'rgba(255,255,255,.07)'); g.addColorStop(0.4, 'rgba(255,255,255,0)'); c.fillStyle = g; c.fillRect(0, 0, w, h); }
  function chrome(c, w, h, body, label) {
    c.fillStyle = S.line; c.fillRect(0, 0, w, 56); c.fillStyle = S.soft; c.beginPath(); c.roundRect(24, 12, 240, 44, [12, 12, 0, 0]); c.fill();
    c.fillStyle = S.faint; c.beginPath(); c.arc(50, 34, 8, 0, 7); c.fill(); c.fillStyle = S.body; c.font = font(500, 18); c.textAlign = 'left'; c.textBaseline = 'middle'; c.fillText('Greenroom', 70, 35);
    c.fillStyle = S.soft; c.fillRect(0, 56, w, 58); c.fillStyle = S.soft2; rr(c, 120, 66, 760, 38, 19); c.fill();
    c.fillStyle = S.body; c.font = font(500, 20); c.fillText(HOST + '/present', 150, 86);
    c.fillStyle = S.strong; [0, 1, 2].forEach((i) => { c.beginPath(); c.arc(40 + i * 28, 85, 8, 0, 7); c.fill(); });
    c.save(); c.beginPath(); c.rect(0, 114, w, h - 114); c.clip(); c.translate(0, 114); gr(c, w, h - 114, false, label); c.fillStyle = 'rgba(16,24,40,.12)'; c.fillRect(0, 0, w, h); c.restore();
    body(c);
  }
  function allow(c, w, h) {
    chrome(c, w, h, (c2) => {
      c2.save(); c2.shadowColor = 'rgba(16,24,40,.3)'; c2.shadowBlur = 30; c2.shadowOffsetY = 10; c2.fillStyle = S.soft; rr(c2, 96, 118, 560, 270, 22); c2.fill(); c2.restore();
      c2.strokeStyle = S.strong; c2.lineWidth = 2; rr(c2, 96, 118, 560, 270, 22); c2.stroke();
      c2.fillStyle = S.body; c2.font = font(500, 22); c2.textAlign = 'left'; c2.textBaseline = 'middle'; c2.fillText(HOST + ' wants to', 132, 168);
      c2.fillStyle = S.ink; c2.font = font(700, 30); c2.fillText('Manage windows on', 132, 220); c2.fillText('all your displays', 132, 258);
      c2.strokeStyle = S.strong; c2.lineWidth = 3; rr(c2, 360, 310, 124, 52, 26); c2.stroke(); c2.fillStyle = S.ink; c2.font = font(700, 22); c2.textAlign = 'center'; c2.fillText('Block', 422, 337);
      c2.fillStyle = T.lime; rr(c2, 500, 310, 132, 52, 26); c2.fill(); c2.fillStyle = T.onGreen; c2.fillText('Allow', 566, 337);
    }, 'Allow screens');
  }
  function share(c, w, h) {
    chrome(c, w, h, (c2) => {
      c2.fillStyle = 'rgba(16,24,40,.25)'; c2.fillRect(0, 114, w, h);
      const x = 230, y = 160, dw = 820, dh = 560;
      c2.save(); c2.shadowColor = 'rgba(16,24,40,.35)'; c2.shadowBlur = 40; c2.shadowOffsetY = 14; c2.fillStyle = S.soft; rr(c2, x, y, dw, dh, 26); c2.fill(); c2.restore();
      c2.textBaseline = 'middle'; c2.textAlign = 'left'; c2.fillStyle = S.ink; c2.font = font(700, 30); c2.fillText('Choose what to share', x + 44, y + 54);
      c2.fillStyle = S.body; c2.font = font(500, 20); c2.fillText(HOST + ' wants to see your screen', x + 44, y + 94);
      ['Chrome Tab', 'Window', 'Entire Screen'].forEach((t, i) => {
        const tx = x + 44 + i * 232, sel = i === 2;
        c2.fillStyle = sel ? T.lime : S.line; rr(c2, tx, y + 132, 216, 50, 25); c2.fill();
        c2.fillStyle = sel ? T.onGreen : S.body; c2.font = font(700, 21); c2.textAlign = 'center'; c2.fillText(t, tx + 108, y + 158);
      });
      [0, 1].forEach((i) => {
        const tx = x + 44 + i * 372, ty = y + 214, tw = 340, th = 200, sel = i === 0;
        c2.fillStyle = S.soft2; rr(c2, tx, ty, tw, th, 14); c2.fill();
        c2.save(); c2.beginPath(); c2.roundRect(tx, ty, tw, th, 14); c2.clip(); c2.translate(tx, ty); c2.scale(tw / 1024, th / 576); desk(c2, 1024, 576); c2.restore();
        c2.strokeStyle = sel ? T.lime : S.strong; c2.lineWidth = sel ? 8 : 2; rr(c2, tx, ty, tw, th, 14); c2.stroke();
      });
      c2.textAlign = 'center'; c2.fillStyle = S.strong; c2.lineWidth = 3; c2.strokeStyle = S.strong; rr(c2, x + dw - 330, y + dh - 84, 130, 54, 27); c2.stroke();
      c2.fillStyle = S.ink; c2.font = font(700, 22); c2.fillText('Cancel', x + dw - 265, y + dh - 57);
      c2.fillStyle = T.lime; rr(c2, x + dw - 180, y + dh - 84, 140, 54, 27); c2.fill(); c2.fillStyle = T.onGreen; c2.fillText('Share', x + dw - 110, y + dh - 57);
    }, 'Share screen');
  }

  const big = new Display(1024, 576, FW, FH, SCR, 0.073);
  Object.assign(big.draws, { dark, desk, check, gr: (c, w, h) => gr(c, w, h, true), slide });
  big.key = 'dark'; big.paint(big.a, 'dark');

  // ---- lectern (tapered column, rounded slab on top) and the laptop ----
  const PX = -4.0, PZ = -1.6, COLH = 1.38, COLD = 0.8, BV = 0.03, TOPY = ST + COLH + 0.07;
  const POD = new THREE.Group(); POD.position.set(PX, ST, PZ); scene.add(POD);
  const colMesh = (() => {
    const sh = new THREE.Shape(); sh.moveTo(-0.29, BV); sh.lineTo(0.29, BV); sh.lineTo(0.59, COLH - BV); sh.lineTo(-0.59, COLH - BV); sh.closePath();
    const g = new THREE.ExtrudeGeometry(sh, { depth: COLD - 2 * BV, bevelEnabled: true, bevelThickness: BV, bevelSize: BV, bevelSegments: 3 });
    g.translate(0, 0, -(COLD - 2 * BV) / 2); return add(g, mats.podium, POD);
  })();
  const slabMesh = add(rbox(1.36, 0.07, 0.9, 0.03, 0.015), mats.podium, POD); slabMesh.position.y = COLH + 0.035;
  // the presenter stands BEHIND the lectern, so the laptop faces upstage (-z): its screen to the presenter, its plain back to the audience
  const LAP = new THREE.Group(); LAP.position.set(0, COLH + 0.07, 0); LAP.rotation.y = Math.PI; POD.add(LAP);
  const LW = 0.95, LD = 0.66, LT = 0.1;
  const lapBase = add(rbox(LW, LT, LD, 0.04, 0.012), mats.lapBase, LAP); lapBase.position.y = LT / 2;
  const HINGE = new THREE.Group(); HINGE.position.set(0, LT, -LD / 2 + 0.02); HINGE.rotation.x = -0.26; LAP.add(HINGE);
  add(rbox(LW, 0.64, 0.04, 0.05, 0.012), mats.lapLid, HINGE).position.y = 0.32;
  const lap = new Display(1280, 800, 0.88, 0.55, HINGE, 0.0215);
  lap.pa.position.y = lap.pb.position.y = 0.325;
  Object.assign(lap.draws, { desk, gr: (c, w, h) => gr(c, w, h, false), allow, share });
  lap.key = 'desk'; lap.paint(lap.a, 'desk');

  // the laptop's left side, hinge to front: MagSafe, USB-C, USB-C, headphone jack. The first USB-C takes the plug.
  const PORTX = -LW / 2 - 0.002, PORTY = LT / 2, PORTZ = -0.1;
  {
    const slot = (zc, w, h, r) => { const m = add(new THREE.ShapeGeometry(rrShape(w, h, r), 10), slotMat, LAP, false); m.position.set(PORTX, PORTY, zc); m.rotation.y = -Math.PI / 2; return m; };
    slot(-0.25, 0.13, 0.018, 0.009); slot(PORTZ, 0.078, 0.028, 0.014); slot(0.05, 0.078, 0.028, 0.014); slot(0.2, 0.034, 0.034, 0.017);
  }
  const ring = new THREE.Mesh(track(new THREE.RingGeometry(0.085, 0.105, 48)), ringMat); ring.position.set(PORTX - 0.01, PORTY, PORTZ); ring.rotation.y = -Math.PI / 2; ring.renderOrder = 3; LAP.add(ring);

  // slim USB-C plug (group origin = tip insertion point in laptop space; the tip runs +x into the laptop, the housing runs -x)
  const PLUG = new THREE.Group(); LAP.add(PLUG);
  add(rbox(0.05, 0.02, 0.066, 0.01, 0.005), mats.lapLid, PLUG, false).position.x = 0.025;
  add(rbox(0.1, 0.036, 0.088, 0.016, 0.008), mats.plug, PLUG).position.x = -0.05;
  { const b = add(new THREE.CapsuleGeometry(0.016, 0.06, 4, 8), mats.plug, PLUG); b.rotation.z = Math.PI / 2; b.position.x = -0.13; }

  // ---- the cable: built from explicit points ON surfaces (lectern side, stage top), then checked ----
  const CR = 0.02, FLR = ST + CR + 0.004;
  const colHW = (dy) => 0.32 + 0.3 * dy / COLH + 0.02; // half width of the lectern column at height dy above the stage, bevel included
  const cableStats = { bad: 0, clamped: 0 };
  function cableBad(p) { // true when the cable centre is inside a solid
    if (p.y - CR < -0.001) return true;
    const dy = p.y - ST, inStage = Math.abs(p.x) < 6 && p.z > -4 && p.z < 0.2;
    if (inStage && dy - CR < -0.003) return true;
    if (dy > 0 && dy < COLH && Math.abs(p.z - PZ) < COLD / 2 && Math.abs(p.x - PX) < colHW(dy) + CR - 0.004) return true;
    if (p.y > ST + COLH && p.y < TOPY + CR - 0.004 && Math.abs(p.x - PX) < 0.68 + CR - 0.004 && Math.abs(p.z - PZ) < 0.45) return true;
    for (const f of feet) if (Math.abs(p.x - f.position.x) < 0.11 && Math.abs(p.z - f.position.z) < 0.45 && p.y - CR < ST + 0.05 - 0.004) return true;
    return false;
  }
  let cableMesh = null, cableKey = -99;
  function buildCable(g) {
    if (Math.abs(cableKey - g) < 1e-4) return; cableKey = g;
    const o = offsetFor(g), tail = LAP.localToWorld(new V(PORTX + o.x - 0.2, PORTY + o.y, PORTZ + o.z)), zc = tail.z;
    const pts = [tail, new V(Math.max(tail.x, PX + 0.74) + 0.06, Math.min(tail.y, TOPY + 0.03), zc), new V(PX + 0.86, TOPY - 0.16, zc), new V(PX + 0.8, TOPY - 0.5, zc),
      new V(PX + 0.64, ST + 0.5, zc), new V(PX + 0.5, FLR, zc), new V(PX + 1.1, FLR, zc - 0.15), new V(PX + 1.9, FLR, zc - 0.45), new V(-1.45, FLR, -2.0), new V(-0.95, FLR, -2.4), new V(SCRX - 1.7, FLR, -2.62)];
    const curve = new THREE.CatmullRomCurve3(pts, false, 'centripetal'), sm = curve.getPoints(180);
    cableStats.clamped = 0;
    sm.forEach((p) => {
      const dy = p.y - ST, inStage = Math.abs(p.x) < 6 && p.z > -4 && p.z < 0.2;
      if (inStage && p.y < FLR) { p.y = FLR; cableStats.clamped++; }
      if (dy > 0 && dy < COLH && Math.abs(p.z - PZ) < COLD / 2 && Math.abs(p.x - PX) < colHW(dy) + CR) { p.x = PX + colHW(dy) + CR; cableStats.clamped++; }
    });
    cableStats.bad = sm.filter(cableBad).length;
    if (cableMesh) { scene.remove(cableMesh); cableMesh.geometry.dispose(); }
    cableMesh = new THREE.Mesh(new THREE.TubeGeometry(new THREE.CatmullRomCurve3(sm), 200, CR, 6), mats.cable);
    cableMesh.castShadow = true; scene.add(cableMesh);
  }
  const offsetFor = (g) => ({ x: -0.5 * g, y: 0.1 * Math.min(g, 1) - 0.3 * Math.max(0, g - 1), z: 0.1 * g });

  // amber status dot on the big screen's bezel
  const dot = new THREE.Mesh(track(new THREE.SphereGeometry(0.07, 16, 12)), dotMat); dot.position.set(0, -SH / 2 + 0.06, 0.085); SCR.add(dot);

  // ---- people: a rounded torso that is wider at the shoulders, a neck, a head, two arms; the audience sits on chairs ----
  const rnd = mulberry(7);
  const torsoGeo = new THREE.LatheGeometry([[0, 0], [0.14, 0], [0.17, 0.1], [0.21, 0.25], [0.255, 0.42], [0.27, 0.5], [0.24, 0.57], [0.14, 0.61], [0, 0.62]].map(([x, y]) => new THREE.Vector2(x, y)), 24);
  function figure(mat) { // standing: two legs, torso, neck, head, two arms; its feet are at y = 0 of the group
    const g = new THREE.Group();
    [-0.12, 0.12].forEach((x) => add(new THREE.CapsuleGeometry(0.09, 0.5, 4, 10), mat, g).position.set(x, 0.34, 0));
    const t = add(torsoGeo, mat, g); t.position.y = 0.66; t.scale.set(1.15, 1.1, 0.74);
    add(new THREE.CylinderGeometry(0.055, 0.06, 0.14, 12), mat, g).position.y = 1.4;
    add(new THREE.SphereGeometry(0.21, 24, 18), mat, g).position.set(0.01, 1.65, 0.01);
    [-1, 1].forEach((sx) => { const a = add(new THREE.CapsuleGeometry(0.06, 0.5, 4, 8), mat, g); a.position.set(sx * 0.39, 0.99, 0); a.rotation.z = sx * 0.06; });
    return g;
  }
  // the audience: InstancedMeshes (chair seat, back, legs; torso, neck, head, arms): 7 draw calls however many people there are
  const crowd = [];
  [[5, 2.4], [6, 4.1], [5, 5.8]].forEach(([n, z], row) => {
    for (let i = 0; i < n; i++) {
      crowd.push({ x: 0.6 + (i - (n - 1) / 2) * 1.42 + (rnd() - 0.5) * 0.28 + (row % 2) * 0.1, z: z + (rnd() - 0.5) * 0.3, k: Math.floor(rnd() * 4), s: 0.94 + rnd() * 0.14, sx: 0.92 + rnd() * 0.2,
        ry: (rnd() - 0.5) * 0.12, ph: rnd() * 6, tz: (rnd() - 0.5) * 0.16, tx: (rnd() - 0.5) * 0.1, hx: (rnd() - 0.5) * 0.05 });
    }
  });
  const NC = crowd.length;
  const inst = (geo, mat, n = NC) => { const m = new THREE.InstancedMesh(track(geo), mat, n); m.castShadow = m.receiveShadow = true; scene.add(m); return m; };
  const iSeat = inst(rbox(0.56, 0.06, 0.52, 0.05, 0.02), mats.seat), iBack = inst(rbox(0.54, 0.46, 0.05, 0.04, 0.015), mats.seat), iLegs = inst(new THREE.CylinderGeometry(0.02, 0.02, 0.43, 8), mats.seat, NC * 4);
  const iTorso = inst(torsoGeo, mats.crowd), iNeck = inst(new THREE.CylinderGeometry(0.055, 0.06, 0.14, 12), mats.crowd), iHead = inst(new THREE.SphereGeometry(0.21, 24, 18), mats.crowd), iArm = inst(new THREE.CapsuleGeometry(0.06, 0.3, 4, 8), mats.crowd, NC * 2);
  const tc = new THREE.Color(), bm = new THREE.Matrix4(), lm = new THREE.Matrix4(), mk = new THREE.Matrix4(), qq = new THREE.Quaternion(), ee = new THREE.Euler(), vp = new V(), vs = new V();
  function colourCrowd() {
    crowd.forEach((c, i) => { tc.copy(mats['p' + c.k].color); iTorso.setColorAt(i, tc); iNeck.setColorAt(i, tc); iHead.setColorAt(i, tc); iArm.setColorAt(i * 2, tc); iArm.setColorAt(i * 2 + 1, tc); });
    [iTorso, iNeck, iHead, iArm].forEach((m) => { m.instanceColor.needsUpdate = true; });
  }
  function put(mesh, idx, x, y, z, rx, ry, rz, sx, sy, sz) { lm.compose(vp.set(x, y, z), qq.setFromEuler(ee.set(rx, ry, rz)), vs.set(sx, sy, sz)); mesh.setMatrixAt(idx, mk.multiplyMatrices(bm, lm)); }
  function poseCrowd() {
    crowd.forEach((c, i) => {
      bm.compose(vp.set(c.x, 0, c.z), qq.setFromEuler(ee.set(0, c.ry, 0)), vs.set(c.s, c.s, c.s));
      put(iSeat, i, 0, 0.46, 0, 0, 0, 0, 1, 1, 1); put(iBack, i, 0, 0.72, 0.27, 0.08, 0, 0, 1, 1, 1);
      [[-0.24, -0.2], [0.24, -0.2], [-0.24, 0.2], [0.24, 0.2]].forEach(([lx, lz], k) => put(iLegs, i * 4 + k, lx, 0.215, lz, 0, 0, 0, 1, 1, 1));
      put(iTorso, i, 0, 0.5, 0, 0, 0, 0, 1.1 * c.sx, 1, 0.72); put(iNeck, i, 0, 1.15, 0, 0, 0, 0, 1, 1, 1);
      const lift = P.attn * 0.05 * (1 + Math.sin(c.ph + clock / 900) * 0.3);
      put(iHead, i, c.hx, 1.41 + lift, 0.01, c.tx - P.attn * 0.18, 0, c.tz, 1, 1, 1);
      const ax = 0.31 * c.sx + 0.03; put(iArm, i * 2, -ax, 0.86, -0.01, 0, 0, 0.07, 1, 1, 1); put(iArm, i * 2 + 1, ax, 0.86, -0.01, 0, 0, -0.07, 1, 1, 1);
    });
    [iSeat, iBack, iLegs, iTorso, iNeck, iHead, iArm].forEach((m) => { m.instanceMatrix.needsUpdate = true; });
  }
  // low tier: baked soft blobs under everything instead of real-time shadows
  const blobs = new THREE.Group(); scene.add(blobs);
  const blobMat = track(new THREE.MeshBasicMaterial({ map: fadeTex, color: 0x000000, transparent: true, opacity: 0.3, depthWrite: false }));
  blobMat.alphaMap = fadeTex; blobMat.map = null;
  const blob = (x, y, z, w, d) => { const m = new THREE.Mesh(track(new THREE.PlaneGeometry(w, d)), blobMat); m.rotation.x = -Math.PI / 2; m.position.set(x, y, z); blobs.add(m); };
  crowd.forEach((c) => blob(c.x + 0.15, 0.02, c.z + 0.1, 1.5, 1.3));
  blob(SCRX, ST + 0.02, SCRZ + 0.1, 6.6, 2.0); blob(PX + 0.1, ST + 0.02, PZ, 2.0, 1.8); blob(PX - 0.3, ST + 0.02, PZ - 1.15, 1.3, 1.1);
  blobs.visible = false;
  const pres = figure(mats.presenter); pres.position.set(PX - 0.35, ST, PZ - 1.15); pres.rotation.y = 0.3; scene.add(pres);

  // ---- sanity pass: every object's bottom rests on the surface below it ----
  const bbox = new THREE.Box3();
  function minY(o) { scene.updateMatrixWorld(true); if (o.isInstancedMesh) o.computeBoundingBox(); bbox.setFromObject(o); return bbox.min.y; }
  function sanity() {
    poseCrowd();
    const out = [], want = (label, o, y) => { const d = minY(o) - y; if (Math.abs(d) > 0.012) out.push(`${label} ${d > 0 ? 'floats ' : 'sinks '}${Math.abs(d).toFixed(3)}`); };
    want('stage', stageMesh, 0); want('lectern column', colMesh, ST); want('lectern slab', slabMesh, ST + COLH); want('laptop', lapBase, TOPY);
    feet.forEach((f, i) => want('screen foot ' + i, f, ST)); posts.forEach((q, i) => want('screen post ' + i, q, ST + 0.05)); want('presenter', pres, ST); want('chairs', iLegs, 0);
    const gap = minY(panel) - ST; if (gap < 0.5 || gap > 1.2) out.push('screen gap ' + gap.toFixed(2));
    if (cableStats.bad) out.push('cable: ' + cableStats.bad + ' points inside a solid');
    return out;
  }
  // ---- the page that flies from the laptop to the big screen ----
  const flyTex = track(new THREE.CanvasTexture((() => { const c = document.createElement('canvas'); c.width = 1024; c.height = 576; c.getContext('2d'); return c; })())); flyTex.colorSpace = THREE.SRGBColorSpace;
  const flyMat = basic(0xffffff, { map: flyTex, side: THREE.DoubleSide }); track(flyMat);
  const fly = new THREE.Mesh(track(new THREE.PlaneGeometry(1, 0.5625)), flyMat); fly.visible = false; fly.renderOrder = 4; scene.add(fly);
  const paintFly = () => { gr(flyTex.image.getContext('2d'), 1024, 576, true); flyTex.needsUpdate = true; };

  // ---- shots ----
  const WIDE = { t: new V(-0.2, 1.5, 0.2), d: new V(-7, 8.5, 13).normalize(), h: 11.6, w: 16.4 };
  function shots() {
    LAP.updateMatrixWorld(true); scene.updateMatrixWorld(true);
    const port = LAP.localToWorld(new V(PORTX, PORTY, PORTZ)), n = new V(-1, 0, 0).transformDirection(LAP.matrixWorld);
    const face = new V(), fn = new V(); lap.pa.getWorldPosition(face); lap.pa.getWorldDirection(fn);
    return {
      wide: WIDE,
      port: { t: port.clone().add(new V(0, 0.02, 0.0)), d: n.clone().add(new V(0, 0.45, 0.5)).normalize(), h: 0.62, w: 0.9 },
      screen: { t: face, d: fn.clone().add(new V(0.35, 0.12, 0)).normalize(), h: 0.95, w: 1.3, ox: -0.14 }, // over the presenter's shoulder
    };
  }
  let SHOTS = shots();

  // ---- animated parameters ----
  const P = { tx: 0, ty: 0, tz: 0, dx: 0, dy: 0, dz: 0, h: 1, w: 1, plug: 1, glow: 0, tint: 0, attn: 0, amber: 0, ringT: 1, fly: 0, bigF: 0, lapF: 0, amp: 0.06, ox: 0 };
  const tw = {};
  let clock = 0;
  function to(vals, dur = 600) {
    for (const k in vals) {
      if (dur <= 0 || reduced()) { P[k] = vals[k]; delete tw[k]; } else tw[k] = { from: P[k], to: vals[k], t0: clock, dur };
    }
  }
  function cam(name, dur = 900) {
    const s = SHOTS[name]; if (!s) return;
    // ease the log of the view size, so zooming feels even
    to({ tx: s.t.x, ty: s.t.y, tz: s.t.z, dx: s.d.x, dy: s.d.y, dz: s.d.z, h: s.h, w: s.w, ox: s.ox || 0 }, dur);
    to({ amp: name === 'wide' ? curAmp : 0 }, dur);
  }
  let curAmp = 0.06;
  function setScreen(d, k, fk, dur = 600) {
    if (d.show(k, dur <= 0 || reduced())) { P[fk] = 0; to({ [fk]: 1 }, dur); }
  }
  const ready = (fn) => fn();

  // ---- scripts: what each step does, on a clock (ms since the step began) ----
  let script = [], runStart = 0, flying = false, driftT = 0, lastAct = 0, cur = null;
  const R = (a) => a.sort((x, y) => x.at - y.at);
  const base = (o) => to(Object.assign({}, o), 700);
  const STEPS = {
    extend: () => R([
      { at: 0, fn: () => { cam('wide', 900); to({ plug: 1, glow: 0, tint: 0, attn: 0, amber: 0 }, 700); setScreen(big, 'dark', 'bigF'); setScreen(lap, 'desk', 'lapF'); } },
      { at: 700, fn: () => cam('port', 1000) },
      { at: 1900, fn: () => to({ plug: 0 }, 650) },
      { at: 2450, fn: () => { P.ringT = 0; delete tw.ringT; to({ ringT: 1 }, 900); } },
      { at: 3400, fn: () => cam('wide', 1000) },
      { at: 3900, fn: () => { to({ glow: 0.5, tint: 0.5 }, 700); setScreen(big, 'check', 'bigF', 700); } },
    ]),
    allow: () => R([{ at: 0, fn: () => { cam('screen', 900); to({ plug: 0, glow: 0.4, tint: 0, attn: 0, amber: 0 }, 700); setScreen(big, 'desk', 'bigF'); setScreen(lap, 'allow', 'lapF'); } }]),
    share: () => R([{ at: 0, fn: () => { cam('screen', 900); to({ plug: 0, glow: 0.4, tint: 0, attn: 0, amber: 0 }, 700); setScreen(big, 'desk', 'bigF'); setScreen(lap, 'share', 'lapF'); } }]),
    go: () => R([
      { at: 0, fn: () => { to({ plug: 0, amber: 0 }, 500); if (!big.pending && big.key === 'dark') setScreen(big, 'desk', 'bigF'); setScreen(lap, 'gr', 'lapF'); } },
      { at: 450, fn: () => { cam('wide', 1500); to({ glow: 0.8, tint: 0.5, attn: 1 }, 1400); startFly(1500); } },
    ]),
    lost: () => R([
      { at: 0, fn: () => { cam('port', 700); to({ glow: 0.2, attn: 0 }, 600); } },
      { at: 500, fn: () => to({ plug: 1.9 }, 380) },
      { at: 1500, fn: () => { cam('wide', 900); to({ glow: 0, tint: 0, attn: 0, amber: 1 }, 700); setScreen(big, 'dark', 'bigF'); } },
    ]),
    live: () => R([{ at: 0, fn: () => { cam('wide', 1100); to({ plug: 0, glow: 1, tint: 0.15, attn: 1, amber: 0 }, 800); setScreen(big, 'slide', 'bigF'); setScreen(lap, 'gr', 'lapF'); } }]),
  };
  function startFly(dur) {
    paintFly(); flying = true; fly.visible = true; P.fly = 0; delete tw.fly; to({ fly: 1 }, dur);
    if (reduced() || dur <= 0) finishFly();
  }
  function finishFly() { flying = false; fly.visible = false; big.show('gr', true); }
  const flyFrom = { p: new V(), q: new THREE.Quaternion() }, flyTo = { p: new V(), q: new THREE.Quaternion() }, tmpS = new V();
  function updateFly() {
    if (!flying) return;
    const k = ease(clamp01(P.fly));
    lap.pa.getWorldPosition(flyFrom.p); lap.pa.getWorldQuaternion(flyFrom.q); big.pa.getWorldPosition(flyTo.p); big.pa.getWorldQuaternion(flyTo.q);
    flyTo.p.z += 0.02;
    fly.position.lerpVectors(flyFrom.p, flyTo.p, k); fly.position.y += Math.sin(Math.PI * k) * 1.3; fly.position.z += Math.sin(Math.PI * k) * 1.2;
    fly.quaternion.slerpQuaternions(flyFrom.q, flyTo.q, k);
    fly.scale.setScalar(0.88 + (FW - 0.88) * k);
    if (P.fly >= 1) finishFly();
  }

  // ---- state machine ----
  function run(name, instant) {
    const prevReduced = opts.reducedMotion;
    if (!STEPS[name]) return;
    cur = name; lastAct = clock; if (name !== 'live') curAmp = 0.06;
    if (flying) finishFly();
    SHOTS = shots();
    script = STEPS[name](); runStart = clock;
    if (!ran && !instant) { ran = true; const pr = opts.reducedMotion; opts.reducedMotion = true; while (script.length && script[0].at <= 0) fire(script.shift()); opts.reducedMotion = pr; } // first load: start at the step's shot, fly only between steps
    ran = true;
    if (instant) opts.reducedMotion = true;
    advance(0);
    if (instant) { advance(1e6); opts.reducedMotion = prevReduced; }
    requestRender();
  }
  function fire(item) { const keep = clock; clock = runStart + item.at; item.fn(); clock = keep; }

  // ---- frame ----
  const camPos = new V(), camT = new V(), camD = new V();
  function update(dt) {
    for (const k in tw) { const a = tw[k], f = clamp01((clock - a.t0) / a.dur); P[k] = a.from + (a.to - a.from) * ease(f); if (f >= 1) { P[k] = a.to; delete tw[k]; } }
    big.fade(P.bigF); lap.fade(P.lapF);
    // camera
    camT.set(P.tx, P.ty, P.tz); camD.set(P.dx, P.dy, P.dz).normalize();
    const asp = Math.max(0.2, width / Math.max(1, height)), h = Math.max(P.h, P.w / asp), w = h * asp;
    // ox: slide the picture sideways (fraction of the width) so the guide's words sit beside the subject, not on it
    if (P.ox) camT.addScaledVector(new V().crossVectors(camD, camera.up.set(0, 1, 0)).normalize(), -P.ox * w);
    camPos.copy(camT).addScaledVector(camD, 40);
    camera.position.copy(camPos); camera.up.set(0, 1, 0); camera.lookAt(camT);
    camera.left = -w / 2; camera.right = w / 2; camera.top = h / 2; camera.bottom = -h / 2; camera.updateProjectionMatrix();
    // lights and little things
    const L = LIGHT[theme];
    glow.intensity = glowOn ? P.glow * L.glowK : 0; glow.color.set(0xffffff).lerp(new THREE.Color(T.lime), P.tint * 0.55);
    buildCable(P.plug); const o = offsetFor(P.plug); PLUG.position.set(PORTX + o.x, PORTY + o.y, PORTZ + o.z);
    ring.visible = P.ringT > 0 && P.ringT < 1; if (ring.visible) { ring.scale.setScalar(0.6 + 1.9 * P.ringT); ringMat.opacity = Math.sin(Math.PI * Math.pow(P.ringT, 0.6)) ; }
    const pul = 0.75 + 0.25 * Math.sin(clock / 260);
    dotMat.opacity = clamp01(P.amber); dot.visible = P.amber > 0.01; dot.scale.setScalar(clamp01(P.amber) * (P.amber >= 1 ? pul : 1) + 0.001);
    poseCrowd();
    updateFly();
  }
  function advance(dtMs) {
    const end = clock + dtMs;
    // fire scripted items in order, each at its own time
    while (script.length && runStart + script[0].at <= end) { const it = script.shift(); fire(it); }
    clock = end; update(dtMs);
  }
  const animating = () => Object.keys(tw).length > 0 || script.length > 0 || flying || !!big.pending || !!lap.pending;

  // ---- quality tiers, frame stats, automatic step-down ----
  let dprCap = 1.5, glowOn = true, capturing = false, slow = 0, moveFrames = 0;
  const stat = { frames: 0, sum: 0, max: 0, render: 0, rmax: 0 };
  function applyTier() {
    const hi = tier === 'high', low = tier === 'low';
    renderer.shadowMap.enabled = !low; renderer.shadowMap.type = hi ? THREE.PCFSoftShadowMap : THREE.BasicShadowMap; renderer.shadowMap.needsUpdate = true;
    key.castShadow = !low; const ms = hi ? 1024 : 512;
    if (key.shadow.mapSize.x !== ms) { key.shadow.mapSize.set(ms, ms); if (key.shadow.map) { key.shadow.map.dispose(); key.shadow.map = null; } }
    blobs.visible = low; glowOn = !low; glow.visible = !low; dprCap = hi ? 1.5 : 1; blobMat.opacity = theme === 'dark' ? 0.4 : 0.22;
    for (const k in mats) mats[k].needsUpdate = true;
    renderer.setPixelRatio(Math.min(window.devicePixelRatio || 1, dprCap)); renderer.setSize(width, height, false);
  }
  function stepDown() {
    slow = 0;
    if (tier === 'low') { if (opts.onFallback) opts.onFallback(); api.dispose(); return; }
    tier = TIERS[TIERS.indexOf(tier) + 1]; applyTier();
  }
  function snapshotAndRelease() {
    try {
      const url = renderer.domElement.toDataURL('image/png');
      snapImg = document.createElement('img'); snapImg.alt = ''; snapImg.src = url; snapImg.style.cssText = 'display:block;width:100%;height:100%;position:absolute;inset:0';
      container.appendChild(snapImg);
    } catch (e) { /* keep the canvas */ }
    if (!snapImg) return;
    renderer.domElement.remove(); renderer.dispose(); renderer.forceContextLoss(); released = true;
  }
  function wake() { if (!released) return; makeRenderer(); applyTier(); }

  function frame(ts) {
    raf = 0; if (paused || disposed || capturing || released) return;
    const dt = last ? Math.min(250, ts - last) : 16; last = ts;
    const moving = animating();
    advance(dt);
    const t0 = performance.now(); renderer.render(scene, camera); const rms = performance.now() - t0;
    if (moving) {
      moveFrames++;
      if (moveFrames > 3) { // the first frames compile shaders; do not judge them
        stat.frames++; stat.sum += dt; stat.max = Math.max(stat.max, dt); stat.render += rms; stat.rmax = Math.max(stat.rmax, rms);
        slow = dt > 40 ? slow + 1 : Math.max(0, slow - 1); if (slow >= 6) { stepDown(); return; }
      }
    }
    if (animating()) raf = requestAnimationFrame(frame);
    else {
      last = 0; moveFrames = 0;
      if (cur === 'live' && !opts.keepGL) snapshotAndRelease(); // live: the page is busy sharing the screen, give the GPU back
    }
  }
  function requestRender() { if (!raf && !paused && !disposed && !capturing) { wake(); raf = requestAnimationFrame(frame); } }
  function renderNow() { if (released || capturing) return; update(0); renderer.render(scene, camera); }

  function resize() {
    width = container.clientWidth || 1; height = container.clientHeight || 1;
    if (released) return;
    renderer.setPixelRatio(Math.min(window.devicePixelRatio || 1, dprCap)); renderer.setSize(width, height, false);
    update(0); renderer.render(scene, camera); if (animating()) requestRender();
  }
  const ro = typeof ResizeObserver !== 'undefined' ? new ResizeObserver(() => resize()) : null; ro && ro.observe(container);

  function applyTheme() { readTokens(); applyColours(); applyLights(); big.repaint(); lap.repaint(); paintFly(); }

  // initial resting scene: wide shot, plug hovering, big screen dark
  applyTheme(); issues = []; width = container.clientWidth || 1; height = container.clientHeight || 1;
  { const s = SHOTS.wide; Object.assign(P, { tx: s.t.x, ty: s.t.y, tz: s.t.z, dx: s.d.x, dy: s.d.y, dz: s.d.z, h: s.h, w: s.w }); }
  cam('wide', 0); applyTier(); resize(); buildCable(0); issues = sanity(); renderNow();

  api = {
    setState(name, o) { const n = String(name).replace(/-[AB]$/, ''); wake(); run(n, !!(o && o.instant) || capturing); },
    setShot(name, o) { wake(); SHOTS = shots(); lastAct = clock; if (flying) finishFly(); cam(name, o && o.instant ? 0 : 900); requestRender(); if (o && o.instant) renderNow(); },
    setTheme(t) { theme = t === 'dark' ? 'dark' : 'light'; wake(); applyTheme(); blobMat.opacity = theme === 'dark' ? 0.4 : 0.22; requestRender(); renderNow(); },
    seek(ms) { wake(); advance(Math.max(0, ms - (clock - runStart))); renderNow(); },
    // true while the screen capture is running: nothing is drawn at all until it is false again
    setCapturing(b) { capturing = !!b; if (capturing) { if (raf) cancelAnimationFrame(raf); raf = 0; last = 0; } else { requestRender(); } },
    tier: () => tier,
    issues: () => issues,
    stats: () => ({ tier, frames: stat.frames, avgFrameMs: stat.frames ? +(stat.sum / stat.frames).toFixed(1) : 0, maxFrameMs: +stat.max.toFixed(1), avgRenderMs: stat.frames ? +(stat.render / stat.frames).toFixed(2) : 0, maxRenderMs: +stat.rmax.toFixed(1), issues, cable: cableStats }),
    resize, pause() { paused = true; if (raf) cancelAnimationFrame(raf); raf = 0; last = 0; },
    resume() { if (!paused) return; paused = false; lastAct = clock; requestRender(); },
    dispose() {
      if (disposed) return; disposed = true; if (raf) cancelAnimationFrame(raf); ro && ro.disconnect();
      if (cableMesh) { cableMesh.geometry.dispose(); }
      disposables.forEach((o) => o.dispose && o.dispose());
      if (!released) { renderer.dispose(); renderer.forceContextLoss(); renderer.domElement.remove(); }
      if (snapImg) snapImg.remove();
    },
  };
  // pick the tier: hints first, then a short frame-time probe (skipped when a tier is forced)
  if (!opts.tier) {
    const cores = navigator.hardwareConcurrency || 8, mem = navigator.deviceMemory || 8;
    if (cores <= 2 || mem <= 2) tier = 'low'; else if (cores <= 4 || mem <= 4) tier = 'medium';
    applyTier(); renderNow();
    await new Promise((res) => {
      let n = 0, t0 = 0, prev = 0, sum = 0; const t00 = performance.now();
      (function tick(ts) {
        if (prev) { sum += ts - prev; n++; } prev = ts; renderer.render(scene, camera);
        if (n >= 20 || performance.now() - t00 > 1000) { const avg = n ? sum / n : 16; if (avg > 36 && tier !== 'low') tier = 'low'; else if (avg > 24 && tier === 'high') tier = 'medium'; res(); } else requestAnimationFrame(tick);
      })(performance.now());
    });
    applyTier(); renderNow();
  }
  return api;
}
