'use strict';
// The pages' routes of /api/labs (docs/specs/lab-admin.md LA2 to LA4): who may do what, asking and approving, roles, and history.
const test = require('node:test');
const assert = require('node:assert/strict');
const { world, laptop, lab, joined, slot, must, emailOf, HOUR, DAY } = require('./helpers-labs');

const status = async (p) => { const r = await p; return [r.status, r.body && r.body.code]; };
const who = async (w, place, as = 'ada') => Object.fromEntries(must(await w.call(as, 'GET', `/api/labs/${place}/people`)).people.map((p) => [p.email.split('@')[0], p]));
const add = (w, place, name, more = {}, as = 'ada') => w.call(as, 'POST', `/api/labs/${place}/people`, { email: emailOf(name), role: 'host', ...more });
const patch = (w, place, name, body, as = 'ada') => w.call(as, 'PATCH', `/api/labs/${place}/people/${encodeURIComponent(emailOf(name))}`, body);

test('who gets in: signed in, of the company, and by role', async () => {
  const w = await world();
  try {
    assert.deepEqual(await status(w.call('', 'GET', '/api/labs')), [401, 'signed_out']);
    const refused = await w.call('out', 'GET', '/api/labs');
    assert.deepEqual([refused.status, refused.body.code, refused.body.domains], [403, 'labs_domain', ['example.com']]);
    assert.deepEqual(await status(w.call('out', 'POST', '/api/labs', { name: 'x' })), [403, 'labs_domain']);
    assert.deepEqual(await status(w.call('ada', 'POST', '/api/labs', { name: 'x' }, {})), [403, 'forbidden']);
    assert.equal(w.data('LabPlace').length, 0);
    assert.deepEqual(must(await w.call('ada', 'GET', '/api/labs')).labs, []);
    assert.deepEqual(await status(w.call('ada', 'POST', '/api/labs', { name: '  ' })), [400, 'bad_request']);

    const place = await lab(w), l = await joined(w, place, 'Desk');
    const seen = must(await w.call('grace', 'GET', '/api/labs')).labs[0];
    assert.deepEqual([seen.role, seen.until, seen.laptops[0].allowed], ['', 0, false]);
    assert.deepEqual(Object.keys(seen.laptops[0]).sort(), ['allowed', 'freeAt', 'kind', 'laptop', 'name', 'state']);
    const admin = [['GET', 'requests'], ['POST', `requests/${'a'.repeat(32)}/approve`], ['GET', 'calendar?from=1'], ['GET', 'laptops'], ['POST', 'laptops/claim'],
      ['PATCH', `laptops/${l.id}`], ['DELETE', `laptops/${l.id}`], ['POST', `laptops/${l.id}/free`], ['GET', 'people'], ['POST', 'people'],
      ['PATCH', 'people/ada%40example.com'], ['DELETE', 'people/ada%40example.com'], ['GET', 'history'], ['PATCH', ''], ['DELETE', '']];
    must(await add(w, place, 'lin'));
    for (const as of ['grace', 'lin']) {
      for (const [method, path] of admin) assert.deepEqual(await status(w.call(as, method, `/api/labs/${place}/${path}`, method === 'GET' ? undefined : {})), [404, 'not_found'], as + ' ' + method + ' ' + path);
    }
    assert.equal((await w.call('ada', 'GET', `/api/labs/${'0'.repeat(32)}/people`)).status, 404);
    assert.equal((await w.call('ada', 'GET', '/api/labs/x\'%20OR%201/people')).status, 404);
  } finally { await w.close(); }
});

