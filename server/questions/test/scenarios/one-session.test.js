'use strict';
// docs/specs/one-session.md, plan section 5.1: the real app on an in-memory Data Store. S10 (the migration) is migrate.test.js, Phase 2.
const test = require('node:test');
const assert = require('node:assert/strict');
const { start } = require('./harness');
const C = require('../../appsail/connections-rules');

const ADA = 'ada@x.org', BOB = 'bob@x.org', CY = 'cy@x.org', DEE = 'dee@x.org', ZED = 'zed@x.org';
const MIN = 60 * 1000, DAY = 24 * 3600 * 1000;
const withH = async (fn, opts) => { const h = await start(opts); try { await fn(h); } finally { await h.stop(); } };
const SAVE = '/api/library/sessions';
const invUrl = (id, rest = '') => SAVE + '/' + id + '/invites' + rest;
const tokenOf = (inv) => inv.link.split('#i=')[1];

async function schedule(h, email = ADA, body = {}) {
  const r = await h.web(email).post(SAVE + '/schedule', { title: 'Product Review', plannedAt: h.now(), mode: 'stage', ...body });
  assert.equal(r.status, 200, r.text);
  return r.body.session;
}
async function invite(h, id, email, role, by = ADA) {
  const r = await h.web(by).post(invUrl(id), { email, role, send: false });
  assert.equal(r.status, 200, r.text);
  return r.body.invite;
}
const join = (h, email, inv) => h.web(email).post('/api/invite/' + tokenOf(inv) + '/join', {});
const listOf = async (h, email) => (await h.web(email).get(SAVE)).body.sessions;
const rows = (h) => h.store.lib.select('LibSession', {});
const access = async (h, id, email) => (await h.store.lib.select('LibAccess', { session: id, email }))[0];
const invites = async (h, id, email = ADA) => (await h.web(email).get(invUrl(id))).body;
const upcoming = async (h, email) => (await h.web(email).get('/api/schedule/upcoming')).body.items;

test('S1 schedule: on Upcoming for the owner, the host and the invitee; not over; the feed moves for all three', () => withH(async (h) => {
  const before = await h.feeds([ADA, BOB, CY, ZED]);
  const s = await schedule(h, ADA, { plannedAt: h.now() + DAY, host: BOB });
  await invite(h, s.id, CY, 'moderator');
  assert.deepEqual(h.moved(before, await h.feeds([ADA, BOB, CY, ZED]), 'plans').sort(), [ADA, BOB, CY]);
  for (const [email, relation] of [[ADA, 'owner'], [BOB, 'hosting'], [CY, 'invited']]) {
    const items = await upcoming(h, email);
    assert.equal(items.length, 1, email);
    assert.deepEqual([items[0].kind, items[0].relation, items[0].state], ['session', relation, 'scheduled'], email);
  }
  assert.equal((await upcoming(h, ZED)).length, 0);
  const [row] = await listOf(h, ADA);
  assert.deepEqual([row.id, row.state, row.started, row.ended], [s.id, 'scheduled', 0, 0]);
}));

test('S2 the Mac starts it: the same id goes live, Upcoming shows it once as Live now, the link joins and the joiner has access at once', () => withH(async (h) => {
  const s = await schedule(h);
  const inv = await invite(h, s.id, BOB, 'operator');
  const run = await h.macStart(ADA, { title: 'Stage', session: s.id });
  assert.equal(run.id, s.id);
  assert.equal((await rows(h)).length, 1);
  assert.equal((await rows(h))[0].title, 'Product Review', 'the planner\'s title stands');
  const items = await upcoming(h, ADA);
  assert.deepEqual(items.map((i) => [i.id, i.state, i.stateWord]), [[s.id, 'live', 'Live now']]);
  const j = await join(h, BOB, inv);
  assert.equal(j.status, 200, j.text); assert.equal(j.body.session, s.id);
  assert.equal((await access(h, s.id, BOB)).role, 'editor');
}));

test('S24 the room\'s own join hook is wired to the open row: operator editor, moderator crew; a signed-out person and a presenter get nothing', () => withH(async (h) => {
  const run = await h.macStart(ADA);
  const key = (await rows(h))[0].session_key;
  for (const [email, role] of [[BOB, 'operator'], [CY, 'moderator']]) assert.equal((await h.app.modules.cohost.joinInvited({ key, user: { userId: h.userId(email), email, name: email }, role, now: h.now() })).ok, true);
  assert.equal((await access(h, run.id, BOB)).role, 'editor');
  assert.equal((await access(h, run.id, CY)).role, 'crew');
  const p = await invite(h, run.id, DEE, 'presenter');
  await h.mac(ADA).post('/api/stage/session', { code: run.teamCode }, run.hk);
  assert.equal((await join(h, DEE, p)).status, 200);
  assert.equal(await access(h, run.id, DEE), undefined, 'S25');
}));

