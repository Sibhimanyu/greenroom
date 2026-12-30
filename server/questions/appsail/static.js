'use strict';
// Serves the site (server/short-link/site/, copied to ./public by scripts/appsail-site.sh) from this app.
// Rules for which file an address means are in static-rules.js. GET and HEAD only; files are streamed.

const fs = require('node:fs');
const path = require('node:path');
const Rules = require('./static-rules');
const Light = require('./light-only');
const Named = require('./named');

const ROOT = path.join(__dirname, 'public');
const PAGE_HEADERS = { 'X-Content-Type-Options': 'nosniff', 'Referrer-Policy': 'no-referrer' };

function etagOf(st) { return '"' + st.size.toString(16) + '-' + Math.floor(st.mtimeMs).toString(16) + '"'; }

// A page's text as it is sent when only light is shown (light-only.js). Its size changes, so it is read whole.
function sendLight(req, res, file, status, headers) {
  fs.readFile(file, 'utf8', (e, s) => {
    if (e) return res.destroy();
    const body = Buffer.from(Light.text(s));
    res.writeHead(status, { ...headers, 'Content-Length': body.length });
    res.end(req.method === 'HEAD' ? undefined : body);
  });
}

function notFound(req, res, root, lightOnly) {
  const file = path.join(root, '404.html');
  fs.stat(file, (e, st) => {
    const headers = { ...PAGE_HEADERS, 'Cache-Control': 'no-store' };
    if (e || !st.isFile()) {
      res.writeHead(404, { ...headers, 'Content-Type': 'application/json' });
      return res.end(req.method === 'HEAD' ? undefined : JSON.stringify({ error: 'not found' }));
    }
    if (lightOnly) return sendLight(req, res, file, 404, { ...headers, 'Content-Type': Rules.TYPES.html });
    res.writeHead(404, { ...headers, 'Content-Type': Rules.TYPES.html, 'Content-Length': st.size });
    if (req.method === 'HEAD') return res.end();
    fs.createReadStream(file).on('error', () => res.destroy()).pipe(res);
  });
}

// Handles one request. `root` is only for tests.
function serveStatic(req, res, url, root = ROOT, { roomsFront = false, lightOnly = false } = {}) {
  if (req.method !== 'GET' && req.method !== 'HEAD') {
    res.writeHead(405, { 'Content-Type': 'application/json', Allow: 'GET, HEAD', 'Cache-Control': 'no-store' });
    return res.end(JSON.stringify({ error: 'method not allowed' }));
  }
  const r = Rules.resolve(url.pathname, roomsFront, url.search);
  if (!r) return notFound(req, res, root, lightOnly);
  if (r.redirect) {
    res.writeHead(r.status, { Location: r.keep ? r.redirect.replace(/(?=#|$)/, url.search) : r.redirect + (r.status === 301 ? url.search : ''), 'Cache-Control': 'no-store', 'Referrer-Policy': 'no-referrer' });
    return res.end();
  }
  const full = path.resolve(root, r.file);
  if (full !== root && !full.startsWith(root + path.sep)) return notFound(req, res, root, lightOnly);
  fs.stat(full, (e, st) => {
    if (e || !st.isFile()) return notFound(req, res, root, lightOnly);
    const light = lightOnly && Light.handles(r.file);
    const headersWith = (etag) => ({
      ...PAGE_HEADERS, 'Content-Type': r.type, 'Cache-Control': Rules.CACHE_CONTROL, ...Rules.extraHeaders(r.file), ETag: etag, 'Last-Modified': st.mtime.toUTCString(),
    });
    const inm = req.headers['if-none-match'];
    const known = (etag) => !!inm && inm.split(',').some((t) => t.trim() === etag || t.trim() === 'W/' + etag || t.trim() === '*');
    // A Rooms page, script or style, or a file asked by its name (named.js): the tag is what is sent, so that a publish which
    // leaves size and date alone still shows.
    const name = Named.asked(url.search);
    if (name || Named.rewritten(r.file)) {
      let body, hash;
      try { ({ body, hash } = Named.sent(root, r.file, lightOnly)); } catch (_) { return notFound(req, res, root, lightOnly); }
      const etag = '"' + hash + '"', headers = headersWith(etag), policy = headers['Content-Security-Policy'];
      try { if (policy) headers['Content-Security-Policy'] = Named.allowing(root, r.file, policy); } catch (_) { /* no watcher to allow */ }
      if (name) headers['Cache-Control'] = name === hash ? Named.YEAR : 'no-store';
      // An old name for a script or style: the new words would not fit the page that asks.
      if (name && name !== hash && /\.(js|css)$/.test(r.file)) {
        res.writeHead(409, { ...PAGE_HEADERS, 'Content-Type': Rules.TYPES.txt, 'Cache-Control': 'no-store' });
        return res.end();
      }
      if (known(etag)) { res.writeHead(304, headers); return res.end(); }
      res.writeHead(200, { ...headers, 'Content-Length': body.length });
      return res.end(req.method === 'HEAD' ? undefined : body);
    }
    // Its own tag: a browser that kept the dark copy asks and gets this one.
    const etag = light ? etagOf(st).replace(/"$/, '-light"') : etagOf(st);
    const headers = headersWith(etag);
    if (known(etag)) {
      res.writeHead(304, headers);
      return res.end();
    }
    if (light) return sendLight(req, res, full, 200, headers);
    res.writeHead(200, { ...headers, 'Content-Length': st.size });
    if (req.method === 'HEAD') return res.end();
    fs.createReadStream(full).on('error', () => res.destroy()).pipe(res);
  });
}

module.exports = { serveStatic, ROOT };
