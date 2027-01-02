'use strict';
// LA15: a lab laptop stays reachable. Made-up laptops and people; the wake address is a made-up one.
const test = require('node:test');
const assert = require('node:assert');
const { studio, here, must, HEALTH } = require('./helpers-live');

const MAC = '02:11:22:33:44:55';
const health = (more) => ({ health: { ...HEALTH, screen: 'on', locked: false, on_battery: false, wake_mac: MAC, ...more } });

async function two(t, opts = {}) {
  const s = await studio({ laptops: 2, ...opts });
  t.after(() => s.w.close());
  const say = async (i, more) => must(await here(s.laptops[i], health(more)));
  await say(0); await say(1, { wake_mac: '02:aa:bb:cc:dd:ee' });
  const base = `/api/labs/${s.place}/laptops`;
  const ask = (i, verb) => s.w.call('ada', 'POST', `${base}/${s.ids[i]}/care`, { verb });
  const page = async (i) => must(await s.w.call('ada', 'GET', `${base}/${s.ids[i]}`));
  const list = async () => must(await s.w.call('ada', 'GET', base)).laptops;
  // The first goes quiet while the second keeps saying it is there.
  const firstGoes = async () => { for (let i = 0; i < 8; i++) { s.w.tick(30000); await say(1, { wake_mac: '02:aa:bb:cc:dd:ee' }); } };
  return Object.assign(s, { say, base, ask, page, list, firstGoes });
}

test('the states are shown, and the wake address never', async (t) => {
  const s = await two(t);
  await s.say(0, { screen: 'off', locked: true, on_battery: true });
  const [a] = await s.list();
  assert.deepStrictEqual([a.screenOff, a.locked, a.onBattery, a.stayOnline], [true, true, true, true]);
  for (const text of [JSON.stringify(await s.list()), JSON.stringify(await s.page(0)), JSON.stringify(s.w.data('LabHistory')), JSON.stringify(s.w.data('LabCare'))]) {
    assert.ok(!text.includes(MAC) && !text.includes('wake_mac'));
  }
});

test('stays online: on until an admin says no, and the laptop is told', async (t) => {
  const s = await two(t);
  assert.strictEqual((await s.say(0)).stay_online, undefined);
  must(await s.w.call('ada', 'PATCH', `${s.base}/${s.ids[0]}`, { stayOnline: false }));
  assert.strictEqual((await s.say(0)).stay_online, false);
  assert.strictEqual((await s.page(0)).laptop.stayOnline, false);
  assert.strictEqual((await s.w.call('grace', 'PATCH', `${s.base}/${s.ids[0]}`, { stayOnline: true })).status, 404, 'admins only');
});

test('wake screen: handed to the laptop itself, also while it is in a session', async (t) => {
  const s = await two(t);
  assert.strictEqual((await s.ask(0, 'screen_on')).body.code, 'screen_on');
  await s.begin({ laptops: s.ids });
  await s.say(0, { screen: 'off' });
  must(await s.ask(0, 'screen_on'));
  const told = await s.say(0, { screen: 'off', session: true });
  assert.strictEqual(told.do.name, 'screen_on');
});

test('starting a session turns a dark screen on, and the host can ask again', async (t) => {
  const s = await two(t);
  await s.say(0, { screen: 'off' });
  s.id = must(await s.start('ada', { crew: [{ email: 'grace@example.com', role: 'operator' }] })).session;
  await s.state('ada');
  assert.strictEqual((await s.say(0, { screen: 'off' })).do.name, 'screen_on');
  s.w.tick(16000);
  await s.agent(0);
  const snap = await s.state('ada');
  assert.strictEqual(snap.laptops[0].screenOff, true);
  must(await s.do('ada', 'screen-on', { laptop: s.ids[0] }));
  assert.strictEqual((await s.do('grace', 'screen-on', { laptop: s.ids[0] })).status, 403, 'the host only');
});

test('try to wake it: another laptop on the network sends the signal, with the address the sleeper reported', async (t) => {
  const s = await two(t);
  assert.strictEqual((await s.ask(0, 'wake')).body.code, 'awake');
  await s.firstGoes();
  assert.strictEqual((await s.page(0)).laptop.canWake, true);
  assert.strictEqual((await s.list())[0].canWake, true);
  must(await s.ask(0, 'wake'));
  assert.strictEqual((await s.page(0)).laptop.waking, 'trying');
  const told = await s.say(1, { wake_mac: '02:aa:bb:cc:dd:ee' });
  assert.deepStrictEqual([told.do.name, told.do.mac], ['wake', MAC]);
  must(await s.laptops[1].call('did', { laptop: s.ids[1], id: told.do.id, state: 'done' }));
  assert.strictEqual((await s.page(0)).laptop.waking, 'trying', 'sent is not woken');
  s.w.tick(31000);
  assert.strictEqual((await s.page(0)).laptop.waking, 'failed');
  await s.say(0);
  const back = (await s.page(0)).laptop;
  assert.deepStrictEqual([back.waking, back.canWake], [undefined, undefined]);
  assert.strictEqual((await s.page(1)).requests.length, 0, 'not in the sender’s list of requests');
});

test('no laptop to send it: on battery, or none', async (t) => {
  const s = await two(t);
  for (let i = 0; i < 8; i++) { s.w.tick(30000); await s.say(1, { on_battery: true }); }
  assert.strictEqual((await s.page(0)).laptop.canWake, undefined);
  assert.strictEqual((await s.ask(0, 'wake')).body.code, 'no_helper_laptop');
});

test('the laptop is told when its bookings begin', async (t) => {
  const s = await two(t);
  const starts = s.w.clock.now + 3 * 3600000;
  must(await s.w.call('ada', 'POST', `/api/labs/${s.place}/schedule`, { email: 'grace@example.com', laptops: [s.ids[0]], days: [{ starts, ends: starts + 3600000 }] }));
  assert.deepStrictEqual((await s.say(0)).wake_before, [starts]);
  assert.strictEqual((await s.say(1)).wake_before, undefined);
});

test('a lab whose tables lack the columns still wakes through this server', async (t) => {
  const s = await two(t, { missingColumns: { LabLaptop: ['wake_mac', 'net', 'stay_off'], LabCare: ['target'] } });
  await s.firstGoes();
  must(await s.ask(0, 'wake'));
  assert.strictEqual((await s.say(1)).do.mac, MAC);
});
