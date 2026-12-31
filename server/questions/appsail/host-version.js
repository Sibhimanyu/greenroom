'use strict';
const { sessionKey } = require('./ledger-rules');
const { hashKey, sameHash } = require('./core');
const { findTeamSession } = require('./team');
const R = require('./rules');
const STATE = 'host_version';
const HOST_MESSAGE = "The host's Greenroom app needs updating before this session can run.";

const TTL_MS = 60000, MAX_ENTRIES = 2000;

// A Map whose entries expire (ttl) and whose size is capped (the oldest go first). resilient-cloud-design row 24: the blocked flag was cached forever, so a host that updated
// its app on another instance was refused here until restart; now it is re-read from SessionState at most every 60 s, and invalidate(key) drops it at once.
function expiring(now) {
  const m = new Map();
  return {
    has(k) { return this.get(k) !== undefined; },
    get(k) { const e = m.get(k); if (!e) return undefined; if (e.until <= now()) { m.delete(k); return undefined; } return e.value; },
    set(k, value, extra) { m.delete(k); m.set(k, { value, until: now() + TTL_MS, ...extra }); while (m.size > MAX_ENTRIES) m.delete(m.keys().next().value); },
    dropWhere(fn) { for (const [k, e] of m) if (fn(e, k)) m.delete(k); },
    delete: (k) => m.delete(k),
    size: () => m.size,
  };
}

function makeHostVersions({ clock = Date.now } = {}) {
  const memory = expiring(clock);   // session key -> blocked
  const codes = expiring(clock);    // code -> blocked (entries remember their key for invalidate)
  const sessions = new Map();
  async function find(store, code) {
    const c = R.normalizeCode(code);
    if (!c) return null;
    const hit = sessions.get(c);
    if (hit && hit.until > clock()) return hit.session;
    const session = await store.getSession(c) || await findTeamSession(store, c);
    if (session) {
      if (sessions.size > 2000) sessions.clear();
      for (const alias of [session.code, session.team_code]) if (alias) sessions.set(alias, { session, until: clock() + TTL_MS });
    }
    return session;
  }
  async function set(store, session, isBlocked) {
    if (!session) return;
    const key = sessionKey(session), now = clock();
    const prior = memory.has(key) ? memory.get(key) : await blocked(store, session);
    const changed = prior !== isBlocked;
    memory.set(key, isBlocked);
    for (const code of [session.code, session.team_code]) if (code) codes.set(code, isBlocked, { key });
    if (changed && store.upsertSessionState) try { await store.upsertSessionState(key, STATE, { blocked: isBlocked }, now, now); } catch (_) { /* memory fallback */ }
    return changed;
  }
  async function blocked(store, session) {
    if (!session) return false;
    const key = sessionKey(session);
    if (memory.has(key)) { const value = memory.get(key); for (const c of [session.code, session.team_code]) if (c) codes.set(c, value, { key }); return value; }
    if (store.listSessionState) try {
      const rows = await store.listSessionState(key);
      const row = rows.filter(x => x.key === STATE).sort((a,b) => b.updated - a.updated)[0];
      if (row && row.value && typeof row.value.blocked === 'boolean') { memory.set(key, row.value.blocked); for (const c of [session.code, session.team_code]) if (c) codes.set(c, row.value.blocked, { key }); return row.value.blocked; }
    } catch (_) { /* memory fallback */ }
    return false;
  }
  async function blockedKey(store, key) {
    if (!key || !store) return false;
    if (memory.has(key)) return memory.get(key);
    if (store.listSessionState) try {
      const rows = await store.listSessionState(key);
      const row = rows.filter(x => x.key === STATE).sort((a, b) => b.updated - a.updated)[0];
      if (row && row.value && typeof row.value.blocked === 'boolean') { memory.set(key, row.value.blocked); return row.value.blocked; }
    } catch (_) { /* memory fallback */ }
    return false;
  }
  async function hostCall(store, code, hostKey, isBlocked) {
    if (typeof hostKey !== 'string' || !hostKey) return false;
    const session = await find(store, code);
    if (!session || !sameHash(hashKey(hostKey), session.host_key_hash)) return false;
    const changed = await set(store, session, isBlocked);
    return { session, changed };
  }
  // Forget what is known about a session key (another instance saw its host update): the next ask reads SessionState.
  function invalidate(key) {
    memory.delete(key); codes.dropWhere((e) => e.key === key);
    for (const [c, h] of sessions) if (sessionKey(h.session) === key) sessions.delete(c);
  }
  return { find, set, blocked, blockedKey, hostCall, invalidate, cached: (code) => codes.get(R.normalizeCode(code)) === true, size: () => ({ memory: memory.size(), codes: codes.size(), sessions: sessions.size }) };
}
module.exports = { makeHostVersions, HOST_MESSAGE, TTL_MS, MAX_ENTRIES };
