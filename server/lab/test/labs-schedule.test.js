'use strict';
// LA8: an owner or admin schedules for somebody, and gives a booking to somebody else.
const test = require('node:test');
const assert = require('node:assert/strict');
const { world, lab, joined, slot, must, emailOf, HOUR } = require('./helpers-labs');

const status = async (p) => { const r = await p; return [r.status, r.body && r.body.code]; };
const add = (w, place, name, more = {}) => w.call('ada', 'POST', `/api/labs/${place}/people`, { email: emailOf(name), role: 'admin', ...more });
const admin = async (w, place, name) => { must(await add(w, place, name)); must(await w.call(name, 'POST', `/api/labs/${place}/accept`, {})); };
const people = async (w, place) => Object.fromEntries(must(await w.call('ada', 'GET', `/api/labs/${place}/people`)).people.map((p) => [p.email.split('@')[0], p]));
const schedule = (w, place, name, laptops, days, more = {}, as = 'ada', server = w) =>
  server.call(as, 'POST', `/api/labs/${place}/schedule`, { email: emailOf(name), laptops: laptops.map((l) => l.id), days, ...more });
const give = (w, place, request, name, as = 'ada') => w.call(as, 'POST', `/api/labs/${place}/requests/${request}/give`, { email: emailOf(name) });
const mine = async (w, place, as) => must(await w.call(as, 'GET', `/api/labs/${place}/mine`)).requests;
const held = (w) => w.data('LabBooking').filter((b) => b.state === 'held');
const what = (w) => w.data('LabHistory').map((h) => h.action);

async function two(opts) {
  const w = await world(opts);
  const place = await lab(w);
  const a = await joined(w, place, 'Window desk'), b = await joined(w, place, 'Corner laptop');
  return { w, place, a, b };
}

test('scheduling holds at once, makes a host of those laptops, mails, and says who', async () => {
  const { w, place, a, b } = await two();
  try {
    const days = [slot(w, 24, 3), slot(w, 48, 3)];
    const r = must(await schedule(w, place, 'sam', [a, b], days, { about: 'Onboarding test' }));
    assert.deepEqual([r.state, r.email, r.rows.length, r.scheduledBy, r.scheduledByName, r.mail], ['held', 'sam@example.com', 4, 'ada@example.com', 'Ada', 'sent']);
    assert.equal(held(w).length, 4);
    assert.deepEqual(w.mails.map((m) => [m.to, /booked laptops for you/.test(m.subject)]), [['sam@example.com', true]]);
    const sam = (await people(w, place)).sam;
    assert.deepEqual([sam.role, sam.laptops.sort(), sam.until], ['host', [a.id, b.id].sort(), days[1].ends]);

    // Sam has never signed in here: the bookings are found by the address and become theirs.
    assert.ok(held(w).every((x) => x.user_id === ''));
    const theirs = await mine(w, place, 'sam');
    assert.deepEqual([theirs.length, theirs[0].rows.length, theirs[0].rows[0].scheduledByName], [1, 4, 'Ada']);
    assert.ok(held(w).every((x) => x.user_id === '4' && x.name === 'Sam'));
    const week = must(await w.call('ada', 'GET', `/api/labs/${place}/calendar?from=${w.clock.now}`)).bookings;
    assert.deepEqual([week[0].whole.laptops.length, week[0].whole.days], [2, days]);
    assert.deepEqual([week[0].name, week[0].scheduledBy, week[0].scheduledByName, week[0].about], ['Sam', 'ada@example.com', 'Ada', 'Onboarding test']);
    const h = must(await w.call('ada', 'GET', `/api/labs/${place}/history`)).items[0];
    assert.deepEqual([h.what, h.who, h.about.person, h.about.laptops.length, h.about.days.length], ['scheduled', 'ada@example.com', 'sam@example.com', 2, 2]);
    assert.ok(!JSON.stringify(w.data('LabHistory')).includes('Onboarding'), 'what is tested is not in History');

    // Running: theirs, and the admin sees who scheduled it on the laptop too.
    w.tick(25 * HOUR);
    const now = must(await w.call('ada', 'GET', `/api/labs/${place}/laptops`)).laptops.find((l) => l.laptop === a.id).now;
    assert.equal(now.scheduledByName, 'Ada');
    assert.equal(must(await w.call('ada', 'GET', `/api/labs/${place}/laptops/${a.id}`)).next.scheduledBy, 'ada@example.com');
    assert.ok(must(await w.call('sam', 'GET', '/api/labs')).labs[0].laptops.every((l) => l.allowed));
  } finally { await w.close(); }
});

