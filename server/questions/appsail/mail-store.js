'use strict';
// The mailbox of a co-host room, shared between AppSail instances (resilient-cloud-design.md sections 2 and 4, Phase 4c), over live-cache.js.
// Deviation from the design: the messages live in the Catalyst Cache, not in a LiveMail Data Store table (nothing for the owner to create; a message
// lives minutes, the cache keeps it an hour). The `stage` channel (Phase 6: chan:'stage') is the same machinery under sl:/sj:/si: keys, so the Stage's signals never mix with the crew's. Every method returns a Promise and never throws (live-cache answers a miss or false on a failure).
//
//   ml:<sk>:<seq>   one message {seq, to, type, data, at, from?, ref?}                                                    1 h
//   mj:<sk>:<inst>  that instance's index {items: [{s: seq, t: to, a: at, y: type}]}: ONE WRITER, so no update is ever lost   1 h
//   mi:<sk>         the instances that have written {insts: {inst: at}} (written once per instance and every 20 s while it sends; read back and healed)   1 h
//
// `to` is 'host' (the Mac) or a crew id (acks). A message is never edited. A reader lists mi, reads each mj, sorts the entries by seq and fetches the
// bodies it has not seen (kept in this process).
//
// seq: ms * 1000 + a slot (0..999) from the instance id, raised by 1000 when the same instance sends twice in a millisecond. Two instances differ by slot,
// so seq is unique with no coordination; it is below 2^53 until the year 2255, and a number, so the Mac's integer cursor and the SSE `id:` keep their meaning.
//
// Order: read({settle}) hands out messages in seq order and stops at the first one younger than settleMs, so a message another instance wrote a moment
// later with a lower seq is not skipped by a reader's cursor. `later` says how long until that message is old enough.

const crypto = require('node:crypto');

const HOURS = 1;
const KEEP_MS = 5 * 60 * 1000;   // host messages older than this are ignored (as the in-memory mailbox always did)
const ACK_KEEP = 50;             // the last acks stay for a reconnect to replay, however old
const CAP = 400;                 // entries in one instance's index
const REG_EVERY_MS = 20000;
const BODIES_MAX = 2000;

const slotOf = (id) => parseInt(crypto.createHash('sha256').update(String(id)).digest('hex').slice(0, 6), 16) % 1000;

