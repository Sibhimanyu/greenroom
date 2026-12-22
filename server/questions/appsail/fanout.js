'use strict';
// The notify layer behind an interface (docs/specs/session-ledger.md "Scale", S6). The ledger and the co-host path say WHAT happened; the
// fan-out carries it to whoever is listening.
//
//   fanout.publish(key, message)       message = {type:'record', event} | {type:'live', key, value, seq, at}   (key = the session key)
//   fanout.subscribe(handler)          handler(key, message): called for every publish this fan-out delivers; returns an unsubscribe function
//
// (a) makeLocalFanout(): in this process only. Right while AppSail runs ONE instance: the streams a client is connected to live in that process.
// (b) makePollFanout(): between instances, through one Cache key per session (resilient-cloud-design.md section 3 (c)). No Data Streams.

function makeLocalFanout({ log = (m) => console.error(m) } = {}) {
  const handlers = new Set();
  return {
    kind: 'local',
    publish(key, message, meta = { remote: false }) {
      for (const h of [...handlers]) { try { h(key, message, meta); } catch (e) { log('fanout handler failed: ' + (e && e.message ? e.message : String(e))); } }
    },
    subscribe(handler) { handlers.add(handler); return () => handlers.delete(handler); },
  };
}

// (b) Between instances: a hint in the shared cache. A writer PUTs `rv:<key>` = {t, part, parts, inst, v} (at most once per writeMs per key per instance);
// an instance with listeners for <key> GETs it on its tier's interval and, when `t` changed and another instance wrote it, hands every local
// subscriber {type:'poke', part, v} with meta.remote = true. A poke carries no data: subscribers re-read the real data (ledger.refresh, view cache).
// Every fullMs a '*' poke goes out regardless, which heals a lost write. While the cache's breaker is open nothing is read or written and a '*' poke
// goes out every fallbackMs: today's Data Store refresh. A read in flight is never doubled: a due read during one only sets a dirty bit.
//
// Who listens: `watch(key, tier)` (ref-counted, returns the release function) and/or `listeners()` -> [{key, tier}] polled each tick.
// Tiers: 'host' (the Mac's stream is here) 250 ms, 'crew' 500 ms, 'audience' (only audience pages) 1 s. A key's interval is its fastest tier.
// `key` is the session key for crew and Mac hints, and the audience code for part 'q' (the audience's questions and open/closed).
// A message may name its part: {type:'hint', part:'q'|'meta'|...}; record, live and invites messages are parts of their own name.
const TIER_MS = { host: 250, crew: 500, audience: 1000 };
const partOf = (m) => (m && typeof m.part === 'string' && m.part) || (m && m.type === 'record' ? 'record' : m && m.type === 'live' ? 'live' : (m && m.type) || 'x');

