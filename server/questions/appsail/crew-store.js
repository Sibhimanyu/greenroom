'use strict';
// The crew roster of a co-host room, shared between AppSail instances (resilient-cloud-design.md section 2 "Crew roster", Phase 4b), over live-cache.js.
// Deviation from the design: the roster lives in the Catalyst Cache, not in a LiveCrew Data Store table. Every method returns a Promise and never throws
// (live-cache answers a miss or false on a failure).
//
//   cm:<sk>:<crewId>  one member {id, name, kind, label, role, state, owner, userId, email, userName, tokenHashes (at most 20), joinedAt, at, removed, rev}   12 h
//   cr:<sk>           the index {ids: {crewId: joinedAt}}                                                                                                 12 h
//   ct:<tokenHash>    {sk, crewId}: any instance authenticates a crew call with one GET (kept 10 s in this process, dropped by the `crew` hint)             12 h
//
// Why one key per member and a small index, not one map: a member changes on its own (a role, a sign-in, one more token) and those writes never touch
// another member's key. Only the index is shared, and it is written once per member ever (on join): add() reads it back and writes again if its entry is
// missing, and list() heals an entry a racing writer dropped (every member found through ct or a local copy is put back by heal()). A removal is a
// tombstone on the member (removed:true, rev + 1), so no race on the index can bring a removed person back: a reader that sees `removed` ends the seat.
//
// Seats: enforceSeats() writes nothing but the later joiner's own demotion. After a write that adds an operator, read every member back; the operators
// (not the owner, not removed) are ordered by joinedAt then id; if this member is beyond the cap it demotes ITSELF to moderator. The order is the same
// on every instance, so two joins racing on two instances leave the earlier two operators and demote the last one, never both. A second look after
// settleMs catches a join whose index entry had not landed yet at the first look.

const HOURS = 12;
const MAX_HASHES = 20;
const LOCAL_MS = 10000;

const keyOf = (sk, id) => 'cm:' + sk + ':' + id;

function toRecord(k, rev) {
  const hashes = [k.tokenHash, ...(k.moreHashes || [])].filter(Boolean);
  return {
    id: k.id, name: k.name, kind: k.kind, label: k.label, role: k.role || 'moderator', state: k.state || 'allowed', owner: !!k.owner,
    userId: k.user ? String(k.user.id) : '', email: k.user ? k.user.email || '' : '', userName: k.user ? k.user.name || '' : '',
    tokenHashes: hashes.slice(-MAX_HASHES), joinedAt: k.joinedAt || 0, at: k.at || 0, removed: !!k.removed, ...(k.accessSeeded ? { accessSeeded: true } : {}), ...(k.door ? { door: k.door } : {}), ...(k.keeps !== undefined ? { keeps: k.keeps } : {}), ...(k.said ? { said: k.said } : {}), ...(k.files ? { files: true } : {}), ...(k.guest ? { guest: k.guest } : {}), rev: rev !== undefined ? rev : (k.rev || 0),
  };
}
// A working copy for a room (the streams and rate limits stay in the process): `rate` is cohost's newCohostRate().
function fromRecord(r, rate) {
  const hashes = Array.isArray(r.tokenHashes) ? r.tokenHashes : [];
  return {
    id: r.id, name: r.name, kind: r.kind, label: r.label, tokenHash: hashes[0] || '', moreHashes: hashes.slice(1), state: r.state || 'allowed', at: r.at || 0, joinedAt: r.joinedAt || 0,
    rate: rate(), role: r.role, ...(r.owner ? { owner: true } : {}), ...(r.userId ? { user: { id: r.userId, email: r.email, name: r.userName } } : {}), ...(r.door ? { door: r.door } : {}), ...(r.keeps !== undefined ? { keeps: r.keeps } : {}), ...(r.guest ? { guest: r.guest } : {}), ...(r.files ? { files: true } : {}), rev: r.rev || 0,
  };
}

