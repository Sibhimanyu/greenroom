'use strict';
// A moderator or operator of a Greenroom Rooms room comes with the room's HELPER CODE (or its QR) and asks to join (plans/rooms/briefs/
// day-26-helper-code.md). The code opens nothing: it shows the room's name and lets a signed-in person ask. The host answers and gives
// the role; only then is there a seat (cohost.joinInvited, marked `door`). Such a seat is LIVE control only: it never gives the saved session or
// its recordings, and it dies with the room. Lasting access stays the owner's email invite. The Mac's contract: reports/d26-helper-code.md.
//   GET  /api/rooms/helper/<code>    -> {name}
//   POST /api/rooms/helper/<code>    (signed in, our page) {ask?: true, again?, as?, sit?: true} -> {state, name, retryInMs?, ready?, seat?}
//        again: with a yes that has no seat yet, ask afresh (the host's Mac never let them in)
//        state: none | waiting | expired | declined | barred | removed | busy | own | allowed | connecting | full | in
//   POST /api/rooms/helpers          (the owner: their Mac, or their own page) {room, peek?, seen?, newCode?, answer?: {person, ask, role}, letBack?, cancel?}
//                                    -> {ok, code, link, asks, joining, away, removed, operatorFree, seen}   held while `seen` is still right
// joining: told yes, no seat yet. The host can answer them again or `cancel` them, and a new code cancels every one of them.
// A wrong, replaced or closed room's code all get the same 404. An "opening" is rooms-here.js's room id: a closed one is never open again,
// so everything here dies with it. In the shared live cache, one writer per key:
//   hc:<code> {u, room}         hr:<u>:<room> {code, gen}     the owner's calls. A new code is a new gen; an old code's hc stays, for who is in.
//   ha:<u>:<room>:<person>      their ask                     hi:<u>:<room> who has a key here
//   hd:<u>:<room>:<person>      the host's answer             hs:<u>:<room>:<person> {crewId} the seat made from it
//   hk:<session key> {u, room}  so that a removal from the room (cohost.js beforeRemove) is remembered
const crypto = require('node:crypto');
const { makeLimits } = require('./limits');
const { originOf } = require('./sessions');
const { findTeamSession } = require('./team');
const { MAX_OPERATORS } = require('./cohost-rules');
const { makeRoomsPicks } = require('./rooms-picks');   // the host picks somebody in the call: a link of their own

const HOLD_MS = 25000;          // the longest a host call is held
const WAIT_MS = 10 * 60000;     // an ask nobody answers
const AGAIN_MS = 60000;         // after "Not now"
const MAX_DECLINES = 2;         // then not until the room is opened again
const MAX_WAITING = 10;         // people at the door at once
// A Mac that vanished without closing: its door seats stop after this. A healthy Mac is silent for 70 s at most (a 40 s
// call that fails, then the longest 30 s wait).
const QUIET_MS = 2 * 60000;
const TTL = { ttlHours: 12 };
const REFRESH_MS = 3600000;     // what a long-open room still needs is written again this often
const CODE_RE = /^[0-9]{6}$/;
const PERSON_RE = /^[A-Za-z0-9_.@-]{1,64}$/;
const ANSWERS = ['moderator', 'operator', 'no'];
// Somebody with no account (day-27-helpers-again): a Moderator or an Operator, as the host answers, known by a secret their browser keeps.
const GUEST_RE = /^[0-9a-f]{64}$/;
const MAX_GUEST_WAITING = 3;    // from one address: a new secret is no way to fill the door
const isGuest = (p) => String(p).startsWith('g_');
const sha = (s) => crypto.createHash('sha256').update(s).digest('hex').slice(0, 32);
const guestName = (v) => (typeof v === 'string' ? v.replace(/[\u0000-\u001f\u007f]/g, ' ').replace(/\s+/g, ' ').trim() : '');

const out = (status, body) => ({ status, body });
const nope = () => out(404, { error: 'That code is not valid.' });
const slow = () => out(429, { error: 'Slow down a little, then try again.', retryMs: 10000 });

