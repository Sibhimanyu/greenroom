'use strict';
// Session packages through library.js: create, publish, download links, versions, roles, unshare, remove.
const test = require('node:test');
const assert = require('node:assert/strict');
const { makeAuth } = require('../appsail/auth');
const { makeLibrary } = require('../appsail/library');
const { makePackages } = require('../appsail/packages');
const { WdError } = require('../appsail/workdrive');
const { fakeLib } = require('./helpers-lib');

const ADA = { user_id: 1, email_id: 'ada@x.org', first_name: 'Ada', last_name: 'L' };
const MEERA = { user_id: 2, email_id: 'meera@x.org', first_name: 'Meera', last_name: 'Nair' };
const VIEW = { user_id: 3, email_id: 'vic@x.org', first_name: 'Vic' };
const OUT = { user_id: 4, email_id: 'out@x.org', first_name: 'Out' };
const PAGE = { 'x-greenroom': '1' };
const T0 = 1_700_000_000_000;
const jres = (json, status = 200) => ({ ok: status < 400, status, json: async () => json, arrayBuffer: async () => Buffer.from(typeof json === 'string' ? json : JSON.stringify(json)) });

function setup({ connected = ['1'] } = {}) {
  const { lib, backend } = fakeLib();
  const auth = makeAuth({ lookup: async (req) => req.user || null, libFor: () => lib });
  const wdState = { folders: { PKGFOLDER1: [{ id: 'fm', name: 'greenroom-share.json', size: 50 }, { id: 'f1', name: 'session.json', size: 10 }, { id: 'f2', name: 'layers', folder: true }] , f2: [{ id: 'f3', name: 'cam.mov', size: 5000 }] }, calls: [], files: { fm: '{"files":[]}' }, n: 0, down: false, linkFail: false };
  const kids = (id) => (wdState.folders[id] || []).map((c) => ({ id: c.id, attributes: { name: c.name, is_folder: !!c.folder, storage_info: { size_in_bytes: c.size || 0 } } }));
  const fetch = async (url, o = {}) => {
    wdState.calls.push({ url, method: o.method, auth: o.headers && o.headers.Authorization, body: o.body });
    if (wdState.down) throw new Error('network');
    let m;
    if (o.method === 'GET' && (m = /\/files\/([^/?]+)\/files\?/.exec(url))) return jres({ data: kids(m[1]) });
    if (o.method === 'GET' && (m = /\/files\/([^/?]+)$/.exec(url))) return wdState.folders[m[1]] ? jres({ data: { id: m[1] } }) : jres({}, 404);
    if (o.method === 'POST' && url.endsWith('/links')) { if (wdState.linkFail) return jres({}, 500); const a = JSON.parse(o.body).data.attributes; return jres({ data: { attributes: { download_url: 'https://dl.example/' + a.resource_id } } }); }
    if (o.method === 'POST' && url.endsWith('/files')) { const a = JSON.parse(o.body).data.attributes; const id = 'VERSDIR01'; wdState.folders[a.parent_id].push({ id, name: a.name, folder: true }); wdState.folders[id] = []; return jres({ data: { id } }); }
    if (o.method === 'POST' && url.endsWith('/upload')) {
      const text = o.body.toString('utf8'); const parent = /name="parent_id"\r\n\r\n(\w+)/.exec(text)[1]; const name = /filename="([^"]+)"/.exec(text)[1];
      const content = text.split('application/octet-stream\r\n\r\n')[1].replace(/\r\n--[\w-]+--\r\n$/, '');
      const id = 'VFILE' + (++wdState.n); wdState.files[id] = content; wdState.folders[parent].push({ id, name, size: content.length });
      return jres({ data: [{ id, attributes: { name } }] });
    }
    if (o.method === 'GET' && (m = /\/v1\/workdrive\/download\/(\w+)$/.exec(url))) return wdState.files[m[1]] ? jres(wdState.files[m[1]]) : jres({}, 404);
    if (o.method === 'PATCH') { if (wdState.gone) return jres({}, 404); wdState.trashed = url; return jres({ data: {} }); }
    return jres({}, 404);
  };
  const workdrive = { async tokenFor(uid) {
    if (!connected.includes(String(uid))) throw new WdError(409, 'not_connected', 'x');
    return { accessToken: 'OWNER-TOKEN', dc: 'in', api: 'https://www.zohoapis.in', upload: 'https://upload.zoho.in', download: 'https://download.zoho.in' };
  } };
  const packages = makePackages({ libFor: () => lib, workdrive, fetch, clock: () => T0 + 60_000 });
  const library = makeLibrary({ auth, libFor: () => lib, packages, crewFor: () => [] });
  const call = (user, method, path, o = {}) => library.handle({ method, path, req: { user, headers: o.headers || PAGE }, headers: o.headers || PAGE, body: o.body || {}, store: {}, now: T0 + 60_000 });
  return { call, backend, lib, wd: wdState };
}
// The Mac's two calls around an upload: begin, then commit with the files WorkDrive must hold.
async function finish(s, id, extra = {}, user = ADA) {
  const base = `/api/library/sessions/${id}/package`;
  await s.call(user, 'POST', base + '/begin', { body: { folderId: 'PKGFOLDER1', totalBytes: 100 } });
  return s.call(user, 'POST', base + '/commit', { body: { folderId: 'PKGFOLDER1', fileCount: 3, files: [{ path: 'greenroom-share.json', id: 'fm', size: 50 }], ...extra } });
}
async function published(s) {
  const c = await s.call(ADA, 'POST', '/api/library/packages', { body: { key: 'optics-3', title: 'Optics 3', lengthSeconds: 600 } });
  const p = await finish(s, c.body.id, { size: 12345, lengthSeconds: 600 });
  return { id: c.body.id, p };
}
const share = (s, id, email, role) => s.call(ADA, 'POST', `/api/library/sessions/${id}/share`, { body: { email, role } });

