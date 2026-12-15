'use strict';
// Greenroom audience questions: one AppSail app (Node 20, node:http).
//   /            the audience page ("Enter the code")
//   /<CODE>      straight into that session (also /#CODE)
//   /api/questions/...  the JSON API (core.js), /api/questions/session/:code/stream is SSE
//   /api/stage/...      the presenter path: knock, admit, WebRTC signals (stage.js), link check (the presenter code is the questions code)
//   /m/...              mirrored sites for frame-refusing links (mirror.js), reached through /m/__enter
//   /health      health check
// Data lives in the Data Store; nothing here is the truth.

const http = require('node:http');
const fs = require('node:fs');
const path = require('node:path');
const { handle } = require('./core');
const { storeFor } = require('./store');
const { makeBus } = require('./bus');
const { makeLimits, clientIp } = require('./limits');
const { makeStage } = require('./stage');
const M = require('./mirror-rules');
const { serveMirror } = require('./mirror');

const PORT = process.env.X_ZOHO_CATALYST_LISTEN_PORT || 9000;
const bus = makeBus();
const limits = makeLimits();
const stage = makeStage();
const PUBLIC = path.join(__dirname, 'public');
const FILES = {
  '/': ['index.html', 'text/html; charset=utf-8'],
  '/page.js': ['page.js', 'text/javascript; charset=utf-8'],
  '/page.css': ['page.css', 'text/css; charset=utf-8'],
  '/qrparse.js': ['qrparse.js', 'text/javascript; charset=utf-8'],
  '/vendor/jsqr.js': ['vendor/jsqr.js', 'text/javascript; charset=utf-8'],
  '/logo.svg': ['logo.svg', 'image/svg+xml'],
  '/logo-dark.svg': ['logo-dark.svg', 'image/svg+xml'],
  '/mark.svg': ['mark.svg', 'image/svg+xml'],
  '/mark-dark.svg': ['mark-dark.svg', 'image/svg+xml'],
};
const CSP = "default-src 'none'; script-src 'self'; style-src 'self'; connect-src 'self'; img-src 'self' data:; media-src 'self' blob:; base-uri 'none'; form-action 'none'; frame-ancestors 'none'";

function cors(res) {
  res.setHeader('Access-Control-Allow-Origin', '*');
  res.setHeader('Access-Control-Allow-Methods', 'GET, POST, OPTIONS');
  res.setHeader('Access-Control-Allow-Headers', 'Content-Type, X-Host-Key, X-Presenter-Token, Last-Event-ID');
  res.setHeader('Access-Control-Max-Age', '600');
}

function readBody(req, limit = 10000) {
  return new Promise((resolve) => {
    let data = '', over = false;
    req.on('data', (c) => { if (over) return; data += c; if (data.length > limit) { over = true; data = ''; resolve(null); } });
    req.on('end', () => { try { resolve(data ? JSON.parse(data) : {}); } catch (e) { resolve(null); } });
    req.on('error', () => resolve(null));
  });
}

function json(res, status, body) {
  res.writeHead(status, { 'Content-Type': 'application/json', 'Cache-Control': 'no-store' });
  res.end(JSON.stringify(body));
}

