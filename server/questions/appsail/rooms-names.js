'use strict';
// A room's own simple link (plans/rooms/briefs/day-27-room-link.md; the contract is in plans/rooms/reports/d27-link-S.md): a name, first
// come first served over all accounts, that leads to the room's call while the room is open.
//   GET  /api/rooms/names                             -> {base, names: [{name, room, current}]}
//   POST /api/rooms/names/check {name, room}          -> {ok, name, free, why?, offers, from?}
//   POST /api/rooms/names       {name, room, title?}  -> the row
//   POST /api/rooms/names/remove {name}               -> {ok}
//   GET  /api/go        (X-Room-Name)  -> {open, title}     anyone
//   POST /api/go/join   (X-Room-Name)  -> {url}             anyone, while people can join
// The open routes say nothing of whose it is. The call's address is only ever in the room's live entry (rooms-here.js).
// Table RoomName, its `name` column unique in the Data Store: a refused insert is "taken". Never kept in memory (libstore.js).
const { makeLimits } = require('./limits');
const { originOf } = require('./sessions');
const N = require('./room-names');

const PER_ROOM = 5, PER_ACCOUNT = 50;
const FRESH_MS = 60000;   // how long a looked-up name is answered from the cache; a change here drops it at once
const ROOM_RE = /^[0-9A-F]{8}-[0-9A-F]{4}-[0-9A-F]{4}-[0-9A-F]{4}-[0-9A-F]{12}$/;

const out = (status, body) => ({ status, body });
const fail = (status, error, message, more) => out(status, { error, message, ...more });
const WHY = {
  short: 'Use 3 characters or more.', long: 'Use 40 characters or fewer.', letters: 'Use at least one letter.',
  reserved: 'That one is kept for Greenroom.', taken: 'That one is taken.',
};
const slow = () => fail(429, 'slow', 'Slow down a little, then try again.', { retryMs: 10000 });
const unknown = () => fail(404, 'unknown', 'We don’t know this link.');
const clean = (v) => (typeof v === 'string' ? v.replace(/[\u0000-\u001f\u007f]/g, ' ').replace(/\s+/g, ' ').trim().slice(0, 80) : '');
const obj = (v) => !!v && typeof v === 'object' && !Array.isArray(v);
const has = (o, k) => Object.prototype.hasOwnProperty.call(o, k);

