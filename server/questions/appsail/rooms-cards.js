'use strict';
// A room's card: the part of a room that means the same on any Mac (plans/rooms/briefs/day-27-rooms-on-the-web.md), kept for its owner so
// the rooms web app and their other Macs have it, and shared as a copy by one lasting link.
//   GET  /api/rooms/cards                      -> {cards: [{room, card, rev, updated, madeOn, shared}], gone: [room]}
//   POST /api/rooms/cards          {room, base, set: {<field>: value|null}, name?} -> {rev, card}     base 0 makes it
//   POST /api/rooms/cards/delete   (a Mac) {room, off?, double?} -> {ok}   off: web control was switched off: no trace is kept, it can be made again
//   `double` (a Mac): a second own room made by mistake. It may be deleted, and `set: {personal: null}` takes its mark off.
//   POST /api/rooms/share          {room, on} -> {link} | {ok}
//   GET  /api/rooms/shared/<token>             (no sign-in) -> {name, by, card}
//   POST /api/rooms/shared/<token>/add         -> {room}    a copy of their own
// Every read and write of a card is under the signed-in owner's id. A later write wins, field by field: only the fields sent change.
// A card never holds a meeting link, a device or a file (the Mac leaves them out); unknown fields are kept as they came.
// Tables RoomCard and RoomShare, never kept in memory (libstore.js): until they are made, every route here answers 503.
const crypto = require('node:crypto');
const { makeLimits } = require('./limits');
const { originOf } = require('./sessions');

const MAX_CARD = 9000;              // characters of the stored text (a Data Store text column holds 10,000)
const MAX_CARDS = 200;              // live rooms per person
const GONE_MS = 60 * 86400000;      // how long a deleted room is told to the other side
const AGAIN_MS = 60000;             // Add pressed twice within this gives the same room
const ROOM_RE = /^[0-9A-F]{8}-[0-9A-F]{4}-[0-9A-F]{4}-[0-9A-F]{4}-[0-9A-F]{12}$/;
const TOKEN_RE = /^[A-Za-z0-9_-]{22}$/;   // 128 bits
const FIELD_RE = /^[A-Za-z][A-Za-z0-9_]{0,39}$/;

const out = (status, body) => ({ status, body });
const bad = (error = 'bad request') => out(400, { error });
const noRoom = () => out(404, { error: 'There is no such room.' });
const goneRoom = () => out(410, { error: 'That room was deleted.' });
const noLink = () => out(404, { error: 'This link is off, or never was.' });
const tooMany = () => out(409, { error: 'You have 200 rooms. Delete one to add another.' });
const slow = () => out(429, { error: 'Slow down a little, then try again.', retryMs: 10000 });
const hashOf = (token) => crypto.createHash('sha256').update(token).digest('hex');

const has = (o, k) => Object.prototype.hasOwnProperty.call(o, k);
const obj = (v) => !!v && typeof v === 'object' && !Array.isArray(v);
const str = (max, min = 0) => (v) => typeof v === 'string' && v.length >= min && v.length <= max;
const bool = (v) => typeof v === 'boolean';
const list = (max, of) => (v) => Array.isArray(v) && v.length <= max && v.every(of);
const rect = (r) => obj(r) && ['x', 'y', 'w', 'h'].every((k) => Number.isFinite(r[k]) && Math.abs(r[k]) <= 100);
const optional = (v, ok) => v === undefined || v === null || ok(v);
const part = (p) => obj(p) && str(64, 1)(p.id) && str(40, 1)(p.role) && rect(p.rect) && optional(p.shape, str(40)) && optional(p.whole, bool) && optional(p.picture, str(200));
const layout = (l) => obj(l) && str(64, 1)(l.id) && optional(l.name, str(80)) && list(32, part)(l.parts);
// What each known field may be. A value this build does not know inside a word or a list is kept.
const KNOWN = {
  questions: bool, guests: bool, recordOnOpen: bool, keepsLastFive: bool, autoAdmit: bool, saysRunsOn: bool, shareOnOpen: bool, presenterLaptop: bool, includeMe: bool,
  separateRecording: bool, audienceScreen: bool, secondDisplay: bool,
  onePicture: bool, pictureLayout: str(80, 1),
  personal: bool,
  // The room's picture, one of the ten by name, and that the Mac has one of its own over it (the file is never sent).
  picture: str(40, 1), ownPicture: bool,
  recordingLayout: str(120, 1), audienceLayout: str(200, 1), background: str(80, 1), callCameras: str(40, 1),
  audienceParts: list(24, str(40, 1)), secondPieces: list(24, str(40, 1)), ownLayouts: list(200, layout),
  countdown: (v) => Number.isInteger(v) && v >= 0 && v <= 600,
};

