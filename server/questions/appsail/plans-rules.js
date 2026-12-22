'use strict';
// Crew invites, the pure part (docs/specs/crew-invites.md I1 to I30): no http, no Data Store, no clock of its own.
//   cleanTitle(v) / cleanPlannedAt(v, now) -> text / ms | null        what a person typed, checked (I2)
//   normEmail(v) / emailHint(email)                                  'Maya@Zoho.com' -> 'maya@zoho.com' / 'm***@zoho.com' (I14)
//   newToken(randomBytes) / hashToken(t) / isToken(t)                the link secret and the only thing kept of it (I9)
//   linkFor(origin, token)                                           <origin>/join/#i=<token>
//   expiresAt(plan) / stateFor(plan, invite, now)                    the state the invite page shows (I15, I16)
//   canStart(plan, now) / canCancel(plan)                            (I4, I26)
//   joinDecision({plan, invite, user, now})                          {ok:true} | {ok:false, status, body}  (I17 to I19)
//   publicInvite(row, {link?}) / publicPlan(plan, invites, links?)   what the routes answer
//   mailFor({ownerName, title, plannedAt, role, link})               {subject, text, html}  (I12)
const crypto = require('node:crypto');

const DAY = 24 * 3600 * 1000;
const EXPIRY_MS = 7 * DAY;                 // I16
const MAX_AHEAD_MS = 2 * 365 * DAY;        // I2
const TITLE_MAX = 120;
const MAX_OPEN_PLANS = 50;                 // I3
const MAX_INVITES = 30;                    // I3
const ROLES = ['operator', 'moderator', 'presenter'];   // crew-signin-only.md: a presenter invite is not crew (no seat, no console), it walks into /present/
const EMAIL_RE = /^[A-Za-z0-9._+\-]{1,64}@[A-Za-z0-9.\-]{1,190}\.[A-Za-z]{2,24}$/;
const TOKEN_RE = /^[0-9a-f]{64}$/;
const ID_RE = /^m?[0-9]{1,24}$/;
const PLAN_STATES = ['planned', 'live', 'ended', 'canceled'];

const cleanTitle = (v) => {
  const t = typeof v === 'string' ? v.replace(/[\u0000-\u001f\u007f]/g, ' ').replace(/\s+/g, ' ').trim().slice(0, TITLE_MAX) : '';
  return t || 'Untitled session';
};
// A positive number of milliseconds no more than two years ahead; blank (undefined, null, '') means `now`; anything else is null.
function cleanPlannedAt(v, now) {
  if (v === undefined || v === null || v === '') return now;
  const n = Math.floor(Number(v));
  if (!Number.isFinite(n) || n <= 0 || n > now + MAX_AHEAD_MS) return null;
  return n;
}
const normEmail = (e) => (typeof e === 'string' && EMAIL_RE.test(e.trim()) ? e.trim().toLowerCase() : '');
const isRole = (r) => ROLES.includes(r);
const emailHint = (email) => {
  const e = normEmail(email);
  if (!e) return '';
  const at = e.lastIndexOf('@');
  return e[0] + '***' + e.slice(at);
};
const newToken = (randomBytes = crypto.randomBytes) => randomBytes(32).toString('hex');
const hashToken = (t) => crypto.createHash('sha256').update(String(t)).digest('hex');
const isToken = (t) => typeof t === 'string' && TOKEN_RE.test(t);
const linkFor = (origin, token) => String(origin || '').replace(/\/+$/, '') + '/join/#i=' + token;

const num = (v) => Number(v) || 0;
// I16: seven days after the plan's date (a plan made with no date was dated when it was made).
const expiresAt = (plan) => (num(plan && plan.planned_at) || num(plan && plan.created)) + EXPIRY_MS;
// I15: what an invite's link means right now.
function stateFor(plan, invite, now) {
  if (!plan || !invite) return 'revoked';
  if (invite.state === 'revoked') return 'revoked';
  if (plan.state === 'canceled') return 'canceled';
  if (plan.state === 'ended') return 'ended';
  if (plan.state === 'live') return 'live';
  if (invite.state === 'expired' || now > expiresAt(plan)) return 'expired';
  return 'planned';
}
const canStart = (plan, now) => !!plan && plan.state === 'planned' && now <= expiresAt(plan);   // I26
const canCancel = (plan) => !!plan && plan.state === 'planned';                                    // I4

