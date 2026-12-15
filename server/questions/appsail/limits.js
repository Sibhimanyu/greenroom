'use strict';
// Per-IP limits, kept in this process's memory (a cache of recent activity, not
// the truth: a restart forgives everyone, which is fine for abuse control).
// Per-device limits live in the Data Store (core.js); these catch a script that
// mints new device ids.

const MIN = 60 * 1000;
const HOUR = 60 * MIN;
const IP_LIMITS = { questionsPerMinute: 10, votesPerMinute: 120, newDevicesPerHour: 50 };
const SESSION_QUESTION_CAP = 1000;
const MAX_IPS = 20000; // memory guard

function makeLimits() {
  const hits = { question: new Map(), vote: new Map() }; // ip -> [ms]
  const devices = new Map(); // ip -> Map(deviceId -> firstSeenMs)

  function prune(map, now) {
    if (map.size <= MAX_IPS) return;
    for (const [k, v] of map) {
      const arr = Array.isArray(v) ? v : [...v.values()];
      if (!arr.length || now - Math.max(...arr) > HOUR) map.delete(k);
    }
    if (map.size > MAX_IPS) map.clear();
  }

  // Counts this attempt when allowed. kind: 'question' | 'vote'.
  function allow(kind, ip, now) {
    const limit = kind === 'vote' ? IP_LIMITS.votesPerMinute : IP_LIMITS.questionsPerMinute;
    const map = hits[kind];
    const arr = (map.get(ip) || []).filter((t) => now - t < MIN);
    if (arr.length >= limit) { map.set(ip, arr); return false; }
    arr.push(now); map.set(ip, arr); prune(map, now);
    return true;
  }

  // A device id this IP has not used in the last hour counts as new.
  function allowDevice(ip, deviceId, now) {
    const seen = devices.get(ip) || new Map();
    for (const [d, t] of seen) if (now - t >= HOUR) seen.delete(d);
    if (!seen.has(deviceId)) {
      if (seen.size >= IP_LIMITS.newDevicesPerHour) { devices.set(ip, seen); return false; }
      seen.set(deviceId, now);
    }
    devices.set(ip, seen); prune(devices, now);
    return true;
  }
  return { allow, allowDevice };
}

// AppSail's proxy APPENDS the address it saw to any X-Forwarded-For the client sent (checked live: a client-made
// first hop is kept, so it is spoofable), so the client is the LAST hop, the one our own proxy wrote.
function clientIp(req) {
  const xff = req.headers['x-forwarded-for'];
  const hops = typeof xff === 'string' ? xff.split(',').map((h) => h.trim()).filter(Boolean) : [];
  return hops[hops.length - 1] || (req.socket && req.socket.remoteAddress) || 'unknown';
}

module.exports = { makeLimits, clientIp, IP_LIMITS, SESSION_QUESTION_CAP };