test('create is idempotent per owner and key; needs sign-in, a key, and the page header', async () => {
  const s = setup();
  assert.equal((await s.call(null, 'POST', '/api/library/packages', { body: { key: 'k' } })).status, 401);
  assert.equal((await s.call(ADA, 'POST', '/api/library/packages', { body: { key: 'a/b' } })).status, 400);
  assert.equal((await s.call(ADA, 'POST', '/api/library/packages', { headers: {}, body: { key: 'k' } })).status, 403);
  const a = await s.call(ADA, 'POST', '/api/library/packages', { body: { key: 'optics-3', title: 'Optics 3', lengthSeconds: 600 } });
  assert.equal(a.status, 200); assert.equal(a.body.existing, false);
  const again = await s.call(ADA, 'POST', '/api/library/packages', { body: { key: 'optics-3' } });
  assert.deepEqual([again.body.id, again.body.existing], [a.body.id, true]);
  const other = await s.call(MEERA, 'POST', '/api/library/packages', { body: { key: 'optics-3' } });
  assert.notEqual(other.body.id, a.body.id, 'another owner, another package');
  const ses = s.backend.tables.LibSession[0];
  assert.equal(ses.code, ''); assert.equal(ses.owner_id, '1'); assert.equal(ses.title, 'Optics 3');
  assert.deepEqual(s.backend.tables.LibAccess.filter((x) => x.session === a.body.id).map((x) => [x.email, x.role]), [['ada@x.org', 'owner']]);
  assert.equal(s.backend.tables.LibPackage[0].folder_id, '');
});

test('a cloud copy keeps the kind of session the Mac says; a wrong or missing label is put right by the owner', async () => {
  const s = setup();
  const make = (body) => s.call(ADA, 'POST', '/api/library/packages', { body });
  const modeOf = async (id) => (await s.call(ADA, 'GET', '/api/library/sessions')).body.sessions.find((x) => String(x.id) === String(id)).mode;
  const stage = (await make({ key: 'talk-1', title: 'Talk', mode: 'stage' })).body.id;
  assert.equal(await modeOf(stage), 'stage');
  const old = (await make({ key: 'talk-2', title: 'Old' })).body.id;
  assert.equal(await modeOf(old), 'record', 'said nothing: the old guess');
  await make({ key: 'talk-2', title: 'Old', mode: 'meeting' });
  assert.equal(await modeOf(old), 'meeting');
  await make({ key: 'talk-2', title: 'Old', mode: 'nonsense' });
  await make({ key: 'talk-2', title: 'Old' });
  assert.equal(await modeOf(old), 'meeting', 'an unknown or missing mode changes nothing');
});

