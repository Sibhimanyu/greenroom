'use strict';
// Where a video was taken is blanked before it leaves a page, and nothing moves.
const test = require('node:test');
const assert = require('node:assert');
const { blank } = require('../../short-link/site/shared/video-place');

const box = (type, ...body) => {
  const b = Buffer.concat(body), head = Buffer.alloc(8);
  head.writeUInt32BE(b.length + 8);
  head.write(type, 4, 'latin1');
  return Buffer.concat([head, b]);
};
const text = (t) => Buffer.from(t, 'latin1');
const number = (n) => Buffer.from([0, 0, 0, n]);
const keys = box('keys', number(0), number(2), box('mdta', text('com.apple.quicktime.make')), box('mdta', text('com.apple.quicktime.location.ISO6709')));
const list = box('ilst', box('\0\0\0\x01', box('data', text('AppleMake'))), box('\0\0\0\x02', box('data', text('+12.97+077.59/'))));
const user = box('udta', box('\u00a9xyz', text('+13.08+080.27/')), box('loci', text('Chennai')), number(0));
const file = () => new Uint8Array(Buffer.concat([box('ftyp', text('qt  ')), box('mdat', text('+13.08 picture')),
  box('moov', box('trak', user), box('meta', number(0), box('hdlr', number(0)), keys, list), user)]));

test('every place in the header is blanked, and no size or offset changes', () => {
  const bytes = file();
  assert.strictEqual(blank(bytes), true);
  const out = Buffer.from(bytes).toString('latin1');
  assert.strictEqual(bytes.length, file().length);
  for (const gone of ['+12.97', '+080.27', 'Chennai']) assert.ok(!out.includes(gone), gone);
  assert.ok(out.includes('AppleMake') && out.includes('+13.08 picture'));
  assert.strictEqual(blank(bytes), false);
});

test('what cannot be read is left as it is', () => {
  for (const odd of [new Uint8Array(0), new Uint8Array(text('not a video at all')), new Uint8Array(box('moov', number(200), text('udta')))]) {
    const before = Buffer.from(odd).toString('hex');
    assert.strictEqual(blank(odd), false);
    assert.strictEqual(Buffer.from(odd).toString('hex'), before);
  }
});
