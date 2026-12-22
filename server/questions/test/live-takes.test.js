'use strict';
// Takes in the package (docs/specs/live-truth.md LT17): the video of a take is chosen by its take number, never by size.
const test = require('node:test');
const assert = require('node:assert');
const R = require('../appsail/packages-rules');

const f = (path, size = 100) => ({ path, id: path, size });

test('LT17: two takes: Take 2 is smaller than Take 1 but is still take 2', () => {
  const tv = R.takeVideos([f('Take 1.mp4', 500), f('Take 2.mp4', 50), f('poster.jpg'), f('screen.mov', 9999), f('Take 1 layers/screen.mov', 9999)]);
  assert.deepStrictEqual(tv.map((x) => [x.takeNo, x.file.path]), [[1, 'Take 1.mp4'], [2, 'Take 2.mp4']]);
});

test('LT17: session.json takes win over the name; without either, the order of the paths numbers them', () => {
  const files = [f('a.mp4'), f('b.mp4')];
  assert.deepStrictEqual(R.takeVideos(files, [{ file: 'a.mp4', takeNo: 2 }, { file: 'b.mp4', takeNo: 1 }]).map((x) => [x.takeNo, x.file.path]), [[1, 'b.mp4'], [2, 'a.mp4']]);
  assert.deepStrictEqual(R.takeVideos(files).map((x) => [x.takeNo, x.file.path]), [[1, 'a.mp4'], [2, 'b.mp4']]);
});

test('LT17: a take with no video in the cloud is simply not listed; an export is never a take', () => {
  const tv = R.takeVideos([f('Take 2.mp4'), f('edited export.mp4')], [{ file: 'Take 1.mp4', takeNo: 1 }, { file: 'Take 2.mp4', takeNo: 2 }]);
  assert.deepStrictEqual(tv.map((x) => x.takeNo), [2]);
});
