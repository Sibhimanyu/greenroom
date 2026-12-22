'use strict';
// A stand-in for live-cache.js (resilient-cloud phase 1) until that is merged: the same Promise interface over a Map, never throws.
//   get(key) -> value | null;  put(key, value, {ttlHours});  del(key);  mergeMap(key, entryKey, entry, {ttlHours, maxAgeMs}) -> the merged map
// TODO(merge): makeApp passes liveCache from live-cache.js; this file and its instance id (see instanceId) go away then.
const crypto = require('node:crypto');

function makeLocalCache({ clock = Date.now } = {}) {
  const m = new Map();   // key -> {value, until}
  const live = (k) => { const e = m.get(k); if (!e) return null; if (e.until <= clock()) { m.delete(k); return null; } return e; };
  const ttl = (o) => clock() + ((o && o.ttlHours) || 1) * 3600 * 1000;
  return {
    async get(k) { const e = live(k); return e ? JSON.parse(e.value) : null; },
    async put(k, v, o) { m.set(k, { value: JSON.stringify(v), until: ttl(o) }); return true; },
    async del(k) { m.delete(k); return true; },
    async mergeMap(k, entryKey, entry, o) {
      const e = live(k);
      const map = e ? JSON.parse(e.value) : {};
      map[entryKey] = entry;
      if (o && o.maxAgeMs) for (const [ek, ev] of Object.entries(map)) if (ev && Number.isFinite(ev.at) && clock() - ev.at > o.maxAgeMs) delete map[ek];
      m.set(k, { value: JSON.stringify(map), until: ttl(o) });
      return map;
    },
  };
}

// One id per process. TODO(merge): use phase 1's instance.js (the AppSail instance id) instead.
const instanceId = () => String(process.env.X_ZOHO_CATALYST_INSTANCE_ID || process.env.HOSTNAME || '') + ':' + crypto.randomBytes(4).toString('hex');

module.exports = { makeLocalCache, instanceId };
