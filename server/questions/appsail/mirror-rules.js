'use strict';
// Pure decisions for pasted links and mirrored sites (docs/specs/stage-mode.md S3.2, S8.4, S8.12, moved
// from the Mac to this app by docs/specs/stage-webrtc.md). Ports PresenterLinkRules.swift,
// PresenterSignInRules, PresenterFrameRules and PresenterNetworkRules. No I/O: the probing and the
// streaming are in mirror.js. The mirror is served under MOUNT on this app's own origin.

const net = require('node:net');

const MOUNT = '/m';
const COOKIE_NAME = 'gr_mirror';
const MIRROR_MAX_BYTES = 300 * 1024 * 1024;   // S8.5
const REWRITE_MAX_BYTES = 8 * 1024 * 1024;    // HTML/CSS bigger than this is passed through unchanged
const LOOK_BYTES = 400000;                    // S8.12: the first 400 KB of a player's page, then dropped
const PRESENTER_ORIGIN = 'https://greenroom.onslate.in';

// ---------- hosts and addresses (S8.4)

// A host name that is refused outright: empty, localhost, *.local, *.localhost, *.internal, any IP literal in
// any spelling (dotted, 0x7f.1, 2130706433, IPv6), or a name without a dot.
function isBlockedHost(host) {
  let h = String(host || '').toLowerCase().replace(/^\[|\]$/g, '');
  while (h.endsWith('.')) h = h.slice(0, -1);
  if (!h) return true;
  if (h === 'localhost' || h.endsWith('.localhost') || h.endsWith('.local') || h.endsWith('.internal')) return true;
  if (h.includes(':')) return true;
  if (net.isIP(h)) return true;
  const last = h.split('.').pop();
  if (/^[0-9]+$/.test(last) || /^0x[0-9a-f]*$/i.test(last)) return true;   // an IPv4 in any spelling: a TLD is never numeric
  if (!h.includes('.')) return true;
  return false;
}

function blockedV4(b) {
  if (b.length !== 4) return true;
  const [a, c, d] = b;
  if (a === 0 || a === 10 || a === 127) return true;
  if (a === 100 && c >= 64 && c <= 127) return true;
  if (a === 169 && c === 254) return true;
  if (a === 172 && c >= 16 && c <= 31) return true;
  if (a === 192 && c === 168) return true;
  if (a === 192 && c === 0 && d === 0) return true;
  if (a === 198 && (c === 18 || c === 19)) return true;
  if (a >= 224) return true;
  return false;
}

function v6Bytes(text) {
  // Expand an IPv6 text address to 16 bytes (handles :: and a trailing dotted quad). null when malformed.
  let t = text.toLowerCase().split('%')[0];
  const dotted = t.match(/(\d+\.\d+\.\d+\.\d+)$/);
  if (dotted) {
    const q = dotted[1].split('.').map(Number);
    if (q.some((n) => n > 255)) return null;
    t = t.slice(0, -dotted[1].length) + ((q[0] << 8) | q[1]).toString(16) + ':' + ((q[2] << 8) | q[3]).toString(16);
  }
  const halves = t.split('::');
  if (halves.length > 2) return null;
  const head = halves[0] ? halves[0].split(':') : [];
  const tail = halves.length === 2 && halves[1] ? halves[1].split(':') : [];
  const fill = halves.length === 2 ? 8 - head.length - tail.length : 0;
  if (fill < 0 || (halves.length === 1 && head.length !== 8)) return null;
  const groups = head.concat(Array(halves.length === 2 ? fill : 0).fill('0'), tail);
  if (groups.length !== 8) return null;
  const out = [];
  for (const g of groups) {
    if (!/^[0-9a-f]{1,4}$/.test(g)) return null;
    const n = parseInt(g, 16); out.push(n >> 8, n & 255);
  }
  return out;
}