test('they can cancel it like one they made', async () => {
  const { w, place, a } = await two();
  try {
    const r = must(await schedule(w, place, 'sam', [a], [slot(w, 24)]));
    must(await w.call('sam', 'DELETE', `/api/labs/${place}/requests/${r.request}`, {}));
    assert.equal(held(w).length, 0);
  } finally { await w.close(); }
});

test('a booking a person made says nothing of who scheduled it', async () => {
  const { w, place, a } = await two();
  try {
    const asked = must(await w.call('lin', 'POST', `/api/labs/${place}/requests`, { laptops: [a.id], days: [slot(w, 24)] }));
    must(await w.call('ada', 'POST', `/api/labs/${place}/requests/${asked.request}/approve`, {}));
    const row = (await mine(w, place, 'lin'))[0].rows[0];
    assert.ok(!('scheduledBy' in row) && !('scheduledByName' in row));
    assert.ok(w.data('LabBooking').every((b) => !('scheduled_by' in b)), 'the new column is written only by scheduling');
  } finally { await w.close(); }
});

test('only owner and admins, only the allowed domain, and what was sent is checked', async () => {
  const { w, place, a } = await two();
  try {
    must(await schedule(w, place, 'lin', [a], [slot(w, 200)]));
    for (const as of ['lin', 'grace']) {
      assert.deepEqual(await status(schedule(w, place, 'sam', [a], [slot(w, 24)], {}, as)), [404, 'not_found']);
      assert.deepEqual(await status(give(w, place, 'a'.repeat(32), 'sam', as)), [404, 'not_found']);
    }
    assert.deepEqual(await status(schedule(w, place, 'sam', [a], [slot(w, 24)], {}, 'out')), [403, 'labs_domain']);
    assert.deepEqual(await status(schedule(w, place, 'out', [a], [slot(w, 24)])), [400, 'bad_request']);
    assert.deepEqual(await status(schedule(w, place, 'sam', [], [slot(w, 24)])), [400, 'bad_request']);
    assert.deepEqual(await status(schedule(w, place, 'sam', [a], [slot(w, -3)])), [400, 'bad_request']);
    assert.deepEqual(await status(schedule(w, place, 'sam', [{ id: 'f'.repeat(32) }], [slot(w, 24)])), [404, 'not_found']);
    const r = must(await schedule(w, place, 'sam', [a], [slot(w, 24)]));
    assert.deepEqual(await status(give(w, place, r.request, 'out')), [400, 'bad_request']);
  } finally { await w.close(); }
});

test('taken: nothing is held on any laptop, nobody gets access, and the answer says who has it', async () => {
  const { w, place, a, b } = await two();
  try {
    const t = slot(w, 24, 2);
    must(await schedule(w, place, 'grace', [b], [t]));   // hers from before she was an admin
    must(await w.call('grace', 'GET', `/api/labs/${place}/mine`));
    await admin(w, place, 'grace');
    const r = await schedule(w, place, 'sam', [a, b], [slot(w, 24, 3)]);
    assert.deepEqual([r.status, r.body.code], [409, 'taken']);
    assert.equal(r.body.taken.length, 1);
    assert.deepEqual([r.body.taken[0].laptop, r.body.taken[0].held.name, r.body.taken[0].held.starts, r.body.taken[0].held.ends], [b.id, 'Grace', t.starts, t.ends]);
    assert.equal(held(w).length, 1);
    assert.ok(!(await people(w, place)).sam);
    assert.equal(what(w).filter((x) => x === 'scheduled').length, 1, 'only hers');
    // An end equal to the next start is not in the way.
    must(await schedule(w, place, 'sam', [b], [{ starts: t.ends, ends: t.ends + HOUR }]));
  } finally { await w.close(); }
});

