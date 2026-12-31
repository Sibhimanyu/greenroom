'use strict';
// The calls Greenroom Lab's Mac app makes (Lab/Shared/Share/CarrierClient.swift, CarrierRules.swift, CloudCommitRules.swift,
// ShareManifestRules.swift), with its bodies, and the answers it reads.
const test = require('node:test');
const assert = require('node:assert/strict');
const { makeMacVersionGate } = require('../appsail/mac-version');
const { ADA, VIC, T0, setup, drain, ticketOf } = require('./helpers-lab');

// The folder as Lab uploads it: two devices, the second screen bigger, a camera bigger than both, raw layers, no sound file.
const FILES = {
  'thumbnail.jpg': 'JPG',
  'lab-web.json': JSON.stringify({ v: 1, takes: [{ no: 1, name: 'Take 1', seconds: 12.5, devices: [{ name: 'Mac', screen: 'web/Take 1 - Mac.mp4', camera: 'web/cameras/Take 1 - Mac.mp4' }, { name: 'Air', screen: 'web/Take 1 - Air.mp4' }] }] }),
  'web/Take 1 - Mac.mp4': 'MAC',
  'web/Take 1 - Air.mp4': 'AIR-SCREEN-BIGGER',
  'web/cameras/Take 1 - Mac.mp4': 'CAMERA-THE-BIGGEST-OF-ALL-THREE',
  'Take 1 layers/Mac/screen.mp4': 'RAW'.repeat(50),
  'notes.jsonl': '{}\n',
};
const manifest = () => JSON.stringify({ format: 1, greenroomVersion: '0.1.9', title: 'Sign-up test', includesChat: false, includesQuestions: false, files: Object.entries(FILES).map(([path, c]) => ({ path, size: Buffer.byteLength(c), hash: 'sha256:x' })) });

test('create, begin, progress, commit, list, share, people, unshare, cancel: the bodies the Mac sends and the fields it reads', async () => {
  const s = setup({ deliver: async () => ({ mail: 'needs_mail' }) });
  const mac = (method, path, body) => s.call({ ...ADA }, method, path, { headers: { 'x-greenroom': '1' }, body });
  s.drive.put('PKGFOLDER1', { ...FILES, 'greenroom-share.json': manifest() });

  const made = await mac('POST', '/api/lab/packages', { key: '2026-12-31-Sign-up', title: 'Sign-up test', started: T0, lengthSeconds: 12 });
  assert.equal(made.status, 200);
  assert.equal(typeof made.body.id, 'string');
  const at = `/api/lab/sessions/${made.body.id}`;
  assert.equal((await mac('POST', at + '/package/begin', { folderId: 'PKGFOLDER1', totalBytes: 500 })).status, 200);
  assert.equal((await mac('POST', at + '/package/progress', { doneBytes: 250, totalBytes: 500 })).status, 200);

  const idAndSize = (path) => {
    let folder = 'PKGFOLDER1', found;
    for (const name of path.split('/')) { found = s.drive.folders[folder].find((c) => c.name === name); folder = found.id; }
    return { path, id: found.id, size: found.size };
  };
  const commit = { folderId: 'PKGFOLDER1', size: 900, title: 'Sign-up test', fileCount: 8, lengthSeconds: 12, files: [idAndSize('greenroom-share.json'), idAndSize('web/Take 1 - Air.mp4'), { ...idAndSize('thumbnail.jpg'), poster: true }] };
  const done = await mac('POST', at + '/package/commit', commit);
  assert.deepEqual([done.status, done.body.state], [200, 'ready']);

  assert.deepEqual((await mac('GET', '/api/lab/packages')).body.packages.map((p) => p.id), [made.body.id]);

  // The main video is the biggest .mp4 directly in web/, and the poster is thumbnail.jpg.
  const preview = (await mac('GET', at + '/preview')).body;
  const bytes = await drain(await s.lab.packages.stream({ sessionId: made.body.id, ticket: ticketOf(preview.url), range: 'bytes=0-', req: {} }));
  assert.equal(bytes.text, 'AIR-SCREEN-BIGGER');
  assert.equal(s.backend.tables.LabPackage[0].poster_id, idAndSize('thumbnail.jpg').id);
  const device = (await mac('GET', at + '/view')).body.takes[0].devices[0];
  assert.ok(device.screen && device.camera);
  assert.ok(!('sound' in device) && !('mic' in device), 'left out when lab-web.json leaves it out');

  const first = await mac('POST', at + '/share', { email: 'vic@x.org', role: 'view' });
  assert.deepEqual([first.status, first.body.delivery.email, ['sent', 'sent_fallback', 'not_set_up', 'failed'].includes(first.body.delivery.mail)], [200, 'vic@x.org', true]);
  assert.equal((await mac('POST', at + '/share', { email: 'vic@x.org', role: 'edit' })).body.delivery, undefined);
  const people = (await mac('GET', at)).body.people;
  assert.deepEqual(people.map((p) => [p.email, p.role, typeof p.edit.state]).sort(), [['ada@x.org', 'owner', 'string'], ['vic@x.org', 'editor', 'string']]);
  assert.equal(people.find((p) => p.email === 'vic@x.org').edit.state, 'needs_connect');
  assert.equal((await mac('POST', at + '/unshare', { email: 'vic@x.org' })).status, 200);
  assert.deepEqual((await mac('GET', at)).body.people.map((p) => p.role), ['owner']);

  // An update that is canceled keeps the copy; a first upload that is canceled is forgotten.
  await mac('POST', at + '/package/begin', { folderId: 'PKGFOLDER1', totalBytes: 5 });
  assert.equal((await mac('POST', at + '/package/fail', {})).status, 200);
  await mac('POST', at + '/package/begin', { folderId: 'PKGFOLDER1', totalBytes: 5 });
  assert.equal((await mac('POST', at + '/package/cancel', {})).body.removed, false);
  const other = (await mac('POST', '/api/lab/packages', { key: 'two', title: 'Two' })).body.id;
  await mac('POST', `/api/lab/sessions/${other}/package/begin`, { folderId: 'PKGFOLDER1', totalBytes: 5 });
  assert.equal((await mac('POST', `/api/lab/sessions/${other}/package/cancel`, {})).body.removed, true);
});

