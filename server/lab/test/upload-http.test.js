'use strict';
// The one HTTP call the uploads to WorkDrive go through (upload-http.js).
const test = require('node:test');
const assert = require('node:assert/strict');
const http = require('node:http');
const { makeHttp } = require('../appsail/upload-http');

function* pieces(mib) { for (let i = 0; i < mib; i++) yield Buffer.alloc(1024 * 1024); }

test('an early refusal is read although the body was not finished', async () => {
  const server = http.createServer((req, res) => { res.writeHead(401, { Connection: 'close' }); res.end('{"errors":[{"id":"X1"}]}'); });
  await new Promise((r) => server.listen(0, '127.0.0.1', r));
  try {
    const r = await makeHttp({ headStart: 100 })({ method: 'POST', url: 'http://127.0.0.1:' + server.address().port + '/', headers: { 'Content-Length': 64 * 1024 * 1024 }, body: pieces(64) });
    assert.equal(r.status, 401);
    assert.equal(r.json.errors[0].id, 'X1');
  } finally { server.closeAllConnections(); server.close(); }
});
