'use strict';
// Access ends when it is ended (docs/specs/workdrive-sharing.md, "Access ends"; AC1 to AC12 of the 2026-12-22 sharing audit).
// Every test is written from the side of the removed person (or the one trying something they may no longer do), with the people
// who must keep access checked beside them. WorkDrive and the Data Store are fakes; each failure case is here too.
const test = require('node:test');
const assert = require('node:assert/strict');
const { makeAuth } = require('../appsail/auth');
const { makeLibrary } = require('../appsail/library');
const { makePackages } = require('../appsail/packages');
const { makeGrants } = require('../appsail/grants');
const { makeSessions } = require('../appsail/sessions');
const { makeSessionAccess } = require('../appsail/session-access');
const { WdError } = require('../appsail/workdrive');
const R = require('../appsail/workdrive-rules');
const { fakeLib } = require('./helpers-lib');

const T0 = 1_700_000_000_000;
const PAGE = { 'x-greenroom': '1' };
const person = (n, id) => ({ user_id: id, email_id: n + '@x.org', first_name: n });
const ADA = person('ada', 1), OP = person('op', 2), MOD = person('mod', 3), EVE = person('eve', 4), HOST = person('host', 5), PLAN = person('plan', 6);
const who = (u) => ({ userId: String(u.user_id), email: u.email_id });
const jres = (json, status = 200) => ({ ok: status < 400, status, json: async () => json });

