'use strict';
// LA9: a host is somebody with a booking, in its hours only. Asked the way it matters: may they start a session now?
const test = require('node:test');
const assert = require('node:assert/strict');
const { studio, here, must, emailOf, HOUR } = require('./helpers-live');
const { slot } = require('./helpers-labs');

const MIN = 60000;
const FP = 'b'.repeat(64);
const codes = (r) => [r.status, r.body && r.body.code];
const schedule = async (s, name, laptops, days) => must(await s.w.call('ada', 'POST', `/api/labs/${s.place}/schedule`, { email: emailOf(name), laptops, days }));
const people = async (s) => must(await s.w.call('ada', 'GET', `/api/labs/${s.place}/people`)).people;
const row = (s, name) => s.w.data('LabMember').find((m) => m.email === emailOf(name));

// May they start a session on this laptop now? A session that starts is ended again.
async function may(s, who, laptop) {
  await s.beat();
  const r = await s.start(who, { laptops: [laptop] });
  if (r.status !== 200) { assert.equal(r.body.code, 'no_access'); return false; }
  must(await s.w.call(who, 'POST', `${s.L}/${r.body.session}/end`, {}));
  return true;
}

test('before, during, after and between the two days of a booking, on the booked laptop only', async () => {
  const s = await studio({ laptops: 2 });
  try {
    const [a, b] = s.ids;
    const days = [slot(s.w, 2, 2), slot(s.w, 26, 2)];
    await schedule(s, 'sam', [a], days);
    assert.ok(!row(s, 'sam'), 'a booking writes no member row');
    const at = async (ms) => { s.w.tick(ms - s.w.clock.now); return [await may(s, 'sam', a), await may(s, 'sam', b)]; };
    assert.deepEqual(await at(s.w.clock.now + MIN), [false, false], 'before');
    assert.deepEqual(await at(days[0].starts + MIN), [true, false], 'during');
    assert.deepEqual(await at(days[0].ends + MIN), [false, false], 'between two days, on a free laptop');
    assert.deepEqual(await at(days[1].starts + MIN), [true, false], 'the second day');
    assert.deepEqual(await at(days[1].ends + MIN), [false, false], 'after');
  } finally { await s.w.close(); }
});

test('a host row from before gives nothing', async () => {
  const s = await studio();
  try {
    (s.w.fake.data.LabMember ||= []).push({ ROWID: '53069000530599999', place: s.place, email: emailOf('sam'), user_id: '4', name: 'Sam', role: 'host', offered: 'none', laptops: '[]', until_ms: 0, added_by: emailOf('ada'), updated: 1 });
    assert.equal(await may(s, 'sam', s.ids[0]), false);
    assert.equal(must(await s.w.call('sam', 'GET', '/api/labs')).labs[0].role, '');
    assert.deepEqual((await people(s)).map((p) => p.role), ['owner']);
  } finally { await s.w.close(); }
});

test('freed and cancelled give nothing at once, also with a later day left', async () => {
  const s = await studio({ laptops: 2 });
  try {
    const [a, b] = s.ids;
    await schedule(s, 'sam', [a], [slot(s.w, 1, 3), slot(s.w, 25, 3)]);
    const own = await schedule(s, 'lin', [b], [slot(s.w, 1, 3), slot(s.w, 25, 3)]);
    s.w.tick(2 * HOUR);
    assert.deepEqual([await may(s, 'sam', a), await may(s, 'lin', b)], [true, true]);
    must(await s.w.call('ada', 'POST', `/api/labs/${s.place}/laptops/${a}/free`, {}));
    const today = own.rows.sort((x, y) => x.starts - y.starts)[0];
    must(await s.w.call('lin', 'DELETE', `/api/labs/${s.place}/requests/${own.request}`, { booking: today.booking }));
    assert.deepEqual([await may(s, 'sam', a), await may(s, 'lin', b)], [false, false]);
  } finally { await s.w.close(); }
});

