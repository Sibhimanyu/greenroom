'use strict';
// The shared live-state client (resilient-cloud-design.md section 2, Phase 1): a thin wrapper over the Catalyst Cache segment.
// Every method returns a Promise and never throws to its caller: a failure is logged and answered as a miss / false.
//
//   get(key) -> value | null          put(key, value, {ttlHours}) -> bool     del(key)
//   putIfNewer(key, value, {ttlHours, field='rev'}) -> bool (written)
//   mergeMap(key, entryKey, entry, {ttlHours, maxAgeMs}) -> the merged map (last write wins per entry by entry.at; old entries dropped)
//   claim(key, owner, {ttlHours, settleMs=300}) -> bool (this owner holds it after write, wait, read back)
//   healthy() -> bool (breaker closed)
//
// Facts about the SDK (zcatalyst-sdk-node lib/cache/segment.js): app.cache().segment(idOrName) gives a Segment with
//   put(key, string, expiryHours), update(key, string, expiryHours), get(key) -> {cache_value, ...}, getValue(key), delete(key).
// Expiry is in whole hours and a falsy value means the default of 48 h, so we ALWAYS pass a positive integer ttl, and use put (which
// overwrites) for every write. A key that was never written or was deleted comes back as an error or a null/empty cache_value: both are a miss.
//
// Circuit breaker: 5 consecutive failures or timeouts open it for 10 s; while open (and for writes that failed) an in-process Map serves the same
// interface, then one trial call goes to the real cache (half-open) and a success closes it.

const MAX_BYTES = 5 * 1024 * 1024;
const FAIL_LIMIT = 5;
const OPEN_MS = 10000;
const HOUR_MS = 3600000;

function hours(ttlHours) {
  const n = Math.ceil(Number(ttlHours));
  return Number.isFinite(n) && n >= 1 ? Math.min(n, 48 * 365) : 1;   // never 0/undefined: that would mean the 48 h default
}

function isMiss(e) {
  const s = `${e && e.code ? e.code : ''} ${e && e.message ? e.message : ''} ${e && e.statusCode ? e.statusCode : ''} ${e && e.status ? e.status : ''}`;
  return /not.?found|no such|does not exist|doesn.?t exist|invalid.?cache|expired|\b404\b|key_not/i.test(s);
}

// A raw string store in a Map with TTL: the fallback and the whole of the memory cache.
function makeMapBackend(clock) {
  const m = new Map();
  return {
    async get(key) {
      const e = m.get(key);
      if (!e) return null;
      if (e.exp <= clock()) { m.delete(key); return null; }
      return e.v;
    },
    async put(key, str, ttlHours) { m.set(key, { v: str, exp: clock() + ttlHours * HOUR_MS }); },
    async del(key) { m.delete(key); },
    size: () => m.size,
  };
}

// The interface, built over a raw backend { get(key) -> string|null, put(key, str, ttlHours), del(key) } that may throw.
function makeOps(be, { log = (m) => console.error(m), clock = Date.now, healthy = () => true } = {}) {
  const safe = (name, fallback, fn) => async (...a) => {
    try { return await fn(...a); } catch (e) { log(`live-cache ${name}: ${e && e.message ? e.message : String(e)}`); return typeof fallback === 'function' ? fallback() : fallback; }
  };
  const read = async (key) => {
    const s = await be.get(key);
    if (s === null || s === undefined || s === '') return null;
    try { return JSON.parse(s); } catch (_) { return null; }
  };
  const write = async (key, value, ttlHours) => {
    const s = JSON.stringify(value === undefined ? null : value);
    if (Buffer.byteLength(s) > MAX_BYTES) throw new Error(`value for ${key} is over 5 MB`);
    await be.put(key, s, hours(ttlHours));
    return true;
  };
  const sleep = (ms) => new Promise((r) => setTimeout(r, ms));

  const get = safe('get', null, read);
  const put = safe('put', false, (key, value, { ttlHours } = {}) => write(key, value, ttlHours));
  const del = safe('del', false, async (key) => { await be.del(key); return true; });
  const putIfNewer = safe('putIfNewer', false, async (key, value, { ttlHours, field = 'rev' } = {}) => {
    const cur = await read(key);
    if (cur && cur[field] !== undefined && value && !(value[field] > cur[field])) return false;
    return write(key, value, ttlHours);
  });
  const mergeMap = safe('mergeMap', null, async (key, entryKey, entry, { ttlHours, maxAgeMs } = {}) => {
    const now = clock();
    const map = (await read(key)) || {};
    const e = entry && typeof entry === 'object' ? { ...entry, at: Number.isFinite(entry.at) ? entry.at : now } : { v: entry, at: now };
    if (!map[entryKey] || !(map[entryKey].at > e.at)) map[entryKey] = e;
    if (Number.isFinite(maxAgeMs)) for (const k of Object.keys(map)) if (!map[k] || !(map[k].at >= now - maxAgeMs)) delete map[k];
    await write(key, map, ttlHours);
    return map;
  });
  const claim = safe('claim', false, async (key, owner, { ttlHours, settleMs = 300 } = {}) => {
    const cur = await read(key);
    if (cur && cur.owner && cur.owner !== owner) return false;
    await write(key, { owner, at: clock() }, ttlHours);
    if (settleMs > 0) await sleep(settleMs);
    const back = await read(key);
    return !!back && back.owner === owner;
  });
  return { get, put, del, putIfNewer, mergeMap, claim, healthy: async () => !!healthy() };
}