// A resolved address we must not talk to. Text that is not an address is blocked.
function isBlockedAddress(text) {
  const v = net.isIP(String(text));
  if (v === 4) return blockedV4(String(text).split('.').map(Number));
  if (v === 6) {
    const b = v6Bytes(String(text));
    if (!b) return true;
    const z = (from, to) => b.slice(from, to).every((x) => x === 0);
    if (z(0, 16)) return true;                                   // ::
    if (z(0, 15) && b[15] === 1) return true;                    // ::1
    if (z(0, 10) && b[10] === 0xff && b[11] === 0xff) return blockedV4(b.slice(12));   // ::ffff:a.b.c.d
    if (z(0, 12)) return true;                                   // ::a.b.c.d
    if (b[0] === 0 && b[1] === 0x64 && b[2] === 0xff && b[3] === 0x9b && z(4, 12)) return blockedV4(b.slice(12));   // 64:ff9b::/96
    if ((b[0] & 0xfe) === 0xfc) return true;                     // fc00::/7
    if (b[0] === 0xfe && (b[1] & 0xc0) === 0x80) return true;    // fe80::/10
    if (b[0] === 0xff) return true;                              // multicast
    if (b[0] === 0x20 && b[1] === 0x02) return blockedV4(b.slice(2, 6));   // 2002::/16 6to4 carries an IPv4
    if (b[0] === 0x20 && b[1] === 0x01 && b[2] === 0x0d && b[3] === 0xb8) return true;   // documentation
    return false;
  }
  return true;
}

const isWebURL = (u) => (u.protocol === 'http:' || u.protocol === 'https:') && !!u.hostname;
const bareHost = (h) => String(h || '').toLowerCase().replace(/^www\./, '');
const hostsMatch = (a, b) => !!a && !!b && bareHost(a) === bareHost(b);
// A redirect may be followed only to a web address on the same host (www. forgiven).
const mayFollowRedirect = (from, to) => isWebURL(to) && hostsMatch(from.hostname, to.hostname);

// ---------- which link opens as what (S3.2)

const GENERIC_REFUSAL = 'If this site refuses to show here, stop and upload a PDF of your slides instead.';
const ZOHO_REFUSAL = 'In Zoho Show, use Share \u2192 Publish \u2192 Embed and paste that link.';
const GOOGLE_EMBED_TAIL = '?start=false&loop=false&delayms=60000';

// -> { url, original, site, hint } or null. site: googleSlides | zohoShow | zohoEmbed | powerPoint | other
function normalizeLink(text) {
  let s = String(text == null ? '' : text).trim();
  if (!s || /\s/.test(s)) return null;
  if (!/^[a-z][a-z0-9+.-]*:/i.test(s)) s = 'https://' + s;
  let u;
  try { u = new URL(s); } catch (_) { return null; }
  if (!isWebURL(u)) return null;
  const host = u.hostname.toLowerCase();
  if (!host.includes('.')) return null;
  const original = u.toString();
  if (host === 'docs.google.com') {
    const parts = u.pathname.split('/').filter(Boolean);
    if (parts.length >= 3 && parts[0] === 'presentation' && parts[1] === 'd') {
      const isPub = parts[2] === 'e' && parts.length >= 4;
      const id = isPub ? parts[3] : parts[2];
      if (/^[A-Za-z0-9_-]+$/.test(id) && id !== 'e') {
        const slide = (u.hash.match(/slide=id\.([A-Za-z0-9_.-]+)/) || [])[1];
        const url = 'https://docs.google.com/presentation/d/' + (isPub ? 'e/' : '') + id + '/embed' + GOOGLE_EMBED_TAIL + (slide ? '&slide=id.' + slide : '');
        return { url, original, site: 'googleSlides', hint: GENERIC_REFUSAL };
      }
    }
  }
  if (host.startsWith('show.zoho.')) {
    const embed = u.pathname.includes('/show/publish/') || u.pathname.includes('/show/embed/');
    return { url: original, original, site: embed ? 'zohoEmbed' : 'zohoShow', hint: embed ? GENERIC_REFUSAL : ZOHO_REFUSAL };
  }
  if (host === 'onedrive.live.com' || host === '1drv.ms' || host.endsWith('.sharepoint.com') || host.endsWith('.officeapps.live.com')) {
    return { url: original, original, site: 'powerPoint', hint: GENERIC_REFUSAL };
  }
  return { url: original, original, site: 'other', hint: GENERIC_REFUSAL };
}

