// Scripted checks of the recorder, beside run.js's random clicks.
//   node checks.js answers      did anything answer a click: false and missed answers
//   node checks.js view         view rect, screen rect and dwell time
//   node checks.js input        clicks by mouse, keyboard, touch and label; hover; fields; nothing typed is sent
//   node checks.js page         routes, frames, long tasks, no effect on the page, CPU and very large pages
//   node checks.js reading      what the analysis reads: boxes, fixed elements, click places, editors, suggestion lists
//   (--held with answers: the held-out sites)
'use strict';
const { launch, wait } = require('./chrome');
const { serve } = require('./sites');
const TRUTH = require('./truth');

const held = process.argv.includes('--held');
const set = held ? require('./heldout') : require('./sites');
const verbose = process.argv.includes('--verbose');
let failures = 0;
const check = (name, ok, detail) => { if (!ok) failures++; console.log((ok ? 'ok   ' : 'FAIL ') + name + (detail === undefined ? '' : '  ' + (typeof detail === 'string' ? detail : JSON.stringify(detail)))); };
const of = (chrome, page, k, from = 0) => chrome.messages.slice(from).filter(m => m.msg.k === k && (!page || m.session === page.session)).map(m => m.msg);
const truth = async page => { for (const f of await page.frames()) await page.evaluate(TRUTH, f.iso, f.session); };
/** Scrolls an element of the top frame into view and gives a point on it. */
async function point(page, selector, u = 0.5, v = 0.5) {
  return page.run(`(() => { const e = document.querySelector(${JSON.stringify(selector)}); e.scrollIntoView({ block: 'center' }); const r = e.getBoundingClientRect(); return [r.left + r.width * ${u}, r.top + r.height * ${v}]; })()`);
}
const clickOn = async (page, selector, extra) => { const [x, y] = await point(page, selector); await wait(40); await page.click(x, y, extra); };

// ---------------------------------------------------------------- answers
async function answers() {
  const server = await serve(set.sites, set.frames);
  const chrome = await launch({ seconds: 500 });
  const names = Object.keys(set.sites);
  const rows = [];
  let next = 0;
  await Promise.all(Array.from({ length: 3 }, async () => {
    while (next < names.length) {
      const name = names[next++];
      const url = `${server.origins.main}/site/${name}?v=base&seed=3`;
      const page = await chrome.open(url);
      await truth(page);
      const all = await page.iso('__t.list()');
      const kinds = new Map();
      for (const t of all) { const k = t.replace(/\d+|-.*/g, ''); const l = kinds.get(k) || kinds.set(k, []).get(k); if (l.length < 2) l.push(t); }
      const row = { name, right: 0, falseAnswer: 0, missedAnswer: 0, noAnswer: 0, skipped: 0, why: [] };
      for (const t of [...kinds.values()].flat()) {
        await page.go(url, 900);
        await truth(page);
        await page.iso(`__t.reveal(${JSON.stringify(t)}); __t.aim(${JSON.stringify(t)}, 'center', 0)`);
        // Past the scrolling, loading and drawing that the aim itself sets off.
        await wait(600);
        const s = await page.iso(`__t.state(${JSON.stringify(t)})`);
        if (!s) { row.skipped++; continue; }
        const x = s.rect[0] + s.rect[2] / 2, y = s.rect[1] + s.rect[3] / 2;
        if (await page.iso(`__t.hit(${x},${y})`) !== t) { row.skipped++; continue; }
        const effect = await page.iso(`__t.el(${JSON.stringify(t)}).dataset.effect`);
        const from = chrome.messages.length;
        await page.click(x, y);
        await wait(1750);
        const click = of(chrome, page, 'click', from)[0];
        const got = click && of(chrome, page, 'answer', from).find(a => a.of === click.t);
        const want = { change: 'changed', none: 'nothing', focus: 'focused' }[effect];
        if (!got) { row.noAnswer++; row.why.push(`${t}: no answer (${effect})`); }
        else if (got.what === want) row.right++;
        else if (want === 'nothing') { row.falseAnswer++; row.why.push(`${t}: said ${got.what}, nothing happened`); }
        else { row.missedAnswer++; row.why.push(`${t}: said ${got.what}, expected ${want}`); }
      }
      rows.push(row);
      await page.close();
    }
  }));
  console.log(`\nanswers, ${held ? 'HELD-OUT' : 'development'} sites: clicks answered right / false (said something answered, nothing did) / missed or other / no answer`);
  const total = { right: 0, falseAnswer: 0, missedAnswer: 0, noAnswer: 0, skipped: 0 };
  for (const r of rows.sort((a, b) => names.indexOf(a.name) - names.indexOf(b.name))) {
    console.log(r.name.padEnd(10), r.right, '/', r.falseAnswer, '/', r.missedAnswer, '/', r.noAnswer, r.why.length ? '   ' + r.why.slice(0, verbose ? 30 : 6).join('; ') : '');
    for (const k of Object.keys(total)) total[k] += r[k];
  }
  console.log('TOTAL     ', total.right, '/', total.falseAnswer, '/', total.missedAnswer, '/', total.noAnswer, ` (${total.skipped} covered, skipped)`);
  if (chrome.errors.length && verbose) console.log(chrome.errors.slice(0, 5));
  await chrome.close();
  server.stop();
}

