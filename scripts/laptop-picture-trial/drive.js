'use strict';
// node drive.js <the built Mac program> <out folder>   (run.sh does this). Delay, sharpness, processor, and drift.
const fs = require('node:fs'), path = require('node:path'), { spawn, execFileSync } = require('node:child_process');
const [, , TOOL, OUT] = process.argv;
const ROOT = path.join(__dirname, '../..');
const work = path.join(ROOT, '.build/tmp/d29-laptop-trial'), site = path.join(work, 'site');
fs.rmSync(site, { recursive: true, force: true }); fs.mkdirSync(site, { recursive: true }); fs.mkdirSync(OUT, { recursive: true });
for (const f of ['index.html', 'page.js']) fs.copyFileSync(path.join(__dirname, f), path.join(site, f));
process.env.WALK_SITE = site;
const { start, wait } = require(path.join(ROOT, 'server/questions/test/walk/chrome.js'));

const mac = spawn(TOOL, [site], { stdio: ['pipe', 'pipe', fs.openSync(path.join(work, 'mac.log'), 'w')] });
const inbox = [];
let buffer = '';
mac.stdout.on('data', (d) => { buffer += d; let i; while ((i = buffer.indexOf('\n')) >= 0) { const line = buffer.slice(0, i); buffer = buffer.slice(i + 1); try { inbox.push(JSON.parse(line)); } catch (_) {} } });
let quitting = false;
mac.on('exit', (code, signal) => { if (!quitting) { console.error('the Mac program stopped: ' + (signal || code)); process.exit(1); } });
const tell = (o) => mac.stdin.write(JSON.stringify(o) + '\n');
async function heard(key, sec = 60) { for (let i = 0; i < sec * 50; i++) { const n = inbox.findIndex((m) => key in m); if (n >= 0) return inbox.splice(n, 1)[0]; await wait(20); } throw new Error('nothing said about ' + key); }
const ask = async (o, key) => { tell(o); return (await heard(key))[key]; };
const sorted = (a) => [...a].sort((x, y) => x - y);
const spread = (a) => { const s = sorted(a); return { n: s.length, median: +s[s.length >> 1].toFixed(1), p95: +s[Math.floor(s.length * 0.95)].toFixed(1), worst: +s[s.length - 1].toFixed(1) }; };
const encoderService = () => { let s = 0; for (const line of execFileSync('ps', ['-axo', 'time=,comm='], { encoding: 'utf8' }).split('\n')) if (/VTEncoderXPCService/.test(line)) { const parts = line.trim().split(/\s+/)[0].split(':').map(Number); s += parts.reduce((t, v) => t * 60 + v, 0); } return s; };
const dataFile = (name, url) => fs.writeFileSync(path.join(OUT, name), Buffer.from(url.split(',')[1], 'base64'));

