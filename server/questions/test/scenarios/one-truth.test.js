'use strict';
// Cross-surface scenarios (one-truth plan B3): the real app on an in-memory Data Store, asked the way each surface asks.
// After every step the owner, the host, the invitees and the Mac must all tell the same story. Scenarios 4 to 9 wait for later phases.
const test = require('node:test');
const assert = require('node:assert/strict');
const { start } = require('./harness');

const ADA = 'ada@x.org', BOB = 'bob@x.org', CY = 'cy@x.org';
const planOf = (surf) => (surf.plans.body.plans || [])[0];
const joinToken = (inv) => inv.link.split('#i=')[1];
const withH = async (fn) => { const h = await start(); try { await fn(h); } finally { await h.stop(); } };

test('1. start on the Mac: the owner sees open, the plan is live, Upcoming and the invitee agree', () => withH(async (h) => {
  const s = await h.macStart(ADA);
  assert.equal(s.opened.status, 200);
  assert.equal(s.saved.body.open, true);
  assert.equal(s.planned.body.plan.state, 'live');
  const pid = s.planned.body.plan.id;
  const inv = await h.web(ADA).post('/api/plans/' + pid + '/invites', { email: BOB, role: 'moderator', send: false });
  assert.equal(inv.status, 200);

  for (const email of [ADA, BOB]) {
    const f = await h.surfaces(email);
    for (const k of ['sessions', 'trash', 'plans', 'upcoming', 'connections']) assert.equal(f[k].status, 200, email + ' ' + k);
  }
  const owner = await h.surfaces(ADA);
  assert.equal(owner.rows.length, 1);
  assert.equal(owner.words[s.id], 'live');
  assert.equal(planOf(owner).state, 'live');
  assert.equal(owner.upcoming.body.items[0].state, 'live', 'Upcoming says the same as the plan');
  const invitee = await h.surfaces(BOB);
  assert.equal(invitee.plans.body.invitedTo[0].state, 'live');
  assert.equal(invitee.upcoming.body.items[0].state, 'live');
  assert.equal(invitee.trash.body.sessions.length, 0);
}));

test('2. invite a moderator from the operator\'s console: owner, Upcoming and the invitee show it', () => withH(async (h) => {
  const s = await h.macStart(ADA);
  const pid = s.planned.body.plan.id;
  const opInv = (await h.web(ADA).post('/api/plans/' + pid + '/invites', { email: BOB, role: 'operator', send: false })).body.invite;
  const joined = await h.web(BOB).post('/api/invite/' + joinToken(opInv) + '/join', {});
  assert.equal(joined.status, 200);
  assert.equal(joined.body.role, 'operator');
  // The console finds its plan from its own invite, and may invite moderators and presenters only.
  const consolePlan = await h.web(BOB).post('/api/plans/invited/' + opInv.id + '/plan', {});
  assert.equal(consolePlan.status, 200);
  assert.deepEqual(consolePlan.body.canInvite, ['moderator', 'presenter']);
  const mod = await h.web(BOB).post('/api/plans/' + pid + '/invites', { email: CY, role: 'moderator', send: false });
  assert.equal(mod.status, 200);
  assert.equal((await h.web(BOB).post('/api/plans/' + pid + '/invites', { email: 'dee@x.org', role: 'operator', send: false })).status >= 400, true, 'an operator cannot invite an operator');

  const owner = await h.surfaces(ADA);
  const invites = planOf(owner).invites;
  assert.deepEqual(invites.map((i) => [i.email, i.role, i.state]), [[BOB, 'operator', 'joined'], [CY, 'moderator', 'pending']]);
  assert.equal(invites[1].by, 'Bob', 'the owner can see who invited');
  const invitee = await h.surfaces(CY);
  assert.equal(invitee.plans.body.invitedTo.length, 1);
  assert.equal(invitee.plans.body.invitedTo[0].role, 'moderator');
  assert.equal(invitee.plans.body.invitedTo[0].state, 'live');
  assert.equal(invitee.upcoming.body.items[0].relation, 'invited');
  const op = await h.surfaces(BOB);
  assert.equal(op.plans.body.invitedTo[0].inviteState, 'joined');
}));

