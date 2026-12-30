'use strict';
// A room that is open on a Mac, told to the rooms web app (day-26 brief, part B). The full contract for the Mac is in
// plans/rooms/reports/d26-webapp.md.
//   POST /api/rooms/here           (a linked Mac) {room, seq, name, since, recording, recordingMs, people, session?, connecting?, failed?} | {room, closed: true}
//                                  `off: true` beside `closed`: Control from the web was switched off with the room still open (n2-V13)
//                                  held up to HOLD_MS; answered {ok: true} or {control: true} (somebody pressed Control this room)
//   POST /api/rooms/<id>/control   (the signed-in owner) {again?: true} -> {state: 'connecting'} | {state: 'ready', session} | {state: 'failed', error}
// Everything lives in the shared live cache, so any instance answers. One writer per key: the Mac's calls write rh: (the room as
// last told) and rt: (when control was last handed to it); the web writes rc: (the request, and a session it found no longer
// running); ru: lists a person's room ids. rx: says a room is closed: its own key, which nothing else writes, so a call that was
// still being answered when the room closed (on any instance) cannot bring it back.
// Nothing is stored in the Data Store, and a room never opened this way costs nothing.
// `join` (the call's address, while people can join) is for the room's own link (rooms-names.js): only in rh:, never listed, gone on close.
// `linkOnly: true`: the room is told for its link alone, so it is not in Open now and cannot be controlled.
const { cleanMeetingURL } = require('./guest-rules');
const HOLD_MS = 25000;        // the longest a call is held
const GONE_MS = 40000;        // no word for this long: not open any more
const ASK_MS = 60000;         // how long a press stands
const ASK_AGAIN_MS = 30000;   // a newer press replaces one this old
const TELL_EVERY_MS = 5000;   // control is handed to the Mac at most this often
const MAX_ROOMS = 5;          // open rooms per person
const TTL = { ttlHours: 1 };
const ROOM_RE = /^[A-Za-z0-9-]{16,48}$/;
const SAVED_RE = /^[0-9A-F]{8}(-[0-9A-F]{4}){3}-[0-9A-F]{12}$/;   // the saved room it is (rooms-cards.js), when its card is on the web
const SESSION_RE = /^m?[0-9]{1,24}$/;
const RECORDING = ['off', 'on', 'paused'];
const OFF = 'The Mac turned off control from the web for this session.';   // the words ownerJoin (cohost.js) says too

const out = (status, body) => ({ status, body });
const text = (v, max) => (typeof v === 'string' ? v.replace(/[\u0000-\u001f\u007f]/g, ' ').replace(/\s+/g, ' ').trim().slice(0, max) : '');
const whole = (v, min, max) => Number.isInteger(v) && v >= min && v <= max;

// The Mac's message, checked: {closed, room} | {room, seq, state} | null.
function read(body) {
  if (!body || typeof body !== 'object' || Array.isArray(body) || typeof body.room !== 'string' || !ROOM_RE.test(body.room)) return null;
  if (body.closed === true) return { room: body.room, closed: true, off: body.off === true };
  if (!whole(body.seq, 0, Number.MAX_SAFE_INTEGER) || !whole(body.since, 1, Number.MAX_SAFE_INTEGER) || RECORDING.indexOf(body.recording) < 0) return null;
  if (!whole(body.recordingMs, 0, 48 * 3600000) || !whole(body.people, 0, 1000) || typeof body.name !== 'string') return null;
  const session = body.session === undefined || body.session === null || body.session === '' ? '' : String(body.session);
  if (session && !SESSION_RE.test(session)) return null;
  return {
    room: body.room, seq: body.seq,
    state: {
      name: text(body.name, 80) || 'Room', since: body.since, recording: body.recording, recordingMs: body.recording === 'off' ? 0 : body.recordingMs,
      people: body.people, ...(cleanMeetingURL(body.join) ? { join: cleanMeetingURL(body.join) } : {}), ...(body.linkOnly === true ? { linkOnly: true } : {}), ...(typeof body.saved === 'string' && SAVED_RE.test(body.saved) ? { saved: body.saved } : {}), session, connecting: body.connecting === true, failed: text(body.failed, 160),
    },
  };
}

