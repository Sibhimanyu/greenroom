'use strict';
// What a session says about its cloud copy, asked through cloud-copies.js: live or not, the cloud object, who sees the key.
const test = require('node:test');
const assert = require('node:assert/strict');
const { fakeLib } = require('./helpers-lib');
const { makeCloudCopies } = require('../appsail/cloud-copies');
const PS = require('../appsail/package-state');

const NOW = 1_800_000_000_000;
const ME = { userId: 'u1', email: 'ada@x.org' };
async function world(pkg) {
  const { lib } = fakeLib();
  const s = await lib.insert('LibSession', { code: '', owner_id: 'u1', title: 'T' });
  if (pkg) await lib.insert('LibPackage', { session: s.id, owner_id: 'u1', pkg_key: 'K1', title: 'T', folder_id: 'FOLDER', size: 7, length_s: 5, updated: NOW - 10, created: NOW - 20, up_at: NOW - 10, poster_id: 'P', ...pkg });
  const row = (await lib.select('LibSession', { id: s.id }))[0];
  return { lib, row, id: s.id };
}
const READY = { state: 'ready', committed: NOW - 10 };

test('view: the table', async () => {
  const thumbFor = ({ pkg }) => (PS.isLive(pkg) && pkg.poster_id ? 'thumb-url' : '');   // like packages.js: only a live copy has a picture
  const cases = [
    ['no package', null, true, { hasPackage: false }],
    ['ready, mine', READY, true, { hasPackage: true, cloud: { key: 'K1', folderId: 'FOLDER', dc: '', ready: true, state: 'ready', percent: null, updating: false, size: 7, lengthSeconds: 5, updated: NOW - 10, committed: NOW - 10, versions: 0, thumb: 'thumb-url' } }],
    ['ready, not mine: no key, no folder', READY, false, { hasPackage: true, cloud: { key: '', folderId: '', dc: '', ready: true, state: 'ready', percent: null, updating: false, size: 7, lengthSeconds: 5, updated: NOW - 10, committed: NOW - 10, versions: 0, thumb: 'thumb-url' } }],
    ['first upload still going: a cloud object, but no live copy', { state: 'uploading', committed: 0, up_done: 1, up_total: 4 }, true, { hasPackage: false, cloud: { key: 'K1', folderId: 'FOLDER', dc: '', ready: false, state: 'uploading', percent: 25, updating: false, size: 7, lengthSeconds: 5, updated: NOW - 10, committed: 0, versions: 0 } }],
    ['an update of a live copy', { state: 'uploading', committed: NOW - 100, up_done: 2, up_total: 4 }, true, { hasPackage: true }],
    ['failed first upload', { state: 'failed', committed: 0 }, false, { hasPackage: false }],
  ];
  for (const [name, pkg, mine, want] of cases) {
    const { lib, row } = await world(pkg);
    const v = await makeCloudCopies({ lib, thumbFor }).view(row, { mine, me: ME, now: NOW });
    if (want.cloud) assert.deepEqual(v.cloud, want.cloud, name);
    assert.equal(v.hasPackage, want.hasPackage, name);
    assert.equal('cloud' in v, !!pkg, name + ': cloud exists exactly when a package row does');
  }
});

test('view: versions are counted, and no thumbFor means no thumb', async () => {
  const { lib, row, id } = await world(READY);
  await lib.insert('LibVersion', { session: id, name: 'a' }); await lib.insert('LibVersion', { session: id, name: 'b' });
  await lib.insert('LibVersion', { session: 'other', name: 'c' });
  const v = await makeCloudCopies({ lib }).view(row, { mine: true, me: ME, now: NOW });
  assert.equal(v.cloud.versions, 2);
  assert.equal('thumb' in v.cloud, false);
  assert.deepEqual(Object.keys(v.cloud).slice(0, 2), ['key', 'folderId'], 'the shape package-state.cloudView gave it, then versions');
  assert.deepEqual(v.cloud, { ...PS.cloudView((await lib.select('LibPackage', { session: id }))[0], NOW, true), versions: 2 });
});

test('live and of', async () => {
  const a = await world(READY), b = await world({ state: 'pending', committed: 0 }), c = await world(null);
  const cp = (w) => makeCloudCopies({ lib: w.lib });
  assert.equal((await cp(a).live(a.id)).pkg_key, 'K1');
  assert.equal(await cp(b).live(b.id), null, 'a copy that was never committed is not live');
  assert.equal((await cp(b).of(b.id)).state, 'pending');
  assert.equal(await cp(c).live(c.id), null);
  assert.equal(await cp(c).of(c.id), null);
});

test('view: a Can edit reader gets the folder and data centre, still no key (W156)', async () => {
  const { lib, row } = await world({ ...READY, dc: 'eu' });
  const v = await makeCloudCopies({ lib }).view(row, { mine: false, canEdit: true, me: ME, now: NOW });
  assert.deepEqual([v.cloud.key, v.cloud.folderId, v.cloud.dc], ['', 'FOLDER', 'eu']);
  const w = await makeCloudCopies({ lib }).view(row, { mine: false, canEdit: false, me: ME, now: NOW });
  assert.deepEqual([w.cloud.key, w.cloud.folderId, w.cloud.dc], ['', '', ''], 'Can view: nothing about the folder');
});
