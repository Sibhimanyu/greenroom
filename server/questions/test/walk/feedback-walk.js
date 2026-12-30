'use strict';
// The /feedback/ page, on phones and a laptop, with a stand-in for Heresay's script: nothing outside this Mac is
// asked for and nothing is sent. Pictures in .build/tmp/d29h/walk/.
const fs = require('node:fs'), path = require('node:path'), assert = require('node:assert');
const ROOT = path.join(__dirname, '../../../..');
const OUT = path.join(ROOT, '.build/tmp/d29h/walk');
const COPY = path.join(ROOT, '.build/tmp/d29h/site');
const REAL = 'https://heresay-sibhi.web.app/sdk/v1.js';

// The site as it is, but for where the outside script comes from.
fs.rmSync(COPY, { recursive: true, force: true });
fs.cpSync(path.join(ROOT, 'server/short-link/site'), COPY, { recursive: true });
const page = fs.readFileSync(path.join(COPY, 'feedback/index.html'), 'utf8');
assert(page.includes(REAL), 'the page has the tag');
assert(page.includes('data-backdrop="clear"') && !page.includes('data-panel='), 'no dimming, and the window where Heresay puts it');
const put = (name, src) => { fs.mkdirSync(path.join(COPY, name), { recursive: true }); fs.writeFileSync(path.join(COPY, name, 'index.html'), page.replace(REAL, src)); };
put('feedback', '/feedback/standin.js');
put('feedback-gone', '/feedback/not-there.js');
put('feedback-blind', '/feedback/blind.js');
// A plain box in an open shadow root where Heresay's own window would be, closing and keeping words as it does.
fs.writeFileSync(path.join(COPY, 'feedback/standin.js'), `(function () {
  var on = null, scrim = null, draft = '';
  var host = document.createElement('div'); host.setAttribute('data-feedback-sdk', '');
  var root = host.attachShadow({ mode: 'open' }); document.body.appendChild(host);
  window.__opens = 0;
  function close() { if (scrim) { scrim.remove(); scrim = null; } }
  function open() {
    if (scrim) return;
    window.__opens++;
    scrim = document.createElement('div'); scrim.className = 'scrim';
    var phone = window.innerWidth < 600;
    scrim.style.cssText = 'position:fixed;inset:0;display:flex;justify-content:center;align-items:' + (phone ? 'flex-end' : 'center');
    scrim.innerHTML = '<div class="panel" style="box-sizing:border-box;background:#fff;border-radius:20px;padding:16px;text-align:center;height:405px;width:' + (phone ? '100%' : '360px') + '">Stand-in for the report window<br><textarea></textarea><br><button id="send">Send</button> <button id="x" aria-label="Close">Close</button></div>';
    var text = scrim.querySelector('textarea'); text.value = draft; text.oninput = function () { draft = text.value; };
    scrim.onclick = function (e) { if (e.target === scrim) close(); };
    scrim.addEventListener('keydown', function (e) { if (e.key === 'Escape') close(); });
    scrim.querySelector('#x').onclick = close;
    scrim.querySelector('#send').onclick = function () { draft = ''; scrim.querySelector('.panel').innerHTML = 'Sent <button id="x">Done</button>'; scrim.querySelector('#x').onclick = close; if (on) on({ id: 'x', type: 'idea' }); };
    root.appendChild(scrim);
    text.focus();
  }
  document.addEventListener('click', function (e) { if (e.composedPath().indexOf(host) < 0 && e.target.closest('[data-heresay-open]')) open(); }, true);
  window.Heresay = { open: open, on: function (name, fn) { if (name === 'sent') on = fn; } };
})();`);
// One that cannot be watched: no shadow root to see.
fs.writeFileSync(path.join(COPY, 'feedback/blind.js'), 'window.Heresay = { open: function () {}, on: function () {} };');
process.env.WALK_SITE = COPY;
const { start, wait } = require('./chrome');

