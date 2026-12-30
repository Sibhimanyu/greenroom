'use strict';
// A video deleted straight in WorkDrive or YouTube (gone.js, gone-rules.js). WorkDrive and YouTube are stubbed.
const test = require('node:test');
const assert = require('node:assert/strict');
const path = require('node:path');
const { makeAuth } = require('../appsail/auth');
const { makeLibrary } = require('../appsail/library');
const { makePackages } = require('../appsail/packages');
const { makeAnyLink } = require('../appsail/any-link');
const { WdError } = require('../appsail/workdrive');
const G = require('../appsail/gone-rules');
const TL = require('../appsail/timeline-rules');
const { fakeLib } = require('./helpers-lib');
const SITE = path.join(__dirname, '../../short-link/site');
const V = require(path.join(SITE, 'rooms/recording-rules.js'));
const L = require(path.join(SITE, 'rooms/library-rules.js'));
const R = require(path.join(SITE, 'rooms/rules.js'));

const ADA = { user_id: 1, email_id: 'ada@x.org', first_name: 'Ada' };
const PAGE = { 'x-greenroom': '1' };
const T0 = 1_700_000_000_000, MIN = 60_000;
const VIDEO = { id: 'vid1', name: 'Talk.mp4', size: 900 };
const jres = (json, status = 200) => ({ ok: status < 400, status, headers: { get: () => null }, json: async () => json, arrayBuffer: async () => Buffer.from(typeof json === 'string' ? json : JSON.stringify(json)) });

function setup() {
  const { lib, backend } = fakeLib();
  const manifest = { name: 'greenroom-share.json', id: 'mani', size: 50 };
  const w = {
    now: T0, connected: true, youtube: 200, youtubeAsked: [], folderStatus: {}, trashed: {}, fail: 0,
    folders: { PKGFOLDER1: [manifest, VIDEO], PKGFOLDER2: [manifest, VIDEO] },
    manifest: JSON.stringify({ files: [{ path: 'Talk.mp4', size: 900 }] }),
  };
  const fetch = async (url, o = {}) => {
    let m;
    if (url.startsWith('https://www.youtube.com/oembed')) { w.youtubeAsked.push({ url, o }); if (!w.youtube) throw new Error('network'); return jres({}, w.youtube); }
    if (w.fail === 'network') throw new Error('network');
    if (w.fail) return jres({}, w.fail);
    if ((m = /\/files\/([^/?]+)\/files\?/.exec(url))) return jres({ data: (w.folders[m[1]] || []).map((c) => ({ id: c.id, attributes: { name: c.name, status: w.trashed[c.id] || '1', storage_info: { size_in_bytes: c.size } } })) });
    if (o.method === 'GET' && (m = /\/files\/([^/?]+)$/.exec(url))) return w.folders[m[1]] ? jres({ data: { id: m[1], attributes: { status: w.folderStatus[m[1]] || '1' } } }) : jres({}, 404);
    if (/\/download\/mani$/.test(url)) return jres(w.manifest);
    return jres({ data: {} });
  };
  const workdrive = { async tokenFor() {
    if (!w.connected) throw new WdError(409, 'not_connected', 'x');
    return { accessToken: 'T', dc: 'in', api: 'https://wd.test', upload: 'https://up.test', download: 'https://dl.test' };
  } };
  const env = { ANYONE_LINK: '1', WORKDRIVE_ENC_KEY: 'k'.repeat(64), ZOHO_CLIENT_SECRET: 's'.repeat(40) };
  const auth = makeAuth({ lookup: async (req) => req.user || null, libFor: () => lib });
  const packages = makePackages({ libFor: () => lib, workdrive, fetch, clock: () => w.now, env });
  const library = makeLibrary({ auth, libFor: () => lib, packages, crewFor: () => [], clock: () => w.now });
  const links = makeAnyLink({ libFor: () => lib, auth, packages, env, fetch, clock: () => w.now });
  const call = (method, p, o = {}) => library.handle({ method, path: p, req: { user: ADA, headers: PAGE }, headers: PAGE, body: o.body || {}, store: {}, now: w.now });
  const s = { w, lib, backend, call, links };
  s.get = (sub = '') => call('GET', `/api/library/sessions/${s.id}${sub}`);
  s.row = async () => (await call('GET', '/api/library/sessions')).body.sessions.find((x) => x.id === s.id);
  s.mark = () => backend.tables.LibPackage[0].up_done;
  return s;
}
async function published(extra = {}) {
  const s = setup();
  s.id = (await s.call('POST', '/api/library/packages', { body: { key: 'k1', title: 'Talk', lengthSeconds: 60 } })).body.id;
  await s.call('POST', `/api/library/sessions/${s.id}/package/begin`, { body: { folderId: 'PKGFOLDER1', totalBytes: 100 } });
  const done = await s.call('POST', `/api/library/sessions/${s.id}/package/commit`, { body: { folderId: 'PKGFOLDER1', size: 900, lengthSeconds: 60, files: [{ path: 'greenroom-share.json', id: 'mani', size: 50 }], ...extra } });
  assert.equal(done.status, 200);
  s.w.now += 11 * MIN;
  return s;
}
const youtubed = async (s, id = 'abcdefghijk') => { await s.call('POST', `/api/library/sessions/${s.id}/video`, { body: { youtube: id } }); };
const later = (s) => { s.w.now += 2 * MIN; };
const assertDeleted = (r) => { assert.equal(r.status, 404); assert.deepEqual([r.body.code, r.body.error], ['deleted', 'This video was deleted.']); };