test('begin and commit: owner only, the folder must exist in the owner’s WorkDrive, owner must be connected', async () => {
  const s = setup();
  const c = await s.call(ADA, 'POST', '/api/library/packages', { body: { key: 'k1', title: 'T' } });
  const path = `/api/library/sessions/${c.body.id}/package`;
  assert.equal((await s.call(ADA, 'POST', path + '/begin', { body: { folderId: 'bad id' } })).status, 400);
  assert.equal((await s.call(ADA, 'POST', path + '/begin', { body: { folderId: 'NOSUCH123' } })).status, 404);
  await share(s, c.body.id, 'meera@x.org', 'edit');
  assert.equal((await s.call(MEERA, 'POST', path + '/begin', { body: { folderId: 'PKGFOLDER1' } })).status, 403);
  assert.equal((await s.call(ADA, 'POST', path, { body: { folderId: 'PKGFOLDER1' } })).status, 405, 'the old publish call is gone');
  assert.equal((await s.call(ADA, 'POST', path + '/begin', { body: { folderId: 'PKGFOLDER1', totalBytes: 10 } })).body.state, 'uploading');
  assert.equal((await s.call(MEERA, 'POST', path + '/commit', { body: { folderId: 'PKGFOLDER1' } })).status, 403);
  const ok = await finish(s, c.body.id, { size: 999, lengthSeconds: 61, title: 'Renamed' });
  assert.deepEqual(ok.body, { ok: true, removed: false, state: 'ready' });
  const row = s.backend.tables.LibPackage[0];
  assert.deepEqual([row.folder_id, row.dc, row.size, row.length_s, row.updated, row.state, row.committed], ['PKGFOLDER1', 'in', 999, 61, T0 + 60_000, 'ready', T0 + 60_000]);
  assert.equal(s.backend.tables.LibSession[0].title, 'Renamed');
  const away = setup({ connected: [] });
  const c2 = await away.call(ADA, 'POST', '/api/library/packages', { body: { key: 'k2' } });
  const r = await away.call(ADA, 'POST', `/api/library/sessions/${c2.body.id}/package/begin`, { body: { folderId: 'PKGFOLDER1' } });
  assert.equal(r.status, 409); assert.equal(r.body.code, 'owner_not_connected'); assert.equal(r.body.error, 'Ada L needs to reconnect WorkDrive in Greenroom.');
});

test('info: never shows the folder id; ready only after publish; the list says hasPackage and canEdit', async () => {
  const s = setup();
  const c = await s.call(ADA, 'POST', '/api/library/packages', { body: { key: 'k1', title: 'T', lengthSeconds: 5 } });
  await share(s, c.body.id, 'vic@x.org', 'view');
  let info = await s.call(VIEW, 'GET', `/api/library/sessions/${c.body.id}/package`);
  assert.equal(info.body.package.ready, false);
  await finish(s, c.body.id, { size: 77, lengthSeconds: 5 });
  info = await s.call(VIEW, 'GET', `/api/library/sessions/${c.body.id}/package`);
  assert.deepEqual(info.body.package, { title: 'T', ownerName: 'Ada L', updated: T0 + 60_000, size: 77, lengthSeconds: 5, canEdit: false, ready: true, state: 'ready' });
  assert.ok(!JSON.stringify(info.body).includes('PKGFOLDER1'));
  assert.equal((await s.call(ADA, 'GET', `/api/library/sessions/${c.body.id}/package`)).body.package.canEdit, true);
  const list = (await s.call(VIEW, 'GET', '/api/library/sessions')).body.sessions[0];
  assert.deepEqual([list.hasPackage, list.canEdit], [true, false]);
  const detail = await s.call(VIEW, 'GET', `/api/library/sessions/${c.body.id}`);
  assert.equal(detail.status, 200, 'a package-only session reads without a live room');
  assert.equal(detail.body.session.hasPackage, true);
  const none = await s.call(ADA, 'GET', `/api/library/sessions/${(await s.call(ADA, 'POST', '/api/library/packages', { body: { key: 'k9' } })).body.id}/package`);
  assert.equal(none.body.package.ready, false);
});

