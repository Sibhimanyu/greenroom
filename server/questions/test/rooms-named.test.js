'use strict';
// Files named by what is in them (appsail/named.js): a second visit asks for nothing, and a publish never gives a page a mix.
const test = require('node:test');
const assert = require('node:assert/strict');
const crypto = require('node:crypto');
const fs = require('node:fs');
const http = require('node:http');
const os = require('node:os');
const path = require('node:path');
const vm = require('node:vm');
const { serveStatic } = require('../appsail/static');

const SITE = path.join(__dirname, '..', '..', 'short-link', 'site');
const YEAR = 'public, max-age=31536000, immutable';
const nameOf = (body) => crypto.createHash('sha1').update(body).digest('hex').slice(0, 12);

async function serving(root, opts, fn) {
  const srv = http.createServer((req, res) => serveStatic(req, res, new URL(req.url, 'http://x'), root, opts));
  await new Promise((r) => srv.listen(0, '127.0.0.1', r));
  const get = (p, headers = {}) => new Promise((ok, bad) => {
    const r = http.request({ host: '127.0.0.1', port: srv.address().port, path: p, headers }, (res) => {
      const parts = [];
      res.on('data', (c) => parts.push(c));
      res.on('end', () => { const bytes = Buffer.concat(parts); ok({ status: res.statusCode, headers: res.headers, bytes, body: bytes.toString('utf8') }); });
    });
    r.on('error', bad); r.end();
  });
  try { await fn(get); } finally { srv.closeAllConnections(); srv.close(); }
}

// A small site of our own, so that a publish can be played.
async function withSite(fn, opts = {}) {
  const root = fs.realpathSync(fs.mkdtempSync(path.join(os.tmpdir(), 'named-')));
  const put = (file, words) => { fs.mkdirSync(path.dirname(path.join(root, file)), { recursive: true }); fs.writeFileSync(path.join(root, file), words); };
  put.root = root;
  put('rooms/index.html', '<script src="/rooms/guard.js"></script><link rel="icon" href="/favicon.svg?v=2"><link rel="stylesheet" href="/rooms/look.css"><script src="/rooms/a.js" defer></script><a href="/rooms/setup/">x</a><img src="/nowhere.png">');
  put('rooms/look.css', '@font-face { src: url("/rooms/f.woff2"); }');
  put('rooms/f.woff2', 'font one');
  put('rooms/guard.js', 'guard one');
  put('rooms/a.js', 'fetch("/rooms/list.json")');
  put('rooms/list.json', '[1]');
  put('favicon.svg', '<svg/>');
  put('ask/index.html', '<script src="/ask/q.js"></script>');
  put('ask/q.js', 'q');
  try { await serving(root, opts, (get) => fn(get, put)); } finally { fs.rmSync(root, { recursive: true, force: true }); }
}

const refs = (text) => [...text.matchAll(/(?:src|href)="([^"]+)"|url\("([^"]+)"\)|fetch\("([^"]+)"\)/g)].map((m) => m[1] || m[2] || m[3]);
const refTo = (text, file) => refs(text).find((r) => r.split('?')[0] === file);

test('named: a page names its files by what is sent, and those names are kept for a year', () => withSite(async (get) => {
  const page = await get('/rooms/');
  assert.equal(page.headers['cache-control'], 'no-store');
  for (const file of ['/favicon.svg', '/rooms/look.css', '/rooms/a.js']) {
    const ref = refTo(page.body, file), got = await get(ref);
    assert.equal(ref, file + '?v=' + nameOf(got.bytes), file);
    assert.equal(got.status, 200);
    assert.equal(got.headers['cache-control'], YEAR, file);
  }
  // the watcher is written into the page, and it alone is allowed to run from inside it
  assert.ok(page.body.startsWith('<script>guard one</script>'));
  assert.ok(page.headers['content-security-policy'].includes("script-src 'self' 'sha256-" + crypto.createHash('sha256').update('guard one').digest('base64') + "'"));
  assert.ok(!page.headers['content-security-policy'].includes("'unsafe-inline' https://static.zohocdn.com https://www"));
  // inside a style and a script too
  const css = await get(refTo(page.body, '/rooms/look.css')), js = await get(refTo(page.body, '/rooms/a.js'));
  assert.equal((await get(refTo(css.body, '/rooms/f.woff2'))).headers['cache-control'], YEAR);
  assert.equal((await get(refTo(js.body, '/rooms/list.json'))).headers['cache-control'], YEAR);
  assert.match(js.headers['content-security-policy'], /script-src 'self'/);
  assert.equal(js.headers['x-robots-tag'], 'noindex, nofollow');
  // what is not ours to name stays
  assert.equal(refTo(page.body, '/nowhere.png'), '/nowhere.png');
  assert.equal(refTo(page.body, '/rooms/setup/'), '/rooms/setup/');
}));

