'use strict';
// What every server instance must agree on, kept in LabLiveSlot (its `slot` column is unique): a signature used once, and a lock by name.
// Neither row is a session's: `live_id` says which kind it is, so no read of a session's or a lab's rows meets them.
//   makeShared({ clock, wait, every }) -> { once(lib, key, ttl), holding(lib, name, fn) }
const crypto = require('node:crypto');
const { isDuplicate } = require('./live-log');

const T = 'LabLiveSlot';
const SWEEP_MS = 5 * 60000;    // how often an instance clears away the used signatures that ran out
const STALE_MS = 60000;        // a lock this old was left by an instance that stopped
const RENEW_MS = 20000;        // a held lock is marked this often, so that long work is not taken for a stopped instance
const GAP_MS = 250;
const TRIES = 40;

const num = (v) => Number(v) || 0;
const slotOf = (kind, key) => kind + ':' + crypto.createHash('sha256').update(key).digest('base64url');
// A ROWID is past 2^53, so rows are put in the order they were made as text.
const byRow = (a, b) => { const x = String(a.id).replace(/^m/, ''), y = String(b.id).replace(/^m/, ''); return x.length - y.length || (x < y ? -1 : x > y ? 1 : 0); };

// Calls fn every `ms` until what it returns is called.
const repeat = (fn, ms) => { const t = setInterval(fn, ms); t.unref(); return () => clearInterval(t); };

function makeShared({ clock = Date.now, wait = (ms) => new Promise((r) => setTimeout(r, ms)), every = repeat } = {}) {
  let sweptAt = -Infinity;

  // The row of this slot, if it is ours: null when another holds it. In case the column was not made unique, the first row counts.
  async function take(lib, slot, kind, holder) {
    let made;
    try { made = await lib.insert(T, { slot, live_id: kind, holder, at_ms: clock() }); } catch (e) { if (isDuplicate(e)) return null; throw e; }
    const first = (await lib.select(T, { slot })).sort(byRow)[0];
    if (first && String(first.id) !== String(made.id)) { await lib.remove(T, made.id); return null; }
    return made;
  }
  const drop = async (lib, id) => { try { await lib.remove(T, id); } catch (_) { /* gone already */ } };

  // False when `key` was used before, on any instance. Remembered for at least `ttl`.
  async function once(lib, key, ttl) {
    const now = clock();
    if (now - sweptAt >= SWEEP_MS) {
      sweptAt = now;
      for (const r of await lib.select(T, { live_id: 'nonce' })) if (now - num(r.at_ms) > ttl) await drop(lib, r.id);
    }
    return !!(await take(lib, slotOf('n', key), 'nonce', 'nonce'));
  }

  // Runs fn while no other instance runs one under the same name, however long it takes. Throws {code: 'locked'} when it stays held.
  async function holding(lib, name, fn) {
    const slot = slotOf('k', name), holder = crypto.randomBytes(12).toString('hex');
    for (let i = 0; i < TRIES; i++) {
      const mine = await take(lib, slot, 'lock', holder);
      if (mine) {
        let mark = Promise.resolve();
        // A mark that fails is tried again at the next turn.
        const stop = every(() => { mark = lib.update(T, mine.id, { at_ms: clock() }).catch(() => {}); return mark; }, RENEW_MS);
        try { return await fn(); } finally { stop(); await mark; await drop(lib, mine.id); }
      }
      const held = (await lib.select(T, { slot })).sort(byRow)[0];
      if (held && clock() - num(held.at_ms) >= STALE_MS) await drop(lib, held.id);
      else await wait(GAP_MS);
    }
    throw Object.assign(new Error('somebody else is writing'), { code: 'locked' });
  }

  return { once, holding };
}

module.exports = { makeShared, STALE_MS, RENEW_MS };