test('rename and delete are the owner’s; a deleted lab is not there', async () => {
  const w = await world();
  try {
    const place = await lab(w);
    must(await add(w, place, 'grace', { role: 'admin' }));
    must(await w.call('grace', 'POST', `/api/labs/${place}/accept`, {}));
    assert.deepEqual(await status(w.call('grace', 'PATCH', `/api/labs/${place}`, { name: 'x' })), [403, 'owner_only']);
    assert.deepEqual(await status(w.call('grace', 'DELETE', `/api/labs/${place}`, { name: 'Design lab' })), [403, 'owner_only']);
    must(await w.call('ada', 'PATCH', `/api/labs/${place}`, { name: 'UX lab' }));
    assert.deepEqual(await status(w.call('ada', 'DELETE', `/api/labs/${place}`, { name: 'Design lab' })), [409, 'name_mismatch']);
    must(await w.call('ada', 'DELETE', `/api/labs/${place}`, { name: 'UX lab' }));
    assert.deepEqual(must(await w.call('ada', 'GET', '/api/labs')).labs, []);
    for (const path of ['people', 'mine', 'history']) assert.equal((await w.call('ada', 'GET', `/api/labs/${place}/${path}`)).status, 404, path);
    assert.equal((await w.call('grace', 'POST', `/api/labs/${place}/leave`, {})).status, 404);
  } finally { await w.close(); }
});

test('asking, approving some, other times, declining, cancelling; approval makes a host until the last booking ends', async () => {
  const w = await world();
  try {
    const place = await lab(w), a = await joined(w, place, 'A'), b = await joined(w, place, 'B');
    const at = `/api/labs/${place}`;
    const days = [slot(w, 1, 2), slot(w, 25, 2)];
    const asked = must(await w.call('lin', 'POST', at + '/requests', { laptops: [a.id, b.id], days, about: 'Sign-up form' }));
    assert.deepEqual([asked.state, asked.rows.length, asked.mail], ['asked', 4, 'sent']);
    assert.deepEqual(w.mails.map((m) => m.to), ['ada@example.com']);
    assert.equal(must(await w.call('lin', 'GET', '/api/labs')).labs[0].laptops[0].state, 'free', 'a waiting request holds nothing');

    const waiting = must(await w.call('ada', 'GET', at + '/requests')).requests;
    assert.deepEqual([waiting.length, waiting[0].email, waiting[0].about, waiting[0].rows.length, waiting[0].rows[0].taken], [1, 'lin@example.com', 'Sign-up form', 4, false]);
    const some = must(await w.call('ada', 'POST', `${at}/requests/${asked.request}/approve`, { laptops: [a.id], tz: 'Europe/London' }));
    assert.deepEqual([some.held.map((h) => h.laptop), some.held[0].rows.length, some.notHeld, some.mail], [[a.id], 2, [], 'sent']);
    let lin = (await who(w, place)).lin;
    assert.deepEqual([lin.role, lin.laptops, lin.until, lin.signedIn], ['host', [a.id], days[1].ends, true]);
    const made = { ...w.data('LabMember').find((m) => m.email === 'lin@example.com') };

    // The other laptop, on other days: the asked rows give way to them.
    const other = [slot(w, 49, 1)];
    const moved = must(await w.call('ada', 'POST', `${at}/requests/${asked.request}/approve`, { days: other }));
    assert.deepEqual([moved.held[0].laptop, moved.held[0].rows.length], [b.id, 1]);
    assert.deepEqual(w.data('LabMember').find((m) => m.email === 'lin@example.com'), made, 'the row an earlier approval made is live: left alone');
    const mine = must(await w.call('lin', 'GET', at + '/mine')).requests;
    assert.deepEqual(mine[0].rows.map((r) => r.state), ['held', 'held', 'held']);
    assert.equal((await w.call('ada', 'POST', `${at}/requests/${asked.request}/approve`, {})).status, 404, 'nothing waits');

    // A time that is taken: the answer says which laptop, and it stays waiting.
    const clash = must(await w.call('sam', 'POST', at + '/requests', { laptops: [a.id, b.id], days: [days[0]] }));
    assert.equal(must(await w.call('ada', 'GET', at + '/requests')).requests[0].rows.find((r) => r.laptop === a.id).taken, true);
    const half = must(await w.call('ada', 'POST', `${at}/requests/${clash.request}/approve`, {}));
    assert.deepEqual([half.held.map((h) => h.laptop), half.notHeld], [[b.id], [{ laptop: a.id, taken: [days[0]] }]]);
    assert.match(w.mails.at(-1).subject, /^Part of your request/);
    must(await w.call('ada', 'POST', `${at}/requests/${clash.request}/decline`, {}));
    assert.deepEqual(must(await w.call('sam', 'GET', at + '/mine')).requests[0].rows.map((r) => r.state).sort(), ['declined', 'held']);

    const week = must(await w.call('ada', 'GET', `${at}/calendar?from=${w.clock.now - HOUR}`));
    assert.deepEqual([week.bookings.length, week.bookings.every((x) => x.state === 'held'), week.to - week.from], [4, true, 7 * DAY]);

    must(await w.call('lin', 'DELETE', `${at}/requests/${asked.request}`, {}));
    assert.deepEqual(must(await w.call('lin', 'GET', at + '/mine')).requests, []);
    assert.equal((await w.call('sam', 'DELETE', `${at}/requests/${asked.request}`, {})).status, 404, 'not theirs');
  } finally { await w.close(); }
});

