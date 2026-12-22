'use strict';
// Option C, branch 2 (docs/specs/workdrive-sharing.md W168 to W171): register a version an editor wrote straight to WorkDrive, renders,
// which video plays (preview and YouTube), and whose WorkDrive token reads. Fake WorkDrive keyed by token, so "whose token" is visible.
const test = require('node:test');
const assert = require('node:assert/strict');
const { Readable } = require('node:stream');
const R = require('../appsail/packages-rules');
const RR = require('../appsail/renders-rules');
const { makeAuth } = require('../appsail/auth');
const { makeLibrary } = require('../appsail/library');
const { makePackages } = require('../appsail/packages');
const { WdError } = require('../appsail/workdrive');
const { fakeLib } = require('./helpers-lib');

const ADA = { user_id: 1, email_id: 'ada@x.org', first_name: 'Ada', last_name: 'L' };
const MEERA = { user_id: 2, email_id: 'meera@x.org', first_name: 'Meera', last_name: 'Nair' };
const VIC = { user_id: 3, email_id: 'vic@x.org', first_name: 'Vic' };
const RAVI = { user_id: 5, email_id: 'ravi@x.org', first_name: 'Ravi' };   // can edit, but no active grant
const PAGE = { 'x-greenroom': '1' };
const T0 = 1_700_000_000_000;
const ENV = { ZOHO_CLIENT_SECRET: 'test-secret' };
const jres = (json, status = 200) => ({ ok: status < 400, status, json: async () => json });
const f = (path, size, id, extra) => ({ path, size, id: id || 'id-' + path, ...extra });

// ---- pure rules
test('pickPreview ignores the renders/ folder, even a render whose name says export', () => {
  const files = [f('Take 1.mp4', 900), f('renders/Meera export final.mp4', 99999)];
  const p = R.pickPreview(files);
  assert.deepEqual([p.kind, p.file.path], ['recording', 'Take 1.mp4']);
  assert.equal(R.pickPreview([f('renders/a.mp4', 5)]), null);
  assert.equal(R.isRenderPath('renders/a.mp4'), true); assert.equal(R.isRenderPath('Edited/renders.mp4'), false); assert.equal(R.isRenderPath('renders'), false);
});
test('pickPlay: the session choice, else the latest ready render, else the owner export, else the recording', () => {
  const files = [f('Take 1.mp4', 2000, 'REC'), f('Edited.mp4', 900, 'EXP'), f('renders/a.mp4', 10, 'FA'), f('renders/b.mp4', 20, 'FB'), f('renders/c.mp4', 30, 'FC')];
  const renders = [{ id: '1', state: 'ready', file_id: 'FA', made: 100 }, { id: '2', state: 'ready', file_id: 'FB', made: 200 }, { id: '3', state: 'uploading', file_id: 'FC', made: 300 }];
  const src = (a) => R.pickPlay({ files, renders, ...a }).source;
  assert.equal(src({ play: 'render:1' }), 'render:1', 'the choice wins');
  assert.equal(src({ play: '' }), 'render:2', 'latest READY render (an uploading one never plays)');
  assert.equal(src({ play: 'render:3' }), 'render:2', 'a choice that is not ready falls through');
  assert.equal(src({ play: 'render:99' }), 'render:2', 'a choice that is gone falls through');
  assert.equal(src({ play: 'export' }), 'export');
  assert.equal(src({ play: 'recording' }), 'recording');
  assert.equal(R.pickPlay({ files, renders: [], play: '' }).source, 'export');
  assert.equal(R.pickPlay({ files: [f('Take 1.mp4', 2000)], renders: [] }).source, 'recording');
  assert.equal(R.pickPlay({ files: [], renders: [] }), null);
  assert.equal(R.resolveSource('render:1', files.filter((x) => x.id !== 'FA'), renders), null, 'file gone from WorkDrive');
  assert.deepEqual(['export', 'recording', 'render:12', 'render:m3'].map((x) => !!R.parseSource(x)), [true, true, true, true]);
  for (const bad of ['', 'render:', 'render:x', 'Export', 'file:1', null, 5]) assert.equal(R.parseSource(bad), null, String(bad));
});
test('render rules: parse, stale after 30 minutes, transitions, visibility', () => {
  assert.deepEqual(RR.parseCreate({ name: 'Cut.mp4', size: 10, lengthSeconds: 5.9 }), { name: 'Cut.mp4', size: 10, lengthSeconds: 5 });
  for (const bad of [{ name: 'a/b.mp4', size: 1 }, { name: 'notes.txt', size: 1 }, { name: 'a.mp4', size: 0 }, { name: '.a.mp4', size: 1 }, {}, { name: 'a.mp4', size: 17 * 1073741824 }]) assert.ok(RR.parseCreate(bad).error, JSON.stringify(bad));
  const up = { id: '1', state: 'uploading', size: 100, up_done: 30, up_at: T0, made: T0, by_id: '2' };
  assert.equal(RR.derive(up, T0 + RR.STALE_MS), 'uploading');
  assert.equal(RR.derive(up, T0 + RR.STALE_MS + 1), 'failed');
  assert.equal(RR.derive({ ...up, state: 'ready' }, T0 + 9e9), 'ready');
  assert.equal(RR.apply(up, 'progress', T0 + 5, { doneBytes: 1e9 }).patch.up_done, 100, 'never more than the size');
  assert.equal(RR.apply(up, 'progress', T0 + RR.STALE_MS + 1, { doneBytes: 5 }).ok, false, 'a stale one does not wake up');
  assert.equal(RR.apply({ ...up, state: 'ready' }, 'cancel', T0).ok, false);
  assert.equal(RR.view(up, T0, '2').percent, 30);
  assert.equal(RR.visible(up, T0, { meId: '9', isOwner: false }), false);
  assert.equal(RR.visible(up, T0, { meId: '2', isOwner: false }), true);
  assert.equal(RR.visible(up, T0, { meId: '9', isOwner: true }), true);
  assert.equal(RR.visible({ ...up, state: 'canceled' }, T0, { meId: '2', isOwner: true }), false);
  assert.equal(RR.latestReady([{ id: '1', state: 'ready', made: 1 }, { id: '2', state: 'ready', made: 2 }, { id: '3', state: 'uploading', made: 3, up_at: T0 }], T0), 'render:2');
});