// ---------------------------------------------------------------- view, screen, dwell
const raw = {
  long: () => `<!doctype html><meta name=viewport content="width=device-width"><style>body{margin:0;width:1800px}#box{height:300px;width:500px;overflow:auto;border:4px solid}#box div{height:2000px;width:900px}h2{margin:0}</style>
<h2>Top</h2><button id=b style="margin:20px;padding:20px">Press</button><div id=box><div>inside</div></div>${'<p style="height:200px">row</p>'.repeat(40)}`,
};

async function view() {
  const server = await serve({}, {}, raw);
  const chrome = await launch();
  const url = `${server.origins.main}/raw/long`;
  const page = await chrome.open(url, { width: 1000, height: 700 });
  const views = () => of(chrome, page, 'view').filter(v => !v.box);
  const real = () => page.run('[visualViewport.pageLeft, visualViewport.pageTop, visualViewport.width, visualViewport.height]');
  const errors = [];
  const compare = async label => {
    await wait(520);
    const truthRect = await real(), last = views().at(-1);
    const e = last ? Math.max(...truthRect.map((v, i) => Math.abs(v - last.rect[i]))) : Infinity;
    errors.push([label, e]);
  };
  await compare('load');
  let seed = 5;
  const rnd = () => (seed = (seed * 16807) % 2147483647) / 2147483647;
  for (let i = 0; i < 12; i++) { await page.run(`scrollTo(${Math.round(rnd() * 700)}, ${Math.round(rnd() * 7000)})`); await compare('scroll'); }
  await page.run(`scrollTo({ top: 4000, behavior: 'smooth' })`); await wait(1200); await compare('smooth');
  await page.run('scrollTo(0,0)'); await wait(200);
  for (let i = 0; i < 8; i++) { await page.cdp('Input.dispatchMouseEvent', { type: 'mouseWheel', x: 900, y: 600, deltaX: 0, deltaY: 130 }); await wait(30); }
  await compare('wheel');
  await page.cdp('Emulation.setDeviceMetricsOverride', { width: 640, height: 480, deviceScaleFactor: 1, mobile: false }); await compare('resize');
  // A browser zoom of 150%: fewer page pixels, each drawn larger.
  await page.cdp('Emulation.setDeviceMetricsOverride', { width: 667, height: 467, deviceScaleFactor: 1.5, mobile: false }); await compare('page zoom');
  await page.cdp('Emulation.setDeviceMetricsOverride', { width: 1000, height: 700, deviceScaleFactor: 1, mobile: false }); await wait(300);
  await page.cdp('Emulation.setPageScaleFactor', { pageScaleFactor: 2.5 }); await compare('pinch zoom');
  await page.cdp('Input.synthesizeScrollGesture', { x: 200, y: 150, xDistance: -100, yDistance: -120, gestureSourceType: 'touch', speed: 1500 }); await wait(500); await compare('pinch pan');
  await page.cdp('Emulation.setPageScaleFactor', { pageScaleFactor: 1 }); await wait(300);
  check('view rect follows scroll, smooth scroll, wheel, resize, page zoom and pinch', Math.max(...errors.map(e => e[1])) <= 1,
    'max error px ' + Math.max(...errors.map(e => e[1])).toFixed(2) + ' ' + (verbose ? JSON.stringify(errors.map(e => [e[0], +e[1].toFixed(2)])) : `over ${errors.length} states`));

  // An inner box.
  await page.run('scrollTo(0,0); document.querySelector("#box").scrollIntoView()'); await wait(300);
  let from = chrome.messages.length;
  await page.run('document.querySelector("#box").scrollTop = 640; document.querySelector("#box").scrollLeft = 120'); await wait(400);
  const box = of(chrome, page, 'view', from).filter(v => v.box).at(-1);
  check('view of a scrolled box: its print and the part seen', !!box && box.box.tag === 'div' && box.rect[0] === 120 && box.rect[1] === 640, box && { rect: box.rect, screen: box.screen });

  // Dwell: places held for known times.
  await page.run('scrollTo(0,0)'); await wait(300);
  from = chrome.messages.length;
  const held_ = [];
  for (const [y, ms] of [[1000, 900], [2600, 1500], [4200, 300], [600, 2200], [3000, 120], [5000, 700]]) {
    const at = await page.run(`new Promise(r => requestAnimationFrame(() => { scrollTo(0, ${y}); r(performance.timeOrigin + performance.now()); }))`);
    held_.push([y, at]);
    await wait(ms);
  }
  held_.push([0, await page.run('new Promise(r => requestAnimationFrame(() => { scrollTo(0, 0); r(performance.timeOrigin + performance.now()); }))')]);
  await wait(400);
  const seen = of(chrome, page, 'view', from).filter(v => !v.box);
  const dwell = held_.slice(0, -1).map(([y, t], i) => {
    const k = seen.findIndex(v => Math.abs(v.rect[1] - y) < 2 && v.t > t - 80);
    const end = seen.slice(k + 1).find(v => Math.abs(v.rect[1] - y) >= 2);
    return k < 0 || !end ? Infinity : (end.t - seen[k].t) - (held_[i + 1][1] - t);
  });
  check('dwell time on a place', Math.max(...dwell.map(Math.abs)) < 110, 'error ms ' + dwell.map(d => d.toFixed(0)).join(', '));

  // Not in front, then hidden.
  from = chrome.messages.length;
  await page.cdp('Emulation.setFocusEmulationEnabled', { enabled: false });
  const other = (await chrome.send('Target.createTarget', { url: 'about:blank' })).targetId;
  await chrome.send('Target.activateTarget', { targetId: other });
  await wait(900);
  const off = of(chrome, page, 'view', from).at(-1);
  const state = await page.run('[document.visibilityState, document.hasFocus()]');
  check('hidden or behind: view says on:false', !!off && off.on === false, { page: state, said: off && off.on });
  await chrome.send('Target.closeTarget', { targetId: other });
  await chrome.send('Target.activateTarget', { targetId: page.targetId });
  await page.cdp('Emulation.setFocusEmulationEnabled', { enabled: true });
  await wait(900);
  check('back in front: on:true', of(chrome, page, 'view', from).at(-1)?.on === true);
  await page.close();

  // Where on the display: the window placed somewhere on a larger screen.
  const placed = await chrome.open(url, { width: 800, height: 600, metrics: { screenWidth: 1600, screenHeight: 1000, positionX: 300, positionY: 120 } });
  await wait(600);
  const where = await placed.run('({ sx: screenX, sy: screenY, ow: outerWidth, oh: outerHeight, iw: innerWidth, ih: innerHeight, sw: screen.width, sh: screen.height, vw: visualViewport.width, vh: visualViewport.height })');
  await placed.mouse('mouseMoved', 100, 100); await wait(50); await placed.mouse('mouseMoved', 400, 400); await wait(600);
  const s = of(chrome, placed, 'view').filter(v => !v.box).at(-1);
  // A dispatched mouse event carries the page position as its screen position, so here the mouse says "no window frame".
  check('screen rect from window position and mouse', !!s && Math.abs(s.screen[2] - where.vw / where.sw) < 0.002 && Math.abs(s.screen[3] - where.vh / where.sh) < 0.002, { screen: s && s.screen, window: where });
  await chrome.close();
  server.stop();
}

