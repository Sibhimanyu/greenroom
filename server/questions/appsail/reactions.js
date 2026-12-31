'use strict';
// Audience reactions (docs/specs/stage-mode.md S9 "Audience reactions"): a tap on the ask page, counted, never stored per tap.
//   - taps are counted in memory into 10-second buckets per session: {t (bucket start ms), take (seconds into the take, or null),
//     counts: {emoji: n}}. A closed bucket is written to the Data Store table QReaction (one row per bucket) and kept in memory;
//     a missing table keeps them in memory only (store.insertReactionBucket answers false).
//   - the session's five default reactions and the on/off switch live on the QSession row (reaction_set, reactions_on); a missing
//     column keeps them in memory only. Defaults: the five in rules.DEFAULT_REACTIONS, on.
//   - fan-out goes through hooks that app.js wires to the co-host rooms: `crew(code, {t, recent, total})` at most once a second while
//     taps come in, `mac(code)` (a nudge to pull GET /reactions) at most every 5 seconds, after a bucket closes.
//     `tapped(code)` follows each `crew` one, once the counts are shared: the Mac then asks `tapsSince` what is new (cohost.js, `taps`).
// Everything here is a cache of recent activity except the closed buckets and the config, which are written through.
const R = require('./rules');
const { makeMemoryCache } = require('./live-cache');
const { instanceId } = require('./instance');

const BUCKET_MS = 10000;
const CREW_EVERY_MS = 1000;
const MAC_EVERY_MS = 5000;
// One at a time, as the questions page holds it (a reaction's flight is 1.6 s): no burst, which would let the page's rule be passed by.
// A little under the flight, so two honest taps that travel unevenly are not refused.
const DEVICE_BURST = 1;
const DEVICE_REFILL_MS = 1300;
const MAX_DISTINCT = 60;           // different emoji in one bucket (the rest of a flood of odd ones is dropped)
const MAX_TOTAL_DISTINCT = 300;
const KEEP_BUCKETS = 2000;         // closed buckets kept in memory per session (5.5 hours)
const MAX_RECENT = 20000;
const MAX_STATES = 300;
const PER_CALL = 500;

// Across instances (resilient-cloud row 23): each instance counts its own taps; its totals go to the live cache at `rr:<code>`, a map
// keyed by instance id {inst: {total, recent, at}} (mergeMap). The crew reads the SUM: `recent` only from entries newer than 15 s, `total` from all.
const RR_FRESH_MS = 15000;
const RR_TTL_HOURS = 13;
// The taps by the second, kept this long for the Mac's `taps` event: what is older is not news on a screen.
const TAPS_KEEP_S = 5;