const out = (status, body) => ({ ok: false, status, body });
// I33: the host removed this person from the room. The invite is `revoked` and carries this mark (no new column: `mail_state` is spent once it has joined).
const REMOVED = 'The host removed you from this session.';
const wasRemoved = (i) => !!i && i.state === 'revoked' && i.mail_state === 'removed';
// I17 to I19: may this account come in, as this invite? (The seat is the room's to give: cohost.joinInvited.)
// The wrong-email answer offers a knock only for a presenter invite, and only while the room is open (`knockCode` given): the presenter code + the host's Allow.
// Crew invites never offer one (the crew joins by invite alone).
function joinDecision({ plan, invite, user, now, knockCode = '' }) {
  if (wasRemoved(invite)) return out(403, { error: REMOVED, code: 'removed' });   // I33
  const state = stateFor(plan, invite, now);
  if (state !== 'live') return out(409, { state, error: state === 'planned' ? 'This session has not started yet.' : state === 'ended' ? 'This session has ended.' : 'This invite no longer works.' });
  const mine = normEmail(user && user.email), theirs = normEmail(invite.email);
  if (!mine || mine !== theirs) {
    const hint = emailHint(theirs);
    const knock = invite.role === 'presenter' && knockCode;
    return out(403, { error: 'This invite is for ' + hint + '. Sign in with that email' + (knock ? ', or knock to join.' : '.'), code: 'wrong_email', emailHint: hint, ...(knock ? { knockCode, knockPath: '/present/' } : {}) });
  }
  return { ok: true };
}

// The countdown words of a plan (the Mac mirrors them from test/plan-countdown-fixtures.json; site/shared/countdown.js is the browser's copy, tested on the same file).
// countdown(plannedAt, now, state, tzOffsetMin?, expired?) -> 'Live now' | 'In 3 days' | 'Tomorrow, 4:00 PM' | 'In 3 hours' | 'In 25 min' | 'Starting soon' | 'Due 20 min ago' | 'Missed' | 'Ended' | 'Cancelled'
// tzOffsetMin is Date.getTimezoneOffset() of the reader (minutes behind UTC; default: this machine's, at `now`). "Days" are calendar days in that zone.
function countdown(plannedAt, now, state, tzOffsetMin, expired) {
  if (state === 'live') return 'Live now';
  if (state === 'notEnded') return 'Not ended';
  if (state === 'ended') return 'Ended';
  if (state === 'canceled') return 'Cancelled';
  if (expired === true) return 'Missed';   // the server's own word (`expired` on the plan, I16): no client counts hours (one-truth D4)
  const off = Number.isFinite(tzOffsetMin) ? tzOffsetMin : new Date(now).getTimezoneOffset();
  const at = num(plannedAt), diff = at - now, MIN = 60000, HOUR = 3600000;
  const dayOf = (ms) => Math.floor((ms - off * MIN) / DAY);
  if (diff < 0) {
    const age = -diff;
    if (age < MIN) return 'Due now';
    if (age < HOUR) return 'Due ' + Math.floor(age / MIN) + ' min ago';
    const h = Math.floor(age / HOUR);
    return 'Due ' + h + (h === 1 ? ' hour ago' : ' hours ago');
  }
  if (diff <= 10 * MIN) return 'Starting soon';
  if (diff < HOUR) return 'In ' + Math.ceil(diff / MIN) + ' min';
  const days = dayOf(at) - dayOf(now);
  if (days === 0) { const h = Math.round(diff / HOUR); return 'In ' + h + (h === 1 ? ' hour' : ' hours'); }
  if (days === 1) {
    const l = new Date(at - off * MIN), h = l.getUTCHours(), m = l.getUTCMinutes();
    return 'Tomorrow, ' + (h % 12 || 12) + ':' + String(m).padStart(2, '0') + ' ' + (h < 12 ? 'AM' : 'PM');
  }
  return 'In ' + days + ' days';
}