// Lin's laptops by name, as the list says they may be used.
const usable = async (w, as) => must(await w.call(as, 'GET', '/api/labs')).labs[0].laptops.filter((l) => l.allowed).map((l) => l.name);
const rowOf = (w, name) => ({ ...w.data('LabMember').find((m) => m.email === emailOf(name)) });

test('approval never widens or extends a live row: the held booking is the right, while it runs', async () => {
  const w = await world();
  try {
    const place = await lab(w), a = await joined(w, place, 'A'), b = await joined(w, place, 'B'), at = `/api/labs/${place}`;
    const approved = async (name, id, from) => {
      const r = must(await w.call(name, 'POST', at + '/requests', { laptops: [id], days: [slot(w, from)] }));
      assert.equal(r.state, 'asked');
      must(await w.call('ada', 'POST', `${at}/requests/${r.request}/approve`, {}));
    };
    // An end date and one laptop; no end date and one laptop; an end date and every laptop.
    must(await add(w, place, 'lin', { until: w.clock.now + 30 * DAY, laptops: [a.id] }));
    must(await add(w, place, 'sam', { laptops: [a.id] }));
    must(await add(w, place, 'grace', { until: w.clock.now + DAY }));
    for (const n of ['lin', 'sam', 'grace']) await usable(w, n);   // signed in once: the account id is filled in (LA2)
    const before = ['lin', 'sam', 'grace'].map((n) => rowOf(w, n));
    await approved('lin', b.id, 2);
    await approved('sam', b.id, 4);
    await approved('grace', a.id, 48);
    assert.deepEqual(['lin', 'sam', 'grace'].map((n) => rowOf(w, n)), before, 'no row changed');

    assert.deepEqual(await usable(w, 'lin'), ['A'], 'the booking has not started');
    w.tick(2 * HOUR + 1000);
    assert.deepEqual([await usable(w, 'lin'), await usable(w, 'sam')], [['A', 'B'], ['A']], 'a booking running now counts by itself');
    w.tick(HOUR);
    assert.deepEqual(await usable(w, 'lin'), ['A']);
    w.tick(45 * HOUR);
    assert.deepEqual([await usable(w, 'grace'), must(await w.call('grace', 'GET', '/api/labs')).labs[0].role], [['A'], ''], 'the role ended, the approved booking has not');
  } finally { await w.close(); }
});

test('narrowing a row takes only what the row gave: an approved booking beyond it stands', async () => {
  const w = await world();
  try {
    const place = await lab(w), a = await joined(w, place, 'A'), b = await joined(w, place, 'B'), at = `/api/labs/${place}`;
    must(await add(w, place, 'lin', { until: w.clock.now + 30 * DAY, laptops: [a.id] }));
    const r = must(await w.call('lin', 'POST', at + '/requests', { laptops: [b.id], days: [slot(w, 2)] }));
    must(await w.call('ada', 'POST', `${at}/requests/${r.request}/approve`, {}));
    must(await patch(w, place, 'lin', { until: w.clock.now + 60 * DAY }));
    assert.deepEqual(w.data('LabBooking').map((x) => x.state), ['held']);
  } finally { await w.close(); }
});

