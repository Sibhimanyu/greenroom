'use strict';
// Sessions of the Lab Mac app (CR39): /api/labs/live/mac and what the laptop is told. Made-up people of example.com.
const test = require('node:test');
const assert = require('node:assert');
const { studio, here, opened, must, emailOf, HOUR } = require('./helpers-live');

const FP = 'ab'.repeat(32), OTHER = 'cd'.repeat(32), TLS = '12'.repeat(32);
const M = '/api/labs/live/mac';
const NEW = { mac: 1, tls: TLS, bonjour: 'bonjour-1' };

async function macStudio(t, opts = {}) {
  const s = await studio(opts);
  t.after(() => s.w.close());
  for (const l of s.laptops) must(await here(l, NEW));
  const ada = s.w.mac('ada');
  const m = {
    ...s, ada,
    start: (who = ada, more = {}) => who('POST', M, { place: s.place, laptop: s.ids[0], fingerprint: FP, ...more }),
    renew: (id, who = ada, fingerprint = FP) => who('POST', `${M}/${id}/renew`, { fingerprint }),
    state: async (id, who = ada) => must(await who('GET', `${M}/${id}`)),
    poll: async (more = {}, i = 0) => must(await s.laptops[i].post(s.laptops[i].sign('live', { laptop: s.ids[i], live: 1, ...more }))),
    async pass(ms, id) {
      for (let left = ms; left > 0;) {
        const step = Math.min(left, 30000);
        s.w.tick(step); left -= step;
        for (const l of s.laptops) must(await here(l, NEW));
        await m.poll();
        if (id) await m.renew(id);
      }
    },
  };
  return m;
}

async function book(m, who, starts, ends) {
  const asked = must(await m.w.call(who, 'POST', `/api/labs/${m.place}/requests`, { laptops: m.ids, days: [{ starts, ends }] }));
  must(await m.w.call('ada', 'POST', `/api/labs/${m.place}/requests/${asked.request}/approve`, {}));
}

test('the list gives the laptops with their Bonjour id, and why one cannot be used', async (t) => {
  const m = await macStudio(t, { laptops: 3 });
  must(await here(m.laptops[1], { mac: undefined, tls: TLS, bonjour: 'bonjour-2' }));   // an agent too old for this
  const { laptops } = must(await m.ada('GET', M + '/laptops'));
  assert.deepStrictEqual(laptops.map((l) => [l.name, l.ready, l.why]), [['Lab-01', true, ''], ['Lab-02', false, 'old_agent'], ['Lab-03', true, '']]);
  assert.strictEqual(laptops[0].bonjour, 'bonjour-1');
  assert.strictEqual(laptops[0].fingerprint, undefined, 'the certificate comes only with a session');
  m.w.tick(5 * 60000);
  assert.strictEqual(must(await m.ada('GET', M + '/laptops')).laptops[0].why, 'offline');
});

test('start: a permit for this Mac, this laptop and this session; renew; join state; end', async (t) => {
  const m = await macStudio(t);
  const r = must(await m.start());
  const p = opened(r.permit);
  assert.deepStrictEqual([p.kind, p.laptop, p.session, p.person, p.role, p.fp], ['mac', m.ids[0], r.session, '1', 'host', FP]);
  assert.strictEqual(r.expires - m.w.clock.now, 120000);
  assert.strictEqual(p.exp, r.expires);
  assert.deepStrictEqual(r.laptop, { laptop: m.ids[0], name: 'Lab-01', fingerprint: TLS, bonjour: 'bonjour-1' });
  assert.deepStrictEqual(await m.state(r.session), { state: 'on', ready: false, connected: false });
  const a = await m.poll();
  assert.strictEqual(a.session, null, 'an older agent sees no session');
  const order = opened(a.mac.order);
  assert.deepStrictEqual([a.mac.id, order.kind, order.laptop, order.session, order.fp], [r.session, 'macorder', m.ids[0], r.session, FP]);
  await m.poll({ mac_ready: r.session });
  assert.strictEqual((await m.state(r.session)).connected, true);
  assert.strictEqual((await m.state(r.session)).ready, true);
  m.w.tick(60000);
  assert.strictEqual(opened(must(await m.renew(r.session)).permit).kind, 'mac');
  assert.strictEqual((await m.renew(r.session, m.ada, OTHER)).body.code, 'other_mac');
  must(await m.ada('POST', `${M}/${r.session}/end`, {}));
  assert.deepStrictEqual(await m.state(r.session), { state: 'ended', reason: 'host' });
  assert.deepStrictEqual([(await m.renew(r.session)).body.code, (await m.poll()).mac], ['ended', undefined]);
  must(await m.ada('POST', `${M}/${r.session}/end`, {}));
});