function makeCrewStore({ cache, clock = Date.now, settleMs = 0, localMs = LOCAL_MS, retries = 3 } = {}) {
  const local = new Map();   // tokenHash -> {v: {sk, crewId}, at}
  const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
  const put = (sk, rec) => cache.putIfNewer(keyOf(sk, rec.id), rec, { ttlHours: HOURS });

  const get = (sk, id) => (sk && id ? cache.get(keyOf(sk, id)) : Promise.resolve(null));
  const index = async (sk) => { const v = await cache.get('cr:' + sk); return v && typeof v === 'object' && v.ids && typeof v.ids === 'object' ? v : { ids: {} }; };

  // The id is in the index, afterwards (a write that lost to another writer is made again; at most `retries` times).
  async function addIndex(sk, id, joinedAt) {
    for (let i = 0; i < retries; i++) {
      const cur = await index(sk);
      if (cur.ids[id] !== undefined) { if (i === 0) return true; }
      else await cache.put('cr:' + sk, { ids: { ...cur.ids, [id]: joinedAt || clock() } }, { ttlHours: HOURS });
      if (settleMs > 0) await sleep(settleMs);
      if ((await index(sk)).ids[id] !== undefined) return true;
    }
    return false;
  }

  // Every member of the room (removed ones too: they are how a reader learns of a removal), oldest first.
  async function list(sk) {
    if (!sk) return [];
    const idx = await index(sk);
    const recs = await Promise.all(Object.keys(idx.ids).map((id) => get(sk, id)));
    return recs.filter((r) => r && r.id).sort((a, b) => (a.joinedAt - b.joinedAt) || (a.id < b.id ? -1 : 1));
  }

  // A new member: its key, the index and one ct per token.
  async function create(sk, rec) {
    const r = { ...rec, rev: 1 };
    await put(sk, r);
    await addIndex(sk, r.id, r.joinedAt);
    await Promise.all((r.tokenHashes || []).map((h) => cache.put('ct:' + h, { sk, crewId: r.id }, { ttlHours: HOURS })));
    return r;
  }
  // Read-modify-write of one member: fn(copy) -> the changed member, or null for no change. rev + 1; putIfNewer refuses a write that is not newer.
  async function update(sk, id, fn) {
    for (let i = 0; i < retries; i++) {
      const cur = await get(sk, id);
      if (!cur) return null;
      const next = fn({ ...cur });
      if (!next) return cur;
      const w = { ...next, rev: (cur.rev || 0) + 1 };
      if (await put(sk, w)) return w;
    }
    return null;
  }
  async function addToken(sk, id, hash) {
    await cache.put('ct:' + hash, { sk, crewId: id }, { ttlHours: HOURS });
    local.delete(hash);
    return update(sk, id, (r) => ((r.tokenHashes || []).includes(hash) ? null : { ...r, tokenHashes: [...(r.tokenHashes || []), hash].slice(-MAX_HASHES) }));
  }
  async function remove(sk, id) {
    const r = await update(sk, id, (m) => ({ ...m, removed: true, state: 'removed' }));
    if (r) { await Promise.all((r.tokenHashes || []).map((h) => { local.delete(h); return cache.del('ct:' + h); })); }
    return r;
  }

  // ---- who a token belongs to: {sk, crewId} | null. A positive answer is kept `localMs` in this process.
  async function byToken(hash) {
    if (!hash) return null;
    const hit = local.get(hash);
    if (hit && clock() - hit.at < localMs) return hit.v;
    const v = await cache.get('ct:' + hash);
    if (!v || typeof v !== 'object' || !v.sk || !v.crewId) { local.delete(hash); return null; }
    local.set(hash, { v, at: clock() });
    if (local.size > 2000) local.delete(local.keys().next().value);
    return v;
  }
  // The `crew` hint arrived for this room: forget what was kept about its tokens.
  function invalidate(sk) { for (const [h, e] of local) if (e.v.sk === sk) local.delete(h); }

  // ---- the seat cap. Returns {demoted, role, rev}. Two looks: now, and again after settleMs, when a racing join whose index entry was still
  // being written (its member key is there before its index entry is verified) is visible too. A member demotes only itself.
  async function enforceSeats(sk, id, cap) {
    for (let pass = 0; pass < 2; pass++) {
      if (pass === 1) { if (!(settleMs > 0)) break; await sleep(settleMs); }
      const all = await list(sk);
      const ops = all.filter((m) => m.state === 'allowed' && !m.removed && !m.owner && m.role === 'operator').sort((a, b) => (a.joinedAt - b.joinedAt) || (a.id < b.id ? -1 : 1));
      const pos = ops.findIndex((m) => m.id === id);
      if (pos < 0) return { demoted: false };
      if (pos >= cap) {
        const w = await update(sk, id, (m) => (m.role === 'operator' ? { ...m, role: 'moderator' } : null));
        return { demoted: true, role: 'moderator', rev: w ? w.rev : undefined };
      }
    }
    return { demoted: false, role: 'operator' };
  }

  // Put a member that a reader knows of but the index lost back in the index (a racing writer's write dropped it).
  const heal = (sk, rec) => addIndex(sk, rec.id, rec.joinedAt);

  // The 12 h expiry, renewed with the room.
  async function renew(sk) {
    const idx = await index(sk);
    const recs = await list(sk);
    await Promise.all(recs.map((r) => cache.put(keyOf(sk, r.id), r, { ttlHours: HOURS })));
    if (Object.keys(idx.ids).length) await cache.put('cr:' + sk, idx, { ttlHours: HOURS });
    return recs.length;
  }
  // The session ended: the roster goes (the ended answer re:<code> keeps the crew list a day).
  async function purge(sk) {
    const recs = await list(sk);
    await Promise.all(recs.flatMap((r) => [cache.del(keyOf(sk, r.id)), ...(r.tokenHashes || []).map((h) => { local.delete(h); return cache.del('ct:' + h); })]));
    await cache.del('cr:' + sk);
    return recs.length;
  }

  return { get, list, create, update, addToken, remove, byToken, invalidate, enforceSeats, heal, renew, purge, addIndex, HOURS };
}

module.exports = { makeCrewStore, toRecord, fromRecord, HOURS, MAX_HASHES, LOCAL_MS };
