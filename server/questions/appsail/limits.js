'use strict';
// Per-IP limits, kept in this process's memory (a cache of recent activity, not
// the truth: a restart forgives everyone, which is fine for abuse control).
// Per-device limits live in the Data Store (core.js); these catch a script that
// mints new device ids.

const MIN = 60 * 1000;
const HOUR = 60 * MIN;
const IP_LIMITS = { questionsPerMinute: 60, votesPerMinute: 120, newDevicesPerHour: 50, joinsPerMinute: 10, signalsPerMinute: 600, stagePerMinute: 20, linksPerMinute: 20, reactsPerMinute: 600, devlinkPerMinute: 10, devpollPerMinute: 120, roomsHerePerMinute: 60, roomsControlPerMinute: 90, helperIpPerMinute: 600, helperPollPerMinute: 90, helperHostPerMinute: 120, roomCardsPerMinute: 240, goLooksPerMinute: 1200, goJoinsPerMinute: 200 };
const PER_MINUTE = { question: 'questionsPerMinute', vote: 'votesPerMinute', join: 'joinsPerMinute', signal: 'signalsPerMinute', stage: 'stagePerMinute', link: 'linksPerMinute', react: 'reactsPerMinute', devlink: 'devlinkPerMinute', devpoll: 'devpollPerMinute', roomshere: 'roomsHerePerMinute', roomscontrol: 'roomsControlPerMinute', helperip: 'helperIpPerMinute', helperpoll: 'helperPollPerMinute', helperhost: 'helperHostPerMinute', cards: 'roomCardsPerMinute', golook: 'goLooksPerMinute', gojoin: 'goJoinsPerMinute' };
// Codes are 6 digits (10^6), so a guess at a code must be expensive: every lookup of a code that is not a live
// room counts as a miss against the caller's IP, and past the limit the IP is refused BEFORE any lookup (so even a
// right guess gets nothing). 15 misses a minute and 100 an hour: one IP needs months to cover the space.
const MISS_LIMITS = { perMinute: 15, perHour: 100 };
const SESSION_QUESTION_CAP = 1000;
const MAX_IPS = 20000; // memory guard

function makeLimits() {
  const hits = {}; // kind -> Map(ip -> [ms])
  const devices = new Map(); // ip -> Map(deviceId -> firstSeenMs)

  function prune(map, now) {
    if (map.size <= MAX_IPS) return;
    for (const [k, v] of map) {
      const arr = Array.isArray(v) ? v : [...v.values()];
      if (!arr.length || now - Math.max(...arr) > HOUR) map.delete(k);
    }
    if (map.size > MAX_IPS) map.clear();
  }

  // Counts this attempt when allowed. kind: 'question' | 'vote' | 'join' | 'signal' | 'stage' | 'link'.
  function allow(kind, ip, now) {
    const limit = IP_LIMITS[PER_MINUTE[kind]];
    if (!limit) return false;
    const map = hits[kind] || (hits[kind] = new Map());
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
  // Code-guess guard: blocked() is checked before a code lookup, miss() is called when the lookup found nothing.
  const misses = new Map(); // ip -> [ms]
  function blocked(ip, now) {
    const arr = (misses.get(ip) || []).filter((t) => now - t < HOUR);
    misses.set(ip, arr);
    return arr.length >= MISS_LIMITS.perHour || arr.filter((t) => now - t < MIN).length >= MISS_LIMITS.perMinute;
  }
  function miss(ip, now) {
    const arr = (misses.get(ip) || []).filter((t) => now - t < HOUR);
    arr.push(now); misses.set(ip, arr); prune(misses, now);
  }
  return { allow, allowDevice, blocked, miss };
}

// AppSail's proxy APPENDS the address it saw to any X-Forwarded-For the client sent (checked live: a client-made
// first hop is kept, so it is spoofable), so the client is the LAST hop, the one our own proxy wrote.
function clientIp(req) {
  const xff = req.headers['x-forwarded-for'];
  const hops = typeof xff === 'string' ? xff.split(',').map((h) => h.trim()).filter(Boolean) : [];
  return hops[hops.length - 1] || (req.socket && req.socket.remoteAddress) || 'unknown';
}

module.exports = { makeLimits, clientIp, IP_LIMITS, MISS_LIMITS, SESSION_QUESTION_CAP };