// ---- the world: Ada owns, Meera can edit (active), Ravi can edit (not active), Vic can view
function world({ missing = [], files = {} } = {}) {
  const { lib, backend } = fakeLib({ missing });
  const auth = makeAuth({ lookup: async (req) => req.user || null, libFor: () => lib });
  const st = { mails: [], noTok: new Set(), texts: { MANIF1: '{"files":[]}' }, ownerUp: true, calls: [], trashed: [], now: T0 + 60_000, uploads: 0 };
  const dir = (id, name) => ({ id, name, folder: true });
  const tree = {
    PKGFOLDER1: [{ id: 'MANIF1', name: 'greenroom-share.json', size: 50 }, dir('VERS01', 'versions'), dir('MED001', 'shared-media'), dir('REN001', 'renders'), dir('LAY001', 'Take 1 layers'),
      { id: 'EXPID1', name: 'Edited.mp4', size: 900 }, { id: 'RECID1', name: 'Take 1.mp4', size: 2000 }, { id: 'POSTR1', name: 'poster.jpg', size: 10 }],
    VERS01: [], MED001: [], REN001: [], LAY001: [{ id: 'CAMID1', name: 'camera.mov', size: 5000 }], ...files,
  };
  const tok = { 1: 'OWNER-TOKEN', 2: 'MEERA-TOKEN', 3: 'VIC-TOKEN', 5: 'RAVI-TOKEN' };
  const kids = (id) => (tree[id] || []).map((c) => ({ id: c.id, attributes: { name: c.name, is_folder: !!c.folder, storage_info: { size_in_bytes: c.size || 0 } } }));
  const bytes = Buffer.alloc(5000, 9);
  const fetch = async (url, o = {}) => {
    const a = o.headers && o.headers.Authorization;
    st.calls.push({ url, method: o.method, auth: a, range: o.headers && o.headers.Range });
    let m;
    if (o.method === 'GET' && (m = /\/files\/([^/?]+)\/files\?/.exec(url))) return jres({ data: kids(m[1]) });
    if (o.method === 'GET' && (m = /\/files\/([^/?]+)$/.exec(url))) return tree[m[1]] ? jres({ data: { id: m[1] } }) : jres({}, 404);
    if (o.method === 'PATCH' && (m = /\/files\/([^/?]+)$/.exec(url))) { st.trashed.push({ id: m[1], auth: a }); return jres({ data: {} }); }
    if (o.method === 'GET' && (m = /\/v1\/workdrive\/download\/([^/?]+)$/.exec(url)) && st.texts[m[1]] !== undefined && !(o.headers && o.headers.Range)) { const b = Buffer.from(st.texts[m[1]]); return { ok: true, status: 200, arrayBuffer: async () => b.buffer.slice(b.byteOffset, b.byteOffset + b.length) }; }
    if (o.method === 'GET' && /\/v1\/workdrive\/download\//.test(url)) { const r = /bytes=(\d+)-(\d+)/.exec(o.headers.Range); return { ok: true, status: 206, headers: new Map([['content-range', `bytes ${r[1]}-${Math.min(Number(r[2]), 4999)}/5000`]]), body: Readable.from([bytes.subarray(Number(r[1]), Math.min(Number(r[2]), 4999) + 1)]) }; }
    return jres({}, 404);
  };
  const workdrive = { async tokenFor(uid) {
    if (String(uid) === '1' && !st.ownerUp) throw new WdError(409, 'reconnect', 'x');
    if (!tok[uid] || st.noTok.has(String(uid))) throw new WdError(409, 'not_connected', 'x');
    return { accessToken: tok[uid], dc: 'in', api: 'https://www.zohoapis.in', upload: 'https://upload.zoho.in', download: 'https://download.zoho.in' };
  } };
  const packages = makePackages({ libFor: () => lib, workdrive, auth, fetch, clock: () => st.now, env: ENV, notifyOwner: async (m) => { st.mails.push(m); } });
  const library = makeLibrary({ auth, libFor: () => lib, packages, crewFor: () => [] });
  const call = (user, method, path, body, query) => library.handle({ method, path, req: { user, headers: PAGE }, headers: PAGE, body: body || {}, query: query || {}, store: {}, now: st.now });
  return { lib, backend, st, tree, packages, library, call, auth, workdrive };
}
async function published(w) {
  const c = await w.call(ADA, 'POST', '/api/library/packages', { key: 'k1', title: 'T', lengthSeconds: 60 });
  const id = c.body.id, base = `/api/library/sessions/${id}/package`;
  await w.call(ADA, 'POST', base + '/begin', { folderId: 'PKGFOLDER1', totalBytes: 1 });
  const done = await w.call(ADA, 'POST', base + '/commit', { folderId: 'PKGFOLDER1', size: 1, lengthSeconds: 60, fileCount: 1, files: [{ path: 'greenroom-share.json', id: 'MANIF1', size: 50 }] });
  assert.equal(done.status, 200, JSON.stringify(done.body));
  await w.lib.insert('LibAccess', { session: id, email: 'meera@x.org', role: 'editor', invited_by: '1' });
  await w.lib.insert('LibGrant', { session: id, email: 'meera@x.org', state: 'active', zoho_email: 'meera@x.org', perm_id: 'P1' });
  await w.lib.insert('LibAccess', { session: id, email: 'ravi@x.org', role: 'editor', invited_by: '1' });
  await w.lib.insert('LibGrant', { session: id, email: 'ravi@x.org', state: 'refused', code: 'R910' });
  await w.lib.insert('LibAccess', { session: id, email: 'vic@x.org', role: 'invited', invited_by: '1' });
  return id;
}
const S = (id) => `/api/library/sessions/${id}`;
const ticketOf = (url) => new URL(url, 'http://x').searchParams.get('t');
async function drain(r) { const chunks = []; if (r.body) for await (const c of r.body) chunks.push(Buffer.from(c)); r.done(); return Buffer.concat(chunks); }

// ---- W168: register
test('register: an editor who wrote the version with their own token; LibVersion keeps who, size and media; again is the same version', async () => {
  const w = world(); const id = await published(w);
  w.tree.VERS01.push({ id: 'VFILE01', name: '20261219T101500Z-Meera-cut', size: 321 });
  w.tree.MED001.push({ id: 'MFILE01', name: 'ab12cd34-music.mp3', size: 777 });
  const body = { fileId: 'VFILE01', name: '20261219T101500Z-Meera-cut', size: 321, media: [{ path: 'shared-media/ab12cd34-music.mp3', id: 'MFILE01', size: 777 }, { path: 'Take 1 layers/camera.mov', id: 'CAMID1', size: 5000 }] };
  w.st.calls.length = 0; w.st.ownerUp = false;   // the owner's connection is broken: Meera's own token carries this
  const r = await w.call(MEERA, 'POST', S(id) + '/package/versions/register', body);
  assert.equal(r.status, 200, JSON.stringify(r.body)); assert.equal(r.body.existing, false);
  assert.ok(w.st.calls.length > 0 && w.st.calls.every((c) => c.auth === 'Zoho-oauthtoken MEERA-TOKEN'), 'only her token was used');
  const v = (await w.lib.select('LibVersion', { session: id }))[0];
  assert.deepEqual([v.file_id, v.size, v.by_email, v.by_name], ['VFILE01', 321, 'meera@x.org', 'Meera Nair']);
  assert.deepEqual(JSON.parse(v.media).map((m) => m.id), ['MFILE01', 'CAMID1']);
  const again = await w.call(MEERA, 'POST', S(id) + '/package/versions/register', body);
  assert.deepEqual([again.status, again.body.id, again.body.existing], [200, r.body.id, true]);
  assert.equal((await w.lib.select('LibVersion', { session: id })).length, 1);
  w.st.ownerUp = true;
  const list = await w.call(ADA, 'GET', S(id) + '/package/versions');
  assert.equal(list.body.versions.length, 1);
  w.tree.VERS01.push({ id: 'VFILE01', name: 'x', size: 1 });
  assert.equal((await w.call(ADA, 'GET', S(id) + '/package/versions/' + r.body.id)).status, 502, 'reading the text needs a real download (not faked here)');
});
test('register: wrong parent folder, wrong size, a media file that is not there, an unknown file: all refused and nothing is written', async () => {
  const w = world(); const id = await published(w);
  w.tree.MED001.push({ id: 'MFILE01', name: 'ab12cd34-music.mp3', size: 777 });
  w.tree.VERS01.push({ id: 'VFILE01', name: 'v1', size: 10 });
  const url = S(id) + '/package/versions/register';
  const good = { fileId: 'VFILE01', name: 'v1', size: 10, media: [] };
  const cases = [
    ['wrong folder (shared-media)', { ...good, fileId: 'MFILE01', size: 777 }, 400, 'wrong_folder'],
    ['wrong folder (root)', { ...good, fileId: 'EXPID1', size: 900 }, 400, 'wrong_folder'],
    ['size mismatch', { ...good, size: 11 }, 409, 'size_mismatch'],
    ['not in WorkDrive', { ...good, fileId: 'NOPE001' }, 409, 'verify_failed'],
    ['media size mismatch', { ...good, media: [{ path: 'shared-media/ab12cd34-music.mp3', id: 'MFILE01', size: 1 }] }, 409, 'size_mismatch'],
    ['media path does not match its id', { ...good, media: [{ path: 'shared-media/other.mp3', id: 'MFILE01', size: 777 }] }, 409, 'verify_failed'],
    ['media missing', { ...good, media: [{ path: 'shared-media/zz.mp3', id: 'ZZZ0001', size: 1 }] }, 409, 'verify_failed'],
    ['bad media path', { ...good, media: [{ path: '../x', id: 'ZZZ0001', size: 1 }] }, 400, undefined],
    ['no size', { fileId: 'VFILE01' }, 400, undefined],
  ];
  for (const [label, body, status, code] of cases) { const r = await w.call(MEERA, 'POST', url, body); assert.equal(r.status, status, label + ' ' + JSON.stringify(r.body)); if (code) assert.equal(r.body.code, code, label); }
  assert.equal((await w.lib.select('LibVersion', { session: id })).length, 0);
});
test('register: owner yes; a viewer, an editor without an active grant, a stranger and the page-less caller no', async () => {
  const w = world(); const id = await published(w);
  w.tree.VERS01.push({ id: 'VFILE01', name: 'v1', size: 10 });
  const body = { fileId: 'VFILE01', name: 'v1', size: 10 };
  const url = S(id) + '/package/versions/register';
  assert.equal((await w.call(VIC, 'POST', url, body)).status, 403);
  const ravi = await w.call(RAVI, 'POST', url, body);
  assert.equal(ravi.status, 403); assert.equal(ravi.body.code, 'not_active');
  assert.equal((await w.call({ user_id: 9, email_id: 'out@x.org' }, 'POST', url, body)).status, 404);
  assert.equal((await w.library.handle({ method: 'POST', path: url, req: { user: MEERA, headers: {} }, headers: {}, body, store: {}, now: w.st.now })).status, 403);
  assert.equal((await w.call(ADA, 'POST', url, body)).status, 200);
});

// ---- W169: renders
test('renders: create, progress, commit; the list shows it with who and when; the cloud copy is touched', async () => {
  const w = world(); const id = await published(w);
  const c = await w.call(MEERA, 'POST', S(id) + '/renders', { name: 'Launch cut.mp4', size: 5000, lengthSeconds: 240 });
  assert.equal(c.status, 200, JSON.stringify(c.body));
  assert.deepEqual([c.body.existing, c.body.state, c.body.folderId], [false, 'uploading', 'REN001']);
  const rid = c.body.id, rurl = S(id) + '/renders/' + rid;
  const again = await w.call(MEERA, 'POST', S(id) + '/renders', { name: 'Launch cut.mp4', size: 5000 });
  assert.deepEqual([again.body.id, again.body.existing], [rid, true], 'a repeated create resumes the same row');
  const p = await w.call(MEERA, 'POST', rurl + '/progress', { doneBytes: 2500, fileId: 'RFILE01' });
  assert.deepEqual([p.status, p.body.percent], [200, 50]);
  assert.equal((await w.call(ADA, 'GET', S(id) + '/renders')).body.renders[0].percent, 50, 'the owner sees it while it goes');
  assert.equal((await w.call(VIC, 'GET', S(id) + '/renders')).body.renders.length, 0, 'a viewer does not');
  w.tree.REN001.push({ id: 'RFILE01', name: 'Launch cut.mp4', size: 5000 });
  const done = await w.call(MEERA, 'POST', rurl + '/commit', { fileId: 'RFILE01', size: 5000, lengthSeconds: 241 });
  assert.deepEqual([done.status, done.body.state, done.body.source], [200, 'ready', 'render:' + rid]);
  const again2 = await w.call(MEERA, 'POST', rurl + '/commit', { fileId: 'RFILE01' });
  assert.equal(again2.body.state, 'ready', 'commit twice is fine');
  const list = await w.call(VIC, 'GET', S(id) + '/renders');
  assert.deepEqual(list.body.renders.map((r) => [r.name, r.by, r.state, r.size, r.lengthSeconds, r.mine]), [['Launch cut.mp4', 'Meera Nair', 'ready', 5000, 241, false]]);
  assert.equal(list.body.default, 'render:' + rid); assert.deepEqual(list.body.sources, { export: true, recording: true });
  assert.ok(!JSON.stringify(list.body).includes('RFILE01') && !JSON.stringify(list.body).includes('@'), 'no file ids, no emails');
  const detail = await w.call(VIC, 'GET', S(id));
  assert.equal(detail.body.renders.length, 1); assert.equal(detail.body.play, '');
});
test('renders: commit checks the folder and the size; permission by role; the uploader owns progress; stale after 30 minutes', async () => {
  const w = world(); const id = await published(w);
  assert.equal((await w.call(VIC, 'POST', S(id) + '/renders', { name: 'a.mp4', size: 5 })).status, 403, 'a viewer cannot send');
  assert.equal((await w.call(RAVI, 'POST', S(id) + '/renders', { name: 'a.mp4', size: 5 })).status, 403, 'not an active editor');
  assert.equal((await w.call(MEERA, 'POST', S(id) + '/renders', { name: 'a.txt', size: 5 })).status, 400);
  const c = await w.call(MEERA, 'POST', S(id) + '/renders', { name: 'a.mp4', size: 5000 });
  const rurl = S(id) + '/renders/' + c.body.id;
  const commit = (b, user = MEERA) => w.call(user, 'POST', rurl + '/commit', b);
  assert.equal((await commit({ fileId: 'RFILE01', size: 5000 })).body.code, 'verify_failed', 'not in WorkDrive');
  w.tree.LAY001.push({ id: 'RFILE01', name: 'a.mp4', size: 5000 });
  assert.equal((await commit({ fileId: 'RFILE01', size: 5000 })).body.code, 'verify_failed', 'in another folder is not in renders/');
  w.tree.REN001.push({ id: 'RFILE02', name: 'a.mp4', size: 4000 });
  assert.equal((await commit({ fileId: 'RFILE02' })).body.code, 'verify_failed', 'still going: WorkDrive holds less');
  assert.equal((await commit({ fileId: 'RFILE02', size: 4000 })).body.code, 'size_mismatch', 'not the size announced');
  assert.equal((await commit({})).status, 400);
  assert.equal((await w.call(ADA, 'POST', rurl + '/progress', { doneBytes: 1 })).status, 403, 'even the owner cannot speak for the uploader');
  assert.equal((await commit({ fileId: 'RFILE02' }, ADA)).status, 403);
  assert.equal((await w.call(MEERA, 'POST', S(id) + '/renders/999/progress', {})).status, 404);
  assert.equal((await w.call(MEERA, 'POST', rurl + '/progress', { doneBytes: 10 })).status, 200);
  w.st.now += RR.STALE_MS + 1000;
  const late = await w.call(MEERA, 'POST', rurl + '/progress', { doneBytes: 20 });
  assert.deepEqual([late.status, late.body.code], [409, 'stale']);
  w.tree.REN001.push({ id: 'RFILE03', name: 'a.mp4', size: 5000 });
  assert.equal((await commit({ fileId: 'RFILE03', size: 5000 })).body.code, 'stale', 'a render that went quiet does not come back by itself');
  assert.equal((await w.lib.select('LibRender', { id: c.body.id }))[0].state, 'failed', 'and the row says so');
  const mine = await w.call(MEERA, 'GET', S(id) + '/renders');
  assert.equal(mine.body.renders[0].state, 'failed');
});
test('renders: cancel trashes the partial file (by the id given, else by name) and a canceled render vanishes; only the uploader or owner', async () => {
  const w = world(); const id = await published(w);
  const a = await w.call(MEERA, 'POST', S(id) + '/renders', { name: 'a.mp4', size: 5000 });
  await w.call(MEERA, 'POST', S(id) + '/renders/' + a.body.id + '/progress', { doneBytes: 100, fileId: 'PART001' });
  w.tree.REN001.push({ id: 'PART001', name: 'a.mp4', size: 100 });
  assert.equal((await w.call(VIC, 'POST', S(id) + '/renders/' + a.body.id + '/cancel', {})).status, 403);
  const x = await w.call(MEERA, 'POST', S(id) + '/renders/' + a.body.id + '/cancel', {});
  assert.deepEqual([x.status, x.body.state], [200, 'canceled']);
  assert.deepEqual(w.st.trashed, [{ id: 'PART001', auth: 'Zoho-oauthtoken MEERA-TOKEN' }]);
  assert.equal((await w.call(MEERA, 'GET', S(id) + '/renders')).body.renders.length, 0);
  const b = await w.call(MEERA, 'POST', S(id) + '/renders', { name: 'b.mp4', size: 10 });   // never said which file
  w.tree.REN001.push({ id: 'PART002', name: 'b.mp4', size: 3 });
  assert.equal((await w.call(ADA, 'POST', S(id) + '/renders/' + b.body.id + '/cancel', {})).status, 200, 'the owner may cancel too');
  assert.equal(w.st.trashed[1].id, 'PART002');
  assert.equal((await w.call(MEERA, 'POST', S(id) + '/renders/' + b.body.id + '/commit', { fileId: 'PART002' })).status, 409, 'canceled stays canceled');
});
test('renders: LibRender table missing is a clear 503, not a silent memory row', async () => {
  const w = world({ missing: ['LibRender'] }); const id = await published(w);
  const r = await w.call(ADA, 'POST', S(id) + '/renders', { name: 'a.mp4', size: 5 });
  assert.deepEqual([r.status, r.body.code], [503, 'not_ready']);
  assert.equal((await w.call(ADA, 'GET', S(id) + '/renders')).status, 200, 'listing still works');
});

// ---- W170: which video plays
async function withRenders(w, id) {
  const make = async (name, fileId, at) => {
    const c = await w.call(MEERA, 'POST', S(id) + '/renders', { name, size: 100 });
    w.tree.REN001.push({ id: fileId, name, size: 100 });
    w.st.now = at; await w.call(MEERA, 'POST', S(id) + '/renders/' + c.body.id + '/commit', { fileId }); return c.body.id;
  };
  const r1 = await make('one.mp4', 'RFILE01', T0 + 100_000);
  const r2 = await make('two.mp4', 'RFILE02', T0 + 200_000);
  return [r1, r2];
}
test('play: owner and editors choose; a viewer cannot; the preview follows the choice, a ?source= and the default order', async () => {
  const w = world(); const id = await published(w);
  assert.equal((await w.call(ADA, 'GET', S(id) + '/preview')).body.source, 'export', 'no render yet: the owner export beats the recording');
  assert.equal((await w.call(ADA, 'GET', S(id) + '/preview')).body.kind, 'export');
  const [r1, r2] = await withRenders(w, id);
  const pv = (user, q) => w.call(user, 'GET', S(id) + '/preview', {}, q);
  const latest = (await pv(VIC)).body;
  assert.deepEqual([latest.kind, latest.source, latest.name, latest.render.by], ['render', 'render:' + r2, 'two.mp4', 'Meera Nair']);
  assert.equal((await w.call(VIC, 'POST', S(id) + '/play', { source: 'render:' + r1 })).status, 403);
  assert.equal((await w.call(MEERA, 'POST', S(id) + '/play', { source: 'render:' + r1 })).status, 200);
  assert.equal((await w.lib.select('LibSession', { id }))[0].play, 'render:' + r1);
  assert.equal((await pv(VIC)).body.name, 'one.mp4', 'everyone gets the chosen one');
  assert.equal((await pv(VIC, { source: 'recording' })).body.name, 'Take 1.mp4', 'and anyone may ask for another');
  assert.equal((await pv(VIC, { source: 'render:999' })).body.code, 'no_source');
  assert.equal((await pv(VIC, { source: 'banana' })).status, 400);
  assert.equal((await w.call(ADA, 'POST', S(id) + '/play', { source: 'export' })).body.play, 'export');
  assert.equal((await pv(VIC)).body.name, 'Edited.mp4');
  assert.equal((await w.call(ADA, 'POST', S(id) + '/play', { source: 'render:999' })).status, 404, 'a render that is not there cannot be chosen');
  assert.equal((await w.call(ADA, 'POST', S(id) + '/play', { source: 'nonsense' })).status, 400);
  assert.equal((await w.call(ADA, 'POST', S(id) + '/play', { source: '' })).body.play, '');
  assert.equal((await pv(VIC)).body.name, 'two.mp4', 'cleared: automatic again');
  assert.equal((await w.call(VIC, 'POST', S(id) + '/play', { source: '' })).status, 403);
  assert.equal((await w.call({ user_id: 9, email_id: 'out@x.org' }, 'POST', S(id) + '/play', { source: '' })).status, 404);
  assert.equal((await w.library.handle({ method: 'POST', path: S(id) + '/play', req: { user: ADA, headers: {} }, headers: {}, body: { source: '' }, store: {}, now: w.st.now })).status, 403);
});
test('play: a LibSession without the play column is a clear 503', async () => {
  const w = world(); const id = await published(w);
  const real = w.lib.update;
  w.lib.update = async (t, i, patch) => (t === 'LibSession' && 'play' in patch ? undefined : real(t, i, patch));   // what a missing column does: swallowed
  const r = await w.call(ADA, 'POST', S(id) + '/play', { source: 'export' });
  assert.deepEqual([r.status, r.body.code], [503, 'not_ready']);
});

// ---- W171: whose token
test('tokens: the owner\'s serves everyone; with the owner broken an ACTIVE editor reads with their own; a viewer never gets anyone else\'s', async () => {
  const w = world(); const id = await published(w);
  w.st.calls.length = 0;
  assert.equal((await w.call(VIC, 'GET', S(id) + '/preview')).status, 200);
  assert.ok(w.st.calls.every((c) => c.auth === 'Zoho-oauthtoken OWNER-TOKEN'), 'viewers are served by the owner token');
  w.st.ownerUp = false; w.st.calls.length = 0;
  const vic = await w.call(VIC, 'GET', S(id) + '/preview');
  assert.deepEqual([vic.status, vic.body.code], [409, 'owner_not_connected']);
  assert.equal((await w.call(RAVI, 'GET', S(id) + '/preview')).body.code, 'owner_not_connected', 'an editor without an active grant has no WorkDrive access either');
  assert.equal(w.st.calls.length, 0, 'no WorkDrive call was made with anybody else\'s token for them');
  w.st.now += 61_000; w.st.calls.length = 0;   // past the one-minute tree cache, so her token is really used
  const meera = await w.call(MEERA, 'GET', S(id) + '/preview');
  assert.equal(meera.status, 200, JSON.stringify(meera.body));
  assert.ok(w.st.calls.length > 0 && w.st.calls.every((c) => c.auth === 'Zoho-oauthtoken MEERA-TOKEN'));
  // the address made with her token works only for her, signed in
  const t = ticketOf(meera.body.url);
  w.st.calls.length = 0;
  const bytes = await w.packages.stream({ sessionId: id, ticket: t, range: 'bytes=0-99', req: { user: MEERA } });
  assert.equal(bytes.status, 206); assert.equal((await drain(bytes)).length, 100);
  assert.ok(w.st.calls.filter((c) => /download/.test(c.url)).every((c) => c.auth === 'Zoho-oauthtoken MEERA-TOKEN'));
  for (const [label, req] of [['another user', { user: VIC }], ['nobody signed in', {}]]) {
    w.st.calls.length = 0;
    const r = await w.packages.stream({ sessionId: id, ticket: t, range: 'bytes=0-99', req });
    assert.equal(r.status, 403, label); await drain(r);
    assert.equal(w.st.calls.length, 0, label + ': WorkDrive is not asked');
  }
});
test('tokens: a ticket made with the owner token still streams for its holder as before (no self claim)', async () => {
  const w = world(); const id = await published(w);
  const pv = await w.call(VIC, 'GET', S(id) + '/preview');
  const claims = R.verifyPreview(ticketOf(pv.body.url), ENV, w.st.now);
  assert.equal(claims.o, undefined);
  const r = await w.packages.stream({ sessionId: id, ticket: ticketOf(pv.body.url), range: 'bytes=0-9', req: {} });
  assert.equal(r.status, 206); await drain(r);
});
test('videoFor: source order, strict sources, the editor\'s own token only when the owner is broken and only for an active editor', async () => {
  const w = world(); const id = await published(w);
  const row = (await w.lib.select('LibSession', { id }))[0];
  const grantOf = (u) => require('../appsail/session-access').makeSessionAccess({ lib: w.lib }).grantFor(row, { userId: String(u.user_id), email: u.email_id });
  const me = (u) => ({ userId: String(u.user_id), email: u.email_id, name: u.first_name });
  const vf = async (o) => w.packages.videoFor({ lib: w.lib, row, req: {}, ...o });
  assert.equal((await vf({})).source, 'export', 'legacy pick when no source is given');
  assert.equal((await vf({ source: '' })).source, 'export');
  const [, r2] = await withRenders(w, id);
  const d = await vf({ source: '' });
  assert.deepEqual([d.source, d.file.path, d.kind, d.as, d.legacySame], ['render:' + r2, 'renders/two.mp4', 'render', '', false]);
  assert.equal((await vf({})).file.path, 'Edited.mp4', 'old jobs keep the old pick');
  assert.equal((await vf({ source: 'recording' })).file.path, 'Take 1.mp4');
  assert.equal((await vf({ source: 'render:999' })).error.body.code, 'no_source');
  w.st.ownerUp = false;
  assert.equal((await vf({ source: '' })).error.body.code, 'owner_not_connected', 'no caller: the owner\'s trouble');
  const own = await vf({ source: '', me: me(MEERA), grant: await grantOf(MEERA) });
  assert.deepEqual([own.as, own.authorization, own.source], ['2', 'Zoho-oauthtoken MEERA-TOKEN', 'render:' + r2]);
  assert.equal((await vf({ source: '', me: me(VIC), grant: await grantOf(VIC) })).error.body.code, 'owner_not_connected', 'a viewer gets nothing');
  assert.equal((await vf({ source: '', me: me(RAVI), grant: await grantOf(RAVI) })).error.body.code, 'owner_not_connected', 'an inactive editor gets nothing');
  assert.equal((await vf({ source: '', me: me(ADA), grant: await grantOf(ADA) })).error.body.code, 'owner_not_connected', 'the owner has no other token');
  const job = await vf({ source: 'render:' + r2, asUser: '2' });   // a job that started that way keeps going with her token
  assert.deepEqual([job.as, job.authorization], ['2', 'Zoho-oauthtoken MEERA-TOKEN']);
  w.st.ownerUp = true;
  assert.equal((await vf({ source: '', me: me(MEERA), grant: await grantOf(MEERA) })).as, '', 'the owner\'s token again once it works');
});

// ---- time maps (docs/specs/time-maps.md TM9 to TM12)
const MAP = { v: 1, length: 10, segs: [{ takeNo: 1, src: [2000, 12000], out: 0, rate: 1 }] };
async function sendRender(w, id, extra) {
  const c = await w.call(MEERA, 'POST', S(id) + '/renders', { name: 'Cut.mp4', size: 5000, lengthSeconds: 10, ...extra });
  assert.equal(c.status, 200, JSON.stringify(c.body));
  w.tree.REN001.push({ id: 'RFILE01', name: 'Cut.mp4', size: 5000 });
  const done = await w.call(MEERA, 'POST', S(id) + '/renders/' + c.body.id + '/commit', { fileId: 'RFILE01', size: 5000 });
  assert.equal(done.status, 200, JSON.stringify(done.body));
  return c.body.id;
}
test('time maps: a render sent with its map and version answers with them, in the list and in the preview', async () => {
  const w = world(); const id = await published(w);
  const rid = await sendRender(w, id, { timeMap: MAP, versionId: 'V-20261220' });
  const list = await w.call(VIC, 'GET', S(id) + '/renders');
  assert.deepEqual([list.body.renders[0].timeMap, list.body.renders[0].versionId], [MAP, 'V-20261220']);
  const p = await w.call(VIC, 'GET', S(id) + '/preview');
  assert.deepEqual([p.status, p.body.source, p.body.timeMap], [200, 'render:' + rid, MAP]);
});
test('time maps: a map too long for the column is read from the sidecar in renders/, and a broken sidecar is no map', async () => {
  const w = world(); const id = await published(w);
  await sendRender(w, id, {});
  w.tree.REN001.push({ id: 'SIDE001', name: 'Cut.timemap.json', size: 200 });
  w.st.texts.SIDE001 = JSON.stringify(MAP);
  assert.deepEqual((await w.call(VIC, 'GET', S(id) + '/preview')).body.timeMap, MAP);
  w.st.texts.SIDE001 = '{broken';
  assert.equal((await w.call(VIC, 'GET', S(id) + '/preview')).body.timeMap, null);
});
test('time maps: the export reads the sidecar beside it; the recording is the identity; neither is guessed when absent', async () => {
  const none = world(); const nid = await published(none);
  assert.equal((await none.call(VIC, 'GET', S(nid) + '/preview', null, { source: 'export' })).body.timeMap, null, 'an export with no map');
  const w = world(); const id = await published(w);
  w.tree.PKGFOLDER1.push({ id: 'EXPSIDE', name: 'Edited.timemap.json', size: 100 });
  w.st.texts.EXPSIDE = JSON.stringify(MAP);
  assert.deepEqual((await w.call(VIC, 'GET', S(id) + '/preview', null, { source: 'export' })).body.timeMap, MAP);
  const rec = await w.call(VIC, 'GET', S(id) + '/preview', null, { source: 'recording' });
  assert.deepEqual(rec.body.timeMap, { v: 1, length: 60, segs: [{ takeNo: 1, src: [0, 60000], out: 0, rate: 1 }] });
});

// ---- connect-when-needed.md CW5, CW6: whose connection is it, and the owner is told once a day
test('CW5 who: owner broken -> a viewer and an editor with no WorkDrive of their own get who "owner"/"you"; the owner reads who "you"', async () => {
  const w = world(); const id = await published(w);
  w.st.ownerUp = false;
  const vic = await w.call(VIC, 'GET', S(id) + '/preview');
  assert.deepEqual([vic.status, vic.body.code, vic.body.who], [409, 'owner_not_connected', 'owner']);
  assert.equal(vic.body.message, vic.body.error);
  assert.match(vic.body.error, /Greenroom has told them/);
  w.st.noTok.add('2');
  const meera = await w.call(MEERA, 'GET', S(id) + '/preview');
  assert.deepEqual([meera.status, meera.body.code, meera.body.who], [409, 'not_connected', 'you'], 'the editor\'s own WorkDrive is what is missing');
  const ada = await w.call(ADA, 'GET', S(id) + '/preview');
  assert.deepEqual([ada.body.code, ada.body.who], ['owner_not_connected', 'you']);
});
test('CW5 the owner is told once per session in 24 hours, from the one reader, and it is recorded', async () => {
  const w = world(); const id = await published(w);
  w.st.ownerUp = false;
  await w.call(VIC, 'GET', S(id) + '/preview');
  await w.call(VIC, 'GET', S(id) + '/preview');
  await w.call(MEERA, 'GET', S(id) + '/preview');
  assert.equal(w.st.mails.length, 1, 'three hits, one email');
  const m = w.st.mails[0];
  assert.equal(m.to, 'ada@x.org'); assert.equal(m.subject, 'Reconnect WorkDrive for Greenroom');
  assert.match(m.text, /\/app\/account\/#connections/); assert.ok(!/<[a-z]/.test(m.text), 'plain text');
  assert.equal(w.backend.tables.OwnerNudge.length, 1);
  w.st.now += 23 * 3600 * 1000;
  await w.call(VIC, 'GET', S(id) + '/preview');
  assert.equal(w.st.mails.length, 1, 'still inside the day');
  w.st.now += 2 * 3600 * 1000;
  await w.call(VIC, 'GET', S(id) + '/preview');
  assert.equal(w.st.mails.length, 2, 'a day later, again');
  assert.equal(w.backend.tables.OwnerNudge.length, 1, 'the row is updated, not piled up');
});
test('CW5 an owner who works fine is never emailed; the owner themself is not emailed about their own trouble', async () => {
  const w = world(); const id = await published(w);
  await w.call(VIC, 'GET', S(id) + '/preview');
  w.st.ownerUp = false;
  await w.call(ADA, 'GET', S(id) + '/preview');
  assert.equal(w.st.mails.length, 0);
});

// ---- the shared video follows the saved edit (SV8, SV9, SV10)
const TAKES = { 'Take 2.mp4': 'RECID2' };
function twoTakes(w) { w.tree.PKGFOLDER1.push({ id: TAKES['Take 2.mp4'], name: 'Take 2.mp4', size: 1500 }); }
let fileNo = 0;
// Sends one video and commits it. `auto` = the take number of an automatic one.
async function send(w, id, user, { auto = 0, name } = {}) {
  const n = ++fileNo, file = 'AFILE' + String(n).padStart(3, '0');
  const mark = auto ? { auto: true, takeFile: `Take ${auto}.mp4`, takeNo: auto } : {};
  const title = name || `v${n}.mp4`;
  w.st.now += 1000;
  const c = await w.call(user, 'POST', S(id) + '/renders', { name: title, size: 100, ...mark });
  assert.equal(c.status, 200, JSON.stringify(c.body));
  w.tree.REN001.push({ id: file, name: title, size: 100 });
  const done = await w.call(user, 'POST', S(id) + '/renders/' + c.body.id + '/commit', { fileId: file, ...mark });
  assert.equal(done.status, 200, JSON.stringify(done.body));
  return { rid: c.body.id, source: 'render:' + c.body.id, file };
}
const stateOf = async (w, rid) => (await w.lib.select('LibRender', { id: rid }))[0].state;

test('SV8 rules: only the same person\'s older automatic videos of the same take, never the pinned one', () => {
  const row = (id, made, extra) => ({ id, made, state: 'ready', by_id: '2', auto_edit: '1', take_file: 'Take 1.mp4', take_no: 1, ...extra });
  const made = row('9', T0 + 100);
  const rows = [made, row('1', T0 + 1), row('2', T0 + 2, { auto_edit: '' }), row('3', T0 + 3, { by_id: '1' }), row('4', T0 + 4, { take_file: 'Take 2.mp4', take_no: 2 }),
    row('5', T0 + 5), row('6', T0 + 200), row('7', T0 + 7, { state: 'canceled' }), row('8', T0 + 8, { state: 'failed' })];
  assert.deepEqual(RR.superseded(rows, made, 'render:5', T0 + 300).map((r) => r.id), ['1', '8']);
  assert.deepEqual(RR.superseded(rows, { ...made, auto_edit: '' }, '', T0 + 300), [], 'a render sent by hand replaces nothing');
  assert.deepEqual(RR.parseAuto({ auto: true, takeFile: 'Take 1.mp4', takeNo: 1 }), { takeFile: 'Take 1.mp4', takeNo: 1 });
  for (const bad of [{ takeFile: 'a.mp4', takeNo: 1 }, { auto: true, takeNo: 1 }, { auto: true, takeFile: 'a/b.mp4', takeNo: 1 }, { auto: true, takeFile: 'a.mp4', takeNo: 0 }]) assert.equal(RR.parseAuto(bad), null, JSON.stringify(bad));
});
test('SV9 rules: with several takes an automatic video stands in only for its own take', () => {
  const files = [f('Take 1.mp4', 2000, 'REC'), f('Take 2.mp4', 1500, 'REC2'), f('renders/a.mp4', 10, 'FA'), f('renders/h.mp4', 20, 'FH')];
  const auto2 = { id: '1', state: 'ready', file_id: 'FA', made: 200, auto_edit: '1', take_no: 2 }, hand = { id: '2', state: 'ready', file_id: 'FH', made: 100 };
  assert.equal(R.pickPlay({ files, renders: [auto2], takeNos: [1, 2] }).source, 'recording', 'an edit of take 2 does not replace take 1');
  assert.equal(R.pickPlay({ files, renders: [auto2, hand], takeNos: [1, 2] }).source, 'render:2');
  assert.equal(R.pickPlay({ files, renders: [auto2], takeNos: [1] }).source, 'render:1');
  assert.equal(R.pickTakePlay({ files, renders: [auto2, hand], takeNo: 2 }).source, 'render:1');
  assert.equal(R.pickTakePlay({ files, renders: [auto2, hand], takeNo: 1 }), null);
  assert.equal(R.pickTakePlay({ files, renders: [auto2, hand], play: 'render:2', takeNo: 2 }), null, 'a pinned choice stays the choice');
  assert.equal(R.pickTakePlay({ files, renders: [auto2], play: 'recording', takeNo: 2 }), null);
});
test('SV8: a new automatic video trashes the older automatic ones of that take, and nothing else', async () => {
  const w = world(); const id = await published(w); twoTakes(w);
  const byHand = await send(w, id, MEERA);
  const old = await send(w, id, MEERA, { auto: 1 });
  const otherTake = await send(w, id, MEERA, { auto: 2 });
  const owners = await send(w, id, ADA, { auto: 1 });
  assert.equal(w.st.trashed.length, 0);
  const pinned = await send(w, id, MEERA, { auto: 1 });
  assert.equal(await stateOf(w, old.rid), 'canceled', 'replaced by the next one');
  await w.call(ADA, 'POST', S(id) + '/play', { source: pinned.source });
  w.st.trashed.length = 0;
  const next = await send(w, id, MEERA, { auto: 1 });
  assert.deepEqual(w.st.trashed, [], 'the pinned one stays');
  const last = await send(w, id, MEERA, { auto: 1 });
  assert.deepEqual(w.st.trashed.map((t) => t.id), [next.file]);
  for (const kept of [byHand, otherTake, owners, pinned, last]) assert.equal(await stateOf(w, kept.rid), 'ready');
  const list = (await w.call(VIC, 'GET', S(id) + '/renders')).body.renders;
  assert.deepEqual([list.find((r) => r.id === last.rid).auto, list.find((r) => r.id === last.rid).takeNo, list.find((r) => r.id === byHand.rid).auto], [true, 1, undefined]);
});
test('SV8: the clean-up trashes only a file that is in this session\'s renders folder, never one another video plays', async () => {
  const w = world(); const id = await published(w);
  const hand = await send(w, id, ADA);
  for (const claimed of ['RECID1', hand.file]) {   // an unfinished video whose file id was only ever claimed
    const c = await w.call(MEERA, 'POST', S(id) + '/renders', { name: 'x.mp4', size: 100, auto: true, takeFile: 'Take 1.mp4', takeNo: 1 });
    await w.lib.update('LibRender', c.body.id, { file_id: claimed, state: 'failed' });
    await send(w, id, MEERA, { auto: 1 });
    assert.equal(w.st.trashed.filter((x) => x.id === claimed).length, 0, claimed);
    assert.equal(await stateOf(w, c.body.id), 'canceled', 'the row itself is done with');
  }
  assert.equal(await stateOf(w, hand.rid), 'ready');
});
test('SV9: the take asked for plays its own automatic video, the others keep their recording; the take list stays', async () => {
  const w = world(); const id = await published(w); twoTakes(w);
  const two = await send(w, id, MEERA, { auto: 2 });
  w.st.now += 61_000;
  const pv = (q) => w.call(VIC, 'GET', S(id) + '/preview', {}, q).then((r) => r.body);
  const t2 = await pv({ take: '2' });
  assert.deepEqual([t2.kind, t2.source, t2.takeNo, t2.takes.map((t) => t.no)], ['render', two.source, 2, [1, 2]]);
  const t1 = await pv({ take: '1' });
  assert.deepEqual([t1.kind, t1.name, t1.takeNo], ['recording', 'Take 1.mp4', 1]);
  assert.equal((await pv()).name, 'Edited.mp4', 'no take asked: the edit of take 2 does not stand for the session');
  assert.equal((await pv({ source: 'recording', take: '2' })).name, 'Take 2.mp4', 'the recording of the take is still reachable');
  assert.equal((await w.call(VIC, 'GET', S(id) + '/renders', {}, { take: '2' })).body.default, two.source);
  assert.equal((await w.call(VIC, 'GET', S(id) + '/renders', {}, { take: '1' })).body.default, 'recording');
  await w.call(ADA, 'POST', S(id) + '/play', { source: 'export' });
  assert.equal((await pv({ take: '2' })).name, 'Take 2.mp4', 'pinned: the automatic video does not override the choice');
});
test('SV: without the automatic columns the video is still sent, as an ordinary render', async () => {
  const w = world(); const id = await published(w);
  const real = w.lib.update;
  w.lib.update = async (t, i, patch) => { if ('auto_edit' in patch) throw new Error('no such column'); return real(t, i, patch); };
  const a = await send(w, id, MEERA, { auto: 1 });
  const b = await send(w, id, MEERA, { auto: 1 });
  assert.equal(await stateOf(w, a.rid), 'ready'); assert.equal(await stateOf(w, b.rid), 'ready');
  assert.equal(w.st.trashed.length, 0, 'nothing is marked, so nothing is cleaned up');
  assert.equal((await w.call(VIC, 'GET', S(id) + '/preview')).body.source, b.source);
});
test('SV11: a person who may see only sections gets nothing new', async () => {
  const w = world(); const id = await published(w);
  await send(w, id, MEERA, { auto: 1 });
  const vic = (await w.lib.select('LibAccess', { session: id })).find((r) => r.email === 'vic@x.org');
  await w.lib.update('LibAccess', vic.id, { scope: 'sections', video_mode: 'part', section_ids: 'sec1' });
  const list = await w.call(VIC, 'GET', S(id) + '/renders');
  assert.deepEqual(list.body.renders, []);
  const pv = await w.call(VIC, 'GET', S(id) + '/preview');
  assert.equal(pv.status, 403, JSON.stringify(pv.body));
});
