'use strict';
// A laptop's status (seen, and what it says of itself) between its rows (docs/specs/lab-crew.md CR42): the Catalyst Cache holds the newest,
// one key a laptop, and the LabLaptop row is written only when the laptop comes back, when something that lasts changes, and every 6 hours.
// Readers never see the difference: labs-store.js puts every LabLaptop row it reads through `merge`, which takes the newer of the two.
// `cache`: makeStatusCache's, or null (no segment): then every check-in is written to the row. Only seen and health are cached.
const L = require('./labs-rules');
const C = require('./labs-care-rules');
const { makeLiveCache } = require('./live-cache');

const TTL_HOURS = 48;
const MEMO_MS = 10000;                 // a list of many laptops asked often reads the cache this seldom
const ROW_EVERY = 6 * 3600 * 1000;
const VOLATILE = ['battery', 'charging', 'disk_free'];
const MEMO_MAX = 5000;

const { num } = L;
const keyOf = (laptop) => 'lap:' + laptop;
// What in a health report is worth a row of its own.
const lasting = (health) => { const h = { ...health }; for (const k of VOLATILE) delete h[k]; return JSON.stringify(h); };

// live-cache.js over the segment, plus the one thing it does not say: whether Catalyst itself took a write. Its `put` answers true when only
// this process's Map has the value (the cache failed, or its breaker is open), and another server would never see that.
function makeStatusCache({ segment, sdkFor, clock = Date.now, log }) {
  const took = new Set();
  const real = () => {
    const s = typeof segment === 'object' ? segment : sdkFor && sdkFor() && sdkFor().cache().segment(segment);
    if (!s) throw new Error('no segment');
    return s;
  };
  const cache = makeLiveCache({
    clock, ...(log ? { log } : {}),
    segment: {
      put: async (key, str, hours) => { await real().put(key, str, hours); took.add(key); },
      get: async (key) => real().get(key),
      delete: async (key) => real().delete(key),
    },
  });
  async function putShared(key, value, { ttlHours }) {
    took.delete(key);
    return (await cache.put(key, value, { ttlHours })) && took.has(key) && (await cache.healthy());
  }
  return { get: cache.get, del: cache.del, putShared };
}

function makeLaptopStatus({ cache = null, clock = Date.now } = {}) {
  const memo = new Map();              // laptop -> {at, value}
  const gone = new Set();              // removed here: a late check-in does not put its key back
  const remember = (laptop, value) => { if (memo.size >= MEMO_MAX) memo.clear(); memo.set(laptop, { at: clock(), value }); };

  async function read(laptop) {
    const kept = memo.get(laptop);
    if (kept && clock() - kept.at < MEMO_MS) return kept.value;
    const v = await cache.get(keyOf(laptop));          // never throws: a failure is a miss
    const value = v && num(v.seen) > 0 ? v : null;
    remember(laptop, value);
    return value;
  }

  // LabLaptop rows as read from the table -> the same rows, each with the newer status of the two. What the row itself says stays in `stored`.
  // A miss leaves the row as it is. A removed laptop's row is not looked up.
  async function merge(rows) {
    for (const r of rows) r.stored = { seen: num(r.seen), hasHealth: r.health !== undefined, health: r.health, version: r.version };
    if (!cache) return rows;
    await Promise.all(rows.filter((r) => r.state === 'linked').map(async (r) => {
      const v = await read(r.laptop);
      if (!v) return;
      if (num(v.seen) > num(r.seen)) r.seen = num(v.seen);
      if (v.health && num(v.seen) > num(r.health_ms)) { r.health = JSON.stringify(v.health); r.health_ms = num(v.seen); }
    }));
    return rows;
  }

  // One check-in. `laptop`: its row as merged; `write(patch)` updates that row.
  async function here(laptop, { version, health, now }, write) {
    let shared = false;
    if (cache && !gone.has(laptop.laptop)) {
      const value = { seen: now, health };
      shared = await cache.putShared(keyOf(laptop.laptop), value, { ttlHours: TTL_HOURS });
      if (shared) remember(laptop.laptop, value);
    }
    const stored = laptop.stored || { seen: num(laptop.seen), hasHealth: false };
    const before = C.readHealth(stored.health);
    const changed = !stored.hasHealth || !before || lasting(before) !== lasting(health) || (!!version && version !== stored.version);
    if (shared && !changed && L.online(laptop, now) && now - stored.seen < ROW_EVERY) return;
    const seen = { seen: now, ...(version ? { version } : {}) };
    const more = { health: JSON.stringify(health), health_ms: now };
    // One write. A table without the health columns yet still has the laptop as seen.
    if (stored.hasHealth) {
      try { await write({ ...seen, ...more }); return; } catch (_) { /* apart, below */ }
    }
    await write(seen);
    await write(more);
  }

  // The laptop was removed, or left.
  async function drop(laptop) {
    if (gone.size >= MEMO_MAX) gone.clear();
    gone.add(laptop);
    memo.delete(laptop);
    if (cache) await cache.del(keyOf(laptop));
  }

  return { merge, here, drop };
}

module.exports = { makeLaptopStatus, makeStatusCache, keyOf, ROW_EVERY, MEMO_MS };
