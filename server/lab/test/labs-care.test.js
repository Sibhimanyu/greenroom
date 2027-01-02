'use strict';
// Looking after a laptop from the admin panel (docs/specs/lab-admin.md LA7): the rules, the pages' routes, and `here` and `did`.
const test = require('node:test');
const assert = require('node:assert/strict');
const C = require('../appsail/labs-care-rules');
const { world, lab, joined, slot, must, emailOf, HOUR, DAY, linkFor } = require('./helpers-labs');

const MIN = 60000;
const HEALTH = { permissions: { screen: true, camera: true, mic: true, accessibility: true, input: true }, battery: 82, charging: true, disk_free: 164e9, session: false };
const status = async (p) => { const r = await p; return [r.status, r.body && r.body.code]; };

// A lab of Ada's with one laptop that has a care agent and is behind by one version. Lin is a host.
async function set(opts) {
  const w = await world(opts);
  w.published.version = '0.1.13';
  const place = await lab(w), l = await joined(w, place, 'Lab-04');
  const at = `/api/labs/${place}`, mine = `${at}/laptops/${l.id}`;
  const here = (health = {}, more = {}) => l.call('here', { laptop: l.id, version: '0.1.12', care: 1, health: { ...HEALTH, ...health }, ...more }).then(must);
  const did = (id, state, more = {}) => l.call('did', { laptop: l.id, id, state, ...more });
  const ask = (verb, who = 'ada') => w.call(who, 'POST', mine + '/care', { verb });
  const page = async (who = 'ada') => must(await w.call(who, 'GET', mine));
  await here();
  return { w, place, l, at, mine, here, did, ask, page };
}
const histories = (w) => w.data('LabHistory').filter((r) => r.action === 'care').map((r) => { const a = JSON.parse(r.about); return [a.verb, a.result, a.reason || '', r.who_email]; });

test('rules: the fixed list, how long each waits, and what time does to a request', () => {
  assert.deepEqual(C.VERBS, ['update', 'restart_agent', 'restart', 'lock', 'sleep', 'reset']);
  assert.equal(C.waitsFor('update'), 7 * DAY);
  for (const v of C.VERBS.slice(1)) assert.equal(C.waitsFor(v), 10 * MIN, v);
  assert.equal(C.lapsed({ state: 'waiting', expires_ms: 100 }, 99), null);
  assert.deepEqual(C.lapsed({ state: 'waiting', expires_ms: 100 }, 100), { state: 'dropped', done_ms: 100, reason: '' });
  assert.equal(C.lapsed({ state: 'started', started_ms: 0 }, 15 * MIN - 1), null);
  assert.equal(C.lapsed({ state: 'started', started_ms: 0 }, 15 * MIN).reason, 'no_answer');
  for (const state of ['done', 'failed', 'dropped', 'cancelled']) assert.equal(C.lapsed({ state, expires_ms: 1, started_ms: 1 }, 1e15), null);
});

test('rules: versions, what a laptop may say about itself, and its first problem', () => {
  assert.equal(C.behind('0.1.12', '0.1.13'), true);
  assert.equal(C.behind('0.1.9', '0.1.10'), true, 'by number, not by letter');
  for (const [a, b] of [['0.1.13', '0.1.13'], ['0.2.0', '0.1.13'], ['', '0.1.13'], ['0.1.12', ''], ['dev', '0.1.13']]) assert.equal(C.behind(a, b), false, a + ' ' + b);
  assert.deepEqual(C.parseHealth({ version: '0.1.0' }), { care: 0 }, 'an agent from before');
  assert.deepEqual(C.parseHealth({ care: 2, health: HEALTH }), { care: 0 });
  const h = C.parseHealth({ care: 1, health: { permissions: { screen: false, camera: 'yes', firewall: true }, battery: 140, charging: 1, disk_free: -1, session: true, update_failed: 'rm -rf', apps: ['Mail'], wifi: 'Home' } });
  assert.deepEqual(h, { care: 1, permissions: { screen: false }, session: true });
  assert.deepEqual(C.parseHealth({ care: 1 }), { care: 1 });
  assert.equal(C.problemOf({ permissions: { screen: true, mic: false }, disk_free: 1 }, false), 'mic');
  assert.equal(C.problemOf({ update_failed: 'start' }, true), 'update');
  assert.equal(C.problemOf({ update_failed: 'start' }, false), '', 'it caught up');
  assert.equal(C.problemOf({ disk_free: 1e9 }, false), 'disk');
  assert.equal(C.problemOf({ battery: 5, charging: false }, false), 'battery');
  assert.equal(C.problemOf({ battery: 5, charging: true }, false), '');
  assert.equal(C.problemOf(null, true), '');
  assert.deepEqual(C.leftOpen(['Keynote', '', 7, 'x'.repeat(90), 'a\nb', 'c', 'd', 'e']), ['Keynote', 'x'.repeat(60), 'a b', 'c', 'd']);
});

