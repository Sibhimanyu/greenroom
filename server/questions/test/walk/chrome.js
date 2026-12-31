'use strict';
// For walk.js: a stand-in service on 127.0.0.1 and a headless Chrome with a profile of its own, driven over its debugger.
// Nothing outside this Mac can be reached from that Chrome. No library.
const http = require('node:http'), fs = require('node:fs'), path = require('node:path'), os = require('node:os'), { spawn, execFileSync } = require('node:child_process');

const SITE = process.env.WALK_SITE ? path.resolve(process.env.WALK_SITE) : path.join(__dirname, '../../../short-link/site');
const CHROME = process.env.CHROME || '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome';
const TYPES = { html: 'text/html; charset=utf-8', js: 'text/javascript', css: 'text/css', svg: 'image/svg+xml', webp: 'image/webp', png: 'image/png', mp4: 'video/mp4', woff2: 'font/woff2' };
const wait = (ms) => new Promise((r) => setTimeout(r, ms));

// Runs before every page script: the two real server addresses point back here, and WebRTC and the screen picker are pretend.
const INIT = `(() => {
  window.__open = window.open.bind(window);
  const here = location.origin, fix = (u) => String(u).replace(/^https:\\/\\/greenroom(-[0-9]+\\.development)?\\.catalystappsail\\.in/, here);
  const f = window.fetch; window.fetch = (u, o) => f(typeof u === 'string' ? fix(u) : u, o);
  const E = window.EventSource; window.EventSource = function (u, o) { return new E(fix(u), o); };
  window.__sent = []; window.__chan = {};
  class Chan { constructor(l) { this.label = l; this.readyState = 'connecting'; this.bufferedAmount = 0; window.__chan[l] = this; } send(d) { if (typeof d === 'string') window.__sent.push(this.label + ' ' + d); } close() { this.readyState = 'closed'; } }
  window.RTCPeerConnection = class {
    constructor() { this.signalingState = 'stable'; this.iceConnectionState = 'new'; this.connectionState = 'new'; window.__pc = this; }
    createDataChannel(l) { const c = new Chan(l); setTimeout(() => { c.readyState = 'open'; this.iceConnectionState = 'connected'; this.connectionState = 'connected'; c.onopen && c.onopen(); }, 100); return c; }
    addTransceiver(t) { const s = { sender: { track: typeof t === 'string' ? null : t, replaceTrack: async (x) => { s.sender.track = x; }, getParameters: () => ({ encodings: [{}] }), setParameters: async () => {} }, setCodecPreferences() {} }; return s; }
    async createOffer() { return { type: 'offer', sdp: 'v=0' }; } async setLocalDescription(d) { this.localDescription = d; this.signalingState = 'have-local-offer'; }
    async setRemoteDescription() { this.signalingState = 'stable'; } async addIceCandidate() {} getSenders() { return []; } async getStats() { return new Map(); } close() {} };
  window.__push = (label, msg) => { const c = window.__chan[label]; c && c.onmessage && c.onmessage({ data: JSON.stringify(msg) }); };
  window.__ice = (state) => { window.__pc.iceConnectionState = state; window.__pc.oniceconnectionstatechange(); };
  window.open = () => null;
  navigator.mediaDevices.getDisplayMedia = async () => {
    const c = document.createElement('canvas'); c.width = 1512; c.height = 982; const x = c.getContext('2d');
    const d = () => { x.fillStyle = '#fff'; x.fillRect(0, 0, 1512, 982); x.fillStyle = '#123'; x.font = '60px sans-serif'; x.fillText('A made-up slide', 80, 140); }; d(); setInterval(d, 300);
    const s = c.captureStream(5), t = s.getVideoTracks()[0], g = t.getSettings.bind(t);
    t.getSettings = () => ({ ...g(), displaySurface: 'monitor', width: 1512, height: 982 }); window.__track = t; return s;
  };
})();`;

// A walk that ends half way (an error, Ctrl-C, a stop) takes its own Chrome and profile with it: that pid, that folder.
const live = new Set();
function drop(walk) {
  if (!live.delete(walk)) return;
  if (walk.chrome.exitCode === null && walk.chrome.signalCode === null) { walk.chrome.kill('SIGKILL'); Atomics.wait(new Int32Array(new SharedArrayBuffer(4)), 0, 0, 500); }
  try { fs.rmSync(walk.profile, { recursive: true, force: true, maxRetries: 5, retryDelay: 200 }); } catch (e) { console.error('left behind: ' + walk.profile + ' (' + e.code + ')'); }
}
const dropAll = () => [...live].forEach(drop);
process.on('exit', dropAll);
for (const [signal, n] of [['SIGHUP', 1], ['SIGINT', 2], ['SIGTERM', 15]]) process.on(signal, () => {
  if (process.listenerCount(signal) > 1) return;   // the walk ends itself (rooms-rehearsal): its `stop` drops them
  dropAll(); process.exit(128 + n);
});

