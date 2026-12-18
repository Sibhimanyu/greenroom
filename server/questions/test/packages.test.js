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
  const wdState = { folders: { PKGFOLDER1: [{ id: 'f1', name: 'session.json', size: 10 }, { id: 'f2', name: 'layers', folder: true }] , f2: [{ id: 'f3', name: 'cam.mov', size: 5000 }] }, calls: [], files: {}, n: 0, down: false, linkFail: false };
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
    if (o.method === 'PATCH') { wdState.trashed = url; return jres({ data: {} }); }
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
async function published(s) {
  const c = await s.call(ADA, 'POST', '/api/library/packages', { body: { key: 'optics-3', title: 'Optics 3', lengthSeconds: 600 } });
  const p = await s.call(ADA, 'POST', `/api/library/sessions/${c.body.id}/package`, { body: { folderId: 'PKGFOLDER1', size: 12345, lengthSeconds: 600 } });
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

test('publish: owner only, the folder must exist in the owner’s WorkDrive, owner must be connected', async () => {
  const s = setup();
  const c = await s.call(ADA, 'POST', '/api/library/packages', { body: { key: 'k1', title: 'T' } });
  const path = `/api/library/sessions/${c.body.id}/package`;
  assert.equal((await s.call(ADA, 'POST', path, { body: { folderId: 'bad id' } })).status, 400);
  assert.equal((await s.call(ADA, 'POST', path, { body: { folderId: 'NOSUCH123' } })).status, 404);
  await share(s, c.body.id, 'meera@x.org', 'edit');
  assert.equal((await s.call(MEERA, 'POST', path, { body: { folderId: 'PKGFOLDER1' } })).status, 403);
  const ok = await s.call(ADA, 'POST', path, { body: { folderId: 'PKGFOLDER1', size: 999, lengthSeconds: 61, title: 'Renamed' } });
  assert.deepEqual(ok.body, { ok: true });
  const row = s.backend.tables.LibPackage[0];
  assert.deepEqual([row.folder_id, row.dc, row.size, row.length_s, row.updated], ['PKGFOLDER1', 'in', 999, 61, T0 + 60_000]);
  assert.equal(s.backend.tables.LibSession[0].title, 'Renamed');
  const away = setup({ connected: [] });
  const c2 = await away.call(ADA, 'POST', '/api/library/packages', { body: { key: 'k2' } });
  const r = await away.call(ADA, 'POST', `/api/library/sessions/${c2.body.id}/package`, { body: { folderId: 'PKGFOLDER1' } });
  assert.equal(r.status, 409); assert.equal(r.body.code, 'owner_not_connected'); assert.equal(r.body.error, 'Ada L needs to reconnect WorkDrive in Greenroom.');
});

test('info: never shows the folder id; ready only after publish; the list says hasPackage and canEdit', async () => {
  const s = setup();
  const c = await s.call(ADA, 'POST', '/api/library/packages', { body: { key: 'k1', title: 'T', lengthSeconds: 5 } });
  await share(s, c.body.id, 'vic@x.org', 'view');
  let info = await s.call(VIEW, 'GET', `/api/library/sessions/${c.body.id}/package`);
  assert.equal(info.body.package.ready, false);
  await s.call(ADA, 'POST', `/api/library/sessions/${c.body.id}/package`, { body: { folderId: 'PKGFOLDER1', size: 77, lengthSeconds: 5 } });
  info = await s.call(VIEW, 'GET', `/api/library/sessions/${c.body.id}/package`);
  assert.deepEqual(info.body.package, { title: 'T', ownerName: 'Ada L', updated: T0 + 60_000, size: 77, lengthSeconds: 5, canEdit: false, ready: true });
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
  assert.deepEqual(all.body.files.map((f) => [f.path, f.size, f.url]).sort(), [['layers/cam.mov', 5000, 'https://dl.example/f3'], ['session.json', 10, 'https://dl.example/f1']]);
  assert.deepEqual(all.body.all.map((f) => f.path).sort(), ['layers/cam.mov', 'session.json']);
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
  assert.equal(s.wd.calls.filter((c) => c.method === 'POST' && c.url.endsWith('/files')).length, 1, 'the versions folder is made once');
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
  assert.equal((await s.call(MEERA, 'POST', `/api/library/sessions/${id}/share`, { body: { email: 'x@y.org' } })).status, 403, 'an editor cannot invite');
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
  assert.deepEqual([s.backend.tables.LibPackage.length, s.backend.tables.LibVersion.length, s.backend.tables.LibAccess.length, s.backend.tables.LibSession.length], [0, 0, 0, 0]);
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