// Where one person stands. reg: the code's record; ask and dec: theirs; seated: a seat was made from the yes. A yes with no seat
// holds only for the code it was given under, and until they ask afresh. `sat`: they had a seat and were only away too long, so
// the yes holds (until a new code, which forgets whoever is away).
function standing(reg, ask, dec, now, seated, sat) {
  if (dec) {
    if (dec.state === 'allowed' && (seated || sat || (dec.gen === reg.gen && !(ask && ask.id !== dec.askId)))) return { state: 'allowed' };
    if (dec.state === 'removed' && dec.gen === reg.gen) return { state: 'removed' };
    if (dec.state === 'declined' && dec.declines >= MAX_DECLINES) return { state: 'barred' };
    if (dec.state === 'declined' && ask && ask.id === dec.askId) return { state: 'declined', retryInMs: Math.max(0, dec.at + AGAIN_MS - now) };
  }
  if (!ask || ask.gen !== reg.gen || (dec && dec.askId === ask.id)) return { state: 'none' };
  return { state: now - ask.at < WAIT_MS ? 'waiting' : 'expired' };
}
const mayAsk = (s) => s.state === 'none' || s.state === 'expired' || (s.state === 'declined' && !s.retryInMs);

function makeRoomsHelpers({ auth, libFor, storeFor, liveCache, roomsHere, cohost, env = process.env, clock = Date.now, holdMs = HOLD_MS, stepMs = 2000, randomInt = crypto.randomInt }) {
  const limits = makeLimits();   // its own: guessing here and on the everyday code box are counted apart
  const waiters = new Map();     // 'u:room' -> Set(wake)
  let draining = false;
  const get = (k) => liveCache.get(k);
  const put = (k, v) => liveCache.put(k, v, TTL);
  const k = (kind, u, room, p) => kind + ':' + u + ':' + room + (p ? ':' + p : '');
  const wake = (u, room) => { for (const w of [...(waiters.get(u + ':' + room) || [])]) w(); };
  const openRoom = async (u, room) => (await roomsHere.list(u)).find((r) => r.here === room) || null;
  const index = async (u, room) => Object.keys((await get(k('hi', u, room))) || {});
  const enter = (u, room, p) => liveCache.mergeMap(k('hi', u, room), p, { at: clock() }, TTL);

  // The session the Mac connected for this room: {key, store} or null.
  async function sessionOf(req, open) {
    if (!open.session) return null;
    const [row] = await libFor(req).select('LibSession', { id: String(open.session) });
    return row && row.session_key ? { key: row.session_key } : null;
  }
  async function person(u, room, reg, p, now) {
    const [ask, saved, seat, away, given] = await Promise.all(['ha', 'hd', 'hs', 'hw', 'hq'].map((kind) => get(k(kind, u, room, p))));
    const sat = isFor(away, saved), dec = withRole(saved, given);
    return { p, ask, dec, seat, sat, away, given, ...standing(reg, ask, dec, now, !!seat, sat) };
  }
  // Two notes kept beside the yes, each naming the ask it belongs to and never writing over the host's answer (a Remove may
  // land at the same moment): hw, their seat was freed for being away; hq, the role the host gave since.
  const isFor = (note, dec) => !!(note && dec && dec.state === 'allowed' && note.askId === dec.askId);
  const withRole = (dec, given) => (isFor(given, dec) ? { ...dec, role: given.role } : dec);
  // The room took this person's seat away: they are not let back by anything they do.
  async function block(u, room, p, who, now) {
    const [reg, ask, dec] = await Promise.all([get(k('hr', u, room)), get(k('ha', u, room, p)), get(k('hd', u, room, p))]);
    if (!reg) return;
    await put(k('hd', u, room, p), { state: 'removed', askId: ask ? ask.id : '', gen: reg.gen, declines: (dec && dec.declines) || 0, name: who.name || '', email: who.email || '', at: now, ...(dec && dec.pick ? { pick: dec.pick } : {}) });
    await picks.struck(u, room, p);
    await liveCache.del(k('hs', u, room, p));
    await enter(u, room, p);
    wake(u, room);
  }
  // They left by themselves: the yes is spent, so they ask again as anybody would.
  async function left({ key, user }) {
    const at = key && user && user.id ? await get('hk:' + key) : null;
    if (!at) return;
    const { u, room } = at, p = String(user.id);
    const [reg, ask, dec] = await Promise.all([get(k('hr', u, room)), get(k('ha', u, room, p)), get(k('hd', u, room, p))]);
    if (reg && dec && dec.state === 'allowed') await put(k('hd', u, room, p), { ...dec, state: 'none', role: '', askId: ask ? ask.id : dec.askId, at: clock() });
    await liveCache.del(k('hs', u, room, p));
    wake(u, room);
  }
  async function yesOf(key, user) {
    const at = key && user && user.id ? await get('hk:' + key) : null;
    if (!at) return null;
    const p = String(user.id), dec = await get(k('hd', at.u, at.room, p));
    return dec && dec.state === 'allowed' ? { ...at, p, dec } : null;
  }
  // Away too long (a locked phone): the seat and its place go, the yes stays.
  async function seatAway({ key, user }) {
    const y = await yesOf(key, user);
    if (!y) return;
    await put(k('hw', y.u, y.room, y.p), { askId: y.dec.askId });
    await liveCache.del(k('hs', y.u, y.room, y.p));
    await enter(y.u, y.room, y.p);
    wake(y.u, y.room);
  }
  // The host changed the role of somebody who came in at the door: that is the yes now.
  async function seatRole({ key, user, role: given }) {
    const y = await yesOf(key, user);
    if (y) await put(k('hq', y.u, y.room, y.p), { askId: y.dec.askId, role: given });
  }
  // A seat made from a "yes" that the room has since taken away (the tombstone in the shared roster).
  async function seatTaken(u, room, p, key) {
    const seat = await get(k('hs', u, room, p));
    const rec = seat && key ? await cohost.crewStore.get(key, seat.crewId) : null;
    return !!(rec && rec.removed);
  }

  // ---------- the person asking

  // {u, room, open, reg, current} of a code whose room is open, or null. current: this is still the room's code.
  async function resolve(code) {
    if (!CODE_RE.test(code)) return null;
    const at = await get('hc:' + code);
    if (!at) return null;
    const [open, reg] = await Promise.all([openRoom(at.u, at.room), get(k('hr', at.u, at.room))]);
    if (!open && reg && await doorQuiet(at)) return { away: true };
    return open && reg ? { u: at.u, room: at.room, open, reg, current: reg.code === code } : null;
  }
  // A Mac out of reach is not a closed room, and its code is not a wrong one.
  const away = () => out(503, { error: 'Can\u2019t reach the host. Try again in a moment.', away: true });
  const blocked = (now, ...who) => who.some((w) => limits.blocked(w, now));
  const miss = (now, ...who) => { for (const w of who) limits.miss(w, now); return nope(); };

  async function look({ code, ip, now = clock() }) {
    if (!limits.allow('helperip', ip, now) || blocked(now, ip)) return slow();
    const r = await resolve(code);
    if (r && r.away) return away();
    return r && r.current ? out(200, { name: r.open.name }) : miss(now, ip);
  }

  async function sit(req, me, r, dec, sess, now) {
    const { u, room } = r, p = me.userId;
    if (me.guest) me = { ...me, name: dec.name };
    const store = storeFor(req);
    await cohost.ensureKey(sess.key, store);
    await put('hk:' + sess.key, { u, room });
    const got = await cohost.joinInvited({ key: sess.key, user: me, role: dec.role, door: { u: String(u), room, ask: dec.askId }, now });
    if (!got.ok) return got.status === 409 && /full/i.test(got.error || '') ? { state: 'full' } : { state: 'connecting' };
    await put(k('hs', u, room, p), { crewId: got.id, key: sess.key });
    await liveCache.del(k('hw', u, room, p));
    // Removed while the seat was being made: the token is not handed out, and the seat goes.
    const after = await get(k('hd', u, room, p));
    if (!after || after.state !== 'allowed') {
      await cohost.crewStore.remove(sess.key, got.id);
      await liveCache.del(k('hs', u, room, p));
      return { state: 'removed' };
    }
    const { code, id, cohostToken, role, signedIn, needsSignIn, notice } = got;
    return { state: 'in', seat: { code, id, cohostToken, role, signedIn, needsSignIn, ...(notice ? { notice } : {}) } };
  }

  // "Not now" to a guest is also remembered for their address, so that clearing the browser's secret changes nothing.
  const addressKey = (u, room, from) => k('hg', u, room, from);
  async function addressSays(u, room, from, now) {
    const d = await get(addressKey(u, room, from));
    if (!d) return null;
    if (d.declines >= MAX_DECLINES) return { state: 'barred' };
    return now - d.at < AGAIN_MS ? { state: 'declined', retryInMs: d.at + AGAIN_MS - now } : null;
  }

  async function ask({ req, code, body = {}, ip, now = clock() }) {
    const account = await auth.userFor(req);   // an account wins: a signed-in person is simply themselves
    const guest = !account && typeof body.guest === 'string' && GUEST_RE.test(body.guest) ? body.guest : '';
    if (!account && !guest) return out(401, { error: 'Sign in first.' });
    if (!(account && account.deviceId) && req.headers['x-greenroom'] !== '1') return out(403, { error: 'forbidden' });
    const name = guest ? guestName(body.name) : '';
    if (guest && body.ask === true && (!name || name.length > 40)) return out(400, { error: 'Type your name, up to 40 letters.' });
    // A guest's own id depends on the room, so it is made once the code has found one; until then the address is all there is.
    let me = account, p = account ? String(account.userId) : '';
    const who = account ? 'u:' + p : 'a:' + ip;
    if (!limits.allow('helperip', ip, now) || !limits.allow('helperpoll', p || 'g:' + guest, now) || blocked(now, ip, who)) return slow();
    const r = await resolve(code);
    if (!r) return miss(now, ip, who);
    if (r.away) return away();
    const { u, room, open, reg, current } = r;
    const say = (state, more) => out(200, { state, name: open.name, ...more });
    if (guest) { p = 'g_' + sha(guest + ':' + u + ':' + room); me = { userId: p, name, email: '', guest: true }; }
    if (p === String(u)) return current ? say('own') : miss(now, ip, who);
    let s = await person(u, room, reg, p, now);
    // A replaced code still brings back whoever is in; for anybody else it is a wrong code.
    if (!current && s.state !== 'allowed') return miss(now, ip, who);
    const sess = s.state === 'allowed' ? await sessionOf(req, open) : null;
    if (sess && await seatTaken(u, room, p, sess.key)) {
      await block(u, room, p, me, now);
      return say('removed');
    }
    const afresh = body.again === true && current && s.state === 'allowed' && !s.seat;
    if (body.ask === true && (mayAsk(s) || afresh)) {
      let waiting = 0;
      for (const id of await index(u, room)) if (id !== p && (await person(u, room, reg, id, now)).state === 'waiting') waiting++;
      if (waiting >= MAX_WAITING) return say('busy');
      const from = guest ? sha(String(ip)) : '';
      if (guest) {
        const told = await addressSays(u, room, from, now);
        if (told) return say(told.state, told.retryInMs ? { retryInMs: told.retryInMs } : undefined);
        let here = 0;
        for (const id of await index(u, room)) {
          if (id === p || !isGuest(id)) continue;
          const other = await person(u, room, reg, id, now);
          if (other.state === 'waiting' && other.ask.from === from) here++;
        }
        if (here >= MAX_GUEST_WAITING) return say('busy');
      }
      const want = body.as === 'operator' || body.as === 'moderator' ? body.as : '';
      await put(k('ha', u, room, p), { id: crypto.randomBytes(8).toString('hex'), gen: reg.gen, at: now, want, name: String(me.name || me.email || '').slice(0, 80), email: String(me.email || '').slice(0, 120), ...(from ? { from } : {}) });
      await enter(u, room, p);
      wake(u, room);
      s = { state: 'waiting' };
    }
    // Two people writing the list at once can lose one of them: each look puts its own entry back.
    if (s.state === 'waiting' && !(await index(u, room)).includes(p)) { await enter(u, room, p); wake(u, room); }
    if (s.state === 'declined') return say(s.state, { retryInMs: s.retryInMs });
    if (s.state !== 'allowed') return say(s.state);
    if (body.sit !== true) return say('allowed', { ready: !!sess });
    if (!sess) return say('connecting');
    const done = await sit(req, me, r, s.dec, sess, now);
    if (done.state === 'in') wake(u, room);
    return say(done.state, done.seat ? { seat: done.seat } : {});
  }

  // ---------- the host

  async function mint(u, room, gen, req) {
    const store = storeFor(req);
    for (let i = 0; i < 20; i++) {
      const code = String(randomInt(0, 1000000)).padStart(6, '0');
      const taken = await get('hc:' + code);
      if (taken && await openRoom(taken.u, taken.room)) continue;
      if (await store.getSession(code) || await findTeamSession(store, code)) continue;   // never an audience's or a presenter's code
      const reg = { code, gen, at: clock() };
      await put('hc:' + code, { u, room });
      await put(k('hr', u, room), reg);
      return reg;
    }
    return null;
  }

  // Operator places taken: who sits in the room as one, and who was told yes and has no seat yet.
  async function operators(u, room, sess, people) {
    const crew = sess ? await cohost.crewStore.list(sess.key) : [];
    const sitting = crew.filter((m) => m.state === 'allowed' && !m.removed && !m.owner);
    // A guest's seat has no userId: it is known by `guest` (also after they signed in), so it is not counted a second time.
    const seated = new Set(sitting.flatMap((m) => [m.userId, m.guest]).filter(Boolean).map(String));
    return sitting.filter((m) => m.role === 'operator').length
      + people.filter((s) => s.state === 'allowed' && !s.sat && s.dec.role === 'operator' && !seated.has(String(s.p))).length;
  }

  async function everyone(u, room, reg, now) {
    return Promise.all((await index(u, room)).map((p) => person(u, room, reg, p, now)));
  }

  async function snapshot(req, u, room, open) {
    const now = clock(), reg = await get(k('hr', u, room));
    const sess = await sessionOf(req, open);
    if (sess) await put('hk:' + sess.key, { u, room });
    const people = await everyone(u, room, reg, now);
    for (const s of people) {
      if (!s.dec || now - s.dec.at <= REFRESH_MS || now - (s.dec.kept || 0) <= REFRESH_MS) continue;
      await put(k('hd', u, room, s.p), { ...s.dec, kept: now });
      if (s.away) await put(k('hw', u, room, s.p), s.away);
      if (s.given) await put(k('hq', u, room, s.p), s.given);
    }
    const who = (s) => ({ person: s.p, name: (s.ask || s.dec).name, email: (s.ask || s.dec).email, ...(isGuest(s.p) ? { guest: true } : {}) });
    const body = {
      code: reg.code,
      link: (env.PUBLIC_ORIGIN || originOf(req)) + '/rooms/control/#helper=' + reg.code,
      asks: people.filter((s) => s.state === 'waiting').sort((a, b) => a.ask.at - b.ask.at).map((s) => ({ ...who(s), ask: s.ask.id, want: s.ask.want, at: s.ask.at })),
      joining: people.filter((s) => s.state === 'allowed' && !s.seat && !s.dec.pick && !s.sat).sort((a, b) => a.dec.at - b.dec.at).map((s) => ({ ...who(s), ask: s.dec.askId, role: s.dec.role, at: s.dec.at })),
      // Let in and away too long: no seat, the yes kept. Listed so that the host can take it back (`cancel`). `ref`: by a one-person link.
      away: people.filter((s) => s.state === 'allowed' && s.sat && !s.seat).sort((a, b) => a.dec.at - b.dec.at).map((s) => ({ ...who(s), ask: s.dec.askId, role: s.dec.role, ...(s.dec.pick ? { ref: s.dec.pick } : {}) })),
      removed: people.filter((s) => (s.state === 'removed' || s.state === 'barred') && !s.dec.pick).map(who),
      operatorFree: (await operators(u, room, sess, people)) < MAX_OPERATORS,
      picks: await picks.list(u, room, reg, now),
    };
    return { ok: true, ...body, seen: crypto.createHash('sha1').update(JSON.stringify(body)).digest('hex') };
  }

  // A new code means nobody else: whoever came by code and is away now, freed already or only just gone, asks again. Who is
  // in the room stays; a one-person link (and an emailed invite, which has no yes here) is not the code's.
  async function forgetAway(u, room, reg, now) {
    for (const p of await index(u, room)) {
      const s = await person(u, room, reg, p, now);
      if (!s.dec || s.dec.state !== 'allowed' || s.dec.pick) continue;
      const gone = s.sat || !!(s.seat && s.seat.key && await cohost.seatGone(s.seat.key, s.seat.crewId));
      if (!gone) continue;
      await put(k('hd', u, room, p), { ...s.dec, state: 'none', role: '', askId: s.ask ? s.ask.id : s.dec.askId });
      for (const kind of ['hw', 'hq', 'hs']) await liveCache.del(k(kind, u, room, p));
      if (s.seat && s.seat.key) await cohost.dropDoorSeat(s.seat.key, s.seat.crewId);
    }
  }

  // The answer to one ask. null, or the refusal.
  async function answer(req, u, room, open, reg, a, now) {
    if (!a || typeof a !== 'object' || typeof a.person !== 'string' || !PERSON_RE.test(a.person) || typeof a.ask !== 'string' || ANSWERS.indexOf(a.role) < 0) return out(400, { error: 'bad request' });
    const s = await person(u, room, reg, a.person, now);
    const yes = a.role !== 'no';
    if (s.dec && s.dec.askId === a.ask && s.dec.state === (yes ? 'allowed' : 'declined') && (!yes || s.dec.role === a.role)) return null;   // said twice
    // A yes that has no seat yet can still be changed: the Mac could not let them in, and the card came back.
    const unseated = s.state === 'allowed' && !s.seat && s.dec.askId === a.ask;
    if (!unseated && (s.state !== 'waiting' || s.ask.id !== a.ask)) return out(409, { error: 'That request is gone.' });
    const from = s.ask || s.dec;
    if (!yes && from.from) {
      const d = await get(addressKey(u, room, from.from));
      await put(addressKey(u, room, from.from), { declines: ((d && d.declines) || 0) + 1, at: now });
    }
    if (a.role === 'operator' && (await operators(u, room, await sessionOf(req, open), await everyone(u, room, reg, now))) >= MAX_OPERATORS) return out(409, { error: 'Both places are taken.' });
    await liveCache.del(k('hs', u, room, a.person));
    const sess = yes ? await sessionOf(req, open) : null;
    if (sess) await cohost.unbar(sess.key, { id: a.person, email: from.email });   // the host lets them in again
    await put(k('hd', u, room, a.person), {
      state: yes ? 'allowed' : 'declined', askId: a.ask, role: yes ? a.role : '', gen: reg.gen,
      declines: ((s.dec && s.dec.declines) || 0) + (yes ? 0 : 1), name: from.name, email: from.email, at: now, ...(from.from ? { from: from.from } : {}),
    });
    return null;
  }

  function pause(key, ms, gone) {
    return new Promise((resolve) => {
      const set = waiters.get(key) || new Set();
      const done = () => { clearTimeout(t); set.delete(done); if (!set.size) waiters.delete(key); resolve(); };
      const t = setTimeout(done, ms);
      set.add(done); waiters.set(key, set);
      if (gone) gone.then(done);
    });
  }

  async function host({ req, body = {}, gone = null }) {
    const me = await auth.userFor(req);
    if (!me) return out(401, { error: 'Sign in first.' });
    if (!me.deviceId && req.headers['x-greenroom'] !== '1') return out(403, { error: 'forbidden' });
    const u = String(me.userId), now = clock();
    if (!limits.allow('helperhost', u, now)) return slow();
    // Somebody else's room is looked up under this person's id, so it is simply not there.
    const room = typeof body.room === 'string' ? body.room : '';
    let open = room ? await openRoom(u, room) : null;
    if (!open) return out(404, { error: 'That room is not open.' });
    let reg = await get(k('hr', u, room));
    // `peek` is the owner's control page looking for asks: it never makes a code, and with no code nobody has asked.
    if (!reg && body.peek === true && !body.pick) return out(200, { ok: true, asks: [], removed: [], picks: [], operatorFree: true, seen: '' });
    if (!reg || body.newCode === true) {
      if (reg) await forgetAway(u, room, reg, now);
      reg = await mint(u, room, reg ? reg.gen + 1 : 1, req);
      if (!reg) return out(503, { error: 'try again', retryMs: 2000 });
      wake(u, room);
    } else if (now - reg.at > REFRESH_MS) {
      reg = { ...reg, at: now };
      await put('hc:' + reg.code, { u, room }); await put(k('hr', u, room), reg);
    }
    if (body.answer !== undefined) {
      const refused = await answer(req, u, room, open, reg, body.answer, now);
      if (refused) return refused;
      wake(u, room);
    }
    // Remove on someone still joining. A seat made just before the press goes too.
    if (typeof body.cancel === 'string' && PERSON_RE.test(body.cancel)) {
      const s = await person(u, room, reg, body.cancel, now);
      if (s.dec && s.dec.state === 'allowed') {
        if (s.seat && s.seat.key) await cohost.dropDoorSeat(s.seat.key, s.seat.crewId);
        await block(u, room, s.p, s.dec, now);
      }
    }
    if (typeof body.letBack === 'string' && PERSON_RE.test(body.letBack)) {
      const s = await person(u, room, reg, body.letBack, now);
      const sess = s.state === 'removed' ? await sessionOf(req, open) : null;
      if (sess) await cohost.unbar(sess.key, { id: s.p, email: s.dec.email });
      const at = (s.ask && s.ask.from) || (s.dec && s.dec.from);
      if (at) await liveCache.del(addressKey(u, room, at));
      if (s.state === 'removed' || s.state === 'barred') await put(k('hd', u, room, s.p), { state: 'none', askId: s.ask ? s.ask.id : '', gen: reg.gen, declines: 0, name: s.dec.name, email: s.dec.email, at: now });
      wake(u, room);
    }
    const picked = await picks.command(req, me, u, room, reg, body, now);
    if (picked.refused) return picked.refused;
    if (body.pick !== undefined || body.unpick !== undefined) wake(u, room);
    const command = body.answer !== undefined || body.letBack !== undefined || body.cancel !== undefined || body.newCode === true || body.pick !== undefined || body.unpick !== undefined;
    let hungUp = false;
    if (gone) gone.then(() => { hungUp = true; });
    const until = Date.now() + holdMs;
    for (;;) {
      const snap = await snapshot(req, u, room, open);
      const left = until - Date.now();
      if (command || snap.seen !== body.seen || left <= 0 || draining || hungUp) return out(200, picked.picked ? { ...snap, picked: picked.picked } : snap);
      await pause(u + ':' + room, Math.min(stepMs, left), gone);
      open = await openRoom(u, room);
      if (!open) return out(404, { error: 'That room is not open.' });
    }
  }

  // The room is taking a signed-in person's seat away (cohost.js, before the seat goes).
  async function removing({ key, user }) {
    const at = key && user && user.id ? await get('hk:' + key) : null;
    if (at) await block(at.u, at.room, String(user.id), user, clock());
  }

  // Is the room a door seat was given in still open? (cohost.js asks on every call of such a seat.)
  async function doorOpen({ u, room } = {}) {
    const e = await roomsHere.last(u, room);
    return !!e && !e.closed && clock() - e.at < QUIET_MS;
  }
  // Not closed, only not heard from for a while: asleep, offline or gone without a word.
  // Why a door shut: the Mac turned Control from the web off, so the helper is not told the meeting ended.
  const doorOff = async ({ u, room } = {}) => roomsHere.roomOff(u, room);
  async function doorQuiet({ u, room } = {}) {
    const e = await roomsHere.last(u, room);
    return !!e && !e.closed && clock() - e.at >= QUIET_MS;
  }
  // The Mac closed the room: every seat given at its door goes now. `off`: it only turned Control from the web off.
  async function closed({ req, room, off = false }) {
    const me = await auth.userFor(req);
    if (!me || typeof room !== 'string') return;
    const u = String(me.userId);
    for (const p of await index(u, room)) {
      const seat = await get(k('hs', u, room, p));
      if (seat && seat.key) await cohost.dropDoorSeat(seat.key, seat.crewId, undefined, off ? 'web_off' : 'closed');
    }
    wake(u, room);
  }

  function release() { draining = true; for (const set of [...waiters.values()]) for (const w of [...set]) w(); }

  const picks = makeRoomsPicks({ liveCache, cohost, auth, limits, env, clock, k, openRoom, doorQuiet, sessionOf, sit, enter, wake });

  return { look, ask, host, pick: picks.open, removing, left, seatAway, seatRole, doorOpen, doorQuiet, doorOff, closed, release };
}

module.exports = { makeRoomsHelpers, standing, HOLD_MS, QUIET_MS, WAIT_MS, AGAIN_MS, MAX_WAITING, MAX_DECLINES };
