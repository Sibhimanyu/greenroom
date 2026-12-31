'use strict';
// Which file a page address means (pure: no fs, no http). static.js does the serving.
//   resolve('/')            -> { file: 'index.html', type }
//   resolve('/present/')    -> { file: 'present/index.html', type }
//   resolve('/present')     -> { redirect: '/present/', status: 301 }   (a folder asked for without the slash)
//   resolve('/483920')      -> { redirect: '/ask/#483920', status: 302 } (the old audience links, also '/483920/')
//   anything else unknown, or a path that tries to leave the site folder -> null

const TYPES = {
  html: 'text/html; charset=utf-8',
  js: 'text/javascript; charset=utf-8',
  css: 'text/css; charset=utf-8',
  json: 'application/json; charset=utf-8',
  svg: 'image/svg+xml',
  png: 'image/png',
  webp: 'image/webp',
  jpg: 'image/jpeg',
  ico: 'image/x-icon',
  woff2: 'font/woff2',
  txt: 'text/plain; charset=utf-8',
  mp4: 'video/mp4',   // the localhost demo clip (site/app/demo-clip.mp4)
};

// The folders of the site (server/short-link/site/). A bare name that is one of these gets a trailing slash.
const DIRS = ['app', 'app/signin', 'app/link', 'app/session', 'app/sessions', 'app/shared', 'app/account', 'app/planned', 'app/scheduled', 'app/deleted', 'app/lab', 'app/lab/session', 'ask', 'cohost', 'feedback', 'go', 'home', 'hop', 'join', 'present', 'rooms', 'rooms/account', 'rooms/control', 'rooms/deleted', 'rooms/get', 'rooms/recording', 'rooms/setup', 'shared'];

// Pages are revalidated every time: the bootstraps add ?t= to their scripts anyway, and a 304 is cheap.
const CACHE_CONTROL = 'no-cache';

// The sign-in pages (/app/) run Catalyst's SDK and embed its form, so they are the one place with a Content-Security-Policy: scripts only
// from here, Catalyst's CDN and YouTube's player API (www.youtube.com/iframe_api, so a note can seek the video), images also from YouTube's thumbnails (i.ytimg.com), frames only from here and the Zoho / Catalyst account origins, no framing of these pages by anyone.
// Heresay (the Report button, heresay-sibhi.web.app): its script, its own API (/v1) and its pictures.
// (Styles allow inline because the SDK writes a style on its frame.) Other pages are unchanged.
const ACCOUNT_ORIGINS = ['https://*.zoho.com', 'https://*.zoho.in', 'https://*.zoho.eu', 'https://*.zoho.com.au', 'https://*.zoho.jp', 'https://*.zohoportal.com', 'https://*.zohoportal.in',
  'https://*.catalystserverless.com', 'https://*.catalystserverless.in', 'https://*.catalystappsail.com', 'https://*.catalystappsail.in'];
// Where Zoho keeps people's photos, one per data centre (shared/photos.js photoUrl).
const CONTACTS_ORIGINS = ['https://contacts.zoho.com', 'https://contacts.zoho.in', 'https://contacts.zoho.eu', 'https://contacts.zoho.com.au', 'https://contacts.zoho.jp', 'https://contacts.zoho.com.cn', 'https://contacts.zoho.sa', 'https://contacts.zohocloud.ca'];
const APP_CSP = [
  "default-src 'none'",
  "script-src 'self' https://static.zohocdn.com https://www.youtube.com https://heresay-sibhi.web.app",
  "style-src 'self' 'unsafe-inline' https://static.zohocdn.com",
  "img-src 'self' data: blob: https://static.zohocdn.com https://i.ytimg.com https://heresay-sibhi.web.app " + CONTACTS_ORIGINS.join(' '),   // people's photos (shared/photos.js)
  "font-src 'self' https://static.zohocdn.com",
  "media-src 'self'",   // the cloud copy plays through this server's own preview stream (packages.js), never straight from WorkDrive
  "connect-src 'self' https://heresay-sibhi.web.app https://api.github.com " + ACCOUNT_ORIGINS.join(' '),
  "frame-src 'self' https://www.youtube-nocookie.com https://www.youtube.com " + ACCOUNT_ORIGINS.join(' '),
  "form-action 'self' " + ACCOUNT_ORIGINS.join(' '),
  "base-uri 'none'",
  "frame-ancestors 'none'",
].join('; ');
// The host\u2019s and helpers\u2019 pages under /rooms/: the account pages\u2019 policy, and a video held in memory may play.
const HELPER_CSP = APP_CSP.replace("media-src 'self'", "media-src 'self' blob:");
// The rooms pages (/room/, /watch/, and a room's own link, /go/): everything from here, no inline script, framed by nobody, kept nowhere and not
// listed. /room/ frames the /ask/ page of this same site.
const ROOMS_CSP = [
  "default-src 'none'",
  "script-src 'self'",
  "style-src 'self'",
  "img-src 'self' data: blob:",   // pictures sent in the chat, held in the page's memory
  "font-src 'self'",
  "media-src 'self' blob:",
  "connect-src 'self'",
  "frame-src 'self'",
  "form-action 'self'",
  "base-uri 'none'",
  "frame-ancestors 'none'",
].join('; ');
// The files whose tag is made from their words (static.js).
const asksFirst = (file) => /^rooms\/.*\.(js|css)$/.test(file);
// Extra response headers for a file (a path from resolve(), no leading slash).
function extraHeaders(file) {
  if (typeof file !== 'string') return {};
  if (file.startsWith('app/')) return { 'Content-Security-Policy': APP_CSP };
  // The rooms web app (/rooms/) signs people in too, so the same policy, and not listed. Its pages are kept by nobody's cache.
  // Its scripts and styles (no person's data in them) are kept and asked about each time, so a publish shows at once; its font
  // is kept for a month.
  // The chat\u2019s pictures and videos are held in the page\u2019s memory and shown from blob: addresses.
  if (file.startsWith('rooms/')) return { 'Content-Security-Policy': HELPER_CSP, 'Cache-Control': asksFirst(file) ? 'no-cache' : file.endsWith('.woff2') ? 'public, max-age=2592000' : 'no-store', 'X-Robots-Tag': 'noindex, nofollow' };
  // The brand pictures never change under a name, so a browser keeps them for a month.
  // The page the call's chat links to (/feedback/): the account pages' policy, which lets Heresay's report run, and not listed.
  if (file.startsWith('feedback/')) return { 'Content-Security-Policy': APP_CSP, 'X-Robots-Tag': 'noindex, nofollow' };
  if (file.startsWith('shared/pictures/')) return { 'Cache-Control': 'public, max-age=2592000' };
  if (file.startsWith('room/') || file.startsWith('watch/') || file.startsWith('go/')) return { 'Content-Security-Policy': ROOMS_CSP, 'Cache-Control': 'no-store', 'X-Robots-Tag': 'noindex, nofollow' };
  return {};
}

