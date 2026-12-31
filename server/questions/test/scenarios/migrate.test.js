'use strict';
// one-session.md S32 (plan 5.1 S10): the real app, the route and the fake Data Store. Old CrewPlan rows of every class, dry run, apply, apply again.
const test = require('node:test');
const assert = require('node:assert/strict');
const { start } = require('./harness');

const ADA = 'ada@x.org', BOB = 'bob@x.org', CY = 'cy@x.org', DEE = 'dee@x.org';
const MIN = 60000, DAY = 24 * 3600000;
const URL_ = '/api/internal/migrate-sessions';
const OPS = { authorization: 'Bearer secret-ops' };
const withH = async (fn, env = { OPS_TOKEN: 'secret-ops' }) => { const h = await start({ env }); try { await fn(h); } finally { await h.stop(); } };
const writes = (h) => h.fake.ops.length;
const rows = (h) => h.store.lib.select('LibSession', {});
const run = async (h, q = '') => { const r = await h.anon.post(URL_ + q, {}, OPS); assert.equal(r.status, 200, r.text); return r; };

async function seed(h) {
  const T = h.now(), owner = { owner_id: h.userId(ADA), owner_email: ADA, owner_name: 'Ada' };
  const plan = async (o) => ({ id: String(await h.store.lib.insert('CrewPlan', { ...owner, title: 'Plan', planned_at: T, created: T - DAY, updated: T - MIN, started: 0, ended: 0, state: 'planned', session_key: '', session_code: '', host_email: '', host_name: '', ...o })) });
  const invite = (p, email, role, state = 'pending') => h.store.lib.insert('CrewInvite', { plan: p.id, email, role, state, token_hash: 'ab'.repeat(32), invited_by: h.userId(ADA), mail_state: 'sent', sent_at: T, joined_at: 0, created: T });
  // The visit the "Stage" bug sat beside, and the visit a scheduled plan ran.
  const stageRun = await h.macStart(ADA, { title: 'Stage' });
  const stageRow = (await rows(h)).find((r) => r.id === stageRun.id);
  await h.macEnd(ADA, stageRun);
  h.advance(2 * 3600000);
  const talkRun = await h.macStart(ADA, { title: 'Talk' });
  const talkRow = (await rows(h)).find((r) => r.id === talkRun.id);
  await h.macEnd(ADA, talkRun);
  const a = await plan({ title: 'Next week with ' + BOB, planned_at: T + 7 * DAY, host_email: CY });
  await invite(a, BOB, 'operator');
  const b = await plan({ title: 'Talk', state: 'ended', session_key: talkRow.session_key, session_code: talkRun.code, started: talkRun.started, planned_at: talkRun.started - 30 * MIN });
  await invite(b, BOB, 'operator', 'joined'); await invite(b, CY, 'moderator', 'joined'); await invite(b, DEE, 'presenter', 'joined');
  const c = await plan({ title: 'Stage', state: 'ended', session_key: stageRow.session_key, session_code: stageRun.code, started: stageRun.started, planned_at: stageRun.started, created: stageRun.started });
  await invite(c, CY, 'moderator');
  const d = await plan({ title: 'Signed out', state: 'live', session_key: 'zz9', session_code: '999999', started: T - DAY, planned_at: T - 2 * DAY });
  await invite(d, BOB, 'moderator', 'joined');
  const e = await plan({ title: 'Lost', state: 'live' });
  await invite(e, BOB, 'moderator');
  return { a, b, c, d, e, stageRow, talkRow };
}

test('the route: 404 with no OPS_TOKEN, 403 for a wrong one, no Mac version wanted', async () => {
  await withH(async (h) => { assert.equal((await h.anon.post(URL_, {}, OPS)).status, 404); }, {});
  await withH(async (h) => {
    assert.equal((await h.anon.post(URL_, {}, { authorization: 'Bearer nope' })).status, 403);
    assert.equal((await h.anon.post(URL_, {})).status, 403);
    assert.equal((await h.anon.get(URL_, OPS)).status, 405);
    assert.equal((await run(h)).body.dry, true);
  });
});