// ---------------------------------------------------------------- input, hover, fields, typed text
const SECRETS = ['Zyxwvuta', 'Qorvinski', 'mira.tesfaye@example.test', 'Hunter2Secret', 'Lisboaxyz', 'PrivateDiaryLine', 'typedinnotes', 'Wqfindmeqq'];
const inputRaw = {
  people: q => {
    const [mail, mail2, phone, order, order2] = q.get('who') === '1'
      ? ['ravi.k@example.org', 'sam@example.net', '+1 555 010 9999', '770012', '770034'] : ['mira@example.com', 'lee@example.com', '+91 98765 43210', '440012', '440034'];
    return `<!doctype html><header><button data-t=account>${mail}</button><a data-t=mail href="mailto:${mail}">${mail}</a><a data-t=call href="tel:${phone.replace(/ /g, '')}">Call ${phone}</a></header>
<main><section><h2>Order ${order}</h2><button data-t=cancel>Cancel order ${order}</button><p data-t=note>Sent to ${mail}</p></section>
<div><button data-t=resend1>Resend to ${mail}</button> <button data-t=resend2>Resend to ${mail2}</button></div>
<ul><li><button data-t=track1>Track ${order}</button></li><li><button data-t=track2>Track ${order2}</button></li></ul>
<div role=button tabindex=0 data-t=chip>${phone}</div></main>`;
  },
  kit: () => `<!doctype html><style>body{font:16px sans-serif;margin:20px}button,a,label{display:inline-block;padding:14px;margin:8px}#drag{width:300px;height:80px;background:#ddd}</style>
<h1>Kit</h1><button id=b>Press me</button><a id=a href="#x">A link</a><label id=l><input type=checkbox id=c> Tick</label><div id=drag>drag here</div>
<div id=role role=button tabindex=0 style="border:1px solid;padding:10px;width:100px">Custom</div>
<form onsubmit="return false"><input id=t name=t placeholder="Your name"><button id=sub>Send</button></form><button id=dis disabled>Off</button>
<div style="height:300px"></div><p id=plain>just words</p>
<script>document.getElementById('role').onkeydown=e=>{if(e.key==='Enter')e.target.textContent='Done'};document.getElementById('b').onclick=e=>{};</script>`,
};

