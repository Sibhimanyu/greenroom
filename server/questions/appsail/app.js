'use strict';
// Greenroom audience questions: one AppSail app (Node 20, node:http).
//   /, /<CODE>   302 to the audience page on Slate: https://greenroom.onslate.in/ask/ (and /ask/#<CODE>)
//   /api/questions/...  the JSON API (core.js), /api/questions/session/:code/stream is SSE
//   /api/stage/...      the presenter path: knock, admit, WebRTC signals (stage.js), link check (the presenter code is the questions code)
//   /api/cohost/...     the co-host path: join with the session code, knock, state relay, actions, preview, uploads (cohost.js)
//   /m/...              mirrored sites for frame-refusing links (mirror.js), reached through /m/__enter
//   /health      health check
// Data lives in the Data Store; nothing here is the truth.

const http = require('node:http');
const { handle } = require('./core');
const { storeFor } = require('./store');
const { makeBus } = require('./bus');
const { makeViewCache } = require('./viewcache');
const { makeLimits, clientIp } = require('./limits');
const { makeStage } = require('./stage');
const M = require('./mirror-rules');
const { pageRedirect } = require('./page-link');
const { readBody, readRaw } = require('./body');
const { makeCohost, limitsFor: cohostLimits } = require('./cohost');
const { serveMirror } = require('./mirror');

const PORT = process.env.X_ZOHO_CATALYST_LISTEN_PORT || 9000;
const cache = makeViewCache();
const bus = makeBus({ payload: (code) => ({ v: cache.version(code) }) });
const limits = makeLimits();
const stage = makeStage();
const cohost = makeCohost();
// Allow-Origin * is deliberate: the audience page is on greenroom.onslate.in and the host/co-host/presenter pages call from
// there too. Do NOT also turn on Catalyst "Authorized Domains" for this app: the gateway would add its own
// Access-Control-Allow-Origin and browsers refuse a response that carries the header twice (catalyst-appsail reference,
// appsail-crossorigin.md). If that is ever wanted, delete this function first.
function cors(res) {
  res.setHeader('Access-Control-Allow-Origin', '*');
  res.setHeader('Access-Control-Allow-Methods', 'GET, POST, OPTIONS');
  res.setHeader('Access-Control-Allow-Headers', 'Content-Type, X-Host-Key, X-Presenter-Token, X-Cohost-Token, Last-Event-ID');
  res.setHeader('Access-Control-Max-Age', '600');
}

function json(res, status, body) {
  res.writeHead(status, { 'Content-Type': 'application/json', 'Cache-Control': 'no-store' });
  res.end(JSON.stringify(body));
}

async function api(req, res, url) {
  cors(res);
  if (req.method === 'OPTIONS') { res.writeHead(204); return res.end(); }
  const isStage = url.pathname === '/api/stage' || url.pathname.startsWith('/api/stage/');
  const isCohost = url.pathname === '/api/cohost' || url.pathname.startsWith('/api/cohost/');
  const lim = isCohost ? cohostLimits(req.method, url.pathname) : null;
  const rawBody = lim && lim.raw ? await readRaw(req, lim.raw) : null;
  const body = lim && lim.raw ? {} : req.method === 'POST' ? await readBody(req, isCohost ? lim.json : isStage ? 48000 : 10000) : {};
  if (body === null) return json(res, 400, { error: 'bad request' });
  try {
    if (isCohost) {
      const result = await cohost.handle({
        method: req.method, path: url.pathname, headers: req.headers, query: Object.fromEntries(url.searchParams),
        body, raw: rawBody, store: storeFor(req), ip: clientIp(req), limits,
      });
      if (result.stream) {
        res.writeHead(200, {
          'Content-Type': 'text/event-stream', 'Cache-Control': 'no-store, no-transform',
          Connection: 'keep-alive', 'X-Accel-Buffering': 'no',
        });
        res.write('retry: 3000\n\n');
        if (!cohost.subscribe(res, result.stream, { ip: clientIp(req) })) res.end();
        return;
      }
      if (result.raw) {
        res.writeHead(result.status, { 'Content-Type': result.contentType, 'Content-Length': result.raw.length, 'Cache-Control': 'no-store', ...(result.headers || {}) });
        return res.end(result.raw);
      }
      return json(res, result.status, result.body);
    }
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
      query: Object.fromEntries(url.searchParams), body, store: storeFor(req), notify: bus.notify, ip: clientIp(req), limits, cache,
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
      // {"reason":"rotated"} (the host made a New code) tells every co-host `bye rotated`; otherwise `bye closed`.
      const why = body && body.reason === 'rotated' ? 'rotated' : 'closed';
      // The stage and co-host rooms are keyed by the TEAM code, which the close answer carries.
      const team = result.body && result.body.teamCode;
      if (team) { stage.closeRoom(team, Date.now(), why); cohost.closeRoom(team, Date.now(), why); }
    }
    // New code: the rooms keep everyone who is in and learn the new way in (core.js answers {teamCode, previous}).
    if (req.method === 'POST' && result.status === 200 && /^\/api\/questions\/session\/[^/]+\/team-code\/?$/.test(url.pathname) && result.body && result.body.previous) {
      stage.rotate(result.body.previous, result.body.teamCode);
      cohost.rotate(result.body.previous, result.body.teamCode);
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
  // Old audience links: "/" and "/K7P2QM" (also "/K7P2QM/") now open the page on greenroom.onslate.in.
  if (req.method !== 'GET' && req.method !== 'HEAD') return json(res, 405, { error: 'method not allowed' });
  const to = pageRedirect(p);
  if (!to) return json(res, 404, { error: 'not found' });
  res.writeHead(302, { Location: to, 'Cache-Control': 'no-store', 'Referrer-Policy': 'no-referrer' });
  res.end();
});

process.on('SIGTERM', () => server.close(() => process.exit(0)));
server.listen(PORT, () => console.log(`questions listening on ${PORT}`));
