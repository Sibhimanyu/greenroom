'use strict';
// Live sessions: how they end (CR14, CR25), a host who drops (CR11, CR30), the introductions, the signed permissions (CR34), and what polling
// reads.
const test = require('node:test');
const assert = require('node:assert/strict');
const crypto = require('node:crypto');
const { studio, here, opened, KEY, must, emailOf, HOUR } = require('./helpers-live');
const { laptop } = require('./helpers-labs');
const { nightAfter } = require('../appsail/live-fold');
const { TAG } = require('../appsail/live-permit');

const codes = (r) => [r.status, r.body.code];
const MIN = 60000;
const held = (w) => w.data('LabLiveSlot').filter((r) => r.slot.startsWith('l:'));
const reason = async (s) => must(await s.get('ada')).ended.reason;

test('ending during a recording: at once, the laptop is told to stop, the crew are out, the host keeps the takes', async () => {
  const s = await studio();
  const { w } = s;
  try {
    await s.begin();
    await s.record();
    w.tick(5000);
    assert.deepEqual(codes(await s.do('grace', 'end')), [403, 'role']);
    const other = await w.server();
    // End on one server while Record is pressed on another: whatever the order, nothing records afterwards.
    const two = await Promise.all([s.do('ada', 'end'), s.do('grace', 'record', { laptops: s.ids, on: true }, other)]);
    assert.equal(two[0].status, 200);
    assert.ok([200, 409].includes(two[1].status));
    assert.equal(s.events().at(-1).event, 'end');
    must(await s.do('ada', 'end'));
    assert.deepEqual(codes(await s.do('grace', 'record', { laptops: s.ids, on: true })), [409, 'ended']);
    assert.deepEqual((await s.agent(0)).session, null);
    assert.deepEqual(must(await s.get('grace')), { ended: {} });
    assert.equal((await s.get('sam')).status, 404);
    assert.equal((await w.call('grace', 'GET', `${s.L}/${s.id}/log`)).status, 404);
    const end = must(await s.get('ada')).ended;
    assert.deepEqual([end.reason, end.takes.length, end.takes[0].ended - end.takes[0].started > 0], ['host', 1, true]);
    must(await w.call('ada', 'GET', `${s.L}/${s.id}/log`));
    assert.equal(w.data('LabLive')[0].state, 'ended');
    assert.equal(w.data('LabLiveSlot').length, 0);
    must(await s.start('ada'));
  } finally { await w.close(); }
});

test('an admin frees a laptop up: nobody controls it, its recording is saved first, the host is told who', async () => {
  const s = await studio({ laptops: 2, hosts: ['sam'] });
  const { w, place } = s;
  try {
    s.id = must(await s.start('sam', { crew: [{ email: emailOf('grace'), role: 'operator' }] })).session;
    must(await s.get('grace'));
    await s.beat();
    await s.record(0, 'sam');
    must(await s.do('grace', 'control', { laptop: s.ids[0], do: 'take' }));
    w.mails.length = 0;
    must(await w.call('ada', 'POST', `/api/labs/${place}/laptops/${s.ids[0]}/free`, {}));
    assert.deepEqual([w.mails.length, w.mails[0].to], [1, emailOf('sam')]);
    let l = await s.laptop(0, 'sam');
    assert.deepEqual([l.finishing, l.rec.state, l.control], ['freed', 'stopping', null]);
    for (const [what, body] of [['record', { laptops: [s.ids[0]], on: true }], ['control', { laptop: s.ids[0], do: 'take' }], ['talk', { laptop: s.ids[0], on: true }], ['next', { laptop: s.ids[0], round: 1 }], ['permit', { laptop: s.ids[0], fingerprint: 'a'.repeat(64) }]]) {
      assert.deepEqual(codes(await s.do('grace', what, body)), [409, 'finishing'], what);
    }
    assert.equal(held(w).length, 2, 'still held while it saves');
    assert.equal((await s.agent(0)).session.record, false);
    assert.equal((await s.agent(0, { rec: { session: s.id, take: 1, state: 'off' } })).session, null);
    const host = await s.state('sam');
    assert.deepEqual([host.laptops.map((x) => x.name), host.left[0].reason, host.left[0].by], [['Lab-02'], 'freed', 'Ada']);
    assert.equal('by' in (await s.state('grace')).left[0], false);
    assert.equal(held(w).length, 1);
    // The last one too: the session is over.
    must(await w.call('ada', 'POST', `/api/labs/${place}/laptops/${s.ids[1]}/free`, {}));
    assert.equal(must(await s.get('sam')).ended.reason, 'laptops');
    assert.deepEqual(codes(await w.call('ada', 'POST', `/api/labs/${place}/laptops/${s.ids[1]}/free`, {})), [409, 'not_in_use']);
  } finally { await w.close(); }
});

