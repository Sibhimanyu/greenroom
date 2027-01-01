// A laptop's status in the Catalyst Cache (docs/specs/lab-crew.md CR42): the row is written seldom, readers take the newer of the two, and a
// cache that is out leaves everything as it was. A pretend Cache segment, which two servers share.
'use strict';
const test = require('node:test');
const assert = require('node:assert');
const { studio, here, must, HOUR, HEALTH } = require('./helpers-live');

// Catalyst's segment: put, get, delete. `down` true: every call fails.
function segment(clock) {
  const m = new Map();
  const seg = {
    down: false, gets: 0, puts: 0, dels: 0, map: m,
    async put(key, str, hours) { if (seg.down) throw new Error('cache out'); seg.puts++; assert.ok(key.length <= 50 && Number.isInteger(hours) && hours >= 1 && hours <= 48); m.set(key, { str, until: clock() + hours * HOUR }); },
    async get(key) { if (seg.down) throw new Error('cache out'); seg.gets++; const e = m.get(key); return e && e.until > clock() ? { cache_value: e.str } : { cache_value: null }; },
    async delete(key) { if (seg.down) throw new Error('cache out'); seg.dels++; m.delete(key); },
  };
  return seg;
}

async function setup({ cache = true, laptops = 1, missingColumns } = {}) {
  let s = null;
  const seg = segment(() => (s ? s.w.clock.now : 0));
  s = await studio({ laptops, app: cache ? { cacheSegment: seg } : {} });
  s.seg = seg;
  s.row = (i = 0) => s.w.data('LabLaptop').find((r) => r.laptop === s.ids[i]);
  s.writes = () => s.w.fake.ops.filter((o) => o[0] === 'update' && o[1] === 'LabLaptop').length;
  s.reads = () => s.w.fake.queries.filter((q) => / FROM LabLaptop /.test(q)).length;
  s.seenOn = async (on = s.w) => {
    const board = must(await on.call('ada', 'GET', `/api/labs/${s.place}/laptops`));
    return board.laptops.find((l) => l.laptop === s.ids[0]);
  };
  // A minute passes and the laptop says it is there.
  s.minute = async (more) => { s.w.tick(60000); must(await here(s.laptops[0], more)); };
  return s;
}

test('a check-in goes to the cache, and the row is written only when something lasting is new or it is six hours old', async () => {
  const s = await setup();
  try {
    await s.minute();
    const before = s.writes(), rowSeen = s.row().seen;
    for (let i = 0; i < 30; i++) await s.minute({ health: { ...HEALTH, battery: 90 - i, charging: i % 2 === 0, disk_free: 1e10 - i } });
    assert.equal(s.writes(), before, 'battery, charging and disk are the cache’s alone');
    assert.equal(s.row().seen, rowSeen);
    const value = JSON.parse(s.seg.map.get('lap:' + s.ids[0]).str);
    assert.deepStrictEqual(Object.keys(value).sort(), ['health', 'seen']);
    assert.equal(value.seen, s.w.clock.now);
    assert.equal(value.health.battery, 61);
    // Read as the newer of the two.
    s.w.tick(11000);
    const shown = await s.seenOn();
    assert.equal(shown.online, true);
    assert.equal(shown.seen, value.seen);
    assert.equal(shown.battery, 61);
    // Each lasting thing is written once, and only once.
    for (const more of [{ version: '0.3.0' }, { version: '0.3.0', health: { ...HEALTH, session: true } }, { version: '0.3.0', health: { permissions: { screen: false }, session: true } },
      { version: '0.3.0', health: { permissions: { screen: false }, session: true, update_failed: 'download' } }]) {
      const n = s.writes();
      await s.minute(more); await s.minute(more);
      assert.equal(s.writes(), n + 1, JSON.stringify(more));
    }
    assert.equal(s.row().version, '0.3.0');
    // Six hours.
    const same = { version: '0.3.0', health: { permissions: { screen: false }, session: true, update_failed: 'download' } };
    const at = s.row().seen, n = s.writes();
    while (s.w.clock.now - at < 6 * HOUR - 60000) await s.minute(same);
    assert.equal(s.writes(), n);
    await s.minute(same);
    assert.equal(s.writes(), n + 1);
    assert.equal(s.row().seen, s.w.clock.now);
  } finally { await s.w.close(); }
});

