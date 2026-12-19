'use strict';
// The source of truth for a cloud copy (workdrive-sharing.md W140 on): the state machine, the commit that verifies WorkDrive,
// cancel and failure, a quiet upload reading as stale, and the list thumbnail.
const test = require('node:test');
const assert = require('node:assert/strict');
const { Readable } = require('node:stream');
const S = require('../appsail/package-state');
const R = require('../appsail/packages-rules');
const { makeAuth } = require('../appsail/auth');
const { makeLibrary } = require('../appsail/library');
const { makePackages } = require('../appsail/packages');
const { WdError } = require('../appsail/workdrive');
const { fakeLib } = require('./helpers-lib');

const ADA = { user_id: 1, email_id: 'ada@x.org', first_name: 'Ada', last_name: 'L' };
const VIC = { user_id: 3, email_id: 'vic@x.org', first_name: 'Vic' };
const OUT = { user_id: 4, email_id: 'out@x.org', first_name: 'Out' };
const PAGE = { 'x-greenroom': '1' };
const T0 = 1_700_000_000_000;
const ENV = { ZOHO_CLIENT_SECRET: 'test-secret' };

// ---- pure: every transition, legal and not
const row = (state, extra = {}) => ({ state, folder_id: 'F', committed: 0, up_done: 0, up_total: 0, up_at: T0, created: T0, ...extra });
test('the table: each event is allowed from exactly these states', () => {
  const events = Object.keys(S.TRANSITIONS);
  for (const e of events) for (const from of S.STATES) {
    const r = S.apply(row(from, { committed: from === 'ready' ? 1 : 0 }), e, T0 + 1, { totalBytes: 10, doneBytes: 5 });
    assert.equal(r.ok, S.TRANSITIONS[e].from.includes(from), `${from} --${e}-->`);
    if (!r.ok) assert.equal(r.code, 'illegal_transition');
  }
});
test('illegal ones in words: a commit never skips begin; a ready copy cannot be canceled or failed; canceled and failed cannot commit', () => {
  for (const from of ['pending', 'canceled', 'failed', 'ready']) assert.equal(S.apply(row(from), 'commit', T0).ok, false, `commit from ${from}`);
  for (const e of ['cancel', 'fail', 'progress']) assert.equal(S.apply(row('ready', { committed: 5 }), e, T0).ok, false, `${e} from ready`);
  assert.equal(S.apply(row('canceled'), 'cancel', T0).ok, false);
  assert.equal(S.apply(row('pending'), 'progress', T0).ok, false);
  assert.equal(S.apply(row('uploading'), 'commit', T0).to, 'ready');
});
test('begin resets progress; progress is clamped; commit stamps committed and the poster; a first cancel removes the row, an update cancel does not', () => {
  const b = S.apply(row('pending'), 'begin', T0 + 5, { totalBytes: 1000, folderId: 'NEWFOLDER1' });
  assert.deepEqual(b.patch, { state: 'uploading', up_at: T0 + 5, up_done: 0, up_total: 1000, folder_id: 'NEWFOLDER1' });
  const p = S.apply(row('uploading', { up_total: 1000 }), 'progress', T0 + 9, { doneBytes: 5000 });
  assert.equal(p.patch.up_done, 1000);
  const c = S.apply(row('uploading', { up_total: 1000 }), 'commit', T0 + 20, { folder_id: 'F', size: 7, poster_id: 'P1' });
  assert.equal(c.patch.committed, T0 + 20); assert.equal(c.patch.poster_id, 'P1'); assert.equal(c.patch.state, 'ready');
  const first = S.apply(row('uploading'), 'cancel', T0);
  assert.equal(first.remove, true);
  const upd = S.apply(row('uploading', { committed: T0 - 5000 }), 'cancel', T0);
  assert.equal(upd.remove, undefined); assert.equal(upd.patch.state, 'canceled');
});
test('derive: ready only with a commit; a ready copy being updated stays ready; a quiet upload is stale; legacy rows bridge', () => {
  assert.deepEqual([S.derive(row('uploading', { up_done: 420, up_total: 1000 }), T0 + 1000).state, S.derive(row('uploading', { up_done: 420, up_total: 1000 }), T0 + 1000).percent], ['uploading', 42]);
  assert.equal(S.derive(row('uploading'), T0 + S.STALE_MS + 1).state, 'stale');
  assert.equal(S.derive(row('pending'), T0 + S.STALE_MS + 1).state, 'stale');
  assert.equal(S.derive(row('uploading'), T0 + S.STALE_MS).state, 'uploading', 'exactly at the limit is still alive');
  const withFolder = S.derive(row('uploading', { folder_id: 'F' }), T0 + 5);
  assert.equal(withFolder.ready, false, 'a folder id alone never makes a copy ready');
  const upd = S.derive(row('uploading', { committed: T0 - 1, up_done: 1, up_total: 4 }), T0 + 5);
  assert.deepEqual([upd.state, upd.ready, upd.updating, upd.percent], ['uploading', true, true, 25]);
  assert.equal(S.derive(row('canceled', { committed: T0 - 1 }), T0 + 5).ready, true, 'a canceled update leaves the previous version live');
  assert.equal(S.derive(row('canceled'), T0 + 5).ready, false);
  assert.equal(S.derive(row('failed'), T0 + 5).state, 'failed');
  assert.deepEqual([S.derive({ folder_id: 'F', updated: T0 }, T0 + 5).ready, S.derive({ folder_id: '', created: T0 }, T0 + 5).state], [true, 'pending']);
  assert.equal(S.derive(row('ready', { committed: 0 }), T0).ready, false);
});
test('words and verifyCommit', () => {
  assert.equal(S.words({ state: 'uploading', percent: 42 }), 'Uploading 42%');
  assert.equal(S.words({ state: 'canceled' }), 'Upload canceled');
  assert.equal(S.words({ state: 'stale' }), "Upload didn't finish");
  assert.equal(S.words({ state: 'ready' }), 'In the cloud');
  const tree = [{ path: 'greenroom-share.json', id: 'm', size: 50 }, { path: 'Take.mp4', id: 'v', size: 900 }, { path: 'poster.jpg', id: 'p', size: 30 }];
  const ok = S.verifyCommit([{ path: 'greenroom-share.json', id: 'm', size: 50 }, { path: 'Take.mp4', id: 'v', size: 900 }, { path: 'poster.jpg', id: 'p', size: 30, poster: true }], tree);
  assert.deepEqual(ok, { ok: true, posterId: 'p' });
  assert.equal(S.verifyCommit([{ path: 'Take.mp4', size: 900 }], tree).ok, false, 'no manifest');
  assert.equal(S.verifyCommit([{ path: 'greenroom-share.json', size: 50 }, { path: 'Take.mp4', size: 899 }], tree).ok, false, 'wrong size');
  assert.equal(S.verifyCommit([{ path: 'greenroom-share.json', size: 50 }, { path: 'Gone.mp4', size: 1 }], tree).ok, false, 'missing');
  assert.equal(S.verifyCommit([{ path: 'greenroom-share.json', id: 'zzz', size: 50 }], tree).ok, false, 'another file id');
  assert.equal(S.verifyCommit([], tree).ok, false);
});