test('a booking that runs out: the recording finishes first, and nothing new starts', async () => {
  const s = await studio();
  const { w, place } = s;
  try {
    const asked = must(await w.call('sam', 'POST', `/api/labs/${place}/requests`, { laptops: s.ids, days: [{ starts: w.clock.now, ends: w.clock.now + HOUR }] }));
    must(await w.call('ada', 'POST', `/api/labs/${place}/requests/${asked.request}/approve`, {}));
    // Without the lab role the approval also gives: the booking alone holds it.
    const row = w.data('LabMember').find((m) => m.email === emailOf('sam'));
    row.until_ms = w.clock.now + 1;
    w.tick(2);
    s.id = must(await s.start('sam')).session;
    await s.beat();
    await s.record(0, 'sam');
    await s.pass(HOUR - 1000, ['sam']);
    assert.equal((await s.laptop(0, 'sam')).finishing, '');
    w.tick(2000);
    await s.beat();
    // Pressed just as the time runs out: the bookings are read again before anything starts.
    assert.deepEqual(codes(await s.do('sam', 'next', { laptop: s.ids[0], round: 1 })), [409, 'finishing']);
    let l = await s.laptop(0, 'sam');
    assert.deepEqual([l.finishing, l.rec.state], ['time', 'on']);
    await s.pass(20 * MIN, ['sam']);
    assert.equal((await s.laptop(0, 'sam')).rec.state, 'on', 'it goes on until it is stopped');
    must(await s.do('sam', 'record', { laptops: s.ids, on: false }));
    assert.equal((await s.agent(0, { rec: { session: s.id, take: 1, state: 'off' } })).session, null);
    assert.equal(must(await s.get('sam')).ended.reason, 'laptops');
  } finally { await w.close(); }
});

test('somebody else’s booking begins on a laptop held by a role: the session hands it back', async () => {
  const s = await studio();
  const { w, place } = s;
  try {
    await s.begin();
    const asked = must(await w.call('sam', 'POST', `/api/labs/${place}/requests`, { laptops: s.ids, days: [{ starts: w.clock.now + 2 * MIN, ends: w.clock.now + HOUR }] }));
    must(await w.call('ada', 'POST', `/api/labs/${place}/requests/${asked.request}/approve`, {}));
    await s.pass(3 * MIN);
    assert.equal(await reason(s), 'laptops');
    s.id = must(await s.start('sam')).session;
  } finally { await w.close(); }
});

test('nobody connected for 30 minutes ends it, never during a recording', async () => {
  const s = await studio();
  const { w } = s;
  try {
    await s.begin();
    await s.pass(40 * MIN, [], true);        // the laptop alone is nobody
    assert.equal(await reason(s), 'idle');
    s.id = must(await s.start('ada')).session;
    await s.beat();
    await s.record();
    await s.pass(3 * HOUR, [], true);
    assert.equal((await s.laptop()).rec.state, 'on');
    await s.pass(3 * HOUR, [], true);
    must(await s.do('ada', 'record', { laptops: s.ids, on: false }));
    await s.agent(0, { rec: { session: s.id, take: 1, state: 'off' } });
    assert.equal((await s.state()).laptops.length, 1, 'the host is back: it stays');
    // A laptop not heard from does not hold a session open with its recording.
    await s.record();
    w.tick(31 * MIN);
    assert.equal(await reason(s), 'idle');
  } finally { await w.close(); }
});

