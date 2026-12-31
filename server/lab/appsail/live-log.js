'use strict';
// The four tables of live sessions (../API-live.md) over the labs store's `lib`: the append-only log each session is, who was last seen and which
// laptops are held, and the introductions. A short memory in front of each, so that polling costs a read a second per session however many poll.
// It is only ever behind, never wrong: the log is only added to, and every write reads it afresh first.
//   makeLiveLog({ tablesFor, clock }) -> ...
const F = require('./live-fold');
const { makeLocks } = require('./labs-store');

const LOG_MS = 1000;               // how old the log may be for a poll
const SEEN_READ_MS = 5000;
const SEEN_WRITE_MS = 10000;
const CLAIMS_MS = 3000;
const SIGNAL_READ_MS = 1000;
const CLAIM_GRACE = 60000;         // a claim whose session has no log yet is somebody starting it
const TRIES = 12;
const FORGET_MS = 10 * 60000;      // a session nobody asked about for this long leaves the memory

const isDuplicate = (e) => /duplicate|unique/i.test(`${e && e.code ? e.code : ''} ${e && e.message ? e.message : ''}`);
const num = (v) => Number(v) || 0;
// Rows in the order they were made. A ROWID is past 2^53, so it is compared as text.
const byRow = (a, b) => { const x = String(a.id || a.ROWID || '').replace(/^m/, ''), y = String(b.id || b.ROWID || '').replace(/^m/, ''); return x.length - y.length || (x < y ? -1 : x > y ? 1 : 0); };