function world() {
  const { lib, backend } = fakeLib();
  const auth = makeAuth({ lookup: async (req) => req.user || null, libFor: () => lib });
  const st = { now: T0 + 60_000, ownerUp: true, down: false, listDown: false, perms: [], seq: 0, trashed: [], trashFail: false, deleteFail: false, loseAnswer: false, texts: {}, mails: [] };
  const dir = (id, name) => ({ id, name, folder: true });
  const tree = {
    PKGFOLDER1: [{ id: 'MANIF1', name: 'greenroom-share.json', size: 50 }, dir('VERS01', 'versions'), dir('MED001', 'shared-media'), dir('REN001', 'renders'), dir('SEC001', 'sections'),
      { id: 'EXPID1', name: 'Edited.mp4', size: 900 }, { id: 'RECID1', name: 'Take 1.mp4', size: 2000 }],
    VERS01: [], MED001: [], REN001: [], SEC001: [],
  };
  const kids = (id) => (tree[id] || []).map((c) => ({ id: c.id, attributes: { name: c.name, is_folder: !!c.folder, storage_info: { size_in_bytes: c.size || 0 } } }));
  const manifest = (files) => JSON.stringify({ format: 1, files: files || [{ path: 'Edited.mp4', size: 900, hash: 'x' }, { path: 'Take 1.mp4', size: 2000, hash: 'x' }] });
  st.texts.MANIF1 = manifest();
  const fetch = async (url, o = {}) => {
    if (st.down) return jres({}, 500);
    let m;
    if (o.method === 'GET' && /\/permissions$/.test(url)) return jres({ data: st.perms.map((p) => ({ id: p.id, attributes: { email_id: p.email, role_id: 5 } })) });
    if (o.method === 'POST' && url.endsWith('/permissions')) {
      const a = JSON.parse(o.body).data.attributes;
      const p = { id: `perm${++st.seq}`, email: a.email_id.toLowerCase() };
      st.perms.push(p);
      if (st.loseAnswer) { st.loseAnswer = false; throw new Error('timeout'); }
      return jres({ data: [{ id: p.id, attributes: {} }] });
    }
    if (o.method === 'DELETE' && (m = /\/permissions\/([^/]+)$/.exec(url))) {
      if (st.deleteFail) return jres({}, 500);
      st.perms = st.perms.filter((p) => p.id !== decodeURIComponent(m[1]));
      return jres({ data: {} });
    }
    if (o.method === 'GET' && (m = /\/files\/([^/?]+)\/files\?/.exec(url))) return st.listDown ? jres({}, 500) : jres({ data: kids(m[1]) });
    if (o.method === 'GET' && (m = /\/files\/([^/?]+)$/.exec(url))) return tree[m[1]] ? jres({ data: { id: m[1] } }) : jres({}, 404);
    if (o.method === 'PATCH' && (m = /\/files\/([^/?]+)$/.exec(url))) { if (st.trashFail) return jres({}, 500); st.trashed.push(m[1]); return jres({ data: {} }); }
    if (o.method === 'POST' && url.endsWith('/links')) return jres({ data: { attributes: { download_url: 'https://dl.example/x' } } });
    if (o.method === 'GET' && (m = /\/v1\/workdrive\/download\/([^/?]+)$/.exec(url))) {
      if (st.texts[m[1]] === undefined) return jres({}, 404);
      const b = Buffer.from(st.texts[m[1]]);
      return { ok: true, status: 200, arrayBuffer: async () => b.buffer.slice(b.byteOffset, b.byteOffset + b.length) };
    }
    return jres({}, 404);
  };
  const workdrive = { async tokenFor(uid) {
    if (String(uid) === '1' && !st.ownerUp) throw new WdError(409, 'reconnect', 'x');
    return { accessToken: 'TOKEN-' + uid, dc: 'in', api: 'https://www.zohoapis.in', upload: 'https://upload.zoho.in', download: 'https://download.zoho.in', scopes: R.SCOPES };
  } };
  const grants = makeGrants({ libFor: () => lib, tokenFor: (u) => workdrive.tokenFor(u), fetch, clock: () => st.now });
  const packages = makePackages({ libFor: () => lib, workdrive, grants, auth, fetch, clock: () => st.now, env: { ZOHO_CLIENT_SECRET: 's' }, sectionsFor: async () => st.sections || [], takesFor: async () => st.takes || [] });
  const library = makeLibrary({ auth, libFor: () => lib, packages, grants, crewFor: () => st.crew || [], clock: () => st.now, deliver: async (o) => { st.mails.push(o.to); return { mail: 'sent' }; } });
  const sessions = makeSessions({ auth, libFor: () => lib, clock: () => st.now, accessFor: (l, req) => makeSessionAccess({ lib: l, onChange: req ? grants.changed(req) : null }) });
  const call = (user, method, path, body, query) => library.handle({ method, path, req: { user, headers: PAGE }, headers: PAGE, body: body || {}, query: query || {}, store: {}, now: st.now });
  const access = () => makeSessionAccess({ lib, onChange: grants.changed({}) });
  const rowOf = async (id) => (await lib.select('LibSession', { id: String(id) }))[0];
  const roleOf = async (id, u) => { const g = await makeSessionAccess({ lib }).grantFor(await rowOf(id), who(u)); return g ? g.role : null; };
  const rows = (t, w) => lib.select(t, w || {});
  const connect = (u, zoho) => lib.insert('WorkDriveLink', { user_id: String(u.user_id), email: u.email_id, zoho_email: zoho || u.email_id, dc: 'in', refresh_token: 'x', scopes: R.SCOPES });
  return { lib, backend, st, tree, manifest, grants, packages, library, sessions, call, access, rowOf, roleOf, rows, connect };
}
// A session owned by Ada with a ready cloud copy.
async function published(w) {
  const c = await w.call(ADA, 'POST', '/api/library/packages', { key: 'k1', title: 'T', lengthSeconds: 60 });
  const id = c.body.id;
  const [p] = await w.rows('LibPackage', { session: id });
  await w.lib.update('LibPackage', p.id, { folder_id: 'PKGFOLDER1', state: 'ready', committed: T0, renders_id: 'REN001', versions_id: 'VERS01', media_id: 'MED001', sections_folder: 'SEC001' });
  return id;
}
const share = (w, id, u, role, extra) => w.call(ADA, 'POST', `/api/library/sessions/${id}/share`, { email: u.email_id, role, ...extra });
const crewRows = (list) => JSON.stringify(list);

// ---- AC1: LibAccess is the only source of rights

test('AC1: an operator the owner cut to Can view cannot invite anyone, whatever the old crew list says', async () => {
  const w = world(); const id = await published(w);
  await w.lib.update('LibSession', id, { crew: crewRows([{ id: 'c', name: 'Op', role: 'operator', email: OP.email_id, userId: '2' }]) });
  await w.access().seedCrew(id, ADA.email_id, [{ role: 'operator', email: OP.email_id }], '1');
  await share(w, id, OP, 'view');
  const g = await w.access().grantFor(await w.rowOf(id), who(OP));
  assert.equal(g.canShare, false);
  const r = await w.call(OP, 'POST', `/api/library/sessions/${id}/share`, { email: EVE.email_id, role: 'edit' });
  assert.equal(r.status, 403);
  assert.equal(await w.roleOf(id, EVE), null);
});

