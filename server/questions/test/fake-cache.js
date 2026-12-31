'use strict';
// A fake Catalyst Cache Segment (put/get/delete like zcatalyst-sdk-node), for live-cache tests.
// Records every put's expiry, so a test can prove a TTL was always passed; a deleted or unknown key answers like the real one (a null cache_value).
function makeFakeSegment({ clock = Date.now } = {}) {
  const m = new Map();
  const seg = {
    puts: [], calls: 0, failing: false, hang: false, missAsError: false, delayMs: 0,   // delayMs: latency injection (real ms before every call answers)
    async _gate() { seg.calls += 1; if (seg.hang) return new Promise(() => {}); if (seg.delayMs) await new Promise((r) => setTimeout(r, seg.delayMs)); if (seg.failing) throw new Error('boom'); },
    async put(key, value, expiry) {
      await seg._gate();
      if (String(key).length > 50) throw Object.assign(new Error('Length of the cache key reached its max length'), { code: 'LIMIT_REACHED' });   // as the real one does
      seg.puts.push({ key, expiry });
      m.set(key, { v: value, exp: clock() + (expiry || 48) * 3600000 });
      return { cache_name: key };
    },
    async update(key, value, expiry) { return seg.put(key, value, expiry); },
    async get(key) {
      await seg._gate();
      const e = m.get(key);
      if (!e || e.exp <= clock()) { if (seg.missAsError) throw Object.assign(new Error('Cache key not found'), { code: 'NOT_FOUND' }); return { cache_name: key, cache_value: null }; }
      return { cache_name: key, cache_value: e.v };
    },
    async delete(key) { await seg._gate(); m.delete(key); return true; },
    raw: m,
  };
  return seg;
}
module.exports = { makeFakeSegment };