test('overnight it ends, but not while recording', async () => {
  const at = Date.UTC(2027, 0, 5, 23, 30);
  assert.equal(nightAfter(at, 'UTC'), Date.UTC(2027, 0, 6, 3));
  assert.equal(nightAfter(at, 'Asia/Kolkata'), Date.UTC(2027, 0, 6, 21, 30));
  assert.equal(nightAfter(at, 'No/Where'), Date.UTC(2027, 0, 6, 3));
  const s = await studio();
  const { w } = s;
  try {
    // Five minutes before three in the morning.
    w.tick(nightAfter(w.clock.now, 'UTC') - w.clock.now - 5 * MIN);
    await s.beat();
    await s.begin();
    await s.record();
    await s.pass(6 * MIN);
    assert.equal((await s.laptop()).rec.state, 'on');
    must(await s.do('ada', 'record', { laptops: s.ids, on: false }));
    await s.agent(0, { rec: { session: s.id, take: 1, state: 'off' } });
    assert.equal(await reason(s), 'night');
  } finally { await w.close(); }
});

test('the host drops: it goes on, one operator takes over, the host comes back and may take it back', async () => {
  const s = await studio();
  const { w } = s;
  try {
    await s.begin();
    must(await s.do('ada', 'crew', { email: emailOf('sam'), role: 'operator' }));
    must(await s.get('sam'));
    const take = { do: 'takeover' };
    assert.deepEqual(codes(await s.do('grace', 'host', take)), [409, 'not_away']);
    await s.pass(60000, ['grace', 'sam', 'lin']);
    assert.deepEqual([(await s.state('grace')).host.away, (await s.state('grace')).you.mayTakeOver], [true, true]);
    assert.deepEqual(codes(await s.do('lin', 'host', take)), [403, 'role']);
    const other = await w.server();
    const two = await Promise.all([s.do('grace', 'host', take), s.do('sam', 'host', take, other)]);
    assert.deepEqual(two.map((r) => r.status).sort(), [200, 409], 'two take-overs, one host');
    const winner = two[0].status === 200 ? 'grace' : 'sam';
    assert.equal((await s.state(winner)).you.role, 'host');
    const back = await s.state('ada');
    assert.deepEqual([back.you.role, back.you.mayTakeBack, back.host.email], ['operator', true, emailOf(winner)]);
    assert.deepEqual(codes(await s.do('ada', 'end')), [403, 'role']);
    assert.deepEqual(codes(await w.call(winner, 'DELETE', `${s.L}/${s.id}/crew/${encodeURIComponent(emailOf('ada'))}`)), [409, 'role']);
    assert.deepEqual(codes(await s.do(winner, 'host', { do: 'takeback' })), [200, undefined], 'the host asking changes nothing');
    must(await s.do('ada', 'host', { do: 'takeback' }));
    const now = await s.state('ada');
    assert.deepEqual([now.you.role, now.crew.find((c) => c.email === emailOf(winner)).role], ['host', 'operator']);
  } finally { await w.close(); }
});

test('the lab takes something away: a person, a laptop, the lab itself', async () => {
  const s = await studio({ laptops: 2, hosts: ['sam'] });
  const { w, place } = s;
  try {
    s.id = must(await s.start('sam', { crew: [{ email: emailOf('grace'), role: 'operator' }] })).session;
    must(await s.get('grace'));
    await s.beat();
    must(await w.call('ada', 'POST', `/api/labs/${place}/people`, { email: emailOf('grace'), role: 'host' }));
    must(await w.call('ada', 'DELETE', `/api/labs/${place}/people/${encodeURIComponent(emailOf('grace'))}`));
    assert.equal((await s.get('grace')).body.you, undefined, 'out at once');
    assert.equal((await s.poll('grace')).status, 404);
    must(await w.call('ada', 'DELETE', `/api/labs/${place}/laptops/${s.ids[0]}`));
    assert.deepEqual((await s.state('sam')).laptops.map((l) => l.name), ['Lab-02']);
    assert.equal(held(w).length, 1);
    must(await w.call('ada', 'DELETE', `/api/labs/${place}/people/${encodeURIComponent(emailOf('sam'))}`));
    assert.equal((await s.poll('sam')).status, 404, 'whoever started it is out as well, and the laptops are handed back');
    assert.equal(held(w).length, 0);
    s.ids = [s.ids[1]];
    s.id = must(await s.start('ada')).session;
    must(await w.call('ada', 'DELETE', `/api/labs/${place}`, { name: 'Northside Lab' }));
    assert.equal(await reason(s), 'lab');
  } finally { await w.close(); }
});