function makeLiveLog({ tablesFor = null, clock = Date.now } = {}) {
  const lock = makeLocks();
  const cache = new Map();         // session -> {state, readAt, seen: Map, seenAt, signals, signalsAt, sweptAt, usedAt, mine: Map(who -> {id, at})}
  const claims = new Map();        // place -> {at, map: laptop -> session}

  function entry(id, now) {
    let c = cache.get(id);
    if (!c) {
      if (cache.size > 200) for (const [k, x] of cache) if (now - x.usedAt > FORGET_MS) cache.delete(k);
      c = { id, state: F.empty(), readAt: -Infinity, seen: new Map(), seenAt: -Infinity, signals: [], signalsAt: -Infinity, sweptAt: -Infinity, usedAt: now, mine: new Map() };
      cache.set(id, c);
    }
    c.usedAt = now;
    return c;
  }

  // Read what has been added to the log since. `fresh`: whatever the age of what is held (before every write).
  async function refresh(v, id, { fresh = false } = {}) {
    return lock('log:' + id, async () => {
      const now = clock();
      const c = entry(id, now);
      if (!fresh && now - c.readAt < LOG_MS) return c;
      let rows = null;
      const tables = tablesFor ? tablesFor(v.req) : null;
      if (tables) rows = await tables.scan('LabLiveEvent', `live_id = '${id}' AND seq_no > ${c.state.n}`, { order: 'seq_no ASC' });
      if (rows === null) rows = (await v.lib.select('LabLiveEvent', { live_id: id }));
      rows = rows.map((r) => ({ ...r, n: num(r.seq_no) })).filter((r) => r.n > c.state.n).sort((a, b) => a.n - b.n || byRow(a, b));
      for (const r of rows) {
        if (r.n <= c.state.n) continue;          // a second row with one number (no unique column): the first one counts
        if (r.n !== c.state.n + 1) break;        // never skip one
        let about = {};
        try { about = JSON.parse(r.about || '{}'); } catch (_) { /* an empty event */ }
        F.apply(c.state, { n: r.n, at: num(r.at_ms), event: r.event, about });
      }
      c.readAt = now;
      return c;
    });
  }

  // Write event number `n`. false: somebody else wrote that number first.
  async function write(v, id, n, at, event, actor, about) {
    const slot = id + ':' + n;
    let made;
    try {
      made = await v.lib.insert('LabLiveEvent', { slot, live_id: id, seq_no: n, at_ms: at, event, actor, about });
    } catch (e) { if (isDuplicate(e)) return false; throw e; }
    // In case the column was not made unique: the first row of a number is the one that counts.
    const rows = await v.lib.select('LabLiveEvent', { slot });
    const first = rows.sort(byRow)[0];
    if (first && String(first.id) !== String(made.id)) { await v.lib.remove('LabLiveEvent', made.id); return false; }
    return true;
  }

  // The one way anything changes. `decide(state, now)` sees the log as it is now and answers {event, about} to write, {answer} to stop, or
  // nothing. When somebody else writes first it is asked again. -> {c, wrote, answer}
  async function append(v, id, actor, decide) {
    for (let i = 0; i < TRIES; i++) {
      const c = await refresh(v, id, { fresh: true });
      const now = clock();
      const next = c.state.n + 1;    // taken before deciding: anything added meanwhile makes the write fail, and it is decided again
      const d = await decide(c.state, now, c);
      if (!d || d.answer) return { c, wrote: false, answer: d ? d.answer : undefined };
      const about = JSON.stringify(d.about || {});
      if (about.length > 9500) return { c, wrote: false, answer: { status: 400, body: { error: 'That is too long.', code: 'bad_request' } } };
      if (await write(v, id, next, Math.max(now, c.state.at), d.event, actor, about)) {
        await refresh(v, id, { fresh: true });
        return { c, wrote: true };
      }
    }
    throw Object.assign(new Error('the session is busy'), { code: 'busy_log' });
  }

  // ---- who was last seen (a person or a laptop), and which laptops are held
  async function seen(v, id, { fresh = false } = {}) {
    const now = clock(), c = entry(id, now);
    if (!fresh && now - c.seenAt < SEEN_READ_MS) return c.seen;
    const map = new Map();
    for (const r of await v.lib.select('LabLiveSlot', { live_id: id })) {
      if (r.slot.startsWith('p:')) map.set(r.holder, num(r.at_ms));
    }
    for (const [who, at] of c.seen) if (at > (map.get(who) || 0)) map.set(who, at);
    c.seen = map;
    c.seenAt = now;
    return map;
  }
  async function touch(v, id, who) {
    const now = clock(), c = entry(id, now);
    c.seen.set(who, now);
    const mine = c.mine.get(who);
    if (mine && now - mine.at < SEEN_WRITE_MS) return;
    const slot = `p:${id}:${who}`;
    let row = mine && mine.id;
    c.mine.set(who, { id: row, at: now });
    if (!row) {
      const have = (await v.lib.select('LabLiveSlot', { slot }))[0];
      if (have) row = have.id;
      else {
        try { row = (await v.lib.insert('LabLiveSlot', { slot, live_id: id, holder: who, at_ms: now })).id; } catch (e) { if (!isDuplicate(e)) throw e; }
        c.mine.set(who, { id: row, at: now });
        return;
      }
    }
    await v.lib.update('LabLiveSlot', row, { at_ms: now });
    c.mine.set(who, { id: row, at: now });
  }

  // Hold a laptop for a session: one session at a time on one laptop. false: another has it.
  async function claim(v, place, laptop, id) {
    const slot = 'l:' + laptop;
    for (let i = 0; i < 3; i++) {
      const now = clock();
      let made = null;
      try { made = await v.lib.insert('LabLiveSlot', { slot, live_id: id, holder: place, at_ms: now }); } catch (e) { if (!isDuplicate(e)) throw e; }
      const rows = (await v.lib.select('LabLiveSlot', { slot })).sort((a, b) => num(a.at_ms) - num(b.at_ms) || byRow(a, b));
      const owner = rows[0];
      if (made && owner && String(owner.id) === String(made.id)) { claims.delete(place); return true; }
      if (made) await v.lib.remove('LabLiveSlot', made.id);
      if (!owner) continue;
      // A claim left behind (its session ended, or let the laptop go) is taken away.
      const c = await refresh(v, owner.live_id, { fresh: true });
      const stale = c.state.n ? !!c.state.ended || !c.state.laptops.has(laptop) : now - num(owner.at_ms) > CLAIM_GRACE;
      if (!stale) return false;
      await v.lib.remove('LabLiveSlot', owner.id);
    }
    return false;
  }
  async function release(v, place, laptop, id) {
    for (const r of await v.lib.select('LabLiveSlot', { slot: 'l:' + laptop })) if (r.live_id === id) await v.lib.remove('LabLiveSlot', r.id);
    claims.delete(place);
  }
  // Which session holds each laptop of a lab: laptop -> session.
  async function held(v, place, { fresh = false } = {}) {
    const now = clock(), c = claims.get(place);
    if (!fresh && c && now - c.at < CLAIMS_MS) return c.map;
    const map = new Map();
    for (const r of await v.lib.select('LabLiveSlot', { holder: place })) if (r.slot.startsWith('l:')) map.set(r.slot.slice(2), r.live_id);
    claims.set(place, { at: now, map });
    return map;
  }

  // ---- introductions
  async function signals(v, id, { fresh = false } = {}) {
    const now = clock(), c = entry(id, now);
    if (!fresh && now - c.signalsAt < SIGNAL_READ_MS) return c.signals.filter((s) => num(s.expires_ms) > now);
    const live = [];
    for (const r of await v.lib.select('LabLiveSignal', { live_id: id })) {
      if (num(r.expires_ms) > now) live.push(r);
      else await v.lib.remove('LabLiveSignal', r.id);
    }
    c.signals = live.sort((a, b) => num(a.expires_ms) - num(b.expires_ms));
    c.signalsAt = now;
    return c.signals;
  }
  async function send(v, id, row) {
    await v.lib.insert('LabLiveSignal', { ...row, live_id: id });
    entry(id, clock()).signalsAt = -Infinity;
  }
  async function drop(v, id, rows) {
    if (!rows.length) return;
    for (const r of rows) await v.lib.remove('LabLiveSignal', r.id);
    entry(id, clock()).signalsAt = -Infinity;
  }

  // Everything kept beside the log, when a session ends.
  async function clear(v, id, place) {
    for (const r of await v.lib.select('LabLiveSlot', { live_id: id })) await v.lib.remove('LabLiveSlot', r.id);
    for (const r of await v.lib.select('LabLiveSignal', { live_id: id })) await v.lib.remove('LabLiveSignal', r.id);
    const c = entry(id, clock());
    c.seen = new Map(); c.mine = new Map(); c.signals = [];
    claims.delete(place);
  }

  return { entry, refresh, append, seen, touch, claim, release, held, signals, send, drop, clear };
}

module.exports = { makeLiveLog, isDuplicate, LOG_MS };