// ---------- the sign-in look (S8.12)

const SIGN_IN_REASON = { googleSlides: 'google-private', zohoShow: 'zoho-private', zohoEmbed: 'zoho-private', powerPoint: 'powerpoint-private' };
const signInReason = (site) => SIGN_IN_REASON[site] || null;

function mayFollowLook(site, host) {
  const h = String(host).toLowerCase();
  switch (site) {
    case 'googleSlides': return h === 'docs.google.com' || h === 'accounts.google.com';
    case 'zohoShow': case 'zohoEmbed': return h.startsWith('show.zoho.') || h.startsWith('accounts.zoho.');
    case 'powerPoint':
      return h === '1drv.ms' || h === 'onedrive.live.com' || h === 'login.live.com' || h === 'login.microsoftonline.com'
        || h.endsWith('.sharepoint.com') || h.endsWith('.officeapps.live.com');
    default: return false;
  }
}

function isSignInHost(site, host, path) {
  const h = String(host).toLowerCase(), p = String(path).toLowerCase();
  switch (site) {
    case 'googleSlides': return h === 'accounts.google.com' || p.includes('servicelogin') || p.includes('/signin');
    case 'zohoShow': case 'zohoEmbed': return h.startsWith('accounts.zoho.') || p.includes('/signin');
    case 'powerPoint': return h === 'login.live.com' || h === 'login.microsoftonline.com' || h === 'account.live.com';
    default: return false;
  }
}

function googleBodyBlocked(body) {
  const b = String(body).replace(/\u2019/g, "'").toLowerCase();
  return ["can't access your google account", "we can't access this content", 'accounts.google.com/servicelogin', 'sign in - google accounts', 'you need access'].some((m) => b.includes(m));
}

// -> { open: true } | { blocked: reason }. A look with no clear answer (error, 429, 5xx) is open.
function signInVerdict({ site, status, finalHost, finalPath, body }) {
  const reason = signInReason(site);
  if (!reason) return { open: true };
  if (isSignInHost(site, finalHost, finalPath)) return { blocked: reason };
  if (status === 401 || status === 403) return { blocked: reason };
  if (site === 'googleSlides' && status === 404) return { blocked: reason };
  if (site === 'googleSlides' && status === 200 && googleBodyBlocked(body)) return { blocked: reason };
  return { open: true };
}

// ---------- can the browser frame it, or is it mirrored (S3.2)

function framingAllowed(xFrameOptions, csp, parentOrigin = PRESENTER_ORIGIN) {
  const xfo = String(xFrameOptions || '').trim().toLowerCase();
  if (xfo && (xfo.includes('deny') || xfo.includes('sameorigin') || xfo.includes('allow-from'))) return false;
  if (csp == null || csp === '') return true;
  for (const policy of String(csp).split(',')) {
    for (const directive of policy.split(';')) {
      const tokens = directive.trim().split(/[ \t]+/).filter(Boolean).map((t) => t.toLowerCase());
      if (tokens[0] !== 'frame-ancestors') continue;
      const sources = tokens.slice(1);
      if (sources.includes("'none'")) return false;
      const open = sources.some((x) => x === '*' || x === 'https:' || x === 'http:' || (parentOrigin && x === parentOrigin.toLowerCase()));
      if (!open) return false;
    }
  }
  return true;
}
// Plain http cannot be framed by our https page (mixed content), so it is mirrored.
function frameMode(url, xFrameOptions, csp, parentOrigin) {
  if (url.protocol !== 'https:') return 'mirror';
  return framingAllowed(xFrameOptions, csp, parentOrigin) ? 'direct' : 'mirror';
}

