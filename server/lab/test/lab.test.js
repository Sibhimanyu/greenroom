'use strict';
// Lab on the web (appsail/lab.js; docs/specs/lab-web.md LW1, LW5, LW6): its own tables, the sharing roles, the files only some may read,
// signed addresses, stream limits, Recently deleted.
const test = require('node:test');
const assert = require('node:assert/strict');
const { ADA, MEERA, VIC, OUT, T0, D, setup, published, share, drain, ticketOf, contents } = require('./helpers-lab');

const DAY = 24 * 3600 * 1000;
const lib = (s) => Object.entries(s.backend.tables).filter(([t, rows]) => /^(Lib|Crew|YouTube)/.test(t) && rows.length).map(([t]) => t);

test('the Mac’s upload: create is idempotent, commit makes it playable and adds no working folders', async () => {
  const s = setup();
  const p = await published(s);
  assert.equal(p.made.status, 200);
  assert.deepEqual(p.done.body, { ok: true, removed: false, state: 'ready' });
  const again = await s.call(ADA, 'POST', '/api/lab/packages', { body: { key: 'run-1' } });
  assert.deepEqual([again.body.id, again.body.existing], [p.id, true]);
  const mine = (await s.call(ADA, 'GET', '/api/lab/packages')).body.packages;
  assert.deepEqual(mine.map((x) => [x.id, x.title, x.ready]), [[p.id, 'Sign-up test', true]]);
  assert.ok(!s.drive.folders.PKGFOLDER1.some((c) => ['versions', 'shared-media', 'renders'].includes(c.name)));
  assert.equal((await s.call(null, 'POST', '/api/lab/packages', { body: { key: 'k' } })).status, 401);
  assert.equal((await s.call(ADA, 'POST', '/api/lab/packages', { headers: {}, body: { key: 'k' } })).status, 403);
  assert.equal((await s.call(ADA, 'GET', `/api/lab/sessions/${p.id}/package/direct`)).status, 404, 'no editing routes');
  assert.equal((await s.call(ADA, 'POST', `/api/lab/sessions/${p.id}/package/remove`)).status, 404);
});

test('separate tables: no Lab call writes a Greenroom row, and Greenroom never shows Lab', async () => {
  const s = setup();
  const p = await published(s);
  await share(s, p.id, MEERA, 'edit');
  await share(s, p.id, VIC, 'view');
  await s.call(ADA, 'PATCH', `/api/lab/sessions/${p.id}`, { body: { title: 'New name', baseRev: 0 } });
  await s.call(ADA, 'POST', `/api/lab/sessions/${p.id}/unshare`, { body: { email: 'vic@x.org' } });
  await s.call(ADA, 'POST', `/api/lab/sessions/${p.id}/trash`);
  await s.call(ADA, 'POST', `/api/lab/sessions/${p.id}/restore`);
  await s.call(ADA, 'GET', `/api/lab/sessions/${p.id}`);
  await s.call(ADA, 'GET', `/api/lab/sessions/${p.id}/view`);
  assert.deepEqual(lib(s), [], 'nothing outside Lab’s own tables');
  assert.deepEqual(Object.keys(s.backend.tables).filter((t) => t.startsWith('Lab') && s.backend.tables[t].length).sort(), ['LabAccess', 'LabGrant', 'LabPackage', 'LabSession']);
  for (const who of [ADA, MEERA]) {
    assert.deepEqual((await s.greenroom(who, 'GET', '/api/library/sessions')).body.sessions, []);
    assert.equal((await s.greenroom(who, 'GET', `/api/library/sessions/${p.id}`)).status, 404);
  }
});

test('a Greenroom row with the same id is another thing: each side sees only its own', async () => {
  const s = setup();
  const p = await published(s);
  s.backend.tables.LibSession = [{ id: p.id, owner_id: '4', owner_email: 'out@x.org', title: 'Greenroom one', started: T0, ended: T0 + 1000, code: '' }];
  s.backend.tables.LibAccess = [{ id: '9001', session: p.id, email: 'out@x.org', role: 'owner' }];
  assert.equal((await s.call(OUT, 'GET', `/api/lab/sessions/${p.id}`)).status, 404);
  assert.equal((await s.call(ADA, 'GET', `/api/lab/sessions/${p.id}`)).body.session.title, 'Sign-up test');
  await s.call(ADA, 'DELETE', `/api/lab/sessions/${p.id}`);   // not yet in Recently deleted
  await s.call(ADA, 'POST', `/api/lab/sessions/${p.id}/trash`);
  assert.equal((await s.call(ADA, 'DELETE', `/api/lab/sessions/${p.id}`)).status, 200);
  assert.equal(s.backend.tables.LibSession.length, 1);
  assert.equal(s.backend.tables.LibAccess.length, 1);
});