test('two scheduling the same hour at once: one wins, on one server or two', async () => {
  for (const split of [false, true]) {
    const { w, place, a, b } = await two();
    try {
      const other = split ? await w.server() : w;
      const t = [slot(w, 24, 2)];
      const got = await Promise.all([schedule(w, place, 'sam', [a, b], t), schedule(w, place, 'lin', [b, a], t, {}, 'ada', other)]);
      const won = got.filter((r) => r.status === 200);
      assert.ok(split ? won.length <= 1 : won.length === 1, got.map((r) => r.status).join(' '));
      for (const l of [a, b]) assert.ok(held(w).filter((x) => x.laptop === l.id).length <= 1);
      assert.equal(held(w).length, won.length * 2);
    } finally { await w.close(); }
  }
});

test('giving moves every laptop and day; the first loses only what the booking gave them', async () => {
  const { w, place, a, b } = await two();
  try {
    const days = [slot(w, 24, 3), slot(w, 48, 3)];
    const r = must(await schedule(w, place, 'sam', [a, b], days, { about: 'Onboarding test' }));
    w.mails.length = 0;
    const g = must(await give(w, place, r.request, 'lin'));
    assert.deepEqual([g.email, g.rows.length, g.scheduledBy, g.mail], ['lin@example.com', 4, 'ada@example.com', 'sent']);
    assert.notEqual(g.request, r.request);
    assert.deepEqual(held(w).map((x) => [x.email, x.starts_ms, x.ends_ms, x.about]).sort(), held(w).map(() => 0).map((_, i) => ['lin@example.com', days[i < 2 ? 0 : 1].starts, days[i < 2 ? 0 : 1].ends, 'Onboarding test']).sort());
    assert.deepEqual(w.mails.map((m) => m.to).sort(), ['lin@example.com', 'sam@example.com']);
    assert.match(w.mails.find((m) => m.to === 'sam@example.com').subject, /given to somebody else/);
    const now = await people(w, place);
    assert.ok(!now.sam, 'no booking left, not a host');
    assert.deepEqual([now.lin.role, now.lin.laptops.sort(), now.lin.until], ['host', [a.id, b.id].sort(), days[1].ends]);
    assert.deepEqual(await mine(w, place, 'sam'), []);
    assert.equal((await mine(w, place, 'lin'))[0].rows[0].scheduledByName, 'Ada');
    const h = must(await w.call('ada', 'GET', `/api/labs/${place}/history`)).items[0];
    assert.deepEqual([h.what, h.about.from, h.about.person, h.about.laptops.length, h.about.days.length], ['given', 'sam@example.com', 'lin@example.com', 2, 2]);
    assert.deepEqual(await status(give(w, place, r.request, 'grace')), [404, 'not_found']);
    assert.deepEqual(await status(give(w, place, g.request, 'lin')), [409, 'same']);
  } finally { await w.close(); }
});

test('a booking that changes while it is given is not left half given', async () => {
  const { w, place, a, b } = await two();
  try {
    const r = must(await schedule(w, place, 'sam', [a, b], [slot(w, 48)]));
    w.mails.length = 0;
    // Another server cancels the second laptop's row just as the first is moved.
    const real = w.fake.ds.table;
    let once = true;
    w.fake.ds.table = (name) => {
      const t = real(name);
      return name !== 'LabBooking' ? t : { ...t, updateRow: async (row) => {
        const out = await t.updateRow(row);
        if (once && row.request_id && row.request_id !== r.request) { once = false; held(w).find((x) => x.request_id === r.request).state = 'cancelled'; }
        return out;
      } };
    };
    assert.deepEqual(await status(give(w, place, r.request, 'lin')), [409, 'changed']);
    assert.deepEqual(w.data('LabBooking').map((x) => [x.email, x.request_id]), [['sam@example.com', r.request], ['sam@example.com', r.request]]);
    assert.equal(w.mails.length, 0);
  } finally { await w.close(); }
});

