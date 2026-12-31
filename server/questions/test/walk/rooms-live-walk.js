'use strict';
// The control page while a room is live, in headless Chrome: thirty new pictures, ten snapshots and one switch. A picture
// changes the picture's pixels and nothing else (no node replaced outside it, no layout shift, no animation, never blank); a
// snapshot changes what it says in place; a switch moves the moment it is pressed and comes back if the Mac refuses. A stand-in
// service answers; every name is made up. Not part of the server tests:
//   node server/questions/test/walk/rooms-live-walk.js
const fs = require('node:fs'), path = require('node:path');
const { start, wait } = require('./chrome');
const SITE = path.join(__dirname, '../../../short-link/site/rooms');

// The demo's own made-up Mac gives the snapshot.
function snapshot() {
  const window = { RoomsDemo: null };
  new Function('window', fs.readFileSync(path.join(SITE, 'demo.js'), 'utf8'))(window);
  let state = null, room = null;
  const timer = global.setTimeout;
  global.setTimeout = (fn) => fn();
  window.RoomsDemo({ state: 'recording' }).connect({ role: 'operator', owner: true }, (name, d) => { if (name === 'state') state = d.state; if (name === 'room') room = d; });
  global.setTimeout = timer;
  return { state: JSON.parse(JSON.stringify(state)), room };
}

const failures = [];
const check = (ok, what) => { if (!ok) failures.push(what); };
let pictures = [], served = 0, sent = [];

// Counts what the page does from now on: nodes put in or taken out that are not the picture, layout shifts, animations, and
// any frame drawn with a picture that has nothing in it.
const WATCH = `(() => { const c = window.__c = { nodes: 0, what: [], shifts: 0, anims: 0, blank: 0, frames: 0 };
  const isPicture = (n) => n.nodeName === 'IMG' && !!n.closest === true && (n.dataset.live === 'picture' || n.parentNode === null || n.parentNode.classList.contains('frame'));
  const seen = (list) => { for (const r of list) { if (r.type !== 'childList') continue; for (const n of [...r.addedNodes, ...r.removedNodes]) {
    if (n.nodeName === 'IMG' && (r.target.classList.contains('frame'))) continue;
    c.nodes += n.nodeType === 1 ? 1 + n.querySelectorAll('*').length : 0; if (c.what.length < 6 && n.nodeType === 1) c.what.push((r.target.className || r.target.nodeName) + ' > ' + n.nodeName + '.' + n.className); } } };
  c.obs = new MutationObserver(seen); c.obs.observe(document.getElementById('app'), { childList: true, subtree: true });
  c.take = () => seen(c.obs.takeRecords());
  const rect = (r) => [r.x, r.y, r.width, r.height].map(Math.round).join(',');
  c.where = [];
  // A word that changes under its own centre (a button's "Mic off" becoming "Mic") moves nothing on the page.
  const recentred = (x) => Math.abs(x.previousRect.x + x.previousRect.width / 2 - x.currentRect.x - x.currentRect.width / 2) <= 1 && Math.abs(x.previousRect.y - x.currentRect.y) <= 1;
  new PerformanceObserver((l) => { for (const e of l.getEntries()) { if ((e.sources || []).every(recentred)) continue; c.shifts += 1; for (const x of e.sources) if (c.where.length < 8 && x.node) c.where.push((x.node.nodeName === '#text' ? '"' + x.node.textContent.slice(0, 20) + '" in ' + x.node.parentNode.className : x.node.nodeName + '.' + x.node.className) + ' ' + rect(x.previousRect) + ' > ' + rect(x.currentRect)); } }).observe({ type: 'layout-shift' });
  for (const t of ['animationstart', 'transitionrun']) document.addEventListener(t, () => c.anims++, true);
  const look = () => { c.frames++; const f = document.querySelector('.frame'); const i = f && f.querySelector('img'); if (!i || !i.complete || !i.naturalWidth) c.blank++; c.anims += document.getAnimations().filter((a) => !a.__seen && (a.__seen = true)).length; requestAnimationFrame(look); };
  requestAnimationFrame(look); return true; })()`;
const READ = `(() => { window.__c.take(); const c = window.__c; return { nodes: c.nodes, what: c.what, where: c.where, shifts: c.shifts, anims: c.anims, blank: c.blank, frames: c.frames }; })()`;
const RESET = `(() => { window.__c.take(); Object.assign(window.__c, { nodes: 0, what: [], where: [], shifts: 0, anims: 0, blank: 0, frames: 0 }); return true; })()`;