test('the list and the detail: mine and shared with me, and nothing for a stranger', async () => {
  const s = setup();
  const p = await published(s);
  await share(s, p.id, VIC, 'view');
  assert.deepEqual((await s.call(VIC, 'GET', '/api/lab/sessions')).body.sessions.map((x) => [x.id, x.role, x.mine, x.canEdit, x.hasPackage, x.title, x.owner.name]), [[p.id, 'invited', false, false, true, 'Sign-up test', 'Ada L']]);
  const own = (await s.call(ADA, 'GET', '/api/lab/sessions')).body.sessions[0];
  assert.deepEqual([own.role, own.mine, own.sharedCount, own.state, own.mode, own.rev], ['owner', true, 1, 'ended', 'record', 0]);
  assert.match(own.cloud.thumb, /^\/api\/lab\/sessions\/\d+\/thumb\?t=/);
  const d = (await s.call(ADA, 'GET', `/api/lab/sessions/${p.id}`)).body;
  assert.equal(d.canShare, true);
  assert.deepEqual(d.people.map((x) => [x.email, x.role]).sort(), [['ada@x.org', 'owner'], ['vic@x.org', 'invited']]);
  const seen = (await s.call(VIC, 'GET', `/api/lab/sessions/${p.id}`)).body;
  assert.deepEqual([seen.canShare, seen.people, seen.session.you.role], [false, undefined, 'invited']);
  assert.ok(!JSON.stringify(seen).includes('PKGFOLDER1'), 'Can view never learns the folder');
  assert.deepEqual((await s.call(OUT, 'GET', '/api/lab/sessions')).body.sessions, []);
  for (const path of ['', '/view', '/preview', '/package', '/file?path=notes.jsonl']) assert.equal((await s.call(OUT, 'GET', `/api/lab/sessions/${p.id}${path}`)).status, 404, path);
});

test('sharing roles: Can view cannot share or rename, Can edit can, only the owner deletes and stops sharing', async () => {
  const s = setup();
  const p = await published(s);
  await share(s, p.id, MEERA, 'edit');
  await share(s, p.id, VIC, 'view');
  const at = `/api/lab/sessions/${p.id}`;
  assert.equal((await share(s, p.id, OUT, 'view', VIC)).status, 403);
  assert.equal((await s.call(VIC, 'PATCH', at, { body: { title: 'x', baseRev: 0 } })).status, 403);
  assert.equal((await s.call(MEERA, 'PATCH', at, { body: { title: 'By Meera', baseRev: 0 } })).body.title, 'By Meera');
  assert.equal((await s.call(ADA, 'PATCH', at, { body: { title: 'Late', baseRev: 0 } })).status, 409);
  assert.equal((await share(s, p.id, OUT, 'view', MEERA)).status, 200);
  for (const who of [MEERA, VIC]) {
    assert.equal((await s.call(who, 'POST', at + '/trash')).status, 403);
    assert.equal((await s.call(who, 'POST', at + '/unshare', { body: { email: 'out@x.org' } })).status, 403);
    assert.equal((await s.call(who, 'POST', at + '/package/cancel')).status, 403);
  }
  assert.equal((await s.call(ADA, 'POST', at + '/share', { headers: {}, body: { email: 'z@x.org', role: 'view' } })).status, 403, 'needs the page header');
  assert.equal((await s.call(ADA, 'DELETE', at + '/share/out%40x.org')).status, 200);
  assert.equal((await s.call(OUT, 'GET', at)).status, 404);
  assert.equal((await s.call(ADA, 'POST', at + '/share', { body: { email: 'out@x.org', role: 'view', resend: true } })).body.code, 'no_access');
});

