'use strict';
// Sharing only some sections (docs/specs/sections.md SC12 to SC17, SC23): one test per read path for a section-scoped reader, the part-mode video,
// and the two ways the scope columns can fail (missing, silently not kept). The server decides everything; nothing here trusts the page.
const test = require('node:test');
const assert = require('node:assert/strict');
const { makeAuth } = require('../appsail/auth');
const { makeLibrary } = require('../appsail/library');
const { ADA, VIC, WIL, EVA, ED, OUT, PAGE, T0, A, B, world, ticketOf, drain, PART_A, WHOLE_B } = require('./helpers-sections');

// ---------------- the reads of a scoped reader, one test each (SC15)
test('read path: the session detail of a part-mode reader has only their section and nothing else', async () => {
  const w = await world();
  assert.equal((await w.share(VIC, PART_A)).status, 200);
  const d = await w.call(VIC, 'GET', w.base);
  assert.equal(d.status, 200);
  assert.deepEqual(d.body.notes.map((n) => n.id), ['n1']);
  assert.deepEqual(d.body.questions.map((q) => q.id), ['1']);
  assert.deepEqual(d.body.reactions, { total: 2, byEmoji: { '👏': 2 }, buckets: [{ t: T0 + 11000, take: 10, n: 2 }] });
  assert.deepEqual(d.body.messages, []);
  assert.deepEqual(d.body.recording.clips.map((c) => c.id), ['cl1']);
  assert.deepEqual(d.body.recording.questions.map((q) => q.id), ['1']);
  assert.equal(d.body.recording.pauses, undefined);
  assert.equal(d.body.session.youtubeId, '');
  assert.equal(d.body.session.scoped, true);
  assert.equal(d.body.renders, undefined); assert.equal(d.body.play, undefined); assert.equal(d.body.people, undefined);
  assert.deepEqual(d.body.sections, [{ id: A, name: 'Asha', takeNo: 1, startMs: 0, endMs: 30000, source: 'auto', clip: { state: 'none' } }]);
  assert.deepEqual(d.body.scope, { mode: 'sections', video: 'part', sections: [A] });
  const text = JSON.stringify(d.body);
  for (const secret of ['Ben', 'ben@x.org', 'Q in B', 'note in B', 'private', 'abcdefghijk']) assert.equal(text.includes(secret), false, secret);
});
test('read path: the detail of a whole-video reader keeps the video but only their section\'s feedback', async () => {
  const w = await world();
  await w.share(WIL, WHOLE_B);
  const d = await w.call(WIL, 'GET', w.base);
  assert.deepEqual(d.body.notes.map((n) => n.id), ['n2']);
  assert.deepEqual(d.body.questions.map((q) => q.id), ['2']);
  assert.equal(d.body.reactions.total, 5);
  assert.equal(d.body.session.youtubeId, 'abcdefghijk');
  assert.ok(d.body.renders, 'renders stay in whole video mode');
  assert.equal(d.body.recording.length, 100);
  assert.deepEqual(d.body.sections.map((s) => s.id), [B]);
  assert.equal(JSON.stringify(d.body).includes('Asha'), false);
});
test('read path: whole viewers, the owner and the editor see every section; only the owner and editor see assignees', async () => {
  const w = await world();
  await w.share(EVA, {}); await w.share(ED, { role: 'edit' });
  const all = (b) => b.sections.map((s) => s.id);
  const own = await w.call(ADA, 'GET', w.base);
  assert.deepEqual(all(own.body), [A, B]); assert.equal(own.body.sections[1].assignee.email, 'ben@x.org');
  assert.deepEqual(own.body.scope, { mode: 'whole' });
  const ed = await w.call(ED, 'GET', w.base); assert.equal(ed.body.sections[1].assignee.email, 'ben@x.org');
  const eva = await w.call(EVA, 'GET', w.base);
  assert.deepEqual(all(eva.body), [A, B]); assert.equal(eva.body.sections[1].assignee, undefined);
  assert.equal(eva.body.notes.length, 0, 'feedback is for the owner and the people who can edit'); assert.equal(ed.body.notes.length, 2); assert.equal(eva.body.session.youtubeId, 'abcdefghijk');
  assert.equal(eva.body.session.scoped, undefined);
});
test('read path: the list marks a scoped row, counts within scope and blanks the YouTube id in part mode', async () => {
  const w = await world();
  await w.share(VIC, PART_A); await w.share(WIL, WHOLE_B);
  const vic = (await w.call(VIC, 'GET', '/api/library/sessions')).body.sessions[0];
  assert.equal(vic.scoped, true); assert.equal(vic.scopeVideo, 'part'); assert.equal(vic.youtubeId, ''); assert.equal(vic.noteCount, 1); assert.equal(vic.questionCount, 1);
  const wil = (await w.call(WIL, 'GET', '/api/library/sessions')).body.sessions[0];
  assert.equal(wil.scopeVideo, 'whole'); assert.equal(wil.youtubeId, 'abcdefghijk'); assert.equal(wil.noteCount, 1);
  const own = (await w.call(ADA, 'GET', '/api/library/sessions')).body.sessions[0];
  assert.equal(own.scoped, undefined); assert.equal(own.noteCount, 2);
});
test('read path: GET sections gives a scoped reader only their sections, without assignees', async () => {
  const w = await world();
  await w.share(VIC, PART_A);
  const r = await w.call(VIC, 'GET', w.base + '/sections');
  assert.equal(r.status, 200);
  assert.deepEqual(r.body.sections.map((s) => s.id), [A]);
  assert.equal(r.body.canEdit, false);
  assert.deepEqual(r.body.scope, { mode: 'sections', video: 'part', sections: [A] });
  assert.equal(JSON.stringify(r.body).includes('ben@x.org'), false);
  assert.equal((await w.call(OUT, 'GET', w.base + '/sections')).status, 404);
});
test('read path: the preview of a part-mode reader is only their section clip (SC17)', async () => {
  const w = await world();
  await w.clip(A, 1, 'clipA1'); await w.clip(B, 1, 'clipB1');
  await w.share(VIC, PART_A);
  const asked = (q) => w.call(VIC, 'GET', w.base + '/preview', null, q);
  for (const q of [undefined, { source: 'recording' }, { source: 'export' }, { source: 'render:5' }, { source: 'section:' + B }]) {
    const r = await asked(q); assert.equal(r.status, 403, JSON.stringify(q)); assert.equal(r.body.code, 'section_only');
  }
  const ok = await asked({ source: 'section:' + A });
  assert.equal(ok.status, 200);
  assert.deepEqual({ ...ok.body, url: '', expiresAt: 0 }, { kind: 'section', source: 'section:' + A, name: 's0000000a-1.mp4', type: 'video/mp4', size: 100000, url: '', expiresAt: 0, maybeUnplayable: false, clipStartMs: 0, startMs: 0, endMs: 30000, section: { id: A, name: 'Asha' }, timeMap: { v: 1, length: 30, segs: [{ takeNo: 1, src: [0, 30000], out: 0, rate: 1 }] } });
  assert.equal(ok.body.poster, undefined);
  const r = await w.packages.stream({ sessionId: w.id, ticket: ticketOf(ok.body.url), range: 'bytes=0-99', req: {} });
  assert.equal(r.status, 206); assert.equal((await drain(r)).length, 100); assert.equal(w.st.lastDownload, 'clipA1');
});
test('read path: no clip yet is clip_pending; a stale clip is never served; a moved section needs a new clip', async () => {
  const w = await world({ files: false });
  await w.share(VIC, PART_A);
  const asked = () => w.call(VIC, 'GET', w.base + '/preview', null, { source: 'section:' + A });
  assert.equal((await asked()).body.code, 'clip_pending');
  assert.equal((await w.call(VIC, 'GET', w.base)).body.sections[0].clip.state, 'none');
  await w.clip(A, 1, 'clipA1', { end_ms: 29000 });
  assert.equal((await asked()).body.code, 'clip_pending', 'cut for other bounds');
  await w.clip(A, 2, 'clipA1');   // the file is not in the sections folder (files: false)
  assert.equal((await asked()).body.code, 'clip_pending', 'a ready row whose file is gone');
  const w2 = await world();
  await w2.clip(A, 1, 'clipA1'); await w2.share(VIC, PART_A);
  const t = ticketOf((await w2.call(VIC, 'GET', w2.base + '/preview', null, { source: 'section:' + A })).body.url);
  const go = () => w2.packages.stream({ sessionId: w2.id, ticket: t, range: 'bytes=0-9', req: {} });
  assert.equal((await drain(await go())).length, 10);
  const mv = await w2.call(ADA, 'POST', w2.base + '/sections', { action: 'move', id: A, endMs: 20000, cid: 'mv1' });
  assert.equal(mv.status, 200);
  assert.equal((await go()).status, 403, 'the section moved: the clip is stale, the old address stops');
  assert.equal((await w2.call(VIC, 'GET', w2.base + '/preview', null, { source: 'section:' + A })).body.code, 'clip_pending');
});
test('read path: the package download, a version and the versions list are closed to a scoped reader (SC16)', async () => {
  const w = await world();
  await w.share(VIC, PART_A); await w.share(WIL, WHOLE_B);
  for (const who of [VIC, WIL]) {
    const a = await w.call(who, 'POST', w.base + '/package/access', {});
    assert.equal(a.status, 403); assert.equal(a.body.code, 'section_only');
    const v = await w.call(who, 'GET', w.base + '/package/versions/1');
    assert.equal(v.status, 403); assert.equal(v.body.code, 'section_only');
    assert.deepEqual((await w.call(who, 'GET', w.base + '/package/versions')).body.versions, []);
    assert.deepEqual((await w.call(who, 'GET', w.base + '/package')).body.versions, []);
  }
  assert.notEqual((await w.call(ADA, 'POST', w.base + '/package/access', {})).body.code, 'section_only', 'the owner is not stopped');
});
test('read path: renders and the list thumbnail are closed in part mode only', async () => {
  const w = await world();
  await w.share(VIC, PART_A); await w.share(WIL, WHOLE_B);
  assert.deepEqual((await w.call(VIC, 'GET', w.base + '/renders')).body, { renders: [], play: '' });
  assert.ok((await w.call(WIL, 'GET', w.base + '/renders')).body.sources, 'whole video mode keeps renders');
  const thumbOf = async (who) => { const l = (await w.call(who, 'GET', '/api/library/sessions')).body.sessions[0]; return l.cloud && l.cloud.thumb; };
  assert.equal(await thumbOf(VIC), undefined);
  // a thumbnail address made for Vic before he was narrowed (he was whole then) stops working
  const w2 = await world();
  await w2.lib.update('LibPackage', (await w2.lib.select('LibPackage', {}))[0].id, { poster_id: 'img1' });
  await w2.share(VIC, {});
  const thumb = await thumbOf2(w2, VIC);
  assert.ok(thumb);
  await w2.share(VIC, PART_A);
  const r = await w2.packages.thumb({ sessionId: w2.id, ticket: ticketOf(thumb), req: {} });
  assert.equal(r.status, 403);
});
async function thumbOf2(w, who) { const l = (await w.call(who, 'GET', '/api/library/sessions')).body.sessions[0]; return l.cloud && l.cloud.thumb; }
test('an old whole ticket used after the share was narrowed gets 403 (SC17)', async () => {
  const w = await world();
  await w.clip(A, 1, 'clipA1');
  await w.share(VIC, {});
  const whole = (await w.call(VIC, 'GET', w.base + '/preview')).body;
  const go = (t) => w.packages.stream({ sessionId: w.id, ticket: t, range: 'bytes=0-9', req: {} });
  assert.equal((await drain(await go(ticketOf(whole.url)))).length, 10, 'whole share: it plays');
  assert.equal((await w.share(VIC, PART_A)).status, 200);
  assert.equal((await go(ticketOf(whole.url))).status, 403, 'the video ticket');
  assert.equal((await go(ticketOf(whole.poster))).status, 403, 'the poster ticket');
  // a section ticket stops when the section leaves their scope
  const t = ticketOf((await w.call(VIC, 'GET', w.base + '/preview', null, { source: 'section:' + A })).body.url);
  assert.equal((await drain(await go(t))).length, 10);
  assert.equal((await w.share(VIC, { scope: { sections: [B], video: 'part' } })).status, 200);
  assert.equal((await go(t)).status, 403);
  // and a whole-video reader keeps a whole ticket
  await w.share(WIL, WHOLE_B);
  const wt = (await w.call(WIL, 'GET', w.base + '/preview')).body;
  assert.equal((await drain(await go(ticketOf(wt.url)))).length, 10);
});
test('when the sections cannot be read, a scoped reader gets 503, never the whole session', async () => {
  const w = await world();
  await w.share(VIC, PART_A);
  w.store.readFails = true;
  const d = await w.call(VIC, 'GET', w.base);
  assert.equal(d.status, 503);
  assert.equal(JSON.stringify(d.body).includes('note in'), false);
  assert.equal((await w.call(VIC, 'GET', w.base + '/sections')).status, 503);
  const own = await w.call(ADA, 'GET', w.base);
  assert.equal(own.status, 200); assert.deepEqual(own.body.sections, [], 'the owner still sees the session, without the lane');
  const l = (await w.call(VIC, 'GET', '/api/library/sessions')).body.sessions[0];
  assert.equal(l.noteCount, undefined, 'a count that cannot be made is left out, not made whole');
});

