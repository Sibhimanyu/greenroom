'use strict';
// An invited person opens the link, signs in once and arrives in the room, whichever way the sign-in service brings the browser
// back. The real pages and static routing (ROOMS_FRONT=1) in headless Chrome; the API and the Catalyst form are stood in.
//   node server/questions/test/walk/rooms-invite-walk.js      (WALK_SITE=<folder> walks another copy, WALK_SHOTS=<folder> keeps pictures)
const fs = require('node:fs'), path = require('node:path'), http = require('node:http');
const { serveStatic } = require('../../appsail/static');
const { start, wait } = require('./chrome');

const SITE = process.env.WALK_SITE ? path.resolve(process.env.WALK_SITE) : path.join(__dirname, '../../../short-link/site');
const shots = process.env.WALK_SHOTS ? path.resolve(process.env.WALK_SHOTS) : '';
const TOKEN = { operator: 'a'.repeat(64), moderator: 'b'.repeat(64), presenter: 'c'.repeat(64) };
const INVITED = 'ada@example.com';
const failures = [];
let checked = 0, browser;
const world = {};
const reset = (more) => Object.assign(world, { state: 'live', slow: 0, again: 0, sent: [] }, more);

// The stand-in for Catalyst: its button signs `__who` in and comes back the way `__shape` says.
const FORM = `;(() => { let S; Object.defineProperty(window, 'GreenroomSignin', { configurable: true, get: () => S, set: (v) => { S = v;
  v.loadSdk = async () => ({ auth: { signOut: (to) => { document.cookie = 'who=; path=/; max-age=0'; location.replace(to); location.reload(); }, signIn: (id, config) => {
    const b = document.createElement('button'); b.type = 'button'; b.className = 'quiet'; b.id = 'zoho'; b.textContent = 'Continue with Zoho';
    b.onclick = () => {
      fetch('/api/walk/signed', { method: 'POST', body: JSON.stringify({ to: config.service_url }) }).then(() => {
        document.cookie = 'who=' + (localStorage.getItem('__who') || '${INVITED}') + '; path=/';
        const shape = localStorage.getItem('__shape') || 'kept';
        const [base, q] = config.service_url.split('?next=');
        const once = q === undefined ? base : base + '?next=' + decodeURIComponent(q);
        if (shape.startsWith('newtab')) sessionStorage.clear();
        location.href = shape === 'kept' ? config.service_url : shape.endsWith('once') ? once
          : shape === 'app' ? '/app/' : shape === 'rooms' ? '/rooms/' : shape === 'root' ? '/' : '/app/index.html';
      });
    };
    document.getElementById(id).append(b); } } }); } }); })();`;
// Every page the person passed through, by path.
// `home`: Your rooms (its tabs) was drawn on the way.
const TRAIL = `;(() => { const add = (w) => { const t = JSON.parse(localStorage.getItem('__trail') || '[]'); t.push(w); localStorage.setItem('__trail', JSON.stringify(t)); }; add(location.pathname);
  if (location.pathname === '/rooms/') new MutationObserver((m, o) => { if (document.querySelector('#app header')) { add('home'); o.disconnect(); } }).observe(document, { childList: true, subtree: true }); })();`;