test('the invitation mail calls it a Lab recording and opens the Lab page', async () => {
  const sent = [];
  const s = setup({ deliver: async (m) => { sent.push(m); return { mail: 'sent' }; } });
  const p = await published(s);
  const r = await share(s, p.id, VIC, 'view');
  assert.deepEqual(r.body.delivery, { email: 'vic@x.org', mail: 'sent_fallback', via: 'no-reply@x.org' });
  assert.equal(sent[0].to, 'vic@x.org');
  assert.match(sent[0].content.subject, /shared the Lab recording "Sign-up test" with you/);
  assert.ok(sent[0].content.text.includes(`https://site.example/session/?id=${p.id}`));
  assert.ok(!sent[0].content.html.includes('/app/session/'));
  await share(s, p.id, VIC, 'view');
  assert.equal(sent.length, 1, 'no second mail unless asked');
});

test('view: every media path is a signed address and every data path a file address; a missing thing is left out', async () => {
  const s = setup();
  const p = await published(s);
  const v = (await s.call(ADA, 'GET', `/api/lab/sessions/${p.id}/view`)).body;
  assert.equal(v.canEdit, true);
  const [take] = v.takes, [device] = take.devices;
  assert.deepEqual([take.no, take.name, take.seconds, device.name], [1, 'Take 1', 20.4, D]);
  const base = `/api/lab/sessions/${p.id}/preview/stream?t=`;
  for (const [m, type, offset] of [[device.screen, 'video/mp4'], [device.camera, 'video/mp4'], [device.mic, 'audio/mp4', 0.12], [device.sound, 'audio/mp4', -0.1], [take.controlRoom, 'audio/mp4', 0]]) {
    assert.ok(m.url.startsWith(base));
    assert.deepEqual([m.type, m.offset], [type, offset]);
  }
  assert.deepEqual(Object.keys(device.data).sort(), ['activity', 'events', 'gaze', 'newbie', 'pointer', 'screens', 'web']);
  assert.equal(v.notes.url, `/api/lab/sessions/${p.id}/file?path=notes.jsonl`);
  assert.ok(take.log.url && take.transcript.url);
  assert.ok(!JSON.stringify(v).includes('null'));
  const bytes = await drain(await s.lab.packages.stream({ sessionId: p.id, ticket: ticketOf(device.mic.url), range: 'bytes=0-', req: {} }));
  assert.deepEqual([bytes.status, bytes.headers['Content-Type'], bytes.text], [206, 'audio/mp4', 'MIC']);
  const preview = (await s.call(ADA, 'GET', `/api/lab/sessions/${p.id}/preview`)).body;
  const video = await drain(await s.lab.packages.stream({ sessionId: p.id, ticket: ticketOf(preview.url), range: 'bytes=0-', req: {} }));
  assert.equal(video.text, 'SCREENVIDEO', 'the screen video is what plays by default');
});

test('pointer, events, web and activity are for the owner and Can edit only, however they are asked for', async () => {
  const s = setup();
  const p = await published(s);
  await share(s, p.id, MEERA, 'edit');
  await share(s, p.id, VIC, 'view');
  const at = `/api/lab/sessions/${p.id}`;
  const v = (await s.call(VIC, 'GET', at + '/view')).body;
  assert.equal(v.canEdit, false);
  assert.deepEqual(Object.keys(v.takes[0].devices[0].data).sort(), ['gaze', 'newbie', 'screens']);
  const hidden = ['pointer', 'events', 'web', 'activity'].map((k) => `Take 1.${D}.${k}.json`);
  for (const path of hidden) {
    assert.equal((await s.call(VIC, 'GET', at + '/file?path=' + encodeURIComponent(path))).status, 403, path);
    assert.equal((await drain(await s.call(MEERA, 'GET', at + '/file?path=' + encodeURIComponent(path)))).status, 200, path);
  }
  for (const body of [{}, { paths: [...hidden, 'Take 1.lab.json'] }]) {
    const r = await s.call(VIC, 'POST', at + '/package/access', { body });
    assert.equal(r.status, 200);
    const names = [...r.body.files, ...(r.body.all || [])].map((f) => f.path);
    assert.ok(![...hidden, 'Take 1.lab.json'].some((h) => names.includes(h)), 'neither links nor names');
    if (body.paths) assert.deepEqual(r.body.files, []);
  }
  const all = (await s.call(MEERA, 'POST', at + '/package/access', { body: {} })).body.all.map((f) => f.path);
  assert.ok([...hidden, 'Take 1.lab.json'].every((h) => all.includes(h)));
});

