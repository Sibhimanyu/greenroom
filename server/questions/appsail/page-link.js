'use strict';
// The audience page lives on Slate. This app is only its API, but old QR codes and links still point here.
const PAGE = 'https://greenroom.onslate.in/ask/';
// A browser that opened greenroom.onslate.in on its first morning kept that page, a plain redirect to this app's "/", for a year.
// So "/" goes back to the chooser, at an address that browser has not saved (the bare one would loop).
const HOME = 'https://greenroom.onslate.in/?home=1';

// Where an old audience path goes: "/" -> the chooser, "/483920" (or "/483920/") -> the page with that code, anything else -> null.
function pageRedirect(p) {
  if (p === '/') return HOME;
  const m = /^\/([0-9]{6})\/?$/.exec(p);
  return m ? PAGE + '#' + m[1] : null;
}

module.exports = { PAGE, HOME, pageRedirect };