// ---------------- sharing (SC12 to SC14, SC23)
test('share: scope is for Can view; Can edit people can invite with a scope but not change one; the owner can', async () => {
  const w = await world();
  const r = await w.share(VIC, PART_A);
  assert.deepEqual(r.body, { ok: true, scope: { mode: 'sections', video: 'part', sections: [A] } });
  assert.equal((await w.share(OUT, { role: 'edit', ...PART_A })).body.error, 'Section sharing is for Can view.');
  assert.equal((await w.share(OUT, { scope: { mode: 'sections', sections: [] } })).body.error, 'Pick at least one section.');
  assert.equal((await w.share(OUT, { scope: { sections: ['s0000000c'] } })).body.error, 'That section is not in this session.');
  assert.equal((await w.lib.select('LibAccess', { email: 'out@x.org' })).length, 0, 'nothing was written');
  await w.share(ED, { role: 'edit' });
  const byEd = (who, body) => w.call(ED, 'POST', w.base + '/share', { email: who.email_id, ...body });
  assert.equal((await byEd(WIL, WHOLE_B)).status, 200, 'inviting someone new with a scope');
  assert.equal((await byEd(VIC, { scope: { mode: 'whole' } })).status, 403, 'changing an existing scope');
  assert.equal((await byEd(VIC, {})).status, 200, 'sharing again with no scope changes nothing');
  assert.deepEqual((await w.call(VIC, 'GET', w.base)).body.scope.sections, [A]);
  const people = (await w.call(ADA, 'GET', w.base)).body.people;
  assert.deepEqual(people.find((p) => p.email === 'vic@x.org').scope, { mode: 'sections', video: 'part', sections: [A] });
  assert.deepEqual(people.find((p) => p.email === 'ed@x.org').scope, { mode: 'whole' });
  assert.equal((await w.share(VIC, { scope: { mode: 'whole' } })).status, 200);
  assert.deepEqual((await w.call(VIC, 'GET', w.base)).body.scope, { mode: 'whole' });
});
test('share: moving a scoped viewer to Can edit drops the scope; a Can edit person is never limited', async () => {
  const w = await world();
  await w.share(VIC, PART_A);
  assert.equal((await w.share(VIC, { role: 'edit' })).status, 200);
  const row = (await w.lib.select('LibAccess', { email: 'vic@x.org' }))[0];
  assert.equal(row.role, 'editor'); assert.equal(row.scope, '');
  const d = await w.call(VIC, 'GET', w.base);
  assert.equal(d.body.notes.length, 2); assert.equal(d.body.session.scoped, undefined);
  // a stray scope on an editor's row (hand-edited) is ignored
  await w.lib.update('LibAccess', row.id, { scope: 'sections', section_ids: A });
  assert.equal((await w.call(VIC, 'GET', w.base)).body.notes.length, 2);
});
test('SC23 fail closed: missing scope columns answer 503, write nothing, and never leave a whole share behind', async () => {
  const w = await world();
  const bare = w.backend.insert, bareUp = w.backend.update;
  const refuse = (row) => ['scope', 'section_ids', 'video_mode'].some((c) => c in row);
  w.backend.insert = async (t, row) => { if (t === 'LibAccess' && refuse(row)) throw Object.assign(new Error('no column'), { missingTable: true }); return bare(t, row); };
  w.backend.update = async (t, id, p) => { if (t === 'LibAccess' && refuse(p)) throw Object.assign(new Error('no column'), { missingTable: true }); return bareUp(t, id, p); };
  const before = (await w.lib.select('LibAccess', {})).length;
  const r = await w.share(VIC, PART_A);
  assert.equal(r.status, 503); assert.equal(r.body.code, 'not_ready');
  assert.equal((await w.lib.select('LibAccess', {})).length, before, 'no row, not even in memory');
  assert.equal((await w.call(VIC, 'GET', w.base)).status, 404, 'Vic has no access at all');
  // a whole share still works on such a store
  assert.equal((await w.share(EVA, {})).status, 200);
  // narrowing an existing whole share also fails closed: it stays as it was
  const n = await w.share(EVA, PART_A);
  assert.equal(n.status, 503);
  assert.equal((await w.lib.select('LibAccess', { email: 'eva@x.org' }))[0].scope, undefined);
});
test('SC23 fail closed: a store that does not keep the scope is caught by the read-back, and the write is undone', async () => {
  const w = await world();
  const strip = (row) => { const { scope, section_ids, video_mode, ...rest } = row; return rest; };
  const bare = w.backend.insert, bareUp = w.backend.update;
  w.backend.insert = async (t, row) => bare(t, t === 'LibAccess' ? strip(row) : row);
  w.backend.update = async (t, id, p) => bareUp(t, id, t === 'LibAccess' ? strip(p) : p);
  const r = await w.share(VIC, PART_A);
  assert.equal(r.status, 503); assert.equal(r.body.code, 'not_ready');
  assert.equal((await w.lib.select('LibAccess', { email: 'vic@x.org' })).length, 0, 'the new row was removed');
  assert.equal((await w.call(VIC, 'GET', w.base)).status, 404);
  // an existing person: the role change that went with it is put back
  await w.share(EVA, {});
  const row = (await w.lib.select('LibAccess', { email: 'eva@x.org' }))[0];
  const n = await w.share(EVA, PART_A);
  assert.equal(n.status, 503);
  assert.equal((await w.lib.select('LibAccess', { id: row.id }))[0].role, 'invited');
  assert.equal((await w.call(EVA, 'GET', w.base)).body.session.scoped, undefined, 'still a plain whole share, as the owner left it');
});
test('SC23: a scope with a value we do not know, or no sections left, shows nothing and never the whole session', async () => {
  const w = await world();
  await w.share(EVA, {});
  const row = (await w.lib.select('LibAccess', { email: 'eva@x.org' }))[0];
  await w.lib.update('LibAccess', row.id, { scope: 'future-mode', section_ids: '', video_mode: '' });
  const d = await w.call(EVA, 'GET', w.base);
  assert.equal(d.status, 200); assert.deepEqual(d.body.notes, []); assert.deepEqual(d.body.sections, []); assert.equal(d.body.session.youtubeId, '');
  assert.equal((await w.call(EVA, 'POST', w.base + '/package/access', {})).status, 403);
  assert.equal((await w.call(EVA, 'GET', w.base + '/preview')).status, 403);
  // all of Vic's sections removed: he sees nothing, not everything
  await w.share(VIC, PART_A);
  assert.equal((await w.call(ADA, 'POST', w.base + '/sections', { action: 'remove', id: A, cid: 'rm1' })).status, 200);
  const v = await w.call(VIC, 'GET', w.base);
  assert.deepEqual(v.body.notes, []); assert.deepEqual(v.body.sections, []); assert.deepEqual(v.body.scope.sections, []);
});

