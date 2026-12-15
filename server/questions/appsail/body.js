'use strict';
// A POST body is JSON whatever its Content-Type. The audience and presenter pages live on another origin (greenroom.onslate.in)
// and send text/plain so the browser makes no CORS preflight (the gateway answers preflights without CORS headers).
// Resolves to the parsed object ({} when empty), or null when it is too long or not JSON.
function readBody(req, limit = 10000) {
  return new Promise((resolve) => {
    let data = '', over = false;
    req.on('data', (c) => { if (over) return; data += c; if (data.length > limit) { over = true; data = ''; resolve(null); } });
    req.on('end', () => { try { resolve(data ? JSON.parse(data) : {}); } catch (e) { resolve(null); } });
    req.on('error', () => resolve(null));
  });
}

module.exports = { readBody };
