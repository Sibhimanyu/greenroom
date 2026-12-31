'use strict';
// The rooms web app's list (site/rooms/, /rooms/): GET /api/rooms/open.
//   -> {open: [{id, here?, title, room, people?}], helping: [{invite, title, ownerName, role, room}], recordings: [library rows]}
// GET /api/rooms/open?light=1 -> {open} with only what Macs have said (cache reads), for a page that looks every few seconds.
// `open` is the signed-in person's own rooms: those their Mac says are open (rooms-here.js), and live sessions whose Mac snapshot says
// it is a Greenroom Rooms room. `id` is the library row when there is one ('' until Control this room makes it), `here` the opening's id.
// `helping` is the rooms they are invited to as operator or moderator. `room` is the room state everyone sees (recording, startedAt, …).
// `recordings` are their own rows the Mac marked as a room's recording (`room_rec`, library.js).
// It only reads. The everyday pages and their answers do not use it.
function makeRoomsWeb({ auth, libFor, library, sessions, cohost, roomsHere, clock = Date.now }) {
  const out = (status, body) => ({ status, body });
  const title = (t) => (t && t !== 'Untitled session' ? t : 'Room');
  const stateOfRoom = async (key) => {
    const code = key ? cohost.codeOfKey(key) || await cohost.codeOfKeyShared(key) : '';
    return code ? cohost.roomStateFor(code) : null;
  };
  // The same shape as the room state, from what the Mac last said.
  const stateOfTold = (h, now) => {
    const rolling = h.recording !== 'off';
    return { recording: h.recording, startedAt: rolling ? h.at - h.recordingMs : null, pausedAt: h.recording === 'paused' ? h.at : null, pausedTotalMs: 0, takeNo: null, now };
  };
  const told = (h, now) => ({ id: h.session || '', here: h.here, ...(h.saved ? { saved: h.saved } : {}), title: title(h.name), room: stateOfTold(h, now), people: h.people });

  async function handle({ method, req, query = {}, store, now = clock() }) {
    if (method !== 'GET') return out(405, { error: 'method not allowed' });
    const me = await auth.userFor(req);
    if (!me) return out(401, { error: 'Sign in first.' });
    const heres = await roomsHere.list(me.userId);
    if (query.light === '1') return out(200, { open: heres.map((h) => told(h, now)) });
    const list = await library.handle({ method: 'GET', path: '/api/library/sessions', req, query: {}, store, now });
    if (!list || list.status !== 200) return list || out(503, { error: 'That did not work. Try again.' });
    const open = heres.map((h) => told(h, now));
    for (const r of list.body.sessions) {
      if (!r.mine || !r.canConsole || !r.sessionKey || open.some((o) => o.id === String(r.id)) || !(await cohost.saysRoom(r.sessionKey))) continue;
      if (await roomsHere.switchedOff(me.userId, r.id) || !(await cohost.ownerMayControl(r.sessionKey))) continue;   // switched off: no dead card
      open.push({ id: String(r.id), title: title(r.title), room: await stateOfRoom(r.sessionKey) });
    }
    const lib = libFor(req);
    const marked = new Set((await lib.select('LibSession', { owner_id: me.userId })).filter((r) => Number(r.room_rec) === 1).map((r) => String(r.id)));
    const recordings = list.body.sessions.filter((r) => r.mine && marked.has(String(r.id)));
    const helping = [];
    for (const i of await sessions.invitedTo({ lib, me, now })) {
      if (i.state !== 'live' || i.room !== true || i.role === 'presenter') continue;
      const [row] = await lib.select('LibSession', { id: String(i.session) });
      helping.push({ invite: String(i.id), title: title(i.title), ownerName: i.ownerName, role: i.role, room: row ? await stateOfRoom(row.session_key) : null });
    }
    return out(200, { open, helping, recordings });
  }
  return { handle };
}

module.exports = { makeRoomsWeb };