test('a session is not interrupted by looking after the laptop (LA7)', async () => {
  const s = await studio();
  const { w, place } = s;
  try {
    await s.begin();
    const care = await w.call('ada', 'POST', `/api/labs/${place}/laptops/${s.ids[0]}/care`, { verb: 'restart' });
    assert.deepEqual(codes(care), [409, 'session']);
  } finally { await w.close(); }
});

test('signed orders and permissions: Ed25519, two minutes, the browser’s fingerprint; the laptop learns the key, an older agent sees nothing new', async () => {
  const s = await studio();
  const { w, place } = s;
  try {
    const pub = crypto.createPublicKey(crypto.createPrivateKey({ key: Buffer.from(KEY, 'base64'), format: 'der', type: 'pkcs8' }));
    const spki = pub.export({ format: 'der', type: 'spki' }).toString('base64');
    assert.equal(must(await here(s.laptops[0])).permit_key, spki);
    // Agent 0.1.13: no `live` in what it sends, nothing new in what it gets.
    const old = laptop(w, 'Old');
    const { code } = must(await old.join());
    must(await w.call('ada', 'POST', `/api/labs/${place}/laptops/claim`, { code }));
    const yes = must(await old.call('confirm', { fingerprint: old.fingerprint, yes: true }));
    assert.deepEqual(Object.keys(yes).sort(), ['laptop', 'time']);
    assert.deepEqual(Object.keys(must(await old.call('here', { laptop: yes.laptop, version: '0.1.13', care: 1, health: {} }))).sort(), ['state', 'time']);
    assert.equal(must(await old.call('confirm', { fingerprint: old.fingerprint, yes: true, live: 1 })).permit_key, spki);

    await s.begin();
    const good = (signed) => { const [payload, sig] = signed.split('.'); return crypto.verify(null, Buffer.from(TAG + '\n' + payload), pub, Buffer.from(sig, 'base64url')); };
    const fp = Array.from({ length: 32 }, () => 'AB').join(':');
    const p = must(await s.do('lin', 'permit', { laptop: s.ids[0], fingerprint: fp }));
    assert.ok(good(p.permit));
    const said = opened(p.permit);
    assert.deepEqual([said.kind, said.laptop, said.session, said.person, said.role, said.fp, said.exp - said.iat, p.expires], ['permit', s.ids[0], s.id, '3', 'moderator', 'ab'.repeat(32), 120000, said.exp]);
    assert.equal(said.kid, crypto.createHash('sha256').update(Buffer.from(spki, 'base64')).digest('hex').slice(0, 16));
    assert.ok(good((await s.agent(0)).session.order));
    assert.equal((await s.do('lin', 'permit', { laptop: s.ids[0], fingerprint: 'zz' })).status, 400);
    assert.deepEqual(codes(await s.do('lin', 'permit', { laptop: 'f'.repeat(32), fingerprint: fp })), [409, 'gone']);
  } finally { await w.close(); }
});

test('no key, or not such a key: no session, no permit, no key handed out', async () => {
  const rsa = crypto.generateKeyPairSync('rsa', { modulusLength: 2048 }).privateKey.export({ format: 'der', type: 'pkcs8' }).toString('base64');
  for (const value of ['', 'nonsense', rsa]) {
    const s = await studio({ env: { LAB_PERMIT_KEY: value } });
    try {
      assert.equal('permit_key' in must(await here(s.laptops[0])), false);
      assert.deepEqual(codes(await s.start('ada')), [503, 'not_ready']);
      assert.equal(s.w.data('LabLive').length, 0);
    } finally { await s.w.close(); }
  }
});

