'use strict';
// The shared half of a co-host room (resilient-cloud-design.md sections 2 and 4, Phase 4a), over live-cache.js. Every method returns a Promise
// and never throws (live-cache answers a miss or false on a failure). Nothing here knows about streams: those stay in cohost.js.
//
//   rm:<sk>    room meta {key, code, codes[], audienceCode, hostHash, expiresAt, ownerControl, epoch}   12 h, renewed by /open and hourly by the ping
//   rc:<code>  alias -> <sk> (the team code, every rotated code, the audience code)                    12 h
//   rh:<sk>    host liveness {seenAt, lost, lostAt}: max-merge on seenAt, written at most every 2 s per instance   1 h
//   rx:<sk>    the end claim {owner, at} (liveCache.claim: write, wait, read back)                      1 h
//   re:<code>  the ended answer {at, crew, state}                                                       24 h
//
// <sk> is the session key (ledger-rules sessionKey, at most 13 characters).

const META_HOURS = 12;
const HOST_HOURS = 1;
const ENDED_HOURS = 24;
const SEEN_EVERY_MS = 2000;

function makeRoomStore({ cache, clock = Date.now, instanceId = 'i', settleMs = 300 } = {}) {
  const lastSeen = new Map();   // sk -> the `now` of this instance's last rh write (the 2 s throttle)

  const meta = (sk) => (sk ? cache.get('rm:' + sk) : Promise.resolve(null));
  async function skOf(code) { const v = code ? await cache.get('rc:' + code) : null; return typeof v === 'string' && v ? v : null; }
  // A read where "could not ask" is not "not there" (LS9): it throws an error marked `unasked`, which the routes answer with 503.
  async function sure(key) {
    if (!cache.ask) return cache.get(key);
    const r = await cache.ask(key);
    if (!r.known) throw Object.assign(new Error('cache unavailable'), { unasked: true });
    return r.value;
  }
  // The meta of the room a code belongs to: rc -> rm. null when either is missing; throws (`unasked`) when the cache could not be asked.
  async function byCode(code) {
    const sk = code ? await sure('rc:' + code) : null;
    const m = typeof sk === 'string' && sk ? await sure('rm:' + sk) : null;
    return m ? { sk, meta: m } : null;
  }
  // Writes the meta and an alias for each code (rm last, so a reader that finds the meta finds its aliases too is not promised: rc first means rm may be missing, which reads as no room).
  async function putMeta(sk, m) {
    const codes = [...new Set([...(m.codes || []), m.code, m.audienceCode].filter(Boolean))];
    await Promise.all(codes.map((c) => cache.put('rc:' + c, sk, { ttlHours: META_HOURS })));
    return cache.put('rm:' + sk, m, { ttlHours: META_HOURS });
  }
  async function addCode(sk, code) {
    const m = await meta(sk);
    if (!m) return false;
    const codes = [...new Set([...(m.codes || []), code])];
    return putMeta(sk, { ...m, codes, code });
  }
  async function patchMeta(sk, patch) {
    const m = await meta(sk);
    return m ? putMeta(sk, { ...m, ...patch }) : false;
  }
  async function delRoom(sk, codes = []) {
    lastSeen.delete(sk);
    await Promise.all([...codes.map((c) => cache.del('rc:' + c)), cache.del('rm:' + sk), cache.del('rh:' + sk), cache.del('rx:' + sk)]);
  }

  // ---- host liveness. lost clears as soon as the host is seen after lostAt.
  const norm = (v) => (v && typeof v === 'object' ? { seenAt: Number(v.seenAt) || 0, lostAt: Number(v.lostAt) || 0, lost: !!v.lost && (Number(v.seenAt) || 0) <= (Number(v.lostAt) || 0) } : null);
  async function host(sk) { return sk ? norm(await cache.get('rh:' + sk)) : null; }
  // A host call at `now`: max-merge into rh. At most one write per `every` ms per instance unless forced (the host was lost, or the room was just made).
  async function seen(sk, now = clock(), { force = false, every = SEEN_EVERY_MS } = {}) {
    if (!sk) return false;
    const last = lastSeen.get(sk);
    if (!force && last !== undefined && now >= last && now - last < every) return false;
    lastSeen.set(sk, now);
    const cur = norm(await cache.get('rh:' + sk));
    const seenAt = Math.max(cur ? cur.seenAt : 0, now);
    const lostAt = cur ? cur.lostAt : 0;
    return cache.put('rh:' + sk, { seenAt, lostAt, lost: !!(cur && cur.lost) && seenAt <= lostAt }, { ttlHours: HOST_HOURS });
  }
  async function markLost(sk, now = clock()) {
    const cur = await host(sk);
    if (cur && cur.lost) return false;
    return cache.put('rh:' + sk, { seenAt: cur ? cur.seenAt : 0, lostAt: Math.max(now, (cur ? cur.seenAt : 0) + 1), lost: true }, { ttlHours: HOST_HOURS });
  }

  // ---- the end claim: true for exactly one instance that asks.
  const claimEnd = (sk, owner = instanceId) => cache.claim('rx:' + sk, owner, { ttlHours: 1, settleMs });

  // ---- the ended answer, by every code the room had.
  async function putEnded(codes, value) {
    await Promise.all([...new Set(codes.filter(Boolean))].map((c) => cache.put('re:' + c, value, { ttlHours: ENDED_HOURS })));
  }
  const ended = (code) => (code ? cache.get('re:' + code) : Promise.resolve(null));
  const delEnded = (code) => (code ? cache.del('re:' + code) : Promise.resolve(false));

  return { meta, sure, skOf, byCode, putMeta, addCode, patchMeta, delRoom, host, seen, markLost, claimEnd, putEnded, ended, delEnded, SEEN_EVERY_MS, META_HOURS };
}

module.exports = { makeRoomStore, META_HOURS, HOST_HOURS, ENDED_HOURS, SEEN_EVERY_MS };