for (const [name, how] of [
  ['the folder is not there', (w) => { delete w.folders.PKGFOLDER1; }],
  ['the folder is in the trash', (w) => { w.folderStatus.PKGFOLDER1 = '51'; }],
  ['the video is no longer listed', (w) => { w.folders.PKGFOLDER1 = w.folders.PKGFOLDER1.filter((f) => f.id !== 'vid1'); }],
  ['the video is listed as trashed', (w) => { w.trashed.vid1 = '51'; }],
]) {
  test(`WorkDrive: ${name}: deleted everywhere, and a restore shows by itself`, async () => {
    const s = await published();
    assert.equal((await s.get('/preview')).status, 200);
    const before = JSON.stringify(s.w.folders), was = { ...s.w.folderStatus };
    how(s.w); later(s);
    assertDeleted(await s.get('/preview'));
    assert.equal((await s.get()).body.session.cloud.gone, true);
    assert.equal((await s.row()).cloud.gone, true);
    assert.equal((await s.call('GET', '/api/library/packages')).body.packages[0].gone, true);
    assert.equal(s.mark(), -1);
    s.w.folders = JSON.parse(before); s.w.folderStatus = was; s.w.trashed = {}; later(s);
    assert.equal((await s.row()).cloud.gone, undefined, 'the list alone sees the restore');
    assert.ok(s.mark() >= 0);
    assert.equal((await s.get('/preview')).status, 200);
  });
}

test('trouble is not deletion', async () => {
  for (const fail of [401, 403, 429, 500, 503, 'network']) {
    const s = await published();
    s.w.fail = fail;
    assert.notEqual((await s.get('/preview')).body.code, 'deleted', String(fail));
    assert.equal((await s.get()).body.session.cloud.gone, undefined, String(fail));
    assert.ok(s.mark() >= 0);
  }
  const s = await published();
  delete s.w.folders.PKGFOLDER1; s.w.connected = false;
  assert.equal((await s.get('/preview')).body.code, 'owner_not_connected');
  assert.equal((await s.row()).cloud.gone, undefined);
});

test('an empty listing straight after an upload, a copy being uploaded, and a manifest with no video are not deletion', async () => {
  const fresh = await published();
  fresh.w.now -= 10 * MIN;
  fresh.w.folders.PKGFOLDER1 = [];
  assert.notEqual((await fresh.get('/preview')).body.code, 'deleted');
  const uploading = await published();
  await uploading.call('POST', `/api/library/sessions/${uploading.id}/package/begin`, { body: { totalBytes: 100 } });
  delete uploading.w.folders.PKGFOLDER1;
  assert.notEqual((await uploading.get('/preview')).body.code, 'deleted');
  const failed = await published();
  await failed.call('POST', `/api/library/sessions/${failed.id}/package/begin`, { body: { totalBytes: 100 } });
  await failed.call('POST', `/api/library/sessions/${failed.id}/package/fail`);
  failed.w.folders.PKGFOLDER1 = [];
  assertDeleted(await failed.get('/preview'));
  const pieces = await published();
  pieces.w.folders.PKGFOLDER1 = pieces.w.folders.PKGFOLDER1.filter((f) => f.id !== 'vid1');
  pieces.w.manifest = JSON.stringify({ files: [{ path: 'x layers/screen.mov', size: 1 }] });
  assert.notEqual((await pieces.get('/preview')).body.code, 'deleted');
});

test('nothing is looked for when only the list is read', async () => {
  const s = await published();
  await youtubed(s);
  delete s.w.folders.PKGFOLDER1; s.w.youtube = 404;
  const row = await s.row();
  assert.deepEqual([row.cloud.gone, row.youtubeGone, s.w.youtubeAsked.length], [undefined, undefined, 0]);
});