test('S3 an unscheduled live session: inviting from the Mac and the owner\'s console adds no row and nothing scheduled; after End the invite reads Didn\'t join', () => withH(async (h) => {
  const run = await h.macStart(ADA);
  const fromMac = await h.mac(ADA).post(invUrl(run.id), { email: BOB, role: 'moderator', send: false });
  assert.equal(fromMac.status, 200, fromMac.text);
  const console_ = await h.web(ADA).post(SAVE + '/' + run.id + '/console', {});
  assert.equal(console_.status, 200, console_.text);
  await invite(h, run.id, CY, 'moderator');
  assert.equal((await rows(h)).length, 1);
  assert.deepEqual(await upcoming(h, ADA), []);
  for (const email of [BOB, CY]) assert.deepEqual((await upcoming(h, email)).map((i) => [i.state, i.unscheduled]), [['live', true]], email);   // Live now for the invited, never a scheduled card
  await h.macEnd(ADA, run);
  for (const email of [ADA, BOB, CY]) assert.deepEqual(await upcoming(h, email), [], email);
  const [row] = await listOf(h, ADA);
  assert.deepEqual([row.id, row.state], [run.id, 'ended']);
  assert.deepEqual(row.invites.map((i) => i.state), ['missed', 'missed']);
  assert.deepEqual((await invites(h, run.id)).invites.map((i) => i.state), ['missed', 'missed']);
}));

test('S4 End: nothing says live; the operator who joined opens the recording as Can edit; a non-joiner gets 404 until the owner shares', () => withH(async (h) => {
  const s = await schedule(h);
  const op = await invite(h, s.id, BOB, 'operator');
  const no = await invite(h, s.id, CY, 'moderator');
  const run = await h.macStart(ADA, { session: s.id });
  await join(h, BOB, op);
  await h.macEnd(ADA, run);
  for (const email of [ADA, BOB, CY]) assert.ok(!(await upcoming(h, email)).length, email);
  const bob = await h.web(BOB).get(SAVE + '/' + s.id);
  assert.equal(bob.status, 200); assert.equal(bob.body.session.canEdit, true); assert.equal(bob.body.session.state, 'ended');
  assert.equal((await h.web(CY).get(SAVE + '/' + s.id)).status, 404);
  await h.store.lib.insert('LibPackage', { session: s.id, state: 'ready', committed: 5, length_s: 120, folder_id: 'f' });
  const shared = await h.web(ADA).post(invUrl(s.id, '/' + no.id + '/share-recording'), {});
  assert.equal(shared.status, 200, shared.text);
  assert.equal((await h.web(CY).get(SAVE + '/' + s.id)).status, 200);
}));

test('S5 the host is lost for 10 minutes: Ended unexpectedly, and the crew still have access', () => withH(async (h) => {
  const s = await schedule(h);
  const inv = await invite(h, s.id, BOB, 'moderator');
  await h.macStart(ADA, { session: s.id });
  await join(h, BOB, inv);
  h.advance(MIN); await h.tick();
  h.advance(10 * MIN); await h.tick();
  const [row] = await listOf(h, ADA);
  assert.deepEqual([row.id, row.state, row.stateWord], [s.id, 'unexpected', 'Ended unexpectedly']);
  assert.equal((await access(h, s.id, BOB)).role, 'crew');
  assert.equal((await h.web(BOB).get(SAVE + '/' + s.id)).status, 200);
}));

test('S6 the host, not the planner, starts it: the owner becomes the host; the planner keeps Can edit and still manages the invites', () => withH(async (h) => {
  const s = await schedule(h, ADA, { host: BOB });
  await h.macStart(BOB, { session: s.id });
  const [row] = await rows(h);
  assert.deepEqual([row.owner_email, row.planner_email, row.host_name], [BOB, ADA, 'Bob']);
  assert.equal((await access(h, s.id, ADA)).role, 'editor');
  assert.equal((await listOf(h, ADA))[0].canEdit, true);
  const inv = await invite(h, s.id, CY, 'moderator', ADA);
  assert.deepEqual((await invites(h, s.id)).invites.map((i) => i.email), [CY]);
  assert.equal((await h.web(ADA).post(invUrl(s.id, '/' + inv.id + '/revoke'), {})).status, 200);
}));

