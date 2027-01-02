'use strict';
// The seven tables of labs (docs/specs/lab-admin.md LA1, LA7) over the existing table layer (libstore.js, through lab-lib.js), so a missing table
// behaves as Lab's other tables do: memory in Development, 503 in Production. Also the one thing that must stay right with two servers
// running: holding a laptop's time (LA3).
//   makeLabsStore({ libFor, tablesFor, clock, wait }) -> (req) -> one request's view of the tables
const L = require('./labs-rules');
const { makeLabLib } = require('./lab-lib');
const { makeLaptopStatus } = require('./laptop-status');

const PAGE_SIZE = 50;              // history
const FULL = 2000;                 // libstore.js reads no more rows than this for one question
const SETTLE_MS = 400;             // how long the first of two simultaneous holders waits for the other to step back
const SWEEP_MAX = 100;

// The columns whose plain names the Data Store may reserve: what the code calls them -> what the table does. Only here; the API keeps the plain ones.
const COLUMNS = {
  LabMember: { until: 'until_ms' },
  LabLaptop: { os: 'os_name', asleep: 'asleep_ms' },
  LabBooking: { request: 'request_id', starts: 'starts_ms', ends: 'ends_ms' },
  LabHistory: { at: 'at_ms', what: 'action' },
  LabJoin: { os: 'os_name' },
};
const rename = (row, names) => (row && names.length ? Object.fromEntries(Object.entries(row).map(([k, v]) => { const hit = names.find(([from]) => from === k); return [hit ? hit[1] : k, v]; })) : row);
const toColumns = (table, row) => rename(row, Object.entries(COLUMNS[table] || {}));
const fromColumns = (table, row) => rename(row, Object.entries(COLUMNS[table] || {}).map(([k, v]) => [v, k]));
// A laptop's row read here is given its newest status (laptop-status.js), and one written as removed loses its cache key. `ids`: row id -> laptop.
const named = (lib, status, ids) => ({
  insert: (t, row) => lib.insert(t, toColumns(t, row)),
  select: async (t, where) => {
    const rows = (await lib.select(t, toColumns(t, where))).map((r) => fromColumns(t, r));
    if (t !== 'LabLaptop') return rows;
    for (const r of rows) ids.set(String(r.id), r.laptop);
    return status.merge(rows);
  },
  update: async (t, id, patch) => {
    await lib.update(t, id, toColumns(t, patch));
    if (t === 'LabLaptop' && patch.state === 'removed' && ids.has(String(id))) await status.drop(ids.get(String(id)));
  },
  remove: (t, id) => lib.remove(t, id),
});

function makeLocks() {
  const tails = new Map();
  // Runs fn alone among those with the same name, in this process.
  return async function lock(name, fn) {
    const before = tails.get(name) || Promise.resolve();
    let release;
    const mine = new Promise((r) => { release = r; });
    const tail = before.then(() => mine);
    tails.set(name, tail);
    await before;
    try { return await fn(); } finally { release(); if (tails.get(name) === tail) tails.delete(name); }
  };
}