test('giving one booking leaves what the other gives', async () => {
  const { w, place, a, b } = await two();
  try {
    const first = must(await schedule(w, place, 'sam', [a], [slot(w, 48)]));
    const second = slot(w, 72);
    must(await schedule(w, place, 'sam', [b], [second]));
    must(await give(w, place, first.request, 'lin'));
    const sam = (await people(w, place)).sam;
    assert.deepEqual([sam.role, sam.laptops, sam.until], ['host', [b.id], second.ends]);
    assert.equal((await mine(w, place, 'sam')).length, 1);
  } finally { await w.close(); }
});

test('an approved request can be given; its waiting rows stay with who asked', async () => {
  const { w, place, a, b } = await two();
  try {
    const days = [slot(w, 24)];
    const asked = must(await w.call('lin', 'POST', `/api/labs/${place}/requests`, { laptops: [a.id, b.id], days }));
    must(await w.call('ada', 'POST', `/api/labs/${place}/requests/${asked.request}/approve`, { laptops: [a.id] }));
    const g = must(await give(w, place, asked.request, 'sam'));
    assert.deepEqual(g.rows.map((x) => x.laptop), [a.id]);
    assert.ok(!(await people(w, place)).lin, 'nothing is held for them');
    const left = await mine(w, place, 'lin');
    assert.deepEqual(left[0].rows.map((x) => [x.laptop, x.state]), [[b.id, 'asked']]);
  } finally { await w.close(); }
});

test('a running booking is not moved, and a waiting one is not there to give', async () => {
  const { w, place, a } = await two();
  try {
    const r = must(await schedule(w, place, 'sam', [a], [slot(w, 1), slot(w, 25)]));
    w.tick(HOUR + 60000);
    assert.deepEqual(await status(give(w, place, r.request, 'lin')), [409, 'running']);
    assert.ok(held(w).every((x) => x.email === 'sam@example.com'));
    const asked = must(await w.call('grace', 'POST', `/api/labs/${place}/requests`, { laptops: [a.id], days: [slot(w, 48)] }));
    assert.deepEqual(await status(give(w, place, asked.request, 'lin')), [404, 'not_found']);
  } finally { await w.close(); }
});

test('without the scheduled_by column everything older works, and scheduling says it is not ready', async () => {
  const w = await world({ missingColumns: { LabBooking: ['scheduled_by'] } });
  try {
    const live = { 'x-greenroom': '1', 'x-zc-environment': 'production' };
    const call = (as, method, path, body) => w.call(as, method, path, body, live);
    const place = await lab(w), a = await joined(w, place, 'Window desk');
    const base = `/api/labs/${place}`;
    const asked = must(await call('lin', 'POST', base + '/requests', { laptops: [a.id], days: [slot(w, 24)] }));
    must(await call('ada', 'POST', `${base}/requests/${asked.request}/approve`, {}));
    assert.equal(must(await call('ada', 'GET', `${base}/calendar?from=${w.clock.now}`)).bookings.length, 1);
    assert.equal(must(await call('lin', 'GET', base + '/mine')).requests[0].rows[0].scheduledBy, undefined);
    const no = await call('ada', 'POST', base + '/schedule', { email: emailOf('sam'), laptops: [a.id], days: [slot(w, 48)] });
    assert.deepEqual([no.status, no.body.code], [503, 'not_ready']);
    const noGive = await call('ada', 'POST', `${base}/requests/${asked.request}/give`, { email: emailOf('sam') });
    assert.deepEqual([noGive.status, noGive.body.code], [503, 'not_ready']);
    assert.equal(held(w).length, 1, 'nothing was half done');
    assert.ok(held(w).every((x) => x.email === 'lin@example.com'));
  } finally { await w.close(); }
});

