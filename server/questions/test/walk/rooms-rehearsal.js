'use strict';
// The service and the browser half of the rooms rehearsal (scripts/rooms-rehearsal.sh): the REAL service (fake Data Store, stand-in
// cloud SDK) and the REAL pages in headless Chrome. The Mac's half is Tests/RoomRehearsalTests.swift, which drives this over a
// control port. Only the Zoho sign-in form is pretend. Everything is 127.0.0.1; it runs inside the script's sandbox, which refuses
// anything else, and checks that refusal before it starts.
const fs = require('node:fs'), http = require('node:http'), net = require('node:net'), path = require('node:path'), Module = require('node:module');
const load = Module._load;
Module._load = function (request) {
  if (request === 'zcatalyst-sdk-node') return { initialize: () => { throw new Error('rehearsal: no Catalyst here'); } };
  return load.apply(this, arguments);
};
const { start } = require('./chrome');
const { makeFakeDatastore } = require('../fake-datastore');
const { makeTables } = require('../../appsail/tables');
const { makeStore } = require('../../appsail/store');
const { makeApp } = require('../../appsail/server-app');
const { makeAuth } = require('../../appsail/auth');
const { makeMemoryCache } = require('../../appsail/live-cache');
const { serveStatic } = require('../../appsail/static');

const SITE = path.join(__dirname, '../../../short-link/site');
const [portFile] = process.argv.slice(2);
const IDS = { 'ada@example.com': ['1001', 'Ada'], 'asha@example.com': ['2001', 'Asha Rao'], 'ravi@example.com': ['2002', 'Ravi'] };
const SIGNIN = `(() => { Object.defineProperty(window, 'GreenroomSignin', { configurable: true, set(v) {
  v.loadSdk = async () => ({ auth: { signIn(id) { document.getElementById(id).textContent = '(the Zoho sign-in form)'; } } });
  Object.defineProperty(window, 'GreenroomSignin', { value: v, writable: true }); } }); })();`;

// The sandbox first: a documentation address (RFC 5737, nobody's) must be refused by the system, not merely unanswered.
const outside = () => new Promise((resolve) => {
  const s = net.connect(9, '192.0.2.1');
  const t = setTimeout(() => { s.destroy(); resolve('no answer'); }, 2000);
  s.on('error', (e) => { clearTimeout(t); resolve(e.code); });
  s.on('connect', () => { clearTimeout(t); s.destroy(); resolve('connected'); });
});

