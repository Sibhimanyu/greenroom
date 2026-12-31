'use strict';
// The one-time move from CrewPlan to the session row, the pure part (docs/specs/one-session.md S32; plan section 3). No Data Store, no clock of its own.
//   classify(plan, {rows, invites}) -> {class:'A'|'B'|'C'|'D'|'E'|'done', row?, shared?, why?}   rows: every LibSession row; invites: this plan's CrewInvite rows
//   newRow(plan, cls, now) / patchOf(plan, cls, row)     the row class A or D inserts, the fields class B or C writes (only the ones that differ)
//   maskEmails(text)                                     every address in a string as m***@domain (the report never shows a full one)
const R = require('./session-rules');
const LS = require('./library-sync-rules');

const num = (v) => Number(v) || 0;
const NEAR_MS = 60 * 1000;          // "planned_at within 60 s" of created and started: the hidden ad-hoc plan
const VISIT_MS = 15 * 60 * 1000;    // a visit's row started within this of the plan's own start
const TIE_MS = 1000;                // two rows this close to each other in distance cannot be told apart

const EMAIL_ANY = /([A-Za-z0-9._+\-]{1,64})@([A-Za-z0-9.\-]{1,190})/g;
const maskEmails = (v) => String(v === undefined || v === null ? '' : v).replace(EMAIL_ANY, (_, a, d) => a[0] + '***@' + d);

const scheduledThenRun = (p) => !(Math.abs(num(p.planned_at) - num(p.created)) <= NEAR_MS && Math.abs(num(p.planned_at) - num(p.started)) <= NEAR_MS);
const ofRoom = (p, r) => (r.session_key ? r.session_key === p.session_key : !!p.session_code && r.code === p.session_code);

function classify(plan, { rows, invites }) {
  const mine = rows.find((r) => String(r.legacy_plan || '') === String(plan.id));
  const placed = invites.every((i) => !!i.session);
  if (mine) return { class: placed ? 'done' : classOf(plan), row: mine };
  // No row carries this plan's id, yet every invite already points somewhere: placed on a visit another plan took, or the row was deleted since.
  if (invites.length && placed) return { class: 'done', why: rows.some((r) => String(r.id) === String(invites[0].session)) ? '' : 'its session row was deleted since' };
  if (!plan.owner_id) return { class: 'E', why: 'the plan has no owner' };
  if (!plan.session_key) {
    if (plan.state === 'planned' || plan.state === 'canceled') return num(plan.planned_at) > 0 ? { class: 'A' } : { class: 'E', why: 'no planned time' };
    return { class: 'E', why: 'state "' + String(plan.state || '') + '" but it was never tied to a room' };
  }
  const near = rows.filter((r) => num(r.started) > 0 && ofRoom(plan, r) && Math.abs(num(r.started) - num(plan.started)) <= VISIT_MS)
    .map((r) => ({ r, d: Math.abs(num(r.started) - num(plan.started)) })).sort((a, b) => a.d - b.d);
  if (!near.length) return invites.length ? { class: 'D' } : { class: 'D', why: 'no session row and nobody invited: left out' , skip: true };
  if (near.length > 1 && near[1].d - near[0].d < TIE_MS) return { class: 'E', why: 'two session rows are equally close to its start: ' + near[0].r.id + ' and ' + near[1].r.id };
  const row = near[0].r;
  if (LS.isTrashed(row)) return { class: 'E', why: 'its session ' + row.id + ' is in Recently deleted' };
  return { class: classOf(plan), row, ...(row.legacy_plan ? { shared: String(row.legacy_plan) } : {}) };
}
const classOf = (p) => (!p.session_key ? 'A' : scheduledThenRun(p) ? 'B' : 'C');

const who = (p) => ({ planner_id: String(p.owner_id), planner_email: R.normEmail(p.owner_email) || '', planner_name: String(p.owner_name || '').slice(0, 80) });
const host = (p) => ({ host_email: R.normEmail(p.host_email) || '', host_name: String(p.host_name || '').slice(0, 80), host_seen_at: num(p.host_seen_at) });

// Class A (not started) and D (ran, no row). A D row is ended: at the plan's own end, else one millisecond after its start (`lost` is set apart).
function newRow(plan, cls, now) {
  const ran = cls === 'D';
  const scheduled = !ran || scheduledThenRun(plan);
  return {
    code: ran ? String(plan.session_code || '') : '', session_key: ran ? String(plan.session_key) : '',
    owner_id: String(plan.owner_id), owner_email: R.normEmail(plan.owner_email) || '', owner_name: String(plan.owner_name || '').slice(0, 80),
    title: R.cleanTitle(plan.title), started: ran ? num(plan.started) : 0, ended: ran ? (num(plan.ended) || num(plan.started) + 1) : 0,
    youtube_id: '', crew: '[]', mode: 'stage',
    planned_at: scheduled ? num(plan.planned_at) : 0, cancelled: !ran && plan.state === 'canceled' ? (num(plan.updated) || now) : 0,
    ...(scheduled ? { ...who(plan), ...host(plan) } : { planner_id: '', planner_email: '', planner_name: '', host_email: '', host_name: '', host_seen_at: 0 }),
    zoom_meeting_id: '', legacy_plan: String(plan.id), updated: now,
  };
}
// Class B writes the schedule onto the visit's row; class C (the "Stage" bug) writes only the old id, so the row stays unscheduled.
function patchOf(plan, cls, row) {
  const want = cls === 'B' ? { planned_at: num(plan.planned_at), ...who(plan), ...host(plan), legacy_plan: String(plan.id) } : { legacy_plan: String(plan.id) };
  return Object.fromEntries(Object.entries(want).filter(([k, v]) => String(row[k] === undefined || row[k] === null ? (typeof v === 'number' ? 0 : '') : row[k]) !== String(v)));
}

module.exports = { NEAR_MS, VISIT_MS, classify, classOf, newRow, patchOf, maskEmails, scheduledThenRun };
