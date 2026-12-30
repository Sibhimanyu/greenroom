'use strict';
// One link for a room: the introduction desk between a guest's browser and the Mac. The room's address is stored (table
// GuestRoom: id, the host key's hash); everything live is in memory, as the Stage's is, so ONE AppSail instance is
// assumed and a restart means the Mac and the pages join again. The pages poll. Separate from stage.js on purpose, with
// its own limits and ceilings (guest-rules.js): the everyday app's live rooms share this server and must not suffer.
// A message is dropped once it has been read (`after`), and a room's row is read from the table once.
//
// No room's id is in a request's path (paths are logged): it travels in the X-Room header.
//   POST /api/guests/room                              -> {id, hostKey}           (a new permanent address; the Mac signed in)
//   GET  /api/guests/desk                              -> {open, title?, call?, keeps?}   (nothing else while closed; call: one is
//                                                                                  on; keeps: the last 5 minutes are kept)
//   Mac (X-Host-Key):
//   POST desk/open    {title?, meetingURL?, fresh?, keeps?} -> {ok}               (again every 20 s; fresh: a new opening)
//   POST desk/close                                    -> {ok}
//   POST desk/retire                                   -> {ok}                    ("Make a new link": this one stops)
//   POST desk/admit   {ticket, allow, reason?}         -> {ok}                    (reason 'full': go to the call; 'removed')
//   POST desk/here    {code}                           -> {ok}                    (the code on the Mac for one phone: one use,
//                                                                                  5 minutes, kept as a hash)
//   POST desk/signal  {to, type, data}                 -> {ok}                    ('move' also lets that page have the address;
//                                                                                  'busy', 'lost' and 'rescan' end that ticket)
//   GET  desk/signals?after=n                          -> {signals:[{seq, from, type, data}]}
//   Page (X-Guest-Ticket after probe):
//   POST desk/probe   {device?}                        -> {ticket}                (404 while closed, 403 once turned away)
//   POST desk/knock   {name, away?, was?, here?, again?} -> {ok}                  (away: will come by the call;
//                                                                                  was: the ticket of a visit cut off;
//                                                                                  here: scanned the Mac's code, never
//                                                                                  given the meeting's address; again: the
//                                                                                  key a phone kept, for the Mac to know)
//   POST desk/signal  {type, data}                     -> {ok}
//   GET  desk/signals?after=n                          -> {open, signals}
//   GET  desk/meeting                                  -> {url}                   (only once the host has let that page in)

const crypto = require('node:crypto');
const G = require('./guest-rules');

const out = (status, body) => ({ status, body });
const err = (status, error) => out(status, { error });
const HERE_MS = 5 * 60 * 1000;
const hashKey = (k) => crypto.createHash('sha256').update(String(k)).digest('hex');
const same = (a, b) => { const x = Buffer.from(String(a)), y = Buffer.from(String(b)); return x.length === y.length && crypto.timingSafeEqual(x, y); };

