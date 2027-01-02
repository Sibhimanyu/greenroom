'use strict';
// M2: access an admin ends or narrows is heard by the session at once; a booking that runs out keeps CR14's courtesy (live-end.test.js).
const test = require('node:test');
const assert = require('node:assert/strict');
const { studio, must, emailOf, HOUR } = require('./helpers-live');
const { slot } = require('./helpers-labs');
const R = require('../web/live/live-rules');

const codes = (r) => [r.status, r.body && r.body.code];

test('an admin whose role goes loses the laptops at once: nothing more is done on them, the recording is saved, then they leave', async () => {
  const s = await studio({ admins: ['sam'] });
  const { w, place } = s;
  try {
    s.id = must(await s.start('sam', { crew: [{ email: emailOf('grace'), role: 'operator' }] })).session;
    must(await s.get('grace'));
    await s.beat();
    await s.record(0, 'sam');
    must(await s.do('grace', 'control', { laptop: s.ids[0], do: 'take' }));
    assert.equal((await s.agent(0)).session.crew.length, 2);
    must(await w.call('ada', 'PATCH', `/api/labs/${place}/people/${encodeURIComponent(emailOf('sam'))}`, { role: 'host' }));

    // No time has passed: the laptop is told with its next question.
    const a = (await s.agent(0)).session;
    assert.deepEqual([a.crew, a.control, a.talk, a.record], [[], '', '', false]);
    const l = await s.laptop(0, 'grace');
    assert.deepEqual([l.finishing, l.access, l.rec.state, l.control], ['freed', true, 'stopping', null]);
    for (const [what, body] of [['record', { laptops: [s.ids[0]], on: true }], ['control', { laptop: s.ids[0], do: 'take' }], ['talk', { laptop: s.ids[0], on: true }], ['next', { laptop: s.ids[0], round: 1 }], ['permit', { laptop: s.ids[0], fingerprint: 'a'.repeat(64) }]]) {
      assert.deepEqual(codes(await s.do('grace', what, body)), [409, 'finishing'], what);
    }
    assert.equal((await s.agent(0, { rec: { session: s.id, take: 1, state: 'off' } })).session, null);
    assert.ok(must(await s.get('grace')).ended, 'nothing is left, so the session is over');
    assert.equal(w.data('LabLive')[0].state, 'ended');
  } finally { await w.close(); }
});

test('one booking cancelled takes its laptop only; removing the person ends the session', async () => {
  const s = await studio({ laptops: 2 });
  const { w, place } = s;
  try {
    const made = [];
    for (const id of s.ids) made.push(must(await w.call('ada', 'POST', `/api/labs/${place}/schedule`, { email: emailOf('sam'), laptops: [id], days: [slot(w, 0)] })));
    s.id = must(await s.start('sam', { crew: [{ email: emailOf('grace'), role: 'operator' }] })).session;
    must(await s.get('grace'));
    await s.beat();
    must(await w.call('sam', 'DELETE', `/api/labs/${place}/requests/${made[0].request}`, {}));
    const snap = await s.state('grace');
    assert.deepEqual([snap.left.map((x) => [x.laptop, x.reason, x.access]), snap.laptops.map((x) => [x.laptop, x.finishing])], [[[s.ids[0], 'freed', true]], [[s.ids[1], '']]]);
    must(await w.call('ada', 'DELETE', `/api/labs/${place}/people/${encodeURIComponent(emailOf('sam'))}`));
    assert.equal(w.data('LabLive')[0].state, 'ended');
    assert.equal(w.data('LabLiveSlot').filter((r) => r.live_id !== 'nonce').length, 0);
  } finally { await w.close(); }
});

test('the words say access ended, and Free up keeps its own', () => {
  const l = { name: 'Lab-01', finishing: 'freed', access: true };
  assert.equal(R.finishing(l), 'Access to Lab-01 has ended. Its recording is saved first, then it leaves.');
  assert.equal(R.leftWords({ name: 'Lab-01', reason: 'freed', access: true }), 'Lab-01 left: access to it ended');
  assert.match(R.finishing({ name: 'Lab-01', finishing: 'freed' }), /^An admin is freeing/);
});