test('health is kept and shown; a PC’s fewer permissions; an old agent and nothing known yet', async () => {
  const { w, l, at, here, ask, page } = await set();
  try {
    let p = await page();
    assert.deepEqual(p.health, { care: 1, ...HEALTH });
    assert.deepEqual([p.laptop.care, p.laptop.behind, p.laptop.problem, p.newest, p.healthAt], [true, true, '', '0.1.13', w.clock.now]);
    await here({ permissions: { camera: true, mic: false, other: false } });
    p = await page();
    assert.deepEqual(p.health.permissions, { camera: true, mic: false }, 'what it does not report is left out');
    assert.equal(must(await w.call('ada', 'GET', at + '/laptops')).laptops[0].problem, 'mic');

    must(await l.call('here', { laptop: l.id, version: '0.1.12' }));
    p = await page();
    assert.deepEqual([p.laptop.care, p.health, p.healthAt], [false, null, 0]);
    assert.deepEqual(await status(ask('lock')), [409, 'old_agent']);
    assert.deepEqual(await status(ask('update')), [409, 'old_agent']);

    const id = w.data('LabLaptop')[0];
    delete id.health; delete id.health_ms;
    p = await page();
    assert.deepEqual([p.laptop.care, p.health, p.requests], [null, null, []]);
  } finally { await w.close(); }
});

test('the list gives battery and charging to the owner and admins only, and only while the laptop is online', async () => {
  const { w, place, at, here } = await set();
  try {
    const row = async (who = 'ada') => must(await w.call(who, 'GET', at + '/laptops')).laptops[0];
    assert.deepEqual([(await row()).battery, (await row()).charging], [82, true]);
    must(await w.call('ada', 'POST', at + '/people', { email: emailOf('grace'), role: 'admin' }));
    must(await w.call('grace', 'POST', `/api/labs/${place}/accept`, {}));
    assert.equal((await row('grace')).battery, 82);

    must(await w.call('ada', 'POST', at + '/schedule', { email: emailOf('lin'), laptops: [w.data('LabLaptop')[0].laptop], days: [slot(w, 100)] }));
    for (const who of ['lin', 'sam']) {
      assert.equal((await w.call(who, 'GET', at + '/laptops')).status, 404, who);
      for (const path of ['/api/labs', at + '/mine']) {
        const r = await w.call(who, 'GET', path);
        assert.doesNotMatch(r.text, /"(battery|charging|health|healthAt)"/, who + ' ' + path);
      }
    }

    await here({ battery: undefined, charging: undefined });
    assert.ok(!('battery' in (await row())) && !('charging' in (await row())), 'none reported');
    await here();
    w.tick(10 * MIN);
    const away = await row();
    assert.deepEqual([away.online, 'battery' in away, 'charging' in away], [false, false, false]);
  } finally { await w.close(); }
});

test('asked, handed out once, started, done; History says who, which laptop and what', async () => {
  const { w, here, did, ask, page } = await set();
  try {
    const id = must(await ask('lock')).id;
    assert.deepEqual(await status(ask('sleep')), [409, 'care_waiting'], 'one at a time');
    let r = await here();
    assert.deepEqual(r.do, { id, name: 'lock' });
    assert.deepEqual(Object.keys(r).sort(), ['do', 'state', 'time']);
    assert.equal((await here()).do, undefined, 'never twice');
    assert.equal(w.data('LabCare')[0].state, 'started');
    assert.deepEqual(await status(ask('sleep')), [409, 'care_running']);
    assert.deepEqual(await status(ask('update')), [409, 'care_running']);
    assert.equal(must(await did(id, 'started')).state, 'linked');
    w.tick(2000);
    must(await did(id, 'done'));
    must(await did(id, 'failed', { reason: 'other' }));
    assert.equal(w.data('LabCare')[0].state, 'done', 'a finished request never changes');
    const p = await page();
    assert.deepEqual([p.requests[0].verb, p.requests[0].state, p.requests[0].by, p.requests[0].name], ['lock', 'done', 'ada@example.com', 'Ada']);
    assert.deepEqual(histories(w), [['lock', 'asked', '', 'ada@example.com'], ['lock', 'done', '', 'ada@example.com']]);
    assert.equal((await here()).do, undefined);
  } finally { await w.close(); }
});