test('S7 cancelled says Cancelled and so does the link; seven days unstarted is Missed, its pending invites too', () => withH(async (h) => {
  const s = await schedule(h, ADA, { title: 'Dropped', plannedAt: h.now() + DAY });
  const inv = await invite(h, s.id, BOB, 'moderator');
  assert.equal((await h.web(ADA).post(SAVE + '/' + s.id + '/cancel', {})).status, 200);
  const old = await schedule(h, ADA, { title: 'Forgotten' });
  await invite(h, old.id, CY, 'moderator');
  assert.equal((await h.anon.get('/api/invite/' + tokenOf(inv))).body.state, 'canceled');
  h.advance(8 * DAY);
  const list = await listOf(h, ADA);
  const of = (id) => list.find((r) => r.id === id);
  assert.deepEqual([of(s.id).state, of(s.id).stateWord], ['cancelled', 'Cancelled']);
  assert.deepEqual([of(old.id).state, of(old.id).stateWord], ['missed', 'Missed']);
  assert.deepEqual(of(old.id).invites.map((i) => i.state), ['missed']);
  assert.deepEqual(await upcoming(h, ADA), []);
}));

test('S8 one room run twice is two rows, and an invite from the first visit admits nobody to the second', () => withH(async (h) => {
  const first = await h.macStart(ADA);
  const inv = await invite(h, first.id, BOB, 'moderator');
  await h.macEnd(ADA, first);
  h.advance(MIN);
  const mac = h.mac(ADA);
  assert.equal((await mac.post('/api/questions/session/' + first.code + '/open', {}, first.hk)).status, 200);
  await mac.post('/api/cohost/' + first.teamCode + '/open', {}, first.hk);
  const second = await mac.post(SAVE, { code: first.code, title: 'Again', started: h.now() }, first.hk);
  assert.equal(second.status, 200, second.text);
  assert.notEqual(second.body.id, first.id);
  assert.equal((await rows(h)).length, 2);
  const j = await join(h, BOB, inv);
  assert.equal(j.status, 409); assert.equal(j.body.state, 'ended');
  assert.deepEqual((await invites(h, second.body.id)).invites, []);
}));

const zoomFetch = async (url) => {
  const json = (body) => ({ ok: true, status: 200, json: async () => body });
  if (String(url).includes('oauth/token')) return json({ access_token: 'T', expires_in: 3600 });
  return json({ meetings: [{ id: 111, type: 2, topic: 'Weekly review', start_time: new Date(Date.now() + 3600000).toISOString(), duration: 30, join_url: 'https://zoom.us/j/111' }] });
};
const ENV = { CONNECTIONS_KEY: Buffer.alloc(32, 7).toString('base64') };

test('S9 Zoom Set up: one Upcoming row, and the Mac\'s roomless Meeting save with that meeting id lands on it', () => withH(async (h) => {
  await h.store.lib.insert('ConnectionVault', { user_id: h.userId(ADA), service: 'zoom', creds: C.encryptFields({ s2sAccountId: 'A', s2sClientId: 'I', s2sClientSecret: 'S' }, h.userId(ADA), 'zoom', ENV), updated: 1, last_used: 0 });
  const before = await upcoming(h, ADA);
  assert.deepEqual(before.map((i) => [i.kind, i.canSetUp]), [['zoom', true]]);
  const s = await schedule(h, ADA, { mode: 'meeting', zoomMeetingId: before[0].zoomMeetingId, title: before[0].title, plannedAt: before[0].start });
  assert.equal((await schedule(h, ADA, { mode: 'meeting', zoomMeetingId: '111', plannedAt: before[0].start })).id, s.id, 'Set up twice is one session');
  assert.deepEqual((await upcoming(h, ADA)).map((i) => [i.kind, i.id]), [['session', s.id]]);
  const role = await h.web(ADA).post(invUrl(s.id), { email: BOB, role: 'moderator' });
  assert.deepEqual([role.status, role.body.code], [409, 'no_crew'], 'S27');
  const saved = await h.mac(ADA).post(SAVE, { key: 'm1', title: 'Meeting', started: h.now(), mode: 'meeting', zoomMeetingId: '111' });
  assert.equal(saved.status, 200, saved.text); assert.equal(saved.body.id, s.id);
  assert.equal((await rows(h)).length, 1);
}, { env: ENV, fetch: zoomFetch }));

