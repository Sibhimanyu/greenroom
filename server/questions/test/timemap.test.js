'use strict';
// Time maps (docs/specs/time-maps.md TM9 to TM12): the server's rules for a video's time map, and the renders and preview answers that carry it.
const test = require('node:test');
const assert = require('node:assert/strict');
const TM = require('../appsail/timemap-rules');
const RR = require('../appsail/renders-rules');

const good = { v: 1, length: 118.4, segs: [{ takeNo: 1, take: 'Take 1.mp4', src: [2000, 61000], out: 0, rate: 1 }, { takeNo: 1, src: [61000, 90000], out: 59, rate: 2 }, { media: 'intro.mp4', out: 73.5, len: 5 }] };

test('clean keeps a good map, fills the defaults, rounds, and drops what it does not know', () => {
  const m = TM.clean({ ...good, extra: 1, segs: [{ ...good.segs[0], junk: 1 }, good.segs[1], good.segs[2]] });
  assert.deepEqual(m, good);
  assert.deepEqual(TM.clean({ v: 1, segs: [{ takeNo: 2, src: [0, 1000.4], out: 1 }] }), { v: 1, length: 2, segs: [{ takeNo: 2, src: [0, 1000], out: 1, rate: 1 }] }, 'rate 1 and the length from the segments');
  assert.deepEqual(TM.clean(JSON.stringify(good)), good, 'text works too');
});
test('clean refuses anything that would place items wrongly', () => {
  const bad = [null, 5, 'x', {}, { v: 2, segs: good.segs }, { v: 1, segs: [] }, { v: 1, segs: 'no' },
    { v: 1, segs: [{ takeNo: 1, src: [5, 5], out: 0 }] }, { v: 1, segs: [{ takeNo: 1, src: [9, 5], out: 0 }] }, { v: 1, segs: [{ takeNo: 0, src: [0, 5], out: 0 }] },
    { v: 1, segs: [{ takeNo: 1, src: [0, 5], out: -1 }] }, { v: 1, segs: [{ takeNo: 1, src: [0, 5], out: 0, rate: 0.05 }] }, { v: 1, segs: [{ takeNo: 1, src: [0, 5], out: 0, rate: 17 }] },
    { v: 1, segs: [{ takeNo: 1, src: [-1, 5], out: 0 }] }, { v: 1, segs: [{ media: 'a', out: 0, len: 0 }] }, { v: 1, segs: [{ takeNo: 1, src: [0, 5], out: 0 }, { bad: true }] }];
  for (const b of bad) assert.equal(TM.clean(b), null, JSON.stringify(b));
  const many = { v: 1, segs: Array.from({ length: TM.MAX_SEGS + 1 }, (_, i) => ({ takeNo: 1, src: [i * 10, i * 10 + 5], out: i })) };
  assert.equal(TM.clean(many), null, 'more than 2000 segments');
  assert.equal(TM.clean('x'.repeat(TM.MAX_CHARS + 1)), null);
  assert.ok(TM.clean({ v: 1, segs: Array.from({ length: 1000 }, (_, i) => ({ takeNo: 1, src: [i * 10, i * 10 + 5], out: i })) }), '1000 short segments are fine');
});
test('toColumn: short maps go in the column; a map longer than 10,000 characters is left to the sidecar', () => {
  assert.equal(TM.fromColumn(TM.toColumn(good)).segs.length, 3);
  const long = { v: 1, segs: Array.from({ length: 400 }, (_, i) => ({ takeNo: 1, src: [i * 1000, i * 1000 + 500], out: i, rate: 1, take: 'Take 1.mp4' })) };
  assert.ok(TM.clean(long)); assert.equal(TM.toColumn(long), '');
  assert.equal(TM.fromColumn(''), null); assert.equal(TM.fromColumn('{nope'), null); assert.equal(TM.fromColumn(undefined), null);
});
test('identity, section and sidecar names', () => {
  assert.deepEqual(TM.identity(60), { v: 1, length: 60, segs: [{ takeNo: 1, src: [0, 60000], out: 0, rate: 1 }] });
  assert.equal(TM.identity(0), null);
  assert.deepEqual(TM.section(9000, 20000, 2), { v: 1, length: 11, segs: [{ takeNo: 2, src: [9000, 20000], out: 0, rate: 1 }] });
  assert.equal(TM.section(5, null), null);
  assert.equal(TM.sidecarPath('renders/Launch cut.mp4'), 'renders/Launch cut.timemap.json');
  assert.equal(TM.sidecarPath('Edited.v2.mp4'), 'Edited.v2.timemap.json');
  assert.equal(TM.sidecarPath('noext'), 'noext.timemap.json');
  assert.equal(TM.findSidecar([{ path: 'renders/A.TIMEMAP.json', id: '1' }], 'renders/A.mp4').id, '1');
  assert.equal(TM.findSidecar([{ path: 'renders/B.timemap.json', id: '1' }], 'renders/A.mp4'), null);
});
test('renders: a create body keeps a good map and the version id; a bad map is dropped, not an error', () => {
  const p = RR.parseCreate({ name: 'a.mp4', size: 10, timeMap: good, versionId: ' 20261220T1 ' });
  assert.deepEqual([p.timeMap.segs.length, p.versionId], [3, '20261220T1']);
  const q = RR.parseCreate({ name: 'a.mp4', size: 10, timeMap: { v: 9 } });
  assert.equal(q.error, undefined); assert.equal(q.timeMap, undefined);
  const row = { id: '1', state: 'ready', size: 1, timemap: JSON.stringify(good), version_id: 'V1', made: 1, by_id: '1' };
  assert.equal(RR.view(row, 5, '1').timeMap.segs.length, 3); assert.equal(RR.view(row, 5, '1').versionId, 'V1');
  assert.equal('timeMap' in RR.view({ ...row, timemap: '' }, 5, '1'), false);
});