test('AC1: owner, Can edit and the S23 managers keep their rights; a row with only the old crew list still has what it had (nothing)', async () => {
  const w = world();
  const { id } = await w.lib.insert('LibSession', { code: '123456', owner_id: '1', owner_email: ADA.email_id, started: 0, ended: 0, planner_id: '6', planner_email: PLAN.email_id, host_email: HOST.email_id, crew: crewRows([{ name: 'Mod', role: 'moderator', email: MOD.email_id }, { name: 'Op', role: 'operator', email: OP.email_id }]) });
  await w.lib.insert('LibAccess', { session: id, email: ADA.email_id, role: 'owner' });
  const a = w.access(), row = await w.rowOf(id);
  assert.equal((await a.grantFor(row, who(ADA))).canShare, true);
  assert.equal((await a.grantFor(row, who(PLAN))).canShare, true);
  assert.equal((await a.grantFor(row, who(HOST))).canShare, true);
  assert.equal(await a.grantFor(row, who(MOD)), null, 'the crew list alone never gave view');
  assert.equal(await a.grantFor(row, who(OP)), null);
});

// ---- AC2: one way to remove a person

async function invited(w, id, u, state = 'joined') { return (await w.lib.insert('CrewInvite', { session: String(id), email: u.email_id, role: 'operator', state, mail_state: 'sent', token_hash: 'h', created: T0 })).id; }

test('AC2: unshare takes the access row, the WorkDrive grant and the open invites', async () => {
  const w = world(); const id = await published(w);
  await w.connect(OP);
  await share(w, id, OP, 'edit');
  await invited(w, id, OP, 'pending');
  assert.equal(w.st.perms.length, 1);
  assert.equal((await w.call(ADA, 'POST', `/api/library/sessions/${id}/unshare`, { email: OP.email_id })).status, 200);
  assert.equal(await w.roleOf(id, OP), null);
  assert.equal(w.st.perms.length, 0);
  assert.deepEqual((await w.rows('CrewInvite', { email: OP.email_id })).map((i) => i.state), ['revoked']);
});

test('AC2: WorkDrive not answering at unshare: access ends at once, the permission is retried and shown to the owner', async () => {
  const w = world(); const id = await published(w);
  await w.connect(OP); await share(w, id, OP, 'edit');
  w.st.deleteFail = true;
  assert.equal((await w.call(ADA, 'POST', `/api/library/sessions/${id}/unshare`, { email: OP.email_id })).status, 200);
  assert.equal(await w.roleOf(id, OP), null);
  assert.equal((await w.rows('LibGrant'))[0].state, 'removing');
  w.st.deleteFail = false; w.st.now += 3600e3;
  await w.grants.check({ lib: w.lib, sessionId: id, req: {} });
  assert.equal(w.st.perms.length, 0);
});

test('AC2: the second step failing is reported and a retry finishes the job', async () => {
  const w = world(); const id = await published(w);
  await w.connect(OP); await share(w, id, OP, 'edit'); await invited(w, id, OP, 'pending');
  const real = w.backend.update; let fail = true;
  w.backend.update = async (t, ...a) => { if (t === 'CrewInvite' && fail) throw new Error('store'); return real(t, ...a); };
  assert.equal((await w.call(ADA, 'POST', `/api/library/sessions/${id}/unshare`, { email: OP.email_id })).status, 503);
  assert.equal(await w.roleOf(id, OP), null, 'access went first');
  assert.equal(w.st.perms.length, 0);
  fail = false;
  assert.equal((await w.call(ADA, 'POST', `/api/library/sessions/${id}/unshare`, { email: OP.email_id })).status, 200);
  assert.equal((await w.rows('CrewInvite'))[0].state, 'revoked');
});

test('AC2: Can edit cut to Can view removes the WorkDrive edit permission', async () => {
  const w = world(); const id = await published(w);
  await w.connect(OP); await share(w, id, OP, 'edit');
  await share(w, id, OP, 'view');
  assert.equal(w.st.perms.length, 0);
  assert.equal(await w.roleOf(id, OP), 'invited');
});

