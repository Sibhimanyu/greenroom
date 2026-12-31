'use strict';
// The host makes somebody in the call a Moderator or an Operator (plans/rooms/briefs/day-27-make-a-helper.md): a link for one person,
// sent to them in the call's private chat. The first browser that presses Join owns it. No code, no name to type, no asking: the host
// chose them. The link is `/rooms/helper/#in=<32 hex>` (after the #, so in no log); only its hash is stored. The seat is a door seat,
// made by rooms-helpers.js `sit`: live control only, never the recordings.
//   POST /api/rooms/helpers  (the owner) {..., pick?: {ref, name, role}, unpick?: ref} -> {..., picked?: {ref, link}, picks: [{ref, name, role, state, crewId?}]}
//   POST /api/rooms/pick     {link, guest?} -> {state: ready|used|gone|own, room, host, name, role}
//                            {link, guest?, join: true} -> {state: in|connecting|full|removed|used|gone, name, seat?}
// In the shared live cache (all under one opening of one room, so everything dies with it):
//   pr:<u>:<room>        the refs, newest write wins           pk:<u>:<room>:<ref>  {hash, name, role, host, gen, at, off}   the host's
//   pl:<hash>            {u, room, ref}                        pj:<hash>            {owner}  who pressed first (liveCache.claim)
//   pc:<hash>            {crewId}  the seat last made from it, so a rejoin keeps the role the host gave since
const crypto = require('node:crypto');
const { originOf } = require('./sessions');

const MAX_UNUSED = 30;
const REF_RE = /^[A-Za-z0-9:._-]{1,64}$/;
const LINK_RE = /^[0-9a-f]{32}$/;
const GUEST_RE = /^[0-9a-f]{64}$/;
const ROLES = ['moderator', 'operator'];
const TTL = { ttlHours: 12 };
const REFRESH_MS = 3600000;
const hashOf = (s) => crypto.createHash('sha256').update(s).digest('hex').slice(0, 32);
const clean = (v) => (typeof v === 'string' ? v.replace(/[\u0000-\u001f\u007f]/g, ' ').replace(/\s+/g, ' ').trim().slice(0, 80) : '');
const out = (status, body) => ({ status, body });