test('trashed is told apart from gone and from no access', async () => {
  const s = setup();
  const made = await s.call(ADA, 'POST', '/api/lab/packages', { body: { key: 'k', title: 'T' } });
  const at = `/api/lab/sessions/${made.body.id}`;
  await s.call(ADA, 'POST', at + '/trash');
  assert.deepEqual((await s.call(ADA, 'GET', '/api/lab/packages')).body.packages, [], 'Lab forgets its copy');
  assert.ok((await s.call(ADA, 'GET', at)).body.session.trashed, 'the owner still reads it, marked');
  for (const [path, body] of [['/api/lab/packages', { key: 'k', title: 'T' }], [at + '/share', { email: 'vic@x.org', role: 'view' }], [at + '/package/begin', { folderId: 'PKGFOLDER1' }], [at + '/package/commit', {}]]) {
    const r = await s.call(ADA, 'POST', path, { body });
    assert.deepEqual([r.status, r.body.code], [409, 'trashed'], path);
  }
  assert.equal((await s.call(VIC, 'GET', at)).status, 404, 'no access');
  await s.call(ADA, 'DELETE', at);
  assert.equal((await s.call(ADA, 'GET', at)).status, 404, 'gone');
  assert.equal((await s.call(ADA, 'POST', '/api/lab/packages', { body: { key: 'k', title: 'T' } })).body.existing, false, 'it can be uploaded anew');
});

test('the version check: X-Greenroom-Lab skips Greenroom’s minimum on /api/lab, /api/account and /api/workdrive only', () => {
  const gate = makeMacVersionGate({ minimum: '1.17.0' });
  const lab = { authorization: 'Bearer t', 'x-greenroom-lab': '0.1.9' };
  for (const path of ['/api/lab/sessions', '/api/lab/packages', '/api/account/me', '/api/workdrive/token']) {
    assert.equal(gate.check(lab, path), null, path);
    assert.equal(gate.check({ ...lab, 'x-greenroom-version': '0.1.9' }, path), null, path);
    assert.equal(gate.check({ authorization: 'Bearer t' }, path).error, 'update_required', 'without the header: ' + path);
    assert.equal(gate.check({ ...lab, 'x-greenroom-lab': '' }, path).error, 'update_required', path);
  }
  for (const path of ['/api/library/sessions', '/api/cohost/x/state', '/api/labx/sessions', '/api/invites/1/join', '']) {
    assert.equal(gate.check(lab, path).error, 'update_required', path);
    assert.equal(gate.check({ ...lab, 'x-greenroom-version': '1.0.0' }, path).error, 'update_required', path);
  }
});