// I34: the Host a planner picks. Absent, empty or the planner's own address means the planner hosts (`{email:'', name:''}`); null for an address that is not one.
function cleanHost(v, plannerEmail) {
  if (v === undefined || v === null || v === '') return { email: '', name: '' };
  const email = normEmail(typeof v === 'string' ? v : v && v.email);
  if (typeof v === 'object' && v && (v.email === '' || v.email === null)) return { email: '', name: '' };
  if (!email) return null;
  if (email === normEmail(plannerEmail)) return { email: '', name: '' };
  const name = typeof v === 'object' && typeof v.name === 'string' ? v.name.replace(/[\u0000-\u001f\u007f]/g, ' ').replace(/\s+/g, ' ').trim().slice(0, 80) : '';
  return { email, name };
}
const isHost = (plan, user) => !!plan && !!plan.host_email && normEmail(plan.host_email) === normEmail(user && user.email);
// I42: an operator invite that gives its holder the right to invite moderators and presenters (on a live plan it must have joined; never withdrawn or expired).
const isOperatorInvite = (row, user, plan) => !!row && row.role === 'operator' && normEmail(row.email) === normEmail(user && user.email) && !!normEmail(user && user.email)
  && row.state !== 'revoked' && row.state !== 'expired' && (!plan || plan.state !== 'live' || row.state === 'joined');
const isPlanner = (plan, user) => !!plan && String(plan.owner_id) === String(user && user.userId);

// I45: one resend a minute per invite. Seconds still to wait (0 = go ahead). Only a mail that really left starts the clock (`sent_at`).
const RESEND_COOLDOWN_MS = 60 * 1000;
const resendWait = (row, now) => {
  const at = num(row && row.sent_at);
  return at > 0 && now - at < RESEND_COOLDOWN_MS ? Math.max(1, Math.ceil((at + RESEND_COOLDOWN_MS - now) / 1000)) : 0;
};

// I49: an invite nobody used on a plan that is over (ended, cancelled, or past its seven days) is `missed` ("Didn't join"). The server says it; clients draw it.
const isDeadPlan = (planState, expired) => planState === 'ended' || planState === 'notEnded' || planState === 'canceled' || !!expired;
const markMissed = (invites) => invites.map((i) => (i.state === 'pending' || i.state === 'expired' ? { ...i, state: 'missed' } : i));

const mailState = (v) => (v === 'sent' || v === 'failed' || v === 'needs_mail' ? v : 'not_set_up');
// What a route says about one invite. `live` (a plan that is running) adds the state words the Mac shows ("joined").
function publicInvite(row, { link = null, mailFrom = '', by = '' } = {}) {
  return {
    id: String(row.id), email: row.email, role: row.role,
    state: row.state === 'joined' || row.state === 'revoked' || row.state === 'expired' ? row.state : 'pending',
    mail: mailState(row.mail_state),
    ...(mailFrom && row.mail_state === 'sent' ? { mailFrom } : {}),
    ...(by ? { by: String(by).slice(0, 80) } : {}),   // I46: who sent it ("by Ravi")
    ...(num(row.sent_at) > 0 ? { sentAt: num(row.sent_at) } : {}),   // I45: when the email last went out ("sent 5 min ago")
    ...(link ? { link } : {}),
  };
}
function publicPlan(plan, invites = [], links = {}, names = {}) {
  return {
    id: String(plan.id), title: plan.title, plannedAt: num(plan.planned_at), state: plan.state,
    ...(plan.session_code ? { sessionCode: plan.session_code } : {}),
    host: plan.host_email ? { email: plan.host_email, name: plan.host_name || '' } : null,   // I34
    invites: invites.map((r) => publicInvite(r, { link: links[String(r.id)] || null, by: names[String(r.invited_by)] || '' })),
  };
}