test('S10 dry run writes nothing; apply moves every class; a second apply writes nothing', () => withH(async (h) => {
  const s = await seed(h);
  const before = writes(h), rowsBefore = await rows(h);
  const dry = await run(h);
  assert.equal(writes(h), before, 'a dry run writes nothing');
  assert.deepEqual(await rows(h), rowsBefore);
  assert.deepEqual(dry.body.counts, { A: 1, B: 1, C: 1, D: 1, E: 1, done: 0 });
  assert.deepEqual(dry.body.cannotPlace.map((x) => x.plan), [s.e.id]);
  assert.ok(!/ada@x|bob@x|cy@x|dee@x/.test(dry.text), 'addresses are masked');
  assert.ok(!dry.text.includes('abababab'), 'no token');
  assert.equal(dry.body.plans.find((p) => p.plan === s.b.id).accessAdded, 2, 'operator and moderator, not the presenter');
  assert.equal(h.fake.ops.filter((o) => o[0] === 'delete').length, 0);

  const feed = await h.feed(BOB);
  const applied = await run(h, '?apply=1');
  assert.deepEqual(applied.body.counts, dry.body.counts);
  assert.equal(h.fake.ops.slice(before).filter((o) => o[0] === 'delete' || o[1] === 'CrewPlan').length, 0);
  assert.notEqual((await h.feed(BOB)).topics.plans, feed.topics.plans, 'the feed moved');
  const after = await rows(h);
  assert.equal(after.length, rowsBefore.length + 2, 'A and D each add one row');
  const of = (p) => after.find((r) => r.legacy_plan === p.id);
  const a = of(s.a), b = of(s.b), c = of(s.c), d = of(s.d);
  assert.deepEqual([a.started, a.planner_email, a.host_email], [0, ADA, CY]);
  assert.deepEqual([b.id, b.planned_at > 0, b.planner_email], [s.talkRow.id, true, ADA]);
  assert.deepEqual([c.id, Number(c.planned_at) || 0], [s.stageRow.id, 0]);
  assert.deepEqual([d.ended > d.started - 1, d.ended_by], [true, 'lost']);
  const access = async (id) => Object.fromEntries((await h.store.lib.select('LibAccess', { session: id })).filter((x) => x.role !== 'owner').map((x) => [x.email, x.role]));
  assert.deepEqual(await access(b.id), { [BOB]: 'editor', [CY]: 'crew' });
  assert.deepEqual(await access(d.id), { [BOB]: 'crew' });
  assert.equal((await h.web(DEE).get('/api/library/sessions/' + b.id)).status, 404, 'S25: no recording for a presenter');
  // The "Stage" plan is no card on Upcoming, and its invite shows on its row.
  const up = (await h.web(ADA).get('/api/schedule/upcoming')).body.items;
  assert.deepEqual(up.map((i) => i.id), [a.id]);
  const inv = (await h.web(ADA).get('/api/library/sessions/' + c.id + '/invites')).body.invites;
  assert.deepEqual(inv.map((i) => [i.email, i.state]), [[CY, 'missed']]);

  const rowsAfter = await rows(h), done = writes(h);
  const again = await run(h, '?apply=1');
  assert.equal(writes(h), done, 'a second apply writes nothing');
  assert.deepEqual(await rows(h), rowsAfter);
  assert.deepEqual(again.body.counts, { A: 0, B: 0, C: 0, D: 0, E: 1, done: 4 });
}));

test('a run cut off after the row was written is finished by the next one', () => withH(async (h) => {
  const s = await seed(h);
  await run(h, '?apply=1');
  const inv = (await h.store.lib.select('CrewInvite', { plan: s.a.id }))[0];
  const rowId = inv.session;
  await h.store.lib.update('CrewInvite', inv.id, { session: '' });
  const n = (await rows(h)).length;
  await run(h, '?apply=1');
  assert.equal((await rows(h)).length, n);
  assert.equal((await h.store.lib.select('CrewInvite', { plan: s.a.id }))[0].session, rowId);
}));