function makeLabsStore({ libFor, tablesFor = null, clock = Date.now, wait = (ms) => new Promise((r) => setTimeout(r, ms)), status = makeLaptopStatus({ clock }) }) {
  const lock = makeLocks();
  const ids = new Map();
  let lastAt = 0;

  return function view(req) {
    const lib = named(makeLabLib(libFor(req)), status, ids);
    const one = async (table, where) => (await lib.select(table, where))[0] || null;

    // ---- labs
    const place = async (id) => {
      if (!L.isId(id)) return null;
      const p = await one('LabPlace', { place: id });
      return p && p.state === 'open' ? p : null;   // a deleted lab is not there
    };
    const places = () => lib.select('LabPlace', { state: 'open' });

    // ---- members. A person is matched by user_id, or by email while the row has none, and the id is filled in then (LA2).
    const members = (placeId) => lib.select('LabMember', { place: placeId });
    async function adopt(row, me) {
      if (row.user_id) return row;
      const patch = { user_id: me.userId, ...(row.name ? {} : { name: L.clean(me.name, L.NAME_MAX) }) };
      await lib.update('LabMember', row.id, patch);
      return { ...row, ...patch };
    }
    // Every row of this person, over all labs.
    async function memberships(me) {
      const mine = await lib.select('LabMember', { user_id: me.userId });
      const email = L.lower(me.email);
      if (L.EMAIL_RE.test(email)) {
        for (const r of await lib.select('LabMember', { email })) {
          if (!r.user_id && !mine.some((m) => m.place === r.place)) mine.push(await adopt(r, me));
        }
      }
      return mine;
    }
    const memberOf = async (placeId, me) => (await memberships(me)).find((m) => m.place === placeId) || null;

    // ---- bookings
    const age = async (rows) => {
      const old = clock() - L.KEEP_PAST;
      let n = 0;
      const out = [];
      for (const r of rows) {
        if (L.num(r.ends) >= old) { out.push(r); continue; }
        if (n++ < SWEEP_MAX) await lib.update('LabBooking', r.id, { state: 'ended' });
      }
      return out;
    };
    const bookings = async (where) => age(await lib.select('LabBooking', where));
    // One person's bookings: by account, and by address while a row has none (scheduled before they signed in, LA8), filled in then.
    async function bookingsOf(me, where) {
      const mine = await bookings({ ...where, user_id: me.userId });
      const email = L.lower(me.email);
      if (!L.EMAIL_RE.test(email)) return mine;
      for (const b of await bookings({ ...where, email })) {
        if (b.user_id) continue;
        const patch = { user_id: me.userId, ...(b.name ? {} : { name: L.clean(me.name, L.NAME_MAX) }) };
        await lib.update('LabBooking', b.id, patch);
        mine.push({ ...b, ...patch });
      }
      return mine;
    }
    // What is held on a lab's laptops and has not ended.
    const heldOf = async (placeId) => (await bookings({ place: placeId, state: 'held' })).filter((b) => L.num(b.ends) > clock());

    // LA3. `rows` are new bookings, or waiting ones (with `id`) to be held, all on `laptop`. Writes them as held, then reads what else is
    // held there. A row stays only when no other overlaps it. When only rows written after it do, it waits for them to step back: of two
    // written at once, the first (lowest `updated`, then `booking`) stays. A row never stays while another held row can be seen, so
    // two servers, whatever their clocks say, cannot both keep the same time.
    // All or nothing for the laptop. -> {held: [rows]} | {taken: [{starts, ends}]}
    // `replaced`: booking ids that do not stand in the way, being replaced by these (a booking whose time is changed).
    function hold(laptop, rows, replaced = new Set()) {
      return lock(laptop, async () => {
        const stamp = clock();
        const written = [];
        const putBack = async () => {
          for (const w of written) {
            if (w.was) await lib.update('LabBooking', w.row.id, w.was);
            else await lib.remove('LabBooking', w.row.id);
          }
        };
        const taken = () => rows.map((r) => ({ starts: r.starts, ends: r.ends }));
        try {
          for (const r of rows) {
            const next = { ...r, state: 'held', updated: stamp };
            if (r.id) {
              const have = await one('LabBooking', { id: r.id });
              if (!have || have.state !== 'asked') { await putBack(); return { taken: taken(), gone: true }; }
              const { id, ...patch } = next;
              await lib.update('LabBooking', id, patch);
              written.push({ row: next, was: { state: 'asked', starts: L.num(have.starts), ends: L.num(have.ends), decided_by: have.decided_by || '', updated: L.num(have.updated) } });
            } else {
              const made = await lib.insert('LabBooking', next);
              written.push({ row: { ...next, id: made.id } });
            }
          }
          const mine = new Set(written.map((w) => w.row.booking));
          const rivals = async () => {
            const all = await lib.select('LabBooking', { laptop, state: 'held' });
            if (all.length >= FULL) return null;   // not everything was read: hold nothing rather than hold twice
            await age(all);
            return all.filter((o) => !mine.has(o.booking) && !replaced.has(o.booking) && written.some((w) => L.overlaps(w.row, o)));
          };
          const lost = (others) => written.filter((w) => !others || others.some((o) => L.overlaps(w.row, o))).map((w) => ({ starts: w.row.starts, ends: w.row.ends }));
          let others = await rivals();
          if (others && others.length && others.every((o) => written.every((w) => !L.overlaps(w.row, o) || L.first(w.row, o) < 0))) {
            await wait(SETTLE_MS);
            others = await rivals();
          }
          if (!others || others.length) { const out = lost(others); await putBack(); return { taken: out }; }
          return { held: written.map((w) => w.row) };
        } catch (e) {
          try { await putBack(); } catch (_) { /* the row stays held: a laptop wrongly busy, never wrongly shared */ }
          throw e;
        }
      });
    }
    // Under the same lock as hold, so that a cancel cannot land in the middle of one.
    const patchBooking = (row, patch) => lock(row.laptop, () => lib.update('LabBooking', row.id, { ...patch, updated: clock() }));
    // Cancel the bookings that have not ended and that `which` picks. -> those rows, as they were.
    async function cancel(where, which = () => true, by = '') {
      const gone = [];
      for (const state of ['held', 'asked']) {
        for (const b of await bookings({ ...where, state })) {
          if (L.num(b.ends) <= clock() || !which(b)) continue;
          await patchBooking(b, { state: 'cancelled', decided_by: by });
          gone.push(b);
        }
      }
      return gone;
    }

    // ---- history
    async function record(placeId, who, what, about = {}) {
      const at = Math.max(clock(), lastAt + 1);   // the page cursor is this time
      lastAt = at;
      try { await lib.insert('LabHistory', { place: placeId, at, who_email: who, what, about: JSON.stringify(about) }); }
      catch (e) { console.error('lab history not saved', what, e && e.code ? e.code : ''); }
    }
    // Newest first. The table layer's own ordered read where there is one; else every row, sorted.
    async function history(placeId, before) {
      let rows = null;
      const tables = tablesFor && L.isId(placeId) ? tablesFor(req) : null;
      if (tables) rows = await tables.scan('LabHistory', `place = '${placeId}'${before ? ` AND at_ms < ${Math.floor(before)}` : ''}`, { order: 'at_ms DESC', max: PAGE_SIZE + 1 });
      if (rows !== null) rows = rows.map((r) => fromColumns('LabHistory', r));
      if (rows === null) rows = (await lib.select('LabHistory', { place: placeId })).filter((r) => !before || L.num(r.at) < before).sort((a, b) => L.num(b.at) - L.num(a.at));
      return { rows: rows.slice(0, PAGE_SIZE), next: rows.length > PAGE_SIZE ? L.num(rows[PAGE_SIZE - 1].at) : 0 };
    }

    // The sessions started since `since`, of one lab or of all: newest first, at most `max`. Ordered by the table layer, so that it is
    // the oldest that fall outside a bounded read, never just some.
    async function lives({ place = '', since = 0 }, max = SESSIONS_MAX) {
      const tables = tablesFor && (!place || L.isId(place)) ? tablesFor(req) : null;
      const where = [place ? `place = '${place}'` : '', `started_ms >= ${Math.max(0, Math.floor(since))}`].filter(Boolean).join(' AND ');
      const rows = tables ? await tables.scan('LabLive', where, { order: 'started_ms DESC', max }) : null;
      if (rows !== null) return rows;
      return (await lib.select('LabLive', place ? { place } : {})).filter((r) => L.num(r.started_ms) >= since).sort((a, b) => L.num(b.started_ms) - L.num(a.started_ms)).slice(0, max);
    }

    return { req, lib, lives, freshen: status.freshen, one, place, places, members, memberships, memberOf, adopt, bookings, bookingsOf, heldOf, hold, patchBooking, cancel, record, history, lock };
  };
}

const SESSIONS_MAX = 2000;

module.exports = { makeLabsStore, makeLocks, PAGE_SIZE, COLUMNS };