async function api(req, res, url) {
  cors(res);
  if (req.method === 'OPTIONS') { res.writeHead(204); return res.end(); }
  const isStage = url.pathname === '/api/stage' || url.pathname.startsWith('/api/stage/');
  const body = req.method === 'POST' ? await readBody(req, isStage ? 48000 : 10000) : {};
  if (body === null) return json(res, 400, { error: 'bad request' });
  try {
    if (isStage) {
      const result = await stage.handle({
        method: req.method, path: url.pathname, headers: req.headers, query: Object.fromEntries(url.searchParams),
        body, store: storeFor(req), ip: clientIp(req), limits,
      });
      if (result.stream) {
        res.writeHead(200, {
          'Content-Type': 'text/event-stream', 'Cache-Control': 'no-store, no-transform',
          Connection: 'keep-alive', 'X-Accel-Buffering': 'no',
        });
        res.write('retry: 3000\n\n');
        if (!stage.subscribe(res, result.stream, { ip: clientIp(req) })) res.end();
        return;
      }
      return json(res, result.status, result.body);
    }
    const result = await handle({
      method: req.method, path: url.pathname, headers: req.headers,
      query: Object.fromEntries(url.searchParams), body, store: storeFor(req), notify: bus.notify, ip: clientIp(req), limits,
    });
    if (result.stream) {
      res.writeHead(200, {
        'Content-Type': 'text/event-stream', 'Cache-Control': 'no-store, no-transform',
        Connection: 'keep-alive', 'X-Accel-Buffering': 'no',
      });
      res.write('retry: 4000\n\n');
      if (!bus.subscribe(result.stream.code, res, { ip: clientIp(req), host: result.stream.host })) return res.end();
      return;
    }
    // Leaving Stage ends the visit: nobody stays allowed and no knock waits (S12.5).
    if (req.method === 'POST' && result.status === 200 && /^\/api\/questions\/session\/[^/]+\/close\/?$/.test(url.pathname)) {
      stage.closeRoom(decodeURIComponent(url.pathname.split('/')[4] || ''));
    }
    json(res, result.status, result.body);
  } catch (e) {
    console.error('api error', e && e.message ? e.message : String(e));
    json(res, 500, { error: 'internal error' });
  }
}

// /m/__enter?k=<key>&to=<path> trades the key for a cookie and lands the frame on the mirrored site; every other /m/ GET
// needs that cookie. The mirror is the one origin the presenter pasted (stage.js keeps it), never a host from the request.
function mirror(req, res, url) {
  const p = url.pathname;
  if (req.method !== 'GET' && req.method !== 'HEAD') return json(res, 405, { error: 'method not allowed' });
  if (p === M.MOUNT + '/__enter') {
    const key = url.searchParams.get('k');
    const to = M.enterTarget(url.searchParams.get('to'));
    if (!key || !stage.mirrorFor(key)) { res.writeHead(403, { 'Content-Type': 'text/plain' }); return res.end('This link is not valid.'); }
    if (to === null) { res.writeHead(400, { 'Content-Type': 'text/plain' }); return res.end('Bad address.'); }
    res.writeHead(302, { Location: M.MOUNT + to, 'Set-Cookie': M.setCookieValue(key), 'Cache-Control': 'no-store' });
    return res.end();
  }
  const m = stage.mirrorFor(M.cookieKey(req.headers.cookie));
  if (!m) { res.writeHead(403, { 'Content-Type': 'text/plain' }); return res.end('This link is not valid.'); }
  const rest = p.slice(M.MOUNT.length) || '/';
  return serveMirror(req, res, m.origin, rest, url.search);
}

const server = http.createServer((req, res) => {
  const url = new URL(req.url, 'http://localhost');
  const p = url.pathname;
  if (p === '/health') return json(res, 200, { status: 'ok' });
  if (p === '/api' || p.startsWith('/api/')) return api(req, res, url);
  if (p === M.MOUNT || p.startsWith(M.MOUNT + '/')) return mirror(req, res, url);
  if (req.method !== 'GET' && req.method !== 'HEAD') return json(res, 405, { error: 'method not allowed' });
  // "/" and "/K7P2QM" are the page; the page reads the code from the path.
  const key = FILES[p] ? p : (/^\/[A-Za-z0-9]{6}\/?$/.test(p) ? '/' : null);
  if (!key) return json(res, 404, { error: 'not found' });
  const [file, type] = FILES[key];
  fs.readFile(path.join(PUBLIC, file), (err, data) => {
    if (err) return json(res, 500, { error: 'internal error' });
    res.writeHead(200, {
      'Content-Type': type, 'Cache-Control': 'no-cache', 'Content-Security-Policy': CSP,
      'X-Content-Type-Options': 'nosniff', 'Referrer-Policy': 'no-referrer',
    });
    res.end(req.method === 'HEAD' ? undefined : data);
  });
});

process.on('SIGTERM', () => server.close(() => process.exit(0)));
server.listen(PORT, () => console.log(`questions listening on ${PORT}`));
