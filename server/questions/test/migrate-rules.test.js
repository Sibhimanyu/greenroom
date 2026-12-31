'use strict';
// migrate-rules.js: which class each old plan is (plan section 3.2), what it writes, and that the report never shows an address.
const test = require('node:test');
const assert = require('node:assert/strict');
const M = require('../appsail/migrate-rules');

const T = 1760000000000, MIN = 60000, DAY = 24 * 3600000;
const plan = (o = {}) => ({ id: '7', owner_id: '1', owner_email: 'ada@x.org', owner_name: 'Ada', title: 'Optics', planned_at: T, created: T - DAY, updated: T - MIN, started: 0, ended: 0, state: 'planned', session_key: '', session_code: '', host_email: '', host_name: '', ...o });
const ran = (o = {}) => plan({ state: 'ended', session_key: 'ab12', session_code: '123456', started: T + MIN * 3, ended: T + 40 * MIN, ...o });
const row = (o = {}) => ({ id: '50', session_key: 'ab12', code: '123456', started: T + MIN * 3, ended: T + 40 * MIN, owner_id: '1', owner_email: 'ada@x.org', planned_at: 0, legacy_plan: '', ...o });
const cls = (p, rows = [], invites = []) => M.classify(p, { rows, invites });

test('A: scheduled and never started, expired or cancelled too', () => {
  assert.equal(cls(plan()).class, 'A');
  assert.equal(cls(plan({ planned_at: T - 30 * DAY })).class, 'A');
  assert.equal(cls(plan({ state: 'canceled' })).class, 'A');
  const r = M.newRow(plan({ state: 'canceled' }), 'A', T);
  assert.deepEqual([r.planned_at, r.cancelled, r.started, r.ended, r.mode, r.legacy_plan, r.planner_email], [T, T - MIN, 0, 0, 'stage', '7', 'ada@x.org']);
});
test('B and C: scheduled then run, against the hidden ad-hoc plan', () => {
  assert.equal(cls(ran(), [row()]).class, 'B');
  const onTime = ran({ started: T + 10000 });   // made yesterday, started on time: still scheduled
  assert.equal(cls(onTime, [row({ started: T + 10000 })]).class, 'B');
  const early = ran({ started: T - 20 * MIN });
  assert.equal(cls(early, [row({ started: T - 20 * MIN })]).class, 'B');
  const stage = ran({ created: T, planned_at: T, started: T });
  const c = cls(stage, [row({ started: T + 2000 })]);
  assert.deepEqual([c.class, c.row.id], ['C', '50']);
  assert.deepEqual(M.patchOf(stage, 'C', c.row), { legacy_plan: '7' });
  assert.deepEqual(Object.keys(M.patchOf(ran(), 'B', row())).sort(), ['legacy_plan', 'planned_at', 'planner_email', 'planner_id', 'planner_name']);
});
test('D: ran with no row: ended row when somebody was invited, left out otherwise', () => {
  const withInvite = cls(ran({ ended: 0 }), [], [{ id: '1' }]);
  assert.equal(withInvite.class, 'D'); assert.ok(!withInvite.skip);
  assert.equal(cls(ran()).skip, true);
  const r = M.newRow(ran({ ended: 0 }), 'D', T);
  assert.deepEqual([r.started, r.ended, r.planned_at, r.session_key, r.code], [T + 3 * MIN, T + 3 * MIN + 1, T, 'ab12', '123456']);
  assert.equal(M.newRow(ran({ created: T, started: T, planned_at: T }), 'D', T).planned_at, 0);
});
test('E: cannot be placed, and why', () => {
  const tie = cls(ran(), [row({ id: '1', started: T + 2 * MIN }), row({ id: '2', started: T + 4 * MIN })]);
  assert.equal(tie.class, 'E'); assert.match(tie.why, /equally close/);
  assert.match(cls(ran(), [row({ trashed: new Date(T).toISOString() })]).why, /Recently deleted/);
  assert.match(cls(plan({ state: 'live' })).why, /never tied to a room/);
  assert.equal(cls(plan({ owner_id: '' })).class, 'E');
});
test('done, shared visits and a deleted row', () => {
  assert.equal(cls(ran(), [row({ legacy_plan: '7' })], [{ session: '50' }]).class, 'done');
  assert.equal(cls(ran(), [row({ legacy_plan: '7' })], [{ session: '' }]).class, 'B', 'half done: finished');
  assert.equal(cls(ran(), [row({ legacy_plan: '3' })]).shared, '3');
  assert.match(cls(plan(), [], [{ session: '99' }]).why, /deleted since/);
});
test('every address is masked', () => {
  assert.equal(M.maskEmails('Call maya@zoho.com or raj.k@x.org'), 'Call m***@zoho.com or r***@x.org');
});
