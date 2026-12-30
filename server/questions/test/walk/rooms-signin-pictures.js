'use strict';
// Pictures of the sign-in page (ROOMS_FRONT): plain, a helper's invite, loading and failed to load, at laptop and phone
// sizes. The form is the real frame's markup with css/embeddediframe.css, so shared/signin.js sizes it as on the service.
//   WALK_SHOTS=<folder> node server/questions/test/walk/rooms-signin-pictures.js
const fs = require('node:fs'), path = require('node:path'), http = require('node:http');
const { serveStatic } = require('../../appsail/static');
const { start, wait } = require('./chrome');

const SITE = path.join(__dirname, '../../../short-link/site');
const shots = path.resolve(process.env.WALK_SHOTS || path.join(__dirname, '../../../../.build/tmp/signin-shots'));
const FRAME = '<!doctype html><link rel="stylesheet" href="/css/embeddediframe.css"><body><div class="signin_container"><div id="signin_flow"><div id="signin_div"><div id="login"><div class="fed_2show"><span class="fed_div" value="zoho"></span></div></div></div></div></div>';
// `mode`: ready (the frame), loading (it never comes), error.
const FORM = (mode) => `;(() => { let S; Object.defineProperty(window, 'GreenroomSignin', { configurable: true, get: () => S, set: (v) => { S = v;
  v.loadSdk = async () => { if (${JSON.stringify(mode)} === 'error') throw new Error('no'); if (${JSON.stringify(mode)} === 'loading') return new Promise(() => {});
    return { auth: { signIn: (id) => { const f = document.createElement('iframe'); f.title = 'Sign in'; f.src = '/api/frame'; document.getElementById(id).append(f); } } }; }; } }); })();`;

(async () => {
  fs.mkdirSync(shots, { recursive: true });
  const server = http.createServer((req, res) => {
    const url = new URL(req.url, 'http://x');
    if (url.pathname === '/api/frame') { res.writeHead(200, { 'content-type': 'text/html' }); return res.end(FRAME); }
    if (url.pathname === '/api/account/me') { res.writeHead(200, { 'content-type': 'application/json' }); return res.end('{"signedIn":false}'); }
    return serveStatic(req, res, url, SITE, { roomsFront: true, lightOnly: true });
  });
  await new Promise((r) => server.listen(0, '127.0.0.1', r));
  const at = 'http://127.0.0.1:' + server.address().port, browser = await start(() => null);
  const failures = [];
  const invite = '/join/#i=' + 'a'.repeat(64) + '&room=1';
  const sizes = { desktop: { w: 1440, h: 900 }, phone: { w: 390, h: 844, mobile: true }, small: { w: 360, h: 640, mobile: true } };
  try {
    for (const [name, mode, next] of [['plain', 'ready', ''], ['invite', 'ready', invite], ['loading', 'loading', ''], ['failed', 'error', '']]) {
      for (const [size, s] of Object.entries(sizes)) {
        const who = next ? `;sessionStorage.setItem('gr.join.who', ${JSON.stringify(JSON.stringify({ next: invite, host: 'Grace', role: 'a moderator' }))});` : '';
        const p = await browser.open(name + ' ' + size, at + '/app/signin/' + (next ? '?next=' + encodeURIComponent(next) : ''), Object.assign({ init: who + FORM(mode) }, s));
        await p.until(mode === 'ready' ? `document.getElementById('signinBox').dataset.state === 'ready'` : mode === 'error' ? `!!document.querySelector('#msg.problem')` : `!!document.getElementById('title')`);
        await wait(700);
        const m = await p.ev(`(() => { const r = (q) => { const e = document.querySelector(q); return e && e.offsetParent !== null ? e.getBoundingClientRect() : null; };
          const box = r('#signinBox'), sheet = r('.sheet'), link = r('#code');
          return { box: box && Math.round(box.height), sheet: Math.round(sheet.height), bottom: Math.round((link || box || r('#msg') || sheet).bottom), over: document.documentElement.scrollWidth > innerWidth, tall: document.documentElement.scrollHeight > innerHeight, code: !!link, home: !!document.querySelector('.brand[href]') }; })()`);
        console.log(name, size, JSON.stringify(m));
        if (!m || m.over || m.bottom > s.h || (mode !== 'error' && m.box !== 60) || (next && (m.code || m.home))) failures.push(name + ' ' + size);
        await p.shot(path.join(shots, 'signin-' + name + '-' + size + '.png'));
        await p.close();
      }
    }
  } finally { await browser.stop(); server.closeAllConnections(); server.close(); }
  failures.push(...browser.errors.map((e) => 'thrown: ' + e));
  console.log(failures.length + ' failed ' + failures.join('; '));
  process.exit(failures.length ? 1 : 0);
})();
