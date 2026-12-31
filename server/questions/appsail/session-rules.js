'use strict';
const ML = require('./mail-layout');
// Scheduled sessions and crew invites, the pure part (docs/specs/one-session.md S1 to S27, crew-invites.md I1 to I49): no http, no Data Store, no clock of its own.
//   cleanTitle(v) / cleanPlannedAt(v, now) -> text / ms | null        what a person typed, checked (I2)
//   normEmail / emailHint / newToken / hashToken / isToken / linkFor  the link secret and the only thing kept of it (I9)
//   stateFor(sessionState, invite)                                    the state the invite page shows (planned|live|ended|canceled|expired|revoked)
//   inviteState(invite, sessionState)                                 pending | joined | revoked | missed (Didn't join) | cancelled   (S8)
//   joinDecision({sessionState, invite, user, knockCode})             {ok:true} | {ok:false, status, body}  (I17 to I19)
//   publicInvite(row, {link?}) / publicSession(row, invites, opts)    what the routes answer
//   earlyStartMin(row, now) / earlyMailFor(...)                       the start more than 15 min early, and the one mail to pending invitees
//   mailFor / hostMailFor / countdown                                 (I12, I35, I31)
const crypto = require('node:crypto');

const DAY = 24 * 3600 * 1000;
const EXPIRY_MS = 7 * DAY;                 // I16
const MAX_AHEAD_MS = 2 * 365 * DAY;        // I2
const TITLE_MAX = 120;
const MAX_OPEN_SESSIONS = 50;                 // I3
const MAX_INVITES = 30;                    // I3
const ROLES = ['operator', 'moderator', 'presenter'];   // crew-signin-only.md: a presenter invite is not crew (no seat, no console), it walks into /present/
const EMAIL_RE = /^[A-Za-z0-9._+\-]{1,64}@[A-Za-z0-9.\-]{1,190}\.[A-Za-z]{2,24}$/;
const TOKEN_RE = /^[0-9a-f]{64}$/;
const ID_RE = /^m?[0-9]{1,24}$/;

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
// S8: what an invite's link means right now, from the session's derived state (lifecycle.stateOf). Link words keep the join page's spelling.
// notEnded (host lost, grace) still tries the door: the room decides. Missed reads 'expired' (the page's word for past its seven days).
function stateFor(sessionState, invite) {
  if (!invite || invite.state === 'revoked') return 'revoked';
  switch (sessionState) {
    case 'cancelled': return 'canceled';
    case 'ended': case 'unexpected': return 'ended';
    case 'live': case 'notEnded': return 'live';
    case 'missed': return 'expired';
    default: return 'planned';
  }
}
const isOver = (sessionState) => sessionState === 'ended' || sessionState === 'unexpected' || sessionState === 'notEnded';
const canStartState = (sessionState) => sessionState === 'scheduled';   // S14
const canCancelState = (sessionState) => sessionState === 'scheduled';  // S19
// S8 / I49: the word of one invite. A pending invite reads Invited while the session is scheduled or live, Didn't join (`missed`) once it is over or missed, `cancelled` when cancelled.
function inviteState(invite, sessionState) {
  if (invite.state === 'revoked') return 'revoked';
  if (invite.state === 'joined') return 'joined';
  if (sessionState === 'cancelled') return 'cancelled';
  if (isOver(sessionState) || sessionState === 'missed') return 'missed';
  return 'pending';   // an old stored `expired` is no longer written or read
}
const applyInviteStates = (invites, sessionState) => invites.map((i) => (i.state === 'pending' || i.state === 'expired' ? { ...i, state: inviteState({ state: 'pending' }, sessionState) } : i));

const out = (status, body) => ({ ok: false, status, body });
// I33: the host removed this person from the room. The invite is `revoked` and carries this mark (no new column: `mail_state` is spent once it has joined).
const REMOVED = 'The host removed you from this session.';
const wasRemoved = (i) => !!i && i.state === 'revoked' && i.mail_state === 'removed';
// I17 to I19: may this account come in, as this invite? (The seat is the room's to give: cohost.joinInvited.)
// The wrong-email answer offers a knock only for a presenter invite, and only while the room is open (`knockCode` given): the presenter code + the host's Allow.
// Crew invites never offer one (the crew joins by invite alone).
function joinDecision({ sessionState, invite, user, knockCode = '' }) {
  if (wasRemoved(invite)) return out(403, { error: REMOVED, code: 'removed' });   // I33
  const state = stateFor(sessionState, invite);
  if (state !== 'live') return out(409, { state, error: state === 'planned' ? 'This session has not started yet.' : state === 'ended' ? 'This session has ended.' : 'This invite no longer works.' });
  const mine = normEmail(user && user.email), theirs = normEmail(invite.email);
  if (!mine || mine !== theirs) {
    const hint = emailHint(theirs);
    const knock = invite.role === 'presenter' && knockCode;
    return out(403, { error: 'This invite is for ' + hint + '. Sign in with that email' + (knock ? ', or knock to join.' : '.'), code: 'wrong_email', emailHint: hint, ...(knock ? { knockCode, knockPath: '/present/' } : {}) });
  }
  return { ok: true };
}