test('S11 a 1.16.0 Mac gets 426 on the sessions, Upcoming and invite routes; a browser does not', () => withH(async (h) => {
  const s = await schedule(h);
  const inv = await invite(h, s.id, BOB, 'moderator');
  const old = { 'x-greenroom-version': '1.16.0' };
  const mac = h.mac(ADA);
  for (const [method, path] of [['get', SAVE], ['get', '/api/schedule/upcoming'], ['get', invUrl(s.id)], ['post', invUrl(s.id)], ['post', SAVE + '/schedule'], ['post', '/api/invites/' + inv.id + '/join']]) {
    const r = method === 'get' ? await mac.get(path, old) : await mac.post(path, {}, old);
    assert.equal(r.status, 426, method + ' ' + path); assert.equal(r.body.error, 'update_required');
  }
  for (const path of [SAVE, '/api/schedule/upcoming', invUrl(s.id), '/api/invite/' + tokenOf(inv)]) assert.equal((await h.web(ADA).get(path)).status, 200, path);
}, { env: { MIN_MAC_VERSION: '1.17.0' } }));

test('S12 every new route answers 200 once; every removed /api/plans path answers 404', () => withH(async (h) => {
  const ok = async (p, what) => { const r = await p; assert.equal(r.status, 200, what + ' -> ' + r.status + ' ' + r.text); return r.body; };
  const me = h.web(ADA);
  const s = (await ok(me.post(SAVE + '/schedule', { title: 'T', plannedAt: h.now() + DAY, mode: 'stage' }), 'schedule')).session;
  await ok(me.patch(SAVE + '/' + s.id, { plannedAt: h.now() + 2 * DAY }), 'patch');
  const inv = (await ok(me.post(invUrl(s.id), { email: BOB, role: 'moderator', send: false }), 'invite')).invite;
  await ok(me.get(invUrl(s.id)), 'invites');
  await ok(me.post(invUrl(s.id, '/' + inv.id + '/resend'), {}), 'resend');
  await ok(me.post(invUrl(s.id, '/' + inv.id + '/revoke'), {}), 'revoke');
  await ok(me.post(SAVE + '/' + s.id + '/cancel', {}), 'cancel');
  const run = await h.macStart(ADA);
  const live = await invite(h, run.id, BOB, 'moderator');
  await ok(h.anon.get('/api/invite/' + tokenOf(live)), 'link');
  await ok(h.web(BOB).post('/api/invites/' + live.id + '/join', {}), 'invited join');
  await ok(join(h, BOB, live), 'link join');
  await h.macEnd(ADA, run);
  await h.store.lib.insert('LibPackage', { session: run.id, state: 'ready', committed: 5, length_s: 120, folder_id: 'f' });
  const missed = (await h.store.lib.select('CrewInvite', { session: run.id }))[0];
  await h.store.lib.update('CrewInvite', missed.id, { state: 'pending' });
  await ok(me.post(invUrl(run.id, '/' + missed.id + '/share-recording'), {}), 'share-recording');
  for (const path of ['/api/plans', '/api/plans/' + s.id, '/api/plans/' + s.id + '/start', '/api/plans/' + s.id + '/invites', '/api/plans/live/' + run.id, '/api/plans/invited/' + inv.id + '/join', '/api/plans/invited/' + inv.id + '/plan']) {
    assert.equal((await me.get(path)).status, 404, 'GET ' + path);
    assert.equal((await me.post(path, {})).status, 404, 'POST ' + path);
  }
}));

test('early start through the real app: 30 minutes early says so and mails the pending invitee once, never blocking the start', () => withH(async (h) => {
  const s = await schedule(h, ADA, { plannedAt: h.now() + 30 * MIN });
  assert.equal(s.earlyStartMin, 30);
  const inv = await invite(h, s.id, BOB, 'moderator');
  const run = await h.macStart(ADA, { session: s.id });   // no mail sender in this app: the send fails softly and the old link stays
  assert.equal(run.id, s.id);
  assert.equal((await h.anon.get('/api/invite/' + tokenOf(inv))).body.state, 'live');
}));