test('the log reaches Can view without typed or clicked detail; the owner gets it as written', async () => {
  const s = setup();
  const p = await published(s);
  await share(s, p.id, VIC, 'view');
  const at = `/api/lab/sessions/${p.id}/file?path=` + encodeURIComponent('Take 1.lab.json');
  const own = await drain(await s.call(ADA, 'GET', at));
  assert.ok(own.text.includes('SECRET-TYPED'));
  const seen = await drain(await s.call(VIC, 'GET', at));
  assert.equal(seen.headers['Content-Type'], 'application/json');
  for (const secret of ['SECRET-TYPED', 'Command V', 'bank.example', 'HomeWifi', '"button"', 'secretNew']) assert.ok(!seen.text.includes(secret), secret);
  const events = Object.fromEntries(JSON.parse(seen.text).map((e) => [e.kind, e.payload]));
  assert.deepEqual(events['control.click'], { ok: true });
  assert.deepEqual(events.command, { command: 'open_url', ok: true });
  assert.deepEqual(events['mark.begin'], { tool: 'pen', points: [[0, 1]] });
  assert.deepEqual(events['gaze.calibration'], { x: 0.1, y: 0.1 });
});

test('file serves only the data files lab-web.json names', async () => {
  const s = setup();
  const p = await published(s);
  const at = `/api/lab/sessions/${p.id}/file`;
  for (const path of ['session.json', 'lab-web.json', 'greenroom-share.json', `web/Take 1 - ${D}.mp4`, '../Take 1.lab.json', 'nope.json', '']) {
    assert.equal((await s.call(ADA, 'GET', at + '?path=' + encodeURIComponent(path))).status, 404, path);
  }
  assert.equal((await s.call(ADA, 'GET', at)).status, 404);
  const notes = await drain(await s.call(ADA, 'GET', at + '?path=notes.jsonl'));
  assert.deepEqual([notes.status, notes.headers['Content-Type'], notes.text], [200, 'application/x-ndjson', '{"text":"a note"}\n']);
});

test('a signed address of Lab opens nothing of Greenroom, and the other way round', async () => {
  const s = setup();
  const p = await published(s);
  // A Greenroom recording with the very same id, person and files, so only the signature can tell them apart.
  s.backend.tables.LibSession = s.backend.tables.LabSession.map((r) => ({ ...r }));
  s.backend.tables.LibAccess = s.backend.tables.LabAccess.map((r) => ({ ...r }));
  s.backend.tables.LibPackage = s.backend.tables.LabPackage.map((r) => ({ ...r }));
  const lab = (await s.call(ADA, 'GET', `/api/lab/sessions/${p.id}/preview`)).body;
  const green = (await s.greenroom(ADA, 'GET', `/api/library/sessions/${p.id}/preview`)).body;
  assert.ok(green.url.startsWith(`/api/library/sessions/${p.id}/preview/stream?t=`));
  const ask = async (packages, url) => (await drain(await packages.stream({ sessionId: p.id, ticket: ticketOf(url), range: 'bytes=0-', req: {} }))).status;
  assert.equal(await ask(s.lab.packages, lab.url), 206);
  assert.equal(await ask(s.packages, green.url), 206);
  assert.equal(await ask(s.packages, lab.url), 403);
  assert.equal(await ask(s.lab.packages, green.url), 403);
  const thumb = (await s.call(ADA, 'GET', '/api/lab/sessions')).body.sessions[0].cloud.thumb;
  assert.equal((await s.packages.thumb({ sessionId: p.id, ticket: ticketOf(thumb), req: {} })).status, 403);
  assert.equal((await drain(await s.lab.packages.thumb({ sessionId: p.id, ticket: ticketOf(thumb), req: {} }))).status, 200);
  const audio = (await s.call(ADA, 'GET', `/api/lab/sessions/${p.id}/view`)).body.takes[0].controlRoom;
  assert.equal(await ask(s.packages, audio.url), 403, 'Greenroom serves no audio kind');
});