// ---- changing a booking's time or laptops
const change = (w, place, request, laptops, days, more = {}, as = 'ada', server = w) =>
  server.call(as, 'POST', `/api/labs/${place}/requests/${request}/change`, { laptops: laptops.map((l) => l.id), days, ...more });
const rowsOf = (w) => held(w).map((x) => [x.email, x.laptop, x.starts_ms, x.ends_ms]).sort();

test('changing moves the whole booking; its own old times are not in the way, and access follows', async () => {
  const { w, place, a, b } = await two();
  try {
    const first = [slot(w, 24, 3), slot(w, 48, 3)];
    const r = must(await schedule(w, place, 'sam', [a, b], first, { about: 'Onboarding test' }));
    w.mails.length = 0;
    // An hour later on one laptop, one day: it overlaps what it replaces.
    const next = [{ starts: first[0].starts + HOUR, ends: first[0].ends + HOUR }];
    const c = must(await change(w, place, r.request, [b], next));
    assert.deepEqual([c.request, c.email, c.scheduledBy, c.rows.length, c.mail], [r.request, 'sam@example.com', 'ada@example.com', 1, 'sent']);
    assert.deepEqual(rowsOf(w), [['sam@example.com', b.id, next[0].starts, next[0].ends]]);
    assert.equal(held(w)[0].about, 'Onboarding test');
    assert.equal(w.data('LabBooking').length, 1);
    const sam = (await people(w, place)).sam;
    assert.deepEqual([sam.laptops, sam.until], [[b.id], next[0].ends]);
    assert.deepEqual(w.mails.map((m) => [m.to, /was changed/.test(m.subject)]), [['sam@example.com', true]]);
    const h = must(await w.call('ada', 'GET', `/api/labs/${place}/history`)).items[0];
    assert.deepEqual([h.what, h.about.person, h.about.laptops, h.about.days, h.about.wasLaptops.length, h.about.wasDays], ['changed', 'sam@example.com', ['Corner laptop'], next, 2, first]);
    assert.ok(!JSON.stringify(w.data('LabHistory')).includes('Onboarding'));

    // Later and longer, on a laptop it did not have: the row grows with it.
    const later = [slot(w, 96, 2), slot(w, 120, 2)];
    must(await change(w, place, r.request, [a], later, { about: 'Second round' }));
    const now = (await people(w, place)).sam;
    assert.deepEqual([now.laptops, now.until, held(w).length, held(w)[0].about], [[a.id], later[1].ends, 2, 'Second round']);
    assert.deepEqual(await status(change(w, place, r.request, [a], later)), [409, 'same']);
  } finally { await w.close(); }
});

test('changing into somebody else’s time changes nothing at all', async () => {
  const { w, place, a, b } = await two();
  try {
    const t = slot(w, 48, 2);
    must(await schedule(w, place, 'grace', [b], [t]));   // hers from before she was an admin
    must(await w.call('grace', 'GET', `/api/labs/${place}/mine`));
    await admin(w, place, 'grace');
    const r = must(await schedule(w, place, 'sam', [a], [slot(w, 24)]));
    const before = JSON.stringify([w.data('LabBooking'), w.data('LabMember')]);
    w.mails.length = 0;
    const no = await change(w, place, r.request, [a, b], [slot(w, 48, 3)]);
    assert.deepEqual([no.status, no.body.code, no.body.taken.length, no.body.taken[0].laptop, no.body.taken[0].held.name], [409, 'taken', 1, b.id, 'Grace']);
    assert.equal(JSON.stringify([w.data('LabBooking'), w.data('LabMember')]), before);
    assert.equal(w.mails.length, 0);
    assert.ok(!what(w).includes('changed'));
  } finally { await w.close(); }
});

