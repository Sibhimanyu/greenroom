'use strict';
// A POST body is JSON whatever its Content-Type. The audience and presenter pages may call the other AppSail app (another origin)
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

// Raw bytes (a JPEG, a file chunk), whatever the Content-Type: a Buffer, or null when longer than limit.
function readRaw(req, limit) {
  return new Promise((resolve) => {
    const parts = []; let n = 0, over = false;
    req.on('data', (c) => { if (over) return; n += c.length; if (n > limit) { over = true; parts.length = 0; resolve(null); } else parts.push(c); });
    req.on('end', () => { if (!over) resolve(Buffer.concat(parts)); });
    req.on('error', () => resolve(null));
  });
}

module.exports = { readBody, readRaw };