function makePollFanout({ liveCache, instanceId, clock = Date.now, local = makeLocalFanout(), listeners = () => [], setInterval: setIv = setInterval, clearInterval: clearIv = clearInterval,
  tickMs = 100, writeMs = 200, fullMs = 5000, fallbackMs = 2000, tiers = TIER_MS, ttlHours = 1, log = (m) => console.error(m) }) {
  const watched = new Map();   // key -> Map(tier -> count), from watch()
  const state = new Map();     // key -> { lastT, lastRead, lastFull, reading, dirty, parts:Set, v, lastWrite, writing, seen }
  const st = (key) => { let s = state.get(key); if (!s) { s = { lastT: 0, lastRead: 0, lastFull: clock(), reading: false, dirty: false, parts: new Set(), v: undefined, lastWrite: -Infinity, writing: false }; state.set(key, s); } return s; };
  const stats = { puts: 0, gets: 0, fallbacks: 0 };
  let timer = null;

  function intervalFor(tierSet) { let ms = Infinity; for (const t of tierSet) ms = Math.min(ms, tiers[t] || tiers.audience); return ms; }
  function wanted() {
    const out = new Map();   // key -> Set(tier)
    const add = (key, tier) => { if (!key) return; (out.get(key) || out.set(key, new Set()).get(key)).add(tiers[tier] ? tier : 'audience'); };
    for (const [key, m] of watched) for (const t of m.keys()) add(key, t);
    try { for (const l of listeners() || []) add(l.key, l.tier); } catch (e) { log('fanout listeners failed: ' + (e && e.message ? e.message : String(e))); }
    return out;
  }
  const deliver = (key, part, v) => local.publish(key, { type: 'poke', part, ...(v !== undefined ? { v } : {}) }, { remote: true });

  async function flush(key) {
    const s = st(key);
    if (s.writing || !s.parts.size) return;
    const now = clock();
    if (now - s.lastWrite < writeMs) return;
    const parts = [...s.parts]; s.parts.clear(); s.lastWrite = now; s.writing = true;
    const t = Math.max(now, s.lastT + 1); s.lastT = t;
    stats.puts++;
    try { await liveCache.put('rv:' + key, { t, part: parts[parts.length - 1], parts, inst: instanceId, ...(s.v !== undefined ? { v: s.v } : {}) }, { ttlHours }); }
    catch (e) { log('fanout hint write failed: ' + (e && e.message ? e.message : String(e))); }
    finally { s.writing = false; }
  }

  async function read(key) {
    const s = st(key);
    if (s.reading) { s.dirty = true; return; }
    s.reading = true;
    try {
      do {
        s.dirty = false; s.lastRead = clock(); stats.gets++;
        const v = await liveCache.get('rv:' + key);
        if (v && typeof v === 'object' && Number.isFinite(v.t) && v.t > s.lastT) {
          s.lastT = v.t;
          if (v.inst !== instanceId) for (const p of (Array.isArray(v.parts) && v.parts.length ? v.parts : [v.part || '*'])) deliver(key, p, v.v);
        }
      } while (s.dirty);
    } catch (e) { log('fanout hint read failed: ' + (e && e.message ? e.message : String(e))); }
    finally { s.reading = false; }
  }

  // One pass: write what is due, read what is due, full-refresh what is overdue; forget keys nobody listens to.
  async function tick() {
    {
      const now = clock();
      const want = wanted();
      for (const key of [...state.keys()]) if (!want.has(key) && !state.get(key).parts.size && !state.get(key).writing) state.delete(key);
      const ok = await liveCache.healthy();
      const jobs = [];
      for (const [key, tierSet] of want) {
        const s = st(key);
        if (!ok) { if (now - s.lastFull >= fallbackMs) { s.lastFull = now; stats.fallbacks++; deliver(key, '*'); } continue; }
        if (now - s.lastFull >= fullMs) { s.lastFull = now; deliver(key, '*'); }
        if (now - s.lastRead >= intervalFor(tierSet)) jobs.push(read(key));
      }
      if (ok) for (const [key, s] of state) if (s.parts.size) jobs.push(flush(key));
      await Promise.all(jobs);
    }
  }

  return {
    kind: 'poll',
    instanceId,
    stats,
    publish(key, message, meta = { remote: false }) {
      local.publish(key, message, meta);
      if (meta && meta.remote) return;
      const s = st(key);
      s.parts.add(partOf(message));
      if (message && Number.isFinite(message.v)) s.v = message.v;
      Promise.resolve(liveCache.healthy()).then((ok) => { if (ok) return flush(key); }).catch(() => {});   // the first write of a burst goes at once; the rest wait for the tick
    },
    subscribe(handler) { return local.subscribe(handler); },
    watch(key, tier = 'audience') {
      const m = watched.get(key) || new Map(); watched.set(key, m);
      m.set(tier, (m.get(tier) || 0) + 1);
      let done = false;
      return () => { if (done) return; done = true; const n = (m.get(tier) || 1) - 1; if (n > 0) m.set(tier, n); else m.delete(tier); if (!m.size && watched.get(key) === m) watched.delete(key); };
    },
    tick,
    start() { if (!timer) { timer = setIv(() => { tick().catch((e) => log('fanout tick failed: ' + (e && e.message ? e.message : String(e)))); }, tickMs); if (timer && timer.unref) timer.unref(); } },
    stop() { if (timer) { clearIv(timer); timer = null; } },
    size: () => ({ watched: watched.size, keys: state.size }),
  };
}

module.exports = { makeLocalFanout, makePollFanout, TIER_MS };