async function input() {
  const server = await serve(set.sites, set.frames, inputRaw);
  const chrome = await launch();
  const page = await chrome.open(`${server.origins.main}/raw/kit`);
  let from = chrome.messages.length;
  const clicks = () => of(chrome, page, 'click', from);
  const reset = async () => { await wait(700); from = chrome.messages.length; };

  await clickOn(page, '#b'); await wait(60);
  check('mouse click', clicks().length === 1 && clicks()[0].button === 'left' && clicks()[0].n === 1 && clicks()[0].active === true && clicks()[0].el.name === 'Press me', clicks()[0] && { n: clicks()[0].n, at: clicks()[0].at });
  await reset();
  let [x, y] = await point(page, '#b');
  await page.click(x, y, { clickCount: 1 }); await page.click(x, y, { clickCount: 2 }); await wait(80); await page.click(x, y, { clickCount: 3 }); await wait(80);
  check('double and rapid clicks are counted', clicks().map(c => c.n).join() === '1,2,3', clicks().map(c => c.n));
  await reset();
  [x, y] = await point(page, '#drag', 0.2);
  await page.mouse('mouseMoved', x, y); await page.mouse('mousePressed', x, y);
  for (let i = 1; i <= 5; i++) await page.mouse('mouseMoved', x + i * 20, y, { button: 'left', buttons: 1 });
  await page.mouse('mouseReleased', x + 100, y); await wait(100);
  check('a drag is not a click', clicks().length === 0, clicks().length);
  await reset();
  await page.click(...await point(page, '#b'), { button: 'right' }); await wait(80);
  check('right click', clicks().length === 1 && clicks()[0].button === 'right', clicks().map(c => c.button));
  await reset();
  await clickOn(page, '#l', {}); await wait(100);
  [x, y] = await point(page, '#l', 0.8);
  await reset(); await page.click(x, y); await wait(100);
  check('a label that ticks its box is one click', clicks().length === 1 && clicks()[0].el.tag === 'label', clicks().map(c => c.el.tag));
  await reset();
  await clickOn(page, '#dis'); await wait(100);
  check('a disabled button: recorded, not active', clicks().length === 1 && clicks()[0].active === false && clicks()[0].el.tag === 'button', clicks().map(c => [c.el.tag, c.active]));
  await reset();
  await clickOn(page, '#plain'); await wait(100);
  check('plain words: recorded, not active', clicks().length === 1 && clicks()[0].active === false, clicks().map(c => c.active));

  await reset();
  await page.run('document.querySelector("#b").focus()'); await page.key('Enter', 'Enter', 13, '\r'); await wait(80);
  await page.run('document.querySelector("#a").focus()'); await page.key('Enter', 'Enter', 13, '\r'); await wait(80);
  await page.run('document.querySelector("#c").focus()'); await page.key(' ', 'Space', 32, ' '); await wait(80);
  await page.run('document.querySelector("#role").focus()'); await page.key('Enter', 'Enter', 13, '\r'); await wait(80);
  check('keyboard activation: button, link, checkbox, custom button', clicks().length === 4 && clicks().every(c => c.button === 'key' && c.at[0] === 0.5), clicks().map(c => [c.el.name, c.button]));
  await reset();
  await page.run('document.querySelector("#t").focus()'); await page.type('abc'); await page.key('Enter', 'Enter', 13, '\r'); await wait(100);
  check('Enter in a field is not a click on the send button', clicks().length === 0, clicks().map(c => c.el.name));

  await reset();
  await page.cdp('Emulation.setTouchEmulationEnabled', { enabled: true });
  await page.go(`${server.origins.main}/raw/kit`);
  [x, y] = await point(page, '#b');
  await page.cdp('Input.dispatchTouchEvent', { type: 'touchStart', touchPoints: [{ x, y }] });
  await page.cdp('Input.dispatchTouchEvent', { type: 'touchEnd', touchPoints: [] });
  await wait(120);
  check('touch tap', clicks().length === 1 && clicks()[0].el.name === 'Press me', clicks().length);
  await reset();
  await page.cdp('Input.synthesizeScrollGesture', { x: 300, y: 300, yDistance: -200, gestureSourceType: 'touch', speed: 2000 });
  await wait(400);
  check('a touch scroll is not a click', clicks().length === 0, clicks().length);
  await page.cdp('Emulation.setTouchEmulationEnabled', { enabled: false });

  await masking(chrome, server);

  // Hover.
  await page.go(`${server.origins.main}/raw/kit`);
  await reset();
  const hovers = () => of(chrome, page, 'hover', from);
  [x, y] = await point(page, '#b');
  await page.mouse('mouseMoved', 5, 500); await page.mouse('mouseMoved', x, y); await wait(120); await page.mouse('mouseMoved', x + 3, y);
  await wait(900); await page.mouse('mouseMoved', 700, 500); await wait(200);
  check('hover over 400 ms without a click', hovers().length === 1 && hovers()[0].el.name === 'Press me' && Math.abs(hovers()[0].ms - 1020) < 150, hovers().map(h => [h.el.name, h.ms]));
  await reset();
  await page.mouse('mouseMoved', x, y); await wait(250); await page.mouse('mouseMoved', 700, 500); await wait(100);
  await page.mouse('mouseMoved', x, y); await wait(600); await page.click(x, y); await wait(100); await page.mouse('mouseMoved', 700, 500); await wait(200);
  check('no hover when short or followed by a click', hovers().length === 0, hovers().map(h => h.ms));
  await reset();
  await page.mouse('mouseMoved', 700, 600); await page.run('scrollTo(0,0)');
  const [bx, by] = await point(page, '#b');
  await page.run('document.body.style.minHeight="3000px"; scrollTo(0,400)'); await wait(100);
  await page.mouse('mouseMoved', bx, by); await wait(50); await page.run('scrollTo(0,0)'); await wait(900);
  await page.run('scrollTo(0,400)'); await wait(200);
  check('the page scrolling under a resting mouse is not a hover', hovers().length === 0, hovers().map(h => [h.el.name, h.ms]));

  // Fields and typed text, on the form site.
  const form = await chrome.open(`${server.origins.main}/site/form?v=base&seed=3`);
  from = 0;
  const fields = () => of(chrome, form, 'field');
  await clickOn(form, '[name=first]'); await form.type(SECRETS[0]); await wait(100);
  await form.key('Backspace', 'Backspace', 8); await form.type('a');
  await clickOn(form, '[name=last]'); await form.type(SECRETS[1]);
  await clickOn(form, '[name=email]'); await form.type(SECRETS[2]);
  await clickOn(form, '#pw'); await form.type(SECRETS[3]);
  await clickOn(form, '[data-truth=showpw]'); await clickOn(form, '#pw'); await wait(100);
  await clickOn(form, '#city'); await form.type(SECRETS[4]); await wait(100);
  await clickOn(form, '[data-truth=sug2]'); await wait(1700);
  await clickOn(form, 'h2#preview'); await wait(100);
  await clickOn(form, '[name=about]'); await form.type(SECRETS[5]);
  await clickOn(form, '[contenteditable]'); await form.type(SECRETS[6]); await wait(100);
  await clickOn(form, '[contenteditable] p'); await wait(100);
  await form.mouse('mouseMoved', ...await point(form, '[data-truth=sug1]')); await wait(700);
  await clickOn(form, '[data-truth=next]'); await wait(1700);
  const leave = n => fields().find(f => f.what === 'leave' && f.el.name === n);
  const first = leave('First name');
  check('field enter and leave, with edits and erased', !!first && first.filled === true && first.edits === 3 && first.erased === 1 && first.ms > 50, first && { edits: first.edits, erased: first.erased, ms: first.ms, filled: first.filled });
  const pw = fields().filter(f => f.el.role === 'password');
  check('a password field only as "password", without counts', pw.length >= 2 && pw.every(f => f.el.name === 'password' && !f.edits && !f.erased && !f.el.ctx && !f.el.id), pw.slice(0, 2).map(f => [f.el.name, f.what, f.edits]));
  await form.go(`${server.origins.main}/site/form?v=base&seed=3&q=${SECRETS[7]}`);
  await form.run(`document.querySelector('h1').textContent = 'Results for ${SECRETS[7]}'`);
  await clickOn(form, 'h1'); await wait(200);
  await form.run('dispatchEvent(new PageTransitionEvent("pagehide"))');
  await wait(300);
  const everything = chrome.messages.map(m => m.raw.toLowerCase()).join('\n');
  // The address's own search words are the service's to hash; they must not come back as a label.
  const leaks = SECRETS.filter(s => everything.includes(s.toLowerCase()) || everything.includes(s.toLowerCase().slice(0, 6)));
  check('nothing typed is in any message', leaks.length === 0, leaks.length ? { leaks, in: chrome.messages.filter(m => leaks.some(s => m.raw.toLowerCase().includes(s.toLowerCase().slice(0, 6)))).slice(0, 3).map(m => m.raw.slice(0, 300)) } : `${chrome.messages.length} messages searched for ${SECRETS.length} texts`);
  await chrome.close();
  server.stop();
}