// ---- through the library
function setup({ tree = null } = {}) {
  const { lib, backend } = fakeLib();
  const auth = makeAuth({ lookup: async (req) => req.user || null, libFor: () => lib });
  const now = { v: T0 };
  const wd = { calls: [], files: tree || [{ id: 'm', name: 'greenroom-share.json', size: 50 }, { id: 'v', name: 'Take.mp4', size: 900 }, { id: 'p', name: 'poster.jpg', size: 6 }], connected: true };
  const jres = (json, status = 200) => ({ ok: status < 400, status, json: async () => json, arrayBuffer: async () => Buffer.from('JPEGDATA') });
  const fetch = async (url, o = {}) => {
    wd.calls.push({ url, method: o.method, auth: o.headers && o.headers.Authorization });
    let m;
    if (o.method === 'GET' && (m = /\/files\/([^/?]+)\/files\?/.exec(url))) return jres({ data: m[1] === 'FOLDER0001' ? wd.files.map((f) => ({ id: f.id, attributes: { name: f.name, is_folder: false, storage_info: { size_in_bytes: f.size } } })) : [] });
    if (o.method === 'GET' && /\/files\/FOLDER0001$/.test(url)) return jres({ data: { id: 'FOLDER0001' } });
    if (o.method === 'GET' && /\/v1\/workdrive\/download\/p$/.test(url)) return jres('x');
    if (o.method === 'PATCH') { wd.trashed = url; return jres({ data: {} }); }
    return jres({}, 404);
  };
  const workdrive = { async tokenFor() { if (!wd.connected) throw new WdError(409, 'not_connected', 'x'); return { accessToken: 'OWNER-TOKEN', dc: 'in', api: 'https://www.zohoapis.in', upload: 'u', download: 'https://download.zoho.in' }; } };
  const packages = makePackages({ libFor: () => lib, workdrive, fetch, clock: () => now.v, env: ENV });
  const library = makeLibrary({ auth, libFor: () => lib, packages, crewFor: () => [] });
  const call = (user, method, path, body) => library.handle({ method, path, req: { user, headers: PAGE }, headers: PAGE, body: body || {}, store: {}, now: now.v });
  return { call, backend, now, wd, packages, lib };
}
const pk = (id, tail) => `/api/library/sessions/${id}/package/${tail}`;
const FILES = [{ path: 'greenroom-share.json', id: 'm', size: 50 }, { path: 'Take.mp4', id: 'v', size: 900 }, { path: 'poster.jpg', id: 'p', size: 6, poster: true }];
async function created(s) { return (await s.call(ADA, 'POST', '/api/library/packages', { key: 'k1', title: 'T', lengthSeconds: 60 })).body.id; }
async function commit(s, id) {
  await s.call(ADA, 'POST', pk(id, 'begin'), { folderId: 'FOLDER0001', totalBytes: 936 });
  return s.call(ADA, 'POST', pk(id, 'commit'), { folderId: 'FOLDER0001', size: 936, lengthSeconds: 60, fileCount: 3, files: FILES });
}
const cloud = async (s, id) => (await s.call(ADA, 'GET', '/api/library/sessions')).body.sessions.find((x) => x.id === id).cloud;