test('a failure keeps a known reason; busy puts an update back and drops the rest', async () => {
  const { w, here, did, ask, page } = await set();
  try {
    let id = must(await ask('update')).id;
    assert.equal((await here()).do.name, 'update');
    must(await did(id, 'busy'));
    assert.equal((await page()).requests[0].state, 'waiting');
    assert.deepEqual((await here()).do, { id, name: 'update' }, 'the same one again');
    must(await did(id, 'failed', { reason: 'start' }));
    assert.deepEqual([(await page()).requests[0].state, (await page()).requests[0].reason], ['failed', 'start']);

    w.tick(1000);
    id = must(await ask('restart')).id;
    await here();
    must(await did(id, 'busy'));
    assert.deepEqual([(await page()).requests[0].state, (await page()).requests[0].reason], ['dropped', 'busy']);
    assert.equal((await here()).do, undefined);

    w.tick(1000);
    id = must(await ask('lock')).id;
    await here();
    must(await did(id, 'failed', { reason: 'the disk at /Users/lin is full' }));
    assert.equal((await page()).requests[0].reason, 'other');
    assert.ok(!JSON.stringify(w.data('LabCare')).includes('Users'));
  } finally { await w.close(); }
});

test('a session on the laptop or somebody else’s booking: an update waits, the rest is refused', async () => {
  const { w, at, here, ask } = await set();
  try {
    must(await w.call('ada', 'POST', at + '/schedule', { email: emailOf('lin'), laptops: [w.data('LabLaptop')[0].laptop], days: [slot(w, 1, 2)] }));
    const lock = must(await ask('lock')).id;              // asked before the booking starts
    w.tick(HOUR + 1000);
    assert.equal((await here()).do, undefined, 'not during somebody’s booking');
    w.tick(11 * MIN);
    for (const verb of ['restart', 'restart_agent', 'lock', 'sleep', 'reset']) assert.deepEqual(await status(ask(verb)), [409, 'in_use'], verb);
    assert.equal(w.data('LabCare').find((r) => r.care_id === lock).state, 'dropped', 'it gave up after ten minutes');
    const update = must(await ask('update')).id;
    assert.equal((await here()).do, undefined);
    w.tick(3 * HOUR);
    assert.equal((await here({ session: true })).do, undefined, 'a session still runs');
    assert.deepEqual(await status(ask('reset')), [409, 'session']);
    assert.deepEqual((await here()).do, { id: update, name: 'update' });
  } finally { await w.close(); }
});

test('the admin’s own booking does not stop their request; another admin’s does', async () => {
  const { w, at, here, ask } = await set();
  try {
    // LA13: an admin books nothing any more; one they hold from before becoming one still counts.
    must(await w.call('ada', 'POST', at + '/schedule', { email: emailOf('ada').replace('ada', 'grace'), laptops: [w.data('LabLaptop')[0].laptop], days: [slot(w, 0.01)] }));
    must(await w.call('ada', 'POST', at + '/people', { email: emailOf('grace'), role: 'admin' }));
    must(await w.call('grace', 'POST', at + '/accept', {}));
    w.tick(MIN);
    await here();
    assert.deepEqual(await status(ask('lock')), [409, 'in_use']);
    const id = must(await ask('lock', 'grace')).id;
    assert.deepEqual((await here()).do, { id, name: 'lock' });
  } finally { await w.close(); }
});

