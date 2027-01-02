'use strict';
// M1: access that a booking gave goes when the booking goes. Asked the way it matters: may they start a session now?
const test = require('node:test');
const assert = require('node:assert/strict');
const { studio, must, emailOf, HOUR } = require('./helpers-live');
const { slot } = require('./helpers-labs');

const schedule = async (s, name, laptops, days) => must(await s.w.call('ada', 'POST', `/api/labs/${s.place}/schedule`, { email: emailOf(name), laptops, days }));
const cancel = (s, who, request, body = {}) => s.w.call(who, 'DELETE', `/api/labs/${s.place}/requests/${request}`, body);
const free = (s, laptop) => s.w.call('ada', 'POST', `/api/labs/${s.place}/laptops/${laptop}/free`, {});
const person = (s, name) => s.w.data('LabMember').find((m) => m.email === emailOf(name));

// May they start a session on this laptop now? A session that starts is ended again.
async function may(s, who, laptop) {
  await s.beat();
  const r = await s.start(who, { laptops: [laptop] });
  if (r.status !== 200) return false;
  must(await s.w.call(who, 'POST', `${s.L}/${r.body.session}/end`, {}));
  return true;
}

test('a freed person cannot start again', async () => {
  const s = await studio();
  try {
    await schedule(s, 'sam', s.ids, [slot(s.w, 1, 3)]);
    s.w.tick(2 * HOUR);
    assert.equal(await may(s, 'sam', s.ids[0]), true);
    must(await free(s, s.ids[0]));
    assert.equal(await may(s, 'sam', s.ids[0]), false);
    assert.ok(!person(s, 'sam'));
  } finally { await s.w.close(); }
});

test('after their own cancel, and after an admin’s, they cannot start', async () => {
  const s = await studio();
  try {
    const own = await schedule(s, 'sam', s.ids, [slot(s.w, 1, 3)]);
    s.w.tick(2 * HOUR);
    must(await cancel(s, 'sam', own.request));
    assert.equal(await may(s, 'sam', s.ids[0]), false);

    const later = await schedule(s, 'lin', s.ids, [slot(s.w, 24)]);
    assert.equal(await may(s, 'lin', s.ids[0]), true, 'a host until their booking ends');
    must(await cancel(s, 'ada', later.request, { booking: later.rows[0].booking }));
    assert.equal(await may(s, 'lin', s.ids[0]), false);
  } finally { await s.w.close(); }
});

test('what still stands goes on covering them: another laptop, another day', async () => {
  const s = await studio({ laptops: 2 });
  try {
    const [a, b] = s.ids;
    const r = await schedule(s, 'sam', s.ids, [slot(s.w, 1, 3)]);
    s.w.tick(2 * HOUR);
    must(await free(s, a));
    assert.deepEqual([await may(s, 'sam', a), await may(s, 'sam', b)], [false, true]);
    must(await cancel(s, 'sam', r.request, {}));
    assert.equal(await may(s, 'sam', b), false);

    // Two days; the later one is cancelled: the host row ends with the earlier one.
    const days = [slot(s.w, 24), slot(s.w, 72)];
    const two = await schedule(s, 'lin', [a], days);
    const second = two.rows.find((x) => x.starts === days[1].starts);
    must(await cancel(s, 'lin', two.request, { booking: second.booking }));
    assert.equal(person(s, 'lin').until_ms, days[0].ends);
    assert.equal(await may(s, 'lin', a), true);
  } finally { await s.w.close(); }
});

test('a row that covered two bookings loses the one that goes', async () => {
  const s = await studio({ laptops: 2 });
  try {
    const [a, b] = s.ids;
    const first = await schedule(s, 'sam', [a], [slot(s.w, 24)]);
    const second = await schedule(s, 'sam', [b], [slot(s.w, 72)]);
    must(await cancel(s, 'sam', first.request));   // the row now covers what the second gives
    must(await cancel(s, 'sam', second.request));
    assert.deepEqual([await may(s, 'sam', a), await may(s, 'sam', b)], [false, false]);

    // A booking of theirs that has run out does not keep the rest of the row alive.
    const short = await schedule(s, 'lin', [a], [slot(s.w, 1)]);
    assert.ok(short.request);
    const both = must(await s.w.call('lin', 'POST', `/api/labs/${s.place}/requests`, { laptops: [b], days: [slot(s.w, 48)] }));
    must(await s.w.call('ada', 'POST', `/api/labs/${s.place}/requests/${both.request}/approve`, {}));
    s.w.tick(3 * HOUR);
    must(await cancel(s, 'lin', both.request));
    assert.deepEqual([await may(s, 'lin', a), await may(s, 'lin', b)], [false, false]);
  } finally { await s.w.close(); }
});

test('removing a laptop takes back what its bookings gave', async () => {
  const s = await studio({ laptops: 2 });
  try {
    const [a, b] = s.ids;
    await schedule(s, 'sam', [a], [slot(s.w, 72)]);
    await schedule(s, 'lin', [a], [slot(s.w, 48)]);
    must(await s.w.call('ada', 'POST', `/api/labs/${s.place}/schedule`, { email: emailOf('lin'), laptops: [b], days: [slot(s.w, 24)] }));
    must(await s.w.call('ada', 'DELETE', `/api/labs/${s.place}/laptops/${a}`));
    assert.ok(!person(s, 'sam'));
    assert.deepEqual(JSON.parse(person(s, 'lin').laptops), [b]);
    assert.equal(await may(s, 'sam', b), false);
  } finally { await s.w.close(); }
});

test('access given by hand under People is kept, and the owner’s', async () => {
  const s = await studio({ hosts: ['grace'] });
  try {
    const [a] = s.ids;
    const g = await schedule(s, 'grace', [a], [slot(s.w, 1, 3)]);
    const o = await schedule(s, 'ada', [a], [slot(s.w, 24)]);
    s.w.tick(2 * HOUR);
    must(await free(s, a));
    must(await cancel(s, 'ada', o.request));
    assert.ok(g.request);
    assert.deepEqual([await may(s, 'grace', a), await may(s, 'ada', a)], [true, true]);
  } finally { await s.w.close(); }
});