// ---------- mirror addresses

// Where `enter` sends the frame (a path with query/fragment on this origin), or null.
function enterTarget(to) {
  if (to == null || to === '') return '/';
  const s = String(to);
  if (!s.startsWith('/') || s.startsWith('//') || s.includes('\\') || s.includes('://') || /[\u0000-\u001f\u007f]/.test(s)) return null;
  return s;
}
function mirrorTarget(finalUrl, pastedUrl) {
  let out = finalUrl.pathname || '/';
  if (finalUrl.search) out += finalUrl.search;
  if (pastedUrl && pastedUrl.hash && pastedUrl.hash.length > 1) out += pastedUrl.hash;
  return out;
}
function enterPathAndQuery(key, to) {
  return `${MOUNT}/__enter?k=${encodeURIComponent(key)}&to=${encodeURIComponent(to)}`;
}
function setCookieValue(key) {
  return `${COOKIE_NAME}=${key}; Path=${MOUNT}; HttpOnly; Secure; SameSite=None; Max-Age=86400`;
}
function cookieKey(header) {
  if (!header) return null;
  for (const part of String(header).split(';')) {
    const i = part.indexOf('=');
    if (i > 0 && part.slice(0, i).trim() === COOKIE_NAME) return part.slice(i + 1).trim();
  }
  return null;
}

// Only an origin is kept for the session.
function originOf(url) {
  if (!isWebURL(url)) return null;
  return new URL(url.origin);
}

// The upstream address for a mirror request: always the session's origin, never a host taken from the request.
// `rawPath` is the request path with MOUNT removed (starts with '/'), `rawSearch` includes '?' or is ''.
function upstreamURL(origin, rawPath, rawSearch = '') {
  if (typeof rawPath !== 'string' || !rawPath.startsWith('/') || rawPath.startsWith('//')) return null;
  let decoded;
  try { decoded = decodeURIComponent(rawPath); } catch (_) { return null; }
  if (/[\u0000-\u001f\u007f\\]/.test(decoded) || decoded.includes('://') || decoded.split('/').includes('..')) return null;
  if (/[\u0000-\u001f\u007f]/.test(rawSearch)) return null;
  let u;
  try { u = new URL(origin.origin + rawPath + rawSearch); } catch (_) { return null; }
  if (u.protocol !== origin.protocol || u.host.toLowerCase() !== origin.host.toLowerCase()) return null;
  u.hash = '';
  return u;
}

// A mirrored site's Location as an address on this app (under MOUNT), or null when it leaves the site.
function rewriteLocation(location, origin) {
  const loc = String(location || '');
  if (!loc || /[\u0000-\u001f\u007f]/.test(loc)) return null;
  if (loc.startsWith('/') && !loc.startsWith('//')) return MOUNT + loc;
  if (loc.startsWith('#') || loc.startsWith('?')) return loc;
  let u;
  try { u = new URL(loc.startsWith('//') ? origin.protocol + loc : loc, origin); } catch (_) { return null; }
  if (!isWebURL(u) || !hostsMatch(u.hostname, origin.hostname)) return null;
  return MOUNT + u.pathname + u.search + u.hash;
}

// ---------- rewriting root-relative URLs under the mount

const isRootRel = (v) => v.startsWith('/') && !v.startsWith('//') && !v.startsWith(MOUNT + '/') && v !== MOUNT;
function rewriteRef(v, origin) {
  const t = v.trim();
  if (isRootRel(t)) return MOUNT + t;
  if (t.startsWith('//') || /^https?:\/\//i.test(t)) {
    try {
      const u = new URL(t.startsWith('//') ? origin.protocol + t : t);
      if (hostsMatch(u.hostname, origin.hostname) && u.protocol === origin.protocol) return MOUNT + (u.pathname || '/') + u.search + u.hash;
    } catch (_) { /* leave it */ }
  }
  return v;
}