test('access: anyone with access gets links made with the OWNER’s token; paths narrow it; bad paths refused; token never in the answer', async () => {
  const s = setup();
  const { id } = await published(s);
  await share(s, id, 'vic@x.org', 'view');
  const all = await s.call(VIEW, 'POST', `/api/library/sessions/${id}/package/access`);
  assert.equal(all.status, 200);
  assert.deepEqual(all.body.files.map((f) => [f.path, f.size, f.url]).sort(), [['greenroom-share.json', 50, 'https://dl.example/fm'], ['layers/cam.mov', 5000, 'https://dl.example/f3'], ['session.json', 10, 'https://dl.example/f1']]);
  assert.deepEqual(all.body.all.map((f) => f.path).sort(), ['greenroom-share.json', 'layers/cam.mov', 'session.json']);
  assert.ok(all.body.expiresAt > T0);
  assert.ok(!JSON.stringify(all.body).includes('OWNER-TOKEN') && !JSON.stringify(all.body).includes('PKGFOLDER1'));
  assert.ok(s.wd.calls.every((c) => !c.auth || c.auth === 'Zoho-oauthtoken OWNER-TOKEN'));
  const link = s.wd.calls.find((c) => c.url.endsWith('/links'));
  const attrs = JSON.parse(link.body).data.attributes;
  assert.deepEqual([attrs.allow_download, attrs.request_user_data, attrs.role_id], [true, false, '34']);
  assert.match(attrs.expiration_date, /^\d{4}-\d{2}-\d{2}$/);
  const one = await s.call(VIEW, 'POST', `/api/library/sessions/${id}/package/access`, { body: { paths: ['session.json', 'nope.txt'] } });
  assert.deepEqual(one.body.files.map((f) => f.path), ['session.json']); assert.equal(one.body.all, undefined);
  assert.equal((await s.call(VIEW, 'POST', `/api/library/sessions/${id}/package/access`, { body: { paths: ['../x'] } })).status, 400);
  s.wd.linkFail = true;
  assert.equal((await s.call(VIEW, 'POST', `/api/library/sessions/${id}/package/access`, { body: { paths: ['session.json'] } })).body.error, 'Zoho WorkDrive did not answer. Try again.');
  s.wd.linkFail = false; s.wd.down = true;
  const listCalls = () => s.wd.calls.filter((c) => /\/files\/[^/]+\/files\?/.test(c.url)).length;
  const before = listCalls();
  assert.equal((await s.call(ADA, 'POST', `/api/library/sessions/${id}/package/access`, { body: { paths: ['session.json'] } })).status, 502, 'WorkDrive down is a plain 502');
  assert.equal(listCalls(), before, 'the tree is cached for a minute');
});

test('access: the owner losing their WorkDrive connection reads as owner_not_connected', async () => {
  const s = setup({ connected: ['1'] });
  const { id } = await published(s);
  const gone = makePackages({ libFor: () => s.lib, workdrive: { async tokenFor() { throw new WdError(409, 'reconnect', 'x'); } }, fetch: async () => jres({}) });
  const lib2 = makeLibrary({ auth: makeAuth({ lookup: async (req) => req.user, libFor: () => s.lib }), libFor: () => s.lib, packages: gone });
  const r = await lib2.handle({ method: 'POST', path: `/api/library/sessions/${id}/package/access`, req: { user: ADA, headers: PAGE }, headers: PAGE, body: {}, store: {}, now: T0 });
  assert.equal(r.status, 409); assert.equal(r.body.code, 'owner_not_connected');
});

