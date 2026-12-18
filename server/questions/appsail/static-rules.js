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
};

// The folders of the site (server/short-link/site/). A bare name that is one of these gets a trailing slash.
const DIRS = ['ask', 'cohost', 'home', 'hop', 'present', 'shared'];

// Pages are revalidated every time: the bootstraps add ?t= to their scripts anyway, and a 304 is cheap.
const CACHE_CONTROL = 'no-cache';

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

module.exports = { resolve, typeOf, TYPES, DIRS, CACHE_CONTROL };
