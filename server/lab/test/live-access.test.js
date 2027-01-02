'use strict';
// M2: access an admin ends or narrows is heard by the session at once; a booking that runs out keeps CR14's courtesy (live-end.test.js).
const test = require('node:test');
const assert = require('node:assert/strict');
const { studio, must, emailOf, HOUR } = require('./helpers-live');
const { slot } = require('./helpers-labs');
const R = require('../web/live/live-rules');

const codes = (r) => [r.status, r.body && r.body.code];

async function running(hosts = ['sam']) {
  const s = await studio({ laptops: 2, hosts });
  s.id = must(await s.start('sam', { crew: [{ email: emailOf('grace'), role: 'operator' }] })).session;
  must(await s.get('grace'));
  await s.beat();
  return s;
}

test('narrowing under People takes the laptop at once: nothing more is done on it, the recording is saved, then it leaves', async () => {
  const s = await running();
  const { w, place } = s;
  try {
    await s.record(0, 'sam');
    must(await s.do('grace', 'control', { laptop: s.ids[0], do: 'take' }));
    assert.equal((await s.agent(0)).session.crew.length, 2);
    must(await w.call('ada', 'PATCH', `/api/labs/${place}/people/${encodeURIComponent(emailOf('sam'))}`, { laptops: [s.ids[1]] }));

    // No time has passed: the laptop is told with its next question.
    const a = (await s.agent(0)).session;
    assert.deepEqual([a.crew, a.control, a.talk, a.record], [[], '', '', false]);
    const l = await s.laptop(0, 'grace');
    assert.deepEqual([l.finishing, l.access, l.rec.state, l.control], ['freed', true, 'stopping', null]);
    assert.equal((await s.laptop(1, 'grace')).finishing, '', 'what is still theirs goes on');
    for (const [what, body] of [['record', { laptops: [s.ids[0]], on: true }], ['control', { laptop: s.ids[0], do: 'take' }], ['talk', { laptop: s.ids[0], on: true }], ['next', { laptop: s.ids[0], round: 1 }], ['permit', { laptop: s.ids[0], fingerprint: 'a'.repeat(64) }]]) {
      assert.deepEqual(codes(await s.do('grace', what, body)), [409, 'finishing'], what);
    }
    assert.equal((await s.agent(0, { rec: { session: s.id, take: 1, state: 'off' } })).session, null);
    const after = await s.state('grace');
    assert.deepEqual([after.left[0].reason, after.left[0].access], ['freed', true]);
  } finally { await w.close(); }
});

test('the same for an admin cancelling the booking their access came from, and removing the person', async () => {
  const s = await studio({ laptops: 2 });
  const { w, place } = s;
  try {
    const r = must(await w.call('ada', 'POST', `/api/labs/${place}/schedule`, { email: emailOf('sam'), laptops: s.ids, days: [slot(w, 24)] }));
    s.id = must(await s.start('sam', { crew: [{ email: emailOf('grace'), role: 'operator' }] })).session;
    must(await s.get('grace'));
    await s.beat();
    must(await w.call('ada', 'DELETE', `/api/labs/${place}/requests/${r.request}`, { booking: r.rows[0].booking }));
    const [taken, kept] = [r.rows[0].laptop, r.rows[1].laptop];
    // The other booking goes on covering the other laptop.
    let snap = await s.state('grace');
    assert.deepEqual([snap.left.map((x) => [x.laptop, x.reason, x.access]), snap.laptops.map((x) => [x.laptop, x.finishing])], [[[taken, 'freed', true]], [[kept, '']]]);
    must(await w.call('ada', 'DELETE', `/api/labs/${place}/people/${encodeURIComponent(emailOf('sam'))}`));
    assert.equal(w.data('LabLive')[0].state, 'ended');
    assert.equal(w.data('LabLiveSlot').length, 0);
  } finally { await w.close(); }
});

test('the words say access ended, and Free up keeps its own', () => {
  const l = { name: 'Lab-01', finishing: 'freed', access: true };
  assert.equal(R.finishing(l), 'Access to Lab-01 has ended. Its recording is saved first, then it leaves.');
  assert.equal(R.leftWords({ name: 'Lab-01', reason: 'freed', access: true }), 'Lab-01 left: access to it ended');
  assert.match(R.finishing({ name: 'Lab-01', finishing: 'freed' }), /^An admin is freeing/);
});