test('a running or finished booking is not changed; only owner and admins; what was sent is checked', async () => {
  const { w, place, a } = await two();
  try {
    must(await schedule(w, place, 'lin', [a], [slot(w, 200)]));
    const r = must(await schedule(w, place, 'sam', [a], [slot(w, 2), slot(w, 25)]));
    for (const as of ['lin', 'sam']) assert.deepEqual(await status(change(w, place, r.request, [a], [slot(w, 72)], {}, as)), [404, 'not_found']);
    assert.deepEqual(await status(change(w, place, r.request, [], [slot(w, 72)])), [400, 'bad_request']);
    assert.deepEqual(await status(change(w, place, r.request, [a], [slot(w, -3)])), [400, 'bad_request']);
    assert.deepEqual(await status(change(w, place, r.request, [{ id: 'f'.repeat(32) }], [slot(w, 72)])), [404, 'not_found']);
    assert.deepEqual(await status(change(w, place, 'a'.repeat(32), [a], [slot(w, 72)])), [404, 'not_found']);
    w.tick(2 * HOUR + 60000);
    assert.deepEqual(await status(change(w, place, r.request, [a], [slot(w, 72)])), [409, 'running']);
    w.tick(40 * HOUR);
    assert.deepEqual(await status(change(w, place, r.request, [a], [slot(w, 72)])), [404, 'not_found']);
  } finally { await w.close(); }
});

test('a booking that was asked for is changed without the column, and a second booking still counts', async () => {
  const w = await world({ missingColumns: { LabBooking: ['scheduled_by'] } });
  try {
    const place = await lab(w), a = await joined(w, place, 'Window desk'), b = await joined(w, place, 'Corner laptop');
    const g = must(await w.call('grace', 'POST', `/api/labs/${place}/requests`, { laptops: [a.id], days: [slot(w, 24)] }));
    must(await w.call('ada', 'POST', `/api/labs/${place}/requests/${g.request}/approve`, {}));
    // A booking the person asked for: no scheduledBy after a change, and the column is not needed.
    const c = must(await w.call('ada', 'POST', `/api/labs/${place}/requests/${g.request}/change`, { laptops: [b.id], days: [slot(w, 48)] }, { 'x-greenroom': '1', 'x-zc-environment': 'production' }));
    assert.equal(c.scheduledBy, undefined);
  } finally { await w.close(); }
  const two2 = await two();
  try {
    const { place, a, b } = two2, v = two2.w;
    const first = must(await schedule(v, place, 'sam', [a], [slot(v, 48)]));
    const second = slot(v, 72);
    must(await schedule(v, place, 'sam', [b], [second]));
    must(await change(v, place, first.request, [a], [slot(v, 24)]));
    const sam = (await people(v, place)).sam;
    assert.deepEqual([sam.laptops.sort(), sam.until], [[a.id, b.id].sort(), second.ends]);
  } finally { await two2.w.close(); }
});

test('two bookings changed to the same hour at once: one wins, on one server or two', async () => {
  for (const split of [false, true]) {
    const { w, place, a, b } = await two();
    try {
      const one = must(await schedule(w, place, 'sam', [a], [slot(w, 24)])), other = must(await schedule(w, place, 'lin', [b], [slot(w, 24)]));
      const server = split ? await w.server() : w;
      const t = [slot(w, 48, 2)];
      const got = await Promise.all([change(w, place, one.request, [a], t), change(w, place, other.request, [a], t, {}, 'ada', server)]);
      const won = got.filter((r) => r.status === 200);
      assert.ok(split ? won.length <= 1 : won.length === 1, got.map((r) => r.status).join(' '));
      assert.equal(held(w).length, 2, 'whoever lost keeps what they had');
      assert.equal(held(w).filter((x) => x.laptop === a.id && x.starts_ms === t[0].starts).length, won.length);
    } finally { await w.close(); }
  }
});