test('AC2: unshared while the session still runs: End session does not put them back; the rest of the crew are seeded', async () => {
  const w = world();
  const { id } = await w.lib.insert('LibSession', { code: '123456', owner_id: '1', owner_email: ADA.email_id, started: T0, ended: 0, crew: '[]' });
  const crew = [{ role: 'operator', email: OP.email_id }, { role: 'moderator', email: MOD.email_id }];
  await w.access().seedCrew(id, ADA.email_id, [], '1');
  await w.access().crewJoined(await w.rowOf(id), { email: OP.email_id, userId: '2' }, 'operator');
  assert.equal((await w.call(ADA, 'POST', `/api/library/sessions/${id}/unshare`, { email: OP.email_id })).status, 200);
  await w.access().seedCrew(id, ADA.email_id, crew, '1');
  assert.equal(await w.roleOf(id, OP), null);
  assert.equal(await w.roleOf(id, MOD), 'crew');
  // Shared again by hand: they are back.
  await share(w, id, OP, 'edit');
  assert.equal(await w.roleOf(id, OP), 'editor');
});

test('AC2: purging a deleted session takes the WorkDrive permissions with it', async () => {
  const w = world(); const id = await published(w);
  await w.connect(OP); await share(w, id, OP, 'edit');
  await w.lib.update('LibSession', id, { trashed: T0 });
  assert.equal((await w.call(ADA, 'DELETE', `/api/library/sessions/${id}`)).status, 200);
  assert.equal(w.st.perms.length, 0);
  assert.equal((await w.rows('LibAccess', { session: id })).length, 0);
});

// ---- AC3: only files the server has seen in this session's own folder are trashed

async function editor(w, id, u) { await w.connect(u); await share(w, id, u, 'edit'); }
const renderBody = { name: 'Cut.mp4', size: 10 };

test('AC3: a render file id outside renders/ is never trashed (cancel after progress)', async () => {
  const w = world(); const id = await published(w); await editor(w, id, OP);
  const made = await w.call(OP, 'POST', `/api/library/sessions/${id}/renders`, renderBody);
  await w.call(OP, 'POST', `/api/library/sessions/${id}/renders/${made.body.id}/progress`, { doneBytes: 5, fileId: 'RECID1' });
  assert.equal((await w.call(OP, 'POST', `/api/library/sessions/${id}/renders/${made.body.id}/cancel`, { fileId: 'EXPID1' })).status, 200);
  assert.deepEqual(w.st.trashed, []);
});

test('AC3: the real partial file in renders/ is still trashed; another render\'s file never', async () => {
  const w = world(); const id = await published(w); await editor(w, id, OP);
  w.tree.REN001.push({ id: 'PART01', name: 'Cut.mp4', size: 5 }, { id: 'OTHER1', name: 'Other.mp4', size: 9 });
  await w.lib.insert('LibRender', { session: id, file_id: 'OTHER1', name: 'Other.mp4', size: 9, by_id: '1', state: 'ready', made: T0 });
  const a = await w.call(OP, 'POST', `/api/library/sessions/${id}/renders`, renderBody);
  await w.call(OP, 'POST', `/api/library/sessions/${id}/renders/${a.body.id}/cancel`, { fileId: 'OTHER1' });
  assert.deepEqual(w.st.trashed, []);
  const b = await w.call(OP, 'POST', `/api/library/sessions/${id}/renders`, renderBody);
  await w.call(OP, 'POST', `/api/library/sessions/${id}/renders/${b.body.id}/cancel`, { fileId: 'PART01' });
  assert.deepEqual(w.st.trashed, ['PART01']);
});

test('AC3: WorkDrive cannot be read -> nothing is trashed', async () => {
  const w = world(); const id = await published(w); await editor(w, id, OP);
  w.tree.REN001.push({ id: 'PART01', name: 'Cut.mp4', size: 5 });
  const a = await w.call(OP, 'POST', `/api/library/sessions/${id}/renders`, renderBody);
  w.st.listDown = true;
  assert.equal((await w.call(OP, 'POST', `/api/library/sessions/${id}/renders/${a.body.id}/cancel`, { fileId: 'PART01' })).status, 200);
  assert.deepEqual(w.st.trashed, []);
});