function makeGuests({ randomBytes = crypto.randomBytes, clock = Date.now } = {}) {
  const live = new Map();   // id -> {openUntil, title, meetingURL, seq, hostBox, tickets: Map<ticket, {seen, box, name, knock, ip, device}>, bytes, turnedAway}
  const rows = new Map();   // id -> the table's row, for rooms that exist
  const counts = new Map(); // key -> {from, n}
  const made = new Map();   // address -> [ms]
  let day = { from: 0, n: 0 };
  let total = 0;            // bytes of mail waiting, all rooms
  let swept = 0;
  const id32 = () => randomBytes(16).toString('hex');

  function within(key, limit, now) {
    let c = counts.get(key);
    if (!c || now - c.from >= 60000) { if (counts.size > 20000) counts.clear(); c = { from: now, n: 0 }; counts.set(key, c); }
    c.n += 1;
    return c.n <= limit;
  }
  function mayMake(ip, now) {
    if (now - day.from >= 24 * 60 * 60 * 1000) day = { from: now, n: 0 };
    const mine = (made.get(ip) || []).filter((t) => now - t < 60 * 60 * 1000);
    if (mine.length >= G.ROOMS_PER_ADDRESS_HOUR || day.n >= G.ROOMS_PER_DAY) return false;
    if (made.size > 5000) made.clear();
    mine.push(now); made.set(ip, mine); day.n += 1;
    return true;
  }

  function weigh(r, by) { r.bytes += by; total += by; }
  function empty(r, box) { for (const s of box) weigh(r, -s.size); box.length = 0; }
  function forget(r, ticket) { const g = r.tickets.get(ticket); if (g) { empty(r, g.box); r.tickets.delete(ticket); } }
  // False when there is no room for it: the sender is told to try again. `always`: the desk's own few words.
  function push(r, box, from, type, data, always) {
    const json = data ? JSON.stringify(data) : '';
    const size = G.heapSize(json);
    const most = box === r.hostBox ? G.HOST_BOX_BYTES : G.BOX_BYTES;
    const cap = box === r.hostBox ? G.HOST_MAIL_CAP : G.MAIL_CAP;
    if (!always) {
      const held = box.reduce((n, s) => n + s.size, 0);
      if (box.length >= cap || held + size > most || r.bytes + size > G.ROOM_BYTES || total + size > G.TOTAL_BYTES) return false;
    } else if (box.length >= cap) { weigh(r, -box.shift().size); }
    r.seq += 1;
    box.push({ seq: r.seq, from, type, json, size });
    weigh(r, size);
    return true;
  }
  function read(r, box, n) {
    while (box.length && box[0].seq <= n) weigh(r, -box.shift().size);
    return box.map(({ seq, from, type, json }) => ({ seq, from, type, data: json ? JSON.parse(json) : null }));
  }
  function expire(r, now) {
    for (const [t, g] of r.tickets) if (now - g.seen > G.TICKET_IDLE_MS) { comeBack(r, g); forget(r, t); if (!g.out) push(r, r.hostBox, t, 'bye', null, true); }
  }
  // Someone let in whose connection dropped is let straight in again, while the room stays open.
  function comeBack(r, g) { if (!g.out && g.knock === 'allowed' && g.device && r.back.size < G.TURNED_AWAY_MAX) r.back.add(g.device); }
  // The ticket is good for reading one word, once, and nothing else: no address, no knock.
  function finish(r, g, word) {
    g.out = true; g.knock = 'declined'; g.moved = false;
    empty(r, g.box);
    push(r, g.box, 'host', word, null, true);
  }
  // The room closed: every ticket of that opening ends with it.
  function endAll(r) {
    for (const g of r.tickets.values()) if (!g.out) finish(r, g, 'bye');
    r.back.clear(); r.meetingURL = ''; r.here = null;
  }
  // A browser by its own id, and a name from an address: either alone is easy to change, and an address may be a class.
  const whoIs = (g) => [g.device ? 'd ' + g.device : '', g.name ? 'n ' + g.ip + ' ' + g.name.toLowerCase() : ''].filter(Boolean);
  const unwanted = (r, g) => whoIs(g).some((who) => (r.turnedAway.get(who) || 0) >= G.TURNED_AWAY_TIMES);
  const here = (r, ip) => [...r.tickets.values()].filter((g) => !g.out && (ip === undefined || g.ip === ip));
  // Refused or removed: the ticket is good for reading that word, once, and nothing else.
  function turnOut(r, g, word) {
    finish(r, g, word);
    r.back.delete(g.device);
    for (const who of whoIs(g)) {
      if (r.turnedAway.size >= G.TURNED_AWAY_MAX) r.turnedAway.clear();
      r.turnedAway.set(who, (r.turnedAway.get(who) || 0) + 1);
    }
  }
  const isOpen = (r, now) => r.openUntil > now;
  function sweep(now) {
    swept = now;
    for (const [id, r] of live) {
      expire(r, now);
      if (now - r.openUntil > G.TICKET_IDLE_MS && r.tickets.size === 0) { empty(r, r.hostBox); live.delete(id); }
    }
  }
  function room(id, now) {
    let r = live.get(id);
    if (!r) {
      if (live.size >= G.MAX_ROOMS_LIVE) sweep(now);
      if (live.size >= G.MAX_ROOMS_LIVE) return null;
      r = { openUntil: 0, title: '', meetingURL: '', seq: now, hostBox: [], tickets: new Map(), bytes: 0, turnedAway: new Map(), back: new Set() };
      live.set(id, r);
    }
    expire(r, now);
    return r;
  }

  async function handle({ method, path, headers = {}, query = {}, body, store, now = clock(), ip = 'unknown', user = async () => null }) {
    const parts = path.replace(/^\/api\/guests\/?/, '').split('/').filter(Boolean);
    const [head, leaf] = parts;
    const id = head === 'desk' ? headers['x-room'] : '';
    const tooMany = () => err(429, 'Slow down a little, then try again.');
    if (now - swept > 60000) sweep(now);

    if (head === 'room' && parts.length === 1 && method === 'POST') {
      // Only a signed-in Mac makes a room.
      let me = null;
      try { me = await user(); } catch (_) { return err(503, 'try again'); }
      if (!me || !me.deviceId) return err(401, 'Sign in first.');
      if (!mayMake(ip, now)) return tooMany();
      const fresh = { id: id32(), hostKey: randomBytes(32).toString('hex') };
      try { await store.createGuestRoom({ room_id: fresh.id, host_key_hash: hashKey(fresh.hostKey), created_ms: now, used_ms: now }); } catch (_) { return err(503, 'not available yet'); }
      return out(201, fresh);
    }
    if (!G.ROOM_ID.test(id || '') || parts.length > 2) return err(404, 'not found');
    let stored = rows.get(id);
    if (!stored) {
      // Only a look at the table costs anything, so it is counted before it is made.
      if (!within('a ' + ip, G.PER_ADDRESS, now)) return tooMany();
      try { stored = await store.getGuestRoom(id); } catch (_) { return err(503, 'try again'); }
      if (!stored || stored.retired) return err(404, 'not found');
      if (rows.size >= 2 * G.MAX_ROOMS_LIVE) rows.clear();
      rows.set(id, stored);
    }
    if (stored.used_ms && now - stored.used_ms > G.UNUSED_MS) return err(404, 'not found');
    const r = room(id, now);
    if (!r) return err(503, 'try again');

    const key = headers['x-host-key'];
    if (key !== undefined) {
      if (!same(hashKey(key), stored.host_key_hash)) return within('a ' + ip, G.PER_ADDRESS, now) ? err(403, 'forbidden') : tooMany();
      if (!within('h ' + id, G.PER_HOST, now)) return tooMany();
      if (leaf === 'open' && method === 'POST') {
        // The first word of a new opening: nothing of an earlier one (a Mac that quit without saying so) carries over.
        if (body && body.fresh === true) endAll(r);
        r.openUntil = now + G.OPEN_MS;
        r.title = G.cleanName(body && body.title);
        r.meetingURL = G.cleanMeetingURL(body && body.meetingURL);
        r.keeps = !!(body && body.keeps === true);
        if (now - (stored.used_ms || 0) > 24 * 60 * 60 * 1000) {
          stored.used_ms = now;
          try { await store.touchGuestRoom(id, now); } catch (_) { /* next time */ }
        }
        return out(200, { ok: true });
      }
      if ((leaf === 'close' || leaf === 'retire') && method === 'POST') {
        endAll(r);
        r.openUntil = 0; empty(r, r.hostBox);
        if (leaf === 'retire') {
          try { await store.retireGuestRoom(id); } catch (_) { return err(503, 'try again'); }
          rows.delete(id);
        }
        return out(200, { ok: true });
      }
      if (leaf === 'admit' && method === 'POST') {
        const g = r.tickets.get(body && body.ticket);
        if (!g || g.out) return err(404, 'not found');
        // "Full" is a yes by another road: they may have the call's address.
        if (body.allow === true || body.reason === 'full') {
          g.knock = 'allowed';
          push(r, g.box, 'host', body.allow === true ? 'allowed' : 'full', null, true);
        } else turnOut(r, g, body.reason === 'removed' ? 'removed' : 'declined');
        return out(200, { ok: true });
      }
      if (leaf === 'signal' && method === 'POST') {
        const g = r.tickets.get(body && body.to);
        const data = G.signalData(body && body.data, body && body.type);
        if (!g || g.out) return err(404, 'not found');
        if (!G.HOST_TYPES.includes(body.type) || data === undefined) return err(400, 'bad signal');
        if (body.type === 'move') g.moved = true;
        // The Mac has no place for them just now, or lost them: the ticket ends, with nothing held against them.
        if (body.type === 'busy' || body.type === 'lost' || body.type === 'rescan') {
          if (body.type === 'lost') comeBack(r, g);
          finish(r, g, body.type);
          return out(200, { ok: true });
        }
        return push(r, g.box, 'host', body.type, data) ? out(200, { ok: true }) : tooMany();
      }
      if (leaf === 'here' && method === 'POST') {
        const code = body && body.code;
        if (!G.TICKET.test(code || '')) return err(400, 'bad code');
        r.here = { hash: hashKey(code), until: now + HERE_MS };
        return out(200, { ok: true });
      }
      if (leaf === 'signals' && method === 'GET') return out(200, { signals: read(r, r.hostBox, Number(query.after) || 0) });
      return err(404, 'not found');
    }

    const ticket = headers['x-guest-ticket'];
    const g = G.TICKET.test(ticket || '') ? r.tickets.get(ticket) : null;
    if (!(g ? within('t ' + ticket, G.PER_TICKET, now) : within('a ' + ip, G.PER_ADDRESS, now))) return tooMany();
    if (!leaf && method === 'GET') return out(200, isOpen(r, now) ? { open: true, title: r.title, call: !!r.meetingURL, ...(r.keeps ? { keeps: true } : {}) } : { open: false });
    if (leaf === 'probe' && method === 'POST') {
      if (!isOpen(r, now)) return err(404, 'not open');
      if (!within('p ' + ip, G.PROBES_PER_ADDRESS, now)) return tooMany();
      const device = G.DEVICE.test((body && body.device) || '') ? body.device : '';
      if (unwanted(r, { device, name: '', ip })) return err(403, 'turned away');
      if (here(r).length >= G.MAX_TICKETS || here(r, ip).length >= G.TICKETS_PER_ADDRESS) return err(429, 'This room is full right now.');
      // Those turned away stay only until they have read it, and never more of them than places.
      if (r.tickets.size >= 2 * G.MAX_TICKETS) for (const [t, x] of r.tickets) if (x.out) forget(r, t);
      const fresh = id32();
      r.tickets.set(fresh, { seen: now, box: [], name: '', knock: '', ip, device });
      return out(201, { ticket: fresh });
    }
    if (!g) return err(403, 'forbidden');
    g.seen = now;
    if (leaf === 'signals' && method === 'GET') {
      const answer = out(200, { open: isOpen(r, now), signals: read(r, g.box, Number(query.after) || 0) });
      if (g.out) forget(r, ticket);
      return answer;
    }
    if (g.out) return err(403, 'forbidden');
    if (!isOpen(r, now)) return err(404, 'not open');
    if (leaf === 'knock' && method === 'POST') {
      const name = G.cleanName(body && body.name);
      if (!name) return err(400, 'name needed');
      if (g.knock) return out(200, { ok: true });
      if (unwanted(r, { device: g.device, name, ip: g.ip })) return err(403, 'turned away');
      const waiting = here(r).filter((x) => x.knock === 'pending');
      if (waiting.length >= G.MAX_PENDING_KNOCKS || waiting.filter((x) => x.ip === ip).length >= G.PENDING_PER_ADDRESS) return err(429, 'People are already waiting. Try again in a minute.');
      // `back` is the desk's word, never the page's: let in before in this opening, and dropped. `was` is the ticket
      // of this browser's own cut-off visit, for when neither side got to say it was lost: still let in, not left.
      const old = body.was && G.TICKET.test(body.was) ? r.tickets.get(body.was) : null;
      const mine = !!old && old !== g && !old.out && old.knock === 'allowed' && !!g.device && old.device === g.device;
      const back = mine || (!!g.device && r.back.has(g.device));
      // The Mac takes the dead one off before the new one is let in.
      if (mine) push(r, r.hostBox, body.was, 'bye', null, true);
      // Scanned on the Mac's screen. The code goes on to the Mac only while it is right, and only once.
      const scanned = typeof body.here === 'string' && G.TICKET.test(body.here);
      const once = scanned && !!r.here && r.here.until > now && same(hashKey(body.here), r.here.hash);
      const word = { name, ...(body.away === true && !scanned ? { away: true } : {}), ...(back ? { back: true } : {}),
        ...(scanned ? { here: true } : {}), ...(once ? { once: body.here } : {}),
        ...(scanned && typeof body.again === 'string' && G.TICKET.test(body.again) ? { again: body.again } : {}) };
      if (!push(r, r.hostBox, ticket, 'knock', word)) return tooMany();
      if (once) r.here = null;
      g.here = scanned;
      r.back.delete(g.device);
      if (mine) forget(r, body.was);
      g.name = name; g.knock = 'pending';
      return out(200, { ok: true });
    }
    if (leaf === 'signal' && method === 'POST') {
      const data = G.signalData(body && body.data, body && body.type);
      if (!G.GUEST_TYPES.includes(body && body.type) || data === undefined) return err(400, 'bad signal');
      if (!push(r, r.hostBox, ticket, body.type, data)) return tooMany();
      if (body.type === 'bye') forget(r, ticket);
      return out(200, { ok: true });
    }
    if (leaf === 'meeting' && method === 'GET') return r.meetingURL && !g.here && (g.knock === 'allowed' || g.moved) ? out(200, { url: r.meetingURL }) : err(404, 'none');
    return err(404, 'not found');
  }

  // For the scheduled cleanup: rooms given a new link, and rooms not opened for a year. Only the GuestRoom table.
  async function purge(store, now = clock(), max = 200) {
    let gone = 0;
    for (const row of await store.staleGuestRooms(now - G.UNUSED_MS, max)) {
      await store.deleteGuestRoom(row.id);
      rows.delete(row.room_id);
      gone += 1;
    }
    return gone;
  }

  return { handle, sweep, purge, bytes: () => total };
}

module.exports = { makeGuests };