test('no live row: a host of exactly the approved laptops until the last booking ends, never an admin again', async () => {
  const w = await world();
  try {
    const place = await lab(w), a = await joined(w, place, 'A'), at = `/api/labs/${place}`;
    await joined(w, place, 'B');
    must(await add(w, place, 'grace'));
    const old = w.data('LabMember').find((m) => m.email === 'grace@example.com');
    Object.assign(old, { role: 'admin', until_ms: w.clock.now - 1, laptops: '[]' });
    assert.equal((await w.call('grace', 'GET', at + '/people')).status, 404);
    const day = slot(w, 5);
    for (const name of ['grace', 'lin']) {
      const r = must(await w.call(name, 'POST', at + '/requests', { laptops: [a.id], days: [name === 'lin' ? slot(w, 7) : day] }));
      must(await w.call('ada', 'POST', `${at}/requests/${r.request}/approve`, {}));
    }
    const people = await who(w, place);
    assert.deepEqual([people.grace.role, people.grace.laptops, people.grace.until], ['host', [a.id], day.ends]);
    assert.deepEqual([people.lin.role, people.lin.laptops, people.lin.until], ['host', [a.id], slot(w, 7).ends]);
    assert.equal((await w.call('grace', 'GET', at + '/people')).status, 404);
  } finally { await w.close(); }
});

test('at most three open labs a person', async () => {
  const w = await world();
  try {
    const first = await lab(w, 'One');
    await lab(w, 'Two');
    const both = await Promise.all(['Three', 'Four'].map((name) => w.call('ada', 'POST', '/api/labs', { name })));
    assert.deepEqual(both.map((r) => r.status).sort(), [200, 429]);
    const full = await w.call('ada', 'POST', '/api/labs', { name: 'Five' });
    assert.deepEqual([full.body.code, /already have 3 labs/.test(full.body.error)], ['too_many', true]);
    must(await w.call('grace', 'POST', '/api/labs', { name: 'Hers' }));
    must(await w.call('ada', 'DELETE', `/api/labs/${first}`, { name: 'One' }));
    must(await w.call('ada', 'POST', '/api/labs', { name: 'Five' }));
  } finally { await w.close(); }
});

test('a host with no end date books at once, within their laptops, all or nothing', async () => {
  const w = await world();
  try {
    const place = await lab(w), a = await joined(w, place, 'A'), b = await joined(w, place, 'B'), at = `/api/labs/${place}`;
    must(await add(w, place, 'lin', { laptops: [a.id] }));
    must(await add(w, place, 'sam'));
    must(await add(w, place, 'grace', { until: w.clock.now + 30 * DAY }));
    const ask = (name, ids, from) => w.call(name, 'POST', at + '/requests', { laptops: ids, days: [slot(w, from, 2)] });
    assert.equal(must(await ask('lin', [a.id], 1)).state, 'held');
    assert.equal(must(await ask('lin', [a.id, b.id], 10)).state, 'asked', 'one of them is not theirs');
    assert.equal(must(await ask('grace', [b.id], 20)).state, 'asked', 'access with an end date asks');
    const clash = await ask('sam', [b.id, a.id], 2);
    assert.deepEqual([clash.status, clash.body.code, clash.body.taken.map((t) => t.laptop)], [409, 'taken', [a.id]]);
    assert.equal(w.data('LabBooking').filter((x) => x.email === 'sam@example.com').length, 0, 'nothing is left of it');
    assert.equal(must(await w.call('sam', 'GET', '/api/labs')).labs[0].laptops.find((l) => l.name === 'A').state, 'free');
  } finally { await w.close(); }
});

