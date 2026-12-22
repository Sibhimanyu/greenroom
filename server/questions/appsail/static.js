'use strict';
// Serves the site (server/short-link/site/, copied to ./public by scripts/appsail-site.sh) from this app.
// Rules for which file an address means are in static-rules.js. GET and HEAD only; files are streamed.

const fs = require('node:fs');
const path = require('node:path');
const Rules = require('./static-rules');

const ROOT = path.join(__dirname, 'public');
const PAGE_HEADERS = { 'X-Content-Type-Options': 'nosniff', 'Referrer-Policy': 'no-referrer' };

function etagOf(st) { return '"' + st.size.toString(16) + '-' + Math.floor(st.mtimeMs).toString(16) + '"'; }

function notFound(req, res, root) {
  const file = path.join(root, '404.html');
  fs.stat(file, (e, st) => {
    const headers = { ...PAGE_HEADERS, 'Cache-Control': 'no-store' };
    if (e || !st.isFile()) {
      res.writeHead(404, { ...headers, 'Content-Type': 'application/json' });
      return res.end(req.method === 'HEAD' ? undefined : JSON.stringify({ error: 'not found' }));
    }
    res.writeHead(404, { ...headers, 'Content-Type': Rules.TYPES.html, 'Content-Length': st.size });
    if (req.method === 'HEAD') return res.end();
    fs.createReadStream(file).on('error', () => res.destroy()).pipe(res);
  });
}

// Handles one request. `root` is only for tests.
function serveStatic(req, res, url, root = ROOT) {
  if (req.method !== 'GET' && req.method !== 'HEAD') {
    res.writeHead(405, { 'Content-Type': 'application/json', Allow: 'GET, HEAD', 'Cache-Control': 'no-store' });
    return res.end(JSON.stringify({ error: 'method not allowed' }));
  }
  const r = Rules.resolve(url.pathname);
  if (!r) return notFound(req, res, root);
  if (r.redirect) {
    res.writeHead(r.status, { Location: r.redirect + (r.status === 301 ? url.search : ''), 'Cache-Control': 'no-store', 'Referrer-Policy': 'no-referrer' });
    return res.end();
  }
  const full = path.resolve(root, r.file);
  if (full !== root && !full.startsWith(root + path.sep)) return notFound(req, res, root);
  fs.stat(full, (e, st) => {
    if (e || !st.isFile()) return notFound(req, res, root);
    const etag = etagOf(st);
    const headers = {
      ...PAGE_HEADERS, ...Rules.extraHeaders(r.file), 'Content-Type': r.type, 'Cache-Control': Rules.CACHE_CONTROL, ETag: etag, 'Last-Modified': st.mtime.toUTCString(),
    };
    const inm = req.headers['if-none-match'];
    if (inm && inm.split(',').some((t) => t.trim() === etag || t.trim() === 'W/' + etag || t.trim() === '*')) {
      res.writeHead(304, headers);
      return res.end();
    }
    res.writeHead(200, { ...headers, 'Content-Length': st.size });
    if (req.method === 'HEAD') return res.end();
    fs.createReadStream(full).on('error', () => res.destroy()).pipe(res);
  });
}

module.exports = { serveStatic, ROOT };
