'use strict';
// The change feed's rules (one-truth plan B1): which table feeds which topic, and who is told. Pure: the only way to the data is the `io`
// the caller passes ({select(table, where) -> rows}), so tests feed it plain arrays. changes.js does the versions, the pushing and the streams.
//   akOf(email)                      the account key: sha256(normalized email).slice(0,16), short and never the address itself
//   TOPIC_OF / NO_TOPIC              every Data Store table written through libstore.js is in exactly one of these (test/change-coverage.test.js checks it)
//   resolve({table, id, kind, rowOrPatch}, io) -> [{emails, topic, ids?}]   what to tell whom after a write
const crypto = require('node:crypto');

// `plans` is kept as the id of the Upcoming topic so the feed code and the clients do not churn (one-session plan 2.3): it now means "Upcoming".
const TOPICS = ['sessions', 'trash', 'plans', 'connections', 'devices'];
const normEmail = (e) => String(e || '').trim().toLowerCase();
const akOf = (email) => crypto.createHash('sha256').update(normEmail(email)).digest('hex').slice(0, 16);

const TOPIC_OF = {
  LibSession: 'sessions', LibAccess: 'sessions', LibPackage: 'sessions', LibVersion: 'sessions', LibRender: 'sessions', LibSectionClip: 'sessions', YouTubeJob: 'sessions', LibGrant: 'sessions',
  CrewInvite: 'plans',
  ConnectionVault: 'connections', WorkDriveLink: 'connections', ConnectionToken: 'connections',
  DeviceLink: 'devices',
};
const NO_TOPIC = ['OwnerNudge', 'CrewPlan', 'LibAnyLink', 'RoomCard', 'RoomShare', 'RoomName', 'LabSession', 'LabPackage', 'LabAccess', 'LabGrant'];   // Lab*: lab.js's own tables; no Greenroom page shows them   // RoomCard, RoomShare: the rooms pages and the Mac ask (rooms-cards.js)   // LibAnyLink: an owner's "anyone" link (any-link.js), shown by no page that listens   // OwnerNudge: a bookkeeping row (the once-a-day email to an owner). CrewPlan: retired (one-session S1), read only by the migration; nobody draws it
const CHILD_OF_SESSION = ['LibAccess', 'LibPackage', 'LibVersion', 'LibRender', 'LibSectionClip', 'YouTubeJob', 'LibGrant'];   // rows with a `session` column (a LibSession id)
const OF_USER = ['ConnectionVault', 'WorkDriveLink', 'ConnectionToken'];   // rows with a `user_id` column

const parseCrew = (s) => { try { const v = typeof s === 'string' ? JSON.parse(s || '[]') : s; return Array.isArray(v) ? v : []; } catch (_) { return []; } };
const uniq = (list) => [...new Set(list.map(normEmail).filter(Boolean))];
const safe = async (fn, fallback) => { try { return await fn(); } catch (_) { return fallback; } };

// Everyone who sees a library row: the owner, the planner, the host, the people it is shared with, the crew that signed in, and everyone invited to it.
async function sessionEmails(row, io) {
  if (!row) return [];
  const has = row.id !== undefined;
  const access = has ? await safe(() => io.select('LibAccess', { session: String(row.id) }), []) : [];
  const invites = has ? await safe(() => io.select('CrewInvite', { session: String(row.id) }), []) : [];
  return uniq([row.owner_email, row.planner_email, row.host_email, ...access.map((a) => a.email), ...invites.map((i) => i.email), ...parseCrew(row.crew).map((c) => c && c.email)]);
}
// The audience of a session key that has no library row yet (a room just opened): the rows that carry it.
async function keyEmails(key, io) {
  const rows = await safe(() => io.select('LibSession', { session_key: String(key) }), []);
  const out = [];
  for (const r of rows) out.push(...await sessionEmails(r, io));
  return { emails: uniq(out), ids: rows.map((r) => String(r.id)) };
}
// A user id has no email in the connection tables: the device links, the library rows and the plans of that user say it.
async function emailOfUser(userId, io) {
  if (io.knownEmail) { const k = io.knownEmail(userId); if (k) return k; }
  for (const [t, col] of [['DeviceLink', 'email'], ['LibSession', 'owner_email']]) {
    const rows = await safe(() => io.select(t, t === 'DeviceLink' ? { user_id: String(userId) } : { owner_id: String(userId) }), []);
    const e = rows.map((r) => r[col]).find(Boolean);
    if (e) return normEmail(e);
  }
  return '';
}