test('what a request may be', async () => {
  const w = await world();
  try {
    const place = await lab(w), a = await joined(w, place, 'A'), at = `/api/labs/${place}/requests`;
    const day = slot(w, 1);
    const bad = [
      { laptops: [], days: [day] }, { laptops: ['x'], days: [day] }, { laptops: [a.id] }, { laptops: [a.id], days: [] },
      { laptops: [a.id], days: [{ starts: day.ends, ends: day.starts }] }, { laptops: [a.id], days: [{ starts: day.starts, ends: day.starts + DAY + 1 }] },
      { laptops: [a.id], days: [day, day] }, { laptops: [a.id], days: [slot(w, -3)] }, { laptops: [a.id], days: [slot(w, 400 * 24)] },
      { laptops: [a.id], days: Array.from({ length: 32 }, (_, i) => slot(w, 1 + i * 24)) },
      { laptops: Array.from({ length: 21 }, (_, i) => String(i).padStart(32, '0')), days: [day] },
      { laptops: [a.id], days: [day], about: 'x'.repeat(1001) },
    ];
    for (const body of bad) assert.deepEqual(await status(w.call('lin', 'POST', at, body)), [400, 'bad_request'], JSON.stringify(body).slice(0, 80));
    assert.equal((await w.call('lin', 'POST', at, { laptops: ['a'.repeat(32)], days: [day] })).status, 404);
    assert.equal((await w.call('lin', 'POST', at, { laptops: [a.id], days: [day], about: 'x'.repeat(30000) })).status, 400, 'body size');
    for (let i = 0; i < 10; i++) must(await w.call('lin', 'POST', at, { laptops: [a.id], days: [slot(w, 1 + i)] }));
    assert.deepEqual(await status(w.call('lin', 'POST', at, { laptops: [a.id], days: [day] })), [429, 'too_many']);
    let last;
    for (let i = 0; i < 61; i++) last = await w.call('sam', 'POST', at, {});
    assert.deepEqual([last.status, last.body.code], [429, 'slow_down']);
  } finally { await w.close(); }
});

test('roles: only the owner makes admins and owners, offers wait for a yes, and ownership moves in one step', async () => {
  const w = await world();
  try {
    const place = await lab(w), at = `/api/labs/${place}`;
    assert.deepEqual(await status(add(w, place, 'out')), [400, 'bad_request'], 'outside the domain');
    must(await add(w, place, 'grace', { role: 'admin' }));
    assert.deepEqual(await status(add(w, place, 'grace')), [409, 'already']);
    let offers = must(await w.call('grace', 'GET', '/api/labs')).offers;
    assert.deepEqual(offers, [{ place, name: 'Design lab', role: 'admin', by: 'ada@example.com' }]);
    assert.equal((await w.call('grace', 'GET', at + '/people')).status, 404, 'not before the yes');
    assert.deepEqual(must(await w.call('grace', 'POST', at + '/accept', {})), { role: 'admin' });
    must(await add(w, place, 'lin', {}, 'grace'));

    // An admin raises nobody, themselves included, and leaves other admins alone.
    assert.deepEqual(await status(add(w, place, 'sam', { role: 'admin' }, 'grace')), [403, 'owner_only']);
    for (const [name, role] of [['lin', 'admin'], ['lin', 'owner'], ['grace', 'owner'], ['grace', 'admin'], ['grace', 'host']]) assert.deepEqual(await status(patch(w, place, name, { role }, 'grace')), [403, 'owner_only'], name + ' ' + role);
    assert.deepEqual(await status(w.call('grace', 'DELETE', at + '/people/grace%40example.com', {})), [403, 'owner_only']);
    // Nobody touches the owner.
    for (const as of ['ada', 'grace']) {
      assert.deepEqual(await status(patch(w, place, 'ada', { role: 'host' }, as)), [409, 'owner']);
      assert.deepEqual(await status(w.call(as, 'DELETE', at + '/people/ada%40example.com', {})), [409, 'owner']);
    }
    assert.deepEqual(await status(w.call('ada', 'POST', at + '/leave', {})), [409, 'owner']);
    assert.deepEqual(await status(w.call('ada', 'POST', at + '/accept', {})), [404, 'not_found']);
    assert.deepEqual(await status(patch(w, place, 'lin', { role: 'owner' })), [409, 'not_admin']);

    must(await patch(w, place, 'lin', { role: 'admin' }));
    assert.equal((await who(w, place)).lin.offered, 'admin');
    must(await patch(w, place, 'lin', { role: 'host' }));
    assert.equal((await w.call('lin', 'POST', at + '/accept', {})).status, 404, 'the offer was taken back');

    must(await patch(w, place, 'grace', { role: 'owner' }));
    assert.equal(w.data('LabPlace')[0].owner_id, '1', 'not before the yes');
    must(await w.call('grace', 'POST', at + '/accept', {}));
    const people = await who(w, place, 'grace');
    assert.deepEqual([people.grace.role, people.ada.role, Object.values(people).filter((p) => p.role === 'owner').length], ['owner', 'admin', 1]);
    assert.deepEqual(await status(w.call('ada', 'PATCH', at, { name: 'x' })), [403, 'owner_only']);
    must(await w.call('ada', 'POST', at + '/leave', {}));
    assert.equal((await w.call('ada', 'GET', at + '/people')).status, 404);
  } finally { await w.close(); }
});

