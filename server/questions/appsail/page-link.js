'use strict';
// The audience page lives on Slate. This app is only its API, but old QR codes and links still point here.
const PAGE = 'https://greenroom.onslate.in/ask/';

// Where an old audience path goes: "/" -> the page, "/K7P2QM" (or "/K7P2QM/") -> the page with that code, anything else -> null.
function pageRedirect(p) {
  if (p === '/') return PAGE;
  const m = /^\/([23456789A-HJKMNP-Za-hjkmnp-z]{6})\/?$/.exec(p);
  return m ? PAGE + '#' + m[1].toUpperCase() : null;
}

module.exports = { PAGE, pageRedirect };