test('requests that run out: ten minutes, seven days, and no answer in fifteen minutes', async () => {
  const { w, here, did, ask, page } = await set();
  try {
    const reset = must(await ask('reset')).id;
    w.tick(10 * MIN);
    assert.equal((await page()).requests[0].state, 'dropped');
    assert.equal((await here()).do, undefined);
    assert.deepEqual(histories(w), [['reset', 'asked', '', 'ada@example.com'], ['reset', 'dropped', '', 'ada@example.com']]);
    assert.equal(must(await did(reset, 'done')).state, 'linked');
    assert.equal((await page()).requests[0].state, 'dropped', 'it was never handed out');

    const update = must(await ask('update')).id;
    w.tick(7 * DAY - MIN);
    assert.equal((await page()).requests[0].state, 'waiting');
    w.tick(2 * MIN);
    assert.equal((await page()).requests[0].state, 'dropped');
    assert.equal(w.data('LabCare').find((r) => r.care_id === update).state, 'dropped');

    const restart = must(await ask('restart')).id;
    await here();
    w.tick(15 * MIN);
    assert.deepEqual([(await page()).requests[0].state, (await page()).requests[0].reason], ['failed', 'no_answer']);
    must(await did(restart, 'done'));
    assert.equal((await page()).requests[0].state, 'done', 'a late answer still counts');
  } finally { await w.close(); }
});

test('cancel only while waiting', async () => {
  const { w, mine, here, ask, page } = await set();
  try {
    const cancel = (id, who = 'ada') => w.call(who, 'DELETE', `${mine}/care/${id}`, {});
    const id = must(await ask('update')).id;
    must(await cancel(id));
    assert.equal((await page()).requests[0].state, 'cancelled');
    assert.equal((await here()).do, undefined);
    assert.deepEqual(await status(cancel(id)), [409, 'not_waiting']);
    const next = must(await ask('lock')).id;
    await here();
    assert.deepEqual(await status(cancel(next)), [409, 'started']);
    assert.equal((await cancel('0'.repeat(32))).status, 404);
    assert.equal((await cancel('x')).status, 404);
  } finally { await w.close(); }
});

test('only an owner or admin of this lab: not a host, not another lab’s admin, not a stranger or another site', async () => {
  const { w, at, mine, here, ask } = await set();
  try {
    must(await w.call('ada', 'POST', at + '/schedule', { email: emailOf('lin'), laptops: [w.data('LabLaptop')[0].laptop], days: [slot(w, 100)] }));
    const other = must(await w.call('grace', 'POST', '/api/labs', { name: 'Two', link: linkFor(w, 'grace') })).place;
    const id = must(await ask('update')).id;
    const calls = [['GET', mine], ['POST', mine + '/care', { verb: 'lock' }], ['DELETE', `${mine}/care/${id}`, {}], ['POST', at + '/care/update-all', {}]];
    for (const who of ['lin', 'grace', 'sam']) {
      for (const [method, path, body] of calls) assert.deepEqual(await status(w.call(who, method, path, body)), [404, 'not_found'], who + ' ' + method + ' ' + path);
    }
    // Their own lab's address with this lab's laptop.
    const theirs = mine.replace(at, `/api/labs/${other}`);
    assert.equal((await w.call('grace', 'GET', theirs)).status, 404);
    assert.equal((await w.call('grace', 'POST', theirs + '/care', { verb: 'lock' })).status, 404);
    assert.deepEqual(await status(w.call('', 'POST', mine + '/care', { verb: 'lock' })), [401, 'signed_out']);
    assert.deepEqual(await status(w.call('out', 'POST', mine + '/care', { verb: 'lock' })), [403, 'labs_domain']);
    assert.deepEqual(await status(w.call('ada', 'POST', mine + '/care', { verb: 'lock' }, {})), [403, 'forbidden']);
    assert.deepEqual(await status(w.call('ada', 'DELETE', `${mine}/care/${id}`, {}, {})), [403, 'forbidden']);
    assert.equal(w.data('LabCare').length, 1);
  } finally { await w.close(); }
});

test('an unknown request is refused, and at most twenty for a laptop in an hour', async () => {
  const { w, mine, ask } = await set();
  try {
    for (const verb of ['shutdown', 'open', 'LOCK', '', undefined, ['lock']]) assert.deepEqual(await status(w.call('ada', 'POST', mine + '/care', { verb })), [400, 'bad_request'], String(verb));
    assert.equal(w.data('LabCare').length, 0);
    for (let i = 0; i < 20; i++) {
      const id = must(await ask('lock')).id;
      must(await w.call('ada', 'DELETE', `${mine}/care/${id}`, {}));
      w.tick(1000);
    }
    assert.deepEqual(await status(ask('lock')), [429, 'too_many']);
    w.tick(HOUR);
    must(await ask('lock'));
  } finally { await w.close(); }
});