async function service() {
  const server = http.createServer((req, res) => {
    const url = new URL(req.url, 'http://x'), p = url.pathname;
    if (!p.startsWith('/api/')) return serveStatic(req, res, url, SITE, { roomsFront: true });
    const who = decodeURIComponent((/(?:^|; )who=([^;]*)/.exec(req.headers.cookie || '') || [])[1] || '');
    const say = (status, body) => { res.writeHead(status, { 'content-type': 'application/json' }); res.end(JSON.stringify(body)); };
    let data = ''; req.on('data', (c) => (data += c)); req.on('end', () => {
      if (p === '/api/walk/signed') { world.sent.push(JSON.parse(data).to); return say(200, {}); }
      if (p === '/api/account/me') {
        if (who && world.slow > 0) { world.slow--; return say(200, { signedIn: false }); }
        return say(200, who ? { signedIn: true, userId: '1', email: who, name: who.split('@')[0] } : { signedIn: false });
      }
      let m = /^\/api\/invite\/([0-9a-f]{64})(\/join)?$/.exec(p);
      const role = m && Object.keys(TOKEN).find((r) => TOKEN[r] === m[1]);
      const seat = (r) => (r === 'presenter' ? { presenterCode: '483920', presenterToken: 't', role: r, path: '/present/' } : { code: '483920', id: 'k1', cohostToken: 't', role: r, invite: '7', session: '3', signedIn: true });
      if (m && role && !m[2]) return say(200, { state: world.state, title: 'Optics', plannedAt: 0, ownerName: 'Grace', role, emailHint: 'a***@example.com' });
      if (m && role) {
        if (!who) return say(401, { error: 'Sign in first.' });
        if (world.state !== 'live') return say(409, { state: world.state, error: 'This session has not started yet.' });
        if (who !== INVITED) return say(403, { code: 'wrong_email', emailHint: 'a***@example.com' });
        return say(200, seat(role));
      }
      if (p === '/api/invites/7/join') {
        if (!who) return say(401, { error: 'Sign in first.' });
        if (world.again > 0) { world.again--; return say(401, { error: 'Sign in first.' }); }
        return say(200, seat('operator'));
      }
      if (p === '/api/rooms/open') return say(who ? 200 : 401, { open: [] });
      say(404, {});
    });
  });
  await new Promise((r) => server.listen(0, '127.0.0.1', r));
  return { at: 'http://127.0.0.1:' + server.address().port, stop: () => { server.closeAllConnections(); server.close(); } };
}

const DEST = { operator: '/rooms/control/#i=7', moderator: '/rooms/control/#i=7', presenter: '/present/' };
const link = (role, room = true) => '/join/#i=' + TOKEN[role] + (room ? '&room=1' : '');

async function open(s, name, url, shape, size, who) {
  return browser.open(name, s.at + url, Object.assign({ init: `;if (!localStorage.getItem('__shape')) { localStorage.setItem('__shape', '${shape}'); localStorage.setItem('__who', '${who || INVITED}'); }` + TRAIL + FORM }, size));
}
const where = (p) => p.ev('location.pathname + location.search.replace(/[0-9a-f]{64}/, "…") + location.hash.replace(/[0-9a-f]{64}/, "…")');
const words = async (p) => String(await p.ev('document.body.innerText')).replace(/\s+/g, ' ').slice(0, 160);
async function need(p, code, what, sec = 10) {
  checked += 1;
  if (await p.until(code, sec)) return true;
  failures.push(p.name + ': ' + what + ' | at ' + await where(p) + ' | ' + await words(p));
  return false;
}
const press = (p, q, what) => need(p, `(() => { const e = document.querySelector(${JSON.stringify(q)}); if (!e) return false; e.click(); return true; })()`, what);
// From the join page's own "Sign in to join" through the form.
async function signIn(p) {
  if (!await need(p, `!!document.querySelector('.join-page a.btn')`, 'asked to sign in')) return false;
  await press(p, '.join-page a.btn', 'Sign in to join');
  if (!await need(p, `!!document.querySelector('#zoho')`, 'the form')) return false;
  await p.ev(`localStorage.setItem('__trail', '[]')`);
  return press(p, '#zoho', 'the provider button');
}
const arrives = (p, to, what) => need(p, `location.pathname + location.hash === ${JSON.stringify(to)}`, what);
async function straight(p) {
  const trail = JSON.parse(await p.ev(`localStorage.getItem('__trail')`) || '[]');
  checked += 1;
  const bad = trail.filter((t) => t === 'home' || t === '/app/signin/');
  if (bad.length) failures.push(p.name + ': passed through ' + trail.join(' > '));
}

