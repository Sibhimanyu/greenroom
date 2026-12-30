// The presenter page's half, as a trial (part 2 takes `read`, `paint` and `onMac` into site/present). One canvas: the
// Mac's picture, and this laptop's own screen drawn into the place that very frame names. The frame is held as a
// VideoFrame, so the mark read and the pixels drawn are always one and the same picture.
'use strict';
const $ = (id) => document.getElementById(id);
const out = $('out').getContext('2d', { alpha: false });
const macVideo = $('mac'), localVideo = $('local');
const CELLS = 96, LINES = 8, WIDTHS = [3, 2, 1, 1, 1, 12, 12, 12, 12, 8, 8, 16];
const strip = new OffscreenCanvas(CELLS, 1).getContext('2d', { willReadFrequently: true });
let pc, ice = [], held = null, mark = null, rows = [], recording = false, verifying = null, lag = false, previous = null;

function crc(bits) { let c = 0; for (const b of bits) { const top = ((c >> 7) & 1) ^ b; c = (c << 1) & 255; if (top) c ^= 7; } return c; }
function read(frame) {
  const w = frame.displayWidth, h = frame.displayHeight;
  // The strip's height in the video: 8 lines of the 1088 (or 728) sent.
  const lines = Math.max(2, Math.round(LINES * w / 1920 * (w >= 1920 ? 1 : 1.5)));
  strip.imageSmoothingEnabled = false;
  strip.drawImage(frame, 0, h - Math.min(lines, LINES) + 2, w, 2, 0, 0, CELLS, 1);
  const px = strip.getImageData(0, 0, CELLS, 1).data, bits = [];
  for (let i = 0; i < CELLS; i++) bits.push(px[i * 4 + 1] > 127 ? 1 : 0);
  const body = bits.slice(0, -8);
  if (bits.slice(-8).reduce((a, b) => (a << 1) | b, 0) !== crc(body)) return null;
  let at = 0;
  const v = WIDTHS.map((n) => body.slice(at, (at += n)).reduce((a, b) => (a << 1) | b, 0));
  if (v[0] !== 0b101 || v[1] !== 1) return null;
  return { whole: v[2] === 1, holdsYours: v[3] === 1, fit: v[4] === 1, x: v[5], y: v[6], w: v[7], h: v[8], radius: v[9], picture: v[10], frame: v[11], lines: Math.min(lines, LINES) };
}

// The place in canvas pixels, and the screen fitted (or filled) in it, as the Mac fits it.
function placed(m) {
  const W = 1920, H = 1080, box = { x: m.x / 4096 * W, y: m.y / 4096 * H, w: m.w / 4096 * W, h: m.h / 4096 * H };
  const vw = localVideo.videoWidth || 16, vh = localVideo.videoHeight || 9;
  const k = m.fit ? Math.min(box.w / vw, box.h / vh) : Math.max(box.w / vw, box.h / vh);
  const at = { x: box.x + (box.w - vw * k) / 2, y: box.y + (box.h - vh * k) / 2, w: vw * k, h: vh * k };
  return { box, at, clip: m.fit ? at : box, radius: m.radius / 4096 * W };
}
function paint() {
  if (!held) return;
  out.drawImage(held, 0, 0, held.displayWidth, held.displayHeight - mark.lines, 0, 0, 1920, 1080);
  const m = lag && previous ? previous : mark;
  if (m.whole) return;
  const p = placed(m);
  out.save();
  out.beginPath();
  out.roundRect(p.clip.x, p.clip.y, p.clip.w, p.clip.h, p.radius);
  out.clip();
  out.drawImage(localVideo, p.at.x, p.at.y, p.at.w, p.at.h);
  out.restore();
}
function onMac(now, meta) {
  macVideo.requestVideoFrameCallback(onMac);
  if (document.body.classList.contains('today')) return;
  const frame = new VideoFrame(macVideo), m = read(frame);
  if (!m) { frame.close(); if (recording) rows.push({ bad: 1 }); return; }
  if (held) held.close();
  if (!mark || m.picture !== mark.picture) previous = mark;
  held = frame; mark = m;
  paint();
  const painted = performance.timeOrigin + performance.now();
  if (recording) {
    const row = { frame: m.frame, picture: m.picture, painted, shown: performance.timeOrigin + meta.expectedDisplayTime, received: meta.receiveTime ? performance.timeOrigin + meta.receiveTime : null, count: meta.presentedFrames, width: meta.width };
    if (verifying) Object.assign(row, check(frame, m));
    rows.push(row);
  }
}
function onLocal() { localVideo.requestVideoFrameCallback(onLocal); if (!document.body.classList.contains('today')) paint(); }
macVideo.requestVideoFrameCallback(onMac);
localVideo.requestVideoFrameCallback(onLocal);