test('did: signed, once, and only for this laptop’s own requests', async () => {
  const { w, place, l, here, ask } = await set();
  try {
    const second = await joined(w, place, 'Lab-05');
    const id = must(await ask('lock')).id;
    await here();
    const sent = l.sign('did', { laptop: l.id, id, state: 'done' });
    assert.equal((await second.call('did', { laptop: second.id, id, state: 'done' })).status, 404, 'another laptop’s id');
    assert.equal((await second.call('did', { laptop: l.id, id, state: 'done' })).status, 401, 'another laptop’s key');
    assert.equal(w.data('LabCare')[0].state, 'started');
    assert.equal((await l.post(sent)).status, 200);
    assert.deepEqual(await status(l.post(sent)), [401, 'replay']);
    for (const body of [{ laptop: l.id, id, state: 'maybe' }, { laptop: l.id, id: 'x', state: 'done' }, { laptop: l.id, state: 'done' }]) {
      assert.deepEqual(await status(l.call('did', body)), [400, 'bad_request']);
    }
    assert.equal((await l.call('did', { laptop: l.id, id: 'f'.repeat(32), state: 'done' })).status, 404);
  } finally { await w.close(); }
});

test('a removed laptop, one that left and a deleted lab get nothing', async () => {
  const { w, at, mine, l, here, did, ask } = await set();
  try {
    const id = must(await ask('update')).id;
    must(await w.call('ada', 'DELETE', mine, {}));
    const r = must(await l.call('here', { laptop: l.id, version: '0.1.12', care: 1, health: HEALTH }));
    assert.deepEqual([r.state, r.do], ['removed', undefined]);
    assert.equal(must(await did(id, 'done')).state, 'removed');
    assert.equal(w.data('LabCare')[0].state, 'cancelled', 'taken back with the laptop, and `did` does not change it');
    assert.equal((await w.call('ada', 'GET', mine)).status, 404);
    assert.equal((await ask('lock')).status, 404);
    assert.deepEqual(must(await w.call('ada', 'POST', at + '/care/update-all', {})).asked, []);
  } finally { await w.close(); }
});

test('update all asks each laptop that is behind, once; the list says where each stands', async () => {
  const { w, place, at, here } = await set();
  try {
    const current = await joined(w, place, 'Lab-05'), old = await joined(w, place, 'Lab-06'), behind = await joined(w, place, 'Lab-07');
    const say = (l, version, care = 1) => l.call('here', { laptop: l.id, version, ...(care ? { care, health: HEALTH } : {}) }).then(must);
    await say(current, '0.1.13');
    await say(old, '0.1.11', 0);
    await say(behind, '0.1.12');
    const asked = must(await w.call('ada', 'POST', at + '/care/update-all', {})).asked;
    assert.equal(asked.length, 2);
    assert.deepEqual(must(await w.call('ada', 'POST', at + '/care/update-all', {})).asked, [], 'already waiting');
    const list = must(await w.call('ada', 'GET', at + '/laptops'));
    assert.equal(list.newest, '0.1.13');
    assert.deepEqual(list.laptops.map((p) => [p.name, p.behind, p.care, p.requests.length]), [['Lab-04', true, true, 1], ['Lab-05', false, true, 0], ['Lab-06', true, false, 0], ['Lab-07', true, true, 1]]);
    await here();
    assert.deepEqual(must(await w.call('ada', 'GET', at + '/laptops')).laptops[0].requests, [{ verb: 'update', state: 'started' }]);
  } finally { await w.close(); }
});