test('AC3: cut to Can view after starting an upload: no progress, commit or cancel any more; the owner still can', async () => {
  const w = world(); const id = await published(w); await editor(w, id, OP);
  w.tree.REN001.push({ id: 'PART01', name: 'Cut.mp4', size: 10 });
  const a = await w.call(OP, 'POST', `/api/library/sessions/${id}/renders`, renderBody);
  await share(w, id, OP, 'view');
  for (const ev of ['progress', 'commit', 'cancel']) assert.equal((await w.call(OP, 'POST', `/api/library/sessions/${id}/renders/${a.body.id}/${ev}`, { fileId: 'PART01', doneBytes: 1 })).status, 403, ev);
  assert.deepEqual(w.st.trashed, []);
  assert.equal((await w.call(ADA, 'POST', `/api/library/sessions/${id}/renders/${a.body.id}/cancel`, {})).status, 200);
  assert.deepEqual(w.st.trashed, ['PART01']);
});

test('AC3: section clips: a file outside sections/ is never trashed, on cancel or when the session is purged', async () => {
  const w = world(); const id = await published(w); await editor(w, id, OP);
  const clip = async (file) => (await w.lib.insert('LibSectionClip', { session: id, section: 's1', file_id: file, folder_id: '', name: 's1-1.mp4', size: 10, state: 'uploading', by_user: '2', made: T0, updated: w.st.now })).id;
  const a = await clip('');
  assert.equal((await w.call(OP, 'POST', `/api/library/sessions/${id}/sections/clips/${a}/cancel`, { fileId: 'RECID1' })).status, 200);
  assert.deepEqual(w.st.trashed, []);
  await clip('OWNERS-OTHER-FILE');
  w.tree.SEC001.push({ id: 'CLIP01', name: 's1-2.mp4', size: 10 });
  await clip('CLIP01');
  await w.lib.update('LibSession', id, { trashed: T0 });
  assert.equal((await w.call(ADA, 'DELETE', `/api/library/sessions/${id}`)).status, 200);
  assert.ok(!w.st.trashed.includes('OWNERS-OTHER-FILE') && !w.st.trashed.includes('RECID1'), w.st.trashed.join());
  assert.ok(w.st.trashed.includes('CLIP01'));
});

// ---- AC4: stop sharing and delete the cloud copy

const remove = (w, id) => w.call(ADA, 'POST', `/api/library/sessions/${id}/package/remove`, { deleteCopy: true });

test('AC4: everyone loses access, roomless or room session, and the session stays in the owner\'s list without a copy', async () => {
  for (const extra of [{}, { code: '123456' }, { session_key: 'l:zz' }]) {
    const w = world(); const id = await published(w);
    await w.lib.update('LibSession', id, extra);
    await w.connect(OP); await share(w, id, OP, 'edit'); await share(w, id, EVE, 'view');
    assert.equal((await remove(w, id)).status, 200);
    assert.equal(await w.roleOf(id, OP), null); assert.equal(await w.roleOf(id, EVE), null);
    assert.equal(w.st.perms.length, 0);
    assert.ok(w.st.trashed.includes('PKGFOLDER1'));
    const list = (await w.call(ADA, 'GET', '/api/library/sessions')).body.sessions;
    assert.equal(list.length, 1, JSON.stringify(extra));
    assert.equal(list[0].hasPackage, false);
  }
});

test('AC4: saving the same session to the cloud again uses the same row', async () => {
  const w = world(); const id = await published(w);
  await remove(w, id);
  const again = await w.call(ADA, 'POST', '/api/library/packages', { key: 'k1', title: 'T', lengthSeconds: 60 });
  assert.equal(again.body.id, id);
});

test('AC4: WorkDrive fails to take the copy: people have lost access already, the answer says so, a retry finishes', async () => {
  const w = world(); const id = await published(w); await share(w, id, EVE, 'view');
  w.st.trashFail = true;
  const r = await remove(w, id);
  assert.equal(r.status, 502);
  assert.match(r.body.error, /can no longer see it/);
  assert.equal(await w.roleOf(id, EVE), null);
  assert.equal((await w.rows('LibPackage')).length, 1);
  w.st.trashFail = false; w.st.ownerUp = false;
  assert.equal((await remove(w, id)).status, 409, 'owner not connected');
  w.st.ownerUp = true;
  assert.equal((await remove(w, id)).status, 200);
  assert.equal((await w.rows('LibPackage')).length, 0);
});

