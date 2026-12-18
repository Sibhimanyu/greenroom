'use strict';
// Pure helpers for session codes. Loaded by the page (window.GRCode) and by the tests.
(function (root) {
  // Codes are six digits (owner, 2026-12-15), always strings (leading zeros count). Typed with or without spaces or dashes.
  var SIX = /^[0-9]{6}$/;

  // Keep only digits, at most six. "483 920" -> "483920".
  function clean(s) { return String(s == null ? '' : s).replace(/[^0-9]/g, '').slice(0, 6); }
  // As shown to people: "483 920".
  function group(s) { var c = clean(s); return c.length > 3 ? c.slice(0, 3) + ' ' + c.slice(3) : c; }

  function asCode(s) {
    var c = String(s == null ? '' : s).trim().replace(/[\s.\-]/g, '');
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
    var m = u.pathname.match(/^\/([0-9]{6})\/?$/);
    return (m && asCode(m[1])) || asCode(u.hash.replace(/^#/, '')) || asCode(u.searchParams.get('c')) || null;
  }

  // The link the room's QR holds (same form as QuestionsRules.joinLink on the Mac).
  // `origin` is the site's address as the page knows it (GreenroomApi.SITE); production when omitted.
  // RETIRED_HOSTS: greenroom.onslate.in now only redirects. Its old links and printed QR codes are still read, never produced.
  var SITE_HOSTS = ['greenroom.catalystappsail.in', 'greenroom-50047860247.development.catalystappsail.in'];
  var RETIRED_HOSTS = ['greenroom.onslate.in'];
  function joinLink(c, origin) { return (origin || 'https://greenroom.catalystappsail.in') + '/ask/#' + clean(c); }

  // What the page shows for the host's "Everyone sees all questions" setting. On: every question with Top/New and votes.
  // Off: nobody else's questions, so the list is this device's own, headed "Your questions", with no order switch.
  function layoutFor(everyoneSees) {
    return everyoneSees === true
      ? { heading: 'Questions', showOrder: true, showVotes: true, empty: 'No questions yet.\nBe the first to ask.' }
      : { heading: 'Your questions', showOrder: false, showVotes: false, empty: 'Your questions will show here,\nwith the speaker\u2019s reply.' };
  }

  var api = { clean: clean, group: group, parseQr: parseQr, joinLink: joinLink, SITE_HOSTS: SITE_HOSTS, RETIRED_HOSTS: RETIRED_HOSTS, layoutFor: layoutFor };
  if (typeof module === 'object' && module.exports) module.exports = api; else root.GRCode = api;
})(typeof self !== 'undefined' ? self : this);
