'use strict';
// The change feed's rules (one-truth plan B1): which table feeds which topic, and who is told. Pure: the only way to the data is the `io`
// the caller passes ({select(table, where) -> rows}), so tests feed it plain arrays. changes.js does the versions, the pushing and the streams.
//   akOf(email)                      the account key: sha256(normalized email).slice(0,16), short and never the address itself
//   TOPIC_OF / NO_TOPIC              every Data Store table written through libstore.js is in exactly one of these (test/change-coverage.test.js checks it)
//   resolve({table, id, kind, rowOrPatch}, io) -> [{emails, topic, ids?}]   what to tell whom after a write
const crypto = require('node:crypto');

const TOPICS = ['sessions', 'trash', 'plans', 'connections', 'devices'];
const normEmail = (e) => String(e || '').trim().toLowerCase();
const akOf = (email) => crypto.createHash('sha256').update(normEmail(email)).digest('hex').slice(0, 16);

const TOPIC_OF = {
  LibSession: 'sessions', LibAccess: 'sessions', LibPackage: 'sessions', LibVersion: 'sessions', LibRender: 'sessions', LibSectionClip: 'sessions', YouTubeJob: 'sessions', LibGrant: 'sessions',
  CrewPlan: 'plans', CrewInvite: 'plans',
  ConnectionVault: 'connections', WorkDriveLink: 'connections', ConnectionToken: 'connections',
  DeviceLink: 'devices',
};
const NO_TOPIC = ['OwnerNudge'];   // a bookkeeping row (the once-a-day email to an owner): nobody draws it
const CHILD_OF_SESSION = ['LibAccess', 'LibPackage', 'LibVersion', 'LibRender', 'LibSectionClip', 'YouTubeJob', 'LibGrant'];   // rows with a `session` column (a LibSession id)
const OF_USER = ['ConnectionVault', 'WorkDriveLink', 'ConnectionToken'];   // rows with a `user_id` column

const parseCrew = (s) => { try { const v = typeof s === 'string' ? JSON.parse(s || '[]') : s; return Array.isArray(v) ? v : []; } catch (_) { return []; } };
const uniq = (list) => [...new Set(list.map(normEmail).filter(Boolean))];
const safe = async (fn, fallback) => { try { return await fn(); } catch (_) { return fallback; } };

// The people a plan touches: its owner, the host and every invite's email.
async function planEmails(plan, io) {
  if (!plan) return [];
  const invites = await safe(() => io.select('CrewInvite', { plan: String(plan.id) }), []);
  const owner = plan.owner_email || (plan.owner_id ? await emailOfUser(plan.owner_id, io) : '');
  return [owner, plan.host_email, ...invites.map((i) => i.email)];
}
// Everyone who sees a library row: the owner, the people it is shared with, the crew that signed in, and the plan bound to its session key.
async function sessionEmails(row, io) {
  if (!row) return [];
  const access = row.id !== undefined ? await safe(() => io.select('LibAccess', { session: String(row.id) }), []) : [];
  const plans = row.session_key ? await safe(() => io.select('CrewPlan', { session_key: String(row.session_key) }), []) : [];
  const out = [row.owner_email, ...access.map((a) => a.email), ...parseCrew(row.crew).map((c) => c && c.email)];
  for (const p of plans) out.push(...await planEmails(p, io));
  return uniq(out);
}
// The audience of a session key that has no library row yet (a room just opened): the plans bound to it.
async function keyEmails(key, io) {
  const rows = await safe(() => io.select('LibSession', { session_key: String(key) }), []);
  const plans = await safe(() => io.select('CrewPlan', { session_key: String(key) }), []);
  const out = [];
  for (const r of rows) out.push(...await sessionEmails(r, io));
  for (const p of plans) out.push(...await planEmails(p, io));
  return { emails: uniq(out), ids: rows.map((r) => String(r.id)) };
}
// A user id has no email in the connection tables: the device links, the library rows and the plans of that user say it.
async function emailOfUser(userId, io) {
  if (io.knownEmail) { const k = io.knownEmail(userId); if (k) return k; }
  for (const [t, col] of [['DeviceLink', 'email'], ['LibSession', 'owner_email'], ['CrewPlan', 'owner_email']]) {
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
  } else if (CHILD_OF_SESSION.includes(table)) {
    const parent = row.session ? (await safe(() => io.select('LibSession', { id: String(row.session) }), []))[0] : null;
    push([...(await sessionEmails(parent, io)), table === 'LibAccess' || table === 'LibGrant' ? row.email : ''], 'sessions', row.session ? [String(row.session)] : undefined);
  } else if (table === 'CrewPlan') {
    const emails = await planEmails(row, io);
    push(emails, 'plans');
    // A plan that is bound to a session changes what that session's lists say when it starts, ends or is removed.
    if (row.session_key && (kind !== 'update' || hasKey(given, 'state') || hasKey(given, 'ended'))) push(emails, 'sessions');
  } else if (table === 'CrewInvite') {
    const plan = row.plan ? (await safe(() => io.select('CrewPlan', { id: String(row.plan) }), []))[0] : null;
    push([...(await planEmails(plan, io)), row.email], 'plans');
  } else if (OF_USER.includes(table)) {
    push([await emailOfUser(row.user_id, io)], 'connections');
  } else if (table === 'DeviceLink') {
    push([row.email || await emailOfUser(row.user_id, io)], 'devices');
  }
  return out;
}

module.exports = { TOPICS, TOPIC_OF, NO_TOPIC, CHILD_OF_SESSION, OF_USER, normEmail, akOf, parseCrew, sessionEmails, keyEmails, planEmails, emailOfUser, resolve };