// I12: plain words, no em dashes.
const ROLE_WORDS = { presenter: 'Presenter. You show your screen on the audience screen. No code to type.', operator: 'Operator. You run the show with the host: layouts, questions and what is on screen.', moderator: 'Moderator. You look after the questions and notes while the host presents.' };
const esc = (s) => String(s).replace(/[&<>"']/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' })[c]);
const MONTHS = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
const DAYS = ['Sun', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat'];
function whenText(ms) {
  const d = new Date(num(ms));
  const p2 = (n) => String(n).padStart(2, '0');
  return DAYS[d.getUTCDay()] + ' ' + d.getUTCDate() + ' ' + MONTHS[d.getUTCMonth()] + ' ' + d.getUTCFullYear() + ', ' + p2(d.getUTCHours()) + ':' + p2(d.getUTCMinutes()) + ' UTC';
}
function mailFor({ ownerName, title, plannedAt, role, link }) {
  const owner = (ownerName || 'Someone').replace(/[\r\n]+/g, ' ').slice(0, 80);
  const subject = owner + (role === 'presenter' ? ' invited you to present in ' : ' invited you to run ') + title.replace(/[\r\n]+/g, ' ') + ' on Greenroom';
  const lines = [
    owner + (role === 'presenter' ? ' invited you to present in a session on Greenroom.' : ' invited you to help run a session on Greenroom.'),
    '',
    'Session: ' + title,
    'Scheduled for: ' + whenText(plannedAt),
    'Your role: ' + ROLE_WORDS[role],
    '',
    'Open this link when the session is live and sign in with this email address. You will go straight in, with no code to type.',
    link,
    '',
    'The link works for you only, once the host has started the session. If you were not expecting this, you can ignore it.',
  ];
  const html = '<p>' + esc(lines[0]) + '</p><p><b>Session:</b> ' + esc(title) + '<br><b>Scheduled for:</b> ' + esc(whenText(plannedAt)) + '<br><b>Your role:</b> ' + esc(ROLE_WORDS[role]) + '</p>' +
    '<p>Open this link when the session is live and sign in with this email address. You will go straight in, with no code to type.</p><p><a href="' + esc(link) + '">' + esc(link) + '</a></p>' +
    '<p>The link works for you only, once the host has started the session. If you were not expecting this, you can ignore it.</p>';
  return { subject, text: lines.join('\n'), html };
}

// I35: what the host is told. Plain words, an Open link to the Planned page.
function hostMailFor({ plannerName, title, plannedAt, link }) {
  const who = (plannerName || 'Someone').replace(/[\r\n]+/g, ' ').slice(0, 80);
  const subject = who + ' asked you to host ' + title.replace(/[\r\n]+/g, ' ') + ' on Greenroom';
  const lines = [who + ' asked you to host a scheduled session on Greenroom.', '', 'Session: ' + title, 'Scheduled for: ' + whenText(plannedAt), '',
    'Start it from Greenroom on your Mac, signed in with this email address. You can invite the crew and see who is coming here:', link, '', 'If you were not expecting this, you can ignore it.'];
  const html = '<p>' + esc(lines[0]) + '</p><p><b>Session:</b> ' + esc(title) + '<br><b>Scheduled for:</b> ' + esc(whenText(plannedAt)) + '</p><p>Start it from Greenroom on your Mac, signed in with this email address. You can invite the crew and see who is coming here:</p><p><a href="' + esc(link) + '">Open the scheduled session</a></p><p>If you were not expecting this, you can ignore it.</p>';
  return { subject, text: lines.join('\n'), html };
}

module.exports = {
  DAY, EXPIRY_MS, MAX_AHEAD_MS, TITLE_MAX, MAX_OPEN_PLANS, MAX_INVITES, ROLES, PLAN_STATES, ID_RE, EMAIL_RE,
  cleanTitle, cleanPlannedAt, normEmail, isRole, emailHint, newToken, hashToken, isToken, linkFor, expiresAt, stateFor, canStart, canCancel,
  isDeadPlan, markMissed, joinDecision, cleanHost, isHost, isPlanner, isOperatorInvite, hostMailFor, wasRemoved, REMOVED, countdown, publicInvite, publicPlan, mailFor, whenText, RESEND_COOLDOWN_MS, resendWait,
};
