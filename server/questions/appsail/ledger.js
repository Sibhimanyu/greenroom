'use strict';
// The session ledger (docs/specs/session-ledger.md): every timeline item of a session as insert-only versions, plus the live state.
//
// SCALE RULES (spec "Scale"): AppSail may run several instances, so nothing in this process's memory is the truth.
//  - A session is keyed by its stable session key (ledger-rules `sessionKey`), never by the room code.
//  - The order and the catch-up cursor are the row's ROWID (`seq` here); this process never counts. Concurrent inserts can commit out of ROWID
//    order, so every catch-up re-reads an overlap (the newest OVERLAP rows) and clients dedupe by eid + ver.
//  - A version is a new row. The latest version of an eid is the one with the highest (ver, seq). Idempotency by cid is checked in memory and
//    before the insert; two instances can still both insert, so reads dedupe by (person, cid) and the later row is hidden.
//  - Live state is last-write-wins by `updated`.
// Memory is a cache that `refresh` tops up from the store (throttled), so a second instance finds what the first wrote.

const L = require('./ledger-rules');

const OVERLAP = 50;
const MAX_SESSIONS = 100;            // the LRU cap (resilient-cloud-design row 20); memguard shrinks it to SOFT_SESSIONS under memory pressure
const SOFT_SESSIONS = 30;
const IDLE_MS = 15 * 60 * 1000;
const hasEvents = (s) => !!s && typeof s.insertSessionEvent === 'function' && typeof s.listSessionEvents === 'function';
const hasStates = (s) => !!s && typeof s.upsertSessionState === 'function' && typeof s.listSessionState === 'function';
const { seqCmp, seqGt } = L;
const has = (q) => !!q && q !== '0';   // a real seq (a digit string; '0' = none yet)
const bySeq = (a, b) => seqCmp(a.seq, b.seq);
const newer = (a, b) => a.ver > b.ver || (a.ver === b.ver && seqGt(a.seq, b.seq));

