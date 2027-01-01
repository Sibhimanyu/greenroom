'use strict';
// Which file an address of Lab's app means. Greenroom's static.js (copied by ../build.sh) serves; these are Lab's folders and headers over
// Greenroom's rules (copied as greenroom-static-rules.js).
const Base = require('./greenroom-static-rules');

// A folder asked for without its slash is redirected to it.
const DIRS = ['app', 'app/signin', 'app/link', 'session', 'deleted', 'recordings', 'request', 'new', 'admin', 'live', 'upload-trial'];

function resolve(pathname) {
  if (DIRS.includes(String(pathname).slice(1))) return { redirect: pathname + '/', status: 301 };
  const r = Base.resolve(pathname);
  return r && r.redirect ? null : r;   // Greenroom's own redirects (audience codes, its folders) mean nothing here
}
// Every page signs people in, so every page has the account pages' policy, and none is listed.
const extraHeaders = (file) => (/\.html$/.test(String(file)) ? { 'Content-Security-Policy': Base.APP_CSP, 'X-Robots-Tag': 'noindex, nofollow' } : {});

module.exports = { ...Base, resolve, extraHeaders, DIRS };