test('named: after a publish no page is ever given a mix of old and new', () => withSite(async (get, put) => {
  const old = await get('/rooms/');
  const oldJs = refTo(old.body, '/rooms/a.js'), oldList = refTo((await get(oldJs)).body, '/rooms/list.json');
  const oldFont = refTo((await get(refTo(old.body, '/rooms/look.css'))).body, '/rooms/f.woff2');
  put('rooms/a.js', 'second("/rooms/list.json")');
  put('rooms/guard.js', 'guard two');
  put('rooms/f.woff2', 'font two');
  put('rooms/list.json', '[2]');
  // the old page's script: refused, never the new words under the old name
  const stale = await get(oldJs);
  assert.equal(stale.status, 409);
  assert.equal(stale.headers['cache-control'], 'no-store');
  assert.ok(!stale.body.includes('second'));
  // a page that is open goes on: its data, font and pictures are answered, and never kept under the old name
  for (const ref of [oldList, oldFont]) {
    const got = await get(ref);
    assert.equal(got.status, 200, ref);
    assert.equal(got.headers['cache-control'], 'no-store', ref);
  }
  // the one that loads the page again came inside the page, so it cannot be refused
  assert.ok(old.body.startsWith('<script>guard one</script>'));
  // the new page names the new files
  const fresh = await get('/rooms/');
  assert.notEqual(refTo(fresh.body, '/rooms/a.js'), oldJs);
  assert.equal((await get(refTo(fresh.body, '/rooms/a.js'))).headers['cache-control'], YEAR);
}));

test('named: a script is renamed when only a file it names has changed', () => withSite(async (get, put) => {
  const before = refTo((await get('/rooms/')).body, '/rooms/a.js');
  put('rooms/list.json', '[1,2]');
  assert.notEqual(refTo((await get('/rooms/')).body, '/rooms/a.js'), before);
}));

test('named: the page is a 304 until anything it names changes', () => withSite(async (get, put) => {
  const first = await get('/rooms/');
  assert.equal((await get('/rooms/', { 'If-None-Match': first.headers.etag })).status, 304);
  put('rooms/f.woff2', 'font two');
  assert.equal((await get('/rooms/', { 'If-None-Match': first.headers.etag })).status, 200);
}));

test('named: the older pages are answered as before', () => withSite(async (get) => {
  const page = await get('/ask/');
  assert.equal(page.body, '<script src="/ask/q.js"></script>');
  assert.equal(page.headers['cache-control'], 'no-cache');
  for (const p of ['/ask/q.js', '/ask/q.js?t=123', '/favicon.svg?v=2', '/favicon.svg']) {
    const got = await get(p);
    assert.deepEqual([got.status, got.headers['cache-control']], [200, 'no-cache'], p);
  }
}));

test('named: light only is named by what is sent', async () => {
  await withSite(async (get, put) => {
    put('rooms/look.css', '@media (prefers-color-scheme: dark) { a { color: red; } }');
    const ref = refTo((await get('/rooms/')).body, '/rooms/look.css'), css = await get(ref);
    assert.equal(ref, '/rooms/look.css?v=' + nameOf(css.bytes));
    assert.ok(!css.body.includes('prefers-color-scheme: dark'));
  }, { lightOnly: true });
});

// The real pages.
const PAGES = ['/rooms/', '/rooms/setup/', '/rooms/control/', '/rooms/helper/', '/rooms/recording/', '/rooms/account/', '/rooms/deleted/', '/rooms/get/', '/rooms/land/', '/rooms/link/', '/rooms/signin/', '/'];