test('a new session is pending, not in the cloud: ready comes only from commit', async () => {
  const s = setup();
  const id = await created(s);
  const c = await cloud(s, id);
  assert.deepEqual([c.state, c.ready], ['pending', false]);
  assert.equal((await s.call(ADA, 'GET', `/api/library/sessions/${id}`)).body.session.hasPackage, false);
  assert.equal((await s.call(ADA, 'GET', `/api/library/sessions/${id}/preview`)).status, 404);
  assert.equal((await s.call(ADA, 'POST', pk(id, 'commit'), { folderId: 'FOLDER0001', files: FILES })).body.code, 'illegal_transition', 'commit before begin');
  assert.equal((await s.call(ADA, 'POST', pk(id, 'progress'), { doneBytes: 1, totalBytes: 2 })).status, 409);
  await s.call(ADA, 'POST', pk(id, 'begin'), { folderId: 'FOLDER0001', totalBytes: 1000 });
  assert.equal((await cloud(s, id)).ready, false, 'a folder id with an upload running is still not ready');
});
test('progress shows on the list; the stored folder id never makes it ready', async () => {
  const s = setup();
  const id = await created(s);
  await s.call(ADA, 'POST', pk(id, 'begin'), { folderId: 'FOLDER0001', totalBytes: 1000 });
  s.now.v += 30_000;
  assert.equal((await s.call(ADA, 'POST', pk(id, 'progress'), { doneBytes: 420, totalBytes: 1000 })).body.state, 'uploading');
  const c = await cloud(s, id);
  assert.deepEqual([c.state, c.percent, c.ready], ['uploading', 42, false]);
});
test('commit verifies WorkDrive: a missing or wrong-sized file fails the upload and nothing becomes ready', async () => {
  const s = setup({ tree: [{ id: 'm', name: 'greenroom-share.json', size: 50 }, { id: 'v', name: 'Take.mp4', size: 100 }] });
  const id = await created(s);
  const r = await commit(s, id);
  assert.equal(r.status, 409); assert.equal(r.body.code, 'verify_failed');
  const c = await cloud(s, id);
  assert.deepEqual([c.state, c.ready], ['failed', false]);
  assert.equal((await s.call(ADA, 'POST', pk(id, 'commit'), { folderId: 'FOLDER0001', files: FILES })).body.code, 'illegal_transition', 'a failed upload cannot commit without beginning again');
});
test('commit: ready, the poster id is kept, the list carries a thumbnail address; others see it only with access', async () => {
  const s = setup();
  const id = await created(s);
  assert.deepEqual((await commit(s, id)).body, { ok: true, removed: false, state: 'ready' });
  assert.equal(s.backend.tables.LibPackage[0].poster_id, 'p');
  const c = await cloud(s, id);
  assert.deepEqual([c.state, c.ready, c.percent], ['ready', true, null]);
  assert.match(c.thumb, new RegExp(`^/api/library/sessions/${id}/thumb\\?t=`));
  const again = await cloud(s, id); assert.equal(again.thumb, c.thumb, 'the same address within the hour (the browser keeps the picture)');
  s.now.v += 2 * 3600_000;
  assert.notEqual((await cloud(s, id)).thumb, c.thumb);
});
test('thumb: signed, bounded to its session and poster, access re-checked, never the token', async () => {
  const s = setup();
  const id = await created(s);
  await commit(s, id);
  const ticket = new URL((await cloud(s, id)).thumb, 'http://x').searchParams.get('t');
  const read = async (r) => { const out = []; for await (const c of r.body) out.push(c); r.done(); return Buffer.concat(out).toString(); };
  const ok = await s.packages.thumb({ sessionId: id, ticket, req: {} });
  assert.equal(ok.status, 200); assert.equal(ok.headers['Content-Type'], 'image/jpeg'); assert.match(ok.headers['Cache-Control'], /max-age=\d+/);
  assert.equal(await read(ok), 'JPEGDATA');
  assert.equal((await s.packages.thumb({ sessionId: '999', ticket, req: {} })).status, 403, 'another session');
  assert.equal((await s.packages.thumb({ sessionId: id, ticket: ticket.slice(0, -2) + 'xx', req: {} })).status, 403);
  const video = R.signPreview({ s: id, u: '1', e: 'ada@x.org', f: 'p', k: 'v' }, ENV, T0);
  assert.equal((await s.packages.thumb({ sessionId: id, ticket: video, req: {} })).status, 403, 'a video ticket is not a picture ticket');
  const other = R.signPreview({ s: id, u: '4', e: 'out@x.org', f: 'p', k: 't' }, ENV, T0, true);
  assert.equal((await s.packages.thumb({ sessionId: id, ticket: other, req: {} })).status, 404, 'no access');
  s.now.v += 3 * 3600_000;
  assert.equal((await s.packages.thumb({ sessionId: id, ticket, req: {} })).status, 403, 'expired');
});
test('cancel a FIRST upload: the session is forgotten and the partial folder trashed', async () => {
  const s = setup();
  const id = await created(s);
  await s.call(ADA, 'POST', pk(id, 'begin'), { folderId: 'FOLDER0001', totalBytes: 10 });
  const r = await s.call(ADA, 'POST', pk(id, 'cancel'), {});
  assert.deepEqual(r.body, { ok: true, removed: true });
  assert.match(s.wd.trashed, /files\/FOLDER0001$/);
  for (const t of ['LibPackage', 'LibSession', 'LibAccess']) assert.equal((s.backend.tables[t] || []).length, 0, t);
  assert.deepEqual((await s.call(ADA, 'GET', '/api/library/sessions')).body.sessions, []);
});
test('cancel an UPDATE: the previous version stays live and ready; the badge says the update was canceled', async () => {
  const s = setup();
  const id = await created(s);
  await commit(s, id);
  await s.call(ADA, 'POST', pk(id, 'begin'), { folderId: 'FOLDER0001', totalBytes: 50 });
  let c = await cloud(s, id);
  assert.deepEqual([c.ready, c.state, c.updating], [true, 'uploading', true]);
  assert.equal((await s.call(ADA, 'GET', `/api/library/sessions/${id}/preview`)).status, 200, 'the live copy still plays during an update');
  const r = await s.call(ADA, 'POST', pk(id, 'cancel'), {});
  assert.deepEqual(r.body, { ok: true, removed: false, state: 'canceled' });
  c = await cloud(s, id);
  assert.deepEqual([c.ready, c.state], [true, 'canceled']);
  assert.equal(s.wd.trashed, undefined, 'nothing in WorkDrive is trashed for an update');
  assert.equal(s.backend.tables.LibPackage[0].committed, T0, 'the commit time of the live version is untouched');
  assert.equal((await s.call(ADA, 'POST', pk(id, 'cancel'), {})).status, 409, 'cancel twice is refused');
  assert.equal((await commit(s, id)).body.state, 'ready', 'begin again, commit, ready');
});
test('the Mac quits mid-upload: with no progress for ten minutes it reads as stale, and a new begin brings it back', async () => {
  const s = setup();
  const id = await created(s);
  await s.call(ADA, 'POST', pk(id, 'begin'), { folderId: 'FOLDER0001', totalBytes: 10 });
  s.now.v += S.STALE_MS + 1000;
  let c = await cloud(s, id);
  assert.deepEqual([c.state, c.ready], ['stale', false]);
  assert.equal((await s.call(ADA, 'POST', pk(id, 'begin'), { totalBytes: 10 })).body.state, 'uploading');
  assert.equal((await cloud(s, id)).state, 'uploading');
});
test('fail: uploading -> failed; a ready copy cannot be failed; only the owner may drive it', async () => {
  const s = setup();
  const id = await created(s);
  await s.call(ADA, 'POST', pk(id, 'begin'), { folderId: 'FOLDER0001', totalBytes: 10 });
  await s.call(ADA, 'POST', `/api/library/sessions/${id}/share`, { email: 'vic@x.org' });
  assert.equal((await s.call(VIC, 'POST', pk(id, 'fail'), {})).status, 403);
  assert.equal((await s.call(OUT, 'POST', pk(id, 'fail'), {})).status, 404);
  assert.equal((await s.call(ADA, 'POST', pk(id, 'fail'), {})).body.state, 'failed');
  await commit(s, id);
  assert.equal((await s.call(ADA, 'POST', pk(id, 'fail'), {})).status, 409);
  assert.equal((await s.call(ADA, 'GET', pk(id, 'begin'))).status, 405);
});