function makeRoomsHere({ auth, libFor, liveCache, limits, onSwitchedOff = null, onClosed = null, clock = Date.now, holdMs = HOLD_MS, stepMs = 2000 }) {
  const waiters = new Map();   // 'userId:room' -> Set(wake)
  let draining = false;
  const key = (kind, userId, room) => kind + ':' + userId + (room ? ':' + room : '');
  const get = (kind, u, r) => liveCache.get(key(kind, u, r));
  const put = (kind, u, r, v) => liveCache.put(key(kind, u, r), v, TTL);
  const live = (e, now) => !!e && !e.closed && now - e.at < GONE_MS;
  const wake = (u, r) => { for (const w of [...(waiters.get(u + ':' + r) || [])]) w(); };
  // The room as last told, unless it has been closed. Read again after every wait that comes before a write or an answer.
  const roomOf = async (u, r) => ((await get('rx', u, r)) ? { closed: true } : get('rh', u, r));
  const wanted = (ask, e, now) => !!ask && now - ask.at < ASK_MS && !(e.failedAt >= ask.at);

  // The session the Mac names is used only when it is this person's own and still running.
  async function openSession(req, userId, id) {
    if (!id) return false;
    const [row] = await libFor(req).select('LibSession', { id: String(id) });
    return !!row && String(row.owner_id) === String(userId) && !(Number(row.ended) > 0) && !(Number(row.trashed) > 0);
  }

  function pause(u, r, ms, gone) {
    return new Promise((resolve) => {
      const k = u + ':' + r, set = waiters.get(k) || new Set();
      const done = () => { clearTimeout(t); set.delete(done); if (!set.size) waiters.delete(k); resolve(); };
      const t = setTimeout(done, ms);
      set.add(done); waiters.set(k, set);
      if (gone) gone.then(done);
    });
  }

  // gone: a promise that resolves when the caller hangs up.
  async function here({ req, body, gone = null }) {
    const me = await auth.userFor(req);
    if (!me) return out(401, { error: 'Sign in first.' });
    if (!me.deviceId) return out(403, { error: 'Only a linked Mac can do this.' });
    const u = me.userId, now = clock();
    if (limits && !limits.allow('roomshere', u, now)) return out(429, { error: 'Slow down a little, then try again.', retryMs: 10000 });
    const m = read(body);
    if (!m) return out(400, { error: 'bad request' });
    if (m.closed) {
      const off = m.off || !!((await get('rx', u, m.room)) || {}).off;
      await put('rx', u, m.room, off ? { at: now, off } : { at: now });
      const told = await get('rh', u, m.room);
      if (told && told.join) { const { join, ...rest } = told; await put('rh', u, m.room, rest); }
      if (!m.off && onClosed && told && told.session) await onClosed({ req, session: told.session }).catch((e) => console.error('room end not tidied', e && e.message ? e.message : String(e)));
      // The session made for this room is remembered as switched off, and the owner's web pages of it are ended.
      const session = m.off ? ((await get('rh', u, m.room)) || {}).session : '';
      if (session) {
        await liveCache.put(key('ro', u, session), { at: now }, { ttlHours: 12 });
        if (onSwitchedOff) await onSwitchedOff({ req, session }).catch((e) => console.error('web control not switched off', e && e.message ? e.message : String(e)));
      }
      wake(u, m.room);
      return out(200, { ok: true, closed: true });
    }
    // The answer when this call is too old to be written: the room closed, or a newer call of it arrived.
    const overtaken = (e) => (e && e.closed ? out(200, { ok: true, closed: true }) : e && e.seq > m.seq ? out(200, { ok: true, superseded: true }) : null);
    let had = await roomOf(u, m.room);
    if (overtaken(had)) return overtaken(had);
    if (!had) {
      let others = 0;
      for (const id of Object.keys((await get('ru', u)) || {})) if (id !== m.room && live(await roomOf(u, id), now)) others++;
      if (others >= MAX_ROOMS) return out(429, { error: 'Too many rooms are open.', retryMs: 60000 });
    }
    const s = m.state;
    let badSession = false;
    // A session is looked up when it is new, and again when the web has found it no longer running.
    const doubted = !!s.session && ((await get('rc', u, m.room)) || {}).stale === s.session;
    if (s.session && (doubted || !(had && had.session === s.session)) && !(await openSession(req, u, s.session))) { s.session = ''; badSession = true; }
    had = await roomOf(u, m.room);
    if (overtaken(had)) return overtaken(had);
    if (s.session && !(had && had.session === s.session)) await liveCache.del(key('ro', u, s.session));   // named again: switched on again
    const failedAt = s.failed ? now : (had && !s.session && had.failedAt) || 0;
    await put('rh', u, m.room, Object.assign({}, s, { seq: m.seq, at: now, failedAt, failed: s.failed || (failedAt ? had.failed : '') }));
    await liveCache.mergeMap(key('ru', u), m.room, { at: now }, { ttlHours: 1, maxAgeMs: 2 * GONE_MS });
    wake(u, m.room);   // an earlier call of the same room that is still held ends now
    const answer = (extra) => out(200, Object.assign({ ok: true }, badSession ? { badSession: true } : {}, extra));
    let hungUp = false;
    if (gone) gone.then(() => { hungUp = true; });
    const until = Date.now() + (had ? holdMs : 0);   // a room told for the first time is answered at once: the Mac then asks for its helper code
    for (;;) {
      const e = await roomOf(u, m.room);
      if (e && e.closed) return answer({ closed: true });
      if (e && e.seq > m.seq) return answer({ superseded: true });
      if (e && e.session && !hungUp && ((await get('rc', u, m.room)) || {}).stale === e.session) return answer({ badSession: true });
      if (e && !e.session && !e.connecting && !hungUp) {
        const t = clock();
        if (wanted(await get('rc', u, m.room), e, t)) {
          const told = await get('rt', u, m.room);
          if (!told || t - told.at >= TELL_EVERY_MS) { await put('rt', u, m.room, { at: t }); return answer({ control: true }); }
        }
      }
      const left = until - Date.now();
      if (left <= 0 || draining || hungUp) return answer({});
      await pause(u, m.room, Math.min(stepMs, left), gone);
    }
  }

  async function control({ req, room, body }) {
    const me = await auth.userFor(req);
    if (!me) return out(401, { error: 'Sign in first.' });
    if (!me.deviceId && req.headers['x-greenroom'] !== '1') return out(403, { error: 'forbidden' });
    const u = me.userId, now = clock();
    if (limits && !limits.allow('roomscontrol', u, now)) return out(429, { error: 'Slow down a little, then try again.', retryMs: 10000 });
    // Somebody else's room is looked up under this person's id, so it is simply not there.
    const e = ROOM_RE.test(room) ? await roomOf(u, room) : null;
    if (e && e.closed && ((await get('rx', u, room)) || {}).off) return out(403, { error: OFF });
    if (!live(e, now) || e.linkOnly) return out(404, { error: 'That room is not open.' });
    const running = !!e.session && await openSession(req, u, e.session);
    if (e.session && !live(await roomOf(u, room), now)) return out(404, { error: 'That room is not open.' });
    if (running) return out(200, { state: 'ready', session: e.session });
    // The session it named has ended or was deleted while the room stayed open: the Mac is told (here), and makes another.
    const stale = e.session;
    let ask = await get('rc', u, room);
    if (stale && !(ask && ask.stale === stale)) { ask = { at: 0, stale }; await put('rc', u, room, ask); wake(u, room); }
    const failed = !!ask && ask.at > 0 && e.failedAt >= ask.at;   // at 0: a look marked the session; nobody pressed
    if (body && body.again === true) {
      if (!ask || failed || now - ask.at >= ASK_AGAIN_MS) await put('rc', u, room, Object.assign({ at: Math.max(now, (e.failedAt || 0) + 1) }, ask && ask.stale ? { stale: ask.stale } : {}));
      wake(u, room);
    } else if (failed) return out(200, { state: 'failed', error: e.failed || 'Your Mac could not connect.' });
    return out(200, { state: 'connecting' });
  }

  // This person's rooms that are open now.
  async function list(userId) {
    return (await everyOpen(userId)).filter((e) => !e.linkOnly).map(({ join, linkOnly, ...e }) => e);
  }
  // With the link-only ones and the call's address (rooms-names.js alone).
  async function everyOpen(userId) {
    const now = clock(), found = [];
    for (const id of Object.keys((await get('ru', userId)) || {})) {
      const e = await roomOf(userId, id);
      if (live(e, now)) found.push({ here: id, ...(e.join ? { join: e.join } : {}), ...(e.linkOnly ? { linkOnly: true } : {}), ...(e.saved ? { saved: e.saved } : {}), session: e.session, name: e.name, since: e.since, recording: e.recording, recordingMs: e.recordingMs, people: e.people, at: e.at });
    }
    return found.sort((a, b) => b.since - a.since);
  }

  // The service is stopping: every held call is answered now; the Mac calls again and lands on another instance.
  function release() { draining = true; for (const set of [...waiters.values()]) for (const w of [...set]) w(); }

  // What was last said of one room (rooms-helpers.js: is a door seat's room still open?).
  const last = roomOf;
  // Was this session's web control switched off by the Mac (and not named by an open room since)?
  const switchedOff = async (userId, session) => !!(await get('ro', userId, String(session)));

  // Did this room's Mac leave the web because Control from the web was turned off? (The room itself is still open on it.)
  const roomOff = async (u, r) => !!((await get('rx', u, r)) || {}).off;

  return { here, control, list, everyOpen, last, switchedOff, roomOff, release };
}

module.exports = { makeRoomsHere, read, OFF, HOLD_MS, GONE_MS, ASK_MS, ASK_AGAIN_MS, TELL_EVERY_MS, MAX_ROOMS };