(async () => {
  const walk = await start(() => null);
  fs.mkdirSync(OUT, { recursive: true });
  const IN = (sel) => `document.querySelector('[data-feedback-sdk]').shadowRoot.querySelector('${sel}')`;
  const sizes = [['phone', 390, 844, true], ['short', 360, 640, true], ['small', 320, 568, true], ['desktop', 1280, 800, false]];
  for (const [name, w, h, mobile] of sizes) {
    const p = await walk.open(name, '/feedback/', { w, h, mobile, rewrite: false });
    const there = () => p.ev('!!' + IN('.scrim'));
    const hidden = (id) => p.ev(`(() => { const e = document.getElementById('${id}'); return e.hidden || !e.offsetWidth || getComputedStyle(e).visibility === 'hidden'; })()`);
    assert(await p.until('window.__opens === 1'), name + ': the report opens as the page loads');
    await wait(400);
    assert(await hidden('write') && await hidden('thanks') && await hidden('another'), name + ': only the window');
    assert(await p.ev('document.documentElement.scrollWidth') <= w, name + ': no sideways scroll');
    await p.shot(path.join(OUT, name + '.png'));
    if (mobile) {
      const g = await p.ev(`(() => { const r = (s) => document.querySelector(s).getBoundingClientRect(); const sheet = ${IN('.panel')}.offsetTop, card = document.querySelector('.card');
        return card.offsetWidth ? [r('.card').top - 52, r('.head h1').top - r('.card').bottom, sheet - r('.head p').bottom] : [r('.head h1').top - 52, sheet - r('.head p').bottom]; })()`);
      assert(g.every((n) => Math.abs(n - g[0]) <= 1) && g[0] >= 0, name + ': equal gaps ' + g);
      assert.strictEqual(g.length, name === 'phone' ? 3 : 2, name + ': a picture only where it has room');
    }
    // Words typed survive every way of closing, and the window is there again each time (more than 2 s apart).
    await p.ev(`(() => { const t = ${IN('textarea')}; t.value = 'made up'; t.oninput(); })()`);
    for (const [how, press] of [['a press outside', () => p.ev(IN('.scrim') + '.click()')], ['X', () => p.ev(IN('#x') + '.click()')], ['Escape', () => p.press('Escape', 27)]]) {
      const before = await p.ev('window.__opens');
      await press();
      assert(await p.until('window.__opens === ' + (before + 1)) && await there(), name + ': back after ' + how);
      assert.strictEqual(await p.ev(IN('textarea') + '.value'), 'made up', name + ': words kept after ' + how);
      await wait(700);
    }
    // Over and over: the page stops and shows its button.
    await wait(2100);
    for (let i = 0; i < 4; i++) await p.ev(IN('#x') + '.click()');
    await wait(400);
    const opens = await p.ev('window.__opens');
    assert(!(await there()) && !(await hidden('write')), name + ': given in, with the button');
    await wait(1000);
    assert.strictEqual(await p.ev('window.__opens'), opens, name + ': no loop');
    await p.shot(path.join(OUT, name + '-button.png'));
    await p.ev('document.getElementById("write").click()');
    assert(await p.until('window.__opens === ' + (opens + 1)) && await there(), name + ': the button opens it');
    await p.ev(IN('#x') + '.click()');
    assert(await p.until('window.__opens === ' + (opens + 2)), name + ': and it stays again');
    // Sent: their view stands, and once closed the page thanks without opening again.
    await p.ev(IN('#send') + '.click()');
    await wait(400);
    assert(await there() && await hidden('thanks'), name + ': their Sent view stands');
    await p.ev(IN('#x') + '.click()');
    assert(await p.until('!document.getElementById("thanks").hidden'), name + ': thanked');
    await wait(600);
    assert(!(await there()) && !(await hidden('another')) && await hidden('write'), name + ': not reopened');
    assert.strictEqual(await p.ev('document.getElementById("thanks").textContent'), 'Thank you.');
    await p.shot(path.join(OUT, name + '-sent.png'));
    await p.ev('document.getElementById("another").click()');
    assert(await p.until('!!' + IN('.scrim') + ' && document.getElementById("thanks").hidden'), name + ': Write another');
    await p.close();
  }
  const blind = await walk.open('blind', '/feedback-blind/', { w: 1280, h: 800, rewrite: false });
  assert(await blind.until('!document.getElementById("write").hidden'), 'a window that cannot be watched leaves the button');
  const gone = await walk.open('gone', '/feedback-gone/', { w: 390, h: 844, mobile: true, rewrite: false });
  assert(await gone.until('!document.getElementById("problem").hidden && document.getElementById("again").offsetWidth > 0'), 'a script that does not load is said');
  assert(await gone.ev('document.getElementById("write").hidden'), 'no button that would do nothing');
  await gone.shot(path.join(OUT, 'failed.png'));
  await gone.ev('window.__old = 1; document.getElementById("again").click()');
  assert(await gone.until('!window.__old && !document.getElementById("problem").hidden'), 'Try again loads the page again');
  const outside = walk.seen.filter((u) => !/^(http:\/\/127\.0\.0\.1|data:|about:)/.test(u));
  assert.deepStrictEqual(outside, [], 'nothing outside this Mac was asked for');
  assert.deepStrictEqual(walk.errors, []);
  await walk.stop();
  console.log('feedback walk: passed');
})().catch((e) => { console.error(e); process.exit(1); });
