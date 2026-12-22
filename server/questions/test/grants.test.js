'use strict';
// Edit grants (grants.js): WorkDrive follows Greenroom's list. Fakes for WorkDrive (permissions on one folder) and the Data Store.
const test = require('node:test');
const assert = require('node:assert/strict');
const { makeGrants } = require('../appsail/grants');
const { makeSessionAccess } = require('../appsail/session-access');
const { makeWorkDrive, WdError } = require('../appsail/workdrive');
const { makeAuth } = require('../appsail/auth');
const { makeLibrary } = require('../appsail/library');
const { makePackages } = require('../appsail/packages');
const R = require('../appsail/workdrive-rules');
const { fakeLib } = require('./helpers-lib');

const T0 = 1_700_000_000_000;
const OWNER = { userId: '1', email: 'ada@x.org' };
const jres = (json, status = 200) => ({ ok: status < 400, status, json: async () => json, arrayBuffer: async () => Buffer.from(JSON.stringify(json)) });

async function world({ connectedEditors = true } = {}) {
  const { lib, backend } = fakeLib();
  const st = { now: T0, ownerUp: true, perms: [], refuse: null, deleteFail: false, calls: [], seq: 0, scopes: undefined };
  const fetch = async (url, o = {}) => {
    st.calls.push({ url, method: o.method, body: o.body, auth: o.headers && o.headers.Authorization });
    if (o.method === 'GET' && /\/files\/FOLDER\/permissions$/.test(url)) return jres({ data: st.perms.map((p) => ({ id: p.id, attributes: { email_id: p.email, role_id: 5 } })) });
    if (o.method === 'POST' && url.endsWith('/permissions')) {
      if (st.refuse) return jres({ errors: [{ id: st.refuse, title: 'no' }] }, 422);
      const a = JSON.parse(o.body).data.attributes;
      const p = { id: `${a.resource_id}-z${++st.seq}`, email: a.email_id.toLowerCase() };
      st.perms.push(p);
      return jres({ data: [{ id: p.id, attributes: { email_id: p.email, role_id: 5 } }] });
    }
    if (o.method === 'DELETE' && /\/permissions\/[^/]+$/.test(url)) {
      if (st.deleteFail) return jres({}, 500);
      const id = decodeURIComponent(url.split('/').pop());
      const had = st.perms.length; st.perms = st.perms.filter((p) => p.id !== id);
      return had === st.perms.length ? jres({}, 404) : jres({ data: {} });
    }
    return jres({}, 404);
  };
  const tokenFor = async (uid) => {
    if (String(uid) !== '1' || !st.ownerUp) throw new WdError(409, 'reconnect', 'x');
    return { accessToken: 'OWNER-TOKEN', dc: 'us', api: 'https://www.zohoapis.com', scopes: st.scopes };
  };
  const grants = makeGrants({ libFor: () => lib, tokenFor, fetch, clock: () => st.now });
  const access = makeSessionAccess({ lib, onChange: grants.changed({}) });
  const s = await lib.insert('LibSession', { code: '', owner_id: '1', owner_name: 'Ada Lovelace', owner_email: 'ada@x.org', title: 'T', started: T0, ended: T0, crew: '[]' });
  await access.seedCrew(s.id, 'ada@x.org', [], '1');
  await lib.insert('LibPackage', { session: s.id, owner_id: '1', pkg_key: 'k', folder_id: 'FOLDER', dc: 'us', state: 'ready', committed: T0, updated: T0 });
  const row = (await lib.select('LibSession', { id: s.id }))[0];
  const ownerGrant = await access.grantFor(row, OWNER);
  const connect = (n, email, zoho) => lib.insert('WorkDriveLink', { user_id: String(n), email, zoho_email: zoho, dc: 'us', refresh_token: 'x', scopes: R.SCOPES });
  return { lib, backend, st, grants, access, row, id: s.id, ownerGrant, connect, grantRow: (email) => grants.rowFor(lib, s.id, email) };
}