test('versions: edit role saves, view role cannot; labelled with who and when; list and read; a version of another session is not readable', async () => {
  const s = setup();
  const { id } = await published(s);
  await share(s, id, 'meera@x.org', 'edit'); await share(s, id, 'vic@x.org', 'view');
  const base = `/api/library/sessions/${id}/package/versions`;
  assert.equal((await s.call(VIEW, 'POST', base, { body: { name: 'edit.json', text: '{}' } })).status, 403);
  assert.equal((await s.call(MEERA, 'POST', base, { body: { name: 'edit.json', text: '' } })).status, 400);
  assert.equal((await s.call(MEERA, 'POST', base, { body: { name: 'edit.json', text: 'x'.repeat(2_000_001) } })).status, 400);
  const saved = await s.call(MEERA, 'POST', base, { body: { name: 'Edit 3.json', text: '{"cuts":[1,2]}' } });
  assert.equal(saved.status, 200);
  const row = s.backend.tables.LibVersion[0];
  assert.equal(row.name, '20231114T221420Z-Meera-Edit-3.json'); assert.deepEqual([row.by_name, row.by_email, row.saved], ['Meera Nair', 'meera@x.org', T0 + 60_000]);
  assert.ok(s.wd.folders.VERSDIR01.some((f) => f.name === row.name), 'uploaded into the versions subfolder');
  await s.call(ADA, 'POST', base, { body: { name: 'owner.json', text: '{"a":1}' } });
  assert.equal(s.wd.calls.filter((c) => c.method === 'POST' && c.url.endsWith('/files')).length, 3, 'the three working folders are made once, at commit (W166)');
  const list = (await s.call(VIEW, 'GET', base)).body.versions;
  assert.equal(list.length, 2); assert.deepEqual(Object.keys(list[0]).sort(), ['at', 'by', 'id', 'name', 'size']);
  assert.ok(list.some((v) => v.by === 'Meera Nair'));
  const read = await s.call(VIEW, 'GET', `${base}/${saved.body.id}`);
  assert.deepEqual([read.body.text, read.body.by, read.body.at], ['{"cuts":[1,2]}', 'Meera Nair', T0 + 60_000]);
  const other = await s.call(ADA, 'POST', '/api/library/packages', { body: { key: 'other' } });
  assert.equal((await s.call(ADA, 'GET', `/api/library/sessions/${other.body.id}/package/versions/${saved.body.id}`)).status, 404);
  assert.equal((await s.call(ADA, 'GET', `${base}/abc`)).status, 404);
});

test('versions: 30 an hour per person', async () => {
  const s = setup();
  const { id } = await published(s);
  let last;
  for (let i = 0; i < 31; i++) last = await s.call(ADA, 'POST', `/api/library/sessions/${id}/package/versions`, { body: { name: 'v' + i, text: '{}' } });
  assert.equal(last.status, 429);
});

test('roles: share with edit or view, change by sharing again; owner and crew rows keep their role; the people list says who can edit', async () => {
  const s = setup();
  const { id } = await published(s);
  await share(s, id, 'meera@x.org');
  assert.equal(s.backend.tables.LibAccess.find((a) => a.email === 'meera@x.org').role, 'invited');
  await share(s, id, 'meera@x.org', 'edit');
  assert.equal(s.backend.tables.LibAccess.find((a) => a.email === 'meera@x.org').role, 'editor');
  await share(s, id, 'meera@x.org', 'view');
  assert.equal(s.backend.tables.LibAccess.find((a) => a.email === 'meera@x.org').role, 'invited');
  await share(s, id, 'ada@x.org', 'edit');
  assert.equal(s.backend.tables.LibAccess.find((a) => a.email === 'ada@x.org').role, 'owner', 'the owner stays the owner');
  await share(s, id, 'meera@x.org', 'edit');
  const people = (await s.call(ADA, 'GET', `/api/library/sessions/${id}`)).body.people;
  assert.deepEqual(people.map((p) => [p.email, p.role, p.canEdit]).sort(), [['ada@x.org', 'owner', true], ['meera@x.org', 'editor', true]]);
  assert.equal((await s.call(MEERA, 'GET', '/api/library/sessions')).body.sessions[0].canEdit, true);
  const byMeera = (email, role) => s.call(MEERA, 'POST', `/api/library/sessions/${id}/share`, { body: { email, role } });
  assert.equal((await s.call(MEERA, 'GET', `/api/library/sessions/${id}`)).body.canShare, true, 'the detail tells an editor Share is on');
  assert.ok((await s.call(MEERA, 'GET', `/api/library/sessions/${id}`)).body.people, 'and lists the people');
  assert.equal((await byMeera('x@y.org', 'view')).status, 200, 'an editor invites (W150)');
  assert.equal(s.backend.tables.LibAccess.find((a) => a.email === 'x@y.org').role, 'invited');
  assert.equal((await byMeera('z@y.org', 'edit')).status, 200, 'an editor may invite as Can edit');
  assert.equal(s.backend.tables.LibAccess.find((a) => a.email === 'z@y.org').role, 'editor');
  assert.equal((await byMeera('x@y.org', 'edit')).status, 403, 'but never changes the role of someone who has access');
  assert.equal(s.backend.tables.LibAccess.find((a) => a.email === 'x@y.org').role, 'invited');
  assert.equal((await s.call(MEERA, 'POST', `/api/library/sessions/${id}/unshare`, { body: { email: 'x@y.org' } })).status, 403, 'only the owner removes');
  await share(s, id, 'vic@x.org', 'view');
  const vd = (await s.call(VIEW, 'GET', `/api/library/sessions/${id}`)).body;
  assert.deepEqual([vd.canShare, vd.people], [false, undefined], 'Can view: no Share, no people list');
  assert.equal((await s.call(VIEW, 'POST', `/api/library/sessions/${id}/share`, { body: { email: 'q@y.org' } })).status, 403, 'Can view cannot invite');
});