function makeMemoryCache({ clock = Date.now, log } = {}) {
  const be = makeMapBackend(clock);
  return { ...makeOps(be, { clock, log }), size: be.size, kind: 'memory' };
}

// segment: a Segment object (tests, or an app's cache().segment(x)), or a segment id/name string with sdkFor() -> the Catalyst app (or null when
// there is no request yet to build one from, in which case the in-process fallback serves).
function makeLiveCache({ segment, sdkFor, clock = Date.now, timeoutMs = 300, log = (m) => console.error(m) } = {}) {
  const fallback = makeMapBackend(clock);
  let fails = 0;
  let openUntil = 0;
  let trial = false;   // a half-open trial call is in flight

  const seg = () => {
    if (segment && typeof segment === 'object') return segment;
    const app = sdkFor ? sdkFor() : null;
    return app ? app.cache().segment(segment) : null;
  };
  const isOpen = () => openUntil > clock();
  const onOk = () => { fails = 0; openUntil = 0; trial = false; };
  const onFail = (e) => {
    fails += 1; trial = false;
    if (fails >= FAIL_LIMIT) { openUntil = clock() + OPEN_MS; fails = FAIL_LIMIT - 1; log(`live-cache: circuit open for ${OPEN_MS / 1000}s (${e && e.message ? e.message : String(e)})`); }
  };
  const withTimeout = (p) => new Promise((resolve, reject) => {
    const t = setTimeout(() => reject(new Error(`cache timeout ${timeoutMs}ms`)), timeoutMs);
    Promise.resolve(p).then((v) => { clearTimeout(t); resolve(v); }, (e) => { clearTimeout(t); reject(e); });
  });
  // Run op on the real cache when allowed; a failure (not a miss) counts toward the breaker and the fallback answers instead.
  async function remote(op, viaFallback) {
    if (isOpen() || trial) return viaFallback();
    const s = seg();
    if (!s) return viaFallback();
    if (openUntil) trial = true;   // the open window has passed: this call is the half-open trial
    try { const r = await withTimeout(op(s)); onOk(); return r; }
    catch (e) {
      if (isMiss(e)) { onOk(); return null; }
      onFail(e); return viaFallback();
    }
  }
  const be = {
    get: (key) => remote(async (s) => { const r = await s.get(key); const v = r && typeof r === 'object' ? r.cache_value : r; return v === undefined || v === null || v === '' ? null : String(v); }, () => fallback.get(key)),
    put: (key, str, ttl) => remote(async (s) => { await s.put(key, str, ttl); }, () => fallback.put(key, str, ttl)),
    del: (key) => remote(async (s) => { await s.delete(key); await fallback.del(key); }, () => fallback.del(key)),
  };
  return { ...makeOps(be, { clock, log, healthy: () => !isOpen() && !!seg() }), kind: 'catalyst' };
}

module.exports = { makeLiveCache, makeMemoryCache, hours, isMiss, MAX_BYTES, FAIL_LIMIT, OPEN_MS };