test('3. end on the Mac: no surface says live, the plan is ended', () => withH(async (h) => {
  const s = await h.macStart(ADA);
  const pid = s.planned.body.plan.id;
  await h.web(ADA).post('/api/plans/' + pid + '/invites', { email: CY, role: 'moderator', send: false });
  const { closed, ended } = await h.macEnd(ADA, s);
  assert.equal(closed.status, 200);
  assert.equal(ended.status, 200);

  const owner = await h.surfaces(ADA);
  assert.equal(owner.words[s.id], 'ended');
  assert.equal(planOf(owner).state, 'ended');
  assert.equal(owner.rows[0].open, undefined);
  assert.ok(owner.rows[0].ended > 0);
  assert.equal(owner.upcoming.body.items.some((i) => i.state === 'live'), false, 'Upcoming holds no live item');
  const invitee = await h.surfaces(CY);
  assert.equal(invitee.plans.body.invitedTo.some((i) => i.state === 'live'), false, 'the invitee is not told it is live');
  assert.equal(invitee.upcoming.body.items.some((i) => i.state === 'live'), false);
}));

test('10. smoke test: every reachable /api/plans, /api/invite, /api/library and /api/account route answers 200', () => withH(async (h) => {
  const s = await h.macStart(ADA);
  const pid = s.planned.body.plan.id;
  const inv = (await h.web(ADA).post('/api/plans/' + pid + '/invites', { email: BOB, role: 'moderator', send: false })).body.invite;
  const me = h.web(ADA), mac = h.mac(ADA);
  const routes = [
    [me, '/api/plans'], [me, '/api/plans?upcoming=1'], [h.anon, '/api/invite/' + joinToken(inv)],
    [me, '/api/library/sessions'], [me, '/api/library/sessions?trashed=1'], [me, '/api/library/sessions/' + s.id], [mac, '/api/library/sessions'], [mac, '/api/library/packages'],
    [me, '/api/account/me'], [mac, '/api/account/me'], [me, '/api/account/devices'], [me, '/api/account/connections'], [me, '/api/schedule/upcoming'],
  ];
  for (const [who, path] of routes) { const r = await who.get(path); assert.equal(r.status, 200, 'GET ' + path + ' -> ' + r.status + ' ' + r.text); }
  assert.equal((await h.web(BOB).post('/api/invite/' + joinToken(inv) + '/join', {})).status, 200);
  // The live lists answer with a weak ETag and a repeat is a 304 (the check that would have caught the 500 on every plans call).
  for (const path of ['/api/library/sessions', '/api/library/sessions/' + s.id]) {
    const first = await me.get(path), tag = first.headers.get('etag');
    assert.ok(tag, path + ' has an ETag');
    assert.equal((await me.get(path, { 'if-none-match': tag })).status, 304, path + ' revalidates');
  }
}));

test('restart keeps the Data Store and loses memory', () => withH(async (h) => {
  const s = await h.macStart(ADA);
  const before = h.url;
  await h.restart();
  assert.notEqual(h.url, before);
  const owner = await h.surfaces(ADA);
  assert.equal(owner.rows.length, 1, 'the row survives');
  assert.equal(owner.rows[0].id, s.id);
  const cohost = await h.mac(ADA).get('/api/cohost/' + s.teamCode + '/state', { 'x-host-key': s.hostKey });
  assert.ok(cohost.status >= 400, 'the room (memory) is gone');
}));

test('advance moves the clock the app reads', () => withH(async (h) => {
  const t0 = h.now();
  const plan = (await h.web(ADA).post('/api/plans', { title: 'Later', plannedAt: t0 + 3600000 })).body.plan;
  assert.equal(plan.state, 'planned');
  h.advance(8 * 24 * 3600000);   // a plan expires 7 days after its time (I16)
  const after = await h.web(ADA).get('/api/plans?upcoming=1');
  assert.equal(after.body.plans.length, 0, 'an expired plan is no longer upcoming');
}));

// Later phases fill these in (one-truth.md B3 and B4).
test.todo('4. quit without ending, then advance 10 min: the row is endedUnexpectedly and the plan is ended, with no request triggering sweepGone (phase 4: timer-driven sweep)');
test.todo('5. restart mid-session: within the grace period the plan and the row agree (notEnded on both); the Mac\'s /open brings both back to live; the epoch changed (phase 4)');
test.todo('6. trash on the web: the Mac\'s list and trash move; restore moves them back (phase 2 feed)');
test.todo('7. reconnect YouTube: needsReconnect is false on /channels, and connections moved (phase 2 feed)');
test.todo('8. a session that recorded nothing: recorded:false, no cloud (phase 4)');
test.todo('9. share, then unshare: the sharee\'s sessions moved both times (phase 2 feed)');
