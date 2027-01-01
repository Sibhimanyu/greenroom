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
    // Evicted while online: the row is what is known, and the laptop stays listed.
    s.w.tick(11000);
    s.seg.map.clear();
    const l = await s.seenOn();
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

test('reads and writes of the table for one laptop in an hour of check-ins, before and after', async () => {
  const count = async (cache, hours) => {
    const s = await setup({ cache });
    try {
      await s.minute();
      const start = { w: s.writes(), r: s.reads(), g: s.seg.gets, p: s.seg.puts };
      for (let i = 0; i < 60 * hours; i++) await s.minute({ health: { ...HEALTH, battery: 80 - (i % 50) } });
      return { rowWrites: (s.writes() - start.w) / hours, rowReads: (s.reads() - start.r) / hours, cacheGets: (s.seg.gets - start.g) / hours, cachePuts: (s.seg.puts - start.p) / hours };
    } finally { await s.w.close(); }
  };
  const without = await count(false, 12), with_ = await count(true, 12);
  console.log('per laptop-hour, no segment', without, 'with the cache', with_);
  assert.equal(without.rowWrites, 60);          // it was 120: two writes a check-in
  assert.ok(with_.rowWrites <= 0.25);
  assert.equal(with_.rowReads, without.rowReads);
  assert.equal(with_.cachePuts, 60);
});