// What a walk could not clear up (kill -9, a crash): its profile says whose it is (`owner.json`), and the next walk to
// start removes those whose owner is gone, after stopping the Chrome that still uses that very folder.
const alive = (pid) => { try { process.kill(pid, 0); return true; } catch (e) { return e.code === 'EPERM'; } };
const commandOf = (pid) => { try { return execFileSync('ps', ['-p', String(pid), '-o', 'command='], { encoding: 'utf8' }); } catch (_) { return ''; } };
function sweep(folder) {
  for (const name of fs.readdirSync(folder)) {
    if (!name.startsWith('walk-chrome-')) continue;
    const dir = path.join(folder, name);
    try {
      let owner = null;
      try { owner = JSON.parse(fs.readFileSync(path.join(dir, 'owner.json'), 'utf8')); } catch (_) {}
      if (owner) {
        if (alive(owner.walk)) continue;
        if (owner.chrome && commandOf(owner.chrome).includes(dir)) process.kill(owner.chrome, 'SIGKILL');
      } else {
        // From before there was a note: only one an hour old that no process names.
        if (Date.now() - fs.statSync(dir).mtimeMs < 3600000 || execFileSync('ps', ['-axo', 'command='], { encoding: 'utf8', maxBuffer: 16 << 20 }).includes(dir)) continue;
      }
      fs.rmSync(dir, { recursive: true, force: true, maxRetries: 5, retryDelay: 200 });
    } catch (_) { /* another walk got there first */ }
  }
}