test('the newest version is read at most every ten minutes; when it cannot be, nothing is behind and Update is not offered', async () => {
  const { w, at, ask, page } = await set();
  try {
    w.published.version = '';
    w.tick(11 * MIN);
    let p = await page();
    assert.deepEqual([p.newest, p.laptop.behind], ['', false]);
    assert.deepEqual(await status(ask('update')), [409, 'no_version']);
    assert.deepEqual(await status(w.call('ada', 'POST', at + '/care/update-all', {})), [409, 'no_version']);
    const reads = w.published.reads;
    w.published.version = '0.1.14';
    await page();
    assert.equal(w.published.reads, reads, 'a failure is held too');
    w.tick(10 * MIN);
    p = await page();
    assert.deepEqual([p.newest, p.laptop.behind, w.published.reads], ['0.1.14', true, reads + 1]);
    w.published.version = '<html>404</html>';
    w.tick(10 * MIN);
    assert.equal((await page()).newest, '');
    w.published.version = '0.1.12';
    w.tick(10 * MIN);
    assert.deepEqual(await status(ask('update')), [409, 'newest']);
  } finally { await w.close(); }
});

test('the apps a reset left open are shown for an hour and never written or logged', async () => {
  const said = [];
  const real = { log: console.log, error: console.error, warn: console.warn };
  for (const k of Object.keys(real)) console[k] = (...a) => said.push(a.join(' '));
  const { w, here, did, ask, page } = await set();
  try {
    let id = must(await ask('reset')).id;
    await here();
    must(await did(id, 'done', { left_open: ['Secret Notes', 'Keynote'] }));
    assert.deepEqual((await page()).requests[0].leftOpen, ['Secret Notes', 'Keynote']);
    for (const table of ['LabCare', 'LabHistory', 'LabLaptop']) assert.ok(!JSON.stringify(w.data(table)).includes('Secret Notes'), table);
    w.tick(HOUR);
    assert.equal((await page()).requests[0].leftOpen, undefined);
    // Only after a reset.
    w.tick(1000);
    id = must(await ask('lock')).id;
    await here();
    must(await did(id, 'done', { left_open: ['Secret Notes'] }));
    assert.equal((await page()).requests[0].leftOpen, undefined);
    assert.ok(!said.join('\n').includes('Secret Notes'));
    assert.ok(!said.join('\n').includes('@example.com'));
  } finally { Object.assign(console, real); await w.close(); }
});

test('two servers hand one request out once, and agree about it', async () => {
  const { w, l, mine, here, ask } = await set();
  try {
    const other = await w.server();
    const id = must(await ask('lock')).id;
    assert.deepEqual((await here()).do, { id, name: 'lock' });
    const r = must(await l.post(l.sign('here', { laptop: l.id, version: '0.1.12', care: 1, health: HEALTH }), other));
    assert.equal(r.do, undefined);
    assert.deepEqual(await status(other.call('ada', 'POST', mine + '/care', { verb: 'sleep' })), [409, 'care_running']);
  } finally { await w.close(); }
});

test('LabCare or the new columns not made: memory in Development, 503 in Production, and the laptop is still seen', async () => {
  const { w, l, mine } = await set({ missing: ['LabCare'] });
  try {
    must(await w.call('ada', 'POST', mine + '/care', { verb: 'lock' }));
    assert.equal(w.data('LabCare').length, 0);
    const prod = { 'x-greenroom': '1', 'x-zc-environment': 'Production' };
    assert.equal((await w.call('ada', 'GET', mine, undefined, prod)).status, 503);
    assert.equal((await w.call('ada', 'POST', mine + '/care', { verb: 'sleep' }, prod)).status, 503);
    w.tick(MIN);
    const sent = l.sign('here', { laptop: l.id, version: '0.1.12', care: 1, health: HEALTH });
    assert.equal((await w.send('POST', sent.path, { ...sent.headers, 'x-zc-environment': 'Production' }, sent.text)).status, 503);
    assert.equal(w.data('LabLaptop')[0].seen, w.clock.now);
  } finally { await w.close(); }
});

test('removing a laptop, or its leaving, takes back what was waiting, and History has only the leaving', async () => {
  for (const how of ['removed', 'left']) {
    const { w, l, mine, ask } = await set();
    try {
      must(await ask('update')); must(await ask('lock'));
      must(how === 'removed' ? await w.call('ada', 'DELETE', mine, {}) : await l.call('leave', { laptop: l.id }));
      assert.deepEqual(w.data('LabCare').map((r) => r.state), ['cancelled', 'cancelled'], how);
      assert.deepEqual(histories(w).map((h) => h[1]), ['asked', 'asked'], how);
    } finally { await w.close(); }
  }
});