test('introductions: between a crew member and a laptop of the session only, small and short lived', async () => {
  const s = await studio({ laptops: 2 });
  const { w } = s;
  try {
    await s.begin();
    const conn = 'c'.repeat(32), offer = { laptop: s.ids[0], conn, kind: 'offer', data: 'v=0\r\n' + 'a'.repeat(7000) };
    must(await s.do('lin', 'signal', offer));
    assert.equal((await s.do('lin', 'signal', { ...offer, data: 'a'.repeat(8001) })).status, 400);
    assert.equal((await s.do('sam', 'signal', offer)).status, 404);
    assert.deepEqual((await s.agent(1)).session.signals, [], 'the other laptop sees nothing');
    const [got] = (await s.agent(0)).session.signals;
    assert.deepEqual([got.person, got.conn, got.kind, got.data], ['3', conn, 'offer', offer.data]);
    assert.deepEqual((await s.agent(0, { got: [got.id] })).session.signals, []);

    const send = async (i, body) => { const l = s.laptops[i]; return l.post(l.sign('signal', { laptop: s.ids[i], session: s.id, person: '3', conn, kind: 'answer', data: 'v=0\r\n' + 'b'.repeat(7900), ...body })); };
    must(await send(0, {}));
    assert.equal((await send(0, { person: '4' })).status, 404, 'not in the crew');
    assert.equal((await send(0, { session: 'f'.repeat(32) })).status, 404);
    const poll = async (who, q = 'signals=1') => must(await w.call(who, 'GET', `${s.L}/${s.id}/changes?${q}`)).signals;
    assert.deepEqual(await poll('grace'), [], 'for Lin only');
    const [answer] = await poll('lin');
    assert.deepEqual([answer.laptop, answer.conn, answer.kind], [s.ids[0], conn, 'answer']);
    assert.deepEqual(await poll('lin', 'signals=1&got=' + answer.id), []);
    must(await send(1, {}));
    w.tick(61000);
    await s.beat();
    assert.deepEqual(await poll('lin'), []);
    assert.equal(w.data('LabLiveSignal').length, 0);
    for (let i = 0; i < 40; i++) must(await s.do('lin', 'signal', { ...offer, data: 'x' }));
    assert.deepEqual(codes(await s.do('lin', 'signal', offer)), [429, 'slow_down']);
  } finally { await w.close(); }
});

for (const ordered of [true, false]) {
  test(`two servers read one log to one state${ordered ? '' : ' (no ordered query)'}`, async () => {
    const s = await studio({ ordered });
    const { w } = s;
    try {
      await s.begin();
      const other = await w.server({ skew: 5000 });
      await s.state('ada', other);
      for (let i = 0; i < 320; i++) if (i % 2) must(await s.do('grace', 'say', { laptop: s.ids[0], kind: 'chat', text: 'n' + i }, i % 4 === 1 ? other : w)); else if (i % 64 === 0) w.tick(MIN);
      w.tick(2000);
      const read = async (on) => { const r = must(await w.call('ada', 'GET', `${s.L}/${s.id}`)); const o = must(await on.call('ada', 'GET', `${s.L}/${s.id}`)); return [r.items.map((m) => m.text), o.items.map((m) => m.text)]; };
      const [a, b] = await read(other);
      assert.equal(a.length, 160);
      assert.deepEqual(a, b);
    } finally { await w.close(); }
  });
}

