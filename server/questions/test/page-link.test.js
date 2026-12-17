'use strict';
const test = require('node:test');
const assert = require('node:assert/strict');
const http = require('node:http');
const { readBody } = require('../appsail/body.js');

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