test('apply: Can edit + WorkDrive connected + copy ready -> shared as Editor with the OWNER token; the permission id is recorded', async () => {
  const w = await world();
  await w.connect(2, 'meera@x.org', 'meera@zoho.com');
  assert.equal((await w.access.share(w.row, w.ownerGrant, 'meera@x.org', 'edit')).status, 200);
  const g = await w.grantRow('meera@x.org');
  assert.equal(g.state, 'active'); assert.equal(g.perm_id, 'FOLDER-z1'); assert.equal(g.zoho_email, 'meera@zoho.com');
  const post = w.st.calls.find((c) => c.method === 'POST');
  assert.equal(post.auth, 'Zoho-oauthtoken OWNER-TOKEN');
  assert.deepEqual(JSON.parse(post.body), { data: { type: 'permissions', attributes: { resource_id: 'FOLDER', email_id: 'meera@zoho.com', shared_type: 'personal', role_id: 5, send_notification_mail: false } } });
  assert.deepEqual((await w.access.editFor(w.row, { role: 'editor', email: 'meera@x.org' })).state, 'active');
  // A viewer never gets a grant.
  await w.access.share(w.row, w.ownerGrant, 'vic@x.org', 'view');
  assert.equal(await w.grantRow('vic@x.org'), null);
  assert.equal(w.st.perms.length, 1);
});

test('waiting states: no WorkDrive -> needs_connect; no copy -> needs_copy; the words say so', async () => {
  const w = await world();
  await w.access.share(w.row, w.ownerGrant, 'meera@x.org', 'edit');
  assert.equal((await w.grantRow('meera@x.org')).state, 'needs_connect');
  const e = await w.access.editFor(w.row, { role: 'editor', email: 'meera@x.org' });
  assert.deepEqual(e, { state: 'needs_connect', message: 'Connect WorkDrive to edit this session. Until then you can view it.' });
  await w.connect(2, 'ravi@x.org', 'ravi@zoho.com');
  const [pkg] = await w.lib.select('LibPackage', {});
  await w.lib.update('LibPackage', pkg.id, { committed: 0, state: 'uploading' });
  await w.access.share(w.row, w.ownerGrant, 'ravi@x.org', 'edit');
  assert.equal((await w.grantRow('ravi@x.org')).state, 'needs_copy');
  assert.equal(w.st.calls.length, 0, 'nothing is asked of WorkDrive yet');
  assert.match((await w.access.editFor(w.row, { role: 'editor', email: 'ravi@x.org' })).message, /once Ada saves this session to the cloud/);
});

