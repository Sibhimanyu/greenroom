'use strict';
// A store failure must reach the person as what it is, not as "signed out" or "saved" (AS3, AS4). The module that sees it marks the request;
// server-app.js turns the answer into 503 {error, code}. Modules that catch errors themselves need no change.
//   unavailable  the sign-in lookup failed
//   not_ready    a Data Store table or column is missing in Production (libstore.js)
const WORDS = {
  unavailable: 'Greenroom could not check your sign-in just now. Try again.',
  not_ready: "Greenroom isn't ready on the server yet. Try again later.",
};

function mark(req, code, write = false) {
  if (!req || typeof req !== 'object') return;
  const have = req.storeTrouble;
  if (code === 'not_ready') req.storeTrouble = { code, write: write || !!(have && have.write) };
  else if (!have) req.storeTrouble = { code, write };
}

// answer(req, {status, body}) -> the same, or the 503 it should have been. Pages, redirects and streams are left alone.
function answer(req, r) {
  const t = req && req.storeTrouble;
  if (!t || !r || r.html || r.redirect || r.stream) return r;
  const changes = req.method !== 'GET' && req.method !== 'HEAD';
  if (t.code === 'not_ready' && !(r.status >= 500 || (t.write && changes))) return r;
  return { status: 503, body: { error: WORDS[t.code], code: t.code } };
}

module.exports = { mark, answer, WORDS };
