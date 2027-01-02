'use strict';
// Live sessions (docs/specs/lab-crew.md CR11 to CR35; API-live.md): starting, crew, control, talk, recording, notes and chat.
const test = require('node:test');
const assert = require('node:assert/strict');
const crypto = require('node:crypto');
const { studio, here, opened, must, emailOf, HEALTH } = require('./helpers-live');

const codes = (r) => [r.status, r.body.code];

test('starting: laptops I may use now, connected and able; all or none', async () => {
  const s = await studio({ laptops: 2 });
  const { w, place } = s;
  try {
    const startable = async (who) => must(await w.call(who, 'GET', `${s.L}/laptops?place=${place}`)).laptops;
    assert.deepEqual((await startable('ada')).map((l) => [l.name, l.ready, l.why]), [['Lab-01', true, ''], ['Lab-02', true, '']]);
    assert.deepEqual(await startable('lin'), [], 'no role and no booking');
    assert.deepEqual(codes(await s.start('lin')), [409, 'no_access']);
    // A booking makes one theirs, and takes it from the owner for as long as it runs.
    for (const [who, laptop] of [['lin', s.ids[0]], ['sam', s.ids[1]]]) {
      must(await w.call('ada', 'POST', `/api/labs/${place}/schedule`, { email: emailOf(who), laptops: [laptop], days: [{ starts: w.clock.now, ends: w.clock.now + 3600000 }] }));
    }
    assert.deepEqual((await startable('lin')).map((l) => [l.name, l.until]), [['Lab-01', w.clock.now + 3600000]]);
    assert.deepEqual((await startable('sam')).map((l) => l.name), ['Lab-02']);
    assert.deepEqual(codes(await s.start('ada')), [409, 'no_access']);
    const no = await s.start('sam');
    assert.deepEqual([no.status, no.body.laptops], [409, [s.ids[0]]]);
    assert.equal(w.data('LabLiveSlot').filter((r) => r.slot.startsWith('l:')).length, 0, 'nothing is held after a refusal');

    must(await here(s.laptops[1], { live: undefined }));
    assert.deepEqual(codes(await s.start('sam', { laptops: [s.ids[1]] })), [409, 'old_agent']);
    w.tick(4 * 60000);
    assert.deepEqual(codes(await s.start('sam', { laptops: [s.ids[1]] })), [409, 'offline']);
    for (const bad of [{ name: '' }, { website: 'javascript:alert(1)' }, { website: 'https://a:b@example.com' }, { laptops: [] }, { crew: [{ email: 'x@elsewhere.org', role: 'operator' }] }, { crew: [{ email: emailOf('lin'), role: 'host' }] }]) {
      assert.equal((await s.start('sam', bad)).status, 400, JSON.stringify(bad));
    }
  } finally { await w.close(); }
});

test('a start too long for the log is refused, and leaves no session and no held laptop', async () => {
  const s = await studio({ laptops: 4 });
  const { w } = s;
  try {
    // Nothing a page can send is that long now: a laptop's own record stands in for it.
    const laptop = w.data('LabLaptop')[0], was = laptop.name;
    laptop.name = '"'.repeat(5000);
    const no = await s.start('ada');
    assert.deepEqual([no.status, no.body.error], [400, 'That is too long.'], 'refused by the log, not by an earlier check');
    assert.equal(w.data('LabLive').length, 0);
    assert.equal(w.data('LabLiveSlot').filter((r) => r.slot.startsWith('l:')).length, 0);
    laptop.name = was;
    assert.equal((await s.start('ada')).status, 200, 'the laptop is free for the next try');
  } finally { await w.close(); }
});

