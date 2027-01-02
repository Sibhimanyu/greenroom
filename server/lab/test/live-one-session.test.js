'use strict';
// CR39 step 2: a linked Mac is one more page of an ordinary session, and its permit to a laptop. Made-up people of example.com.
const test = require('node:test');
const assert = require('node:assert');
const { studio, here, opened, must, emailOf, HOUR } = require('./helpers-live');

const FP = 'ab'.repeat(32), TLS = '12'.repeat(32), L = '/api/labs/live';
const NEW = { mac: 2, tls: TLS, bonjour: 'bonjour-1' };

async function both(t, opts) {
  const s = await studio(opts);
  t.after(() => s.w.close());
  for (const l of s.laptops) must(await here(l, NEW));
  const mac = s.w.mac('grace');
  const takes = async () => { for (const l of s.laptops) must(await here(l, NEW)); };
  return Object.assign(s, { grace: mac, takes, permit: (more = {}, who = mac) => who('POST', `${L}/${s.id}/mac-permit`, { laptop: s.ids[0], fingerprint: FP, ...more }) });
}

test('a web host, a Mac in the crew: its permit carries its role and certificate, and the laptop hears nothing new', async (t) => {
  const s = await both(t);
  await s.begin();
  await s.takes();
  must(await s.do('ada', 'crew/change', { email: emailOf('grace'), role: 'moderator' }));
  const p = must(await s.permit());
  const in_ = opened(p.permit);
  assert.deepStrictEqual([in_.kind, in_.laptop, in_.session, in_.person, in_.role, in_.fp], ['mac', s.ids[0], s.id, p.person, 'moderator', FP]);
  assert.strictEqual(p.expires, s.w.clock.now + 120000);
  assert.deepStrictEqual(p.laptop, { laptop: s.ids[0], name: 'Lab-01', fingerprint: TLS, bonjour: 'bonjour-1' });
  const a = await s.agent(0);
  assert.strictEqual(a.mac, undefined, 'no macorder');
  assert.strictEqual(opened(a.session.order).kind, 'order');
  assert.ok(a.session.crew.some((c) => c.person === p.person && c.role === 'moderator'), 'the crew names them');
  // A new role, a new permit with it.
  must(await s.do('ada', 'crew/change', { email: emailOf('grace'), role: 'operator' }));
  assert.strictEqual(must(await s.permit()).role, 'operator');
});

test('who gets a Mac permit', async (t) => {
  const s = await both(t, { laptops: 2 });
  await s.begin({ laptops: s.ids });
  await s.takes();
  assert.strictEqual((await s.permit({}, s.w.mac('ravi'))).status, 404, 'not crew');
  assert.strictEqual((await s.permit({}, s.w.mac('ada'))).status, 200);
  assert.strictEqual((await s.do('ada', 'mac-permit', { laptop: s.ids[0], fingerprint: FP })).status, 403, 'a browser is not the app');
  assert.strictEqual((await s.permit({ fingerprint: 'nope' }, s.w.mac('ada'))).status, 400);
  assert.strictEqual((await s.permit({ laptop: 'f'.repeat(32) }, s.w.mac('ada'))).body.code, 'gone');
  must(await here(s.laptops[1], { mac: 1, tls: TLS, bonjour: 'bonjour-2' }));   // step 1 only
  assert.strictEqual((await s.permit({ laptop: s.ids[1] }, s.w.mac('ada'))).body.code, 'old_agent');
  must(await s.do('ada', 'end', {}));
  assert.strictEqual((await s.permit({}, s.w.mac('ada'))).body.code, 'ended');
});

test('a Mac starts a session like a page does, and the laptops list says which can take it', async (t) => {
  const s = await both(t, { laptops: 2 });
  must(await here(s.laptops[1], { mac: 1, tls: TLS, bonjour: 'bonjour-2' }));
  const ada = s.w.mac('ada');
  const list = must(await ada('GET', `${L}/laptops?place=${s.place}`)).laptops;
  assert.deepStrictEqual(list.map((l) => [l.name, l.mac, l.bonjour]), [['Lab-01', true, 'bonjour-1'], ['Lab-02', false, 'bonjour-2']]);
  assert.strictEqual(must(await s.w.call('ada', 'GET', `${L}/laptops?place=${s.place}`)).laptops[0].bonjour, undefined);
  // CR53: the app is also told the network id of every laptop of a lab, one it may not use now included.
  assert.deepStrictEqual(must(await ada('GET', '/api/labs')).labs[0].laptops.map((l) => l.bonjour).sort(), ['bonjour-1', 'bonjour-2']);
  assert.strictEqual(must(await s.w.call('ada', 'GET', '/api/labs')).labs[0].laptops[0].bonjour, undefined, 'not to a page');
  const { session } = must(await ada('POST', L, { place: s.place, name: 'From the Mac', website: '', laptops: [s.ids[0]], tz: 'Europe/London' }));
  assert.strictEqual(must(await s.w.call('ada', 'GET', L)).sessions[0].session, session, 'the web sees it as any other');
  assert.strictEqual(must(await ada('GET', `${L}/${session}/changes`)).state.you.role, 'host');
});

test('an app from before it shared the website’s sessions is told to update, whatever it says of itself', async (t) => {
  const s = await studio();
  t.after(() => s.w.close());
  const told = { error: 'lab_update_required', minVersion: '', message: 'Update Greenroom Lab to go on.' };
  const old = s.w.mac('ada');
  const calls = [['GET', '/laptops'], ['POST', ''], ['GET', '/' + 'a'.repeat(32)], ['POST', '/' + 'a'.repeat(32) + '/renew'], ['POST', '/' + 'a'.repeat(32) + '/end']];
  for (const [method, path] of calls) {
    const r = await old(method, L + '/mac' + path, method === 'POST' ? {} : undefined);
    assert.deepStrictEqual([r.status, r.body], [426, told], method + ' ' + path);
  }
  assert.strictEqual((await s.w.call(null, 'GET', L + '/mac/laptops')).status, 426, 'signed out too');
  assert.strictEqual((await s.w.call('ada', 'GET', L + '/machine')).status, 404, 'only that path');
});