test('AC4: access that cannot be removed keeps the copy', async () => {
  const w = world(); const id = await published(w); await share(w, id, EVE, 'view');
  const real = w.backend.remove; w.backend.remove = async (t, ...a) => { if (t === 'LibAccess') throw new Error('store'); return real(t, ...a); };
  assert.equal((await remove(w, id)).status, 503);
  assert.deepEqual(w.st.trashed, []);
});

// ---- AC5: removed from the live crew

async function liveWorld() {
  const w = world();
  const { id } = await w.lib.insert('LibSession', { code: '123456', owner_id: '1', owner_email: ADA.email_id, started: T0, ended: 0, crew: '[]', session_key: 'abc', planner_email: PLAN.email_id, planner_id: '6' });
  await w.access().seedCrew(id, ADA.email_id, [], '1');
  const joins = async (u, role) => w.access().crewJoined(await w.rowOf(id), { email: u.email_id, userId: String(u.user_id) }, role);
  const kick = (u) => w.sessions.onRemoved({ lib: w.lib, key: 'abc', user: { email: u.email_id, id: String(u.user_id) }, req: {} });
  return { ...w, id, joins, kick };
}

test('AC5: removed from the live crew: the access they got by joining ends, with its WorkDrive permission, and End session keeps it that way', async () => {
  const w = await liveWorld();
  await w.lib.insert('LibPackage', { session: w.id, owner_id: '1', folder_id: 'PKGFOLDER1', state: 'ready', committed: T0 });
  await w.connect(OP);
  await w.joins(OP, 'operator'); await w.joins(MOD, 'moderator');
  assert.equal(w.st.perms.length, 1);
  await w.kick(OP); await w.kick(MOD);
  assert.equal(await w.roleOf(w.id, OP), null); assert.equal(await w.roleOf(w.id, MOD), null);
  assert.equal(w.st.perms.length, 0);
  await w.access().seedCrew(w.id, ADA.email_id, [], '1');
  assert.equal(await w.roleOf(w.id, OP), null);
});

test('AC5: access shared separately stays, before or after joining; the planner keeps theirs; an unknown row is treated as shared', async () => {
  const w = await liveWorld();
  const id = w.id;
  await share(w, id, EVE, 'view'); await w.joins(EVE, 'moderator');
  await w.joins(OP, 'operator'); await share(w, id, OP, 'edit');   // shared by hand after joining
  await w.joins(PLAN, 'operator');
  await w.lib.insert('LibAccess', { session: id, email: MOD.email_id, role: 'crew' });   // no invited_by: unknown
  for (const u of [EVE, OP, PLAN, MOD]) await w.kick(u);
  assert.equal(await w.roleOf(id, EVE), 'invited');
  assert.equal(await w.roleOf(id, OP), 'editor');
  assert.equal(await w.roleOf(id, PLAN), 'editor');
  assert.equal(await w.roleOf(id, MOD), 'crew');
  assert.equal(await w.roleOf(id, ADA), 'owner');
});

test('AC5: a store hiccup while removing is retried', async () => {
  const w = await liveWorld();
  await w.joins(OP, 'operator');
  const real = w.backend.remove; let fails = 1; w.backend.remove = async (t, ...a) => { if (t === 'LibAccess' && fails-- > 0) throw new Error('store'); return real(t, ...a); };
  await w.kick(OP);
  assert.equal(await w.roleOf(w.id, OP), null);
});

test('AC5: a removal counts once and logs nothing', async () => {
  const w = await liveWorld();
  await w.joins(OP, 'operator');
  const real = console.error; const logged = []; console.error = (...a) => logged.push(a.join(' '));
  try { assert.equal(await w.kick(OP), 1); } finally { console.error = real; }
  assert.deepEqual(logged, []);
});

test('the WorkDrive permission goes while a session is in Recently deleted, and comes back with a restore', async () => {
  const w = world();
  const id = await published(w);
  await editor(w, id, EVE);
  assert.equal(w.st.perms.length, 1);
  assert.equal((await w.call(ADA, 'POST', `/api/library/sessions/${id}/trash`)).status, 200);
  assert.equal(w.st.perms.length, 0);
  assert.equal(await w.roleOf(id, EVE), null);
  assert.equal((await w.call(ADA, 'POST', `/api/library/sessions/${id}/restore`)).status, 200);
  assert.equal(w.st.perms.length, 1);
  assert.equal(await w.roleOf(id, EVE), 'editor');
});

