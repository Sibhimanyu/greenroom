'use strict';
const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const http = require('node:http');
const { resolve, typeOf, CACHE_CONTROL } = require('../appsail/static-rules.js');
const { serveStatic } = require('../appsail/static.js');

const HTML = 'text/html; charset=utf-8';

test('addresses map to files', () => {
  assert.deepEqual(resolve('/'), { file: 'index.html', type: HTML });
  assert.deepEqual(resolve('/present/'), { file: 'present/index.html', type: HTML });
  assert.deepEqual(resolve('/ask/'), { file: 'ask/index.html', type: HTML });
  assert.deepEqual(resolve('/present/present.js'), { file: 'present/present.js', type: 'text/javascript; charset=utf-8' });
  assert.deepEqual(resolve('/site.css'), { file: 'site.css', type: 'text/css; charset=utf-8' });
  assert.deepEqual(resolve('/404.html'), { file: '404.html', type: HTML });
});

test('a folder without the slash is a 301 to the slash', () => {
  for (const d of ['ask', 'cohost', 'home', 'hop', 'join', 'present', 'shared', 'app/planned', 'app/scheduled']) assert.deepEqual(resolve('/' + d), { redirect: '/' + d + '/', status: 301 });
});

test('the old audience links are a 302 to /ask/#CODE', () => {
  assert.deepEqual(resolve('/483920'), { redirect: '/ask/#483920', status: 302 });
  assert.deepEqual(resolve('/483920/'), { redirect: '/ask/#483920', status: 302 });
  assert.equal(resolve('/48392'), null);
  assert.equal(resolve('/4839201'), null);
  assert.equal(resolve('/483920/x'), null);
});

test('unknown things are null', () => {
  for (const p of ['/nothing', '/m/x', '/health', '/ask/nope', '/x.exe', '/present/package', '/api/questions']) assert.equal(resolve(p), null, p);
});

test('traversal, encoded dots, backslashes, NUL and doubled slashes are refused', () => {
  for (const p of ['/../package.json', '/%2e%2e/package.json', '/%2E%2E/package.json', '/present/../../app.js', '/ask/%2e%2e/%2e%2e/x.js',
    '/..%5cpackage.json', '/a\\b.js', '/a%00.js', '/a\0.js', '//etc/passwd', '/present//present.js', '/.env', '/ask/.hidden.js', '/%2e/x.js', '/%zz', 'present/', '', null]) {
    assert.equal(resolve(p), null, String(p));
  }
});

test('content types and cache header', () => {
  const want = { html: HTML, js: 'text/javascript; charset=utf-8', css: 'text/css; charset=utf-8', json: 'application/json; charset=utf-8', svg: 'image/svg+xml', png: 'image/png', jpg: 'image/jpeg', ico: 'image/x-icon', woff2: 'font/woff2', txt: 'text/plain; charset=utf-8' };
  for (const [ext, type] of Object.entries(want)) assert.equal(typeOf('a/b.' + ext), type, ext);
  assert.equal(typeOf('a.exe'), null);
  assert.equal(CACHE_CONTROL, 'no-cache');
});

// The server side, against a temporary folder.
function withServer(fn) {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), 'gr-static-'));
  fs.mkdirSync(path.join(root, 'ask'));
  fs.writeFileSync(path.join(root, 'index.html'), '<h1>home</h1>');
  fs.writeFileSync(path.join(root, 'ask', 'index.html'), '<h1>ask</h1>');
  fs.writeFileSync(path.join(root, 'a.js'), 'x=1');
  const real = fs.realpathSync(root);
  const srv = http.createServer((req, res) => serveStatic(req, res, new URL(req.url, 'http://x'), real));
  return new Promise((resolveP, reject) => srv.listen(0, async () => {
    const port = srv.address().port;
    const get = (p, method = 'GET', headers = {}) => new Promise((ok, bad) => {
      const r = http.request({ port, path: p, method, headers }, (res) => { let d = ''; res.on('data', (c) => { d += c; }); res.on('end', () => ok({ status: res.statusCode, headers: res.headers, body: d })); });
      r.on('error', bad); r.end();
    });
    try { await fn(get, real); resolveP(); } catch (e) { reject(e); } finally { srv.close(); fs.rmSync(root, { recursive: true, force: true }); }
  }));
}

test('serving: files, headers, HEAD, 304, 404, 405', () => withServer(async (get, root) => {
  const r = await get('/ask/');
  assert.equal(r.status, 200); assert.equal(r.body, '<h1>ask</h1>');
  assert.equal(r.headers['content-type'], HTML); assert.equal(r.headers['cache-control'], 'no-cache');
  assert.equal(r.headers['x-content-type-options'], 'nosniff'); assert.equal(r.headers['referrer-policy'], 'no-referrer');
  assert.ok(r.headers.etag);
  const again = await get('/ask/', 'GET', { 'If-None-Match': r.headers.etag });
  assert.equal(again.status, 304); assert.equal(again.body, '');
  assert.equal((await get('/ask/', 'GET', { 'If-None-Match': '"other"' })).status, 200);
  const h = await get('/a.js', 'HEAD'); assert.equal(h.status, 200); assert.equal(h.body, ''); assert.equal(h.headers['content-length'], '3');
  assert.equal((await get('/ask')).status, 301);
  assert.equal((await get('/483920')).headers.location, '/ask/#483920');
  const nf = await get('/nope.js'); assert.equal(nf.status, 404); assert.equal(JSON.parse(nf.body).error, 'not found');
  fs.writeFileSync(path.join(root, '404.html'), '<h1>lost</h1>');
  const nf2 = await get('/nope.js'); assert.equal(nf2.status, 404); assert.equal(nf2.body, '<h1>lost</h1>'); assert.equal(nf2.headers['content-type'], HTML);
  assert.equal((await get('/a.js', 'POST')).status, 405);
  assert.equal((await get('/../package.json')).status, 404);
}));

// A publish may leave a file's size and date as they were: a room page's script is judged by what is in it.
test('serving: a room script is a 304 until its words change, whatever its size and date say', () => withServer(async (get, root) => {
  fs.mkdirSync(path.join(root, 'rooms'));
  const file = path.join(root, 'rooms', 'a.js'), at = new Date(0);
  const write = (words) => { fs.writeFileSync(file, words); fs.utimesSync(file, at, at); };
  write('x=1');
  const first = await get('/rooms/a.js');
  assert.equal(first.headers['cache-control'], 'no-cache');
  const same = await get('/rooms/a.js', 'GET', { 'If-None-Match': first.headers.etag });
  assert.deepEqual([same.status, same.body], [304, '']);
  assert.equal((await get('/rooms/a.js', 'GET', { 'If-None-Match': 'W/' + first.headers.etag })).status, 304);
  write('x=2');
  const changed = await get('/rooms/a.js', 'GET', { 'If-None-Match': first.headers.etag });
  assert.deepEqual([changed.status, changed.body], [200, 'x=2']);
}));
