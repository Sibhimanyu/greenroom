'use strict';
// Where an old greenroom.onslate.in address now lives. Pure: no DOM, no network. The build (build.js) copies this
// function's source into every page and script of redirect-site, so keep it self-contained (no outside names but ORIGIN).
// Rules: same path, query and #hash; a trailing index.html is dropped; a bare /<6 digits> becomes /ask/#<code> (the old
// 404 forwarder); the old chooser's ?home=1 is dropped; the answer always starts with the AppSail production origin.
function slateTarget(pathname, search, hash) {
  var ORIGIN = 'https://greenroom.catalystappsail.in';
  var p = String(pathname || '/').replace(/[\\\s]/g, '').replace(/^\/+/, '/');
  if (p.charAt(0) !== '/') p = '/' + p;
  p = p.replace(/index\.html$/, '');
  var s = String(search || '');
  var h = String(hash || '');
  var m = /^\/([0-9]{6})\/?$/.exec(p);
  if (m) { p = '/ask/'; h = '#' + m[1]; }
  if (s) {
    var kept = s.replace(/^\?/, '').split('&').filter(function (kv) { return kv && kv !== 'home=1'; });
    s = kept.length ? '?' + kept.join('&') : '';
  }
  if (h === '#') h = '';
  return ORIGIN + p + s + h;
}
// A room's own link (greenroom.onslate.in/book-reading): its name, or '' for anything else. The first folder of every page
// the site has (`pages`, written in by the build) is not a room, and neither is a code of digits alone.
function roomName(pathname, pages) {
  var n = String(pathname || '');
  try { n = decodeURIComponent(n); } catch (e) { return ''; }
  n = n.replace(/^\/+|\/+$/g, '').toLowerCase();
  return /^[a-z0-9]+(-[a-z0-9]+)*$/.test(n) && n.length >= 3 && n.length <= 40 && /[a-z]/.test(n) && pages.indexOf(n) < 0 ? n : '';
}
if (typeof module !== 'undefined' && module.exports) module.exports = { slateTarget: slateTarget, roomName: roomName };