test('an address stops working once the person is taken off', async () => {
  const s = setup();
  const p = await published(s);
  await share(s, p.id, VIC, 'view');
  const url = (await s.call(VIC, 'GET', `/api/lab/sessions/${p.id}/view`)).body.takes[0].devices[0].screen.url;
  await s.call(ADA, 'POST', `/api/lab/sessions/${p.id}/unshare`, { body: { email: 'vic@x.org' } });
  assert.equal((await s.lab.packages.stream({ sessionId: p.id, ticket: ticketOf(url), range: 'bytes=0-', req: {} })).status, 404);
});

test('stream limits are Lab’s own: a full Lab never answers 429 to Greenroom', async () => {
  const s = setup();
  const p = await published(s);
  s.backend.tables.LibSession = s.backend.tables.LabSession.map((r) => ({ ...r }));
  s.backend.tables.LibAccess = s.backend.tables.LabAccess.map((r) => ({ ...r }));
  s.backend.tables.LibPackage = s.backend.tables.LabPackage.map((r) => ({ ...r }));
  const lab = ticketOf((await s.call(ADA, 'GET', `/api/lab/sessions/${p.id}/preview`)).body.url);
  const green = ticketOf((await s.greenroom(ADA, 'GET', `/api/library/sessions/${p.id}/preview`)).body.url);
  s.drive.hold = true;
  const open = [];
  const ask = async (packages, ticket) => { const r = await packages.stream({ sessionId: p.id, ticket, range: 'bytes=0-', req: {} }); open.push(r); return r.status; };
  for (let i = 0; i < 12; i++) assert.equal(await ask(s.lab.packages, lab), 206);
  assert.equal(await ask(s.lab.packages, lab), 429);
  for (let i = 0; i < 4; i++) assert.equal(await ask(s.packages, green), 206, 'Greenroom keeps all four');
  assert.equal(await ask(s.packages, green), 429);
  // As the server does when a player goes away; destroying also stops each pipe's stall timer.
  const close = () => open.splice(0).forEach((r) => { if (r.body) { r.body.on('error', () => {}); r.body.destroy(); } r.done(); });
  close();
  assert.equal(await ask(s.lab.packages, lab), 206);
  close();
});

test('data files have their own limit too', async () => {
  const s = setup();
  const p = await published(s);
  const at = `/api/lab/sessions/${p.id}/file?path=notes.jsonl`;
  const open = [];
  for (let i = 0; i < 8; i++) open.push(await s.call(ADA, 'GET', at));
  assert.ok(open.every((r) => r.status === 200));
  assert.equal((await s.call(ADA, 'GET', at)).status, 429);
  open.forEach((r) => r.done());
  assert.equal((await drain(await s.call(ADA, 'GET', at))).status, 200);
});

test('Recently deleted: hidden from others, restorable for 30 days, then purged with the copy', async () => {
  const s = setup();
  const p = await published(s);
  await share(s, p.id, VIC, 'view');
  const at = `/api/lab/sessions/${p.id}`;
  const t = await s.call(ADA, 'POST', at + '/trash', { body: { cid: 'c1' } });
  assert.equal(Date.parse(t.body.purgeAt) - Date.parse(t.body.trashed), 30 * DAY);
  assert.equal((await s.call(VIC, 'GET', at)).status, 404);
  assert.deepEqual((await s.call(VIC, 'GET', '/api/lab/sessions')).body.sessions, []);
  assert.deepEqual((await s.call(ADA, 'GET', '/api/lab/sessions')).body.sessions, []);
  assert.equal((await s.call(ADA, 'GET', '/api/lab/sessions?trashed=1')).body.sessions[0].id, p.id);
  assert.equal((await s.call(ADA, 'PATCH', at, { body: { title: 'x', baseRev: 1 } })).status, 404);
  assert.equal((await s.call(ADA, 'POST', at + '/restore')).status, 200);
  assert.equal((await s.call(VIC, 'GET', at)).status, 200);
  await s.call(ADA, 'POST', at + '/trash');
  s.clock.now += 29 * DAY;
  assert.equal(await s.lab.sweepNow({}), 0);
  s.clock.now += 2 * DAY;
  s.drive.workdrive.connected.clear();
  await s.lab.sweepNow({});
  assert.equal(s.backend.tables.LabSession.length, 1, 'WorkDrive could not remove the copy: the rows stay for the next try');
  s.drive.workdrive.connected.add('1');
  assert.equal(await s.lab.sweepNow({}), 1);
  assert.deepEqual(s.drive.trashed, ['PKGFOLDER1']);
  for (const table of ['LabSession', 'LabPackage', 'LabAccess', 'LabGrant']) assert.deepEqual(s.backend.tables[table], [], table);
});