test('a started session: the view by role, the invitation mail, and one session a laptop', async () => {
  const s = await studio({ admins: ['sam'] });
  const { w } = s;
  try {
    const id = await s.begin();
    assert.equal(w.mails.filter((m) => /invited you to a session/.test(m.subject)).length, 2);
    assert.match(w.mails.at(-1).text, new RegExp(`/live/\\?id=${id}`));
    const host = await s.state('ada');
    assert.deepEqual([host.name, host.website, host.you.role, host.knocks], ['Checkout test', 'https://shop.example.com/', 'host', []]);
    assert.deepEqual(host.crew.map((c) => [c.email.split('@')[0], c.role, c.here]), [['ada', 'host', true], ['grace', 'operator', true], ['lin', 'moderator', true]]);
    assert.deepEqual(host.laptops.map((l) => [l.name, l.tester, l.rec.state, l.connected]), [['Lab-01', 'Tester 1', 'off', true]]);
    const lin = await s.state('lin');
    assert.deepEqual([lin.you.role, 'knocks' in lin, lin.you.mayTakeOver], ['moderator', false, false]);
    assert.deepEqual(codes(await s.start('sam')), [409, 'busy']);
    assert.equal(must(await w.call('grace', 'GET', '/api/labs')).labs[0].laptops[0].state, 'in_use', 'held by a session with no booking');
    assert.deepEqual(must(await w.call('grace', 'GET', s.L)).sessions.map((x) => [x.session, x.role, x.laptops]), [[id, 'operator', ['Lab-01']]]);
    assert.deepEqual(must(await w.call('sam', 'GET', s.L)).sessions, []);
    // Nothing new: the same h brings no state.
    const first = must(await s.poll('ada'));
    assert.equal('state' in must(await s.poll('ada', first.h)), false);
  } finally { await w.close(); }
});

test('somebody outside learns nothing; asking to join with the link, and the host’s answer', async () => {
  const s = await studio();
  const { w } = s;
  try {
    await s.begin();
    const writes = ['answer', 'crew', 'leave', 'host', 'tester', 'next', 'record', 'control', 'talk', 'say', 'end', 'signal', 'permit'];
    const body = { do: 'takeover', laptop: s.ids[0], laptops: s.ids, on: true, round: 1, label: 'x', kind: 'chat', text: 'x', email: emailOf('sam'), yes: true, role: 'operator', conn: 'a'.repeat(32), data: 'x', fingerprint: 'a'.repeat(64) };
    for (const what of writes) {
      const r = await s.do('sam', what, { ...body, ...(what === 'signal' ? { kind: 'offer' } : {}), ...(what === 'control' ? { do: 'take' } : {}) });
      assert.equal(r.status, 404, what);
    }
    assert.equal((await s.poll('sam')).status, 404);
    assert.equal((await w.call('sam', 'GET', `${s.L}/${s.id}/log`)).status, 404);
    assert.equal((await s.get('out')).status, 403);
    assert.equal((await s.get(null)).status, 401);
    assert.equal((await w.call('sam', 'POST', `${s.L}/${s.id}/ask`, {}, {})).status, 403, 'a write needs x-greenroom');
    assert.deepEqual(must(await s.get('sam')), { session: s.id, you: 'outside', name: 'Checkout test', lab: 'Northside Lab', host: 'Ada' });
    assert.deepEqual(must(await s.do('sam', 'ask')), { you: 'asked' });
    must(await s.do('sam', 'ask'));
    assert.equal(s.events().filter((e) => e.event === 'knock').length, 1);
    assert.deepEqual((await s.state('ada')).knocks.map((k) => k.email), [emailOf('sam')]);
    assert.deepEqual(codes(await s.do('grace', 'answer', { email: emailOf('sam'), yes: true, role: 'operator' })), [403, 'role']);
    must(await s.do('ada', 'answer', { email: emailOf('sam'), yes: false }));
    assert.equal(must(await s.get('sam')).you, 'declined');
    for (let i = 0; i < 2; i++) { must(await s.do('sam', 'ask')); must(await s.do('ada', 'answer', { email: emailOf('sam'), yes: false })); }
    assert.deepEqual(codes(await s.do('sam', 'ask')), [409, 'declined']);
    must(await s.do('ada', 'crew', { email: emailOf('sam'), role: 'moderator' }));
    assert.equal(must(await s.get('sam')).state.you.role, 'moderator');
  } finally { await w.close(); }
});