// The countdown words of a plan (the Mac mirrors them from test/session-countdown-fixtures.json; site/shared/countdown.js is the browser's copy, tested on the same file).
// countdown(plannedAt, now, state, tzOffsetMin?, expired?) -> 'Live now' | 'In 3 days' | 'Tomorrow, 4:00 PM' | 'In 3 hours' | 'In 25 min' | 'Starting soon' | 'Due 20 min ago' | 'Missed' | 'Ended' | 'Cancelled'
// tzOffsetMin is Date.getTimezoneOffset() of the reader (minutes behind UTC; default: this machine's, at `now`). "Days" are calendar days in that zone.
function countdown(plannedAt, now, state, tzOffsetMin, expired) {
  if (state === 'live') return 'Live now';
  if (state === 'notEnded') return 'Not ended';
  if (state === 'ended') return 'Ended';
  if (state === 'canceled' || state === 'cancelled') return 'Cancelled';
  if (state === 'unexpected') return 'Ended unexpectedly';
  if (state === 'missed' || expired === true) return 'Missed';   // the server's own word (`expired` on the plan, I16): no client counts hours (one-truth D4)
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
const isHost = (row, user) => !!row && !!row.host_email && normEmail(row.host_email) === normEmail(user && user.email);
const isPlanner = (row, user) => !!row && !!row.planner_id && String(row.planner_id) === String(user && user.userId);
const isOwner = (row, user) => !!row && String(row.owner_id) === String(user && user.userId);
// S23: the owner, the planner and the host manage a scheduled or live session.
const canManage = (row, user) => isOwner(row, user) || isPlanner(row, user) || isHost(row, user);
// I42: an operator invite that gives its holder the right to invite moderators and presenters (on a live session it must have joined; never withdrawn).
const isOperatorInvite = (row, user, sessionState) => !!row && row.role === 'operator' && normEmail(row.email) === normEmail(user && user.email) && !!normEmail(user && user.email)
  && row.state !== 'revoked' && (sessionState !== 'live' || row.state === 'joined');

// I45: one resend a minute per invite. Seconds still to wait (0 = go ahead). Only a mail that really left starts the clock (`sent_at`).
const RESEND_COOLDOWN_MS = 60 * 1000;
const resendWait = (row, now) => {
  const at = num(row && row.sent_at);
  return at > 0 && now - at < RESEND_COOLDOWN_MS ? Math.max(1, Math.ceil((at + RESEND_COOLDOWN_MS - now) / 1000)) : 0;
};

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
// The scheduled-session view the routes answer: id, title, plannedAt, the derived state and its word, host, who planned it, the invites as they read now.
function publicSession(row, invites = [], { state, stateWord = '', links = {}, names = {}, earlyStartMin = 0 } = {}) {
  const shown = applyInviteStates(invites.filter((i) => i.state !== 'revoked').map((r) => publicInvite(r, { link: links[String(r.id)] || null, by: names[String(r.invited_by)] || '' })), state);
  return {
    id: String(row.id), title: row.title, plannedAt: num(row.planned_at), state, stateWord, mode: row.mode || 'stage',
    ...(row.code ? { sessionCode: row.code } : {}),
    host: row.host_email ? { email: row.host_email, name: row.host_name || '' } : null,   // I34
    ...(row.host_email && num(row.host_seen_at) > 0 ? { hostSeenAt: num(row.host_seen_at) } : {}),
    planner: { name: row.planner_name || row.owner_name || '' },
    ...(row.zoom_meeting_id ? { zoomMeetingId: String(row.zoom_meeting_id) } : {}),
    ...(num(row.cancelled) > 0 ? { cancelledAt: num(row.cancelled) } : {}),
    ...(earlyStartMin > 0 ? { earlyStartMin } : {}),
    invitedCount: invites.length,   // every invite the session has had, withdrawn ones too (the page never says "Nobody was invited" over them)
    invites: shown,
  };
}

// Early start: minutes early when the start is more than 15 min before planned_at; 0 otherwise (and for an ad-hoc or already started session).
const EARLY_MIN = 15;
const earlyStartMin = (row, now) => {
  const at = num(row && row.planned_at);
  return at > 0 && num(row.started) === 0 && at - now > EARLY_MIN * 60000 ? Math.round((at - now) / 60000) : 0;
};

// I12: plain words, no em dashes. Each role is a name and a plain sentence (the mail shows them as one details row).
const ROLES_IN_WORDS = {
  presenter: { name: 'Presenter', says: 'You show your screen on the audience screen.' },
  operator: { name: 'Operator', says: 'You run the show with the host: layouts, questions and what is on screen.' },
  moderator: { name: 'Moderator', says: 'You look after the questions and notes while the host presents.' },
  host: { name: 'Host', says: 'You start the session from Greenroom on your Mac.' },
};
const whenText = ML.whenText;
const DOWNLOAD_URL = 'https://sibhimanyu.github.io/greenroom/index.html';   // the site's Download buttons (docs/index.html; docs/download-link.js keeps them on the newest DMG)

// `room` (Greenroom Rooms sends it): a room's words, never crew or session. The two roles are Moderator and Operator (day-23-roles.md).
const ROOM_ROLES = {
  operator: { name: 'Operator', says: 'You help the host run the room: record, the audience screen and questions.' },
  moderator: { name: 'Moderator', says: 'You look after the questions and feedback while the host runs the room.' },
};

function mailFor({ ownerName, title, plannedAt, role, link, tz, room }) {
  const owner = ML.oneLine(ownerName, 80) || 'Someone';
  const name = ML.oneLine(title, 120) || 'a session';
  const presenter = role === 'presenter';
  const inRoom = room === true && !presenter;
  const w = (inRoom ? ROOM_ROLES[role] || ROOM_ROLES.moderator : ROLES_IN_WORDS[role]) || ROLES_IN_WORDS.moderator;
  const heading = owner + (inRoom ? ' asked you to help in a room' : presenter ? ' invited you to present in a session' : ' invited you to run a session');
  const m = ML.layout({
    origin: ML.originOf(link),
    preheader: name + '. ' + w.name + '. Sign in with this email address and you go straight in.',
    heading,
    intro: 'Open the link when the ' + (inRoom ? 'room is open' : 'session is live') + ' and sign in with this email address. You will go straight in, with no code to type.',
    title: name,
    ...(inRoom ? { titleLabel: 'Room' } : {}),
    details: [['When', whenText(plannedAt, tz)], ['Your role', w.name, w.says]],
    note: 'The link works for you only, once the host has ' + (inRoom ? 'opened the room.' : 'started the session.'),
    button: { text: 'Open your invite', link },
    footer: 'Sent by Greenroom on behalf of ' + owner + '. If you were not expecting this, you can ignore it.',
  });
  return { subject: owner + (inRoom ? ' asked you to help with ' : presenter ? ' invited you to present in ' : ' invited you to run ') + name, text: m.text, html: m.html };
}

// I35: what the host is told. Plain words, an Open link to the Planned page, and a way in for someone with no Mac app yet.
function hostMailFor({ plannerName, title, plannedAt, link, tz, downloadUrl = DOWNLOAD_URL }) {
  const who = ML.oneLine(plannerName, 80) || 'Someone';
  const name = ML.oneLine(title, 120) || 'a session';
  const w = ROLES_IN_WORDS.host;
  const m = ML.layout({
    origin: ML.originOf(link),
    preheader: name + '. Start it from Greenroom on your Mac.',
    heading: who + ' asked you to host a session',
    intro: 'Start it from Greenroom on your Mac, signed in with this email address. You can invite the crew and see who is coming from the link below.',
    title: name,
    details: [['When', whenText(plannedAt, tz)], ['Your role', w.name, w.says]],
    button: { text: 'Open the scheduled session', link },
    after: { text: "Don't have Greenroom yet?", linkText: 'Download it for Mac', link: downloadUrl },
    footer: 'Sent by Greenroom on behalf of ' + who + '. If you were not expecting this, you can ignore it.',
  });
  return { subject: who + ' asked you to host ' + name, text: m.text, html: m.html };
}

// "Not opened yet": the first time the named host opens the scheduled session (signed in as the host, never the planner or owner). The stamp is
// LibSession.host_seen_at (bigint, 0 = not yet). True when this open should be recorded.
const hostFirstOpen = (row, user, sessionState) => !!row && isHost(row, user) && !isPlanner(row, user) && !isOwner(row, user) && num(row.host_seen_at) === 0 && (sessionState === 'scheduled' || sessionState === 'live');

// Early start: the one mail to an invitee who has not joined. Plain words, no em dashes; the link is a fresh one (the old one stops, as a resend).
function earlyMailFor({ starterName, title, plannedAt, role, link, tz }) {
  const who = ML.oneLine(starterName, 80) || 'Someone';
  const name = ML.oneLine(title, 120) || 'a session';
  const w = ROLES_IN_WORDS[role] || ROLES_IN_WORDS.moderator;
  const m = ML.layout({
    origin: ML.originOf(link),
    preheader: who + ' started ' + name + ' early. Join now.',
    heading: 'It has started early',
    intro: who + ' started ' + name + ' early. It was scheduled for ' + whenText(plannedAt, tz) + '. Join now: open the link and sign in with this email address.',
    title: name,
    details: [['Scheduled for', whenText(plannedAt, tz)], ['Your role', w.name, w.says]],
    note: 'This link replaces the one you were sent before.',
    button: { text: 'Join now', link },
    footer: 'Sent by Greenroom on behalf of ' + who + '. If you were not expecting this, you can ignore it.',
  });
  return { subject: name + ' has started early', text: m.text, html: m.html };
}

// S34: the time changed, or the session is off. To everyone invited and the host. No new invite link: the one they have still works, so the button opens
// Upcoming, where a signed-in invitee joins. A cancelled session has nothing to open.
function movedMailFor({ byName, title, was, plannedAt, role, link, tz }) {
  const who = ML.oneLine(byName, 80) || 'Someone', name = ML.oneLine(title, 120) || 'a session', w = ROLES_IN_WORDS[role] || ROLES_IN_WORDS.moderator;
  const m = ML.layout({
    origin: ML.originOf(link), preheader: name + ' is now on ' + whenText(plannedAt, tz) + '.', heading: 'New time for your session',
    intro: who + ' moved ' + name + ' to ' + whenText(plannedAt, tz) + '.', title: name,
    details: [['New time', whenText(plannedAt, tz)], ['Was', whenText(was, tz)], ['Your role', w.name]],
    note: role === 'host' ? '' : 'Your invite still works. You do not need a new one.',
    button: { text: 'Open in Greenroom', link },
    footer: 'Sent by Greenroom on behalf of ' + who + '. If you were not expecting this, you can ignore it.',
  });
  return { subject: 'New time: ' + name, text: m.text, html: m.html };
}
function cancelledMailFor({ byName, title, plannedAt, origin, tz }) {
  const who = ML.oneLine(byName, 80) || 'Someone', name = ML.oneLine(title, 120) || 'a session';
  const m = ML.layout({
    origin: ML.originOf(origin), preheader: name + ' will not take place.', heading: 'This session was cancelled',
    intro: who + ' cancelled ' + name + '. There is nothing you need to do.', title: name,
    details: [['Was planned for', whenText(plannedAt, tz)]],
    footer: 'Sent by Greenroom on behalf of ' + who + '. If you were not expecting this, you can ignore it.',
  });
  return { subject: 'Cancelled: ' + name, text: m.text, html: m.html };
}

module.exports = {
  movedMailFor, cancelledMailFor,
  hostFirstOpen, DOWNLOAD_URL, ROLES_IN_WORDS, EARLY_MIN, earlyStartMin, earlyMailFor,
  DAY, EXPIRY_MS, MAX_AHEAD_MS, TITLE_MAX, MAX_OPEN_SESSIONS, MAX_INVITES, ROLES, ID_RE, EMAIL_RE,
  cleanTitle, cleanPlannedAt, normEmail, isRole, emailHint, newToken, hashToken, isToken, linkFor, stateFor, inviteState, applyInviteStates, isOver, canStartState, canCancelState,
  joinDecision, cleanHost, isHost, isPlanner, isOwner, canManage, isOperatorInvite, hostMailFor, wasRemoved, REMOVED, countdown, publicInvite, publicSession, mailFor, whenText, RESEND_COOLDOWN_MS, resendWait,
};