/** The same element with another person's details keeps its key; two that read alike after masking stay apart. */
async function masking(chrome, server) {
  const page = await chrome.open(`${server.origins.main}/raw/people?who=0`);
  const keys = async who => {
    await page.go(`${server.origins.main}/raw/people?who=${who}`, 200);
    return page.iso(`Object.fromEntries([...document.querySelectorAll('[data-t]')].map(e => [e.dataset.t, __lab.print(e)]))`);
  };
  const a = await keys(0), b = await keys(1);
  const differing = Object.keys(a).filter(t => a[t].key !== b[t].key);
  check('one key for two people\'s emails, phone numbers and order numbers', differing.length === 0, differing.length ? differing.map(t => [t, a[t].name, b[t].name, a[t].ctx]) : Object.keys(a).length + ' elements');
  const all = Object.values(a).map(p => p.key);
  check('elements that read alike after masking keep keys of their own', new Set(all).size === all.length, { elements: all.length, keys: new Set(all).size });
  const said = JSON.stringify([a, b]).replace(/"(href|path|key)":("[^"]*"|\[[^\]]*\])/g, '');
  check('no email, phone or order number in a name or ctx', !/@example|98765|55501|4400\d\d|7700\d\d/.test(said), said.match(/.{30}(@example|98765|55501|4400\d\d|7700\d\d).{10}/)?.[0]);
  // The rule itself, on the service's own examples (clean.rs).
  const cases = [['Signed in as ana.b+x@example.co.in.', 'Signed in as ….'], ['Call +91 98765 43210 now', 'Call +… now'], ['Card 4111-1111-1111-1111', 'Card …'],
    ['Account 123456', 'Account …'], ['(555) 123.4567', '(555) …'], ['28-12-2026 98765 43210', '28-12-2026 …'],
    ...['Rs 1,24,999.00', '₹124999', '124999.00', '28 December 2026', '28-12-2026 12:30', '2026-12-28', '28.12.2026', '2024 - 2026', '12:30', '3 of 5', 'Order 12345', '3 @ Rs 5', '@greenroom', 'v1.2.3'].map(s => [s, s])];
  const got = await page.iso(`(${JSON.stringify(cases.map(c => c[0]))}).map(s => { const h = document.createElement('h2'); h.textContent = s; return __lab.print(h).name; })`);
  const wrong = cases.filter((c, i) => got[i] !== c[1]).map(c => [c[0], got[cases.indexOf(c)]]);
  check('masks as the service does', wrong.length === 0, wrong.length ? wrong : cases.length + ' cases');
  await page.close();
}

// ---------------------------------------------------------------- the page: routes, frames, slow, no effect, size
const pageRaw = {
  route: () => `<!doctype html><button id=go>Go</button><h1 id=h>One</h1><script>go.onclick=()=>{history.pushState({},'','#/two');h.textContent='Two'}</script>`,
  slow: () => `<!doctype html><button id=s>Slow</button><script>s.onclick=()=>{const t=performance.now();while(performance.now()-t<700);s.textContent='done'}</script>`,
  host: (q, o) => `<!doctype html><style>body{margin:0}iframe{width:600px;height:200px;border:0;margin:40px}</style><h1>Host</h1><iframe src="${o.other}/raw/inner"></iframe>`,
  inner: () => `<!doctype html><button id=b style="margin:10px;padding:10px">Inside</button><div style="height:900px">tall</div><p>end</p>`,
  busy: () => `<!doctype html><style>div.r{display:inline-block;width:90px;height:20px}</style><div id=clock></div><div id=list></div><script>
for(let i=0;i<1500;i++){const d=document.createElement('div');d.className='r';d.innerHTML=i%10?'<span>cell '+i+'</span>':'<a href="/p/'+i+'">item '+i+'</a>';list.appendChild(d)}
let n=0;const tick=()=>{clock.textContent='t '+(n++);const c=list.children[(n*7)%1500];c.style.opacity=n%2?.5:1;requestAnimationFrame(tick)};tick();</script>`,
  huge: () => `<!doctype html><button id=b style="padding:20px">Press</button><div id=list></div><script>
let s='';for(let i=0;i<6500;i++)s+='<div class="row c'+i+'"><h3>Product '+i+'</h3><p>words <b>here</b> <span>and</span> <i>there</i></p><a href="/p/'+i+'">See</a><button>Add</button></div>';list.innerHTML=s;addEventListener('click',e=>e.preventDefault());</script>`,
  probe: () => `<!doctype html><div id=x><button id=b>Press</button></div><div style="height:2000px"></div><script>window.changes=[];new MutationObserver(r=>changes.push(...r.map(m=>m.type+' '+m.target.nodeName+' '+m.attributeName))).observe(document,{subtree:true,childList:true,attributes:true,characterData:true});
</script>`,
};

async function page_() {
  const server = await serve(set.sites, set.frames, pageRaw);
  const chrome = await launch({ seconds: 280 });
  const base = server.origins.main;
  const route = await chrome.open(`${base}/raw/route`);
  let from = chrome.messages.length;
  await clickOn(route, '#go'); await wait(1900);
  check('a route change sends view and layout again, and the click is answered', of(chrome, route, 'view', from).length >= 1 && of(chrome, route, 'layout', from).length >= 1 && of(chrome, route, 'answer', from)[0]?.what === 'changed', of(chrome, route, 'answer', from)[0]);
  await route.close();

  const slow = await chrome.open(`${base}/raw/slow`);
  from = chrome.messages.length;
  await clickOn(slow, '#s'); await wait(1200);
  const h = of(chrome, slow, 'health', from);
  check('a long task is reported as slow', h.length === 1 && h[0].what === 'slow' && Math.abs(h[0].ms - 700) < 120, h.map(x => x.ms));
  await slow.close();

  const host = await chrome.open(`${base}/raw/host`);
  await wait(1200);
  const frames = await host.frames();
  const inner = frames[1];
  from = chrome.messages.length;
  const at = await host.run(`(() => { const r = document.querySelector('iframe').getBoundingClientRect(); return [r.left + 30, r.top + 25]; })()`);
  await host.click(...at); await wait(200);
  const c = chrome.messages.slice(from).map(m => m.msg).find(m => m.k === 'click');
  check('a click in another site\'s frame: its own coordinates and the frame\'s address', !!c && c.el.name === 'Inside' && /\/raw\/inner/.test(c.el.frame) && c.xy[0] < 60, c && { frame: c.el.frame, xy: c.xy });
  from = chrome.messages.length;
  await host.evaluate('scrollTo(0, 300)', inner.main, inner.session); await wait(400);
  const v = chrome.messages.slice(from).map(m => m.msg).filter(m => m.k === 'view');
  check('a scrolled frame reports a box view with its frame, never a page view', v.length >= 1 && v.every(x => x.box && x.box.frame) && v.at(-1).rect[1] === 300, v.at(-1) && v.at(-1).rect);
  const lay = of(chrome, null, 'layout').filter(l => l.els.some(e => e.el.tag === 'iframe'));
  check('the top page\'s layout says where its frames are', lay.length > 0, lay.at(-1)?.els.find(e => e.el.tag === 'iframe').rect);
  await host.close();

  // Nothing the page can notice.
  const probe = await chrome.open(`${base}/raw/probe`);
  await clickOn(probe, '#b'); await probe.run('scrollTo(0,500)'); await wait(1800);
  // Some Macs carry managed add-ons that listen and set globals too, so the recorder is told apart by its own world
  // (listeners) and by name (globals).
  const seen = await probe.run('({ changes, lab: typeof window.__lab, send: typeof window.labSend, ours: Object.getOwnPropertyNames(window).filter(n => /__lab|labSend|greenroom/i.test(n)) })');
  check('no DOM change and no global of the recorder in the page', seen.changes.length === 0 && seen.lab === 'undefined' && seen.send === 'undefined' && seen.ours.length === 0, seen);
  const top = (await probe.frames())[0];
  const handle = (await probe.cdp('Runtime.evaluate', { expression: 'window', contextId: top.iso })).result.objectId;
  const mine = (await probe.cdp('DOMDebugger.getEventListeners', { objectId: handle })).listeners;
  check('every listener of the recorder is passive', mine.length > 10 && mine.every(l => l.passive), { listeners: mine.length, blocking: mine.filter(l => !l.passive).map(l => l.type) });
  await probe.close();

  // CPU on a page that never stops changing: with and without the recorder.
  const cost = async record => {
    const p = await chrome.open(`${base}/raw/busy`, { record, settle: 2000 });
    await p.cdp('Performance.enable', {});
    const read = async () => Object.fromEntries((await p.cdp('Performance.getMetrics', {})).metrics.map(m => [m.name, m.value]));
    const a = await read();
    await wait(12000);
    const b = await read();
    await p.close();
    return { task: (b.TaskDuration - a.TaskDuration) / (b.Timestamp - a.Timestamp) * 100, frames: b.Frames - a.Frames };
  };
  const without = [], withIt = [];
  for (let i = 0; i < 2; i++) { without.push(await cost(false)); withIt.push(await cost(true)); }
  const mean = a => a.reduce((s, x) => s + x.task, 0) / a.length;
  check('under 1% CPU added on a busy page (1,500 cells changing every frame)', mean(withIt) - mean(without) < 1, `main thread ${mean(without).toFixed(1)}% without, ${mean(withIt).toFixed(1)}% with`);

  // A very large page.
  const huge = await chrome.open(`${base}/raw/huge`, { settle: 2500 });
  const nodes = await huge.run('document.querySelectorAll("*").length');
  const layouts = of(chrome, huge, 'layout');
  check('layout of a very large page arrives, capped', layouts.length >= 1 && layouts.at(-1).els.length > 50 && layouts.at(-1).els.length <= 400, { nodes, els: layouts.at(-1)?.els.length });
  const layoutMs = await huge.iso('(() => { const s = performance.now(); __lab.layout(); return performance.now() - s; })()');
  from = chrome.messages.length;
  const times = [];
  for (const sel of ['#b', '.c10 button', '.c4000 a', '.c2500 h3']) {
    const [x, y] = await point(huge, sel);
    await wait(150);
    const t0 = await huge.iso('performance.now()');
    await huge.click(x, y);
    times.push(await huge.iso('performance.now()') - t0);
    await wait(80);
  }
  const names = of(chrome, huge, 'click', from).map(x => x.el.name);
  check('clicks on a very large page', names.length === 4, { names, msPerClick: times.map(t => Math.round(t)), layoutPassMs: Math.round(layoutMs) });
  const keys = await huge.iso(`(() => { const k = new Set(); let n = 0; for (const e of [...document.querySelectorAll('.row button')].slice(0, 100).concat([...document.querySelectorAll('.row a')].slice(0, 100))) { k.add(__lab.print(e).key); n++; } return [k.size, n]; })()`);
  check('keys stay unique on it', keys[0] === keys[1], keys);
  const errs = chrome.errors.filter(e => !/127\.0\.0\.1|localhost/.test(e));
  check('no errors from the recorder', errs.length === 0, errs.slice(0, 5));
  await chrome.close();
  server.stop();
}

// ---------------------------------------------------------------- what the analysis reads
const readingRaw = {
  read: () => `<!doctype html><meta name=viewport content="width=device-width"><style>body{margin:0;width:900px}
header{position:fixed;top:0;left:0;right:0;height:50px;background:#eee}
#box{margin:120px 20px;width:400px;height:200px;overflow:auto;border:5px solid}#box button{display:block;height:40px;width:200px}
#clip{height:30px;overflow:hidden}#side{width:300px;height:100px;overflow:auto}#side p{height:60px}
#drop{position:absolute;background:#fff;border:1px solid;width:260px}
.ProseMirror,.monaco-editor,#note{border:1px solid;width:300px;min-height:40px}</style>
<header><button id=menu>Menu</button></header>
<div id=box data-testid=results>${Array.from({ length: 30 }, (_, i) => `<button data-testid="row-${i}">Row ${i}</button>`).join('')}</div>
<div id=clip><button>Shown</button><br><br><button>Cut away</button></div>
<div id=side><p>Only words, far more than fit.</p><p>More words.</p><p>Last words.</p></div>
<div id=note contenteditable=true aria-label="Note"><p><br></p></div>
<div class=ProseMirror contenteditable=true><p><br></p></div>
<div class=monaco-editor id=code><div class=view-lines><span></span></div><textarea aria-label="Code" style="width:1px;height:1px;opacity:0"></textarea></div>
<p><label>City <input id=city aria-controls=cities autocomplete=off></label></p><ul id=cities role=listbox hidden></ul>
<p><label>Street <input id=street autocomplete=off></label></p><div id=holder></div>
<script>
city.oninput = () => { cities.hidden = false; cities.innerHTML = '<li role=option>' + city.value + ' North</li><li role=option>' + city.value + ' South</li>'; };
street.oninput = () => { const r = street.getBoundingClientRect(); holder.innerHTML = '<div id=drop style="left:' + (r.left + scrollX) + 'px;top:' + (r.bottom + scrollY) + 'px"><div>' + street.value + ' Lane</div><div>' + street.value + ' Road</div></div>'; };
code.querySelector('textarea').oninput = e => { code.querySelector('span').textContent = e.target.value; };
</script>${'<p style="height:200px">row</p>'.repeat(20)}`,
};

async function reading() {
  const server = await serve({}, {}, readingRaw);
  const chrome = await launch();
  const page = await chrome.open(`${server.origins.main}/raw/read`, { width: 1000, height: 800 });
  await wait(1200);
  const lay = () => of(chrome, page, 'layout').at(-1).els;
  const boxViews = () => of(chrome, page, 'view').filter(v => v.box);
  const under = (a, b) => a.length > b.length && b.every((x, i) => a[i] === x);
  const geom = sel => page.run(`(() => { const e = document.querySelector(${JSON.stringify(sel)}), r = e.getBoundingClientRect(); return { x: r.left + scrollX, y: r.top + scrollY, w: r.width, h: r.height, cw: e.clientWidth, ch: e.clientHeight, l: e.clientLeft, t: e.clientTop }; })()`);
  const near = (a, b) => a.every((v, i) => Math.abs(v - b[i]) <= 1);

  const box = lay().find(e => e.el.tid === 'results' || e.el.key && e.scroll && e.el.tag === 'div' && e.rect[2] === 400);
  const g = await geom('#box');
  check('a scrolling box is in layout with scroll:true, the part that scrolls', !!box && box.scroll === true && near(box.rect, [g.x + g.l, g.y + g.t, g.cw, g.ch]), box && { rect: box.rect, want: [g.x + g.l, g.y + g.t, g.cw, g.ch] });
  const rows = lay().filter(e => /^Row /.test(e.el.name));
  check('rows hidden in the box are listed, and the box path starts theirs', rows.length === 30 && rows.every(r => under(r.el.path, box.el.path)) && !rows.some(r => r.scroll), { rows: rows.length, box: box?.el.path, row: rows[29]?.el.path });
  const first = boxViews().filter(v => v.box.key === box?.el.key);
  check('a box nobody scrolled sends a box view with the layout', first.length >= 1 && near(first[0].rect, [0, 0, g.cw, g.ch]) && boxViews().every(v => lay().some(e => e.scroll && e.el.key === v.box.key)), { views: boxViews().length, rect: first[0]?.rect, boxes: lay().filter(e => e.scroll).length });
  const side = lay().find(e => e.scroll && e.rect[2] === 300);
  check('a box of plain words is one too', !!side && boxViews().some(v => v.box.key === side.el.key), side?.rect);
  check('what a box only clips away is still left out', !lay().some(e => e.el.name === 'Cut away'), lay().filter(e => /Shown|Cut away/.test(e.el.name)).map(e => e.el.name));

  let from = chrome.messages.length;
  await page.run('document.querySelector("#box").scrollTop = 300');
  await wait(600);
  const moved = of(chrome, page, 'view', from).filter(v => v.box?.key === box?.el.key).at(-1);
  check('scrolling the box: its view says [scrollLeft, scrollTop, width, height]', !!moved && near(moved.rect, [0, 300, g.cw, g.ch]), moved?.rect);

  await page.run('scrollTo(0, 260)');
  await wait(500);
  await page.run('document.body.appendChild(document.createElement("p")).textContent = "more"');
  await wait(900);
  const menu = lay().find(e => e.el.name === 'Menu'), m = await geom('#menu');
  check('a fixed element: page coordinates at the moment of the layout, fixed:true', !!menu && menu.fixed === true && near(menu.rect, [m.x, m.y, m.w, m.h]) && menu.rect[1] >= 260, menu && { rect: menu.rect, want: [m.x, m.y] });

  from = chrome.messages.length;
  const at = await page.run('(() => { const r = document.querySelector("#street").getBoundingClientRect(); return [r.left + 10, r.top + 5, scrollX, scrollY]; })()');
  await wait(100);
  await page.click(at[0], at[1]);
  await wait(300);
  const c = of(chrome, page, 'click', from)[0], sg = await geom('#street');
  check('a click: rect and xy in page coordinates', !!c && near(c.xy, [at[0] + at[2], at[1] + at[3]]) && near(c.rect, [sg.x, sg.y, sg.w, sg.h]), c && { xy: c.xy, rect: c.rect, scroll: [at[2], at[3]] });

  await page.type('Qqsecretlane');
  await wait(900);
  const drop = lay().find(e => e.el.role === 'listbox'), d = await geom('#drop');
  check('an open suggestion list without roles is marked listbox', !!drop && near(drop.rect, [d.x, d.y, d.w, d.h]) && drop.el.name === '', drop && { rect: drop.rect, name: drop.el.name });
  await clickOn(page, '#city');
  await page.type('Qqsecretcity');
  await wait(900);
  const list = lay().filter(e => e.el.role === 'listbox');
  check('a listbox the field controls is in layout while open', list.length >= 1 && list.every(e => e.el.name === ''), list.map(e => e.rect));

  for (const [sel, what] of [['#note', 'an editable area'], ['.ProseMirror', 'a rich editor'], ['#code', 'a code editor that draws its own text']]) {
    from = chrome.messages.length;
    await clickOn(page, sel);
    await page.type('Qqsecrettext');
    await wait(900);
    const k = of(chrome, page, 'click', from)[0];
    const item = lay().find(e => e.el.key === k?.el.key);
    check(`${what}: role textbox in click and layout`, !!k && k.el.role === 'textbox' && !!item && item.el.role === 'textbox', k && { role: k.el.role, name: k.el.name, inLayout: !!item });
  }
  await clickOn(page, 'header button');
  await wait(600);
  const leaks = chrome.messages.filter(x => /qqsecret/i.test(x.raw));
  check('nothing typed there is in any message', leaks.length === 0, leaks.slice(0, 3).map(x => x.raw.slice(Math.max(0, x.raw.search(/qqsecret/i) - 120), x.raw.search(/qqsecret/i) + 60)));
  const errs = chrome.errors.filter(e => /recorder|__lab/.test(JSON.stringify(e)));
  check('no errors from the recorder', errs.length === 0, errs.slice(0, 3));
  await chrome.close();
  server.stop();
}

const what = process.argv[2];
const run = { answers, view, input, page: page_, reading }[what];
if (!run) { console.log('node checks.js answers|view|input|page'); process.exit(1); }
run().then(() => { if (failures) console.log(failures, 'failed'); process.exit(failures ? 1 : 0); }).catch(e => { console.error(e.stack); process.exit(1); });