// deps: from rooms-helpers.js. `sit` makes the door seat; the rest are its keys and checks.
function makeRoomsPicks({ liveCache, cohost, auth, limits, env, clock, k, openRoom, doorQuiet, sessionOf, sit, enter, wake }) {
  const get = (key) => liveCache.get(key);
  const put = (key, v) => liveCache.put(key, v, TTL);
  const refsOf = async (u, room) => Object.keys((await get(k('pr', u, room))) || {});
  const pickOf = (u, room, ref) => get(k('pk', u, room, ref));

  // Who pressed first, their seat (if they have one now) and its crew record.
  async function claimed(u, room, pick) {
    const claim = await get('pj:' + pick.hash);
    const seat = claim ? await get(k('hs', u, room, claim.owner)) : null;
    const rec = seat && seat.key ? await cohost.crewStore.get(seat.key, seat.crewId) : null;
    const [dec, note, given] = claim ? await Promise.all(['hd', 'hw', 'hq'].map((kind) => get(k(kind, u, room, claim.owner)))) : [];
    // Away too long: no seat now, and still theirs (rooms-helpers `seatAway`), in the role the host last gave.
    const of = (n) => !!(n && dec && dec.state === 'allowed' && n.askId === dec.askId);
    const away = of(note);
    return { owner: claim ? claim.owner : '', seat: rec && !rec.removed ? seat : null, rec, away: away ? { role: of(given) ? given.role : dec.role } : null };
  }
  // A link is dead once unpicked or removed, and after a new helper code, except for whoever it already brought in.
  const live = (pick, reg, seat) => !!pick && !pick.off && !!reg && (pick.gen === reg.gen || !!seat);

  async function refresh(u, room, ref, pick, owner, now) {
    if (now - (pick.kept || pick.at) < REFRESH_MS) return;
    await put(k('pk', u, room, ref), { ...pick, kept: now });
    await put('pl:' + pick.hash, { u, room, ref });
    if (owner) await put('pj:' + pick.hash, { owner, at: now });
  }

  // ---------- the host

  async function list(u, room, reg, now) {
    const rows = [];
    for (const ref of await refsOf(u, room)) {
      const pick = await pickOf(u, room, ref);
      if (!pick || pick.off) continue;
      const c = await claimed(u, room, pick);
      if (!live(pick, reg, c.seat || c.away)) continue;
      await refresh(u, room, ref, pick, c.owner, now);
      rows.push({ ref, name: pick.name, role: (c.seat && c.rec.role) || (c.away && c.away.role) || pick.role, state: c.seat ? 'in' : 'sent', ...(c.seat ? { crewId: c.seat.crewId } : {}) });
    }
    return rows.sort((a, b) => (a.ref < b.ref ? -1 : 1));
  }

  // The link stops at once, and so does a seat already made from it.
  async function stop(u, room, ref, now) {
    const pick = await pickOf(u, room, ref);
    if (!pick || pick.off) return;
    await put(k('pk', u, room, ref), { ...pick, off: true });
    const claim = await get('pj:' + pick.hash);
    if (!claim) return;
    const seat = await get(k('hs', u, room, claim.owner));
    await liveCache.del(k('hd', u, room, claim.owner));   // an unseated yes would hold an Operator's place
    await liveCache.del(k('hs', u, room, claim.owner));
    if (seat && seat.key) await cohost.dropDoorSeat(seat.key, seat.crewId, now, 'removed');
  }

  // {refused} | {picked?}
  async function command(req, me, u, room, reg, body, now) {
    if (typeof body.unpick === 'string' && REF_RE.test(body.unpick)) await stop(u, room, body.unpick, now);
    if (body.pick === undefined) return {};
    const p = body.pick || {}, name = clean(p.name);
    if (typeof p.ref !== 'string' || !REF_RE.test(p.ref) || !name || !ROLES.includes(p.role)) return { refused: out(400, { error: 'bad request' }) };
    const unused = (await list(u, room, reg, now)).filter((r) => r.state === 'sent' && r.ref !== p.ref);
    if (unused.length >= MAX_UNUSED) return { refused: out(409, { error: 'Too many links are waiting. Take one back first.' }) };
    await stop(u, room, p.ref, now);
    const link = crypto.randomBytes(16).toString('hex'), hash = hashOf(link);
    await put('pl:' + hash, { u, room, ref: p.ref });
    await put(k('pk', u, room, p.ref), { hash, name, role: p.role, host: clean(me.name) || 'The host', gen: reg.gen, at: now });
    await liveCache.mergeMap(k('pr', u, room), p.ref, { at: now }, TTL);
    return { picked: { ref: p.ref, link: (env.PUBLIC_ORIGIN || originOf(req)) + '/rooms/helper/#in=' + link } };
  }

  // The room took this person's seat away: the link that brought them stops.
  async function struck(u, room, owner) {
    for (const ref of await refsOf(u, room)) {
      const pick = await pickOf(u, room, ref);
      if (!pick || pick.off) continue;
      const claim = await get('pj:' + pick.hash);
      if (claim && claim.owner === owner) await put(k('pk', u, room, ref), { ...pick, off: true });
    }
  }

  // ---------- the person with the link

  async function open({ req, body = {}, ip, now = clock() }) {
    const account = await auth.userFor(req);
    const secret = typeof body.guest === 'string' && GUEST_RE.test(body.guest) ? body.guest : '';
    if (!(account && account.deviceId) && req.headers['x-greenroom'] !== '1') return out(403, { error: 'forbidden' });
    const who = account ? 'u:' + account.userId : 'a:' + ip;
    const slow = out(429, { error: 'Slow down a little, then try again.', retryMs: 10000 });
    if (!limits.allow('helperip', ip, now) || !limits.allow('helperpoll', account ? String(account.userId) : 'g:' + (secret || ip), now) || limits.blocked(ip, now) || limits.blocked(who, now)) return slow;
    const link = typeof body.link === 'string' && LINK_RE.test(body.link) ? body.link : '';
    const hash = link ? hashOf(link) : '';
    const at = hash ? await get('pl:' + hash) : null;
    if (!at) { limits.miss(ip, now); if (who !== ip) limits.miss(who, now); return out(404, { error: 'That link is not valid.' }); }
    const { u, room, ref } = at;
    const [here, pick, reg] = await Promise.all([openRoom(u, room), pickOf(u, room, ref), get(k('hr', u, room))]);
    if (!here && reg && await doorQuiet(at)) return out(503, { error: 'Can\u2019t reach the host. Try again in a moment.', away: true });
    if (!here || !pick || pick.hash !== hash) return out(200, { state: 'gone' });
    const claim = await claimed(u, room, pick);
    if (!live(pick, reg, claim.seat || claim.away)) return out(200, { state: 'gone' });
    // A browser is its account when signed in, or its own secret; signing in later does not lose a link already taken.
    const guestId = secret ? 'g_' + hashOf(secret + ':' + u + ':' + room + ':' + ref) : '';
    const mine = [account ? String(account.userId) : '', guestId].filter(Boolean);
    if (account && String(account.userId) === String(u)) return out(200, { state: 'own' });
    if (claim.owner && !mine.includes(claim.owner)) return out(200, { state: 'used' });
    const words = { room: here.name, host: pick.host, name: pick.name, role: (claim.seat && claim.rec.role) || (claim.away && claim.away.role) || pick.role };
    if (body.join !== true) return out(200, { state: claim.owner ? 'in' : 'ready', ...words });

    const p = claim.owner || (account ? String(account.userId) : guestId);
    if (!p) return out(400, { error: 'bad request' });
    if (!claim.owner && !await liveCache.claim('pj:' + hash, p, TTL)) return out(200, { state: 'used' });
    const sess = await sessionOf(req, here);
    if (!sess) return out(200, { state: 'connecting', ...words });
    const before = await get('pc:' + hash);
    const last = before ? await cohost.crewStore.get(sess.key, before.crewId) : null;
    const role = (claim.away && claim.away.role) || (last && last.role) || pick.role;
    const ask = 'pick:' + hash.slice(0, 12);
    const dec = { state: 'allowed', askId: ask, role, gen: reg.gen, declines: 0, name: pick.name, email: (account && !p.startsWith('g_') && account.email) || '', at: now, pick: ref };
    // The host chose them again: an earlier removal does not stand.
    await cohost.unbar(sess.key, { id: p, email: dec.email });
    await put(k('hd', u, room, p), dec);
    await enter(u, room, p);
    const me = p.startsWith('g_') ? { userId: p, name: pick.name, email: '', guest: true } : { ...account, name: pick.name };
    const done = await sit(req, me, { u, room }, dec, sess, now);
    if (done.state === 'in') {
      const seat = await get(k('hs', u, room, p));
      if (seat) await put('pc:' + hash, { crewId: seat.crewId });
      // Taken back while the seat was being made.
      const still = await pickOf(u, room, ref);
      if (!still || still.off || still.hash !== hash) {
        await liveCache.del(k('hs', u, room, p));
        if (seat) await cohost.dropDoorSeat(sess.key, seat.crewId, now, 'removed');
        return out(200, { state: 'gone' });
      }
    }
    wake(u, room);
    return out(200, { state: done.state, ...words, ...(done.seat ? { seat: done.seat, role: done.seat.role } : {}) });
  }

  return { command, list, struck, open };
}

module.exports = { makeRoomsPicks, MAX_UNUSED };