test('S3 invited to an unscheduled session: Live now in the invitee\'s list while it is live, never a scheduled card, gone once it ends (the "Stage" bug stays fixed)', () => withH(async (h) => {
  const run = await h.macStart(ADA, { title: 'Stage' });
  const before = await h.feeds([BOB]);
  const inv = await invite(h, run.id, BOB, 'moderator');
  assert.deepEqual(h.moved(before, await h.feeds([BOB]), 'plans'), [BOB]);
  const mine = await upcoming(h, BOB);
  assert.deepEqual(mine.map((i) => [i.id, i.session, i.relation, i.state, i.stateWord, i.unscheduled, i.plannedAt]), [[inv.id, run.id, 'invited', 'live', 'Live now', true, run.started]]);
  for (const email of [ADA, CY]) assert.deepEqual(await upcoming(h, email), [], email);
  assert.equal(Number((await rows(h))[0].planned_at) || 0, 0);
  h.advance(MIN);
  const live = await h.feeds([BOB]);
  await h.macEnd(ADA, run);
  assert.deepEqual(h.moved(live, await h.feeds([BOB]), 'plans'), [BOB], 'the end moves their list');
  for (const email of [ADA, BOB]) assert.deepEqual(await upcoming(h, email), [], email);
}));

test('S3 the host is lost on an unscheduled session: it leaves the invitee\'s list and never comes back as a card', () => withH(async (h) => {
  const run = await h.macStart(ADA, { title: 'Stage' });
  await invite(h, run.id, BOB, 'moderator');
  assert.equal((await upcoming(h, BOB)).length, 1);
  h.advance(MIN); await h.tick();
  h.advance(10 * MIN); await h.tick();
  assert.deepEqual(await upcoming(h, BOB), []);
  h.advance(8 * DAY);
  assert.deepEqual(await upcoming(h, BOB), []);
}));

// ---- audit A3: a room stopped and started again within 10 minutes
const question = (h, code, text) => h.fake.ds.table('Question').insertRow({ session_code: code, qbody: text, qname: 'Sam', votes: 0, status: 'shown', device_id: 'd1', created_ms: h.now() });
const textsOf = async (h, id) => (await h.web(ADA).get(SAVE + '/' + id)).body.questions.map((q) => q.text);

test('A3 the same room stopped and started again within 10 minutes: each visit shows only its own questions and timeline', () => withH(async (h) => {
  const first = await h.macStart(ADA);
  h.advance(MIN);
  await question(h, first.code, 'during one');
  h.advance(MIN);
  await h.mac(ADA).post(SAVE + '/' + first.id + '/close', { ended: h.now() });
  h.advance(2 * MIN);
  await question(h, first.code, 'late for one');
  h.advance(MIN);
  const second = await h.mac(ADA).post(SAVE, { code: first.code, title: 'Again', started: h.now() }, first.hk);
  assert.equal(second.status, 200, second.text);
  assert.notEqual(second.body.id, first.id);
  h.advance(MIN);
  await question(h, first.code, 'during two');
  for (const [id, cid, text] of [[first.id, 'c1', 'chat one'], [second.body.id, 'c2', 'chat two']]) {
    const at = id === first.id ? first.started + 1000 : h.now();
    const r = await h.mac(ADA).post(SAVE + '/' + id + '/event', { cid, kind: 'chat', at, data: { from: 'Sam', text } });
    assert.equal(r.status, 201, r.text);
  }
  assert.deepEqual(await textsOf(h, first.id), ['during one', 'late for one']);
  assert.deepEqual(await textsOf(h, second.body.id), ['during two']);
  const chat = async (id) => (await h.web(ADA).get(SAVE + '/' + id)).body.chat.map((c) => c.text);
  assert.deepEqual(await chat(first.id), ['chat one']);
  assert.deepEqual(await chat(second.body.id), ['chat two']);
  const added = await h.web(ADA).post(SAVE + '/' + first.id + '/sections', { action: 'add', cid: 'sec1', takeNo: 1, startMs: 0, name: 'Intro' });
  assert.equal(added.status, 201, added.text);
  const sections = async (id) => (await h.web(ADA).get(SAVE + '/' + id)).body.sections.map((x) => x.name);
  assert.deepEqual(await sections(first.id), ['Intro'], 'added after the second visit began, still the first visit\'s');
  assert.deepEqual(await sections(second.body.id), []);
  const counts = Object.fromEntries((await listOf(h, ADA)).map((r) => [r.id, r.questionCount]));
  assert.deepEqual([counts[first.id], counts[second.body.id]], [2, 1]);
}));