// ---------------- editing sections after the session (SC10)
test('POST sections: the owner and Can edit add, rename, move, assign and remove; viewers cannot; a retry is the same change', async () => {
  const w = await world();
  await w.share(ED, { role: 'edit' }); await w.share(EVA, {}); await w.share(VIC, PART_A);
  const post = (who, body) => w.call(who, 'POST', w.base + '/sections', body);
  for (const who of [EVA, VIC, OUT]) assert.ok([403, 404].includes((await post(who, { action: 'rename', id: A, name: 'x', cid: 'z' })).status));
  const add = await post(ED, { action: 'add', takeNo: 1, startMs: 60000, cid: 'a1' });
  assert.equal(add.status, 201);
  assert.equal(add.body.section.name, 'Section 3'); assert.equal(add.body.section.source, 'manual');
  assert.deepEqual(add.body.sections.map((s) => s.name), ['Asha', 'Ben', 'Section 3']);
  assert.equal((await post(ED, { action: 'add', takeNo: 1, startMs: 60000, cid: 'a1' })).body.duplicate, true);
  assert.equal((await w.call(ADA, 'GET', w.base + '/sections')).body.sections.length, 3, 'the retry added nothing');
  const id = add.body.section.id;
  const ren = await post(ADA, { action: 'rename', id, name: 'Closing', cid: 'a2' });
  assert.equal(ren.body.section.name, 'Closing');
  const mv = await post(ADA, { action: 'move', id: B, endMs: 55000, cid: 'a3' });
  assert.equal(mv.body.sections.find((s) => s.id === B).endMs, 55000);
  assert.equal((await post(ADA, { action: 'move', id: B, endMs: null, cid: 'a4' })).body.sections.find((s) => s.id === B).endMs, 60000, 'cleared: it ends where the next starts');
  const as = await post(ADA, { action: 'assign', id: A, email: 'Asha@x.org', cid: 'a5' });
  assert.equal(as.body.section.assignee.email, 'asha@x.org');
  assert.equal((await post(ADA, { action: 'assign', id: A, email: '', cid: 'a6' })).body.section.assignee, undefined);
  assert.equal((await post(ADA, { action: 'move', id, startMs: 999999999, cid: 'a7' })).status, 400);
  assert.equal((await post(ADA, { action: 'rename', id: 's0000000f', name: 'x', cid: 'a8' })).status, 404);
  assert.equal((await post(ADA, { action: 'nope', cid: 'a9' })).status, 400);
  const rm = await post(ADA, { action: 'remove', id, cid: 'a10' });
  assert.deepEqual(rm.body.section, { id, removed: true });
  assert.equal((await post(ADA, { action: 'remove', id, cid: 'a11' })).status, 404, 'removed once');
  // Vic's own section is renamed under him: his view follows the id
  await post(ADA, { action: 'rename', id: A, name: 'Asha, main talk', cid: 'a12' });
  assert.equal((await w.call(VIC, 'GET', w.base + '/sections')).body.sections[0].name, 'Asha, main talk');
  // the change is a ledger version, so crew pages see it live
  assert.ok(w.store.events.some((e) => e.eid === A && e.ver >= 2 && e.by.id === '1'));
});
test('POST sections: when the ledger cannot keep the event it says not_ready and the section is not there', async () => {
  const w = await world();
  const r = await w.library.handle({ method: 'POST', path: w.base + '/sections', req: { user: ADA, headers: PAGE }, headers: PAGE, body: { action: 'rename', id: A, name: 'x', cid: 'm1' }, store: w.store, now: w.now.v });
  assert.equal(r.status, 200);
  const none = makeLibrary({ auth: makeAuth({ lookup: async (req) => req.user || null, libFor: () => w.lib }), libFor: () => w.lib, crewFor: () => [] });
  const r2 = await none.handle({ method: 'POST', path: w.base + '/sections', req: { user: ADA, headers: PAGE }, headers: PAGE, body: { action: 'rename', id: A, name: 'y', cid: 'm2' }, store: w.store, now: w.now.v });
  assert.equal(r2.status, 503); assert.equal(r2.body.code, 'not_ready');
  assert.equal((await w.call(ADA, 'GET', w.base + '/sections')).body.sections[0].name, 'x');
});
test('SC22: a session with no ledger key reads its sections from x + its id in base 36', async () => {
  const w = await world();
  const { ledgerKeyOf } = require('../appsail/library-sections');
  assert.equal(await ledgerKeyOf({ store: {}, row: { id: '35', session_key: 'l:abc' } }), 'xz');
  assert.equal(await ledgerKeyOf({ store: {}, row: { id: '35', session_key: 'k1abc' } }), 'k1abc');
  assert.equal(await ledgerKeyOf({ store: { getSession: async () => ({ id: '36', code: '1' }) }, row: { id: '35', code: '123456' } }), '10');
  const detail = await w.call(ADA, 'GET', w.base);
  assert.equal(detail.body.sections.length, 2);
});
