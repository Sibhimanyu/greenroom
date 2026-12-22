'use strict';
// One Upcoming (docs/specs/upcoming.md): the pure parts. Zoom's meeting list to rows, the merge with Greenroom plans, the sort, and the status words.
//   zoomRows(meetings, now)            [{kind:'zoom', id, title, start, end?, zoomMeetingId, recurring?, joinUrl?}]   next occurrence only; never the start_url
//   sessionRows({sessions, hosting, invitedTo}) -> [{kind:'session', relation, ...}]   (one-session S28: scheduled rows, and scheduled ones that started: Live now)
//   merge(sessionRows, zoomRows)       sorted by start; a session with the same zoomMeetingId as a Zoom row is the one row (S29); an unlinked Zoom row carries canSetUp (S30)
//   zoomProblem(kind)                  {status:'broken', message}
const HOUR = 3600 * 1000;
const MAX_ROWS = 100;
const NOT_SET_UP = { status: 'not_set_up' };
const MESSAGES = {
  keys: 'Zoom did not accept your Zoom app. Check it in Settings on your Mac.',
  scope: 'Your Zoom app cannot read meetings yet. Add the meeting read scope to it, then try again.',
  unreadable: 'Your saved Zoom app could not be read. Add it again on your Mac.',
  server: 'Saving your own app is not set up on the server yet.',
  down: 'Zoom is not answering right now. Try again in a few minutes.',
};
const zoomProblem = (kind) => ({ status: 'broken', message: MESSAGES[kind] || MESSAGES.down });
const idOf = (v) => (v === undefined || v === null ? '' : String(v).replace(/[^0-9]/g, '').slice(0, 14));
const text = (v, n) => String(v === undefined || v === null ? '' : v).replace(/[\u0000-\u001f\u007f]/g, ' ').trim().slice(0, n);
const when = (iso) => { const t = Date.parse(iso); return Number.isFinite(t) ? t : 0; };
const safeJoin = (u) => { try { const x = new URL(String(u)); return x.protocol === 'https:' && /(^|\.)zoom\.(us|com)$|(^|\.)zoomgov\.com$/.test(x.hostname) ? x.href : ''; } catch (_) { return ''; } };

// Zoom meeting types: 2 scheduled, 8 recurring with a fixed time (next occurrence), 3 recurring with no fixed time and 4 the personal room (no start time: left out).
function nextStart(m, now) {
  const dur = (Number(m.duration) || 60) * 60000;
  if (Number(m.type) === 8) {
    const occ = (Array.isArray(m.occurrences) ? m.occurrences : [])
      .filter((o) => !o.status || o.status === 'available')
      .map((o) => ({ start: when(o.start_time), dur: (Number(o.duration) || Number(m.duration) || 60) * 60000 }))
      .filter((o) => o.start && o.start + o.dur > now).sort((a, b) => a.start - b.start)[0];
    if (occ) return { start: occ.start, dur: occ.dur, recurring: true };
    const s = when(m.start_time);   // the list itself may already carry the coming one
    return s && s + dur > now ? { start: s, dur, recurring: true } : null;
  }
  if (Number(m.type) === 2) { const s = when(m.start_time); return s && s + dur > now ? { start: s, dur, recurring: false } : null; }
  return null;
}
function zoomRows(meetings, now) {
  const rows = [];
  for (const m of Array.isArray(meetings) ? meetings : []) {
    const id = idOf(m && m.id);
    const n = id ? nextStart(m, now) : null;
    if (!n) continue;
    const join = safeJoin(m.join_url);
    rows.push({ kind: 'zoom', id: 'zoom-' + id + (n.recurring ? '-' + n.start : ''), title: text(m.topic, 120) || 'Zoom meeting', start: n.start, end: n.start + n.dur, zoomMeetingId: id, ...(n.recurring ? { recurring: true } : {}), ...(join ? { joinUrl: join } : {}) });
  }
  return rows;
}

// A session row keeps what the web cards and the Mac need. `relation`: owner (mine, as owner or planner), hosting (somebody else's that names me Host), invited (I am crew).
function sessionRows({ sessions = [], hosting = [], invitedTo = [] }) {
  const rows = [];
  for (const p of sessions) rows.push({ ...p, kind: 'session', relation: 'owner', start: Number(p.plannedAt) || 0 });
  for (const h of hosting) rows.push({ ...h, kind: 'session', relation: 'hosting', start: Number(h.plannedAt) || 0 });
  for (const x of invitedTo) rows.push({ ...x, kind: 'session', relation: 'invited', start: Number(x.plannedAt) || 0 });
  return rows;
}
function merge(sessions, zooms) {
  const linked = new Set(sessions.map((p) => idOf(p.zoomMeetingId)).filter(Boolean));
  const rows = sessions.concat(zooms.filter((z) => !linked.has(z.zoomMeetingId)).map((z) => ({ ...z, canSetUp: true })));
  return rows.sort((a, b) => a.start - b.start || String(a.id).localeCompare(String(b.id))).slice(0, MAX_ROWS);
}
module.exports = { NOT_SET_UP, MESSAGES, zoomProblem, zoomRows, sessionRows, merge, nextStart, idOf, safeJoin, MAX_ROWS, HOUR };