test('a laptop back after being offline is written at once; a cache miss leaves the row to speak, never removing the laptop', async () => {
  const s = await setup();
  try {
    await s.minute();
    s.w.tick(20 * 60000);
    s.seg.map.clear();
    assert.equal((await s.seenOn()).online, false);
    const n = s.writes();
    await s.minute();
    assert.equal(s.writes(), n + 1);
    assert.equal(s.row().seen, s.w.clock.now);
    // Evicted while online: a server that holds nothing of it has the row, and the laptop stays listed.
    s.w.tick(11000);
    s.seg.map.clear();
    const l = await s.seenOn(await s.w.server());
    assert.equal(l.seen, s.row().seen);
    assert.equal(l.online, true);
  } finally { await s.w.close(); }
});

test('the cache out: every check-in is written to the row, in one write, and it goes back to the cache when that returns', async () => {
  const s = await setup();
  try {
    await s.minute();
    s.seg.down = true;
    for (let i = 0; i < 8; i++) { const n = s.writes(); await s.minute(); assert.equal(s.writes(), n + 1); assert.equal(s.row().seen, s.w.clock.now); }
    assert.equal((await s.seenOn()).online, true);
    s.seg.down = false;
    s.w.tick(20000);
    await s.minute();
    const n = s.writes();
    for (let i = 0; i < 5; i++) await s.minute();
    assert.equal(s.writes(), n);
  } finally { await s.w.close(); }
});

test('without a segment every check-in is written, and a table without the health columns still has the laptop as seen', async () => {
  const s = await setup({ cache: false });
  try {
    await s.minute();
    const n = s.writes();
    await s.minute(); await s.minute();
    assert.equal(s.writes(), n + 2);
    assert.equal(s.seg.puts, 0);
  } finally { await s.w.close(); }
  const u = await setup({ cache: false });
  try {
    const row = u.row();
    delete row.health; delete row.health_ms;
    await u.minute();
    assert.equal(u.row().seen, u.w.clock.now);
    assert.ok(u.row().health);
  } finally { await u.w.close(); }
});

test('two servers share what the cache holds', async () => {
  const s = await setup();
  try {
    const other = await s.w.server();
    await s.minute();
    for (let i = 0; i < 5; i++) await s.minute({ health: { ...HEALTH, battery: 50 - i } });
    const l = await s.seenOn(other);
    assert.equal(l.seen, s.w.clock.now);
    assert.equal(l.battery, 46);
    // The other server takes the next check-in: nothing lasting changed, so no row.
    const n = s.writes();
    s.w.tick(60000);
    must(await here({ ...s.laptops[0], call: (what, body) => s.laptops[0].post(s.laptops[0].sign(what, body), other), id: s.ids[0] }));
    assert.equal(s.writes(), n);
  } finally { await s.w.close(); }
});

test('a removed laptop’s key goes, and a late check-in does not bring it back', async () => {
  const s = await setup();
  try {
    await s.minute();
    assert.ok(s.seg.map.has('lap:' + s.ids[0]));
    must(await s.w.call('ada', 'DELETE', `/api/labs/${s.place}/laptops/${s.ids[0]}`));
    assert.equal(s.seg.map.has('lap:' + s.ids[0]), false);
    s.w.tick(1000);
    assert.equal(must(await here(s.laptops[0])).state, 'removed');
    assert.equal(s.seg.map.has('lap:' + s.ids[0]), false);
    assert.equal(s.row().state, 'removed');
    assert.deepStrictEqual(must(await s.w.call('ada', 'GET', `/api/labs/${s.place}/laptops`)).laptops, []);
  } finally { await s.w.close(); }
});

const beatOn = (s, on) => here({ id: s.ids[0], call: (what, body) => s.laptops[0].post(s.laptops[0].sign(what, body), on) });

test('what is held answers for 70 seconds, then a get every 30 seconds, or every 2 minutes for a laptop long gone, and one at a time', async () => {
  const s = await setup();
  try {
    const other = await s.w.server();
    await s.minute();
    const gets = async (ms, on = s.w) => { s.w.tick(ms); const g = s.seg.gets; await s.seenOn(on); return s.seg.gets - g; };
    assert.equal(await gets(69000), 0, 'its own put is young enough');
    assert.equal(await gets(2000), 1);
    assert.equal(await gets(29000), 0);
    assert.equal(await gets(1000), 1);
    assert.equal(await gets(10 * 60000), 1);
    assert.equal(await gets(119000), 0, 'long gone');
    assert.equal(await gets(1000), 1);
    // A server that holds nothing: everybody who asks while a get is out shares it.
    const g = s.seg.gets;
    await Promise.all([1, 2, 3, 4, 5].map(() => s.seenOn(other)));
    assert.ok(s.seg.gets - g <= 1, 'gets: ' + (s.seg.gets - g));
  } finally { await s.w.close(); }
});