test('unshare and strangers: no access to any package route', async () => {
  const s = setup();
  const { id } = await published(s);
  await share(s, id, 'meera@x.org', 'edit');
  assert.equal((await s.call(MEERA, 'POST', `/api/library/sessions/${id}/package/access`)).status, 200);
  await s.call(ADA, 'POST', `/api/library/sessions/${id}/unshare`, { body: { email: 'meera@x.org' } });
  for (const [m, p] of [['GET', ''], ['POST', '/access'], ['POST', '/versions'], ['GET', '/versions'], ['POST', '/remove']]) {
    assert.equal((await s.call(MEERA, m, `/api/library/sessions/${id}/package${p}`, { body: { text: '{}', name: 'x' } })).status, 404, m + p);
    assert.equal((await s.call(OUT, m, `/api/library/sessions/${id}/package${p}`)).status, 404, 'stranger ' + m + p);
  }
  assert.equal((await s.call(null, 'GET', `/api/library/sessions/${id}/package`)).status, 401);
});

test('remove: only the owner; without deleteCopy the WorkDrive copy stays; with it the folder goes to the trash first', async () => {
  const s = setup();
  const { id } = await published(s);
  await share(s, id, 'meera@x.org', 'edit');
  await s.call(ADA, 'POST', `/api/library/sessions/${id}/package/versions`, { body: { name: 'a', text: '{}' } });
  assert.equal((await s.call(MEERA, 'POST', `/api/library/sessions/${id}/package/remove`, { body: { deleteCopy: true } })).status, 403);
  assert.equal(s.wd.trashed, undefined);
  s.wd.down = true;
  const fail = await s.call(ADA, 'POST', `/api/library/sessions/${id}/package/remove`, { body: { deleteCopy: true } });
  assert.equal(fail.status, 502); assert.equal(s.backend.tables.LibPackage.length, 1, 'nothing forgotten when the trash call failed');
  s.wd.down = false;
  const ok = await s.call(ADA, 'POST', `/api/library/sessions/${id}/package/remove`, { body: { deleteCopy: true } });
  assert.deepEqual(ok.body, { ok: true });
  assert.match(s.wd.trashed, /\/files\/PKGFOLDER1$/);
  assert.deepEqual([s.backend.tables.LibPackage.length, s.backend.tables.LibVersion.length, s.backend.tables.LibAccess.length, s.backend.tables.LibSession.length], [0, 0, 1, 1]);   // the owner's row and the session stay (AC4)
  // Without deleteCopy.
  const s2 = setup();
  const p2 = await published(s2);
  assert.deepEqual((await s2.call(ADA, 'POST', `/api/library/sessions/${p2.id}/package/remove`, { body: {} })).body, { ok: true });
  assert.equal(s2.wd.trashed, undefined); assert.equal(s2.backend.tables.LibPackage.length, 0);
});