(async () => {
  const got = await outside();
  if (got !== 'EPERM') throw new Error('not sandboxed: an outside address gave ' + got + ', not EPERM');

  const fake = makeFakeDatastore({});
  const store = makeStore(makeTables({ zcql: fake.zcql, ds: fake.ds, warn: () => {} }));
  // The shared cache outlives a restart, as Catalyst Cache does; what the instance holds does not.
  const inner = makeMemoryCache({}), cacheKeys = new Set();
  const liveCache = Object.fromEntries(Object.entries(inner).map(([k, v]) => [k, typeof v !== 'function' ? v : (...a) => { if (typeof a[0] === 'string') cacheKeys.add(a[0]); return v.apply(inner, a); }]));
  let app, server, port = 0, shared = false;
  const lookup = async (req) => {
    const e = req.headers['x-test-user'] || decodeURIComponent((/(?:^|; )who=([^;]+)/.exec(req.headers.cookie || '') || [])[1] || '');
    return IDS[e] ? { user_id: IDS[e][0], email_id: e, first_name: IDS[e][1] } : null;
  };
  const auth = makeAuth({ lookup, libFor: (req) => app.libFor(req) });
  const calls = [];   // what reached the service, for the report
  const serve = async () => {
    app = makeApp({ storeFor: () => store, auth, liveCache, env: { MAIL_FROM: '', MIN_MAC_VERSION: '0.0.0', ...(shared ? { LIVE_CACHE_SEGMENT: 'rehearsal' } : {}) } });
    server = http.createServer((req, res) => {
      const url = new URL(req.url, 'http://x');
      if (!url.pathname.startsWith('/api/')) return serveStatic(req, res, url, SITE);
      res.on('finish', () => calls.push(req.method + ' ' + url.pathname + ' ' + res.statusCode));
      app.handler(req, res);
    });
    await new Promise((r) => server.listen(port, '127.0.0.1', r));
    port = server.address().port;
  };
  const down = () => { app.stop(); server.closeAllConnections(); return new Promise((r) => server.close(r)); };
  await serve();
  const origin = 'http://127.0.0.1:' + port;

  const call = async (method, p, { headers = {}, body } = {}) => {
    const r = await fetch(origin + p, { method, headers: { 'content-type': 'application/json', ...headers }, body: body && JSON.stringify(body) });
    const j = await r.json().catch(() => ({}));
    if (r.status >= 300) throw new Error(method + ' ' + p + ' ' + r.status + ' ' + JSON.stringify(j));
    return j;
  };
  const dc = (await call('POST', '/api/account/link', { body: { name: 'A Mac' } })).deviceCode;
  await call('POST', `/api/account/link/${dc}/approve`, { headers: { 'x-test-user': 'ada@example.com', 'x-greenroom': '1' }, body: {} });
  const token = (await call('GET', `/api/account/link/${dc}`)).token;

  // No --no-sandbox choice here: Chrome's own sandbox cannot start inside the system one, which holds it instead.
  const browser = await start(() => null, { flags: ['--no-sandbox', '--disable-gpu', '--disable-component-update', '--disable-sync', '--no-pings'] });
  const pages = {};
  const words = async (page) => String(await page.ev('document.body.innerText')).replace(/\s+/g, ' ');
  const BUTTON = (text) => `[...document.querySelectorAll('button, a.button, a.primary, a.pill')].find((b) => !b.disabled && b.getBoundingClientRect().width && (b.textContent === ${JSON.stringify(text)} || b.getAttribute('data-key') === ${JSON.stringify(text)}))`;

  const commands = {
    setup: () => ({ origin, token }),
    open: async ({ page, path: p, phone, who }) => {
      pages[page] = await browser.open(page, origin + p, {
        ...(phone ? { w: 390, h: 844, mobile: true } : { w: 1280, h: 800 }), rewrite: false,
        init: SIGNIN + (who ? `document.cookie = 'who=${who}; path=/';` : ''),
      });
      return {};
    },
    close: async ({ page }) => { if (pages[page]) await pages[page].close(); delete pages[page]; return {}; },
    // Waits until the page's words match `re` (or `no` stops matching).
    see: async ({ page, re, no, sec = 10 }) => {
      const test = `/${re || no}/.test(document.body.innerText.replace(/\\s+/g, ' '))`;
      const ok = await pages[page].until(no ? `!${test}` : test, sec);
      return { ok, words: ok ? '' : (await words(pages[page])).slice(0, 400) };
    },
    // Presses a button by its words or its data-key, waiting for it to be there and on.
    press: async ({ page, text, sec = 10 }) => {
      const ok = await pages[page].until(`!!${BUTTON(text)}`, sec);
      if (ok) await pages[page].ev(`${BUTTON(text)}.click() || true`);
      return { ok, words: ok ? '' : (await words(pages[page])).slice(0, 400) };
    },
    eval: async ({ page, js }) => ({ value: (await pages[page].ev(js)) ?? null }),
    // Types into the chat box and presses Return.
    say: async ({ page, text }) => {
      const ok = await pages[page].until(`!!document.querySelector('[data-key="say"]:not(:disabled)')`, 10);
      if (ok) await pages[page].ev(`(() => { const i = document.querySelector('[data-key="say"]'); i.value = ${JSON.stringify(text)}; i.dispatchEvent(new Event('input')); i.dispatchEvent(new KeyboardEvent('keydown', { key: 'Enter' })); return true; })()`);
      return { ok };
    },
    // The same browser opening another address (a link with another code after the # is the same page to it).
    again: async ({ page, path: p }) => { await pages[page].ev(`(setTimeout(() => { location.assign(${JSON.stringify(p)}); location.reload(); }, 0), true)`); await new Promise((r) => setTimeout(r, 400)); return {}; },
    // How many rows of each kind the service holds for every room's ledger.
    store: () => ({ kinds: (fake.data.SessionEvent || []).reduce((n, r) => { n[r.kind] = (n[r.kind] || 0) + 1; return n; }, {}) }),
    // Where the service still has these words: table rows and the shared cache.
    holds: async ({ text }) => {
      const where = [];
      for (const [table, rows] of Object.entries(fake.data)) if (JSON.stringify(rows).includes(text)) where.push('table ' + table);
      for (const key of cacheKeys) if (String(JSON.stringify(await inner.get(key))).includes(text)) where.push('cache ' + key.split(':')[0]);
      return { where };
    },
    reset: async () => { for (const p of Object.keys(pages)) { await pages[p].close(); delete pages[p]; } return {}; },
    shot: async ({ page, file }) => { await pages[page].shot(file); return {}; },
    // `shared`: as more than one instance runs it, the room's state kept in the shared cache (the live service's way).
    restart: async (b) => { if (b && 'shared' in b) shared = b.shared; await down(); await serve(); return {}; },
    // Everything that was asked for, so the run can show nothing left this Mac.
    audit: async () => {
      const away = browser.seen.filter((u) => !u.startsWith(origin + '/') && !/^(data|blob|about):/.test(u));
      const probe = await pages[Object.keys(pages)[0]].ev(`fetch('http://192.0.2.1:9/').then(() => 'reached', () => 'refused')`);
      return { away, probe, errors: browser.errors, requests: browser.seen.length, calls: calls.length, refused: calls.filter((c) => / 4(26|00)$/.test(c)) };
    },
  };

  const control = http.createServer((req, res) => {
    let body = '';
    req.on('data', (c) => (body += c));
    req.on('end', async () => {
      try {
        const out = await commands[req.url.slice(1)](body ? JSON.parse(body) : {});
        res.writeHead(200, { 'content-type': 'application/json' }); res.end(JSON.stringify(out));
      } catch (e) { res.writeHead(500); res.end(String(e && e.stack || e)); }
    });
  });
  await new Promise((r) => control.listen(0, '127.0.0.1', r));
  fs.writeFileSync(portFile, 'http://127.0.0.1:' + control.address().port);

  const quit = async () => { await browser.stop(); await down(); control.closeAllConnections(); control.close(); process.exit(0); };
  process.on('SIGTERM', quit); process.on('SIGINT', quit);
})().catch((e) => { console.error(e.stack || e); process.exit(2); });