test('removing a person, ending or narrowing access: their bookings go and they are not in the lab', async () => {
  const w = await world();
  try {
    const place = await lab(w), a = await joined(w, place, 'A'), b = await joined(w, place, 'B'), at = `/api/labs/${place}`;
    const state = () => w.data('LabBooking').map((x) => x.state).sort();
    must(await add(w, place, 'lin'));
    for (const [id, from] of [[a.id, 1], [b.id, 1], [a.id, 100]]) must(await w.call('lin', 'POST', at + '/requests', { laptops: [id], days: [slot(w, from)] }));
    must(await patch(w, place, 'lin', { laptops: [a.id] }));
    assert.deepEqual(state(), ['cancelled', 'held', 'held']);
    must(await patch(w, place, 'lin', { until: w.clock.now + 50 * HOUR }));
    assert.deepEqual(state(), ['cancelled', 'cancelled', 'held']);
    w.tick(51 * HOUR);
    assert.equal(must(await w.call('lin', 'GET', '/api/labs')).labs[0].role, '', 'ended');
    assert.deepEqual([(await who(w, place)).lin.active], [false]);
    must(await add(w, place, 'lin'));
    must(await w.call('lin', 'POST', at + '/requests', { laptops: [a.id], days: [slot(w, 1)] }));
    must(await w.call('ada', 'DELETE', at + '/people/lin%40example.com', {}));
    assert.equal(state().includes('held') && w.data('LabBooking').some((x) => x.state === 'held' && x.ends_ms > w.clock.now), false);
    assert.equal(must(await w.call('lin', 'GET', '/api/labs')).labs[0].role, '');
    assert.equal((await w.call('lin', 'POST', at + '/leave', {})).status, 404);
  } finally { await w.close(); }
});

test('free up ends the booking running now and tells the person', async () => {
  const w = await world();
  try {
    const place = await lab(w), a = await joined(w, place, 'A'), at = `/api/labs/${place}`;
    must(await add(w, place, 'lin'));
    must(await w.call('lin', 'POST', at + '/requests', { laptops: [a.id], days: [slot(w, 0, 2)] }));
    must(await a.call('here', { laptop: a.id }));
    const l = must(await w.call('ada', 'GET', at + '/laptops')).laptops[0];
    assert.deepEqual([l.state, l.now.email, l.freeAt], ['in_use', 'lin@example.com', w.clock.now + 2 * HOUR]);
    w.tick(60000);
    must(await a.call('here', { laptop: a.id }));
    assert.equal(must(await w.call('ada', 'POST', `${at}/laptops/${a.id}/free`, {})).mail, 'sent');
    assert.equal(must(await w.call('ada', 'GET', at + '/laptops')).laptops[0].state, 'free');
    assert.deepEqual(await status(w.call('ada', 'POST', `${at}/laptops/${a.id}/free`, {})), [409, 'not_in_use']);
  } finally { await w.close(); }
});