function typeOf(file) {
  const m = /\.([a-z0-9]+)$/.exec(file);
  return (m && TYPES[m[1]]) || null;
}

// ROOMS_FRONT=1 (a test service): these addresses stay and show the Rooms page in their place. An old page is listed only
// once its Rooms page exists. Off, nothing here is read.
const FRONT = {
  'index.html': 'home/front.html',
  'app/index.html': 'rooms/land/index.html',   // and bare /app/: Catalyst brings sign-ins back here
  'app/signin/index.html': 'rooms/signin/index.html',
  'app/link/index.html': 'rooms/link/index.html',
  'join/index.html': 'join/front.html',          // the same page, waiting with the Rooms mark
};
// The signed-in pages of the older app are sent on, keeping what followed the address (the browser keeps the #part itself).
// A recording's own address (app/session/) is the older player. Only a sent Rooms recording (?…&room=1, the emailed link)
// shows the Rooms page there; that page goes back to /app/session/?id= for anything it cannot show (rooms/recording-rules.js).
const SENT = {
  'app/sessions/index.html': '/rooms/#recordings',
  'app/shared/index.html': '/rooms/#recordings',
  'app/scheduled/index.html': '/rooms/',
  'app/planned/index.html': '/rooms/',
  'app/account/index.html': '/rooms/account/',
  'app/deleted/index.html': '/rooms/deleted/',
};
function resolve(pathname, roomsFront = false, search = '') {
  const r = plain(pathname);
  if (!roomsFront || !r || !r.file) return r;
  if (SENT[r.file]) return { redirect: SENT[r.file], status: 302, keep: true };
  if (r.file === 'app/session/index.html' && /[?&]room=1(&|$)/.test(search)) return { file: 'rooms/recording/index.html', type: r.type };
  return FRONT[r.file] ? { file: FRONT[r.file], type: r.type } : r;
}

function plain(pathname) {
  if (typeof pathname !== 'string' || pathname[0] !== '/' || pathname.length > 512) return null;
  const old = /^\/([0-9]{6})\/?$/.exec(pathname);
  if (old) return { redirect: '/ask/#' + old[1], status: 302 };
  let p;
  try { p = decodeURIComponent(pathname); } catch (e) { return null; }
  if (p.indexOf('\0') >= 0 || p.indexOf('\\') >= 0) return null;
  const parts = p.slice(1).split('/');
  const dir = parts[parts.length - 1] === '';
  if (dir) parts.pop();
  // '..', '.', hidden files and empty segments ('//') are never served.
  for (const s of parts) if (s === '' || s[0] === '.') return null;
  if (dir) {
    const file = parts.concat('index.html').join('/');
    return { file, type: TYPES.html };
  }
  const file = parts.join('/');
  if (DIRS.indexOf(file) >= 0) return { redirect: '/' + file + '/', status: 301 };
  const type = typeOf(file);
  return type ? { file, type } : null;
}

module.exports = { resolve, typeOf, extraHeaders, asksFirst, APP_CSP, HELPER_CSP, ROOMS_CSP, TYPES, DIRS, CACHE_CONTROL };