test('the owner uses a laptop nobody else has booked now, without a booking; everybody else asks', async () => {
  const s = await studio({ laptops: 2 });
  try {
    const [a, b] = s.ids;
    await schedule(s, 'sam', [a], [slot(s.w, 1, 3)]);
    assert.deepEqual([await may(s, 'ada', a), await may(s, 'ada', b)], [true, true], 'not yet started');
    s.w.tick(2 * HOUR);
    assert.deepEqual([await may(s, 'ada', a), await may(s, 'ada', b)], [false, true]);
    const ask = (who) => s.w.call(who, 'POST', `/api/labs/${s.place}/requests`, { laptops: [b], days: [slot(s.w, 48)] });
    assert.equal(must(await ask('sam')).state, 'asked');
    assert.equal((await ask('ada')).body.code, 'is_admin', 'LA13: the owner books nothing');
  } finally { await s.w.close(); }
});

test('the Mac app follows the same: its list, starting and its permit to the laptop', async () => {
  const s = await studio();
  const { w, place } = s;
  try {
    const NEW = { mac: 2, tls: 'c'.repeat(64), bonjour: 'bonjour-1' };
    const beat = async () => { must(await here(s.laptops[0], NEW)); };
    const day = slot(w, 2, 2);
    await schedule(s, 'sam', s.ids, [day]);
    const mac = w.mac('sam');
    const list = async () => { await beat(); return must(await mac('GET', `${s.L}/laptops?place=${place}`)).laptops.map((l) => [l.name, l.until]); };
    const start = async () => { await beat(); return mac('POST', s.L, { place, name: 'From the Mac', laptops: [s.ids[0]] }); };
    assert.deepEqual(await list(), []);
    assert.deepEqual(codes(await start()), [409, 'no_access']);
    w.tick(day.starts - w.clock.now + MIN);
    assert.deepEqual(await list(), [['Lab-01', day.ends]]);
    const id = must(await start()).session;
    w.tick(day.ends - w.clock.now + MIN);
    await beat();
    const r = await mac('POST', `${s.L}/${id}/mac-permit`, { laptop: s.ids[0], fingerprint: FP });
    assert.equal(r.body.permit, undefined, 'no permit once the booking is over');
  } finally { await w.close(); }
});

test('a host who drops out comes back, and an operator takes over hosting: the booking holds the session', async () => {
  const s = await studio();
  const { w } = s;
  try {
    await schedule(s, 'sam', s.ids, [slot(w, 1, 3)]);
    w.tick(HOUR + MIN);
    await s.beat();
    s.id = must(await s.start('sam', { crew: [{ email: emailOf('grace'), role: 'operator' }] })).session;
    must(await s.get('grace'));
    await s.pass(5 * MIN, ['grace']);
    assert.equal((await s.laptop(0, 'grace')).finishing, '', 'the host away changes nothing');
    assert.equal((await s.state('grace')).you.mayTakeOver, true);
    must(await s.do('grace', 'host', { do: 'takeover' }));
    await s.record(0, 'grace');
    must(await s.get('sam'));
    assert.equal((await s.state('sam')).you.mayTakeBack, true);
    must(await s.do('sam', 'host', { do: 'takeback' }));
    assert.equal((await s.laptop(0, 'sam')).finishing, '');
  } finally { await w.close(); }
});