test('an owner or admin cancels one approved booking that has not started; hosts only their own', async () => {
  const w = await world();
  try {
    const place = await lab(w), a = await joined(w, place, 'A'), at = `/api/labs/${place}`;
    must(await add(w, place, 'lin'));
    must(await add(w, place, 'sam'));
    must(await add(w, place, 'grace', { role: 'admin' }));
    must(await w.call('grace', 'POST', at + '/accept', {}));
    const made = must(await w.call('lin', 'POST', at + '/requests', { laptops: [a.id], days: [slot(w, 0, 1), slot(w, 24), slot(w, 48), slot(w, 72)] }));
    const [running, one, two, three] = made.rows.map((r) => r.booking);
    const cancel = (as, booking, request = made.request, path = at) => w.call(as, 'DELETE', `${path}/requests/${request}`, booking === undefined ? {} : { booking });
    const stateOf = (id) => w.data('LabBooking').find((x) => x.booking === id).state;
    const none = await cancel('ada', 'f'.repeat(32));
    assert.deepEqual([none.status, none.body.code], [404, 'not_found']);
    const same = async (p) => { const r = await p; assert.deepEqual([r.status, r.body], [none.status, none.body]); };

    await same(cancel('sam', one));                       // another host
    await same(cancel('ada', undefined));                 // somebody else's without saying which booking
    // The owner of another lab: under their own lab, and under this one.
    const other = must(await w.call('sam', 'POST', '/api/labs', { name: 'Other' })).place;
    await same(cancel('sam', one, made.request, `/api/labs/${other}`));
    await same(cancel('sam', one));
    assert.equal(stateOf(one), 'held');
    assert.deepEqual(await status(cancel('ada', 'nonsense')), [400, 'bad_request']);
    assert.deepEqual(await status(cancel('grace', running)), [409, 'running']);
    assert.equal(stateOf(running), 'held');

    w.mails.length = 0;
    assert.deepEqual(must(await cancel('grace', one)), { ok: true, mail: 'sent' });
    assert.deepEqual([stateOf(one), stateOf(two), w.mails.map((m) => m.to)], ['cancelled', 'held', ['lin@example.com']]);
    assert.match(w.mails[0].subject, /was cancelled$/);
    const item = must(await w.call('ada', 'GET', at + '/history')).items[0];
    assert.deepEqual([item.what, item.who, item.about.person, item.about.laptops], ['cancelled', 'grace@example.com', 'lin@example.com', ['A']]);
    await same(cancel('grace', one));                     // already cancelled
    w.data('LabBooking').find((x) => x.booking === two).state = 'declined';
    await same(cancel('ada', two));

    // Their own: one row of it, the running one too, and no mail.
    assert.deepEqual(must(await cancel('lin', running)), { ok: true });
    assert.deepEqual([stateOf(running), stateOf(three)], ['cancelled', 'held']);
    assert.deepEqual(must(await cancel('ada', three)), { ok: true, mail: 'sent' }, 'the owner too');
    await same(cancel('lin', undefined));
  } finally { await w.close(); }
});

test('a mail that fails never fails the action', async () => {
  const w = await world();
  try {
    const place = await lab(w);
    w.mails.down = true;
    const r = must(await add(w, place, 'lin'));
    assert.equal(r.mail, 'not_sent');
    assert.equal((await who(w, place)).lin.role, 'host');
  } finally { await w.close(); }
});

for (const ordered of [true, false]) {
  test(`history: newest first, in pages, without what is being tested (${ordered ? 'ordered read' : 'sorted here'})`, async () => {
    const w = await world({ ordered });
    try {
      const place = await lab(w), a = await joined(w, place, 'A'), at = `/api/labs/${place}`;
      must(await w.call('lin', 'POST', at + '/requests', { laptops: [a.id], days: [slot(w, 1)], about: 'SECRET PLAN' }));
      for (let i = 0; i < 55; i++) { if (i % 50 === 0) w.tick(); must(await w.call('ada', 'PATCH', at, { name: 'Lab ' + i })); }
      const one = must(await w.call('ada', 'GET', at + '/history'));
      assert.deepEqual([one.items.length, one.items[0].about.lab, one.items[0].who, one.items[0].what], [50, 'Lab 54', 'ada@example.com', 'lab_renamed']);
      const two = must(await w.call('ada', 'GET', `${at}/history?before=${one.next}`));
      assert.equal(two.next, undefined);
      const all = [...one.items, ...two.items];
      assert.deepEqual(all.map((i) => i.at), all.map((i) => i.at).sort((x, y) => y - x));
      assert.deepEqual(all.slice(-4).map((i) => i.what).reverse(), ['lab_created', 'laptop_claimed', 'laptop_added', 'asked']);
      assert.ok(!JSON.stringify(all).includes('SECRET PLAN'));
    } finally { await w.close(); }
  });
}