test('a session with a live room keeps its rows when its package is removed', async () => {
  const s = setup();
  const { id } = await published(s);
  s.backend.tables.LibSession.find((r) => r.id === id).code = '123456';
  await s.call(ADA, 'POST', `/api/library/sessions/${id}/package/remove`, { body: {} });
  assert.equal(s.backend.tables.LibSession.length, 1);
});

// ---- cloud-only sessions: stored in the owner's WorkDrive, not shared
test('an unshared cloud package: the owner’s list and detail carry cloud and sharedCount; nobody else sees it', async () => {
  const s = setup();
  const { id } = await published(s);
  const mine = (await s.call(ADA, 'GET', '/api/library/sessions')).body.sessions;
  assert.equal(mine.length, 1);
  assert.deepEqual(mine[0].cloud, { key: 'optics-3', folderId: 'PKGFOLDER1', dc: 'in', ready: true, state: 'ready', percent: null, updating: false, size: 12345, lengthSeconds: 600, updated: T0 + 60_000, committed: T0 + 60_000, versions: 0 });
  assert.equal(mine[0].sharedCount, 0); assert.equal(mine[0].hasPackage, true); assert.equal(mine[0].canEdit, true);
  const d = (await s.call(ADA, 'GET', `/api/library/sessions/${id}`)).body.session;
  assert.deepEqual([d.cloud.key, d.cloud.ready, d.sharedCount], ['optics-3', true, 0]);
  assert.deepEqual((await s.call(MEERA, 'GET', '/api/library/sessions')).body.sessions, []);
  assert.equal((await s.call(MEERA, 'GET', `/api/library/sessions/${id}`)).status, 404);
});

test('a package that is not uploaded yet is cloud with ready false', async () => {
  const s = setup();
  await s.call(ADA, 'POST', '/api/library/packages', { body: { key: 'k1', title: 'T' } });
  const r = (await s.call(ADA, 'GET', '/api/library/sessions')).body.sessions[0];
  assert.deepEqual([r.hasPackage, r.cloud.ready], [false, false]);
});

test('a shared cloud package: owner sees sharedCount 1 and versions; the grantee sees hasPackage and an empty key', async () => {
  const s = setup();
  const { id } = await published(s);
  await share(s, id, 'meera@x.org', 'edit');
  await s.call(ADA, 'POST', `/api/library/sessions/${id}/package/versions`, { body: { name: 'a', text: '{}' } });
  const a = (await s.call(ADA, 'GET', '/api/library/sessions')).body.sessions[0];
  assert.deepEqual([a.sharedCount, a.cloud.versions, a.cloud.key], [1, 1, 'optics-3']);
  const m = (await s.call(MEERA, 'GET', '/api/library/sessions')).body.sessions[0];
  assert.deepEqual([m.hasPackage, m.cloud.key, m.cloud.folderId, m.cloud.versions, m.cloud.ready], [true, '', 'PKGFOLDER1', 1, true], 'a Can edit person gets the folder (shared to them in WorkDrive, W156) but never the key');
  assert.equal('sharedCount' in m, false);
  const md = (await s.call(MEERA, 'GET', `/api/library/sessions/${id}`)).body.session;
  assert.equal(md.cloud.key, ''); assert.equal(md.cloud.folderId, 'PKGFOLDER1');
  await share(s, id, 'vic@x.org', 'view');
  const vd = (await s.call(VIEW, 'GET', `/api/library/sessions/${id}`)).body.session;
  assert.deepEqual([vd.cloud.key, vd.cloud.folderId, vd.cloud.dc], ['', '', ''], 'Can view: no folder'); assert.equal('sharedCount' in md, false);
});