// The same value with every object's keys in order; refused when it nests deeper than any card does.
function sorted(v, depth = 0) {
  if (!v || typeof v !== 'object') return v;
  if (depth > 8) throw Object.assign(new Error('too deep'), { code: 'deep' });
  if (Array.isArray(v)) return v.map((x) => sorted(x, depth + 1));
  return Object.fromEntries(Object.keys(v).sort().map((k) => [k, sorted(v[k], depth + 1)]));
}
const cardOf = (name, fields) => sorted({ v: 1, name, fields });
const cleanName = (v) => (typeof v === 'string' ? v.replace(/[\u0000-\u001f\u007f]/g, ' ').replace(/\s+/g, ' ').trim() : '');
const nameOk = (n) => n.length >= 1 && n.length <= 80;
function fieldsOf(row) {
  try { const c = JSON.parse(row.card); return obj(c) && obj(c.fields) ? c.fields : {}; } catch (_) { return {}; }
}
const deleted = (row) => Number(row.deleted) > 0;
// `personal`: the one room of theirs that is never deleted. A copy of a room never is.
const own = (row) => fieldsOf(row).personal === true;
const copied = (row) => { const fields = fieldsOf(row); delete fields.personal; return fields; };

// What a POST asks to set, checked: null, or why not.
function refused(set) {
  if (!obj(set)) return 'bad request';
  for (const [k, v] of Object.entries(set)) {
    if (!FIELD_RE.test(k) || k === 'name') return 'That setting has no such name.';
    if (v !== null && has(KNOWN, k) && !KNOWN[k](v)) return `The value of "${k}" is not one a room can have.`;
  }
  return null;
}