// ---- the checks
const small = new OffscreenCanvas(96, 54).getContext('2d', { willReadFrequently: true });
function thumb(source, sw, sh) { small.drawImage(source, 0, 0, sw, sh, 0, 0, 96, 54); return small.getImageData(0, 0, 96, 54).data; }
function apart(a, b) { let s = 0; for (let i = 0; i < a.length; i += 4) s += Math.abs(a[i] - b[i]) + Math.abs(a[i + 1] - b[i + 1]) + Math.abs(a[i + 2] - b[i + 2]); return s / (96 * 54 * 3); }
const magenta = (x, y) => { const d = out.getImageData(Math.round(x), Math.round(y), 1, 1).data; return d[0] > 200 && d[1] < 70 && d[2] > 200; };
// The Mac paints a flat colour of the layout's own where its screen goes (drift only), so the pixels themselves say
// which place they are. Then: does the mark name that place, and does the composite have this laptop's screen there?
const COLOURS = [[255, 0, 0], [0, 255, 0], [0, 0, 255], [255, 255, 0], [0, 255, 255], [128, 0, 128], [255, 128, 0], [0, 128, 128]];
const seen = new OffscreenCanvas(1920, 1088).getContext('2d', { willReadFrequently: true });
const like = (d, c) => Math.abs(d[0] - c[0]) < 70 && Math.abs(d[1] - c[1]) < 70 && Math.abs(d[2] - c[2]) < 70;
const points = (r, by) => [[r.x + r.w / 2, r.y - by], [r.x + r.w / 2, r.y + r.h + by], [r.x - by, r.y + r.h / 2], [r.x + r.w + by, r.y + r.h / 2]];
const onPage = ([x, y]) => x >= 0 && y >= 0 && x < 1920 && y < 1080;
function check(frame, m) {
  seen.drawImage(frame, 0, 0);
  const video = (x, y) => seen.getImageData(Math.round(x), Math.round(y), 1, 1).data;
  // the pixels' own layout: the one whose place is all of its colour, edge to edge, and not beyond
  let is = -1;
  verifying.forEach((layout, i) => {
    const box = placed({ fit: true, x: layout.place[0] * 4096, y: layout.place[1] * 4096, w: layout.place[2] * 4096, h: layout.place[3] * 4096, radius: 0 }).box;
    const inner = [...points(box, -4), [box.x + box.w / 2, box.y + box.h / 2]], outer = points(box, 6).filter(onPage);
    if (inner.every(([x, y]) => like(video(x, y), COLOURS[i])) && !outer.some(([x, y]) => like(video(x, y), COLOURS[i]))) is = i;
  });
  if (is < 0) return { is, markWrong: true, drift: 9999, holes: 1, spills: 0 };
  const want = verifying[is].place;
  const markWrong = [m.x, m.y, m.w, m.h].some((v, i) => Math.abs(v - Math.round(want[i] * 4096)) > 1);
  const truth = placed({ ...m, x: want[0] * 4096, y: want[1] * 4096, w: want[2] * 4096, h: want[3] * 4096 });
  const used = placed(lag && previous ? previous : m);
  const drift = Math.max(...['x', 'y', 'w', 'h'].map((k) => Math.abs(truth.clip[k] - used.clip[k])));
  const r = truth.clip, inset = truth.radius + 4;
  const inside = [[r.x + inset, r.y + inset], [r.x + r.w - inset, r.y + inset], [r.x + inset, r.y + r.h - inset], [r.x + r.w - inset, r.y + r.h - inset], ...points(r, -3), [r.x + r.w / 2, r.y + r.h / 2]];
  return { is, markWrong, drift, holes: inside.filter(([x, y]) => !magenta(x, y)).length, spills: points(r, 6).filter(onPage).filter(([x, y]) => magenta(x, y)).length };
}