test('crew: roles, leaving, and somebody removed is out at once, on another server too', async () => {
  const s = await studio();
  const { w } = s;
  try {
    await s.begin();
    const other = await w.server();
    const sdp = { laptop: s.ids[0], conn: 'c'.repeat(32), kind: 'offer', data: 'v=0' };
    must(await s.poll('grace', '', other));
    must(await s.do('grace', 'control', { laptop: s.ids[0], do: 'take' }));
    must(await s.do('ada', 'crew/change', { email: emailOf('grace'), role: 'moderator' }));
    assert.equal((await s.laptop()).control, null, 'a moderator has no control');
    assert.deepEqual(codes(await s.do('grace', 'control', { laptop: s.ids[0], do: 'take' })), [403, 'role']);
    must(await s.do('ada', 'crew/remove', { email: emailOf('grace') }));
    assert.equal((await s.do('grace', 'say', { laptop: s.ids[0], kind: 'chat', text: 'hello' }, other)).status, 404, 'a write is checked against the log as it is now');
    w.tick(1001);
    assert.equal((await s.poll('grace', '', other)).status, 404);
    assert.equal((await s.do('grace', 'signal', sdp, other)).status, 404);
    assert.equal((await s.do('grace', 'ask')).status, 409, 'removed: they cannot ask their way back');
    must(await s.do('lin', 'leave'));
    assert.equal(must(await s.get('lin')).you, 'outside');
    assert.deepEqual(codes(await s.do('ada', 'leave')), [409, 'role']);
    assert.deepEqual(codes(await s.do('ada', 'crew/remove', { email: emailOf('ada') })), [409, 'role']);
    assert.deepEqual((await s.state('ada')).crew.map((c) => c.role), ['host']);
  } finally { await w.close(); }
});

test('CR37: the laptop’s key, who started, and the old crew routes are gone', async () => {
  const s = await studio({ laptops: 2 });
  const { w } = s;
  try {
    await s.begin();
    const state = await s.state('grace');
    assert.deepEqual(state.laptops.map((l) => l.key), s.laptops.map((l) => l.key), 'the key each joined with');
    // Signed as the agent signs (P-256, SHA-256, DER), checked with the key the page is given.
    const text = ['greenroom-lab-answer-v1', s.id, s.ids[0], 'c'.repeat(32), 'v=0\r\n'].join('\n');
    const sig = crypto.sign('sha256', Buffer.from(text), s.laptops[0].privateKey);
    const key = (l) => crypto.createPublicKey({ key: Buffer.from(l.key, 'base64'), format: 'der', type: 'spki' });
    assert.equal(crypto.verify('sha256', Buffer.from(text), key(state.laptops[0]), sig), true);
    assert.equal(crypto.verify('sha256', Buffer.from(text), key(state.laptops[1]), sig), false);
    assert.deepEqual(state.crew.filter((c) => 'starter' in c).map((c) => [c.email, c.starter]), [[emailOf('ada'), true]]);
    const old = `${s.L}/${s.id}/crew/${encodeURIComponent(emailOf('grace'))}`;
    for (const method of ['PATCH', 'DELETE']) assert.equal((await w.call('ada', method, old, { role: 'moderator' })).status, 404, method);
    assert.equal((await s.do('ada', 'crew/remove', {})).status, 404, 'no email');
    assert.equal((await s.do('ada', 'crew/change', { email: emailOf('grace'), role: 'host' })).status, 400);
    assert.deepEqual(codes(await s.do('grace', 'crew/remove', { email: emailOf('lin') })), [403, 'role']);
  } finally { await w.close(); }
});

test('CR37: record without the camera, said to the laptop only when it was asked', async () => {
  const s = await studio({ laptops: 2 });
  const { w } = s;
  try {
    await s.begin();
    const told = async (i, more) => { const a = (await s.agent(i, more)).session; return [a.record, a.camera, opened(a.order).camera, 'camera' in a, 'camera' in opened(a.order)]; };
    assert.equal((await s.do('ada', 'record', { laptops: s.ids, on: true, camera: 'no' })).status, 400);
    must(await s.do('ada', 'record', { laptops: s.ids, on: true, camera: false }));
    assert.deepEqual(await told(0), [true, false, false, true, true]);
    assert.deepEqual(await told(1), [true, false, false, true, true], 'all the laptops of the call');
    assert.deepEqual(s.events().filter((e) => e.event === 'rec').map((e) => JSON.parse(e.about).camera), [false], 'kept in the log with the take');
    // A different value while recording changes nothing.
    const rows = s.events().length;
    must(await s.do('ada', 'record', { laptops: s.ids, on: true, camera: true }));
    assert.equal(s.events().length, rows);
    assert.deepEqual(await told(0, { rec: { session: s.id, take: 1, state: 'on' } }), [true, false, false, true, true]);
    must(await s.do('ada', 'record', { laptops: s.ids, on: false }));
    assert.deepEqual(await told(0), [false, undefined, undefined, false, false]);
    await s.agent(0, { rec: { session: s.id, take: 1, state: 'off' } });
    // The next take is with the camera again.
    for (const camera of [undefined, true]) {
      must(await s.do('ada', 'record', { laptops: [s.ids[0]], on: true, ...(camera === undefined ? {} : { camera }) }));
      assert.deepEqual((await told(0)).slice(3), [false, false]);
      const take = (await s.laptop(0)).rec.take;
      must(await s.do('ada', 'record', { laptops: [s.ids[0]], on: false }));
      await s.agent(0, { rec: { session: s.id, take, state: 'off' } });
    }
  } finally { await w.close(); }
});