test('named: every Rooms page: nothing unnamed, nothing asked twice over, scripts deferred, the watcher first', () => serving(SITE, { roomsFront: true, lightOnly: true }, async (get) => {
  const watcher = '<script>' + fs.readFileSync(path.join(SITE, 'rooms', 'guard.js'), 'utf8') + '</script>';
  for (const at of PAGES) {
    const page = await get(at);
    assert.equal(page.status, 200, at);
    const head = page.body.replace(watcher, '<watcher>');
    assert.ok(head.indexOf('<watcher>') >= 0 && head.indexOf('<watcher>') < head.indexOf('rel="stylesheet"'), at + ': the watcher is before the styles');
    const policy = page.headers['content-security-policy'];
    if (policy) assert.match(policy, /script-src 'self' 'sha256-/, at);
    const local = [...head.matchAll(/<(?:script|link|img)\b[^>]*?(?:src|href)="(\/[^"]+)"/g)].map((m) => m[1]);
    for (const ref of local) {
      assert.match(ref, /\?v=[0-9a-f]{12}$/, at + ' ' + ref);
      const got = await get(ref);
      assert.equal(got.headers['cache-control'], YEAR, at + ' ' + ref);
      if (ref.includes('.css')) assert.ok(!got.body.includes('@import'), at + ': a style inside a style waits for the first one');
    }
    for (const [tag] of head.matchAll(/<script\b[^>]*>/g)) assert.match(tag, / defer[ >]/, at + ' ' + tag);
    // the font is not asked for ahead: measured, it held the first paint back, and the words show without it
    assert.ok(!head.includes('rel="preload"'), at);
  }
}));

test('named: the front page asks for its code rules at once, not after its script has run', () => serving(SITE, { roomsFront: true }, async (get) => {
  const page = (await get('/')).body;
  for (const file of ['/home/rules.js', '/shared/api.js', '/shared/flow.js', '/shared/enter.js', '/rooms/code.js'])
    assert.ok(page.includes('<script src="' + file + '?v='), file);
}));

test('named: the watcher loads the page again when a file of it is refused, and gives up', () => {
  const words = fs.readFileSync(path.join(SITE, 'rooms', 'guard.js'), 'utf8');
  const kept = new Map();
  let reloads = 0;
  const open = () => {   // one load of the page
    let heard = null;
    const sandbox = {
      addEventListener: (type, fn, capture) => { assert.deepEqual([type, capture], ['error', true]); heard = fn; },
      location: { reload: () => { reloads++; } }, setTimeout: (fn) => fn(), Date,
      sessionStorage: { getItem: (k) => kept.get(k) || null, setItem: (k, v) => kept.set(k, v) },
    };
    vm.runInNewContext(words, sandbox);
    return (target) => heard({ target });
  };
  const script = { tagName: 'SCRIPT', src: 'https://x/rooms/a.js?v=0123456789ab' };
  const style = { tagName: 'LINK', rel: 'stylesheet', href: 'https://x/rooms/look.css?v=0123456789ab' };
  let fail = open();
  fail({ tagName: 'IMG', src: 'https://x/a.jpg?v=0123456789ab' });
  fail({ tagName: 'SCRIPT', src: 'https://elsewhere/sdk/v1.js' });
  assert.equal(reloads, 0);
  fail(script); fail(style);
  assert.equal(reloads, 1, 'once for one load of the page');
  for (let i = 0; i < 6; i++) open()(script);
  assert.equal(reloads, 3, 'not for ever');
});

// The pictures were most of a first visit. The Rooms pages draw the lighter copy; the older pages keep the file they had.
test('named: Rooms pages draw the light copy of every picture, each with its room kept for it', () => {
  const folder = path.join(SITE, 'shared', 'pictures');
  for (const jpg of fs.readdirSync(folder).filter((f) => f.endsWith('.jpg'))) {
    const webp = path.join(folder, jpg.replace(/jpg$/, 'webp'));
    assert.ok(fs.existsSync(webp), jpg);
    assert.ok(fs.statSync(webp).size < fs.statSync(path.join(folder, jpg)).size / 2, jpg + ' is under half');
  }
  const rooms = path.join(SITE, 'rooms');
  const files = fs.readdirSync(rooms, { recursive: true }).filter((f) => /\.(js|html|css)$/.test(f)).map((f) => path.join(rooms, f)).concat(path.join(SITE, 'home', 'front.html'));
  for (const file of files) {
    const words = fs.readFileSync(file, 'utf8');
    assert.ok(!/shared\/pictures\/[^\n]{0,60}\.jpg/.test(words), path.relative(SITE, file));
    for (const [tag] of words.matchAll(/<img\b[^>]*>/g)) assert.match(tag, /width="\d+" height="\d+"/, path.relative(SITE, file) + ' ' + tag);
  }
});

// One process serves these and carries everyone's live streams: a file is read and hashed once, not for every ask.
test('named: an unchanged file is not read again, and a changed one still shows', () => withSite(async (get, put) => {
  const first = await get('/rooms/');
  await get(refTo(first.body, '/rooms/a.js'));
  const read = fs.readFileSync;
  let reads = 0;
  fs.readFileSync = (...args) => { reads++; return read(...args); };
  try {
    for (let i = 0; i < 3; i++) {
      assert.equal((await get('/rooms/')).body, first.body);
      await get(refTo(first.body, '/rooms/a.js'));
    }
  } finally { fs.readFileSync = read; }
  assert.equal(reads, 0);
  // the same size and the same date, other words, two files down: page -> script -> list
  const list = path.join(put.root, 'rooms', 'list.json'), was = fs.statSync(list);
  put('rooms/list.json', '[9]');
  fs.utimesSync(list, was.atime, was.mtime);
  const after = await get('/rooms/');
  assert.notEqual(refTo(after.body, '/rooms/a.js'), refTo(first.body, '/rooms/a.js'));
  // the watcher inside the page, and what the policy allows
  put('rooms/guard.js', 'guard two');
  const later = await get('/rooms/');
  assert.ok(later.body.startsWith('<script>guard two</script>'));
  assert.ok(later.headers['content-security-policy'].includes(crypto.createHash('sha256').update('guard two').digest('base64')));
  // a file that was not there when the page was first made
  put('nowhere.png', 'now it is');
  assert.match(refTo((await get('/rooms/')).body, '/nowhere.png'), /\?v=[0-9a-f]{12}$/);
}));