// ---- asked for by drive.js
const load = async (src) => { const i = new Image(); i.src = src; await i.decode(); return i; };
window.trial = {
  async local(kind) {
    const c = document.createElement('canvas'); c.width = 1512; c.height = 982;
    const x = c.getContext('2d'), slide = await load('slide.png');
    let n = 0;
    clearInterval(window.drawer);
    const draw = () => { n++; if (kind === 'magenta') { x.fillStyle = '#ff00ff'; x.fillRect(0, 0, 1512, 982); } else { x.drawImage(slide, 0, 0); x.fillStyle = '#c00'; x.fillRect(1400 + (n % 40), 40, 12, 12); } };
    draw(); window.drawer = setInterval(draw, 33);
    localVideo.srcObject = c.captureStream(30);
    await localVideo.play();
    return true;
  },
  today(on) { document.body.classList.toggle('today', on); return true; },
  async offer() {
    pc = new RTCPeerConnection({ iceServers: [] });
    const line = pc.addTransceiver('video', { direction: 'recvonly' });
    const all = RTCRtpReceiver.getCapabilities('video').codecs;
    // Hardware H.264 on the Mac: the one profile its encoder names (constrained baseline), and nothing to fall back to.
    line.setCodecPreferences(all.filter((c) => (c.mimeType === 'video/H264' && /packetization-mode=1;profile-level-id=42e01f/.test(c.sdpFmtpLine || '')) || c.mimeType === 'video/rtx'));
    pc.onicecandidate = (e) => { if (e.candidate) ice.push(e.candidate.toJSON()); };
    pc.ontrack = (e) => { if ('playoutDelayHint' in e.receiver) e.receiver.playoutDelayHint = 0; macVideo.srcObject = new MediaStream([e.track]); macVideo.play(); };
    await pc.setLocalDescription(await pc.createOffer());
    return pc.localDescription.sdp;
  },
  answer: (sdp) => pc.setRemoteDescription({ type: 'answer', sdp }).then(() => true),
  addIce: (c) => pc.addIceCandidate(c).then(() => true),
  drainIce: () => ice.splice(0),
  record(on) { recording = on; if (on) rows = []; return rows; },
  verify(layouts, lagging) { lag = !!lagging; previous = null; verifying = layouts; return true; },
  // How near the decoded picture is to what the Mac drew: in the chat, and over the whole page.
  async sharp(index, rect) {
    const original = await load('layout-' + index + '.png');
    const pixels = (source, sw, sh, r) => { const c = new OffscreenCanvas(r[2], r[3]).getContext('2d', { willReadFrequently: true }); const k = sw / 1920, ky = sh / 1080; c.imageSmoothingQuality = 'high'; c.drawImage(source, r[0] * k, r[1] * ky, r[2] * k, r[3] * ky, 0, 0, r[2], r[3]); return c; };
    const compare = (r) => {
      const a = pixels(original, 1920, 1080, r), b = pixels(held, held.displayWidth, held.displayHeight - mark.lines, r);
      const x = a.getImageData(0, 0, r[2], r[3]).data, y = b.getImageData(0, 0, r[2], r[3]).data;
      const luma = (d, i) => 0.2126 * d[i] + 0.7152 * d[i + 1] + 0.0722 * d[i + 2];
      let se = 0, ae = 0, ea = 0, eb = 0;
      for (let row = 0; row < r[3]; row++) for (let col = 0; col < r[2]; col++) {
        const i = (row * r[2] + col) * 4, d = luma(x, i) - luma(y, i);
        se += d * d; ae += Math.abs(d);
        if (col) { ea += Math.abs(luma(x, i) - luma(x, i - 4)); eb += Math.abs(luma(y, i) - luma(y, i - 4)); }
      }
      const n = r[2] * r[3];
      return { psnr: 10 * Math.log10(255 * 255 / (se / n || 1e-9)), mean: ae / n, edges: eb / (ea || 1), canvas: [a.canvas, b.canvas] };
    };
    const chat = compare(rect.map(Math.round)), page = compare([0, 0, 1920, 1080]);
    const url = async (c) => new Promise(async (ok) => { const r = new FileReader(); r.onload = () => ok(r.result); r.readAsDataURL(await c.convertToBlob({ type: 'image/png' })); });
    return { chat: { psnr: chat.psnr, mean: chat.mean, edges: chat.edges }, page: { psnr: page.psnr, mean: page.mean }, width: held.displayWidth, height: held.displayHeight, sent: await url(chat.canvas[0]), got: await url(chat.canvas[1]) };
  },
  picture: () => mark && mark.picture,
  decoder: async () => { for (const s of (await pc.getStats()).values()) if (s.type === 'inbound-rtp' && s.kind === 'video') return { decoder: s.decoderImplementation, efficient: s.powerEfficientDecoder, dropped: s.framesDropped, decoded: s.framesDecoded, decodeMs: s.totalDecodeTime / s.framesDecoded * 1000, jitterMs: s.jitterBufferDelay / s.jitterBufferEmittedCount * 1000, freezes: s.freezeCount }; return null; },
};
