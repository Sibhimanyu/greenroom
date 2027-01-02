'use strict';
// A laptop's status (seen, and what it says of itself) between its rows (docs/specs/lab-crew.md CR42): the Catalyst Cache holds the newest,
// one key a laptop, and the LabLaptop row is written only when the laptop comes back, when something that lasts changes, and every 6 hours.
// Readers never see the difference: labs-store.js puts every LabLaptop row it reads through `merge`, which takes the newer of the two.
// `cache`: makeStatusCache's, or null (no segment): then every check-in is written to the row. Only seen and health are cached.
const L = require('./labs-rules');
const C = require('./labs-care-rules');
const { makeLiveCache } = require('./live-cache');

const TTL_HOURS = 48;
// A get costs nearly what a row does, and a laptop checks in once a minute: what this process last put or got answers without one while its
// `seen` is under HELD_MS old. Past that, one get at most every RECENT_MS, or GONE_MS for a laptop not seen for RECENT_SEEN (when it comes back
// its row is written, and the row is read anyway).
const HELD_MS = 70000;
const RECENT_MS = 30000;
const GONE_MS = 120000;
const RECENT_SEEN = 10 * 60000;
const ROW_EVERY = 6 * 3600 * 1000;
const VOLATILE = ['battery', 'charging', 'disk_free', 'screen', 'locked', 'on_battery'];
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
  const memo = new Map();              // laptop -> {value, got: when it was last put or got, pending}
  const gone = new Set();              // removed here: a late check-in does not put its key back
  const entry = (laptop) => {
    let e = memo.get(laptop);
    if (!e) {
      if (memo.size >= MEMO_MAX) memo.clear();
      e = { value: null, got: -Infinity, pending: null };
      memo.set(laptop, e);
    }
    return e;
  };
  // A miss, or a cache that is out, takes nothing away: what was seen was seen.
  const keep = (e, value) => { if (value && num(value.seen) > 0 && !(e.value && e.value.seen > value.seen)) e.value = value; e.got = clock(); };

  // `rowSeen`: what the row says. `fresh`: ask now, whatever is held.
  function read(laptop, rowSeen, fresh = false) {
    const e = entry(laptop), now = clock();
    if (!fresh) {
      const held = e.value ? e.value.seen : 0;
      if (held && now - held < HELD_MS) return e.value;
      if (now - e.got < (now - Math.max(held, rowSeen) < RECENT_SEEN ? RECENT_MS : GONE_MS)) return e.value;
    }
    // One get at a time: who comes meanwhile shares it.
    e.pending ||= cache.get(keyOf(laptop)).then((v) => { keep(e, v); e.pending = null; return e.value; });   // get never throws
    return e.pending;
  }
  function newest(r, v) {
    if (!v) return;
    if (num(v.seen) > num(r.seen)) r.seen = num(v.seen);
    if (v.health && num(v.seen) > num(r.health_ms)) { r.health = JSON.stringify(v.health); r.health_ms = num(v.seen); }
  }

  // LabLaptop rows as read from the table -> the same rows, each with the newer status of the two. What the row itself says stays in `stored`.
  // A miss leaves the row as it is. A removed laptop's row is not looked up.
  async function merge(rows) {
    for (const r of rows) r.stored = { seen: num(r.seen), hasHealth: r.health !== undefined, health: r.health, version: r.version };
    if (!cache) return rows;
    await Promise.all(rows.filter((r) => r.state === 'linked').map(async (r) => newest(r, await read(r.laptop, num(r.seen)))));
    return rows;
  }

  // Before a laptop is called offline: asked now, never from what is held.
  async function freshen(rows) {
    if (cache) await Promise.all(rows.map(async (r) => newest(r, await read(r.laptop, num(r.seen), true))));
  }

  // One check-in. `laptop`: its row as merged; `write(patch)` updates that row.
  async function here(laptop, { version, health, now }, write) {
    let shared = false;
    if (cache && !gone.has(laptop.laptop)) {
      const value = { seen: now, health };
      shared = await cache.putShared(keyOf(laptop.laptop), value, { ttlHours: TTL_HOURS });
      if (shared) keep(entry(laptop.laptop), value);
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

  return { merge, freshen, here, drop };
}

module.exports = { makeLaptopStatus, makeStatusCache, keyOf, ROW_EVERY, HELD_MS, RECENT_MS, GONE_MS };
