'use strict';
// Network side of pasted links and mirrored sites (rules are in mirror-rules.js). Public hosts only: names
// are refused up front and every connection's DNS answer is checked inside the connect itself (so the
// address that was checked is the address used). No cookies go out, none come back.

const dns = require('node:dns');
const http = require('node:http');
const https = require('node:https');
const zlib = require('node:zlib');
const R = require('./mirror-rules');

const UA = 'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Safari/605.1.15';
const CHECK_MS = 15000;
const IDLE_MS = 30000;
const TOTAL_MS = 180000;
const MAX_CONCURRENT = 64;
let inFlight = 0;

// dns.lookup that refuses anything that resolves to a non-public address.
function safeLookup(hostname, options, cb) {
  if (typeof options === 'function') { cb = options; options = {}; }
  dns.lookup(hostname, { all: true, family: (options && options.family) || 0 }, (err, addrs) => {
    if (err) return cb(err);
    if (!addrs.length || addrs.some((a) => R.isBlockedAddress(a.address))) {
      const e = new Error('not a public address'); e.code = 'EBLOCKED'; return cb(e);
    }
    if (options && options.all) return cb(null, addrs);
    cb(null, addrs[0].address, addrs[0].family);
  });
}

// One GET with no cookies and no redirects followed; resolves with the IncomingMessage (body unread).
function get(url, headers = {}, { timeoutMs = CHECK_MS } = {}) {
  return new Promise((resolve, reject) => {
    if (!R.isWebURL(url) || R.isBlockedHost(url.hostname)) { const e = new Error('not a public website'); e.code = 'EBLOCKED'; return reject(e); }
    const lib = url.protocol === 'https:' ? https : http;
    const req = lib.request(url, {
      method: 'GET', lookup: safeLookup, timeout: timeoutMs, agent: false,
      headers: { 'user-agent': UA, accept: 'text/html,*/*', 'accept-encoding': 'identity', ...headers },
    }, resolve);
    req.on('timeout', () => req.destroy(Object.assign(new Error('timeout'), { code: 'ETIMEDOUT' })));
    req.on('error', reject);
    req.end();
  });
}

function readUpTo(res, max) {
  return new Promise((resolve) => {
    const chunks = []; let n = 0;
    const done = () => { res.destroy(); resolve(Buffer.concat(chunks)); };
    res.on('data', (c) => { chunks.push(c); n += c.length; if (n >= max) done(); });
    res.on('end', () => resolve(Buffer.concat(chunks)));
    res.on('error', () => resolve(Buffer.concat(chunks)));
    res.on('close', () => resolve(Buffer.concat(chunks)));
  });
}

// Follows redirects the rule allows; returns { res, url } for the last response, or { redirectedAway: host }.
async function follow(url, allow, headers) {
  let cur = url;
  for (let i = 0; i < 6; i++) {
    const res = await get(cur, headers);
    const s = res.statusCode;
    if (s >= 300 && s < 400 && res.headers.location) {
      res.resume();
      let next;
      try { next = new URL(res.headers.location, cur); } catch (_) { return { res: null, url: cur }; }
      if (!R.isWebURL(next) || !allow(cur, next)) return { redirectedAway: next.hostname };
      cur = next; continue;
    }
    return { res, url: cur };
  }
  return { res: null, url: cur };
}

// Answers for POST /api/stage/link. Never throws. Shapes (the Mac's, plus `origin` for a mirror):
//   { mode: 'invalid', error } | { mode: 'direct', src } | { mode: 'blocked', reason, src } | { mode: 'mirror', origin, target }
async function probeLink(text, parentOrigin) {
  const link = R.normalizeLink(text);
  if (!link) return { mode: 'invalid', error: 'That does not look like a link.' };
  const pasted = new URL(link.url);
  const reason = R.signInReason(link.site);
  if (reason) {
    try {
      const r = await follow(pasted, (from, to) => R.mayFollowLook(link.site, to.hostname), {});
      if (!r.res) return { mode: 'direct', src: link.url };
      const body = (await readUpTo(r.res, R.LOOK_BYTES)).toString('utf8');
      const v = R.signInVerdict({ site: link.site, status: r.res.statusCode, finalHost: r.url.hostname, finalPath: r.url.pathname, body });
      return v.blocked ? { mode: 'blocked', reason: v.blocked, src: link.url } : { mode: 'direct', src: link.url };
    } catch (_) { return { mode: 'direct', src: link.url }; }
  }
  if (link.site !== 'other') return { mode: 'direct', src: link.url };
  if (R.isBlockedHost(pasted.hostname)) {
    return { mode: 'invalid', error: 'Greenroom only shows public websites. For a file on your own network, upload it instead.' };
  }
  try {
    const r = await follow(pasted, R.mayFollowRedirect, {});
    if (r.redirectedAway) return { mode: 'invalid', error: `That link goes to another site (${r.redirectedAway}). Paste the address it ends on.` };
    if (!r.res) return { mode: 'direct', src: link.url };
    r.res.resume();
    const h = r.res.headers;
    const mode = R.frameMode(r.url, h['x-frame-options'], h['content-security-policy'], parentOrigin);
    if (mode === 'mirror') return { mode: 'mirror', origin: R.originOf(r.url).origin, target: R.mirrorTarget(r.url, pasted) };
    return { mode: 'direct', src: link.url };
  } catch (e) {
    if (e && e.code === 'EBLOCKED') return { mode: 'invalid', error: 'Greenroom only shows public websites. For a file on your own network, upload it instead.' };
    return { mode: 'direct', src: link.url };   // could not look: let the browser try
  }
}

