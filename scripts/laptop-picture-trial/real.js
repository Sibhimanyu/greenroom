'use strict';
// node real.js <the built Mac program> <out folder>   (real.sh does this). The REAL presenter page in headless Chrome, two
// pretend displays and its audience window, its words carried to the app's own sender on this Mac and back. Only the page's
// first link to the Mac is pretend; the picture's line is the real one. Delay, processor, and pictures of each state.
const fs = require('node:fs'), path = require('node:path'), assert = require('node:assert'), { spawn, execFileSync } = require('node:child_process');
const [, , TOOL, OUT] = process.argv;
const ROOT = path.join(__dirname, '../..');
const WALK = path.join(ROOT, 'server/questions/test/walk');
const work = path.join(ROOT, '.build/tmp/d29-laptop-real');
const { start, wait } = require(path.join(WALK, 'chrome.js'));
const { api } = require(path.join(WALK, 'hostchat-out-walk.js'));
fs.mkdirSync(OUT, { recursive: true });

const mac = spawn(TOOL, [OUT], { stdio: ['pipe', 'pipe', fs.openSync(path.join(work, 'mac.log'), 'w')] });
const inbox = [], sends = [];
let buffer = '', toPage = null, quitting = false;
mac.stdout.on('data', (d) => {
  buffer += d; let i;
  while ((i = buffer.indexOf('\n')) >= 0) {
    const line = buffer.slice(0, i); buffer = buffer.slice(i + 1);
    let m; try { m = JSON.parse(line); } catch (_) { continue; }
    if ('say' in m) { if (toPage) toPage(m.say); } else if ('sent' in m) sends.push(m.sent); else inbox.push(m);
  }
});
mac.on('exit', (code, signal) => { if (!quitting) { console.error('the Mac program stopped: ' + (signal || code)); process.exit(1); } });
const tell = (o) => mac.stdin.write(JSON.stringify(o) + '\n');
async function heard(key, sec = 60) { for (let i = 0; i < sec * 50; i++) { const n = inbox.findIndex((m) => key in m); if (n >= 0) return inbox.splice(n, 1)[0]; await wait(20); } throw new Error('nothing said about ' + key); }
const sorted = (a) => [...a].sort((x, y) => x - y);
const spread = (a) => { const s = sorted(a); return { n: s.length, median: +s[s.length >> 1].toFixed(1), p95: +s[Math.floor(s.length * 0.95)].toFixed(1), worst: +s[s.length - 1].toFixed(1) }; };
const encoderService = () => { let s = 0; for (const line of execFileSync('ps', ['-axo', 'time=,comm='], { encoding: 'utf8' }).split('\n')) if (/VTEncoderXPCService/.test(line)) { const parts = line.trim().split(/\s+/)[0].split(':').map(Number); s += parts.reduce((t, v) => t * 60 + v, 0); } return s; };