test('each refusal of start', async (t) => {
  const m = await macStudio(t);
  const code = async (p) => { const r = await p; return [r.status, r.body.code]; };
  assert.deepStrictEqual(await code(m.w.call('ada', 'POST', M, { place: m.place, laptop: m.ids[0], fingerprint: FP })), [403, 'forbidden'], 'a web page gets no mac permit');
  assert.deepStrictEqual(await code(m.w.call(null, 'GET', M + '/laptops')), [401, 'signed_out']);
  assert.deepStrictEqual(await code(m.w.mac('out')('GET', M + '/laptops')), [403, 'labs_domain']);
  assert.deepStrictEqual(await code(m.start(m.ada, { fingerprint: 'nope' })), [400, 'bad_request']);
  assert.deepStrictEqual(await code(m.start(m.ada, { laptop: '999999' })), [404, 'not_found']);
  assert.deepStrictEqual(await code(m.start(m.w.mac('grace'))), [404, 'not_found'], 'not in the lab');
  must(await m.w.call('ada', 'POST', `/api/labs/${m.place}/people`, { email: emailOf('grace'), role: 'host' }));
  await book(m, 'sam', m.w.clock.now, m.w.clock.now + HOUR);
  assert.deepStrictEqual(await code(m.start(m.w.mac('grace'))), [409, 'no_access'], "a role gives way to somebody's booking");
  m.w.tick(HOUR);
  m.w.tick(5 * 60000);
  assert.deepStrictEqual(await code(m.start()), [409, 'offline']);
  must(await here(m.laptops[0], { mac: undefined }));
  assert.deepStrictEqual(await code(m.start()), [409, 'old_agent']);
});

test('one use at a time: a web session and a Mac session exclude each other', async (t) => {
  const m = await macStudio(t, { hosts: ['grace'] });
  const grace = m.w.mac('grace');
  const mine = must(await m.start()).session;
  assert.strictEqual((await m.w.call('grace', 'POST', m.L, { place: m.place, name: 'Web', laptops: m.ids })).body.code, 'busy');
  assert.strictEqual(must(await m.w.call('grace', 'GET', `${m.L}/laptops?place=${m.place}`)).laptops[0].why, 'busy');
  assert.strictEqual((await m.start(grace)).body.code, 'busy');
  assert.strictEqual(must(await grace('GET', M + '/laptops')).laptops[0].why, 'busy');
  // No page takes part in it, not even the person's own.
  assert.deepStrictEqual(must(await m.w.call('ada', 'GET', m.L)).sessions, []);
  for (const path of ['', '/changes', '/log']) assert.strictEqual((await m.w.call('ada', 'GET', `${m.L}/${mine}${path}`)).status, 404);
  assert.strictEqual((await m.w.call('ada', 'POST', `${m.L}/${mine}/permit`, { laptop: m.ids[0], fingerprint: FP })).status, 404);
  assert.strictEqual((await grace('GET', `${M}/${mine}`)).status, 404, "somebody else's");
  assert.strictEqual((await m.renew(mine, grace)).status, 404);
  // The same person starting again replaces their own.
  const again = must(await m.start()).session;
  assert.notStrictEqual(again, mine);
  assert.strictEqual((await m.state(mine)).state, 'ended');
  must(await m.ada('POST', `${M}/${again}/end`, {}));
  must(await m.w.call('ada', 'POST', m.L, { place: m.place, name: 'Web', website: '', laptops: m.ids }));
  assert.strictEqual((await m.start(grace)).body.code, 'busy');
  assert.strictEqual((await m.start()).body.code, 'busy', 'the own web session is not replaced');
});

test('the booking runs out: no more permits, and the laptop is told nothing', async (t) => {
  const m = await macStudio(t);
  await book(m, 'sam', m.w.clock.now, m.w.clock.now + HOUR);
  m.w.data('LabMember').find((r) => r.email === emailOf('sam')).until_ms = m.w.clock.now + 1;   // the booking alone holds it
  m.w.tick(2);
  const grace = m.w.mac('sam');
  const id = must(await m.start(grace)).session;
  await m.pass(20 * 60000);
  must(await m.renew(id, grace));
  m.w.tick(HOUR);
  for (const l of m.laptops) must(await here(l, NEW));
  const r = await m.renew(id, grace);
  assert.deepStrictEqual([r.status, r.body.code, r.body.reason], [409, 'ended', 'time']);
  assert.strictEqual((await m.poll()).mac, undefined);
});

test('access taken away: removed from the lab, an admin takes the laptop back', async (t) => {
  const m = await macStudio(t);
  must(await m.w.call('ada', 'POST', `/api/labs/${m.place}/people`, { email: emailOf('grace'), role: 'host' }));
  const grace = m.w.mac('grace');
  let id = must(await m.start(grace)).session;
  must(await m.w.call('ada', 'POST', `/api/labs/${m.place}/laptops/${m.ids[0]}/free`, {}));
  assert.deepStrictEqual((await m.renew(id, grace)).body.reason, 'freed');
  assert.strictEqual((await m.poll()).mac, undefined);

  id = must(await m.start(grace)).session;
  must(await m.w.call('ada', 'DELETE', `/api/labs/${m.place}/people/${encodeURIComponent(emailOf('grace'))}`));
  assert.deepStrictEqual((await m.renew(id, grace)).body.reason, 'freed');
  assert.strictEqual((await m.poll()).mac, undefined);
});

test('a Mac nobody hears from stops holding the laptop after CR14', async (t) => {
  const m = await macStudio(t);
  const id = must(await m.start()).session;
  await m.pass(31 * 60000);
  assert.strictEqual((await m.state(id)).reason, 'idle');
});