test('People lists the hosts from their bookings; the role in a lab follows; removing one cancels and ends at once', async () => {
  const s = await studio({ laptops: 2 });
  const { w, place } = s;
  try {
    const [a, b] = s.ids;
    const days = [slot(w, 1, 3), slot(w, 25, 3)];
    const r = await schedule(s, 'sam', [a, b], days);
    const lab = async (who) => must(await w.call(who, 'GET', '/api/labs')).labs[0];
    assert.deepEqual([(await lab('sam')).role, (await lab('sam')).until], ['host', days[1].ends]);
    assert.deepEqual((await lab('sam')).laptops.map((l) => l.allowed), [false, false]);
    assert.equal((await lab('lin')).role, '');
    const sam = (await people(s)).find((p) => p.email === emailOf('sam'));
    assert.deepEqual([sam.role, sam.laptops.slice().sort(), sam.until], ['host', [a, b].sort(), days[1].ends]);
    assert.deepEqual([sam.next.request, sam.next.starts, sam.next.running, sam.next.whole.days, sam.next.whole.laptops.length], [r.request, days[0].starts, false, days, 2]);

    w.tick(HOUR + MIN);
    await s.beat();
    assert.equal((await people(s)).find((p) => p.email === emailOf('sam')).next.running, true);
    s.id = must(await s.start('sam', { laptops: [a] })).session;
    await s.beat();
    must(await w.call('ada', 'DELETE', `/api/labs/${place}/people/${encodeURIComponent(emailOf('sam'))}`));
    assert.equal(w.data('LabLive')[0].state, 'ended');
    assert.equal(w.data('LabBooking').filter((x) => x.state === 'held').length, 0);
    assert.equal((await lab('sam')).role, '');
    assert.deepEqual((await people(s)).map((p) => p.role), ['owner']);
    assert.deepEqual(codes(await w.call('ada', 'DELETE', `/api/labs/${place}/people/${encodeURIComponent(emailOf('sam'))}`)), [404, 'not_found']);
  } finally { await w.close(); }
});

test('People adds admins only; asked ones and admins are made and unmade by the owner', async () => {
  const s = await studio();
  const { w, place } = s;
  try {
    const post = (who, body) => w.call(who, 'POST', `/api/labs/${place}/people`, body);
    const patch = (name, body) => w.call('ada', 'PATCH', `/api/labs/${place}/people/${encodeURIComponent(emailOf(name))}`, body);
    const r = await post('ada', { email: emailOf('sam'), role: 'host' });
    assert.deepEqual([r.status, r.body.error], [400, 'Hosts are not added. Schedule a time for them, or they ask for one.']);
    w.mails.length = 0;
    assert.equal(must(await post('ada', { email: emailOf('grace'), role: 'admin' })).person.offered, 'admin');
    assert.equal(w.mails.length, 1);
    assert.equal(await may(s, 'grace', s.ids[0]), false, 'asked is not yet an admin');
    assert.deepEqual(codes(await post('ada', { email: emailOf('grace'), role: 'admin' })), [409, 'already']);
    must(await w.call('grace', 'POST', `/api/labs/${place}/accept`, {}));
    assert.equal(await may(s, 'grace', s.ids[0]), true);
    assert.equal((await post('grace', { email: emailOf('lin'), role: 'admin' })).status, 403);
    assert.deepEqual(codes(await patch('grace', { laptops: [] })), [400, 'bad_request']);
    assert.equal(must(await patch('grace', { role: 'host' })).person.role, '');
    assert.equal(await may(s, 'grace', s.ids[0]), false);
    assert.ok(!row(s, 'grace'));

    must(await post('ada', { email: emailOf('lin'), role: 'admin' }));
    must(await w.call('lin', 'POST', `/api/labs/${place}/refuse`, {}));
    assert.ok(!row(s, 'lin'));
    assert.deepEqual((await people(s)).map((p) => p.role), ['owner']);
  } finally { await w.close(); }
});

test('removing a laptop takes its bookings, and with them the right; their other laptop stays', async () => {
  const s = await studio({ laptops: 2 });
  try {
    const [a, b] = s.ids;
    await schedule(s, 'sam', [a], [slot(s.w, 1, 3)]);
    await schedule(s, 'lin', [a, b], [slot(s.w, 24, 3)]);
    must(await s.w.call('ada', 'DELETE', `/api/labs/${s.place}/laptops/${a}`));
    assert.deepEqual((await people(s)).map((p) => p.email.split('@')[0]), ['ada', 'lin']);
    s.w.tick(25 * HOUR);
    assert.deepEqual([await may(s, 'sam', b), await may(s, 'lin', b)], [false, true]);
  } finally { await s.w.close(); }
});