// The line for the picture is the browser's own; the page's first link is the walks' pretend one. A made-up slide for a screen,
// and a note of each new picture the page draws.
const BEFORE = 'window.__Real = window.RTCPeerConnection;';
const AFTER = `(() => {
  const Fake = window.RTCPeerConnection;
  window.RTCPeerConnection = function (c) { const R = /laptop-picture\\.js/.test(new Error().stack) ? window.__Real : Fake; const made = new R(c); if (R === window.__Real) window.__lap = made; return made; };
  const slide = new Image(); slide.src = '/__slide.png';
  navigator.mediaDevices.getDisplayMedia = async () => {
    const c = document.createElement('canvas'); c.width = 1512; c.height = 982; const x = c.getContext('2d'); let n = 0;
    const draw = () => { x.fillStyle = '#fff'; x.fillRect(0, 0, 1512, 982); if (window.__slide) x.drawImage(window.__slide, 0, 0, 1512, 982); x.fillStyle = '#c00'; x.fillRect(1400 + (n++ % 40), 40, 12, 12); };
    draw(); setInterval(draw, 33);
    const s = c.captureStream(30), t = s.getVideoTracks()[0], g = t.getSettings.bind(t);
    t.getSettings = () => ({ ...g(), displaySurface: 'monitor', width: 1512, height: 982 }); return s;
  };
  const T = window.__shown = { on: false, rows: [], last: -1, at: 0 };
  const draw = CanvasRenderingContext2D.prototype.drawImage;
  let strip = null;
  CanvasRenderingContext2D.prototype.drawImage = function (src, ...rest) {
    const out = draw.call(this, src, ...rest);
    if (this.canvas.className === 'lap-pic') window.__canvas = this.canvas;
    if (this.canvas.className === 'lap-pic' && window.VideoFrame && src instanceof window.VideoFrame) {
      T.at = performance.timeOrigin + performance.now();
      if (T.on) {
        if (!strip) strip = new OffscreenCanvas(96, 1).getContext('2d', { willReadFrequently: true });
        strip.imageSmoothingEnabled = false; strip.drawImage(src, 0, src.displayHeight - 5, src.displayWidth, 2, 0, 0, 96, 1);
        const px = strip.getImageData(0, 0, 96, 1).data, bits = [];
        for (let i = 0; i < 96; i++) bits.push(px[i * 4 + 1] > 127 ? 1 : 0);
        const m = window.GreenroomLaptopPicture.mark(bits);
        if (m && m.frame !== T.last) { T.last = m.frame; T.rows.push([m.frame, T.at, m.picture]); }
      }
    }
    return out;
  };
})();`;