// onEvent(key, event): a version was stored (or found written by another instance). onState(key, stateKey, value, seq, at): a live value changed.
// Both run at once; saving a state never delays them.
function makeLedger({ clock = Date.now, onEvent = () => {}, onState = () => {}, log = (m) => console.error(m), refreshMs = 2000 } = {}) {
  const sessions = new Map();
  let max = MAX_SESSIONS, pinned = () => false;   // pinned(key): a room on this instance still has the session (its streams listen); never evicted

  function sess(key) {
    let s = sessions.get(key);
    if (s) { s.touched = clock(); sessions.delete(key); sessions.set(key, s); }   // Map order = recency, oldest first
    if (!s) {
      s = { touched: clock(), pub: '0', mem: '0', byEid: new Map(), cids: new Map(), dups: new Set(), counts: new Map(), rec: [], states: new Map(), loaded: false, loading: null, refreshedAt: 0, refreshing: null, chain: Promise.resolve(), persist: Promise.resolve() };
      sessions.set(key, s);
      if (sessions.size > max) trim();
    }
    return s;
  }
  // Takes a version in. Returns true when it was new here.
  function absorb(s, ev, cidBy = ev.by.id) {
    const have = s.byEid.get(ev.eid);
    if (have && have.ver === ev.ver && have.seq === ev.seq && has(ev.seq)) return false;
    if (have && have.ver === ev.ver && has(have.seq) && has(ev.seq) && have.cid === ev.cid && ev.cid) return false;
    if (!have) s.counts.set(ev.kind, (s.counts.get(ev.kind) || 0) + 1);
    if (!have || newer(ev, have)) s.byEid.set(ev.eid, ev);
    if (ev.kind.startsWith('rec.') && !s.rec.some((x) => x.seq === ev.seq && x.eid === ev.eid)) s.rec.push(ev);
    if (seqGt(ev.seq, s.pub)) s.pub = ev.seq;
    if (seqGt(ev.seq, s.mem)) s.mem = ev.seq;
    if (ev.cid) {
      const k = cidBy + ':' + ev.cid;
      const first = s.cids.get(k);
      if (!first) s.cids.set(k, { eid: ev.eid, seq: ev.seq });
      else if (first.eid !== ev.eid) {   // two instances made the same write: the earlier row stays, the later one is hidden
        if (seqCmp(ev.seq, first.seq) < 0) { s.dups.add(first.eid); s.cids.set(k, { eid: ev.eid, seq: ev.seq }); } else s.dups.add(ev.eid);
      }
    }
    return true;
  }
  const publishEvent = (key, ev, foreign) => { if (!sessions.get(key).dups.has(ev.eid)) onEvent(key, ev, foreign ? { foreign: true } : undefined); };

  function mergeState(key, s, st, publish) {   // publish = a value another instance wrote
    const have = s.states.get(st.key);
    if (have && have.updated >= st.updated) return;
    s.states.set(st.key, { value: st.value, seq: st.seq || st.updated, updated: st.updated });
    if (publish) onState(key, st.key, st.value, st.seq || st.updated, st.updated, { foreign: true });
  }

  // Reads the session's whole ledger from the store, the first time it is used (and the old CrewNote/CrewMessage rows of a session that began
  // before the ledger: L9, read under `legacyCode`, the room code).
  async function load(key, store, legacyCode = null) {
    const s = sess(key);
    if (s.loaded) return s;
    if (!s.loading) {
      s.loading = (async () => {
        const events = [];
        const legacyList = legacyCode && store && (typeof store.listLegacyCrewRecords === 'function' ? store.listLegacyCrewRecords : typeof store.listCrewRecords === 'function' ? store.listCrewRecords : null);
        if (legacyList) {
          const items = (await legacyList.call(store, legacyCode)).slice().sort((a, b) => a.record.seq - b.record.seq);
          const vers = new Map();
          for (const it of items) {
            const ver = (vers.get(it.record.id) || 0) + 1; vers.set(it.record.id, ver);
            const r = it.record;
            events.push({ ev: L.eventFromRecord(r, { ver, cid: it.cid || '' }), cidBy: it.cidBy || (r.by && r.by.id) || (r.from && r.from.id) });
          }
        }
        if (hasEvents(store)) for (const ev of await store.listSessionEvents(key)) events.push({ ev, cidBy: ev.by.id });
        events.sort((a, b) => bySeq(a.ev, b.ev));
        for (const x of events) absorb(s, x.ev, x.cidBy);
        if (hasStates(store)) for (const st of await store.listSessionState(key)) mergeState(key, s, st, false);
        s.loaded = true; s.refreshedAt = clock();
      })().finally(() => { s.loading = null; });
    }
    await s.loading;
    return s;
  }

  // Tops memory up from the store: rows after the cursor, plus the newest OVERLAP rows (a late commit can sit below the cursor), and the states.
  // Throttled to once per refreshMs per session. New rows another instance wrote are announced to this instance's streams.
  async function refresh(key, store, { force = false } = {}) {
    const s = await load(key, store);
    if (!hasEvents(store) || (!force && clock() - s.refreshedAt < refreshMs)) return s;
    if (!s.refreshing) {
      s.refreshing = (async () => {
        const rows = await store.listSessionEvents(key, { after: s.pub, overlap: OVERLAP });
        s.refreshedAt = clock();
        for (const ev of rows.sort(bySeq)) if (absorb(s, ev)) publishEvent(key, ev, true);
        if (hasStates(store)) for (const st of await store.listSessionState(key)) mergeState(key, s, st, true);
      })().finally(() => { s.refreshing = null; });
    }
    await s.refreshing;
    return s;
  }

  // One write at a time per session IN THIS PROCESS: what `fn` checks stays true until it has stored its event.
  function serial(key, fn) {
    const s = sess(key);
    const run = s.chain.then(fn, fn);
    s.chain = run.catch(() => {});
    return run;
  }
  // The latest version written by this person with this client id, or null.
  function duplicate(key, byId, cid) {
    const s = sessions.get(key);
    const c = s && s.cids.get(byId + ':' + cid);
    return c ? s.byEid.get(c.eid) || null : null;
  }
  const latest = (key, eid) => { const s = sessions.get(key); return s ? s.byEid.get(eid) || null : null; };
  const count = (key, kind) => { const s = sessions.get(key); return s ? s.counts.get(kind) || 0 : 0; };

  // Stores the next version of `ev.eid` (call inside `serial`, after `load`). Throws when the store fails: nothing is kept or sent then.
  // {event, memory}: `memory` is true when the store says its table or a column is missing (the event then lives in memory only).
  async function commit(key, store, ev) {
    const s = sess(key);
    let prev = s.byEid.get(ev.eid);
    // A later version of an item another instance may have changed: read its versions first (one small query) so `ver` keeps climbing.
    if (prev && typeof store.listSessionEventVersions === 'function') {
      for (const e of await store.listSessionEventVersions(key, ev.eid)) absorb(s, e);
      prev = s.byEid.get(ev.eid);
    }
    const out = { ...ev, ver: prev ? prev.ver + 1 : 1, seq: '0' };
    let memory = false;
    if (hasEvents(store)) {
      const r = await store.insertSessionEvent(key, out);
      if (r === false) memory = true; else if (r && has(r.seq)) out.seq = r.seq;
    }
    if (!has(out.seq)) out.seq = L.seqNext(s.mem);   // memory only: this process numbers it (a store without ROWIDs, or a table not made yet)
    absorb(s, out);
    publishEvent(key, out);
    return { event: out, memory };
  }
  // A whole write with no check of its own (events made by the server or the Mac): load, dedupe by cid, then commit.
  function append(key, store, ev, legacyCode = null) {
    return serial(key, async () => {
      await load(key, store, legacyCode);
      const prev = ev.cid ? duplicate(key, ev.by.id, ev.cid) : null;
      if (prev) return { event: prev, duplicate: true };
      return commit(key, store, ev);
    });
  }

  // Events a reader may see after `after`: the latest version of each eid with seq > after, PLUS the newest OVERLAP rows whatever their seq
  // (a row committed late has a ROWID below the reader's cursor; readers dedupe by eid + ver). Oldest first, hidden duplicates left out.
  function since(key, after, { personId = '', isHost = false, pageOnly = false, overlap = true } = {}) {
    const s = sessions.get(key);
    if (!s) return [];
    const all = [...s.byEid.values()].filter((e) => !s.dups.has(e.eid) && L.visibleTo(e, personId, isHost) && (!pageOnly || L.isPageKind(e)));
    const tail = new Set(overlap ? all.slice().sort((a, b) => bySeq(b, a)).slice(0, OVERLAP) : []);
    return all.filter((e) => seqGt(e.seq, after) || tail.has(e)).sort(bySeq);
  }
  const last = (key) => { const s = sessions.get(key); return s ? s.pub : '0'; };
  const all = (key) => { const s = sessions.get(key); return s ? [...s.byEid.values()].filter((e) => !s.dups.has(e.eid)).sort(bySeq) : []; };
  // The latest version of each rec.* event (a real stop replaces a synthetic one under the same eid).
  const recEvents = (key) => { const s = sessions.get(key); return s ? [...s.byEid.values()].filter((e) => e.kind.startsWith('rec.') && !s.dups.has(e.eid)) : []; };

  // A message another instance published (through the fan-out): into memory, nothing re-published. Ignored for a session this process has not loaded
  // (its first use reads the store, which has it).
  function ingest(key, msg) {
    const s = sessions.get(key);
    if (!s || !s.loaded) return;
    if (msg.type === 'record') absorb(s, msg.event);
    else if (msg.type === 'live') mergeState(key, s, { key: msg.key, value: msg.value, seq: msg.at, updated: msg.at }, false);
  }

  // ---- live state (L7): last write wins by `updated`. The value is applied and pushed AT ONCE; saving it runs after, in order, and its
  // failure only goes to the log. Returns {changed, value, at}. Nothing happens when the value says what the last one said, or is older.
  function setState(key, store, stateKey, value, now = clock()) {
    const v = L.cleanState(stateKey, value);
    if (!v) return { changed: false, invalid: true };
    const s = sess(key);
    const cur = s.states.get(stateKey);
    if (cur && cur.updated > now) return { changed: false, stale: true, value: cur.value };
    if (cur && L.sameState(stateKey, cur.value, v)) return { changed: false, value: cur.value };
    s.states.set(stateKey, { value: v, seq: now, updated: now });
    onState(key, stateKey, v, now, now);
    if (hasStates(store)) {
      s.persist = s.persist.then(() => store.upsertSessionState(key, stateKey, v, now, now)).then(() => {}, (e) => log(`ledger: could not save state ${stateKey} (${e && e.message ? e.message : String(e)})`));
    }
    return { changed: true, value: v, at: now };
  }
  const getState = (key, stateKey) => { const s = sessions.get(key); const x = s && s.states.get(stateKey); return x ? { value: x.value, at: x.updated } : null; };
  // {stateKey: {value, at}}: every live value (there are only a few; a reader applies the newest by `at`).
  function states(key) {
    const s = sessions.get(key);
    const out = {};
    if (s) for (const [k, x] of s.states) out[k] = { value: x.value, at: x.updated };
    return out;
  }
  // Forgets this session's private messages written up to `until`, in memory and in the store, after any write under way.
  function dropMessages(key, store, until) {
    return serial(key, async () => {
      const s = sess(key);
      for (const [eid, e] of s.byEid) {
        if (e.kind !== 'message' || e.at > until) continue;
        s.byEid.delete(eid); s.dups.delete(eid);
        s.counts.set('message', Math.max(0, (s.counts.get('message') || 0) - 1));
        for (const [k, c] of s.cids) if (c.eid === eid) s.cids.delete(k);
      }
      return store && typeof store.deleteSessionMessages === 'function' ? store.deleteSessionMessages(key, until) : 0;
    });
  }
  const flush = (key) => { const s = sessions.get(key); return s ? s.persist : Promise.resolve(); };
  const flushAll = () => Promise.all([...sessions.keys()].map(flush));   // the drain: every session's unsaved live states
  const forget = (key) => { sessions.delete(key); };
  // Eviction (LRU): the saved copy is the truth, so a session nobody here listens to can go, after its unsaved states are written. Reloaded on the next use.
  const busy = (s) => !!(s.loading || s.refreshing);
  async function evict(key) {
    const s = sessions.get(key);
    if (!s || busy(s) || pinned(key)) return false;
    const at = s.touched;
    await s.persist; await s.chain;
    const now = sessions.get(key);
    if (now !== s || s.touched !== at || busy(s) || pinned(key)) return false;   // used again meanwhile
    sessions.delete(key);
    return true;
  }
  // Over the cap: the least recently used unpinned sessions go. Idle (15 min) and unpinned: go.
  function trim() {
    let over = sessions.size - max;
    for (const [key, s] of sessions) {
      if (over <= 0) break;
      if (!pinned(key) && !busy(s)) { over--; evict(key).catch(() => {}); }
    }
  }
  function sweepIdle(idleMs = IDLE_MS) {
    const t = clock(), out = [];
    for (const [key, s] of sessions) if (t - s.touched > idleMs && !pinned(key) && !busy(s)) out.push(evict(key).catch(() => false));
    return Promise.all(out);
  }
  const setMax = (n) => { max = n > 0 ? n : MAX_SESSIONS; if (sessions.size > max) trim(); };
  const isLoaded = (key) => { const s = sessions.get(key); return !!s && s.loaded; };

  return { load, refresh, ingest, serial, commit, append, duplicate, latest, count, since, last, all, recEvents, setState, getState, states, dropMessages, flush, flushAll, forget, isLoaded, evict, sweepIdle, setMax, setPinned: (fn) => { pinned = typeof fn === 'function' ? fn : () => false; }, size: () => sessions.size, keys: () => [...sessions.keys()], OVERLAP };
}

module.exports = { MAX_SESSIONS, SOFT_SESSIONS, IDLE_MS, makeLedger, OVERLAP };