async function walk(s, tag, size) {
  for (const shape of ['kept', 'once', 'dropped', 'app', 'rooms', 'root', 'newtab', 'newtab-once', 'slow']) {
    for (const role of shape === 'kept' || shape === 'once' ? ['operator', 'moderator', 'presenter'] : ['operator', 'presenter']) {
      reset();
      const p = await open(s, `${shape} ${role} ${tag}`, link(role), shape === 'slow' ? 'kept' : shape, size);
      if (shape === 'slow') world.slow = 3;
      if (await signIn(p)) { await arrives(p, DEST[role], 'ends in the room'); await straight(p); }
      checked += 1;
      if (world.sent.some((u) => /[0-9a-f]{64}|%23i/.test(u))) failures.push(p.name + ': the invite went to the sign-in service');
      await p.close();
    }
  }
  // Everyday Greenroom's invite (no room=1).
  for (const shape of ['kept', 'once', 'dropped', 'newtab']) {
    reset();
    const p = await open(s, `everyday ${shape} ${tag}`, link('operator', false), shape, size);
    if (await signIn(p)) await arrives(p, '/cohost/', 'ends on the crew page');
    await p.close();
  }
  // Already signed in.
  for (const role of ['operator', 'presenter']) {
    reset();
    const p = await browser.open(`signed ${role} ${tag}`, s.at + link(role), Object.assign({ init: `;document.cookie = 'who=${INVITED}; path=/';` + FORM }, size));
    await arrives(p, DEST[role], 'straight in');
    await p.close();
  }
  // Not open yet when they come back: they wait, and go in by themselves.
  {
    reset();
    const p = await open(s, `not open ${tag}`, link('operator'), 'once', size);
    if (await need(p, `!!document.querySelector('.join-page a.btn')`, 'asked to sign in')) {
      world.state = 'planned';
      await press(p, '.join-page a.btn', 'Sign in to join');
      await press(p, '#zoho', 'the provider button');
      await need(p, `/Not started yet/.test(document.body.innerText)`, 'waiting');
      world.state = 'live';
      await need(p, `location.pathname + location.hash === '/rooms/control/#i=7'`, 'goes in by itself', 25);
    }
    await p.close();
  }
  // The wrong account, then the right one.
  for (const shape of ['kept', 'once', 'root']) {
    reset();
    const p = await open(s, `wrong ${shape} ${tag}`, link('operator'), shape, size, 'raj@example.com');
    if (await signIn(p) && await need(p, `/This invite is for/.test(document.body.innerText)`, 'told whose it is')) {
      await p.ev(`localStorage.setItem('__who', '${INVITED}')`);
      await press(p, '.join-page button.btn.primary', 'Sign out');
      if (await signIn(p)) await arrives(p, DEST.operator, 'the right one goes in');
    }
    await p.close();
  }
  // A helper already in, whose seat needs signing in again.
  for (const shape of ['kept', 'once', 'dropped', 'root']) {
    reset();
    const p = await browser.open(`seat again ${shape} ${tag}`, s.at + '/rooms/control/#i=7', Object.assign({ init: `;if (!localStorage.getItem('__shape')) localStorage.setItem('__shape', '${shape}');` + FORM }, size));
    if (await need(p, `!!document.querySelector('#zoho')`, 'asked to sign in')) {
      await press(p, '#zoho', 'sign in');
      await arrives(p, '/rooms/control/#i=7', 'back in the room');
    }
    await p.close();
  }
}

(async () => {
  if (shots) fs.mkdirSync(shots, { recursive: true });
  browser = await start(() => null);
  const s = await service();
  try { await walk(s, 'laptop', { w: 1280, h: 800 }); } finally { s.stop(); await browser.stop(); }
  failures.push(...browser.errors.map((e) => 'thrown: ' + e));
  console.log(checked + ' checks, ' + failures.length + ' failed');
  for (const f of failures) console.log('  ' + f);
  process.exit(failures.length ? 1 : 0);
})();