async function metric(p, name) { const r = await p.c('Performance.getMetrics'); return r.result.metrics.find((m) => m.name === name).value; }

(async () => {
  const made = snapshot();
  let rev = 1;
  const api = (method, at) => {
    if (at === '/api/account/me') return [200, { signedIn: true, name: 'Ada Lane', email: 'ada@example.com' }];
    if (at === '/api/library/sessions/1/console') return [200, { code: '123456', id: 'me', cohostToken: 't', role: 'operator', owner: true }];
    if (at === '/api/cohost/123456/preview') return [200, pictures[served++ % pictures.length]];
    if (at === '/api/cohost/123456/records') return [200, { records: [], last: '0' }];
    if (at === '/api/cohost/123456/action') { return [200, { ok: true, seq: 1 }]; }
    if (at === '/api/rooms/open') return [200, { open: [{ id: '1', here: 'demo-opening-000001' }] }];
    if (at === '/api/rooms/helpers') return [200, { ok: true, asks: [], operatorFree: true, seen: '0' }];
    return [200, {}];
  };
  // The body of each press, to answer it by its id.
  const browser = await start((method, at, q, body) => { if (at.endsWith('/action')) sent.push(body); return api(method, at); });
  const p = await browser.open('control', '/rooms/control/#r=1', { w: 1440, h: 900 });
  pictures = [];
  await p.until('!!document.body', 8);
  for (const colour of ['#c33', '#3a3', '#36c']) {
    const url = await p.ev(`(() => { const c = document.createElement('canvas'); c.width = 640; c.height = 360; const x = c.getContext('2d'); x.fillStyle = '${colour}'; x.fillRect(0, 0, 640, 360); x.fillStyle = '#fff'; x.fillRect(Math.random() * 300, 80, 200, 200); return c.toDataURL('image/jpeg', 0.8); })()`);
    pictures.push(Buffer.from(url.split(',')[1], 'base64'));
  }
  check(await p.until('!!document.querySelector("#app .tools")', 10), 'the page did not come up');
  await wait(300);
  browser.sse('room', made.room);
  browser.sse('state', { rev: ++rev, state: made.state });
  browser.sse('mac', { online: true });
  browser.sse('preview', { n: 1 });
  check(await p.until('(() => { const i = document.querySelector(".frame img"); return !!i && i.naturalWidth > 0; })()', 10), 'no first picture');
  await wait(1200);
  await p.c('Performance.enable');
  // The questions panel is open, as it is while somebody takes them, and a picture takes a while to arrive.
  await p.ev(`(() => { const t = document.querySelector('#app [data-key="tab:questions"]'); if (t && t.getAttribute('aria-pressed') !== 'true') t.click(); return true; })()`);
  await wait(800);
  await p.c('Network.emulateNetworkConditions', { offline: false, latency: 150, downloadThroughput: -1, uploadThroughput: -1 });
  await p.ev(WATCH);
  await wait(300);
  await p.ev(RESET);

  // ---------- thirty pictures
  let before = await metric(p, 'ScriptDuration'), layouts = await metric(p, 'LayoutCount');
  for (let n = 2; n < 32; n++) { browser.sse('preview', { n }); await wait(300); }
  await wait(600);
  const scriptPictures = (await metric(p, 'ScriptDuration') - before) * 1000 / 30;
  const layoutPictures = (await metric(p, 'LayoutCount') - layouts) / 30;
  const pics = await p.ev(READ);
  console.log('30 pictures:', JSON.stringify(pics), 'asked for', served, '| script ms each', scriptPictures.toFixed(2), '| layouts each', layoutPictures.toFixed(1));
  check(pics.nodes === 0, '30 pictures replaced ' + pics.nodes + ' nodes outside the picture: ' + pics.what.join('; '));
  check(pics.shifts === 0, 'pictures shifted the layout ' + pics.shifts + ' times');
  check(pics.anims === 0, 'pictures started ' + pics.anims + ' animations');
  check(pics.blank === 0, 'the picture was blank in ' + pics.blank + ' of ' + pics.frames + ' frames');
  check(served === 31, 'each picture is asked for once, not ' + served + ' for 31');

  await p.c('Network.emulateNetworkConditions', { offline: false, latency: 0, downloadThroughput: -1, uploadThroughput: -1 });

  // ---------- ten snapshots, each saying something new in place
  await p.ev(RESET);
  before = await metric(p, 'ScriptDuration');
  for (let i = 0; i < 10; i++) {
    const st = JSON.parse(JSON.stringify(made.state));
    st.macNow = made.state.macNow + i * 1000;
    st.micOn = i % 2 === 0;
    st.people = st.people.map((x) => (x.id === 'u2' ? Object.assign({}, x, { micOn: i % 2 === 1 }) : x));
    st.questions = st.questions.map((q) => (q.id === '1' ? Object.assign({}, q, { votes: 3 + i }) : q));
    browser.sse('state', { rev: ++rev, state: st }); await wait(120);
  }
  await wait(600);
  const scriptSnaps = (await metric(p, 'ScriptDuration') - before) * 1000 / 10;
  const snaps = await p.ev(READ);
  console.log('10 snapshots:', JSON.stringify(snaps), '| script ms each', scriptSnaps.toFixed(2));
  check(snaps.nodes === 0, '10 snapshots replaced ' + snaps.nodes + ' nodes outside the picture: ' + snaps.what.join('; '));
  check(snaps.shifts === 0, 'snapshots shifted the layout ' + snaps.shifts + ' times');
  check(snaps.blank === 0, 'the picture was blank in ' + snaps.blank + ' frames');
  browser.sse('state', { rev: ++rev, state: made.state });
  await wait(500);

  // ---------- one switch: Questions
  const SWITCH = `document.querySelector('#app [data-key="questions"]')`;
  check(await p.until(`!!${SWITCH}`, 5), 'no Questions switch');
  const press = `new Promise((done) => { const s = ${SWITCH}, was = s.getAttribute('aria-checked'), t = performance.now();
    const moved = () => { const now = ${SWITCH}; if (now && now.getAttribute('aria-checked') !== was) { o.disconnect(); done({ ms: performance.now() - t, same: now === s, busy: now.className.indexOf('busy') >= 0 }); } };
    const o = new MutationObserver(moved); o.observe(document.getElementById('app'), { subtree: true, childList: true, attributes: true });
    s.click(); const q = document.querySelector('.dialog:not([hidden]) .danger'); if (q) q.click(); moved(); setTimeout(() => done({ ms: -1 }), 3000); })`;
  await p.ev(RESET);
  const on = await p.ev(`${SWITCH}.getAttribute('aria-checked')`);
  const flip = await p.ev(press);
  console.log('press to the switch moving:', JSON.stringify(flip));
  check(flip && flip.ms >= 0 && flip.ms < 50, 'the switch moved ' + (flip && flip.ms >= 0 ? 'after ' + flip.ms.toFixed(0) + ' ms' : 'not at all, with nothing from the Mac'));
  if (flip && flip.ms >= 0) {
    check(flip.same, 'the switch was made again instead of moving');
    check(flip.busy, 'nothing says the press is on its way');
    // Refused: it comes back, with the Mac's line.
    await wait(200);
    const id = sent[sent.length - 1] && sent[sent.length - 1].id;
    browser.sse('ack', { seq: 1, id, ok: false, error: 'The Mac can\u2019t do that right now.' });
    check(await p.until(`${SWITCH}.getAttribute('aria-checked') === ${JSON.stringify(on)} && /can.t do that right now/.test(document.body.innerText)`, 3), 'a refused switch did not come back with its line');
    // Yes, and the answer before the picture that shows it: it never flicks back.
    const again = await p.ev(press);
    check(again && again.ms >= 0 && again.ms < 50, 'the second press did not move the switch');
    await wait(150);
    const id2 = sent[sent.length - 1].id;
    await p.ev(`(() => { window.__flicks = 0; const want = ${SWITCH}.getAttribute('aria-checked'); new MutationObserver(() => { const s = ${SWITCH}; if (s && s.getAttribute('aria-checked') !== want) window.__flicks++; }).observe(document.getElementById('app'), { subtree: true, childList: true, attributes: true }); return true; })()`);
    browser.sse('ack', { seq: 2, id: id2, ok: true });
    await wait(300);
    browser.sse('state', { rev: ++rev, state: Object.assign({}, made.state, { questionsOff: on === 'true' }) });
    await wait(500);
    check(await p.ev('window.__flicks') === 0, 'the switch flicked back between the answer and the picture');
    check(await p.ev(`${SWITCH}.className.indexOf('busy') < 0`), 'the switch stayed waiting');
  }
  check(browser.errors.length === 0, 'page errors: ' + browser.errors.join(' | '));
  await browser.stop();
  console.log(failures.length ? failures.length + ' failed:\n  ' + failures.join('\n  ') : 'rooms-live-walk: all passed');
  process.exit(failures.length ? 1 : 0);
})();