test('record without the microphone: kept with the take and signed into the order, only when asked', async () => {
  const s = await studio({ laptops: 1 });
  try {
    await s.begin();
    must(await here(s.laptops[0], { live: 1, microphone: 1 }));
    const told = async (more) => { const a = (await s.agent(0, more)).session; return [a.record, a.microphone, opened(a.order).microphone, 'camera' in a]; };
    assert.equal((await s.do('ada', 'record', { laptops: s.ids, on: true, microphone: 'no' })).status, 400);
    must(await s.do('ada', 'record', { laptops: s.ids, on: true, microphone: false }));
    assert.deepEqual(await told(), [true, false, false, false]);
    assert.deepEqual(s.events().filter((e) => e.event === 'rec').map((e) => JSON.parse(e.about).microphone), [false]);
    must(await s.do('ada', 'record', { laptops: s.ids, on: false }));
    await s.agent(0, { rec: { session: s.id, take: 1, state: 'off' } });
    must(await s.do('ada', 'record', { laptops: s.ids, on: true, microphone: true }));
    const a = (await s.agent(0)).session;
    assert.deepEqual(['microphone' in a, 'microphone' in opened(a.order)], [false, false], 'left out means with it');
  } finally { await s.w.close(); }
});

for (const unique of [true, false]) {
  test(`control: two take it at once on two servers, one has it${unique ? '' : ' (also without the unique column)'}`, async () => {
    const s = await studio({ unique });
    const { w } = s;
    try {
      await s.begin();
      must(await s.do('ada', 'crew', { email: emailOf('sam'), role: 'operator' }));
      const other = await w.server({ skew: -3000 });
      for (let i = 0; i < 6; i++) {
        const take = { laptop: s.ids[0], do: 'take' };
        const two = await Promise.all([s.do('grace', 'control', take), s.do('sam', 'control', take, other)]);
        assert.deepEqual(two.map((r) => r.status).sort(), [200, 409], 'round ' + i);
        const won = two[0].status === 200 ? 'grace' : 'sam';
        assert.equal((await s.laptop()).control.email, emailOf(won));
        must(await s.do(won, 'control', { laptop: s.ids[0], do: 'release' }));
      }
      const numbers = s.events().map((e) => e.seq_no).sort((a, b) => a - b);
      assert.deepEqual(numbers, numbers.map((_, i) => i + 1), 'one row a number, no gaps');
    } finally { await w.close(); }
  });
}

test('control: ask, yes or no, the host may take it, and it is free after 2 minutes unused', async () => {
  const s = await studio();
  const { w } = s;
  try {
    await s.begin();
    const c = (who, what) => s.do(who, 'control', { laptop: s.ids[0], do: what });
    const holder = async () => ((await s.laptop()).control || {}).name || '';
    must(await c('grace', 'take'));
    must(await c('ada', 'take'));
    assert.equal(await holder(), 'Ada');
    assert.deepEqual([(await c('grace', 'take')).status, (await c('grace', 'take')).body.by], [409, 'Ada']);
    must(await c('grace', 'ask'));
    assert.equal((await s.laptop()).ask.name, 'Grace');
    assert.deepEqual(codes(await c('grace', 'yes')), [409, 'held'], 'only who has it answers');
    must(await c('ada', 'no'));
    assert.deepEqual([await holder(), (await s.laptop()).ask], ['Ada', null]);
    must(await c('grace', 'ask'));
    must(await c('ada', 'yes'));
    assert.equal(await holder(), 'Grace');
    await s.pass(90000);
    must(await c('grace', 'use'));
    await s.pass(90000);
    assert.equal(await holder(), 'Grace', 'used 90 seconds ago');
    await s.pass(31000);
    assert.equal(await holder(), '');
    assert.deepEqual(codes(await c('grace', 'use')), [409, 'held']);
    must(await c('grace', 'take'));
    assert.deepEqual(codes(await c('lin', 'take')), [403, 'role']);
  } finally { await w.close(); }
});