test('no answer carries a key or a code hash, and nothing personal is logged', async () => {
  const lines = [], real = { log: console.log, warn: console.warn, error: console.error };
  for (const k of Object.keys(real)) console[k] = (...a) => lines.push(a.join(' '));
  const w = await world();
  try {
    const place = await lab(w), l = laptop(w), answers = [];
    const code = must(await l.join()).code;
    for (const [method, path, body] of [['POST', 'laptops/claim', { code }], ['GET', 'laptops']]) answers.push(await w.call('ada', method, `/api/labs/${place}/${path}`, body));
    must(await l.call('confirm', { fingerprint: l.fingerprint, yes: true }));
    for (const path of ['laptops', 'people', 'history']) answers.push(await w.call('ada', 'GET', `/api/labs/${place}/${path}`));
    answers.push(await w.call('ada', 'GET', '/api/labs'));
    const said = answers.map((r) => r.text).join('');
    for (const secret of [l.key, l.fingerprint, w.data('LabJoin')[0].code_hash, 'public_key', 'code_hash']) assert.ok(!said.includes(secret), secret.slice(0, 20));
    // A store that fails, quoting a value.
    w.fake.zcql.executeZCQLQuery = async () => { throw new Error('boom lin@example.com ' + code); };
    assert.equal((await w.call('ada', 'GET', '/api/labs')).status, 503);
    assert.equal((await l.call('joined', { fingerprint: l.fingerprint })).status, 503);
  } finally { Object.assign(console, real); await w.close(); }
  const log = lines.join('\n');
  assert.ok(lines.length, 'the failures are logged');
  for (const secret of ['example.com', 'Lins', 'boom']) assert.ok(!log.includes(secret), secret + ' in ' + log);
});

test('the tables are written under names the Data Store does not reserve', async () => {
  const w = await world();
  try {
    const place = await lab(w), a = await joined(w, place, 'A');
    must(await w.call('lin', 'POST', `/api/labs/${place}/requests`, { laptops: [a.id], days: [slot(w, 1)] }));
    for (const table of ['LabMember', 'LabLaptop', 'LabBooking', 'LabHistory', 'LabJoin']) {
      for (const row of w.data(table)) for (const k of ['until', 'at', 'what', 'request', 'os', 'starts', 'ends']) assert.ok(!(k in row), table + '.' + k);
    }
    assert.deepEqual([w.data('LabBooking')[0].request_id.length, w.data('LabLaptop')[0].os_name, w.data('LabHistory')[0].action], [32, 'Windows 11', 'lab_created']);
  } finally { await w.close(); }
});

test('a table that is not made: memory in Development, 503 in Production', async () => {
  const w = await world({ missing: ['LabPlace', 'LabMember', 'LabLaptop', 'LabBooking', 'LabHistory', 'LabJoin'] });
  const real = console.error; console.error = () => {};
  try {
    const place = await lab(w), l = await joined(w, place, 'A');
    must(await w.call('ada', 'POST', `/api/labs/${place}/requests`, { laptops: [l.id], days: [slot(w, 1)] }));
    assert.equal(must(await w.call('ada', 'GET', `/api/labs/${place}/history`)).items.length, 4);
    const prod = { 'x-greenroom': '1', 'x-zc-environment': 'Production' };
    for (const [method, path, body] of [['GET', '/api/labs'], ['POST', '/api/labs', { name: 'x' }]]) {
      const r = await w.call('ada', method, path, body, prod);
      assert.deepEqual([r.status, r.body.code], [503, 'not_ready'], method);
    }
    const sent = l.sign('here', { laptop: l.id });
    assert.equal((await w.send('POST', sent.path, { ...sent.headers, 'x-zc-environment': 'Production' }, sent.text)).status, 503, 'never "removed"');
  } finally { console.error = real; await w.close(); }
});