// "Upload again": the Mac's begin with a new folder on the same session, then commit. Someone was sent it, and it had working folders.
async function replacing() {
  const s = await published();
  await s.call('POST', `/api/library/sessions/${s.id}/share`, { body: { email: 'vic@x.org', role: 'view' } });
  await s.lib.update('LibPackage', s.backend.tables.LibPackage[0].id, { versions_id: 'oldv', media_id: 'oldm', renders_id: 'oldr' });
  s.old = s.w.folders.PKGFOLDER1; delete s.w.folders.PKGFOLDER1;
  s.w.folders.PKGFOLDER2 = [];
  later(s);
  assertDeleted(await s.get('/preview'));
  s.base = `/api/library/sessions/${s.id}/package`;
  assert.equal((await s.call('POST', s.base + '/begin', { body: { folderId: 'PKGFOLDER2', totalBytes: 100 } })).status, 200);
  s.pkg = () => s.backend.tables.LibPackage[0];
  return s;
}
const stillDeleted = async (s) => {
  later(s);
  assertDeleted(await s.get('/preview'));
  assert.equal((await s.get()).body.session.cloud.gone, true);
  assert.equal((await s.row()).cloud.gone, true);
  assert.equal((await s.row()).cloud.percent, null);
  assert.deepEqual([s.pkg().folder_id, s.pkg().versions_id], ['PKGFOLDER1', 'oldv']);
};
const restore = async (s) => {
  s.w.folders.PKGFOLDER1 = s.old; later(s);
  assert.equal((await s.row()).cloud.gone, undefined);
  assert.equal((await s.get('/preview')).status, 200);
  assert.equal(s.pkg().folder_id, 'PKGFOLDER1');
};

test('a new copy stopped half way: still deleted, on the old folder, and a restore there plays', async () => {
  for (const stop of ['cancel', 'fail']) {
    const s = await replacing();
    await s.call('POST', s.base + '/progress', { body: { doneBytes: 50, totalBytes: 100 } });
    s.w.folders.PKGFOLDER2 = [{ id: 'mani2', name: 'greenroom-share.json', size: 5 }];
    await stillDeleted(s);
    assert.equal((await s.call('POST', s.base + '/' + stop)).status, 200);
    await stillDeleted(s);
    await restore(s);
  }
});

test('a new copy abandoned: still deleted long after, and a restore is noticed with the upload never ended', async () => {
  const s = await replacing();
  s.w.now += 24 * 60 * MIN;
  await stillDeleted(s);
  await restore(s);
});

test('a new copy finished: it is the copy, with the same people and none of the old folder’s ids', async () => {
  const s = await replacing();
  await s.call('POST', s.base + '/progress', { body: { doneBytes: 100, totalBytes: 100 } });
  await stillDeleted(s);
  s.w.folders.PKGFOLDER2 = [{ id: 'mani', name: 'greenroom-share.json', size: 50 }, VIDEO, { id: 'v2', name: 'versions', size: 0 }];
  const done = await s.call('POST', s.base + '/commit', { body: { folderId: 'PKGFOLDER2', size: 900, lengthSeconds: 60, files: [{ path: 'greenroom-share.json', id: 'mani', size: 50 }] } });
  assert.equal(done.status, 200);
  assert.equal(s.pkg().folder_id, 'PKGFOLDER2');
  assert.ok(!['oldv', 'oldm', 'oldr'].some((x) => [s.pkg().versions_id, s.pkg().media_id, s.pkg().renders_id].includes(x)));
  assert.equal((await s.row()).cloud.gone, undefined);
  assert.equal((await s.get('/preview')).status, 200);
  assert.ok(s.backend.tables.LibAccess.some((a) => a.email === 'vic@x.org'));
});

test('an ordinary update and a first upload are as before: the folder is taken at begin', async () => {
  const s = await published();
  await s.call('POST', `/api/library/sessions/${s.id}/package/begin`, { body: { folderId: 'PKGFOLDER2', totalBytes: 100 } });
  assert.deepEqual([s.backend.tables.LibPackage[0].folder_id, s.mark()], ['PKGFOLDER2', 0]);
});

test('YouTube gone with a WorkDrive copy: the copy plays; only the video id is sent', async () => {
  const s = await published();
  await youtubed(s);
  s.w.youtube = 404;
  const d = await s.get();
  assert.equal(d.body.session.youtubeGone, true);
  assert.equal(d.body.session.youtubeId, 'abcdefghijk', 'the link itself is kept');
  assert.equal(d.body.recording, null, 'the mark is no part of the recording');
  assert.equal((await s.row()).youtubeGone, true);
  assert.equal((await s.get('/preview')).status, 200);
  const [ask] = s.w.youtubeAsked;
  assert.equal(ask.url, G.youtubeAsk('abcdefghijk'));
  assert.deepEqual(Object.keys(ask.o.headers), ['Accept']);
  s.w.youtube = 200; later(s);
  assert.equal((await s.row()).youtubeGone, undefined);
});