test('delete for good: only the owner, only from Recently deleted', async () => {
  const s = setup();
  const p = await published(s);
  await share(s, p.id, MEERA, 'edit');
  const at = `/api/lab/sessions/${p.id}`;
  assert.equal((await s.call(ADA, 'DELETE', at)).status, 409);
  await s.call(ADA, 'POST', at + '/trash');
  assert.equal((await s.call(MEERA, 'DELETE', at)).status, 404, 'a trashed one is the owner’s alone');
  assert.deepEqual((await s.call(ADA, 'DELETE', at)).body, { ok: true, id: p.id });
  assert.deepEqual(s.backend.tables.LabSession, []);
});

test('an upload canceled before anything was complete leaves nothing', async () => {
  const s = setup();
  s.drive.put('PKGFOLDER1', contents());
  const made = await s.call(ADA, 'POST', '/api/lab/packages', { body: { key: 'k' } });
  await s.call(ADA, 'POST', `/api/lab/sessions/${made.body.id}/package/begin`, { body: { folderId: 'PKGFOLDER1', totalBytes: 9 } });
  const r = await s.call(ADA, 'POST', `/api/lab/sessions/${made.body.id}/package/cancel`);
  assert.equal(r.body.removed, true);
  assert.deepEqual([s.backend.tables.LabSession, s.backend.tables.LabPackage, s.backend.tables.LabAccess], [[], [], []]);
});

test('an editor who connects WorkDrive later (on Greenroom’s address) is picked up by the sweep', async () => {
  const s = setup();
  const p = await published(s);
  await share(s, p.id, MEERA, 'edit');
  const grant = () => s.backend.tables.LabGrant.find((g) => g.email === 'meera@x.org');
  assert.equal(grant().state, 'needs_connect');
  await s.lab.sweepNow({});
  assert.equal(grant().state, 'needs_connect', 'still not connected');
  await s.lib.insert('WorkDriveLink', { email: 'meera@x.org', user_id: '2', zoho_email: 'meera@x.org' });
  s.clock.now += 60 * 1000;
  await s.lab.sweepNow({});
  assert.notEqual(grant().state, 'needs_connect', 'the WorkDrive permission is being given');
});

test('only the company\u2019s own accounts: uploading, watching and being shared with (LAB_EMAIL_DOMAINS)', async () => {
  const s = setup();
  const p = await published(s);
  const at = `/api/lab/sessions/${p.id}`;
  const GUEST = { user_id: 9, email_id: 'guest@elsewhere.org', first_name: 'Guest' };
  const refused = await s.call(ADA, 'POST', at + '/share', { body: { email: GUEST.email_id, role: 'view' } });
  assert.deepEqual([refused.status, refused.body.code], [400, 'share_domain']);
  assert.ok(!s.backend.tables.LabAccess.some((a) => a.email === GUEST.email_id));
  // Even with an access row (made before the rule, or by hand) such an account gets nothing.
  s.backend.tables.LabAccess.push({ id: '9100', session: p.id, email: GUEST.email_id, role: 'edit' });
  for (const [method, path, body] of [['GET', '/api/lab/sessions'], ['GET', at], ['GET', at + '/view'], ['GET', at + '/preview'], ['GET', at + '/file?path=notes.jsonl'], ['POST', '/api/lab/packages', { key: 'g' }]]) {
    const r = await s.call(GUEST, method, path, { body });
    assert.deepEqual([r.status, r.body.code, r.body.domains], [403, 'labs_domain', ['x.org']], method + ' ' + path);
  }
  assert.equal((await s.call(ADA, 'DELETE', at + '/share/guest%40elsewhere.org')).status, 200, 'the owner can still remove them');
});