test('a session is not refused as offline from what is held, and a removal is seen at once', async () => {
  const s = await setup();
  try {
    const other = await s.w.server();
    await s.minute();
    s.w.tick(20 * 60000);
    assert.equal((await s.seenOn(other)).online, false);     // `other` now holds the old value, and would not get again for 2 minutes
    await s.minute();                                        // back, on this server: its row is written
    s.row().seen = 1; s.row().health_ms = 1;                 // as if only the cache knew
    assert.equal((await s.seenOn(other)).online, false, 'held');
    must(await s.start('ada', {}, other));
    // Removed here: its key goes and this process holds nothing; the other reads the row.
    must(await s.w.call('ada', 'DELETE', `/api/labs/${s.place}/laptops/${s.ids[0]}`));
    for (const on of [s.w, other]) assert.deepStrictEqual(must(await on.call('ada', 'GET', `/api/labs/${s.place}/laptops`)).laptops, []);
  } finally { await s.w.close(); }
});

// List prices (owner, 2027-01-01), dollars a call.
const PRICE = { gets: 0.00004, puts: 0.00006, rowReads: 0.00006, rowWrites: 0.00008 };
const cost = (n) => Object.entries(PRICE).reduce((a, [k, p]) => a + n[k] * p, 0);

test('what an hour of one laptop costs: unwatched, watched, two servers, and switched off', async () => {
  // `minutes` of time in steps of 10 seconds. The laptop checks in each minute (`on` says to which server, or none); `watch` asks for the list each step.
  const run = async ({ on, watch = false, minutes = 240, off = false }) => {
    const s = await setup();
    try {
      const servers = [s.w, await s.w.server()];
      await s.minute(); await s.minute();
      if (on) { for (let i = 0; i < 2; i++) { s.w.tick(60000); must(await beatOn(s, servers[on(i)])); } }
      const start = { gets: s.seg.gets, puts: s.seg.puts, rowReads: s.reads(), rowWrites: s.writes() };
      let checks = 0;
      for (let step = 1; step <= minutes * 6; step++) {
        s.w.tick(10000);
        if (!off && step % 6 === 0) { must(await beatOn(s, servers[on ? on(checks) : 0])); checks++; }
        if (watch) await s.seenOn();
      }
      const per = (n, from) => Math.round((n - from) / (minutes / 60) * 100) / 100;
      return { gets: per(s.seg.gets, start.gets), puts: per(s.seg.puts, start.puts), rowReads: per(s.reads(), start.rowReads), rowWrites: per(s.writes(), start.rowWrites) };
    } finally { await s.w.close(); }
  };
  const alternate = (i) => i % 2;
  // Before CR42 a check-in read the row once and wrote it twice, and a list read the rows.
  const cases = [
    ['one server, unwatched', await run({}), { gets: 0, puts: 0, rowReads: 60, rowWrites: 120 }],
    ['one server, watched', await run({ watch: true }), { gets: 0, puts: 0, rowReads: 420, rowWrites: 120 }],
    ['two servers, alternating, one watched', await run({ on: alternate, watch: true }), { gets: 0, puts: 0, rowReads: 420, rowWrites: 120 }],
    ['off for an hour, watched', await run({ watch: true, off: true, minutes: 60 }), { gets: 0, puts: 0, rowReads: 360, rowWrites: 0 }],
  ];
  for (const [name, now, before] of cases) console.log(name, JSON.stringify(now), '$' + cost(now).toFixed(5), 'before', '$' + cost(before).toFixed(5));
  const [one, watched, two, gone] = cases.map((c) => c[1]);
  for (const [, now, before] of cases.slice(0, 3)) assert.ok(cost(now) < cost(before));
  assert.equal(one.gets, 0);
  assert.equal(watched.gets, 0);
  assert.ok(two.gets <= 60, 'two: ' + two.gets);
  assert.ok(gone.gets <= 45, 'off: ' + gone.gets);
  assert.equal(gone.puts, 0);
});