function makeRoomsNames({ auth, libFor, liveCache, roomsHere, env = process.env, clock = Date.now }) {
  const limits = makeLimits();   // its own
  const queues = new Map();      // one person's writes, one after another, in this process
  function inTurn(u, f) {
    const run = (queues.get(u) || Promise.resolve()).then(f);
    const done = run.then(() => {}, () => {});
    queues.set(u, done);
    done.then(() => { if (queues.get(u) === done) queues.delete(u); });
    return run;
  }
  async function owner(req) {
    const me = await auth.userFor(req);
    if (!me) return { res: fail(401, 'signin', 'Sign in first.') };
    if (!me.deviceId && req.headers['x-greenroom'] !== '1') return { res: fail(403, 'forbidden', 'forbidden') };
    return { me, u: String(me.userId) };
  }
  const kept = (lib, name) => lib.select('RoomName', { name });
  const mineOf = (lib, u) => lib.select('RoomName', { owner_id: u });
  // Should the column not be unique after all, the first row made is the one that counts.
  const first = (rows) => rows.slice().sort((a, b) => (BigInt(a.id) < BigInt(b.id) ? -1 : 1))[0];
  const forget = (name) => liveCache.del('gn:' + name);

  function shown(rows) {
    const current = new Map();
    for (const r of rows) { const had = current.get(r.room_id); if (!had || Number(r.picked) > Number(had.picked)) current.set(r.room_id, r); }
    return rows.slice().sort((a, b) => Number(b.picked) - Number(a.picked)).map((r) => ({ name: r.name, room: r.room_id, current: current.get(r.room_id) === r }));
  }
  const base = (req) => (env.ROOM_LINK_BASE ? env.ROOM_LINK_BASE.replace(/\/*$/, '/')
    : (env.PUBLIC_ORIGIN ? env.PUBLIC_ORIGIN.replace(/\/+$/, '') : originOf(req)) + '/go/#');

  async function all({ req }) {
    const o = await owner(req);
    if (o.res) return o.res;
    return out(200, { base: base(req), names: shown(await mineOf(libFor(req), o.u)) });
  }

  // The owner's first name in front and behind, only those nobody has.
  async function offers(lib, me, name) {
    const who = N.nameOf(String(me.name || '').split('@')[0]).split('-')[0].slice(0, 20);
    if (!who) return [];
    const cut = name.slice(0, 39 - who.length).replace(/-$/, '');
    const free = [];
    for (const o of new Set([`${who}-${cut}`, `${cut}-${who}`])) if (!N.why(o) && !(await kept(lib, o)).length) free.push(o);
    return free;
  }

  // The signed-in owner's request about a name: {o, name, room} or {res}.
  async function asked(req, body) {
    const o = await owner(req);
    if (o.res) return o;
    if (!limits.allow('cards', o.u, clock())) return { res: slow() };
    if (typeof body.name !== 'string' || body.name.length > 200 || typeof body.room !== 'string' || !ROOM_RE.test(body.room)) return { res: fail(400, 'bad', 'bad request') };
    return { o, name: N.nameOf(body.name), room: body.room };
  }

  async function check({ req, body }) {
    const a = await asked(req, body);
    if (a.res) return a.res;
    const lib = libFor(req);
    const say = async (why, more) => out(200, { ok: true, name: a.name, free: !why, ...(why ? { why } : {}), offers: why === 'taken' || why === 'reserved' ? await offers(lib, a.o.me, a.name) : [], ...more });
    const bad = N.why(a.name);
    if (bad) return say(bad);
    const rows = await kept(lib, a.name);
    if (!rows.length) return say(null);
    const row = first(rows);
    if (String(row.owner_id) !== a.o.u) return say('taken');
    return say(null, row.room_id === a.room ? {} : { from: row.room_id });
  }

  async function take({ req, body }) {
    const a = await asked(req, body);
    if (a.res) return a.res;
    const { o, name, room } = a;
    const lib = libFor(req);
    const bad = N.why(name);
    if (bad) return fail(400, bad, WHY[bad], bad === 'reserved' ? { offers: await offers(lib, o.me, name) } : {});
    const taken = async () => fail(409, 'taken', WHY.taken, { offers: await offers(lib, o.me, name) });
    return inTurn(o.u, async () => {
      const rows = await kept(lib, name);
      const row = rows.length ? first(rows) : null;
      if (row && String(row.owner_id) !== o.u) return taken();
      const others = (await mineOf(lib, o.u)).filter((r) => r.name !== name);
      if (others.filter((r) => r.room_id === room).length >= PER_ROOM) return fail(409, 'full', 'This room has 5 names. Remove one to add another.', { limit: 'room' });
      if (!row && others.length >= PER_ACCOUNT) return fail(409, 'full', 'You have 50 names. Remove one to add another.', { limit: 'account' });
      const title = clean(body.title);
      const values = { room_id: room, picked: clock(), ...(title ? { title } : {}) };
      if (row) await lib.update('RoomName', row.id, values);
      else {
        let made;
        try { made = await lib.insert('RoomName', { name, owner_id: o.u, title, ...values }); } catch (e) {
          // Refused because somebody was first (the column is unique), or a real trouble.
          if ((await kept(lib, name)).some((r) => String(r.owner_id) !== o.u)) return taken();
          throw e;
        }
        if (String(first(await kept(lib, name)).id) !== String(made.id)) { await lib.remove('RoomName', made.id); return taken(); }
      }
      await forget(name);
      return out(200, { name, room, current: true });
    });
  }

  async function remove({ req, body }) {
    const o = await owner(req);
    if (o.res) return o.res;
    if (!limits.allow('cards', o.u, clock())) return slow();
    const name = typeof body.name === 'string' && body.name.length <= 200 ? N.nameOf(body.name) : '';
    if (!name) return fail(400, 'bad', 'bad request');
    return inTurn(o.u, async () => {
      const lib = libFor(req);
      for (const r of await kept(lib, name)) if (String(r.owner_id) === o.u) await lib.remove('RoomName', r.id);
      await forget(name);
      return out(200, { ok: true });
    });
  }

  // {u, room, title} of a name somebody has, or null.
  async function looked(req, name) {
    const had = await liveCache.get('gn:' + name);
    if (had && clock() - had.at < FRESH_MS) return had;
    const lib = libFor(req);
    const rows = await kept(lib, name);
    if (!rows.length) return null;
    const row = first(rows), u = String(row.owner_id);
    let card = '';
    // The room's name as it is now, when its card is on the web. Without that table the one given with the link does.
    try { card = ((await lib.select('RoomCard', { owner_id: u, room_id: row.room_id })).find((c) => !(Number(c.deleted) > 0)) || {}).name || ''; } catch (_) { /* as above */ }
    const found = { u, room: row.room_id, title: card || row.title || '', at: clock() };
    await liveCache.put('gn:' + name, found, { ttlHours: 1 });
    return found;
  }

  // {title, url} for the open routes, or {res}. url is '' while nobody can join.
  async function door(req, kind, ip) {
    if (!limits.allow(kind, ip, clock())) return { res: slow() };
    const name = String(req.headers['x-room-name'] || '');
    if (name.length > 40 || N.nameOf(name) !== name || N.why(name)) return { res: unknown() };
    const r = await looked(req, name);
    if (!r) return { res: unknown() };
    const open = (await roomsHere.everyOpen(r.u)).filter((e) => e.saved === r.room);
    const e = open.find((x) => x.join) || open[0];
    return { title: (e && e.name) || r.title || 'Room', url: (e && e.join) || '' };
  }
  async function go({ req, ip }) {
    const d = await door(req, 'golook', ip);
    return d.res || out(200, { open: !!d.url, title: d.title });
  }
  async function join({ req, ip }) {
    const d = await door(req, 'gojoin', ip);
    if (d.res) return d.res;
    return d.url ? out(200, { url: d.url }) : fail(409, 'closed', 'This room is not open.');
  }

  const ROUTES = {
    '/api/rooms/names': { GET: all, POST: take },
    '/api/rooms/names/check': { POST: check },
    '/api/rooms/names/remove': { POST: remove },
    '/api/go': { GET: go },
    '/api/go/join': { POST: join },
  };
  const match = (pathname) => (has(ROUTES, pathname) ? ROUTES[pathname] : null);

  async function handle({ route, req, ip, read }) {
    const run = has(route, req.method) ? route[req.method] : null;
    if (!run) return fail(405, 'method', 'method not allowed');
    const body = req.method === 'POST' ? await read() : {};
    if (!obj(body)) return fail(400, 'bad', 'bad request');
    try { return await run({ req, body, ip }); } catch (e) {
      if (e && (e.code === 'not_ready' || e.code === 'unavailable')) return fail(503, 'not_ready', 'Room links are not ready yet. Try again later.', { retryMs: 60000 });
      throw e;
    }
  }

  return { match, handle };
}

module.exports = { makeRoomsNames, PER_ROOM, PER_ACCOUNT };