test('talk: one at a time on a laptop, one laptop at a time for a voice, and it lapses', async () => {
  const s = await studio({ laptops: 2 });
  const { w } = s;
  try {
    await s.begin();
    const t = (who, i, on = true) => s.do(who, 'talk', { laptop: s.ids[i], on });
    const other = await w.server();
    const two = await Promise.all([t('lin', 0), s.do('grace', 'talk', { laptop: s.ids[0], on: true }, other)]);
    assert.deepEqual(two.map((r) => r.status).sort(), [200, 409]);
    const won = two[0].status === 200 ? 'lin' : 'grace', lost = won === 'lin' ? 'grace' : 'lin';
    assert.equal((await t(lost, 0)).body.code, 'talking');
    must(await t(won, 1));
    assert.equal((await s.laptop(0)).talk, null, 'their talk moved');
    must(await t(lost, 0));
    w.tick(10001);
    assert.equal((await s.laptop(0)).talk, null, 'not repeated: it lapsed');
    must(await t(won, 0));
    w.tick(3000);
    must(await t(won, 0, false));
    const log = must(await w.call('ada', 'GET', `${s.L}/${s.id}/log`)).talk;
    assert.ok(log.length >= 4 && log.every((x) => x.to >= x.from && x.name));
    assert.equal(log.at(-1).to - log.at(-1).from, 3000);
  } finally { await w.close(); }
});

test('recording: asked, the laptop says so, stop, next tester; chat and notes carry laptop, tester, take and time', async () => {
  const s = await studio({ laptops: 2 });
  const { w } = s;
  try {
    await s.begin();
    const rec = (who, on, laptops = s.ids) => s.do(who, 'record', { laptops, on });
    assert.deepEqual(codes(await rec('lin', true)), [403, 'role']);
    must(await rec('grace', true));
    must(await rec('ada', true));
    assert.equal(s.events().filter((e) => e.event === 'rec').length, 1, 'record both, pressed twice, is one');
    const a = await s.agent(0);
    assert.deepEqual([a.session.record, a.session.take, a.session.tester, opened(a.session.order).record, opened(a.session.order).site], [true, 1, 'Tester 1', true, 'https://shop.example.com/']);
    assert.equal((await s.laptop(0)).rec.state, 'starting');
    await s.agent(0, { rec: { session: s.id, take: 1, state: 'on' } });
    await s.agent(1, { rec: { session: s.id, take: 2, state: 'failed', problem: 'disk' } });
    assert.deepEqual([(await s.laptop(0)).rec.state, (await s.laptop(1)).rec.state, (await s.laptop(1)).rec.problem], ['on', 'off', 'disk']);
    await s.pass(60000);
    must(await s.do('lin', 'say', { laptop: s.ids[0], kind: 'note', text: ' Missed the basket. ' }));
    const [note] = must(await w.call('lin', 'GET', `${s.L}/${s.id}/log`)).items;
    assert.deepEqual([note.text, note.kind, note.name, note.laptopName, note.tester, note.take, note.t], ['Missed the basket.', 'note', 'Lin', 'Lab-01', 'Tester 1', 1, 60]);
    assert.equal(must(await w.call('grace', 'GET', `${s.L}/${s.id}/changes?since=${note.n}`)).items.length, 0);

    // Next tester while the recording is being stopped.
    must(await rec('ada', false, [s.ids[0]]));
    assert.deepEqual(codes(await rec('grace', true, [s.ids[0]])), [409, 'stopping']);
    const next = { laptop: s.ids[0], round: 1 };
    const other = await w.server();
    const two = await Promise.all([s.do('ada', 'next', next), s.do('grace', 'next', next, other)]);
    assert.deepEqual(two.map((r) => r.status).sort(), [200, 409], 'two presses are one tester');
    let l = await s.laptop(0);
    assert.deepEqual([l.tester, l.round, l.rec.state], ['Tester 3', 2, 'stopping']);
    assert.equal((await s.agent(0)).session.record, false);
    must(await s.do('ada', 'say', { laptop: s.ids[0], kind: 'chat', text: 'next one' }));
    assert.deepEqual([must(await w.call('ada', 'GET', `${s.L}/${s.id}/log`)).items.at(-1).tester, must(await w.call('ada', 'GET', `${s.L}/${s.id}/log`)).items.at(-1).take], ['Tester 3', 0]);
    await s.agent(0, { rec: { session: s.id, take: 1, state: 'off' } });
    assert.equal((await s.laptop(0)).rec.state, 'off');
    must(await rec('grace', true, [s.ids[0]]));
    must(await s.do('grace', 'tester', { laptop: s.ids[0], label: 'Priya M' }));
    await s.agent(0, { rec: { session: s.id, take: 3, state: 'on' } });
    // The laptop stops on its own (the disk is full).
    await s.agent(0, { rec: { session: s.id, take: 3, state: 'off', problem: 'disk' } });
    l = await s.laptop(0);
    assert.deepEqual([l.rec.state, l.rec.problem], ['off', 'disk']);
    assert.deepEqual(must(await w.call('ada', 'GET', `${s.L}/${s.id}/log`)).takes.map((t) => [t.take, t.tester, t.ended > t.started || t.ended === t.started]), [[1, 'Tester 1', true], [3, 'Priya M', true]]);
    // A laptop that is not connected is not asked to record.
    w.tick(41000);
    assert.deepEqual(codes(await rec('ada', true, [s.ids[1]])), [409, 'offline']);
  } finally { await w.close(); }
});