test('what polling reads: the log once a second however many poll, and nothing when nobody does', async () => {
  const s = await studio({ laptops: 2 });
  const { w } = s;
  try {
    await s.begin();
    const before = w.fake.queries.length;
    for (let second = 0; second < 60; second++) {
      w.tick(1000);
      for (const who of ['ada', 'grace', 'lin']) must(await w.call(who, 'GET', `${s.L}/${s.id}/changes?signals=1`));
      for (let i = 0; i < 2; i++) await s.agent(i);
    }
    const reads = w.fake.queries.slice(before);
    const of = (t) => reads.filter((q) => q.includes(`FROM ${t} `)).length;
    const log = of('LabLiveEvent');
    console.log('reads a minute, 3 pages and 2 laptops:', reads.length, JSON.stringify(Object.fromEntries(['LabLiveEvent', 'LabLiveSignal', 'LabLiveSlot', 'LabMember', 'LabBooking', 'LabLaptop', 'LabPlace', 'LabLive'].map((t) => [t, of(t)]))));
    assert.ok(log <= 62, 'log reads: ' + log);
    assert.ok(of('LabLiveSignal') <= 62);
    assert.ok(reads.length <= 220, 'reads: ' + reads.length);
  } finally { await w.close(); }
});

test('a recording belongs to whoever is host when it starts: a take-over and the old host coming back move nothing', async () => {
  const s = await studio({ laptops: 2 });
  const { w } = s;
  try {
    await s.begin();
    // Nothing a page sends chooses the owner.
    must(await s.do('grace', 'record', { laptops: [s.ids[0]], on: true, owner: { email: emailOf('grace') } }));
    const first = (await s.agent(0)).session.take;
    await s.agent(0, { rec: { session: s.id, take: first, state: 'on' } });
    await s.pass(60000, ['grace', 'lin']);
    must(await s.do('grace', 'host', { do: 'takeover' }));
    must(await s.do('grace', 'record', { laptops: [s.ids[1]], on: true }));
    const second = (await s.agent(1)).session.take;
    await s.agent(1, { rec: { session: s.id, take: second, state: 'on' } });
    must(await s.get('ada'));
    must(await s.do('ada', 'host', { do: 'takeback' }));
    // Both still running; the first one is stopped and recorded again, now that Ada is back.
    must(await s.do('ada', 'record', { laptops: [s.ids[0]], on: false }));
    await s.agent(0, { rec: { session: s.id, take: first, state: 'off' } });
    await s.record(0, 'grace');
    const owners = must(await w.call('ada', 'GET', `${s.L}/${s.id}/log`)).takes.map((t) => t.owner);
    assert.deepEqual(owners.map((o) => o.email), [emailOf('ada'), emailOf('grace'), emailOf('ada')]);
    assert.deepEqual(Object.keys(owners[0]).sort(), ['email', 'name']);
    must(await s.do('ada', 'end'));
    // Grace owns a recording, so keeps the ended view; Lin does not.
    assert.equal(must(await s.get('grace')).ended.takes.length, 3);
    assert.deepEqual(must(await s.get('lin')).ended, {});
  } finally { await w.close(); }
});

test('no recording starts unless the host has connected WorkDrive', async () => {
  const s = await studio();
  const { w } = s;
  const laptops = () => w.call('ada', 'GET', `${s.L}/laptops?place=${s.place}`);
  try {
    s.connect('ada', false);
    assert.equal(must(await laptops()).workdrive, false);
    await s.begin();
    const on = { laptops: s.ids, on: true };
    // Whoever presses: it is the host's WorkDrive that counts.
    assert.deepEqual(codes(await s.do('ada', 'record', on)), [409, 'host_workdrive']);
    assert.deepEqual(codes(await s.do('grace', 'record', on)), [409, 'host_workdrive']);
    assert.equal((await s.laptop()).rec.state, 'off');
    s.connect('ada');
    s.connect('grace', false);
    assert.equal(must(await laptops()).workdrive, true);
    await s.record(0, 'grace');
    // Disconnected meanwhile: stopping still works.
    s.connect('ada', false);
    must(await s.do('grace', 'record', { laptops: s.ids, on: false }));
    await s.agent(0, { rec: { session: s.id, take: 1, state: 'off' } });
    // Grace takes over without WorkDrive: nothing starts until they connect it.
    await s.pass(60000, ['grace', 'lin']);
    must(await s.do('grace', 'host', { do: 'takeover' }));
    s.connect('ada');
    assert.deepEqual(codes(await s.do('grace', 'record', on)), [409, 'host_workdrive']);
    s.connect('grace');
    must(await s.do('grace', 'record', on));
  } finally { await w.close(); }
});