test('YouTube: private, not embeddable, unsure or just uploaded is not gone; another video clears the mark', async () => {
  for (const status of [200, 401, 403, 400, 429, 500, 0]) {
    const s = await published();
    await youtubed(s); s.w.youtube = status;
    assert.equal((await s.get()).body.session.youtubeGone, undefined, String(status));
  }
  const s = await published();
  await youtubed(s); s.w.youtube = 404;
  await s.lib.insert('YouTubeJob', { session: s.id, state: 'done', video_id: 'abcdefghijk', updated: s.w.now });
  assert.equal((await s.get()).body.session.youtubeGone, undefined, 'it may still be processing');
  s.w.now += 2 * 60 * MIN;
  assert.equal((await s.get()).body.session.youtubeGone, true);
  await youtubed(s, 'zzzzzzzzzzz');
  assert.equal((await s.row()).youtubeGone, undefined);
});

test('both gone, or YouTube gone with no copy here: the preview says deleted', async () => {
  const both = await published();
  await youtubed(both); both.w.youtube = 404; delete both.w.folders.PKGFOLDER1;
  assertDeleted(await both.get('/preview'));
  const only = setup();
  only.id = (await only.call('POST', '/api/library/packages', { body: { key: 'k9' } })).body.id;
  await youtubed(only); only.w.youtube = 404;
  assertDeleted(await only.get('/preview'));
});

test('a link open to anyone says the same, and plays again after a restore', async () => {
  const s = await published();
  const made = await s.links.owner({ method: 'POST', req: { user: ADA, headers: PAGE }, sessionId: s.id, body: { on: true } });
  const view = () => s.links.view({ req: { headers: {} }, token: made.body.token, ip: '1.1.1.1' });
  assert.equal((await view()).status, 200);
  s.w.folderStatus.PKGFOLDER1 = '51'; later(s);
  assertDeleted(await view());
  delete s.w.folderStatus.PKGFOLDER1; later(s);
  assert.equal((await view()).status, 200);
});

test('the mark in the timeline keeps the recording, and is given up rather than lose it', () => {
  const rec = JSON.stringify({ v: 1, clips: [] });
  const marked = G.timelineWith(rec, 'abcdefghijk');
  assert.deepEqual(TL.parseRecording(marked), { v: 1, clips: [] });
  assert.equal(G.timelineWith(marked, ''), rec);
  assert.equal(G.timelineWith(G.timelineWith('', 'abcdefghijk'), ''), '');
  assert.equal(G.timelineWith('not json', 'abcdefghijk'), null);
  assert.equal(G.timelineWith(JSON.stringify({ v: 1, x: 'x'.repeat(9880) }), 'abcdefghijk'), null);
});

test('the web pages: what plays and what is said', () => {
  const owner = { you: { role: 'owner' } }, viewer = { you: { role: 'view' } };
  const s = (who, more) => ({ ...who, hasPackage: true, cloud: { ready: true, state: 'ready' }, ...more });
  const wdGone = { cloud: { ready: true, state: 'ready', gone: true } };
  assert.deepEqual(V.stage(s(viewer, wdGone), ''), { kind: 'deleted', words: 'This video was deleted.', line: '' });
  assert.equal(V.stage(s(owner, wdGone), '').words, 'Deleted from the cloud');
  assert.equal(V.stage(s(viewer, { youtubeGone: true }), 'y').kind, 'cloud');
  assert.equal(V.stage(s(viewer, wdGone), 'y').kind, 'youtube');
  assert.equal(V.stage(s(viewer, { ...wdGone, youtubeGone: true }), 'y').kind, 'deleted');
  assert.equal(V.stage({ ...owner, youtubeGone: true }, 'y').words, 'Deleted from YouTube');
  assert.equal(V.gone(s(owner, { youtubeGone: true }), { kind: 'cloud' }), 'Deleted from YouTube');
  assert.equal(V.gone(s(viewer, { youtubeGone: true }), { kind: 'cloud' }), '');
  assert.equal(V.gone(s(owner, wdGone), { kind: 'youtube' }), 'Deleted from the cloud');
  assert.equal(L.video({ youtubeId: 'abcdefghijk', youtubeGone: true, hasPackage: true, cloud: {} }), 'cloud');
  assert.equal(L.video({ hasPackage: true, cloud: { gone: true } }), 'none');
  assert.equal(L.noVideo({ code: 'deleted' }), 'This video was deleted.');
  const [card] = R.recordings([{ id: '1', ended: 61000, started: 1000, youtubeId: 'abcdefghijk', youtubeGone: true, hasPackage: true, cloud: { gone: true, thumb: '/t' } }], 70000);
  assert.equal(card.thumb, '');
});