function makeMailStore({ chan = 'mail', cache, clock = Date.now, instanceId = 'i', settleMs = 300, keepMs = KEEP_MS, ackKeep = ACK_KEEP, cap = CAP } = {}) {
  const slot = slotOf(instanceId);
  let lastSeq = 0;
  const mine = new Map();       // sk -> { items, regAt, regP, p, ver, wrote, loaded }
  const bodies = new Map();     // `${sk}:${seq}` -> message, so a body is fetched once per process

  const P = chan === 'stage' ? ['sl', 'sj', 'si'] : ['ml', 'mj', 'mi'];
  const bodyKey = (sk, seq) => P[0] + ':' + sk + ':' + seq;
  const idxKey = (sk, inst) => P[1] + ':' + sk + ':' + inst;
  const regKey = (sk) => P[2] + ':' + sk;
  const st = (sk) => { let s = mine.get(sk); if (!s) { s = { items: null, regAt: 0, regP: null, p: Promise.resolve(), ver: 0, wrote: 0 }; mine.set(sk, s); } return s; };

  // The next seq: sync, unique to this instance, strictly rising.
  function nextSeq(now = clock()) {
    const s = Math.max(Math.floor(now) * 1000 + slot, lastSeq + 1000);
    lastSeq = s;
    return s;
  }
  // A message made, not yet stored.
  function make(sk, { to, type, data, from, ref, now = clock() }) {
    return { seq: nextSeq(now), to, type, data, at: now, ...(from ? { from } : {}), ...(ref ? { ref } : {}) };
  }

  function prune(items, now) {
    const acks = items.filter((e) => e.y === 'ack').sort((a, b) => a.s - b.s);
    const keepAck = new Set(acks.slice(-ackKeep).map((e) => e.s));
    let out = items.filter((e) => (e.y === 'ack' ? keepAck.has(e.s) : e.a > now - keepMs));
    if (out.length > cap) out = out.sort((a, b) => a.s - b.s).slice(out.length - cap);
    return out;
  }
  async function load(sk) {
    const s = st(sk);
    if (!s.items) { const v = await cache.get(idxKey(sk, instanceId)); s.items = v && Array.isArray(v.items) ? v.items.filter((e) => e && Number.isFinite(e.s)) : []; }
    return s;
  }

  // This instance is in mi:<sk>: written, read back, written again when another writer's write dropped it. At most every REG_EVERY_MS.
  function register(sk) {
    const s = st(sk);
    const now = clock();
    if (s.regP) return s.regP;
    if (s.regAt && now - s.regAt < REG_EVERY_MS) return Promise.resolve();
    s.regP = (async () => {
      for (let i = 0; i < 3; i++) {
        const cur = await cache.get(regKey(sk));
        const insts = {};
        for (const [k, v] of Object.entries((cur && cur.insts) || {})) if (Number(v) > now - 3600000) insts[k] = v;
        insts[instanceId] = now;
        await cache.put(regKey(sk), { insts }, { ttlHours: HOURS });
        const back = await cache.get(regKey(sk));
        if (back && back.insts && back.insts[instanceId]) { s.regAt = now; return; }
      }
    })().finally(() => { s.regP = null; });
    return s.regP;
  }

  // Store a message: the body, the registry, then the index (the index last: an entry always has a body).
  async function put(sk, it) {
    const ok = await cache.put(bodyKey(sk, it.seq), it, { ttlHours: HOURS });
    if (!ok) return false;
    bodies.set(sk + ':' + it.seq, it);
    if (bodies.size > BODIES_MAX) bodies.delete(bodies.keys().next().value);
    const s = await load(sk);
    await register(sk);
    s.items.push({ s: it.seq, t: it.to, a: it.at, y: it.type });
    s.items = prune(s.items, clock());
    const ver = ++s.ver;
    // One writer: writes run one after another, and a run finds its entry already written by an earlier run that saw it.
    s.p = s.p.then(async () => {
      if (s.wrote >= ver) return;
      const upto = s.ver;
      await cache.put(idxKey(sk, instanceId), { items: s.items }, { ttlHours: HOURS });
      s.wrote = upto;
    }, () => {}).catch(() => {});
    await s.p;
    return true;
  }
  const send = async (sk, f) => { const it = make(sk, f); await put(sk, it); return it; };

  // Every index entry of the room, sorted by seq.
  async function entries(sk) {
    const reg = await cache.get(regKey(sk));
    const ids = new Set(Object.keys((reg && reg.insts) || {}));
    ids.add(instanceId);
    const own = mine.get(sk);
    const lists = await Promise.all([...ids].map(async (id) => (id === instanceId && own && own.items ? own.items : ((await cache.get(idxKey(sk, id))) || {}).items || [])));
    const map = new Map();
    for (const l of lists) for (const e of l) if (e && Number.isFinite(e.s) && !map.has(e.s)) map.set(e.s, e);
    return [...map.values()].sort((a, b) => a.s - b.s);
  }
  async function body(sk, seq) {
    const k = sk + ':' + seq;
    if (bodies.has(k)) return bodies.get(k);
    const v = await cache.get(bodyKey(sk, seq));
    if (v && typeof v === 'object' && Number.isFinite(v.seq)) { bodies.set(k, v); if (bodies.size > BODIES_MAX) bodies.delete(bodies.keys().next().value); return v; }
    return null;
  }

  // Messages for `to` with seq above `after`, in seq order. settle: stop at the first message younger than settleMs (`later` = ms until it is old enough).
  // types: only these types. skip(seq): a message the caller already sent on its stream. limit: at most this many.
  async function read(sk, { to, after = 0, settle = true, types = null, skip = null, limit = 500, now = clock() } = {}) {
    const all = await entries(sk);
    const out = [];
    let later = 0;
    for (const e of all) {
      if (e.t !== to || !(e.s > after)) continue;
      if (e.y !== 'ack' && e.a <= now - keepMs) continue;
      if (types && !types.includes(e.y)) continue;
      if (skip && skip(e.s)) continue;
      if (settle && e.a > now - settleMs) { later = Math.max(1, e.a + settleMs - now); break; }
      if (out.length >= limit) break;
      const b = await body(sk, e.s);
      if (b) out.push(b);
    }
    return { items: out, later };
  }
  // The highest seq of any message to `to` of these types (0 when none).
  async function lastSeq_(sk, { to, types = null } = {}) {
    let top = 0;
    for (const e of await entries(sk)) if (e.t === to && (!types || types.includes(e.y)) && e.s > top) top = e.s;
    return top;
  }

  // The session ended: every message and index of the room goes.
  async function purge(sk) {
    const reg = await cache.get(regKey(sk));
    const ids = new Set(Object.keys((reg && reg.insts) || {}));
    ids.add(instanceId);
    let n = 0;
    for (const id of ids) {
      const v = id === instanceId && mine.get(sk) && mine.get(sk).items ? { items: mine.get(sk).items } : await cache.get(idxKey(sk, id));
      for (const e of (v && v.items) || []) { await cache.del(bodyKey(sk, e.s)); bodies.delete(sk + ':' + e.s); n++; }
      await cache.del(idxKey(sk, id));
    }
    await cache.del(regKey(sk));
    mine.delete(sk);
    return n;
  }
  // This process forgets a room (it keeps no messages of its own for it).
  const forget = (sk) => { mine.delete(sk); for (const k of [...bodies.keys()]) if (k.startsWith(sk + ':')) bodies.delete(k); };

  return { make, put, send, read, entries, lastSeq: lastSeq_, purge, forget, nextSeq, settleMs, slot };
}

module.exports = { makeMailStore, slotOf, HOURS, KEEP_MS, ACK_KEEP, CAP };
