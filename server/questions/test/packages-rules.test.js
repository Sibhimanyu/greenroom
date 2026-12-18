'use strict';
const test = require('node:test');
const assert = require('node:assert/strict');
const P = require('../appsail/packages-rules');

test('keys, folder ids and paths', () => {
  assert.ok(P.isKey('Optics_week-3.2')); assert.ok(!P.isKey('a/b')); assert.ok(!P.isKey('')); assert.ok(!P.isKey('x'.repeat(81)));
  assert.ok(P.isFolderId('abc123XYZ')); assert.ok(!P.isFolderId('short')); assert.ok(!P.isFolderId('has space 123'));
  for (const ok of ['session.json', 'layers/camera 1.mov', 'a/b/c.txt']) assert.ok(P.safePath(ok), ok);
  for (const bad of ['', '/etc/passwd', '../x', 'a/../b', 'a//b', 'a\\b', 'a/./b', 'x\u0000y', 'a/'.repeat(300)]) assert.ok(!P.safePath(bad), JSON.stringify(bad));
  assert.equal(P.cleanPaths(undefined), null);
  assert.deepEqual(P.cleanPaths(['a', 'a', 'b']), ['a', 'b']);
  assert.equal(P.cleanPaths(['../a']), false);
  assert.equal(P.cleanPaths('a'), false);
  assert.equal(P.cleanPaths(new Array(201).fill('a').map((x, i) => x + i)), false);
});

test('roles', () => {
  assert.equal(P.accessRole('edit'), 'editor'); assert.equal(P.accessRole('view'), 'invited'); assert.equal(P.accessRole(undefined), 'invited');
  assert.equal(P.roleName('editor'), 'edit'); assert.equal(P.roleName('crew'), 'view');
  assert.ok(P.canEdit('owner') && P.canEdit('editor')); assert.ok(!P.canEdit('invited') && !P.canEdit('crew') && !P.canEdit(null));
});

test('version file names and link expiry', () => {
  const ms = Date.UTC(2026, 11, 18, 16, 12, 5, 999);
  assert.equal(P.stamp(ms), '20261218T161205Z');
  assert.equal(P.versionFileName(ms, 'Meera Nair', 'Edit 3.json'), '20261218T161205Z-Meera-Edit-3.json');
  assert.equal(P.versionFileName(ms, '', '../../x'), '20261218T161205Z-someone-x');
  assert.equal(P.versionFileName(ms, 'Ada', ''), '20261218T161205Z-Ada-version');
  const e = P.linkExpiry(ms, 24);
  assert.equal(e.param, '2026-12-19'); assert.equal(e.expiresAt, Date.parse('2026-12-19T23:59:59Z'));
});

test('children, link answers and the flattened tree', async () => {
  const kids = P.parseChildren({ data: [{ id: '1', attributes: { name: 'a.json', is_folder: false, storage_info: { size_in_bytes: 5 } } }, { id: '2', attributes: { name: 'layers', is_folder: true } }, { attributes: { name: 'noid' } }] });
  assert.deepEqual(kids, [{ id: '1', name: 'a.json', isFolder: false, size: 5 }, { id: '2', name: 'layers', isFolder: true, size: 0 }]);
  assert.equal(P.linkUrl({ data: { attributes: { download_url: 'https://x/d' } } }), 'https://x/d');
  assert.equal(P.linkUrl({ data: { attributes: { link: 'https://x/l' } } }), 'https://x/l');
  assert.equal(P.linkUrl({ data: { attributes: { link: 'http://x/l' } } }), '');
  assert.equal(P.linkUrl({}), '');
  const tree = { root: [{ id: 'f1', name: 'layers', isFolder: true, size: 0 }, { id: 'a', name: 'session.json', isFolder: false, size: 3 }, { id: 'bad', name: '..', isFolder: false, size: 1 }], f1: [{ id: 'b', name: 'cam.mov', isFolder: false, size: 9 }] };
  const files = await P.flattenTree('root', async (id) => tree[id] || []);
  assert.deepEqual(files.map((f) => [f.path, f.size]), [['layers/cam.mov', 9], ['session.json', 3]]);
  assert.equal((await P.flattenTree('root', async (id) => tree[id] || [], { maxFiles: 1 })).length, 1);
});