// url(/x), url("/x"), url('/x'), @import "/x"
function rewriteCss(text, origin) {
  return String(text)
    .replace(/url\(\s*(["']?)([^"')\s][^"')]*)\1\s*\)/gi, (m, q, v) => { const r = rewriteRef(v, origin); return r === v ? m : `url(${q}${r}${q})`; })
    .replace(/@import\s+(["'])([^"']+)\1/gi, (m, q, v) => { const r = rewriteRef(v, origin); return r === v ? m : `@import ${q}${r}${q}`; });
}

const ATTRS = 'href|src|action|poster|formaction|data|background|longdesc|cite';
function rewriteHtml(text, origin) {
  let out = String(text).replace(new RegExp(`(\\s(?:${ATTRS})\\s*=\\s*)(["'])([^"']*)\\2`, 'gi'), (m, pre, q, v) => {
    const r = rewriteRef(v, origin); return r === v ? m : `${pre}${q}${r}${q}`;
  });
  out = out.replace(/(\ssrcset\s*=\s*)(["'])([^"']*)\2/gi, (m, pre, q, v) => {
    const r = v.split(',').map((item) => {
      const t = item.trim(); const i = t.search(/\s/);
      const url = i < 0 ? t : t.slice(0, i); const rest = i < 0 ? '' : t.slice(i);
      return rewriteRef(url, origin) + rest;
    }).join(', ');
    return `${pre}${q}${r}${q}`;
  });
  // unquoted attribute values (href=/x)
  out = out.replace(new RegExp(`(\\s(?:${ATTRS})\\s*=\\s*)(/[^\\s"'>]*)`, 'gi'), (m, pre, v) => { const r = rewriteRef(v, origin); return r === v ? m : pre + r; });
  return rewriteCss(out, origin);
}

function contentKind(contentType) {
  const t = String(contentType || '').toLowerCase();
  if (t.startsWith('text/html') || t.startsWith('application/xhtml')) return 'html';
  if (t.startsWith('text/css')) return 'css';
  return null;
}

// AppSail's gateway adds X-Frame-Options: DENY to every answer; a CSP frame-ancestors supersedes it in browsers, so
// the presenter page (and only it) may frame the mirror. This is the only CSP a mirrored answer carries.
const FRAME_POLICY = 'frame-ancestors ' + PRESENTER_ORIGIN;

// Headers worth sending on to the browser. Anything that forbids framing, sets cookies or pins transport is dropped.
const KEEP_HEADERS = ['content-type', 'content-range', 'accept-ranges', 'etag', 'last-modified', 'content-language', 'content-disposition'];
function responseHeaders(upstream, { dropLength = false } = {}) {
  const out = {};
  for (const k of KEEP_HEADERS) if (upstream[k] != null) out[k] = upstream[k];
  if (!dropLength && upstream['content-length'] != null) out['content-length'] = upstream['content-length'];
  out['cache-control'] = 'private, max-age=60';   // behind a cookie: never shared
  out.vary = 'Cookie';
  out['content-security-policy'] = FRAME_POLICY;
  out['x-content-type-options'] = 'nosniff';
  out['referrer-policy'] = 'no-referrer';
  return out;
}

module.exports = {
  MOUNT, COOKIE_NAME, FRAME_POLICY, MIRROR_MAX_BYTES, REWRITE_MAX_BYTES, LOOK_BYTES, PRESENTER_ORIGIN,
  isBlockedHost, isBlockedAddress, isWebURL, hostsMatch, mayFollowRedirect,
  normalizeLink, signInReason, mayFollowLook, googleBodyBlocked, signInVerdict,
  framingAllowed, frameMode, enterTarget, mirrorTarget, enterPathAndQuery, setCookieValue, cookieKey, originOf,
  upstreamURL, rewriteLocation, rewriteRef, rewriteCss, rewriteHtml, contentKind, responseHeaders,
};