const hasKey = (o, k) => !!o && Object.prototype.hasOwnProperty.call(o, k);

// -> [{emails, topic, ids?}]. For an update the caller gives the patch (the row is read here); for insert and remove, the row.
async function resolve({ table, id, kind, rowOrPatch }, io) {
  if (NO_TOPIC.includes(table) || !TOPIC_OF[table]) return [];
  const given = rowOrPatch || {};
  let row = kind === 'update' ? ((await safe(() => io.select(table, { id: String(id) }), []))[0] || null) : { ...given, id: given.id || String(id) };
  if (kind === 'update' && row) row = { ...row, ...given };
  if (!row) return [];
  const out = [];
  const push = (emails, topic, ids) => { const e = uniq(emails); if (e.length) out.push({ emails: e, topic, ...(ids ? { ids } : {}) }); };

  if (table === 'LibSession') {
    const emails = await sessionEmails(row, io);
    push(emails, 'sessions', [String(row.id)]);
    // The trash list moves when a row goes into or out of Recently deleted, or goes for good.
    if (kind === 'remove' || kind === 'insert' || hasKey(given, 'trashed')) push(emails, 'trash', [String(row.id)]);
    // Upcoming (`plans`) moves when a session is scheduled, started, ended, cancelled, rescheduled or re-hosted (one-session plan 2.2), or goes.
    const schedule = ['planned_at', 'cancelled', 'host_email', 'host_name', 'host_seen_at', 'title', 'started', 'ended'];
    if (Number(row.planned_at) > 0) { if (kind !== 'update' || schedule.some((k) => hasKey(given, k))) push(emails, 'plans', [String(row.id)]); }
    // S3: an unscheduled session is under Live now for the people invited to it: its start, its end and a change while it is open move their list too.
    else if (row.id !== undefined && (kind === 'update' && (hasKey(given, 'started') || hasKey(given, 'ended')) || !(Number(row.ended) > 0) && (kind !== 'update' || hasKey(given, 'title') || hasKey(given, 'trashed')))) {
      push((await safe(() => io.select('CrewInvite', { session: String(row.id) }), [])).map((i) => i.email), 'plans', [String(row.id)]);
    }
  } else if (CHILD_OF_SESSION.includes(table)) {
    const parent = row.session ? (await safe(() => io.select('LibSession', { id: String(row.session) }), []))[0] : null;
    push([...(await sessionEmails(parent, io)), table === 'LibAccess' || table === 'LibGrant' ? row.email : ''], 'sessions', row.session ? [String(row.session)] : undefined);
  } else if (table === 'CrewInvite') {
    const session = row.session ? (await safe(() => io.select('LibSession', { id: String(row.session) }), []))[0] : null;
    push([...(await sessionEmails(session, io)), row.email], 'plans');
  } else if (OF_USER.includes(table)) {
    push([await emailOfUser(row.user_id, io)], 'connections');
  } else if (table === 'DeviceLink') {
    push([row.email || await emailOfUser(row.user_id, io)], 'devices');
  }
  return out;
}

module.exports = { TOPICS, TOPIC_OF, NO_TOPIC, CHILD_OF_SESSION, OF_USER, normEmail, akOf, parseCrew, sessionEmails, keyEmails, emailOfUser, resolve };