function makeReactions({ clock = Date.now, setTimer = setTimeout, clearTimer = clearTimeout, log = console.error, liveCache = null, instance = null } = {}) {
  const cache = liveCache || makeMemoryCache({ clock });
  const inst = instance || instanceId;   
  const sessions = new Map();      // audience code -> state
  const devices = new Map();       // code:device -> {tokens, at}
  const hooks = { takeFor: () => null, gate: () => null, anytimeGate: null, crew: () => {}, mac: () => {}, tapped: () => {} };
  const unref = (t) => { if (t && t.unref) t.unref(); return t; };

  function stateOf(code, row) {
    let s = sessions.get(code);
    if (!s) {
      if (sessions.size >= MAX_STATES) prune();
      s = {
        code, set: R.parseReactionSet(row && row.reaction_set), enabled: !(row && (row.reactions_on === false || row.reactions_on === 'false')),
        title: undefined, cur: null, curTimer: null, closed: [], total: {}, recent: [], secs: new Map(), store: null, touched: clock(),
        crewAt: 0, crewTimer: null, crewDirty: false, macAt: 0, macTimer: null, macDirty: false, memoryOnly: false,
      };
      sessions.set(code, s);
    }
    s.touched = clock();
    return s;
  }
  function prune() {
    const cut = clock() - 13 * 3600 * 1000;
    for (const [k, s] of sessions) if (!s.cur && s.touched < cut) { clearTimer(s.crewTimer); clearTimer(s.macTimer); sessions.delete(k); }
    if (sessions.size >= MAX_STATES) sessions.delete(sessions.keys().next().value);
  }

  // ---- the session's set and switch
  const configOf = (s) => ({ enabled: s.enabled, emoji: s.set.slice() });
  // `row` is the stored session (first sight only: after that memory is the truth).
  const config = (code, row) => configOf(stateOf(code, row));
  const known = (code) => sessions.has(code);
  // What a change event to the audience pages carries.
  function live(code) {
    const s = sessions.get(code);
    return s ? { reactions: configOf(s), ...(s.title !== undefined ? { title: s.title } : {}) } : {};
  }
  // {enabled?, emoji?} already validated. Throws when the store fails for any reason but a missing column.
  async function setConfig(store, code, row, patch) {
    const s = stateOf(code, row);
    const next = { set: patch.emoji || s.set, enabled: typeof patch.enabled === 'boolean' ? patch.enabled : s.enabled };
    let stored = 'memory';
    if (store && typeof store.setReactionConfig === 'function') stored = (await store.setReactionConfig(code, next.set, next.enabled)) === false ? 'memory' : 'catalyst';
    s.set = next.set; s.enabled = next.enabled;
    return { ...configOf(s), stored };
  }
  function setTitle(code, title) { stateOf(code).title = title; }

  // ---- taps
  function deviceOk(code, device, now) {
    const k = code + ':' + device;
    const d = devices.get(k) || { tokens: DEVICE_BURST, at: now };
    d.tokens = Math.min(DEVICE_BURST, d.tokens + (now - d.at) / DEVICE_REFILL_MS);
    d.at = now;
    const ok = d.tokens >= 1;
    if (ok) d.tokens -= 1;
    devices.delete(k); devices.set(k, d);
    if (devices.size > 50000) for (const [key, v] of devices) { if (now - v.at > 60000) devices.delete(key); if (devices.size <= 40000) break; }
    return ok;
  }

  function closeBucket(s) {
    const b = s.cur;
    if (!b) return;
    clearTimer(s.curTimer); s.curTimer = null; s.cur = null;
    const done = { t: b.t, take: b.take, ...(b.take_no != null ? { take_no: b.take_no } : {}), counts: b.counts };
    s.closed.push(done);
    while (s.closed.length > KEEP_BUCKETS) s.closed.shift();
    const store = s.store;
    let pending = null;
    if (store && typeof store.insertReactionBucket === 'function') {
      pending = Promise.resolve().then(() => store.insertReactionBucket(s.code, done)).then((ok) => { if (ok === false) s.memoryOnly = true; })
        .catch((e) => { s.memoryOnly = true; log('reactions: could not save a bucket (' + (e && e.message ? e.message : String(e)) + ')'); });
    }
    s.macDirty = true; macSoon(s);
    return pending;   // the save, for flushAll (the drain awaits it)
  }
  function bucketFor(s, now) {
    const t = Math.floor(now / BUCKET_MS) * BUCKET_MS;
    // The stamp of the tap: a take number and time from the ledger ({take_ms, take_no}), or just seconds from an older hook. A bucket never spans two takes.
    let take = null, take_no = null;
    try {
      const x = hooks.takeFor(s.code, now);
      if (x && typeof x === 'object') { take = Number.isFinite(x.take_ms) ? x.take_ms / 1000 : null; take_no = Number.isInteger(x.take_no) ? x.take_no : null; }
      else take = Number.isFinite(x) ? x : null;
    } catch (_) { take = null; }
    if (s.cur && s.cur.t === t && (s.cur.take_no || null) === take_no) return s.cur;
    if (s.cur) closeBucket(s);
    s.cur = { t, take, take_no, counts: {} };
    // Closes by itself when the bucket's time is up, so it is saved even if nobody taps again.
    s.curTimer = unref(setTimer(() => { if (s.cur && s.cur.t === t && clock() >= t + BUCKET_MS) closeBucket(s); }, t + BUCKET_MS - now + 20));
    return s.cur;
  }
  // `liveOnly`: a room's tap that no take has. It is shown as it comes and kept nowhere: no bucket (so no row and nothing for a
  // recording, now or later) and no session total.
  function count(s, emoji, now, liveOnly = false) {
    if (!liveOnly) {
      const b = bucketFor(s, now);
      if (b.counts[emoji] !== undefined || Object.keys(b.counts).length < MAX_DISTINCT) b.counts[emoji] = (b.counts[emoji] || 0) + 1;
      if (s.total[emoji] !== undefined || Object.keys(s.total).length < MAX_TOTAL_DISTINCT) s.total[emoji] = (s.total[emoji] || 0) + 1;
    }
    s.recent.push([now, emoji]);
    const sec = Math.floor(now / 1000), c = s.secs.get(sec) || {};
    if (c[emoji] !== undefined || Object.keys(c).length < MAX_DISTINCT) c[emoji] = (c[emoji] || 0) + 1;
    s.secs.set(sec, c);
    for (const k of s.secs.keys()) if (k < sec - TAPS_KEEP_S) s.secs.delete(k);
    if (s.recent.length > MAX_RECENT) s.recent.splice(0, s.recent.length - MAX_RECENT);
    s.crewDirty = true; crewSoon(s, now);
  }

  // ---- fan-out, throttled
  function crewSoon(s, now) {
    if (s.crewTimer) return;
    const wait = s.crewAt ? s.crewAt + CREW_EVERY_MS - now : 0;
    if (wait <= 0) return emitCrew(s, now);
    s.crewTimer = unref(setTimer(() => { s.crewTimer = null; emitCrew(s, clock()); }, wait));
  }
  function emitCrew(s, now) {
    if (!s.crewDirty) return;
    s.crewDirty = false; s.crewAt = now;
    const cut = now - BUCKET_MS;
    while (s.recent.length && s.recent[0][0] <= cut) s.recent.shift();
    const recent = {};
    for (const [, e] of s.recent) recent[e] = (recent[e] || 0) + 1;
    const mine = { t: now, recent, total: { ...s.total } };
    const send = (p) => {
      try { hooks.crew(s.code, p); } catch (_) { /* a room that is gone */ }
      try { hooks.tapped(s.code); } catch (_) { /* the same */ }
    };
    if (!liveCache) return send(mine);   // no shared cache wired: this process is the whole crew
    Promise.resolve().then(() => cache.mergeMap('rr:' + s.code, inst, { total: mine.total, recent, secs: Object.fromEntries(s.secs), at: now }, { ttlHours: RR_TTL_HOURS }))
      .then((map) => send(map && typeof map === 'object' ? sumCrew(map, now) : mine), () => send(mine));
  }
  // The crew's numbers from every instance's entry.
  function sumCrew(map, now) {
    const recent = {}, total = {};
    for (const e of Object.values(map)) {
      if (!e || typeof e !== 'object') continue;
      for (const [k, n] of Object.entries(e.total || {})) if (Number.isFinite(n)) total[k] = (total[k] || 0) + n;
      if (now - e.at <= RR_FRESH_MS) for (const [k, n] of Object.entries(e.recent || {})) if (Number.isFinite(n)) recent[k] = (recent[k] || 0) + n;
    }
    return { t: now, recent, total };
  }
  // The taps since the last time this was asked, over every instance: {emoji: n}, {} when nothing is new. `sent` is the asker's own
  // memory (a Map) of what it has had, by instance and second.
  async function tapsSince(code, sent) {
    let map = null;
    if (liveCache) { try { map = await cache.get('rr:' + code); } catch (_) { /* this instance's own are still told */ } }
    const all = map && typeof map === 'object' ? { ...map } : {};
    const s = sessions.get(code);
    if (s) all[inst] = { secs: Object.fromEntries(s.secs) };   // memory is newer than the shared copy
    const oldest = Math.floor(clock() / 1000) - TAPS_KEEP_S, out = {};
    for (const [who, e] of Object.entries(all)) for (const [sec, counts] of Object.entries((e && e.secs) || {})) {
      if (!(Number(sec) >= oldest)) continue;
      const key = who + ':' + sec, had = sent.get(key) || {}, now = { ...had };
      for (const [emoji, n] of Object.entries(counts)) if (n > (had[emoji] || 0)) { out[emoji] = (out[emoji] || 0) + n - (had[emoji] || 0); now[emoji] = n; }
      sent.set(key, now);
    }
    for (const k of sent.keys()) if (Number(k.slice(k.lastIndexOf(':') + 1)) < oldest) sent.delete(k);
    return out;
  }
  function macSoon(s) {
    if (s.macTimer || !s.macDirty) return;
    const now = clock();
    const wait = s.macAt ? s.macAt + MAC_EVERY_MS - now : 0;
    if (wait <= 0) return emitMac(s, now);
    s.macTimer = unref(setTimer(() => { s.macTimer = null; emitMac(s, clock()); }, wait));
  }
  function emitMac(s, now) {
    if (!s.macDirty) return;
    s.macDirty = false; s.macAt = now;
    try { hooks.mac(s.code); } catch (_) { /* a room that is gone */ }
  }

  // POST /api/questions/<code>/react: `session` is the live audience session (core.js found it).
  async function react({ session, body, store, ip = 'unknown', limits = null, now = clock() }) {
    const code = session.code;
    const s = stateOf(code, session);
    if (store) s.store = store;
    if (!session.is_open) return { status: 409, body: { error: 'This session is closed.' } };
    if (!s.enabled) return { status: 409, body: { error: 'Reactions are off.', reactions: configOf(s) } };
    // A Greenroom Rooms room (`anytime`) takes a reaction whenever it takes a question: any time, unless its Questions are off.
    const anytime = !!session.anytime;
    if (anytime && session.questionsOff) return { status: 409, body: { error: 'Questions are off.' } };
    // LT10: audience reactions only while a take runs and the host is there. For a room the same question only says whether to keep it.
    let g = null;
    try { g = anytime && hooks.anytimeGate ? await hooks.anytimeGate({ session, store }) : hooks.gate(code, now); } catch (_) { g = anytime ? { unavailable: true } : null; }
    if (g && !anytime) return { status: 409, body: { error: 'not_recording', phase: g.phase } };
    const device = body && body.device;
    if (!R.isValidDeviceId(device)) return { status: 400, body: { error: 'bad device id' } };
    const emoji = R.singleEmoji(body.emoji);
    if (!emoji) return { status: 400, body: { error: 'Pick one emoji.' } };
    const slow = { status: 429, body: { error: 'Slow down a little.', retryMs: DEVICE_REFILL_MS } };
    // Per IP only (600 a minute): a venue's Wi-Fi is one address for the whole room, so "new devices per hour" would shut people out.
    if (limits && !limits.allow('react', ip, now)) return slow;
    if (!deviceOk(code, device, now)) return slow;
    count(s, emoji, now, !!g);
    return { status: 200, body: { ok: true, emoji } };
  }

  // ---- reading closed buckets (the Mac): after = bucket start ms; the store's rows and memory merged (memory wins).
  async function closedAfter(store, code, after) {
    const s = sessions.get(code);
    const byT = new Map();
    const sumInto = (a, b) => { const counts = { ...a.counts }; for (const [k, n] of Object.entries(b.counts || {})) counts[k] = (counts[k] || 0) + n; return { ...a, counts }; };
    const keyOf = (b) => b.t + ':' + (b.take_no == null ? '' : b.take_no);
    if (store && typeof store.listReactionBuckets === 'function') {
      // Every instance writes its own row for a bucket: one logical bucket per t (and take), the rows summed (S4).
      try { for (const b of await store.listReactionBuckets(code, after)) { const k = keyOf(b); byT.set(k, byT.has(k) ? sumInto(byT.get(k), b) : b); } } catch (e) { log('reactions: could not read buckets (' + (e && e.message ? e.message : String(e)) + ')'); }
    }
    // This instance's own copy is also among the stored rows once saved, so memory only fills in what is not yet there (the larger count per emoji).
    if (s) for (const b of s.closed) if (b.t > after) {
      const k = keyOf(b), have = byT.get(k);
      if (!have) { byT.set(k, b); continue; }
      const counts = { ...have.counts };
      for (const [e, n] of Object.entries(b.counts || {})) counts[e] = Math.max(counts[e] || 0, n);
      byT.set(k, { ...have, counts });
    }
    const all = [...byT.values()].sort((x, y) => (x.t - y.t) || ((x.take_no || 0) - (y.take_no || 0)));
    const buckets = all.slice(0, PER_CALL);
    const open = s && s.cur && s.cur.t > after ? { t: s.cur.t, take: s.cur.take, ...(s.cur.take_no != null ? { take_no: s.cur.take_no } : {}), counts: { ...s.cur.counts } } : null;
    return { buckets, last: buckets.length ? buckets[buckets.length - 1].t : after, more: all.length > buckets.length, open };
  }

  return {
    attach: (h) => Object.assign(hooks, h),
    config, known, live, setConfig, setTitle, react, closedAfter, stateOf, tapsSince,
    // For tests: close the open bucket now.
    flush(code) { const s = sessions.get(code); if (s) closeBucket(s); },
    // The drain (drain.js): close and save every open bucket, resolved when the saves are done.
    flushAll() { return Promise.all([...sessions.values()].map((s) => closeBucket(s)).filter(Boolean)); },
  };
}

module.exports = { makeReactions, BUCKET_MS, CREW_EVERY_MS, MAC_EVERY_MS, DEVICE_BURST };