test('R910 refusal: the person stays listed as Can edit, acts as view, both sides get the words; not retried until their Zoho email changes', async () => {
  const w = await world();
  await w.connect(2, 'meera@x.org', 'meera@outside.com');
  w.st.refuse = 'R910';
  await w.access.share(w.row, w.ownerGrant, 'meera@x.org', 'edit');
  const g = await w.grantRow('meera@x.org');
  assert.deepEqual([g.state, g.code], ['refused', 'R910']);
  const mine = await w.access.editFor(w.row, { role: 'editor', email: 'meera@x.org' });
  assert.match(mine.message, /Zoho organisation doesn't allow sharing outside it/);
  const people = await w.access.people(w.row, OWNER);
  const p = people.find((x) => x.email === 'meera@x.org');
  assert.equal(p.role, 'editor'); assert.equal(p.canEdit, true, 'still listed as Can edit (W162)');
  assert.equal(p.edit.message, 'meera can only view: Zoho refused to share with them (outside the organisation).');
  const posts = w.st.calls.filter((c) => c.method === 'POST').length;
  await w.grants.check({ lib: w.lib, sessionId: w.id, req: {}, verify: true });
  assert.equal(w.st.calls.filter((c) => c.method === 'POST').length, posts, 'sticky: no second ask');
  // They connect another Zoho account in the organisation: asked again, and it works.
  w.st.refuse = null;
  const link = (await w.lib.select('WorkDriveLink', { email: 'meera@x.org' }))[0];
  await w.lib.update('WorkDriveLink', link.id, { zoho_email: 'meera@zoho.com' });
  await w.grants.check({ lib: w.lib, sessionId: w.id, req: {} });
  assert.equal((await w.grantRow('meera@x.org')).state, 'active');
});

test('R214: Zoho does not know the email -> refused with its own words', async () => {
  const w = await world();
  await w.connect(2, 'meera@x.org', 'meera@zoho.com');
  w.st.refuse = 'R214';
  await w.access.share(w.row, w.ownerGrant, 'meera@x.org', 'edit');
  const mine = await w.access.editFor(w.row, { role: 'editor', email: 'meera@x.org' });
  assert.equal(mine.message, "Zoho doesn't know the email meera@x.org. Connect WorkDrive with the account you use in Zoho.");
});

test('unshare: the permission is deleted; while the owner is broken the row says removing, and it finishes after they reconnect', async () => {
  const w = await world();
  await w.connect(2, 'meera@x.org', 'meera@zoho.com');
  await w.access.share(w.row, w.ownerGrant, 'meera@x.org', 'edit');
  assert.equal(w.st.perms.length, 1);
  w.st.ownerUp = false;
  await w.access.unshare(w.row, w.ownerGrant, 'meera@x.org');
  assert.equal((await w.lib.select('LibAccess', { session: w.id, email: 'meera@x.org' })).length, 0, 'Greenroom access ends at once');
  assert.equal((await w.grantRow('meera@x.org')).state, 'removing');
  assert.equal(w.st.perms.length, 1);
  assert.deepEqual(await w.access.pendingRemovals(w.row), [{ email: 'meera@x.org', message: 'meera still has WorkDrive access until you reconnect WorkDrive.' }]);
  // The owner reconnects (the hook workdrive.js calls).
  w.st.ownerUp = true;
  await w.grants.onUserConnected({ lib: w.lib, userId: '1', email: 'ada@x.org', req: {} });
  assert.equal(await w.grantRow('meera@x.org'), null);
  assert.equal(w.st.perms.length, 0);
  assert.deepEqual(await w.access.pendingRemovals(w.row), []);
});

test('unshare with a failing DELETE keeps retrying with a backoff (the sweep picks it up)', async () => {
  const w = await world();
  await w.connect(2, 'meera@x.org', 'meera@zoho.com');
  await w.access.share(w.row, w.ownerGrant, 'meera@x.org', 'edit');
  w.st.deleteFail = true;
  await w.access.unshare(w.row, w.ownerGrant, 'meera@x.org');
  const g = await w.grantRow('meera@x.org');
  assert.equal(g.state, 'removing'); assert.ok(Number(g.next_at) > T0);
  w.st.deleteFail = false; w.st.now += 61_000;
  await w.grants.sweep({});
  assert.equal(await w.grantRow('meera@x.org'), null); assert.equal(w.st.perms.length, 0);
});

test('a role change to view removes the permission; back to edit adds it again', async () => {
  const w = await world();
  await w.connect(2, 'meera@x.org', 'meera@zoho.com');
  await w.access.share(w.row, w.ownerGrant, 'meera@x.org', 'edit');
  await w.access.share(w.row, w.ownerGrant, 'meera@x.org', 'view');
  assert.equal(w.st.perms.length, 0); assert.equal(await w.grantRow('meera@x.org'), null);
  await w.access.share(w.row, w.ownerGrant, 'meera@x.org', 'edit');
  assert.equal(w.st.perms.length, 1);
});

test('the owner is broken when an editor is added -> owner_offline; the owner reconnecting applies it', async () => {
  const w = await world();
  await w.connect(2, 'meera@x.org', 'meera@zoho.com');
  w.st.ownerUp = false;
  await w.access.share(w.row, w.ownerGrant, 'meera@x.org', 'edit');
  assert.equal((await w.grantRow('meera@x.org')).state, 'owner_offline');
  assert.equal((await w.access.editFor(w.row, { role: 'editor', email: 'meera@x.org' })).message, 'Ada needs to reconnect WorkDrive in Greenroom before you can edit.');
  w.st.ownerUp = true;
  await w.grants.onUserConnected({ lib: w.lib, userId: '1', email: 'ada@x.org', req: {} });
  assert.equal((await w.grantRow('meera@x.org')).state, 'active');
});

test('an owner connected before the sharing scopes existed counts as offline until they reconnect', async () => {
  const w = await world();
  await w.connect(2, 'meera@x.org', 'meera@zoho.com');
  w.st.scopes = 'WorkDrive.files.ALL,ZohoFiles.files.ALL';
  await w.access.share(w.row, w.ownerGrant, 'meera@x.org', 'edit');
  assert.equal((await w.grantRow('meera@x.org')).state, 'owner_offline');
  assert.equal(w.st.calls.length, 0);
});

test('WorkDrive connect applies pending grants: editor-first (needs_connect) and copy-first (commit)', async () => {
  const w = await world();
  await w.access.share(w.row, w.ownerGrant, 'meera@x.org', 'edit');
  assert.equal((await w.grantRow('meera@x.org')).state, 'needs_connect');
  await w.connect(2, 'meera@x.org', 'meera@zoho.com');
  await w.grants.onUserConnected({ lib: w.lib, userId: '2', email: 'meera@x.org', req: {} });
  assert.equal((await w.grantRow('meera@x.org')).state, 'active');
});

test('seedCrew: an operator seeded at End session gets a grant once connected (and the owner never does)', async () => {
  const w = await world();
  await w.connect(3, 'op@x.org', 'op@zoho.com');
  await w.access.seedCrew(w.id, 'ada@x.org', [{ email: 'op@x.org', role: 'operator' }, { email: 'mod@x.org', role: 'moderator' }], '1');
  assert.equal((await w.grantRow('op@x.org')).state, 'active');
  assert.equal(await w.grantRow('mod@x.org'), null);
  assert.equal(await w.grantRow('ada@x.org'), null);
});

test('sweep: re-adds a Greenroom permission someone deleted; leaves hand-made permissions alone', async () => {
  const w = await world();
  await w.connect(2, 'meera@x.org', 'meera@zoho.com');
  await w.access.share(w.row, w.ownerGrant, 'meera@x.org', 'edit');
  w.st.perms.push({ id: 'FOLDER-hand', email: 'friend@zoho.com' });   // made by hand in WorkDrive
  w.st.perms = w.st.perms.filter((p) => p.email !== 'meera@zoho.com');   // Greenroom's was deleted there
  w.st.now += 7 * 3600 * 1000;
  await w.grants.sweep({});
  const g = await w.grantRow('meera@x.org');
  assert.equal(g.state, 'active'); assert.equal(g.perm_id, 'FOLDER-z2', 'a new permission id is recorded');
  assert.deepEqual(w.st.perms.map((p) => p.email).sort(), ['friend@zoho.com', 'meera@zoho.com']);
  assert.ok(w.st.perms.some((p) => p.id === 'FOLDER-hand'));
  assert.ok(!w.st.calls.some((c) => c.method === 'DELETE'), 'nothing was removed');
  // Unshared people with a hand-made permission: only ours is ever deleted.
  await w.access.unshare(w.row, w.ownerGrant, 'meera@x.org');
  assert.deepEqual(w.st.perms.map((p) => p.id), ['FOLDER-hand']);
});

test('a hand-made permission for the same email is adopted but never removed by Greenroom', async () => {
  const w = await world();
  await w.connect(2, 'meera@x.org', 'meera@zoho.com');
  w.st.perms.push({ id: 'FOLDER-hand', email: 'meera@zoho.com' });
  await w.access.share(w.row, w.ownerGrant, 'meera@x.org', 'edit');
  const g = await w.grantRow('meera@x.org');
  assert.deepEqual([g.state, g.perm_id], ['active', '']);
  assert.ok(!w.st.calls.some((c) => c.method === 'POST'));
  await w.access.unshare(w.row, w.ownerGrant, 'meera@x.org');
  assert.equal(w.st.perms.length, 1, 'still there');
  assert.equal(await w.grantRow('meera@x.org'), null);
});

test('sweep migrates: an editor row with a ready copy and no LibGrant gets one; the sweep is throttled to a minute', async () => {
  const w = await world();
  await w.connect(2, 'meera@x.org', 'meera@zoho.com');
  await w.lib.insert('LibAccess', { session: w.id, email: 'meera@x.org', role: 'editor', invited_by: '1' });   // from before grants existed
  await w.grants.sweep({});
  assert.equal((await w.grantRow('meera@x.org')).state, 'active');
  const n = w.st.calls.length;
  await w.grants.sweep({});
  assert.equal(w.st.calls.length, n, 'throttled');
});

test('tables missing: a grant check keeps working in memory and never throws', async () => {
  const w = await world();
  const { lib } = fakeLib({ missing: ['LibGrant', 'WorkDriveLink'] });
  const s = await lib.insert('LibSession', { owner_id: '1', owner_email: 'ada@x.org', crew: '[]' });
  await lib.insert('LibAccess', { session: s.id, email: 'meera@x.org', role: 'editor' });
  const grants = makeGrants({ libFor: () => lib, tokenFor: async () => { throw new Error('unused'); }, clock: () => T0 });
  assert.deepEqual((await grants.check({ lib, sessionId: s.id, req: {} })).map((r) => r.state), ['needs_connect']);
  assert.ok(w);
});

// ---- through the HTTP-shaped modules: /token and package/direct

const ADA = { user_id: 1, email_id: 'ada@x.org', first_name: 'Ada' };
const MEERA = { user_id: 2, email_id: 'meera@x.org', first_name: 'Meera' };
const VIC = { user_id: 3, email_id: 'vic@x.org', first_name: 'Vic' };
const PAGE = { 'x-greenroom': '1' };

async function http({ ownerUp = true } = {}) {
  const w = await world();
  w.st.ownerUp = ownerUp;
  const auth = makeAuth({ lookup: async (req) => req.user || null, libFor: () => w.lib });
  const kids = { FOLDER: [{ id: 'fm', name: 'greenroom-share.json', size: 5 }] };
  const wdFetch = async (url, o = {}) => {
    let m;
    if (o.method === 'GET' && (m = /\/files\/([^/?]+)\/files\?/.exec(url))) return jres({ data: (kids[m[1]] || []).map((c) => ({ id: c.id, attributes: { name: c.name, is_folder: !!c.folder, storage_info: { size_in_bytes: c.size || 0 } } })) });
    if (o.method === 'GET' && /\/download\/fm$/.test(url)) return { ok: true, status: 200, arrayBuffer: async () => Buffer.from('{"files":[]}') };
    if (o.method === 'POST' && url.endsWith('/files')) { const a = JSON.parse(o.body).data.attributes; const id = 'D-' + a.name; kids[a.parent_id].push({ id, name: a.name, folder: true }); kids[id] = []; return jres({ data: { id } }); }
    return jres({}, 404);
  };
  const workdrive = { tokenFor: async (uid) => { if (String(uid) !== '1' || !w.st.ownerUp) throw new WdError(409, 'reconnect', 'x'); return { accessToken: 'OWNER-TOKEN', dc: 'us', api: 'https://www.zohoapis.com', download: 'https://download.zoho.com', upload: 'https://upload.zoho.com' }; } };
  const packages = makePackages({ libFor: () => w.lib, workdrive, grants: w.grants, fetch: wdFetch, clock: () => T0 });
  const library = makeLibrary({ auth, libFor: () => w.lib, packages, grants: w.grants, crewFor: () => [] });
  const call = (user, method, path, body) => library.handle({ method, path, req: { user, headers: PAGE }, headers: PAGE, body: body || {}, store: {}, now: T0 });
  return { ...w, call, kids };
}

test('package/direct: the plan\'s shape for an owner; folders are made once and kept on LibPackage', async () => {
  const h = await http();
  const r = await h.call(ADA, 'GET', `/api/library/sessions/${h.id}/package/direct`);
  assert.equal(r.status, 200);
  assert.deepEqual(Object.keys(r.body).sort(), ['dc', 'files', 'folderId', 'folders', 'grant']);
  assert.deepEqual(r.body.grant, { state: 'active', message: '' });
  assert.equal(r.body.folderId, 'FOLDER'); assert.equal(r.body.dc, 'us');
  assert.deepEqual(Object.keys(r.body.folders).sort(), ['media', 'renders', 'versions']);
  assert.ok(r.body.files.length > 0);
  for (const f of r.body.files) assert.deepEqual(Object.keys(f).sort(), ['id', 'path', 'size']);
  const pkg = (await h.lib.select('LibPackage', { session: h.id }))[0];
  assert.deepEqual([pkg.versions_id, pkg.media_id, pkg.renders_id], [r.body.folders.versions, r.body.folders.media, r.body.folders.renders]);
  const made = Object.keys(h.kids).length;
  await h.call(ADA, 'GET', `/api/library/sessions/${h.id}/package/direct`);
  assert.equal(Object.keys(h.kids).length, made, 'not made again');
});

test('package/direct: permission. Owner and Can edit only; a viewer is 403; an editor without an active grant gets the grant and nothing else', async () => {
  const h = await http();
  await h.access.share(h.row, h.ownerGrant, 'vic@x.org', 'view');
  await h.access.share(h.row, h.ownerGrant, 'meera@x.org', 'edit');   // no WorkDrive yet
  assert.equal((await h.call(VIC, 'GET', `/api/library/sessions/${h.id}/package/direct`)).status, 403);
  assert.equal((await h.call({ user_id: 9, email_id: 'nobody@x.org' }, 'GET', `/api/library/sessions/${h.id}/package/direct`)).status, 404);
  const waiting = await h.call(MEERA, 'GET', `/api/library/sessions/${h.id}/package/direct`);
  assert.equal(waiting.status, 200); assert.equal(waiting.body.grant.state, 'needs_connect');
  assert.deepEqual(waiting.body.folders, { versions: '', media: '', renders: '' }); assert.deepEqual(waiting.body.files, []);
  assert.equal((await h.call(ADA, 'POST', `/api/library/sessions/${h.id}/package/direct`)).status, 405);
});

test('package/direct re-checks the grant (self-heal W166): a deleted permission is re-added when the editor asks', async () => {
  const h = await http();
  await h.connect(2, 'meera@x.org', 'meera@zoho.com');
  await h.access.share(h.row, h.ownerGrant, 'meera@x.org', 'edit');
  h.st.perms = [];
  const r = await h.call(MEERA, 'GET', `/api/library/sessions/${h.id}/package/direct`);
  assert.equal(r.body.grant.state, 'active');
  assert.equal(h.st.perms.length, 1);
  assert.ok(r.body.folders.versions);
});

test('commit applies the grants waiting on the copy', async () => {
  const h = await http();
  await h.connect(2, 'meera@x.org', 'meera@zoho.com');
  const [pkg] = await h.lib.select('LibPackage', {});
  await h.lib.update('LibPackage', pkg.id, { committed: 0, state: 'pending' });
  await h.access.share(h.row, h.ownerGrant, 'meera@x.org', 'edit');
  assert.equal((await h.grantRow('meera@x.org')).state, 'needs_copy');
  const base = `/api/library/sessions/${h.id}/package`;
  await h.call(ADA, 'POST', base + '/begin', { folderId: 'FOLDER', totalBytes: 5 });
  const c = await h.call(ADA, 'POST', base + '/commit', { folderId: 'FOLDER', fileCount: 1, files: [{ path: 'greenroom-share.json', id: 'fm', size: 5 }] });
  assert.equal(c.status, 200);
  assert.equal((await h.grantRow('meera@x.org')).state, 'active');
});

test('library rows and detail carry edit:{state,message} per row and per person', async () => {
  const h = await http();
  await h.connect(2, 'meera@x.org', 'meera@zoho.com');
  await h.access.share(h.row, h.ownerGrant, 'meera@x.org', 'edit');
  await h.access.share(h.row, h.ownerGrant, 'vic@x.org', 'view');
  const list = await h.call(MEERA, 'GET', '/api/library/sessions');
  assert.deepEqual(list.body.sessions[0].edit, { state: 'active', message: '' });
  assert.deepEqual((await h.call(VIC, 'GET', '/api/library/sessions')).body.sessions[0].edit, { state: 'view', message: '' });
  assert.deepEqual((await h.call(ADA, 'GET', '/api/library/sessions')).body.sessions[0].edit, { state: 'active', message: '' });
  const detail = (await h.call(ADA, 'GET', `/api/library/sessions/${h.id}`)).body;
  assert.equal(detail.session.edit.state, 'active');
  assert.equal(detail.people.find((p) => p.email === 'meera@x.org').edit.state, 'active');
  assert.equal(detail.people.find((p) => p.email === 'vic@x.org').edit.state, 'view');
  assert.equal(detail.people.find((p) => p.email === 'ada@x.org').edit.state, 'active');
});

test('/api/workdrive/token: a Mac\'s device token gets one; a web cookie is refused with 403', async () => {
  const { lib } = fakeLib();
  const auth = makeAuth({ lookup: async (req) => req.user || null, libFor: () => lib });
  const env = { ZOHO_CLIENT_ID: 'id', ZOHO_CLIENT_SECRET: 'secret' };
  const wd = makeWorkDrive({ auth, libFor: () => lib, env, clock: () => T0, fetch: async () => jres({ access_token: 'AT', expires_in_sec: 3600 }) });
  await lib.insert('WorkDriveLink', { user_id: '1', dc: 'us', refresh_token: R.encryptToken('RT', env), scopes: R.SCOPES, created: 1, updated: 1 });
  const cookie = await wd.handle({ method: 'GET', path: '/api/workdrive/token', req: { user: ADA, headers: {} }, headers: {} });
  assert.equal(cookie.status, 403); assert.ok(!JSON.stringify(cookie.body).includes('AT'));
  const TOKEN = 'cd'.repeat(32);
  await lib.insert('DeviceLink', { user_id: '1', email: 'ada@x.org', user_name: 'Ada', token_hash: require('node:crypto').createHash('sha256').update(TOKEN).digest('hex'), name: 'Mac', created: 1, last_seen: 1 });
  const headers = { authorization: 'Bearer ' + TOKEN };
  const mac = await wd.handle({ method: 'GET', path: '/api/workdrive/token', req: { headers }, headers });
  assert.equal(mac.status, 200); assert.equal(mac.body.accessToken, 'AT');
});

test('connect: the callback keeps the Greenroom email, zuid and Zoho email from users/me and applies waiting grants', async () => {
  const w = await world();
  const env = { ZOHO_CLIENT_ID: 'id', ZOHO_CLIENT_SECRET: 'secret' };
  await w.access.share(w.row, w.ownerGrant, 'meera@x.org', 'edit');
  await w.lib.insert('DeviceLink', { user_id: '2', email: 'meera@x.org', user_name: 'Meera', token_hash: 'h', name: 'Mac', created: 1, last_seen: 1 });
  const auth = makeAuth({ lookup: async () => ({ user_id: 2, email_id: 'meera@x.org', first_name: 'Meera' }), libFor: () => w.lib });   // the browser that approved is Meera's (AS2)
  const fetch = async (url, o = {}) => {
    if (url.endsWith('/oauth/v2/token')) return jres({ access_token: 'AT', refresh_token: 'RT', api_domain: 'https://www.zohoapis.com', expires_in_sec: 3600 });
    if (url.endsWith('/workdrive/api/v1/users/me')) { assert.equal(o.headers.Authorization, 'Zoho-oauthtoken AT'); return jres({ data: { id: 'Z777', attributes: { email_id: 'Meera@Zoho.com' } } }); }
    return jres({}, 404);
  };
  const wd = makeWorkDrive({ auth, libFor: () => w.lib, env, clock: () => T0, fetch, onConnected: (a) => w.grants.onUserConnected(a) });
  const ticket = R.signTicket('2', env, T0);
  const r = await wd.handle({ method: 'GET', path: '/api/workdrive/callback', req: { headers: {} }, headers: { host: 'app.example.in' }, query: { code: 'C', state: ticket, 'accounts-server': 'https://accounts.zoho.com' } });
  assert.equal(r.status, 200);
  const link = (await w.lib.select('WorkDriveLink', { user_id: '2' }))[0];
  assert.deepEqual([link.email, link.zuid, link.zoho_email], ['meera@x.org', 'Z777', 'meera@zoho.com']);
  assert.ok(!r.html.includes('RT'));
  assert.equal((await w.grantRow('meera@x.org')).state, 'active', 'the pending grant applied at connect');
  assert.equal(w.st.perms[0].email, 'meera@zoho.com');
});