function makeRoomsCards({ auth, libFor, liveCache, env = process.env, clock = Date.now, randomBytes = crypto.randomBytes }) {
  const limits = makeLimits();   // its own
  const queues = new Map();      // one person's writes, one after another, in this process

  function inTurn(u, f) {
    const run = (queues.get(u) || Promise.resolve()).then(f);
    const done = run.then(() => {}, () => {});
    queues.set(u, done);
    done.then(() => { if (queues.get(u) === done) queues.delete(u); });
    return run;
  }

  // {me, u} of the Mac, or of a signed-in person on our own page; else {res}.
  async function owner(req) {
    const me = await auth.userFor(req);
    if (!me) return { res: out(401, { error: 'Sign in first.' }) };
    if (!me.deviceId && req.headers['x-greenroom'] !== '1') return { res: out(403, { error: 'forbidden' }) };
    return { me, u: String(me.userId) };
  }

  // The room's row (the newest, should two instances ever have made it twice), with any others.
  async function rowsOf(lib, u, room) {
    const rows = await lib.select('RoomCard', { owner_id: u, room_id: room });
    return rows.sort((a, b) => Number(b.rev) - Number(a.rev) || Number(b.updated) - Number(a.updated));
  }
  const liveCount = async (lib, u) => new Set((await lib.select('RoomCard', { owner_id: u })).filter((r) => !deleted(r)).map((r) => r.room_id)).size;
  const hasOwn = async (lib, u, but) => (await lib.select('RoomCard', { owner_id: u })).some((r) => r.room_id !== but && !deleted(r) && own(r));
  async function endShare(lib, u, room) {
    for (const s of await lib.select('RoomShare', { owner_id: u, room_id: room })) await lib.remove('RoomShare', s.id);
  }

  async function all({ req }) {
    const o = await owner(req);
    if (o.res) return o.res;
    const lib = libFor(req), now = clock();
    const [rows, shares] = await Promise.all([lib.select('RoomCard', { owner_id: o.u }), lib.select('RoomShare', { owner_id: o.u })]);
    const newest = new Map();
    for (const r of rows) { const had = newest.get(r.room_id); if (!had || Number(r.rev) > Number(had.rev)) newest.set(r.room_id, r); }
    const shared = new Set(shares.map((s) => s.room_id));
    const cards = [], gone = [];
    for (const r of newest.values()) {
      if (deleted(r)) { if (now - Number(r.deleted) < GONE_MS) gone.push(r.room_id); continue; }
      cards.push({ room: r.room_id, card: cardOf(r.name, fieldsOf(r)), rev: Number(r.rev), updated: Number(r.updated), madeOn: r.made_on === 'mac' ? 'mac' : 'web', shared: shared.has(r.room_id) });
    }
    cards.sort((a, b) => b.updated - a.updated || (a.room < b.room ? -1 : 1));
    return out(200, { cards, gone });
  }

  async function write({ req, body }) {
    const o = await owner(req);
    if (o.res) return o.res;
    if (!limits.allow('cards', o.u, clock())) return slow();
    const { room, base, set = {} } = body;
    if (typeof room !== 'string' || !ROOM_RE.test(room) || !Number.isInteger(base) || base < 0) return bad();
    const why = refused(set);
    if (why) return bad(why);
    const named = body.name !== undefined && body.name !== null;
    const name = named ? cleanName(body.name) : '';
    if (named && !nameOk(name)) return bad('A room needs a name of 1 to 80 characters.');
    return inTurn(o.u, async () => {
      const lib = libFor(req), now = clock();
      const [row] = await rowsOf(lib, o.u, room);
      if (row && deleted(row)) return goneRoom();
      if (!row) {
        if (base > 0) return noRoom();
        if (!named) return bad('A room needs a name of 1 to 80 characters.');
        if (await liveCount(lib, o.u) >= MAX_CARDS) return tooMany();
      }
      const fields = row ? fieldsOf(row) : {};
      // It is only ever switched on, and only where they have no other: what else is sent still lands.
      const unmarks = body.double === true && !!o.me.deviceId && set.personal === null;
      if (has(set, 'personal') && !unmarks && (set.personal !== true || await hasOwn(lib, o.u, room))) delete set.personal;
      for (const [k, v] of Object.entries(set)) { if (v === null) delete fields[k]; else fields[k] = v; }
      const card = cardOf(named ? name : row.name, fields);
      const text = JSON.stringify(card);
      if (text.length > MAX_CARD) return out(413, { error: 'This room has too much in it to keep on the web.' });
      // Nothing new: no write, the same rev.
      if (row && row.card === text) return out(200, { rev: Number(row.rev), card });
      const rev = row ? Number(row.rev) + 1 : 1;
      const values = { name: card.name, card: text, rev, updated: now };
      if (row) await lib.update('RoomCard', row.id, values);
      else await lib.insert('RoomCard', { owner_id: o.u, room_id: room, ...values, deleted: 0, made_on: o.me.deviceId ? 'mac' : 'web' });
      return out(200, { rev, card });
    });
  }

  async function remove({ req, body }) {
    const o = await owner(req);
    if (o.res) return o.res;
    if (!o.me.deviceId) return out(403, { error: 'Only a linked Mac can do this.' });
    const { room } = body;
    if (typeof room !== 'string' || !ROOM_RE.test(room)) return bad();
    return inTurn(o.u, async () => {
      const lib = libFor(req), now = clock();
      const rows = await rowsOf(lib, o.u, room);
      // Never deleted. Switching its web control off still takes it off the web.
      if (body.off !== true && body.double !== true && rows[0] && !deleted(rows[0]) && own(rows[0])) return out(409, { error: 'This is your own room. It can\u2019t be deleted.' });
      await endShare(lib, o.u, room);
      for (const [i, row] of rows.entries()) {
        if (body.off === true || i > 0) await lib.remove('RoomCard', row.id);
        // The row stays, empty, so that the other side learns of it and a late write is told 410.
        else if (!deleted(row)) await lib.update('RoomCard', row.id, { name: '', card: '', rev: Number(row.rev) + 1, updated: now, deleted: now });
      }
      return out(200, { ok: true });
    });
  }

  async function share({ req, body }) {
    const o = await owner(req);
    if (o.res) return o.res;
    if (!limits.allow('cards', o.u, clock())) return slow();
    const { room, on } = body;
    if (typeof room !== 'string' || !ROOM_RE.test(room) || typeof on !== 'boolean') return bad();
    return inTurn(o.u, async () => {
      const lib = libFor(req);
      if (!on) { await endShare(lib, o.u, room); return out(200, { ok: true }); }
      const [row] = await rowsOf(lib, o.u, room);
      if (!row) return noRoom();
      if (deleted(row)) return goneRoom();
      await endShare(lib, o.u, room);   // only the hash is kept, so a second press makes a new link
      const token = randomBytes(16).toString('base64url');
      // Their name and never their address: this is shown to whoever has the link.
      const by = cleanName(o.me.name).split('@')[0].slice(0, 80) || 'Someone';
      await lib.insert('RoomShare', { token_hash: hashOf(token), room_id: room, owner_id: o.u, owner_name: by, made: clock() });
      return out(200, { link: (env.PUBLIC_ORIGIN ? env.PUBLIC_ORIGIN.replace(/\/+$/, '') : originOf(req)) + '/rooms/get/#' + token });
    });
  }

  // {by, row} of a link that is on, or null. A token is 128 bits; the limits are against hammering.
  async function opened(req, token) {
    if (!TOKEN_RE.test(token)) return null;
    const lib = libFor(req);
    const [link] = await lib.select('RoomShare', { token_hash: hashOf(token) });
    if (!link) return null;
    const [row] = await rowsOf(lib, String(link.owner_id), link.room_id);
    return row && !deleted(row) ? { link, row, by: link.owner_name || 'Someone' } : null;
  }
  const guarded = (ip, now) => !limits.allow('helperip', ip, now) || limits.blocked(ip, now);

  async function look({ req, token, ip }) {
    const now = clock();
    if (guarded(ip, now)) return slow();
    const s = await opened(req, token);
    if (!s) { limits.miss(ip, now); return noLink(); }
    return out(200, { name: s.row.name, by: s.by, card: cardOf(s.row.name, copied(s.row)) });
  }

  async function add({ req, token, ip }) {
    const o = await owner(req);
    if (o.res) return o.res;
    if (guarded(ip, clock()) || !limits.allow('cards', o.u, clock())) return slow();
    return inTurn(o.u, async () => {
      const lib = libFor(req), now = clock();
      const s = await opened(req, token);
      if (!s) { limits.miss(ip, now); return noLink(); }
      const key = 'ca:' + o.u + ':' + hashOf(token).slice(0, 16);
      const had = await liveCache.get(key);
      if (had && now - had.at < AGAIN_MS) {
        const [mine] = await rowsOf(lib, o.u, had.room);
        if (mine && !deleted(mine)) return out(200, { room: had.room });
      }
      if (await liveCount(lib, o.u) >= MAX_CARDS) return tooMany();
      const room = crypto.randomUUID().toUpperCase();
      const text = JSON.stringify(cardOf(s.row.name, copied(s.row)));
      await lib.insert('RoomCard', { owner_id: o.u, room_id: room, name: s.row.name, card: text, rev: 1, updated: now, deleted: 0, made_on: 'web' });
      await liveCache.put(key, { room, at: now }, { ttlHours: 1 });
      return out(200, { room });
    });
  }

  // The methods of a path of this file, or null.
  function match(pathname) {
    if (pathname === '/api/rooms/cards') return { GET: all, POST: write };
    if (pathname === '/api/rooms/cards/delete') return { POST: remove };
    if (pathname === '/api/rooms/share') return { POST: share };
    const m = /^\/api\/rooms\/shared\/([^/]+?)(\/add)?$/.exec(pathname);
    if (!m) return null;
    return m[2] ? { POST: (a) => add({ ...a, token: m[1] }) } : { GET: (a) => look({ ...a, token: m[1] }) };
  }

  async function handle({ route, req, ip, read }) {
    const run = has(route, req.method) ? route[req.method] : null;
    if (!run) return out(405, { error: 'method not allowed' });
    const body = req.method === 'POST' ? await read() : {};
    if (!obj(body)) return bad();
    try { return await run({ req, body, ip }); } catch (e) {
      if (e && e.code === 'deep') return bad();
      // The tables are made in the cloud by hand: until then this is said, and nothing else is touched.
      if (e && (e.code === 'not_ready' || e.code === 'unavailable')) return out(503, { error: "Greenroom can't keep rooms on the web just yet. Try again later.", retryMs: 60000 });
      throw e;
    }
  }

  return { match, handle };
}

module.exports = { makeRoomsCards, MAX_CARD, MAX_CARDS, GONE_MS, AGAIN_MS };
