'use strict';
// Greenroom audience questions: one AppSail app (Node 20, node:http).
//   /            the audience page ("Enter the code")
//   /<CODE>      straight into that session (also /#CODE)
//   /api/questions/...  the JSON API (core.js), /api/questions/session/:code/stream is SSE
//   /health      health check
// Data lives in the Data Store; nothing here is the truth.

const http = require('node:http');
const fs = require('node:fs');
const path = require('node:path');
const { handle } = require('./core');
const { storeFor } = require('./store');
const { makeBus } = require('./bus');
const { makeLimits, clientIp } = require('./limits');

const PORT = process.env.X_ZOHO_CATALYST_LISTEN_PORT || 9000;
const bus = makeBus();
const limits = makeLimits();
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
  res.setHeader('Access-Control-Allow-Headers', 'Content-Type, X-Host-Key');
  res.setHeader('Access-Control-Max-Age', '600');
}

function readBody(req) {
  return new Promise((resolve) => {
    let data = '';
    req.on('data', (c) => { data += c; if (data.length > 10000) req.destroy(); });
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
  const body = req.method === 'POST' ? await readBody(req) : {};
  if (body === null) return json(res, 400, { error: 'bad request' });
  try {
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
    json(res, result.status, result.body);
  } catch (e) {
    console.error('api error', e && e.message ? e.message : String(e));
    json(res, 500, { error: 'internal error' });
  }
}

const server = http.createServer((req, res) => {
  const url = new URL(req.url, 'http://localhost');
  const p = url.pathname;
  if (p === '/health') return json(res, 200, { status: 'ok' });
  if (p === '/api' || p.startsWith('/api/')) return api(req, res, url);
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
