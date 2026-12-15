'use strict';
const test = require('node:test');
const assert = require('node:assert/strict');
const http = require('node:http');
const { pageRedirect, PAGE } = require('../appsail/page-link.js');
const { readBody } = require('../appsail/body.js');

test('old audience paths go to the page on onslate', () => {
  assert.equal(PAGE, 'https://greenroom.onslate.in/ask/');
  assert.equal(pageRedirect('/'), 'https://greenroom.onslate.in/ask/');
  assert.equal(pageRedirect('/K7P2QM'), 'https://greenroom.onslate.in/ask/#K7P2QM');
  assert.equal(pageRedirect('/k7p2qm/'), 'https://greenroom.onslate.in/ask/#K7P2QM');
});
test('anything else is not redirected', () => {
  for (const p of ['/health', '/api', '/m/x', '/K7P2Q', '/K7P2QMX', '/page.js', '/logo.svg', '/a/K7P2QM', '/K7P2QM/x']) {
    assert.equal(pageRedirect(p), null, p);
  }
});

function post(type, payload) {
  return new Promise((resolve, reject) => {
    const srv = http.createServer(async (req, res) => { const b = await readBody(req); res.end(JSON.stringify(b)); });
    srv.listen(0, () => {
      const r = http.request({ port: srv.address().port, method: 'POST', headers: type ? { 'Content-Type': type } : {} }, (res) => {
        let d = ''; res.on('data', (c) => { d += c; }); res.on('end', () => { srv.close(); resolve(JSON.parse(d)); });
      });
      r.on('error', reject); r.end(payload);
    });
  });
}
test('a JSON body is read whether it is sent as text/plain or application/json', async () => {
  const body = JSON.stringify({ text: 'Why?', name: 'Ada', deviceId: 'abcdefgh1234' });
  assert.deepEqual(await post('text/plain;charset=UTF-8', body), { text: 'Why?', name: 'Ada', deviceId: 'abcdefgh1234' });
  assert.deepEqual(await post('application/json', body), { text: 'Why?', name: 'Ada', deviceId: 'abcdefgh1234' });
  assert.deepEqual(await post(null, ''), {});
  assert.equal(await post('text/plain', 'not json'), null);
});