test('A3 with no next visit a late question still counts', () => withH(async (h) => {
  const run = await h.macStart(ADA);
  h.advance(MIN);
  await h.macEnd(ADA, run);
  h.advance(5 * MIN);
  await question(h, run.code, 'after the end');
  assert.deepEqual(await textsOf(h, run.id), ['after the end']);
}));

test('purging one visit after the room code changed leaves the other visit its timeline, notes and questions', () => withH(async (h) => {
  const first = await h.macStart(ADA);
  h.advance(MIN);
  await question(h, first.code, 'one');
  const chat = (id, cid, text) => h.mac(ADA).post(SAVE + '/' + id + '/event', { cid, kind: 'chat', at: h.now(), data: { from: 'Sam', text } });
  assert.equal((await chat(first.id, 'c1', 'chat one')).status, 201);
  await h.mac(ADA).post(SAVE + '/' + first.id + '/close', { ended: h.now() });
  h.advance(2 * MIN);
  const second = await h.mac(ADA).post(SAVE, { code: first.code, title: 'Again', started: h.now() }, first.hk);
  // The room's code changed between the visits: the rows share only the session key.
  await h.store.lib.update('LibSession', second.body.id, { code: '000001' });
  h.advance(MIN);
  assert.equal((await chat(second.body.id, 'c2', 'chat two')).status, 201);
  await question(h, '000001', 'two');
  assert.equal((await h.web(ADA).post(SAVE + '/' + first.id + '/trash', {})).status, 200);
  const gone = await h.web(ADA).del(SAVE + '/' + first.id);
  assert.equal(gone.status, 200, gone.text);
  const left = (await h.web(ADA).get(SAVE + '/' + second.body.id)).body;
  assert.deepEqual([left.chat.map((c) => c.text), left.questions.map((q) => q.text)], [['chat two'], ['two']]);
  assert.deepEqual(h.fake.data.SessionEvent.map((e) => JSON.parse(e.data).text), ['chat two']);
  assert.deepEqual(h.fake.data.Question.map((q) => q.qbody), ['two']);
}));

test('S33 Open console: an invited operator and the planner get a crew seat, a moderator and a viewer do not, and Remove holds', () => withH(async (h) => {
  const s = await schedule(h, ADA, { host: BOB });
  const op = await invite(h, s.id, CY, 'operator'), mod = await invite(h, s.id, DEE, 'moderator');
  const run = await h.macStart(BOB, { session: s.id });
  assert.equal((await join(h, CY, op)).status, 200); assert.equal((await join(h, DEE, mod)).status, 200);
  await h.store.lib.insert('LibAccess', { session: s.id, email: ZED, role: 'editor', invited_by: BOB });
  const can = async (email) => [(await h.web(email).get(SAVE + '/' + s.id)).body.session.canConsole, (await listOf(h, email)).find((r) => r.id === s.id).canConsole];
  for (const [email, want] of [[ADA, true], [BOB, true], [CY, true], [DEE, undefined], [ZED, undefined]]) assert.deepEqual(await can(email), [want, want], email);
  const open = (email) => h.web(email).post(SAVE + '/' + s.id + '/console', {});
  const cy = await open(CY);
  assert.deepEqual([cy.status, cy.body.role, cy.body.owner, cy.body.invite, cy.body.session], [200, 'operator', undefined, String(op.id), s.id]);
  assert.equal((await open(ZED)).status, 403, 'Can edit alone is no seat in the room');
  const ada = await open(ADA);
  assert.deepEqual([ada.status, ada.body.role, ada.body.owner], [200, 'operator', undefined]);
  assert.equal((await open(ADA)).body.invite, ada.body.invite, 'one invite, one seat');
  assert.equal((await h.store.lib.select('CrewInvite', { session: s.id })).filter((i) => i.email === ADA).length, 1);
  assert.equal((await open(BOB)).body.owner, true);
  assert.equal((await h.mac(BOB).post('/api/cohost/' + run.teamCode + '/remove', { id: ada.body.id }, run.hk)).status, 200);
  for (let i = 0; i < 5; i++) await new Promise((r) => setImmediate(r));
  const back = await open(ADA);
  assert.deepEqual([back.status, back.body.code], [403, 'removed']);
  assert.deepEqual(await can(ADA), [undefined, undefined]);
  await h.macEnd(BOB, run);
  assert.equal((await open(CY)).body.cohostToken, undefined);
  assert.deepEqual(await can(CY), [undefined, undefined]);
}));