test('the laptop is never sent a name, an email, a title, chat or a note (CR16)', async () => {
  const s = await studio();
  const { w } = s;
  try {
    await s.begin();
    await s.record();
    must(await s.do('grace', 'control', { laptop: s.ids[0], do: 'take' }));
    must(await s.do('lin', 'talk', { laptop: s.ids[0], on: true }));
    must(await s.do('lin', 'say', { laptop: s.ids[0], kind: 'chat', text: 'secret-words' }));
    const a = await s.agent(0);
    const text = JSON.stringify(a) + JSON.stringify(opened(a.session.order));
    for (const word of ['secret-words', '@', 'Ada', 'Grace', 'Lin"', 'Checkout test', 'Northside']) assert.ok(!text.includes(word), word);
    assert.deepEqual(a.session.crew.map((c) => c.role).sort(), ['host', 'moderator', 'operator']);
    assert.deepEqual([a.session.control, a.session.talk], ['2', '3']);
  } finally { await w.close(); }
});

test('a website typed without http:// or https:// starts as https://', async () => {
  const s = await studio({ laptops: 1 });
  try {
    await s.begin({ website: ' shop.example.com ' });
    assert.equal(must(await s.get('ada')).website || (await s.state()).website, 'https://shop.example.com/');
  } finally { await s.w.close(); }
});

test('record without the microphone: said to the laptop, and never asked of an agent that cannot', async () => {
  const s = await studio({ laptops: 2 });
  const { w } = s;
  try {
    await s.begin();
    const told = async (i) => { const a = (await s.agent(i)).session; return [a.record, a.microphone, opened(a.order).microphone, 'microphone' in a, 'microphone' in opened(a.order)]; };
    assert.equal((await s.do('ada', 'record', { laptops: s.ids, on: true, microphone: 'no' })).status, 400);
    // Only the first laptop's agent says it can: with the other in the same press, nothing starts.
    must(await here(s.laptops[0], { live: 1, microphone: 1 }));
    const refused = await s.do('ada', 'record', { laptops: s.ids, on: true, microphone: false });
    assert.deepEqual([refused.status, refused.body.code, refused.body.laptops], [409, 'old_agent', [s.ids[1]]]);
    assert.deepEqual(await told(0), [false, undefined, undefined, false, false]);
    must(await s.do('ada', 'record', { laptops: [s.ids[0]], on: true, microphone: false }));
    assert.deepEqual(await told(0), [true, false, false, true, true]);
    must(await s.do('ada', 'record', { laptops: [s.ids[0]], on: false }));
    await s.agent(0, { rec: { session: s.id, take: 1, state: 'off' } });
    // Left out, or true: with the microphone, on any agent.
    must(await s.do('ada', 'record', { laptops: s.ids, on: true, microphone: true }));
    assert.deepEqual(await told(1), [true, undefined, undefined, false, false]);
  } finally { await w.close(); }
});
