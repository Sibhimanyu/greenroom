'use strict';
// The people who helped run a room (day-27-team-suggestions): who the owner is offered a quick send to, and the housekeeping behind it.
//   GET /api/library/sessions/<id>/team  (library.js; the owner only) -> {team: [{email, name, role: operator|moderator|presenter, has}]}
// A recording is saved in a row of its own, and the room's people joined the row Control this room made, so the owner's room rows that ran at the
// same time are read together. No table or column of its own: CrewInvite, LibAccess and the crew column already say who came.
//   `came` / `cameId` in the crew column: a door person's email and account. Nothing that gives access reads them; only this file does.
//   mail_state 'removed' on a JOINED presenter invite: the host took them off the stage (their invite still lets them back).
const { isPassing, normEmail, parseCrew, roleOf } = require('./session-access');

const MAX_TEAM = 20;
const RANK = { operator: 0, moderator: 1, presenter: 2 };
const OPEN_BEFORE_MS = 24 * 3600000;   // a room row never ended counts only when it started within a day of the recording
const num = (v) => Number(v) || 0;

// saysRoom(sessionKey) -> does the live room call itself a room; crewNow(row) -> the live crew of an open row (cohost.crewOfShared).
function makeSessionTeam({ lib, saysRoom = null, crewNow = null, onChange = null, clock = Date.now }) {
  const accessOf = (row) => lib.select('LibAccess', { session: String(row.id) });
  const invitesOf = (row) => lib.select('CrewInvite', { session: String(row.id) });
  const liveCrew = async (row) => (crewNow && row.code && !(num(row.ended) > 0) ? (await crewNow(row)) || [] : []);

  async function isRoom(row, rows) {
    if (num(row.room_rec) === 1 || rows.some(isPassing) || parseCrew(row.crew).some((c) => c && c.came)) return true;
    if (saysRoom && row.session_key && await saysRoom(row.session_key)) return true;
    return (await liveCrew(row)).some((c) => c.door);   // only a room has a door
  }

  // The row itself and the owner's room rows that ran while it did. [] when the row is not a room's.
  async function roomsRows(row) {
    const rows = await accessOf(row);
    if (!(await isRoom(row, rows))) return [];
    const out = [{ row, access: rows }];
    const recorded = num(row.room_rec) === 1;   // a Rooms recording: what ran beside it was its room, marked or not (presenters leave no mark)
    const from = num(row.started) || clock(), to = num(row.ended) || clock();
    for (const r of await lib.select('LibSession', { owner_id: String(row.owner_id) })) {
      const started = num(r.started), ended = num(r.ended);
      if (String(r.id) === String(row.id) || !r.code || num(r.trashed) > 0 || !(started > 0) || started > to) continue;
      if (ended > 0 ? ended < from : started < from - OPEN_BEFORE_MS) continue;
      const access = await accessOf(r);
      if (recorded || await isRoom(r, access)) out.push({ row: r, access });
    }
    return out;
  }

  async function team(row) {
    const owner = normEmail(row.owner_email);
    const found = new Map(), names = new Map(), gone = new Set(), stayed = new Set();
    const add = (email, role) => {
      if (!email || email === owner || RANK[role] === undefined) return;
      if (!found.has(email) || RANK[role] < RANK[found.get(email)]) found.set(email, role);
    };
    const related = await roomsRows(row);
    for (const { row: r, access } of related) {
      for (const i of await invitesOf(r)) {
        const email = normEmail(i.email);
        if (i.mail_state === 'removed') gone.add(email);
        else if (i.state === 'joined') { stayed.add(email); add(email, i.role); }
      }
      for (const a of access) if (isPassing(a)) add(normEmail(a.email), a.role === 'helper-edit' ? 'operator' : 'moderator');
      for (const c of [...parseCrew(r.crew), ...(await liveCrew(r))]) {
        const email = normEmail(c && (c.email || c.came));
        if (!email) continue;
        if (c.name && !names.has(email)) names.set(email, String(c.name).slice(0, 40));
        add(email, roleOf(c.keeps || c.role));
      }
    }
    const has = new Set((await accessOf(row)).filter((a) => !isPassing(a)).map((a) => normEmail(a.email)));
    return [...found].filter(([email]) => !gone.has(email) || stayed.has(email))
      .map(([email, role]) => ({ email, name: names.get(email) || email.split('@')[0], role, has: has.has(email) }))
      .sort((a, b) => RANK[a.role] - RANK[b.role] || a.name.localeCompare(b.name)).slice(0, MAX_TEAM);
  }

  // The room is over. A row somebody made by joining (before the Mac had said it was a room) stops giving anything: it becomes a passing row,
  // which is inert once the session ends and still says they helped. A row the owner or an editor gave names the giver, so it is never touched.
  // The door people's emails are kept on the row too, while the live room can still say who they were.
  async function endRoom(row, also = []) {
    const column = parseCrew(row.crew), live = await liveCrew(row);
    const ids = new Map();
    for (const c of [...also, ...column, ...live]) {
      const email = normEmail(c && (c.email || c.came)), id = String((c && (c.userId || c.cameId)) || '');
      if (email && id) ids.set(email, id);
    }
    let took = 0;
    for (const a of await accessOf(row)) {
      const email = normEmail(a.email), id = ids.get(email);
      if (!id || (a.role !== 'editor' && a.role !== 'crew') || String(a.invited_by) !== id || id === String(row.owner_id) || email === normEmail(row.planner_email)) continue;
      await lib.update('LibAccess', a.id, { role: a.role === 'editor' ? 'helper-edit' : 'helper' });
      took++;
      if (onChange) { try { await onChange(String(row.id), email); } catch (_) { /* a WorkDrive hiccup */ } }
    }
    const missing = live.filter((c) => c.door && normEmail(c.email) && !column.some((x) => x.came === normEmail(c.email)));
    if (missing.length) {
      const names = new Set(missing.map((c) => String(c.name || '').slice(0, 40)));
      const kept = column.filter((x) => x.email || x.came || !names.has(x.name));
      const crew = JSON.stringify([...kept, ...missing.map((c) => ({ id: String(c.id || ''), name: String(c.name || '').slice(0, 40), role: roleOf(c.keeps || c.role), came: normEmail(c.email), cameId: String(c.userId || '') }))]);
      if (crew.length <= 10000) await lib.update('LibSession', row.id, { crew });
    }
    return took;
  }

  const openRows = async (key) => (key ? (await lib.select('LibSession', { session_key: String(key) })).filter((r) => !(num(r.ended) > 0)) : []);
  // The host removed a door person: the crew column forgets who they were.
  async function struck(key, rawEmail) {
    const email = normEmail(rawEmail);
    if (!email) return;
    for (const row of await openRows(key)) {
      const column = parseCrew(row.crew);
      if (!column.some((c) => c && c.came === email)) continue;
      await lib.update('LibSession', row.id, { crew: JSON.stringify(column.map((c) => { if (!c || c.came !== email) return c; const { came, cameId, ...rest } = c; return rest; })) });
    }
  }
  // A presenter taken off the stage (away) or back on it. Rooms only: an everyday session's invites are left as they are.
  async function presenter(key, rawEmail, away) {
    const email = normEmail(rawEmail);
    if (!email) return;
    for (const row of await openRows(key)) {
      if (away && !(await isRoom(row, await accessOf(row)))) continue;
      for (const i of await invitesOf(row)) {
        if (normEmail(i.email) !== email || i.role !== 'presenter' || i.state !== 'joined' || (i.mail_state === 'removed') === away) continue;
        await lib.update('CrewInvite', i.id, { mail_state: away ? 'removed' : '' });
      }
    }
  }

  return { team, endRoom, struck, presenter, isRoomRow: async (row) => isRoom(row, await accessOf(row)) };
}

module.exports = { makeSessionTeam, MAX_TEAM };
