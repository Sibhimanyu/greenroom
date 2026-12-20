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
const DIRS = ['app', 'app/signin', 'app/link', 'app/session', 'app/sessions', 'app/shared', 'app/account', 'app/planned', 'app/scheduled', 'app/deleted', 'ask', 'cohost', 'home', 'hop', 'join', 'present', 'shared'];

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
// Extra response headers for a file (a path from resolve(), no leading slash).
function extraHeaders(file) {
  return typeof file === 'string' && file.startsWith('app/') ? { 'Content-Security-Policy': APP_CSP } : {};
}

function typeOf(file) {
  const m = /\.([a-z0-9]+)$/.exec(file);
  return (m && TYPES[m[1]]) || null;
}

function resolve(pathname) {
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

module.exports = { resolve, typeOf, extraHeaders, APP_CSP, TYPES, DIRS, CACHE_CONTROL };