(async () => {
  const layouts = (await heard('ready', 120)).ready;
  const index = (name) => { const i = layouts.findIndex((l) => l.name.startsWith(name)); assert.ok(i >= 0, name); return i; };
  const EXAMPLE = 0, ALONE = index('their screen alone');
  const slidePng = fs.readFileSync(path.join(OUT, 'slide.png')).toString('base64');
  const b = await start(api, { flags: ['--screen-info={1512x982}{1920x1080}', '--disable-features=WebRtcHideLocalIpsWithMdns', '--autoplay-policy=no-user-gesture-required'] });
  const p = await b.open('present', '/present/#483920', { popups: true, metrics: false, init: BEFORE, after: AFTER + `window.__slide = new Image(); window.__slide.src = 'data:image/png;base64,${slidePng}';` });
  const origin = await p.ev('location.origin');
  await b.send('Browser.grantPermissions', { origin, permissions: ['windowManagement'], browserContextId: p.ctx });
  await p.c('Page.reload'); await wait(1200);
  const state = () => p.ev(`JSON.stringify([document.getElementById('bigTitle').textContent, document.getElementById('bigBtn').textContent, (__sent.filter((x) => x.includes('"big"')).pop() || '')])`);
  const until = async (code, sec, what) => assert.ok(await p.until(code, sec), what + ' ' + await state() + ' ' + b.errors.join(' | '));
  const press = async (id) => {
    const [x, y] = JSON.parse(await p.ev(`(() => { const e = document.getElementById('${id}'); e.scrollIntoView({ block: 'center' }); const r = e.getBoundingClientRect(); return JSON.stringify([r.left + r.width / 2, r.top + r.height / 2]); })()`));
    for (const type of ['mousePressed', 'mouseReleased']) await p.c('Input.dispatchMouseEvent', { type, x, y, button: 'left', clickCount: 1 });
  };
  toPage = (words) => { p.ev(`__push('control', ${words}); 1`); };
  let seen = 0, pumping = true;
  const run = async () => {
    while (pumping) {
      const got = await p.ev(`JSON.stringify([__sent.length, __sent.slice(${seen})])`);
      if (got) {
        const [n, fresh] = JSON.parse(got);
        seen = n;
        for (const line of fresh) if (line.startsWith('control {') && /"type":"(big|picture)"/.test(line)) tell({ cmd: 'page', text: line.slice(8) });
      }
      await wait(20);
    }
  };
  let pump = run();
  let seq = 1;
  const caps = () => p.ev(`__push('control', ${JSON.stringify({ type: 'caps', mode: 'share', projector: true, seq: seq++, room: { shown: true, recording: false }, videoData: true, still: true, chat: true, big: { want: true, ask: 1 } })}); 1`);
  const onAudience = async () => {
    await until("!document.getElementById('room').hidden && !document.getElementById('roomShare').hidden || !document.getElementById('ready').hidden", 12, 'the page');
    if (await p.ev("!document.getElementById('room').hidden")) {
      await p.ev("(() => { const i = document.getElementById('roomName'); i.value = 'Maya'; i.dispatchEvent(new Event('input')); })()");
      await press('roomShare');
    }
    await until("!!(window.__chan.control && window.__chan.control.readyState === 'open')", 8, 'connected');
    await caps();
    for (let i = 0; i < 6 && !/"state":"live"/.test(await state()); i++) {
      if (await p.ev("!document.getElementById('bigBtn').hidden && !!document.getElementById('bigBtn').offsetParent")) await press('bigBtn');
      else if (await p.ev("!document.getElementById('stepBtn').hidden")) await press('stepBtn');
      await wait(1800);
    }
    await until(`/"state":"live"/.test(__sent.filter((x) => x.includes('"big"')).pop() || '')`, 8, 'on the audience screen');
  };
  const drawing = async (what, sec = 8) => until('performance.timeOrigin + performance.now() - __shown.at < 500', sec, what);
  const audience = async () => (await b.send('Target.getTargets')).result.targetInfos.find((t) => t.type === 'page' && /audience\.html/.test(t.url));
  const windowShot = async (name) => {
    await wait(1200);
    const t = await audience(); assert.ok(t, 'no audience window');
    const s = (await b.send('Target.attachToTarget', { targetId: t.targetId, flatten: true })).result.sessionId;
    const r = await b.send('Page.captureScreenshot', {}, s);
    fs.writeFileSync(path.join(OUT, name + '.png'), Buffer.from(r.result.data, 'base64'));
  };

  await onAudience();
  const results = { machine: execFileSync('sysctl', ['-n', 'machdep.cpu.brand_string'], { encoding: 'utf8' }).trim(), load: execFileSync('sysctl', ['-n', 'vm.loadavg'], { encoding: 'utf8' }).trim() };
  results.said = JSON.parse((await state()))[2].slice(8);
  let base = 0;   // how many were sent before this sender was made

  // ---- own: nothing sent
  tell({ cmd: 'layout', i: ALONE });
  await wait(3000);
  results.sentWhileTheirScreenAlone = sends.length;
  await windowShot('own-laptop');
  const chromeCPU = async () => (await b.send('SystemInfo.getProcessInfo')).result.processInfo.reduce((t, x) => t + x.cpuTime, 0);
  const macCPU = async () => { tell({ cmd: 'cpu' }); return (await heard('cpu')).cpu; };
  results.processor = {};
  async function processor(name, seconds) {
    await wait(3000);
    const [m0, c0, e0] = [await macCPU(), await chromeCPU(), encoderService()], t0 = Date.now(), n0 = sends.length;
    await wait(seconds * 1000);
    const [m1, c1, e1] = [await macCPU(), await chromeCPU(), encoderService()], s = (Date.now() - t0) / 1000;
    const pct = (d) => +(d / s * 100).toFixed(1);
    results.processor[name] = { mac: pct(m1 - m0), encoderService: pct(e1 - e0), chrome: pct(c1 - c0), picturesASecond: +((sends.length - n0) / s).toFixed(1) };
    console.log('processor, % of one core:', name, JSON.stringify(results.processor[name]));
  }
  await processor('their screen alone (nothing sent)', 20);

  // ---- around, then delay and processor
  tell({ cmd: 'layout', i: EXAMPLE });
  await drawing('the picture comes');
  await windowShot('around-laptop');
  results.delay = {};
  for (const [fps, moving] of [[30, true], [15, false]]) {
    tell({ cmd: 'moving', on: moving });
    await processor(`around, ${fps} a second`, 30);
    await p.ev('__shown.rows = []; __shown.on = true; 1'); await wait(20000);
    const rows = JSON.parse(await p.ev('__shown.on = false; JSON.stringify(__shown.rows)'));
    // a sender counts its pictures from 1, one a send, and this is still the first
    const delays = rows.map((r) => r[1] - sends[base + r[0] - 1]).filter((x) => x === x);
    results.delay[fps] = { sentToDrawnMs: spread(delays), betweenFramesMs: spread(rows.slice(1).map((r, i) => r[1] - rows[i][1])), framesSeen: rows.length };
    console.log('delay at', fps, JSON.stringify(results.delay[fps]));
  }
  tell({ cmd: 'moving', on: true });

  // ---- cards and reactions over it
  tell({ cmd: 'cards', on: true }); await wait(1500);
  await windowShot('around-cards-laptop');
  tell({ cmd: 'floats', n: 1 }); await wait(400);
  await windowShot('around-reactions-laptop');
  tell({ cmd: 'cards', on: false });

  // ---- hidden, around and whole; hidden never comes back by itself
  await press('hideBtn'); await wait(1500);
  await windowShot('around-hidden-laptop');
  tell({ cmd: 'layout', i: EXAMPLE, yours: false }); await wait(2000);
  await windowShot('whole-hidden-laptop');
  await press(await p.ev("(document.getElementById('bigCard').hidden ? 'stepBtn' : 'bigBtn')"));
  await wait(1500);
  await windowShot('whole-laptop');
  tell({ cmd: 'dump', name: 'whole-sent' });

  // ---- taken off and put back; a dropped link
  tell({ cmd: 'layout', i: EXAMPLE }); await drawing('around again');
  const link = async (words) => { await until(`document.getElementById('bigSwap').textContent === '${words}' || document.getElementById('bigBtn').textContent === '${words}'`, 8, words); await press(await p.ev(`document.getElementById('bigSwap').textContent === '${words}' ? 'bigSwap' : 'bigBtn'`)); };
  await link('Take it off the audience screen');
  await wait(2000);
  const off = sends.length; await wait(1500);
  results.sentWhileTakenOff = sends.length - off;
  await windowShot('taken-off-laptop');
  let t0 = Date.now();
  await link('Put it back on the audience screen');
  await until(`__shown.at > ${await p.ev('performance.timeOrigin + performance.now()')}`, 10, 'put back');
  results.backAfterPutBackMs = Date.now() - t0;
  tell({ cmd: 'drop' }); await p.ev("__pc.connectionState = 'failed'; __pc.onconnectionstatechange(); 1");
  t0 = Date.now();
  await until("window.__chan.control && __chan.control.readyState === 'open' && __pc.connectionState === 'connected'", 12, 'the link came back');
  await caps();
  const after = await p.ev('performance.timeOrigin + performance.now()');
  await until(`__shown.at > ${after}`, 12, 'the picture after a drop');
  results.backAfterDropMs = Date.now() - t0;
  // a reload: the same presses as today, and the picture with them
  tell({ cmd: 'drop' }); pumping = false; await pump;
  // the page asks before it is left while sharing: say yes
  p.c('Page.reload'); await wait(600); await p.c('Page.handleJavaScriptDialog', { accept: true }); await wait(1500);
  seen = 0; pumping = true; pump = run();
  t0 = Date.now();
  await onAudience();
  await drawing('the picture after a reload', 12);
  results.backAfterReloadMs = Date.now() - t0;
  // the Mac goes quiet: the last picture up to 5 s, then their screen as today
  tell({ cmd: 'drop' }); toPage = null;
  await wait(3000);
  // the canvas is in the audience window\u2019s document once it is full there
  results.pictureKeptAt3s = await p.ev("window.__canvas ? !window.__canvas.hidden : null");
  await wait(3500);
  results.pictureGoneAt6s = await p.ev("window.__canvas ? window.__canvas.hidden : null");
  await windowShot('mac-gone-laptop');
  results.pageErrors = b.errors;
  fs.writeFileSync(path.join(OUT, 'numbers.json'), JSON.stringify(results, null, 2));
  console.log(JSON.stringify(results));
  pumping = false; await pump; quitting = true; tell({ cmd: 'quit' }); await b.stop(); process.exit(0);
})().catch((e) => { console.error(e); mac.kill(); process.exit(1); });