test('AC9: an accent spelled two ways is the same file', () => {
  const S = require('../appsail/package-state');
  const text = JSON.stringify({ files: [{ path: 'Cafe\u0301.mp4', size: 5 }] });
  assert.equal(S.verifyManifest(text, [{ path: 'Caf\u00e9.mp4', size: 5 }], { ok: true }).ok, true);
  assert.equal(S.verifyManifest(text, [{ path: 'Caf\u00e9.mp4', size: 4 }], { ok: true }).ok, false);
});

// ---- AC6: the attempt is recorded before the POST

test('AC6: our share landed but its answer was lost: the permission is found again, kept as ours and removed by unshare', async () => {
  const w = world(); const id = await published(w); await w.connect(OP);
  w.st.loseAnswer = true;
  await share(w, id, OP, 'edit');
  assert.equal(w.st.perms.length, 1);
  w.st.now += 3600e3;
  await w.grants.check({ lib: w.lib, sessionId: id, req: {} });
  const [g] = await w.rows('LibGrant');
  assert.equal(g.state, 'active'); assert.equal(g.perm_id, 'perm1');
  await w.call(ADA, 'POST', `/api/library/sessions/${id}/unshare`, { email: OP.email_id });
  assert.equal(w.st.perms.length, 0);
});

test('AC6: unshared before the retry: the permission our lost call made is still taken away, with retries', async () => {
  const w = world(); const id = await published(w); await w.connect(OP);
  w.st.loseAnswer = true;
  await share(w, id, OP, 'edit');
  w.st.deleteFail = true;
  await w.call(ADA, 'POST', `/api/library/sessions/${id}/unshare`, { email: OP.email_id });
  assert.equal((await w.rows('LibGrant'))[0].state, 'removing');
  w.st.deleteFail = false; w.st.now += 3600e3;
  await w.grants.check({ lib: w.lib, sessionId: id, req: {} });
  assert.equal(w.st.perms.length, 0);
  assert.equal((await w.rows('LibGrant')).length, 0);
});

test('AC6: a permission that was there before any attempt is never removed', async () => {
  const w = world(); const id = await published(w); await w.connect(OP);
  w.st.perms.push({ id: 'byhand', email: OP.email_id });
  await share(w, id, OP, 'edit');
  await w.call(ADA, 'POST', `/api/library/sessions/${id}/unshare`, { email: OP.email_id });
  assert.deepEqual(w.st.perms.map((p) => p.id), ['byhand']);
});

// ---- AC8: resend never re-adds

test('AC8: resend to somebody without access is refused and adds nobody; to somebody listed it sends', async () => {
  const w = world(); const id = await published(w); await share(w, id, EVE, 'view');
  await w.call(ADA, 'POST', `/api/library/sessions/${id}/unshare`, { email: EVE.email_id });
  w.st.mails.length = 0;
  const r = await share(w, id, EVE, 'view', { resend: true });
  assert.equal(r.status, 409);
  assert.equal(await w.roleOf(id, EVE), null);
  assert.deepEqual(w.st.mails, []);
  await share(w, id, OP, 'view');
  assert.equal((await share(w, id, OP, 'view', { resend: true })).status, 200);
  assert.deepEqual(w.st.mails, [OP.email_id, OP.email_id]);
});

// ---- AC9: a commit checks every file of the manifest

async function uploading(w) {
  const c = await w.call(ADA, 'POST', '/api/library/packages', { key: 'k9', title: 'T' });
  const id = c.body.id;
  await w.call(ADA, 'POST', `/api/library/sessions/${id}/package/begin`, { folderId: 'PKGFOLDER1' });
  const commit = () => w.call(ADA, 'POST', `/api/library/sessions/${id}/package/commit`, { folderId: 'PKGFOLDER1', size: 1, lengthSeconds: 1, files: [{ path: 'greenroom-share.json', id: 'MANIF1', size: 50 }] });
  return { id, commit };
}

