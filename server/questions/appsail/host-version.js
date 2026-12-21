'use strict';
const { sessionKey } = require('./ledger-rules');
const { hashKey, sameHash } = require('./core');
const { findTeamSession } = require('./team');
const R = require('./rules');
const STATE = 'host_version';
const HOST_MESSAGE = "The host's Greenroom app needs updating before this session can run.";

function makeHostVersions() {
  const memory = new Map();
  const codes = new Map();
  const sessions = new Map();
  async function find(store, code) {
    const c = R.normalizeCode(code);
    if (!c) return null;
    const hit = sessions.get(c);
    if (hit && hit.until > Date.now()) return hit.session;
    const session = await store.getSession(c) || await findTeamSession(store, c);
    if (session) {
      if (sessions.size > 2000) sessions.clear();
      for (const alias of [session.code, session.team_code]) if (alias) sessions.set(alias, { session, until: Date.now() + 60000 });
    }
    return session;
  }
  async function set(store, session, isBlocked) {
    if (!session) return;
    const key = sessionKey(session), now = Date.now();
    const prior = memory.has(key) ? memory.get(key) : await blocked(store, session);
    const changed = prior !== isBlocked;
    memory.set(key, isBlocked);
    for (const code of [session.code, session.team_code]) if (code) codes.set(code, isBlocked);
    if (changed && store.upsertSessionState) try { await store.upsertSessionState(key, STATE, { blocked: isBlocked }, now, now); } catch (_) { /* memory fallback */ }
    return changed;
  }
  async function blocked(store, session) {
    if (!session) return false;
    const key = sessionKey(session);
    if (memory.has(key)) { const value = memory.get(key); for (const c of [session.code, session.team_code]) if (c) codes.set(c, value); return value; }
    if (store.listSessionState) try {
      const rows = await store.listSessionState(key);
      const row = rows.filter(x => x.key === STATE).sort((a,b) => b.updated - a.updated)[0];
      if (row && row.value && typeof row.value.blocked === 'boolean') { memory.set(key, row.value.blocked); for (const c of [session.code, session.team_code]) if (c) codes.set(c, row.value.blocked); return row.value.blocked; }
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
  return { find, set, blocked, blockedKey, hostCall, cached: (code) => codes.get(R.normalizeCode(code)) === true };
}
module.exports = { makeHostVersions, HOST_MESSAGE };