function plain(res, status, text) {
  if (res.headersSent) { res.destroy(); return; }
  res.writeHead(status, { 'Content-Type': 'text/plain; charset=utf-8', 'Cache-Control': 'no-store', 'X-Content-Type-Options': 'nosniff', 'Content-Security-Policy': R.FRAME_POLICY });
  res.end(text);
}

function decoder(encoding) {
  switch (String(encoding || '').toLowerCase()) {
    case 'gzip': case 'x-gzip': return zlib.createGunzip();
    case 'deflate': return zlib.createInflate();
    case 'br': return zlib.createBrotliDecompress();
    default: return null;
  }
}

// GET <MOUNT>/<path> for a mirror whose origin is `origin` (a URL). `restPath` starts with '/'.
// A plain pass-through of that one origin: streamed (300 MB cap), framing headers dropped, no cookies,
// same-site redirects handed back rewritten, other redirects refused; HTML and CSS get root-relative URLs
// rewritten under the mount.
async function serveMirror(req, res, origin, restPath, rawSearch) {
  const url = R.upstreamURL(origin, restPath, rawSearch);
  if (!url) return plain(res, 404, 'Not found.');
  if (inFlight >= MAX_CONCURRENT) return plain(res, 503, 'Busy. Try again.');
  inFlight++;
  let upstream = null, finished = false;
  const done = () => { if (!finished) { finished = true; inFlight--; } };
  const timer = setTimeout(() => { if (upstream) upstream.destroy(); res.destroy(); }, TOTAL_MS);
  res.on('close', () => { clearTimeout(timer); if (upstream) upstream.destroy(); done(); });
  try {
    const headers = {};
    for (const h of ['accept', 'accept-language', 'user-agent', 'range']) if (req.headers[h]) headers[h] = req.headers[h];
    upstream = await get(url, headers, { timeoutMs: IDLE_MS });
    const s = upstream.statusCode, h = upstream.headers;
    if (s >= 300 && s < 400) {
      upstream.resume();
      const local = h.location ? R.rewriteLocation(h.location, origin) : null;
      if (!local) return plain(res, 502, 'That page sends you to another site, which Greenroom does not follow.');
      res.writeHead(s, { Location: local, 'Cache-Control': 'no-store' });
      return res.end();
    }
    const kind = R.contentKind(h['content-type']);
    const len = h['content-length'] != null ? Number(h['content-length']) : null;
    const enc = String(h['content-encoding'] || 'identity').toLowerCase();
    if (len != null && len > R.MIRROR_MAX_BYTES) { upstream.resume(); return plain(res, 413, 'That file is too big to show from here.'); }

    if (kind && s !== 206 && (len == null || len <= R.REWRITE_MAX_BYTES)) {
      let src = upstream;
      if (enc !== 'identity') { const d = decoder(enc); if (!d) { upstream.resume(); return plain(res, 502, 'Cannot read that page.'); } src = upstream.pipe(d); d.on('error', () => res.destroy()); }
      const chunks = []; let n = 0, over = false;
      src.on('data', (c) => { n += c.length; if (n > R.REWRITE_MAX_BYTES) { over = true; upstream.destroy(); } else chunks.push(c); });
      src.on('end', () => {
        if (over) return plain(res, 413, 'That page is too big to show from here.');
        const raw = Buffer.concat(chunks);
        const utf16 = raw.length > 1 && ((raw[0] === 0xff && raw[1] === 0xfe) || (raw[0] === 0xfe && raw[1] === 0xff));
        // latin1 round-trips every byte, and only ASCII is touched, so any ASCII-compatible charset survives.
        const text = raw.toString('latin1');
        const body = utf16 ? raw : Buffer.from(kind === 'html' ? R.rewriteHtml(text, origin) : R.rewriteCss(text, origin), 'latin1');
        const out = R.responseHeaders(h, { dropLength: true });
        delete out['content-range']; delete out['accept-ranges']; delete out.etag;
        out['content-length'] = String(body.length);
        res.writeHead(s, out); res.end(body);
      });
      src.on('error', () => { if (!res.headersSent) plain(res, 502, 'The site did not answer.'); else res.destroy(); });
      return;
    }

    const out = R.responseHeaders(h);
    if (h['content-encoding']) out['content-encoding'] = h['content-encoding'];
    res.writeHead(s, out);
    let sent = 0;
    upstream.on('data', (c) => {
      sent += c.length;
      if (sent > R.MIRROR_MAX_BYTES) { upstream.destroy(); res.destroy(); return; }
      if (!res.write(c)) { upstream.pause(); res.once('drain', () => upstream.resume()); }
    });
    upstream.on('end', () => res.end());
    upstream.on('error', () => res.destroy());
  } catch (e) {
    if (e && e.code === 'EBLOCKED') return plain(res, 403, 'That site cannot be shown from here.');
    plain(res, 502, 'The site did not answer.');
  }
}

module.exports = { probeLink, serveMirror, safeLookup };
