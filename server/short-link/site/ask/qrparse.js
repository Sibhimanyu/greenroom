'use strict';
// Pure helpers for session codes. Loaded by the page (window.GRCode) and by the tests.
(function (root) {
  var OK = '23456789ABCDEFGHJKMNPQRSTUVWXYZ';
  var BAD = /[^23456789ABCDEFGHJKMNPQRSTUVWXYZ]/g;
  var SIX = /^[23456789ABCDEFGHJKMNPQRSTUVWXYZ]{6}$/;

  // Uppercase, keep only the unambiguous alphabet, at most six characters.
  function clean(s) { return String(s == null ? '' : s).toUpperCase().replace(BAD, '').slice(0, 6); }

  function asCode(s) {
    var c = String(s == null ? '' : s).trim().toUpperCase();
    return SIX.test(c) ? c : null;
  }

  // What a scanned or pasted QR holds -> a code, or null.
  // Accepts a bare code, or a URL on `host` (a host or a list of hosts; any host when omitted) shaped /<CODE>, /#CODE, /?c=CODE,
  // or on the page itself /ask/#CODE and /ask/?c=CODE.
  function parseQr(text, host) {
    var t = String(text == null ? '' : text).trim();
    if (!t || t.length > 2048) return null;
    var bare = asCode(t);
    if (bare) return bare;
    var u;
    try { u = new URL(t); } catch (e) { return null; }
    if (u.protocol !== 'https:' && u.protocol !== 'http:') return null;
    var hosts = host ? [].concat(host).map(function (h) { return String(h).toLowerCase(); }) : null;
    if (hosts && hosts.indexOf(u.host.toLowerCase()) < 0) return null;
    var m = u.pathname.match(/^\/([A-Za-z0-9]{6})\/?$/);
    return (m && asCode(m[1])) || asCode(u.hash.replace(/^#/, '')) || asCode(u.searchParams.get('c')) || null;
  }

  var api = { ALPHABET: OK, clean: clean, parseQr: parseQr };
  if (typeof module === 'object' && module.exports) module.exports = api; else root.GRCode = api;
})(typeof self !== 'undefined' ? self : this);