test('AC9: a file the manifest names that is missing or the wrong size fails the commit', async () => {
  for (const files of [[{ path: 'gone.mov', size: 5 }], [{ path: 'Take 1.mp4', size: 1999 }]]) {
    const w = world(); w.st.texts.MANIF1 = w.manifest(files);
    const u = await uploading(w);
    const r = await u.commit();
    assert.equal(r.status, 409);
    assert.match(r.body.error, new RegExp(files[0].path));
    assert.equal(r.body.code, 'verify_failed');
  }
});

test('AC9: a complete manifest commits; a manifest WorkDrive will not hand over is "try again", not a broken upload', async () => {
  const w = world(); const u = await uploading(w);
  delete w.st.texts.MANIF1;
  assert.equal((await u.commit()).status, 502);
  assert.equal((await w.rows('LibPackage'))[0].state, 'uploading');
  w.st.texts.MANIF1 = w.manifest();
  assert.equal((await u.commit()).status, 200);
});

// ---- AC10: one choice of video for the player and YouTube

test('AC10: with several takes the player and YouTube pick the same file: take 1, not the biggest', async () => {
  const w = world(); const id = await published(w);
  w.tree.PKGFOLDER1 = w.tree.PKGFOLDER1.filter((f) => !/\.mp4$/.test(f.name)).concat([{ id: 'TAKE1', name: 'Take 1.mp4', size: 100 }, { id: 'TAKE2', name: 'Take 2.mp4', size: 9000 }]);
  const row = await w.rowOf(id);
  const play = await w.call(ADA, 'GET', `/api/library/sessions/${id}/preview`);
  const yt = await w.packages.videoFor({ lib: w.lib, row, req: {}, source: '' });
  assert.equal(play.body.name, 'Take 1.mp4');
  assert.equal(yt.file.path, 'Take 1.mp4');
  assert.equal((await w.packages.videoFor({ lib: w.lib, row, req: {}, source: 'recording' })).file.path, 'Take 1.mp4');
});

test('AC10: an export or a chosen render still wins for both', async () => {
  const w = world(); const id = await published(w);
  const row = await w.rowOf(id);
  assert.equal((await w.call(ADA, 'GET', `/api/library/sessions/${id}/preview`)).body.name, 'Edited.mp4');
  assert.equal((await w.packages.videoFor({ lib: w.lib, row, req: {}, source: '' })).file.path, 'Edited.mp4');
});

// ---- AC11: a section change is told to everyone who sees the session

test('AC11: adding a section on an ended session tells the row; a refused change tells nobody', async () => {
  const S = require('./helpers-sections');
  const w = await S.world();
  const told = [];
  const { makeLibrary: make } = require('../appsail/library');
  const auth = makeAuth({ lookup: async (req) => req.user || null, libFor: () => w.lib });
  const lib = make({ auth, libFor: () => w.lib, packages: w.packages, appendSection: (a) => w.cohost.appendSectionEvent(a), onSections: (row) => told.push(String(row.id)) });
  const post = (user, body) => lib.handle({ method: 'POST', path: w.base + '/sections', req: { user, headers: S.PAGE }, headers: S.PAGE, body, query: {}, store: w.store, now: w.now.v });
  assert.equal((await post(S.ADA, { action: 'add', takeNo: 1, startMs: 60000, cid: 'z1' })).status, 201);
  assert.deepEqual(told, [String(w.id)]);
  assert.equal((await post(S.OUT, { action: 'add', takeNo: 1, startMs: 61000, cid: 'z2' })).status, 404);
  assert.equal(told.length, 1);
});

test('AC11: the change feed reaches the owner and the people shared with, by row id', async () => {
  const { makeChanges } = require('../appsail/changes');
  const tables = { LibAccess: [{ session: '7', email: 'eve@x.org' }], CrewInvite: [] };
  const changes = makeChanges({ select: async (t, where) => (tables[t] || []).filter((r) => Object.entries(where).every(([k, v]) => String(r[k]) === String(v))) });
  const before = changes.snapshot('eve@x.org').topics.sessions || 0;
  await changes.forRow({ id: '7', owner_email: 'ada@x.org' });
  await changes.idle();
  assert.notEqual(changes.snapshot('eve@x.org').topics.sessions || 0, before);
  changes.closeAll();
});
