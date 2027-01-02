'use strict';
// LA13: hosts book, admins use directly. The owner and admins have no bookings; who is on a laptop and who has it next. Made-up people of example.com.
const test = require('node:test');
const assert = require('node:assert/strict');
const { studio, must, emailOf, HOUR } = require('./helpers-live');

const FP = 'ab'.repeat(32);
const at = (s, path) => `/api/labs/${s.place}${path}`;
const day = (s, from, hours = 1) => ({ starts: s.w.clock.now + from * HOUR, ends: s.w.clock.now + (from + hours) * HOUR });
const ask = (s, who, days) => s.w.call(who, 'POST', at(s, '/requests'), { laptops: s.ids, days });
const schedule = (s, email, days, who = 'ada') => s.w.call(who, 'POST', at(s, '/schedule'), { email, laptops: s.ids, days });
const rows = (s) => JSON.stringify(s.w.data('LabBooking'));
const admit = async (s, who) => {
  must(await s.w.call('ada', 'POST', at(s, '/people'), { email: emailOf(who), role: 'admin' }));
  must(await s.w.call(who, 'POST', at(s, '/accept'), {}));
};
async function open(t, options) {
  const s = await studio(options);
  t.after(() => s.w.close());
  return s;
}
const refused = async (s, call, name) => {
  const before = rows(s);
  const r = await call();
  assert.deepEqual([r.status, r.body], [409, { error: `${name} is an admin and can use any free laptop.`, code: 'is_admin' }]);
  assert.equal(rows(s), before, 'nothing is written');
};

test('no booking is asked, scheduled or given for the owner or an admin', async (t) => {
  const s = await open(t, { admins: ['grace'] });
  const days = [day(s, 30)];
  await refused(s, () => ask(s, 'ada', days), 'Ada');
  await refused(s, () => ask(s, 'grace', days), 'Grace');
  await refused(s, () => schedule(s, emailOf('grace'), days), 'Grace');
  await refused(s, () => schedule(s, emailOf('ada'), days, 'grace'), 'Ada');
  await refused(s, () => schedule(s, emailOf('ada'), days), 'Ada');
  const sams = must(await schedule(s, emailOf('sam'), days)).request;
  await refused(s, () => s.w.call('ada', 'POST', at(s, `/requests/${sams}/give`), { email: emailOf('grace') }), 'Grace');
  must(await s.w.call('ada', 'POST', at(s, `/requests/${sams}/give`), { email: emailOf('lin') }));
});

test('asked to be admin is not one yet; what is held stays when they become one, and can only be cancelled', async (t) => {
  const s = await open(t);
  must(await s.w.call('ada', 'POST', at(s, '/people'), { email: emailOf('grace'), role: 'admin' }));
  const held = must(await schedule(s, emailOf('grace'), [day(s, 2)])).request;
  const waiting = must(await ask(s, 'grace', [day(s, 30)])).request;
  must(await s.w.call('grace', 'POST', at(s, '/accept'), {}));

  await refused(s, () => s.w.call('ada', 'POST', at(s, `/requests/${held}/change`), { laptops: s.ids, days: [day(s, 3)] }), 'Grace');
  await refused(s, () => s.w.call('ada', 'POST', at(s, `/requests/${waiting}/approve`), {}), 'Grace');
  must(await s.w.call('ada', 'POST', at(s, `/requests/${waiting}/decline`), {}));
  assert.deepEqual(must(await s.w.call('grace', 'GET', at(s, '/mine'))).requests.map((q) => q.request).includes(held), true);
  assert.deepEqual(must(await s.w.call('ada', 'GET', at(s, '/people'))).people.filter((p) => p.role === 'host'), [], 'never listed as a host');
  s.w.tick(2 * HOUR + 60000);
  await s.beat();
  assert.deepEqual((must(await s.w.call('grace', 'GET', `${s.L}/laptops?place=${s.place}`))).laptops.map((l) => l.until > 0), [true], 'used as booked');
  must(await s.w.call('grace', 'DELETE', at(s, `/requests/${held}`)));
});

test('an admin starts with no booking; admins read who is on a laptop and who has it next, others only that it is in use', async (t) => {
  const s = await open(t, { admins: ['grace'] });
  const sams = day(s, 3);
  must(await schedule(s, emailOf('sam'), [sams]));
  const lin = must(await ask(s, 'lin', [day(s, 40)])).request;
  s.id = must(await s.start('ada')).session;
  await s.beat();
  assert.equal(s.w.data('LabBooking').filter((b) => b.state === 'held').length, 1, 'starting books nothing');
  const listed = async (who) => must(await s.w.call(who, 'GET', '/api/labs')).labs[0].laptops[0];
  for (const who of ['ada', 'grace']) {
    const l = await listed(who);
    assert.equal(l.state, 'in_use');
    assert.deepEqual(l.using, { name: 'Ada', email: emailOf('ada'), since: l.using.since, mine: who === 'ada' }, who);
    assert.deepEqual([l.next.name, l.next.email, l.next.starts], ['', emailOf('sam'), sams.starts]);
  }
  for (const who of ['sam', 'lin']) {
    const l = await listed(who);
    assert.equal(l.state, 'in_use');
    assert.deepEqual([l.using, l.next], [undefined, undefined], who);
    assert.ok(!JSON.stringify(l).includes('ada@'), who);
  }
  const admin = must(await s.w.call('grace', 'GET', at(s, '/laptops'))).laptops[0];
  assert.deepEqual([admin.state, admin.using.email, admin.next.email], ['in_use', emailOf('ada'), emailOf('sam')]);
  const one = must(await s.w.call('grace', 'GET', at(s, '/laptops/' + s.ids[0])));
  assert.deepEqual([one.laptop.state, one.laptop.using.email, one.next.email], ['in_use', emailOf('ada'), emailOf('sam')]);
  assert.equal(lin.length, 32);

  // In the session too, before that time; the name for the one it was started by.
  must(await s.do('ada', 'crew', { email: emailOf('grace'), role: 'operator' }));
  must(await s.get('grace'));
  const next = (await s.state('ada')).laptops[0].next;
  assert.deepEqual(next, { starts: sams.starts, name: emailOf('sam') });
  assert.deepEqual((await s.state('grace')).laptops[0].next, { starts: next.starts });
});

test('a booked person on their own time is said as booked, not as using it without one', async (t) => {
  const s = await open(t, { hosts: ['sam'] });
  s.id = must(await s.start('sam')).session;
  const l = must(await s.w.call('ada', 'GET', at(s, '/laptops'))).laptops[0];
  assert.deepEqual([l.state, l.using, l.now.email], ['in_use', undefined, emailOf('sam')]);
  assert.equal((await s.state('sam')).laptops[0].next, undefined);
});

test('the Mac app starts the same way', async (t) => {
  const s = await open(t);
  const mac = s.w.mac('ada');
  await s.w.call('ada', 'GET', '/api/labs');
  must(await s.laptops[0].call('here', { laptop: s.ids[0], version: '0.2.0', care: 1, live: 1, mac: 1, tls: FP, bonjour: 'b', health: { permissions: { screen: true, camera: true }, session: false } }));
  must(await mac('POST', `${s.L}/mac`, { place: s.place, laptop: s.ids[0], fingerprint: FP }));
  assert.equal(s.w.data('LabBooking').length, 0);
});
