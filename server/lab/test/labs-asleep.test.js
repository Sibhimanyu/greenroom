'use strict';
// PROTOCOL.md 14: a laptop says it is going to sleep, and counts as asleep until a `here` signed later arrives.
const test = require('node:test');
const assert = require('node:assert/strict');
const L = require('../web/lab-rules');
const R = require('../web/live/live-rules');
const { studio, here, must } = require('./helpers-live');

const columns = { LabLaptop: ['asleep_ms'] };
const row = (s, i = 0) => s.w.data('LabLaptop').find((r) => r.laptop === s.ids[i]);
const listed = async (s, i = 0) => must(await s.w.call('ada', 'GET', `/api/labs/${s.place}/laptops`)).laptops.find((x) => x.laptop === s.ids[i]);
const startable = async (s, i = 0) => must(await s.w.call('ada', 'GET', `/api/labs/live/laptops?place=${s.place}`)).laptops.find((x) => x.laptop === s.ids[i]);
const asleep = (s, i = 0, opts) => s.laptops[i].call('asleep', { laptop: s.ids[i] }, opts);
async function open(t, options) {
  const s = await studio({ laptops: 1, ...options });
  t.after(() => s.w.close());
  for (const l of s.laptops) must(await here(l));
  return s;
}

test('asleep is kept, changes nothing else, and hands out nothing', async (t) => {
  const s = await open(t);
  s.w.tick(5000);
  const before = { ...row(s) };
  assert.deepEqual(must(await asleep(s)), { state: 'linked', time: s.w.clock.now });
  assert.deepEqual([row(s).seen, row(s).health], [before.seen, before.health]);
  assert.equal(Number(row(s).asleep_ms), s.w.clock.now);
  const one = await listed(s);
  assert.deepEqual([one.asleep, one.state], [true, 'not_ready']);
  const pick = await startable(s);
  assert.deepEqual([pick.ready, pick.why, pick.asleep], [false, 'asleep', true]);
});

test('only a here signed later wakes it', async (t) => {
  const s = await open(t);
  s.w.tick(5000);
  const slept = s.w.clock.now;
  must(await asleep(s));
  s.w.tick(1000);
  must(await s.laptops[0].call('here', { laptop: s.ids[0], version: '0.2.0', live: 1 }, { time: slept - 1000 }));
  assert.equal((await listed(s)).asleep, true, 'signed before it fell asleep');
  must(await s.laptops[0].call('live', { laptop: s.ids[0], live: 1 }));
  assert.equal((await listed(s)).asleep, true, 'a live poll changes nothing');
  must(await here(s.laptops[0]));
  const one = await listed(s);
  assert.deepEqual([one.asleep, one.state], [undefined, 'free']);
});

test('an asleep that arrives after a later here is old news', async (t) => {
  const s = await open(t);
  const signed = s.w.clock.now - 2000;
  must(await asleep(s, 0, { time: signed }));
  assert.equal((await listed(s)).asleep, undefined);
});

test('the session says it went to sleep, and that it is back', async (t) => {
  const s = await open(t);
  await s.begin();
  const snap = () => s.laptop(0);
  await s.agent(0);
  assert.equal((await snap()).connected, true);
  s.w.tick(1000);
  must(await asleep(s));
  let l = await snap();
  assert.deepEqual([l.asleep, l.connected], [true, false]);
  assert.equal(R.lost(l), 'Lab-01 is asleep. Open its lid or press a key');
  assert.deepEqual([R.tile(l, s.w.clock.now).word, R.tile(l, s.w.clock.now).said], ['Asleep', 'Lab-01 is asleep. Open its lid or press a key']);
  s.w.tick(2000);
  must(await here(s.laptops[0]));
  await s.agent(0);
  l = await snap();
  assert.deepEqual([l.asleep, l.connected], [undefined, true]);
});

test('without the column nothing breaks: the laptop is only silent, and the session still knows on this server', async (t) => {
  const s = await open(t, { missingColumns: columns });
  must(await asleep(s));
  assert.equal((await listed(s)).asleep, undefined);
  must(await here(s.laptops[0]));
});

test('the words on Admin', () => {
  const lap = { name: 'Lab-03', online: true, seen: 1000, state: 'not_ready', asleep: true };
  const a = L.adminLaptop(lap, 2000);
  assert.deepEqual([a.tag.word, a.line, a.start], ['Asleep', 'Lab-03 is asleep. Open its lid or press a key.', false]);
  assert.equal(L.freeLine(lap, 2000), 'Lab-03 is asleep. Open its lid or press a key. You can still ask for a later day.');
});

test('a laptop that is low on disk is named in the session', async (t) => {
  const s = await open(t);
  await s.begin();
  const GB = 1e9;
  must(await here(s.laptops[0], { health: { disk_free: 8.4 * GB } }));
  s.w.tick(16000);
  await s.agent(0);
  let l = await s.laptop(0);
  assert.equal(l.freeBytes, 8.4 * GB);
  const snap = await s.state();
  assert.equal(R.banner(snap, snap.laptops[0]).title, 'Lab-01 has 8 GB left');
  assert.equal(R.banner(snap, snap.laptops[0], new Set(['disk:' + s.ids[0]])), null);
  assert.equal(R.lowDisk({ name: 'Lab-01', freeBytes: 0.4 * GB }), 'Lab-01 has under 1 GB left');
  must(await here(s.laptops[0], { health: { disk_free: 200 * GB } }));
  s.w.tick(16000);
  await s.agent(0);
  assert.equal((await s.laptop(0)).freeBytes, undefined);
});
