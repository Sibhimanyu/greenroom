'use strict';
// LA10: a laptop that says a permission is not allowed is not ready, and everywhere says which.
const test = require('node:test');
const assert = require('node:assert/strict');
const { studio, here, must, emailOf } = require('./helpers-live');
const { slot } = require('./helpers-labs');
const L = require('../web/lab-rules');

const FP = 'b'.repeat(64);
const NEW = { mac: 1, tls: 'c'.repeat(64), bonjour: 'bonjour-1' };
const perms = (more) => ({ permissions: { screen: true, camera: true, mic: true, accessibility: true, input: true, ...more }, session: false });
const report = async (s, more, version = '0.1.15') => must(await here(s.laptops[0], { ...NEW, version, health: perms(more) }));
const listed = async (s, who = 'ada') => must(await s.w.call(who, 'GET', '/api/labs')).labs[0].laptops[0];

test('a missing permission: not ready, named, and nothing starts on it; another day can still be booked', async () => {
  const s = await studio();
  const { w, place } = s;
  try {
    await report(s, { accessibility: false, input: false });
    const both = ['accessibility', 'input'];
    assert.deepEqual([(await listed(s)).state, (await listed(s)).missing], ['not_ready', both]);
    assert.deepEqual((await listed(s, 'sam')).missing, both);
    const admin = must(await w.call('ada', 'GET', `/api/labs/${place}/laptops`)).laptops[0];
    assert.deepEqual([admin.state, admin.missing], ['not_ready', both]);
    const startable = must(await w.call('ada', 'GET', `${s.L}/laptops?place=${place}`)).laptops[0];
    assert.deepEqual([startable.ready, startable.why, startable.missing], [false, 'permissions', both]);
    assert.deepEqual([(await s.start('ada')).body.code], ['permissions']);
    const mac = w.mac('ada');
    const m = must(await mac('GET', '/api/labs/live/mac/laptops')).laptops[0];
    assert.deepEqual([m.why, m.missing], ['permissions', both]);
    const no = await mac('POST', '/api/labs/live/mac', { place, laptop: s.ids[0], fingerprint: FP });
    assert.deepEqual([no.body.code, no.body.missing], ['permissions', both]);
    assert.equal(must(await w.call('ada', 'POST', `/api/labs/${place}/schedule`, { email: emailOf('sam'), laptops: s.ids, days: [slot(w, 24)] })).state, 'held');

    // Offline: only that is said. Allowed again: ready. An agent that reports none misses none.
    w.tick(10 * 60000);
    assert.deepEqual([(await listed(s)).state, (await listed(s)).missing], ['not_ready', undefined]);
    await report(s, {});
    assert.deepEqual([(await listed(s)).state, (await listed(s)).missing], ['free', undefined]);
    must(await here(s.laptops[0], { health: {} }));
    assert.deepEqual([(await listed(s)).state, (await listed(s)).missing], ['free', undefined]);
  } finally { await w.close(); }
});

test('in a session: what is taken away is said, and may be asked for from 0.1.15', async () => {
  for (const [version, askable] of [['0.1.15', ['accessibility']], ['0.1.14', undefined]]) {
    const s = await studio();
    try {
      await report(s, {}, version);
      s.id = must(await s.start('ada')).session;
      await report(s, { accessibility: false, mic: false }, version);
      await s.agent(0);
      s.w.tick(16000);
      await s.agent(0);
      const l = await s.laptop();
      assert.deepEqual([l.missing, l.askable], [['mic', 'accessibility'], askable], version);
    } finally { await s.w.close(); }
  }
});

test('the words', () => {
  assert.equal(L.needs(['accessibility', 'input']), 'Needs Accessibility and Input Monitoring on that laptop');
  assert.equal(L.needs(undefined), '');
  const lap = { laptop: 'a', state: 'not_ready', online: true, seen: 1, missing: ['accessibility'], problem: 'accessibility' };
  assert.equal(L.freeLine(lap, 0), 'Needs Accessibility on that laptop. You can still ask for a later day.');
  assert.match(L.freeLine({ state: 'not_ready' }, 0), /^Switched off or offline/);
  const row = L.adminLaptop(lap, [], 5);
  assert.deepEqual([row.tag.word, row.line, row.warn], ['Not ready', 'Needs Accessibility on that laptop.', '']);
});