// `flags`: more for Chrome. `seen` collects every address any page asked for.
// `files`: {address: a file on disk} for what is not in the site folder (made-up videos).
async function start(api, { flags = [], prefs = null, files = {} } = {}) {
  const streams = new Set(), waiting = new Map(), errors = [], seen = [];
  const server = http.createServer((req, res) => {
    const u = new URL(req.url, 'http://x');
    if (u.pathname.startsWith('/api/')) {
      let body = ''; req.on('data', (c) => (body += c)); req.on('end', () => {
        if (/\/stream$/.test(u.pathname)) {
          res.writeHead(200, { 'content-type': 'text/event-stream' }); streams.add(res);
          const t = setInterval(() => res.write('event: ping\ndata: {}\n\n'), 3000); res.on('close', () => { clearInterval(t); streams.delete(res); }); return res.write(':\n\n');
        }
        const out = api(req.method, u.pathname, u.searchParams, body ? JSON.parse(body) : {}) || [404, { error: 'not found' }];
        if (Buffer.isBuffer(out[1])) { res.writeHead(out[0], { 'content-type': 'image/jpeg', 'cache-control': 'no-store' }); return res.end(out[1]); }   // a made-up picture
        res.writeHead(out[0], { 'content-type': 'application/json' }); res.end(JSON.stringify(out[1]));
      });
      return;
    }
    let p = path.normalize(u.pathname); if (p.endsWith('/')) p += 'index.html';
    const f = files[u.pathname] || path.join(SITE, p); if (!files[u.pathname] && !f.startsWith(SITE)) return res.writeHead(403).end();
    fs.readFile(f, (e, d) => { if (e) return res.writeHead(404).end('no');
      // A video is asked for in parts, and only then can a page seek in it.
      const part = f.endsWith('.mp4') && /^bytes=(\d+)-(\d*)$/.exec(req.headers.range || '');
      if (part) {
        const from = Number(part[1]), to = part[2] ? Math.min(Number(part[2]), d.length - 1) : d.length - 1;
        res.writeHead(206, { 'content-type': TYPES.mp4, 'content-range': `bytes ${from}-${to}/${d.length}`, 'accept-ranges': 'bytes', 'cache-control': 'no-store' }); return res.end(d.subarray(from, to + 1));
      }
      res.writeHead(200, { 'content-type': TYPES[f.split('.').pop()] || 'application/octet-stream', 'cache-control': 'no-store' }); res.end(d); });
  });
  await new Promise((r) => server.listen(0, '127.0.0.1', r));
  const root = path.join(__dirname, '../../../../.build/tmp');
  const folder = fs.existsSync(root) ? root : os.tmpdir();
  sweep(folder);
  const profile = fs.mkdtempSync(path.join(folder, 'walk-chrome-'));
  const note = (chrome) => fs.writeFileSync(path.join(profile, 'owner.json'), JSON.stringify({ walk: process.pid, chrome }));
  note(0);
  if (prefs) { fs.mkdirSync(path.join(profile, 'Default')); fs.writeFileSync(path.join(profile, 'Default', 'Preferences'), JSON.stringify(prefs)); }
  const chrome = spawn(CHROME, ['--headless=new', '--remote-debugging-port=0', '--user-data-dir=' + profile, '--no-first-run', '--no-default-browser-check', '--use-mock-keychain', '--password-store=basic', '--disable-background-networking', '--host-resolver-rules=MAP * ~NOTFOUND, EXCLUDE 127.0.0.1', '--use-fake-device-for-media-stream', '--use-fake-ui-for-media-stream', '--mute-audio', '--hide-scrollbars', ...flags, 'about:blank'], { stdio: 'ignore' });
  const walk = { chrome, profile };
  live.add(walk);
  note(chrome.pid);
  const gone = new Promise((r) => chrome.on('exit', r));
  for (let i = 0; i < 150 && !fs.existsSync(path.join(profile, 'DevToolsActivePort')); i++) await wait(100);
  await wait(200);
  const [port, at] = fs.readFileSync(path.join(profile, 'DevToolsActivePort'), 'utf8').split('\n');
  const sock = new WebSocket('ws://127.0.0.1:' + port + at);
  await new Promise((r) => { sock.onopen = r; });
  let seq = 0;
  const send = (method, params, sessionId) => new Promise((r) => { const id = ++seq; waiting.set(id, r); sock.send(JSON.stringify({ id, method, params: params || {}, sessionId })); });
  const names = new Map();
  sock.onmessage = (m) => {
    const o = JSON.parse(m.data);
    if (waiting.has(o.id)) { waiting.get(o.id)(o); waiting.delete(o.id); }
    if (o.method === 'Network.requestWillBeSent') seen.push(o.params.request.url);
    if (o.method === 'Runtime.exceptionThrown') { const d = o.params.exceptionDetails; errors.push((names.get(o.sessionId) || '?') + ': ' + ((d.exception && d.exception.description) || d.text).split('\n').slice(0, 2).join(' ')); }
  };

  // `rewrite: false`: the real server addresses are not pointed back here, so a page that names one shows in `seen`.
  async function open(name, url, { w = 1280, h = 800, mobile = false, init = '', rewrite = true, scheme = '', popups = false, metrics = true, after = '' } = {}) {
    const ctx = (await send('Target.createBrowserContext')).result.browserContextId;
    const t = (await send('Target.createTarget', { url: 'about:blank', browserContextId: ctx })).result.targetId;
    const s = (await send('Target.attachToTarget', { targetId: t, flatten: true })).result.sessionId;
    names.set(s, name);
    const c = (m, p) => send(m, p, s);
    await c('Page.enable'); await c('Runtime.enable'); await c('Network.enable');
    // Every page is the one in front: with pages side by side Chrome marks some hidden, and a hidden page rightly keeps no timers.
    // A scene about being hidden or behind says so in its own page.
    await c('Emulation.setFocusEmulationEnabled', { enabled: true });
    // Outside addresses (the pages' Report button script) fail at once, here. Left to the resolver rule below they have taken 9 to
    // 12 s under load, and a page's `load` waits for that script.
    await c('Network.setBlockedURLs', { urls: ['https://*'] });
    if (metrics) await c('Emulation.setDeviceMetricsOverride', { width: w, height: h, deviceScaleFactor: 1, mobile });
    if (mobile) await c('Emulation.setTouchEmulationEnabled', { enabled: true });
    if (scheme) await c('Emulation.setEmulatedMedia', { features: [{ name: 'prefers-color-scheme', value: scheme }] });
    await c('Page.addScriptToEvaluateOnNewDocument', { source: init + (rewrite ? INIT : '') + (popups ? 'window.open = window.__open || window.open;' : '') + after });
    await c('Page.navigate', { url: /^http:\/\/127\.0\.0\.1:/.test(url) ? url : 'http://127.0.0.1:' + server.address().port + url });   // a walk may serve the real service itself
    const ev = async (code) => { const r = await c('Runtime.evaluate', { expression: code, returnByValue: true, awaitPromise: true, userGesture: true }); if (r.result && r.result.exceptionDetails) return undefined; return r.result && r.result.result && r.result.result.value; };
    const until = async (code, sec = 8) => { for (let i = 0; i < sec * 20; i++) { if (await ev(code)) return true; await wait(50); } return false; };
    const shot = async (file) => { await wait(500); fs.writeFileSync(file, Buffer.from((await c('Page.captureScreenshot', {})).result.data, 'base64')); };
    const press = async (key, code) => { await c('Input.dispatchKeyEvent', { type: 'rawKeyDown', key, code: key, windowsVirtualKeyCode: code }); await c('Input.dispatchKeyEvent', { type: 'keyUp', key, code: key, windowsVirtualKeyCode: code }); await wait(100); };
    const type = async (text) => { for (const ch of text) { await c('Input.dispatchKeyEvent', { type: 'keyDown', key: ch, text: ch }); await c('Input.dispatchKeyEvent', { type: 'keyUp', key: ch }); await wait(15); } };
    return { name, ev, until, shot, press, type, c, ctx, close: () => send('Target.disposeBrowserContext', { browserContextId: ctx }) };
  }
  const sse = (event, data) => streams.forEach((r) => r.write('event: ' + event + '\ndata: ' + JSON.stringify(data) + '\n\n'));
  async function stop() {
    try { await send('Browser.close'); } catch (_) {}
    chrome.kill(); await Promise.race([gone, wait(3000)]); await wait(300);
    drop(walk);
    server.closeAllConnections(); server.close();
  }
  return { open, sse, stop, errors, seen, send };
}
module.exports = { start, wait };
