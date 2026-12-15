'use strict';
const test = require('node:test');
const assert = require('node:assert/strict');
const { parseQr, clean } = require('../../short-link/site/ask/qrparse.js');

const H = 'greenroom-50047860247.development.catalystappsail.in';

test('bare codes, any case, with spaces', () => {
  assert.equal(parseQr('K7P2QM'), 'K7P2QM');
  assert.equal(parseQr('  k7p2qm\n'), 'K7P2QM');
});
test('this app URL: path, hash, query', () => {
  assert.equal(parseQr(`https://${H}/K7P2QM`, H), 'K7P2QM');
  assert.equal(parseQr(`https://${H}/k7p2qm/`, H), 'K7P2QM');
  assert.equal(parseQr(`https://${H}/#K7P2QM`, H), 'K7P2QM');
  assert.equal(parseQr(`https://${H}/?c=K7P2QM`, H), 'K7P2QM');
});
test('the page on onslate: /ask/ with hash or query, and a list of hosts', () => {
  const O = 'greenroom.onslate.in';
  assert.equal(parseQr(`https://${O}/ask/#K7P2QM`, [O, H]), 'K7P2QM');
  assert.equal(parseQr(`https://${O}/ask/?c=k7p2qm`, [O, H]), 'K7P2QM');
  assert.equal(parseQr(`https://${O}/ask/#K7P2QM`, O), 'K7P2QM');
  assert.equal(parseQr(`https://${H}/K7P2QM`, [O, H]), 'K7P2QM');
  assert.equal(parseQr(`https://${O}/ask/`, [O, H]), null);
  assert.equal(parseQr(`https://evil.example/ask/#K7P2QM`, [O, H]), null);
  assert.equal(parseQr(`https://${O}.evil.example/ask/#K7P2QM`, [O, H]), null);
});
test('another host is refused when a host is given', () => {
  assert.equal(parseQr('https://evil.example/K7P2QM', H), null);
  assert.equal(parseQr('https://evil.example/K7P2QM'), 'K7P2QM');
});
test('anything else is refused', () => {
  for (const s of ['', null, undefined, 'hello', 'K7P2Q', 'K7P2QMX', 'K7P20M', 'ILOVE1', 'javascript:alert(1)',
    `https://${H}/health`, `https://${H}/`, `https://${H}/?c=nope`, 'WIFI:S:x;T:WPA;P:y;;', 'x'.repeat(5000)]) {
    assert.equal(parseQr(s, H), null, String(s).slice(0, 30));
  }
});
test('clean keeps the alphabet, uppercases, caps at six', () => {
  assert.equal(clean('k7-p2 qm9'), 'K7P2QM');
  assert.equal(clean('0O1Il'), '');
  assert.equal(clean(null), '');
});
