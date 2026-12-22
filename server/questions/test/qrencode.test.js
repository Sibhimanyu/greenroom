'use strict';
const test = require('node:test');
const assert = require('node:assert/strict');
const { encode, svgPath } = require('../../short-link/site/ask/qrencode.js');
const jsQR = require('../../short-link/site/ask/vendor/jsqr.js');
const { parseQr, joinLink } = require('../../short-link/site/ask/qrparse.js');

// Draw the matrix as an RGBA bitmap (quiet zone of 4 modules, `scale` pixels per module) and read it back with jsQR.
function decode(text, scale = 6) {
  const qr = encode(text), quiet = 4, side = (qr.size + 2 * quiet) * scale;
  const px = new Uint8ClampedArray(side * side * 4).fill(255);
  for (let y = 0; y < side; y++) for (let x = 0; x < side; x++) {
    const mx = Math.floor(x / scale) - quiet, my = Math.floor(y / scale) - quiet;
    if (qr.get(mx, my)) { const i = (y * side + x) * 4; px[i] = px[i + 1] = px[i + 2] = 0; }
  }
  const r = jsQR(px, side, side);
  return r && r.data;
}

test('qr: the join link decodes back, and parseQr reads the code from it', () => {
  const url = joinLink('483920');
  assert.equal(url, 'https://greenroom.catalystappsail.in/ask/#483920');
  assert.equal(decode(url), url);
  assert.equal(parseQr(decode(url), 'greenroom.catalystappsail.in'), '483920');
});

test('qr: sizes from version 1 to 6 decode', () => {
  for (const n of [1, 10, 14, 26, 42, 62, 84, 106]) {
    const t = Array.from({ length: n }, (_, i) => String.fromCharCode(97 + ((i * 7) % 26))).join('');
    assert.equal(decode(t), t, 'length ' + n);
  }
  for (const code of ['000000', '123456', '999999', '483920']) assert.equal(decode(joinLink(code)), joinLink(code));
});

test('qr: too long throws; svg path covers the matrix', () => {
  assert.throws(() => encode('x'.repeat(107)));
  const p = svgPath(encode('hello'));
  assert.ok(p.d.startsWith('M') && p.size === 21 + 8);
});