(async () => {
  const layouts = (await heard('ready', 120)).ready;
  console.log('layouts:', layouts.map((l) => l.name + (l.place ? '' : ' (NOT around)')).join('; '));
  const b = await start(() => null, { flags: ['--disable-features=WebRtcHideLocalIpsWithMdns', '--autoplay-policy=no-user-gesture-required'] });
  const p = await b.open('trial', '/index.html', { w: 1920, h: 1080, rewrite: false });
  const ev = async (code) => { const v = await p.ev(code); if (v === undefined) throw new Error('the page failed at ' + code.slice(0, 80) + ' ' + b.errors.join(' | ')); return v; };
  await p.until('!!window.trial');
  await ev(`trial.local('slide')`);
  tell({ cmd: 'offer', sdp: await ev('trial.offer()') });
  const answer = (await heard('answer')).answer;
  fs.writeFileSync(path.join(work, 'answer.sdp'), answer);
  await ev(`trial.answer(${JSON.stringify(answer)})`);
  let connected = false;
  for (let i = 0; i < 200 && !connected; i++) {
    for (let n; (n = inbox.findIndex((m) => 'ice' in m)) >= 0;) { const m = inbox.splice(n, 1)[0]; await ev(`trial.addIce(${JSON.stringify({ candidate: m.ice, sdpMid: m.mid, sdpMLineIndex: m.line })})`); }
    for (const c of await ev('trial.drainIce()')) tell({ cmd: 'ice', sdp: c.candidate, mid: c.sdpMid, line: c.sdpMLineIndex });
    connected = inbox.some((m) => m.state === 2 || m.state === 3);
    await wait(50);
  }
  if (!connected) throw new Error('not connected');
  const results = { machine: execFileSync('sysctl', ['-n', 'machdep.cpu.brand_string'], { encoding: 'utf8' }).trim(), load: execFileSync('sysctl', ['-n', 'vm.loadavg'], { encoding: 'utf8' }).trim() };
  const run = async (o) => { tell({ cmd: 'start', ...o }); await wait(100); };
  const stop = async () => ask({ cmd: 'stop' }, 'stopped');

  // ---- processor, each over `seconds`
  const chromeCPU = async () => { const r = await b.send('SystemInfo.getProcessInfo'); return r.result.processInfo.reduce((t, x) => t + x.cpuTime, 0); };
  async function processor(name, seconds) {
    await wait(3000);
    const [m0, c0, e0] = [await ask({ cmd: 'cpu' }, 'cpu'), await chromeCPU(), encoderService()], t0 = Date.now();
    await wait(seconds * 1000);
    const [m1, c1, e1] = [await ask({ cmd: 'cpu' }, 'cpu'), await chromeCPU(), encoderService()], s = (Date.now() - t0) / 1000;
    const pct = (d) => +(d / s * 100).toFixed(1);
    results.processor[name] = { mac: pct(m1 - m0), encoderService: pct(e1 - e0), chrome: pct(c1 - c0) };
    console.log('processor, % of one core:', name, JSON.stringify(results.processor[name]));
  }
  results.processor = {};
  await ev('trial.today(true)');
  await processor('today (their screen only, nothing sent)', 20);
  await ev('trial.today(false)');
  for (const fps of [30, 15]) {
    await run({ fps, cycle: [0] });
    await processor(`around, ${fps} a second`, 30);
    await stop();
    await run({ fps, cycle: [0], sends: false });
    await processor(`Mac draws only, ${fps} a second`, 15);
    await stop();
  }

  // ---- delay, steady
  results.delay = {};
  for (const fps of [30, 15]) {
    await run({ fps, cycle: [0] });
    await wait(3000); await ev('trial.record(true)'); await wait(20000);
    const rows = (await ev('trial.record(false)')).filter((r) => !r.bad);
    const { log, compose } = await stop();
    const at = new Map(log.map((l) => [l[0], l[1]]));
    const gaps = rows.slice(1).map((r, i) => r.painted - rows[i].painted);
    results.delay[fps] = { drawnToShownMs: spread(rows.map((r) => r.shown - at.get(r.frame))), drawnToPaintedMs: spread(rows.map((r) => r.painted - at.get(r.frame))), macDrawMs: spread(compose), betweenFramesMs: spread(gaps), framesSent: log.length, marksRead: rows.length };
    console.log('delay at', fps, JSON.stringify(results.delay[fps]));
  }

  // ---- sharpness
  results.sharpness = {};
  for (const [name, index, height] of [['1080, the example', 0, 1080], ['1080, screen and chat', 1, 1080], ['720, the example', 0, 720]]) {
    await run({ fps: 15, cycle: [index], height });
    await wait(6000);
    const s = await ev(`trial.sharp(${index}, ${JSON.stringify(layouts[index].chat)})`);
    const tag = `chat-${height}-${index}`;
    dataFile(tag + '-mac.png', s.sent); dataFile(tag + '-laptop.png', s.got);
    delete s.sent; delete s.got;
    results.sharpness[name] = s;
    console.log('sharpness', name, JSON.stringify(s));
    await stop();
  }
  // the first pictures after a change, before the encoder has sharpened them
  await run({ fps: 30, cycle: [1] }); await wait(2000); await stop();
  const before = await ev('trial.picture()');
  await run({ fps: 30, cycle: [0] });
  await p.until(`trial.picture() !== ${before}`, 5);
  const first = await ev(`trial.sharp(0, ${JSON.stringify(layouts[0].chat)})`);
  dataFile('chat-first-frame-laptop.png', first.got); delete first.sent; delete first.got;
  results.sharpness['first frame after a change'] = first;
  console.log('sharpness, first frame after a change', JSON.stringify(first));
  await stop();

  // ---- drift over 50 changes, and the same with the place deliberately one change late (the check must notice)
  await ev(`trial.local('magenta')`);
  const cycle = [0];
  let seed = 7;
  while (cycle.length < 51) { seed = (seed * 48271) % 2147483647; const next = seed % layouts.length; if (next !== cycle[cycle.length - 1]) cycle.push(next); }
  results.drift = {};
  for (const [name, fps, lagging, list] of [['30 a second', 30, false, cycle], ['15 a second', 15, false, cycle], ['control: place one change late', 30, true, cycle.slice(0, 11)]]) {
    await ev(`trial.verify(${JSON.stringify(layouts)}, ${lagging})`);
    await ev('trial.record(true)');
    await run({ fps, cycle: list, every: 600, paint: true });
    await wait(list.length * 600 + 500);
    const { log } = await stop();
    await wait(300);
    const rows = await ev('trial.record(false)');
    const good = rows.filter((r) => !r.bad);
    let changes = 0;
    for (let i = 1; i < good.length; i++) if (good[i].picture !== good[i - 1].picture) changes++;
    const sentAs = new Map(log.map((l) => [l[0], l[2]]));
    const at = new Map(log.map((l) => [l[0], l[1]]));
    const swaps = good.filter((r, i) => i && r.picture !== good[i - 1].picture).map((r) => r.shown - at.get(r.frame));
    results.drift[name] = { changesAsked: list.length - 1, changesSeen: changes, framesChecked: good.length, marksUnread: rows.length - good.length,
      pixelsNotTheLayoutSent: good.filter((r) => r.is !== sentAs.get(r.frame)).length, markNotThatLayout: good.filter((r) => r.markWrong).length,
      framesWithHole: good.filter((r) => r.holes).length, framesWithSpill: good.filter((r) => r.spills).length,
      worstDriftPx: +Math.max(...good.map((r) => r.drift)).toFixed(1), framesNotRecognised: good.filter((r) => r.is < 0).length, swapAfterMs: spread(swaps) };
    console.log('drift', name, JSON.stringify(results.drift[name]));
  }
  await ev('trial.verify(null)');

  // ---- pictures of the example, Mac against laptop
  await ev(`trial.local('slide')`);
  await run({ fps: 30, cycle: [0] });
  await wait(4000);
  await p.shot(path.join(OUT, 'example-laptop.png'));
  results.stats = await ask({ cmd: 'stats' }, 'stats');
  results.decoder = await ev('trial.decoder()');
  await stop();
  fs.copyFileSync(path.join(site, 'mac-0.png'), path.join(OUT, 'example-mac.png'));
  fs.copyFileSync(path.join(site, 'layout-0.png'), path.join(OUT, 'example-sent-with-hole.png'));
  const pair = (a, bName, w, out, h) => {
    fs.copyFileSync(a, path.join(site, 'left.png')); fs.copyFileSync(bName, path.join(site, 'right.png'));
    fs.writeFileSync(path.join(site, out + '.html'), `<!doctype html><meta charset=utf-8><style>body{margin:0;background:#888;font:600 28px system-ui;width:${w * 2 + 24}px}figure{margin:0;float:left;width:${w}px;margin-right:12px}img{width:${w}px;display:block}figcaption{padding:10px;background:#111;color:#fff}</style><figure><figcaption>This Mac\u2019s audience screen</figcaption><img src=left.png></figure><figure><figcaption>The presenter\u2019s laptop (headless Chrome)</figcaption><img src=right.png></figure>`);
    return b.open(out, '/' + out + '.html', { w: w * 2 + 24, h, rewrite: false }).then((q) => q.shot(path.join(OUT, out + '.png')));
  };
  await pair(path.join(OUT, 'example-mac.png'), path.join(OUT, 'example-laptop.png'), 960, 'example-side-by-side', 590);
  const chat = layouts[0].chat;
  await pair(path.join(OUT, 'chat-1080-0-mac.png'), path.join(OUT, 'chat-1080-0-laptop.png'), Math.round(chat[2]), 'chat-side-by-side', Math.round(chat[3]) + 60);
  results.pageErrors = b.errors;
  fs.writeFileSync(path.join(OUT, 'numbers.json'), JSON.stringify(results, null, 2));
  console.log('stats', JSON.stringify(results.stats), 'decoder', JSON.stringify(results.decoder), 'errors', JSON.stringify(b.errors));
  quitting = true;
  tell({ cmd: 'quit' });
  await b.stop();
  process.exit(0);
})().catch((e) => { console.error(e); mac.kill(); process.exit(1); });