test('create with started and lengthSeconds sets ended; a bad started is ignored; an existing package keeps its times', async () => {
  const s = setup();
  const t = T0 - 86_400_000;
  const a = await s.call(ADA, 'POST', '/api/library/packages', { body: { key: 'k1', title: 'T', started: t, lengthSeconds: 90 } });
  let row = s.backend.tables.LibSession.find((r) => r.id === a.body.id);
  assert.deepEqual([row.started, row.ended], [t, t + 90_000]);
  const b = await s.call(ADA, 'POST', '/api/library/packages', { body: { key: 'k2', started: T0 + 10 * 3_600_000, lengthSeconds: 5 } });
  row = s.backend.tables.LibSession.find((r) => r.id === b.body.id);
  assert.deepEqual([row.started, row.ended], [T0 + 60_000, T0 + 65_000]);
  const c = await s.call(ADA, 'POST', '/api/library/packages', { body: { key: 'k1', title: 'New title', started: 5, lengthSeconds: 1 } });
  assert.equal(c.body.existing, true);
  row = s.backend.tables.LibSession.find((r) => r.id === a.body.id);
  assert.deepEqual([row.started, row.ended, row.title], [t, t + 90_000, 'New title']);
  assert.equal(s.backend.tables.LibPackage.find((r) => r.session === a.body.id).length_s, 90);
});

test('publish updates ended for a package-only session from lengthSeconds', async () => {
  const s = setup();
  const t = T0 - 1000;
  const c = await s.call(ADA, 'POST', '/api/library/packages', { body: { key: 'k1', started: t } });
  await finish(s, c.body.id, { size: 1, lengthSeconds: 120 });
  const row = s.backend.tables.LibSession.find((r) => r.id === c.body.id);
  assert.deepEqual([row.started, row.ended], [t, t + 120_000]);
  const l = (await s.call(ADA, 'GET', '/api/library/sessions')).body.sessions[0];
  assert.equal(l.ended - l.started, 120_000);
});

test('remove with deleteCopy on an unshared cloud session trashes the folder and keeps the session without a copy', async () => {
  const s = setup();
  const { id } = await published(s);
  const r = await s.call(ADA, 'POST', `/api/library/sessions/${id}/package/remove`, { body: { deleteCopy: true } });
  assert.deepEqual(r.body, { ok: true });
  assert.match(s.wd.trashed, /\/files\/PKGFOLDER1$/);
  for (const t of ['LibPackage', 'LibVersion']) assert.equal((s.backend.tables[t] || []).length, 0, t);
  assert.deepEqual((await s.call(ADA, 'GET', '/api/library/sessions')).body.sessions.map((x) => x.hasPackage), [false]);
});

test('remove when WorkDrive says the folder is already gone still succeeds', async () => {
  const s = setup();
  const { id } = await published(s);
  s.wd.gone = true;   // Zoho answers 404 on the trash call
  const r = await s.call(ADA, 'POST', `/api/library/sessions/${id}/package/remove`, { body: { deleteCopy: true } });
  assert.deepEqual(r.body, { ok: true });
  assert.equal(s.wd.trashed, undefined);
  assert.equal(s.backend.tables.LibPackage.length, 0); assert.equal(s.backend.tables.LibSession.length, 1);
});

test('GET /api/library/packages lists only the caller’s own packages', async () => {
  const s = setup();
  const { id } = await published(s);
  await share(s, id, 'meera@x.org', 'view');
  await s.call(ADA, 'POST', '/api/library/packages', { body: { key: 'k2', title: 'Second', lengthSeconds: 7 } });
  await s.call(MEERA, 'POST', '/api/library/packages', { body: { key: 'm1', title: 'Meera’s' } });
  const a = await s.call(ADA, 'GET', '/api/library/packages');
  assert.equal(a.status, 200);
  assert.deepEqual(a.body.packages.map((p) => p.key).sort(), ['k2', 'optics-3']);
  assert.deepEqual(a.body.packages.find((p) => p.key === 'optics-3'), { id, key: 'optics-3', folderId: 'PKGFOLDER1', dc: 'in', title: 'Optics 3', ready: true, state: 'ready', percent: null, updating: false, size: 12345, lengthSeconds: 600, updated: T0 + 60_000, committed: T0 + 60_000, versions: 0, sharedCount: 1 });
  assert.equal(a.body.packages.find((p) => p.key === 'k2').ready, false);
  assert.deepEqual((await s.call(MEERA, 'GET', '/api/library/packages')).body.packages.map((p) => p.key), ['m1']);
  assert.equal((await s.call(null, 'GET', '/api/library/packages')).status, 401);
  assert.equal((await s.call(ADA, 'PUT', '/api/library/packages')).status, 405);
});
