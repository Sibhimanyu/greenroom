'use strict';
// Scheduled sessions and crew invites on the ONE session row (docs/specs/one-session.md S1 to S27; replaces plans.js). The session is the LibSession row from the
// moment it is scheduled; invites are CrewInvite rows with `session` = that row's id. Decisions are in session-rules.js; this file reads, writes and answers.
//   Owner, planner, host (the web cookie with X-Greenroom, or the Mac's device token; same gate as the library):
//   POST  /api/library/sessions/schedule {title, plannedAt, host?, mode:'stage'|'meeting', zoomMeetingId?}   -> {session}   (S13; a Zoom "Set up" is the same call, S30)
//   PATCH /api/library/sessions/<id> {plannedAt?, host?, title?, baseRev?}   scheduled only (S20); a body with neither plannedAt nor host is the library's own rename
//   POST  /api/library/sessions/<id>/cancel                                   -> {ok}   planner only, scheduled only (S19)
//   GET   /api/library/sessions/<id>/invites                                  -> {session, invites, canInvite, recording?}   (S21; never a link)
//   POST  /api/library/sessions/<id>/invites {email, role, send}              -> {invite:{..., link}}   the link is in this answer only (I9)
//   POST  /api/library/sessions/<id>/invites/<iid>/resend | /revoke | /share-recording
//   POST  /api/invites/<inviteId>/join   (signed in; the invited account only)  -> the same answer as the link's join (I32)
//   Anyone with the link:
//   GET   /api/invite/<token>                                   -> {state, title, plannedAt, ownerName, role, emailHint}   no sign-in (I14)
//   POST  /api/invite/<token>/join   (signed in)                -> crew: {code, id, cohostToken, role, invite, session, signedIn, needsSignIn, notice?}  |  presenter: {code, presenterCode, ...}
//                                                                 | 403 wrong_email {emailHint, knockCode?, knockPath?} | 409 {state}   (I17 to I24; crew-signin-only.md)
//   Hooks the app wires: started({lib, access, me, row, early, req, now}) when the room save attaches a scheduled row (planner Can edit, the early-start mail, S14/S15);
//   onRemoved({lib, key, user}) when the host removes a crew member (I33); openRowOf(lib, key) is the one way a live room finds its session (S10).
// makeSessions({ auth, libFor, joinInvited, codeOfKey, mail, mailFrom, origin, clock, randomBytes, lifecycle, accessFor })
//   joinInvited({key, user, role, now}) cohost.joinInvited;  joinPresenter({key, user, now}) stage.admitInvited;  mail({req, from, to, subject, text, html}) throws when it could not send
const crypto = require('node:crypto');
const R = require('./session-rules');
const ML = require('./mail-layout');
const { fromOurPage } = require('./auth');
const { makeLifecycle } = require('./lifecycle');
const { makeSessionAccess, isPassing } = require('./session-access');
const LS = require('./library-sync-rules');
const SM = require('./share-mail');
const PS = require('./package-state');

const out = (status, body) => ({ status, body });
const err = (status, error, extra = {}) => out(status, { error, ...extra });
const num = (v) => Number(v) || 0;
const idOf = (v) => (v === undefined || v === null ? '' : String(v).replace(/[^0-9]/g, '').slice(0, 14));

// Catalyst Mail, as the app (admin scope). Needs the sender to be set up in the Catalyst console (Mail > Email Configuration).
async function catalystMail({ req, from, to, subject, html }) {
  const catalyst = require('zcatalyst-sdk-node');
  const app = catalyst.initialize(req, { scope: 'admin' });
  await app.email().sendMail({ from_email: from, to_email: [to], subject, content: html, html_mode: true });
}
// The address the links should carry: PUBLIC_ORIGIN, else the request's own host (the gateway's forwarded one first).
function originOf(req) {
  const env = process.env.PUBLIC_ORIGIN;
  if (env) return env.replace(/\/+$/, '');
  const h = (req && req.headers) || {};
  const host = String(h['x-forwarded-host'] || h.host || '').split(',')[0].trim();
  if (!/^[A-Za-z0-9.\-]+(:[0-9]{1,5})?$/.test(host)) return '';
  const proto = /^localhost|^127\./.test(host) ? 'http' : 'https';
  return proto + '://' + host;
}
// The inviter's own time zone, from the X-Time-Zone header the web pages and the Mac send (an IANA name; anything else reads as UTC in the mail).
const zoneOf = (req) => ML.cleanZone(String(((req && req.headers) || {})['x-time-zone'] || ''));

function makeSessions({ hostUpdateRequired = async () => false, auth, libFor, joinInvited = null, crewFor = () => [], crewForShared = null, saysRoom = async () => false, codeOfKey = () => '', joinPresenter = null, presenterCodeOfKey = () => '', mail = catalystMail, inviterMail = null, onInvitesChanged = null, onLetBack = null, mailFrom = () => process.env.MAIL_FROM || '', origin = originOf, clock = Date.now, randomBytes = crypto.randomBytes, lifecycle = makeLifecycle({ clock }), accessFor = (lib) => makeSessionAccess({ lib }) }) {
  // S5: the one place a session's state comes from; an open row's room is asked first so "live" is the room's word.
  async function stateOf(row, now) {
    if (lifecycle.prime && num(row.ended) === 0 && num(row.started) > 0 && row.session_key) await lifecycle.prime([row.session_key]);
    return lifecycle.stateOf(row, now);
  }
  const running = (state) => state === 'live' || state === 'notEnded';
  const rowOf = async (lib, id) => (R.ID_RE.test(String(id)) ? (await lib.select('LibSession', { id: String(id) }))[0] || null : null);
  const gone = (row) => !row || LS.isTrashed(row);

  // S10: a room has at most one open row: the newest row with that session key, started and not ended.
  async function openRowOf(lib, key) {
    if (!key) return null;
    return (await lib.select('LibSession', { session_key: String(key) })).filter((r) => num(r.ended) === 0 && num(r.started) > 0 && !LS.isTrashed(r)).sort((a, b) => num(b.started) - num(a.started))[0] || null;
  }

  // I49 / S26: what the session's recording lets the owner do for people who did not join. A cloud copy that is committed with no length (Not recorded) means nothing to share.
  async function recordingAvailable(lib, row) {
    if (!row || !(num(row.ended) > 0)) return false;
    if (row.youtube_id) return true;
    const pkg = (await lib.select('LibPackage', { session: String(row.id) }))[0];
    return !!(pkg && PS.isLive(pkg) && num(pkg.length_s) > 0);
  }
  // Didn't join, or a presenter who joined (S25/S26): the owner may share the recording with them, one click.
  const wantsShare = (i) => i.state === 'missed' || (i.state === 'joined' && i.role === 'presenter');
  async function enrich(lib, me, row, v, state) {
    if (!R.isOver(state) || !v.invites.some(wantsShare)) return v;
    const grant = me ? await accessFor(lib).grantFor(row, me) : null;
    v.recording = { available: await recordingAvailable(lib, row), canShare: !!(grant && grant.canShare), sessionId: String(row.id) };
    const have = new Set((await lib.select('LibAccess', { session: String(row.id) })).filter((a) => !isPassing(a)).map((a) => a.email));
    v.invites = v.invites.map((i) => (wantsShare(i) && have.has(R.normEmail(i.email)) ? { ...i, recordingShared: true } : i));
    return v;
  }
  async function shareRecording({ lib, me, row, inv, state, req, body }) {
    const presenterJoined = inv.state === 'joined' && inv.role === 'presenter';
    if (!R.isOver(state) && state !== 'missed' && state !== 'cancelled') return err(409, 'Only people who did not join can be sent the recording.');
    if (inv.state === 'revoked' || (inv.state === 'joined' && !presenterJoined)) return err(409, 'Only people who did not join can be sent the recording.');
    if (!(await recordingAvailable(lib, row))) return err(409, 'This session was not recorded.');
    const access = accessFor(lib, req), grant = await access.grantFor(row, me);
    if (!grant || !grant.canShare) return err(403, 'Only the host and people who can edit can share.');
    const email = R.normEmail(inv.email), mode = inv.role === 'operator' ? 'edit' : 'view';
    if ((await lib.select('LibAccess', { session: String(row.id) })).some((a) => a.email === email && !isPassing(a))) return out(200, { ok: true, shared: true });
    const r = await access.share(row, grant, email, mode);
    if (r.status !== 200) return out(r.status, r.body);
    let sent = { mail: 'failed' };
    try { sent = await deliver({ req, me, to: email, what: 'share', content: SM.mailFor({ ownerName: me.name || me.email, title: row.title || 'Untitled session', mode, link: SM.sessionLink(origin(req), row.id, (body || {}).room === true), room: (body || {}).room === true }) }); } catch (e) { console.error('share mail not sent', e && e.message ? e.message : String(e)); }
    changed(row);
    return out(200, { ok: true, shared: true, role: mode === 'edit' ? 'editor' : 'invited', delivery: SM.deliveryOf(email, sent, { from: mailFrom() }) });
  }

  const invitesOf = (lib, row) => lib.select('CrewInvite', { session: String(row.id) });
  // "Not opened yet" (planner's view of the host): the first time the named host reads the session, signed in as the host, it is stamped (LibSession.host_seen_at).
  // The write goes through the library store, so the feed moves by itself. Soft: a missing column must never break reading a session.
  async function markHostSeen(lib, row, me, state, now) {
    if (!R.hostFirstOpen(row, me, state)) return row;
    try { await lib.update('LibSession', row.id, { host_seen_at: now }); return { ...row, host_seen_at: now }; }
    catch (e) { console.error('host_seen_at not stored', e && e.message ? e.message : String(e)); return row; }
  }

  // S23: who may do what. Owner, planner and host manage; an operator invite (joined, when live) may invite moderators and presenters (I42). Everyone else: not there.
  async function sessionFor(lib, id, me, now) {
    const row = await rowOf(lib, id);
    if (gone(row)) return null;
    const state = await stateOf(row, now);
    if (R.canManage(row, me)) return { row, state, asOp: false };
    if (state !== 'scheduled' && !running(state)) return null;
    const mine = (await invitesOf(lib, row)).find((r) => R.isOperatorInvite(r, me, state));
    if (!mine) return null;
    // On a running session the seat they actually hold counts, not the invite's role: an operator invite that joined as a moderator (seats full, I21) has no right.
    if (running(state)) {
      const email = R.normEmail(me.email);
      const seat = ((await (crewForShared || crewFor)(codeOfKey(row.session_key), row.code)) || []).find((c) => c && R.normEmail(c.email) === email);
      if (!seat || seat.role !== 'operator') return null;
    }
    return { row, state, asOp: true };
  }
  const sentBy = (inv, me) => !!inv.invited_by && String(inv.invited_by) === String(me.userId);

  // I46: the invites changed: tell the session's live room, if it has one (crew stream, and a nudge to the Mac).
  const changed = (row) => { if (onInvitesChanged && row && row.session_key && num(row.started) > 0 && num(row.ended) === 0) { try { onInvitesChanged(row.session_key); } catch (_) { /* the next refresh catches it */ } } };
  function namesOf(row) {
    const n = {};
    if (num(row.started) > 0 && num(row.ended) === 0) for (const c of (crewFor(codeOfKey(row.session_key), row.code)) || []) if (c && c.userId && c.name) n[String(c.userId)] = c.name;
    if (row.owner_name) n[String(row.owner_id)] = row.owner_name;
    if (row.planner_name && row.planner_id) n[String(row.planner_id)] = row.planner_name;
    return n;
  }
  // What a person's list says about a session: the invites as the page should show them now.
  async function view(lib, row, now, { state = null, links = {} } = {}) {
    const st = state || await stateOf(row, now);
    const v = R.publicSession(row, await invitesOf(lib, row), { state: st, stateWord: lifecycle.wordOf(st), links, names: namesOf(row), earlyStartMin: st === 'scheduled' ? R.earlyStartMin(row, now) : 0 });
    return v;
  }

  // ---- mail
  // I12 / I35: who the mail comes from. 1. the inviter's own Zoho Mail: 'sent' + the address. 2. Catalyst Mail from MAIL_FROM. 3. nothing: 'needs_mail' or 'failed'.
  // `quiet`: the error's own words, which can name the address, are left out of the log (guest-mail.js).
  async function deliver({ req, me, to, content, what, quiet = false }) {
    let own = { status: 'no_scope' };
    if (inviterMail) { try { own = await inviterMail({ req, me, to, subject: content.subject, html: content.html }); } catch (_) { own = { status: 'failed' }; } }
    if (own.status === 'sent') return { mail: 'sent', mailFrom: own.from || '' };
    const from = mailFrom();
    if (from) {
      try { await mail({ req, from, to, ...content }); return { mail: 'sent', via: from }; }
      catch (e) { console.error(what + ' mail not sent', quiet ? '' : e && e.message ? e.message : String(e)); return { mail: 'failed' }; }
    }
    return { mail: own.status === 'failed' ? 'failed' : 'needs_mail' };
  }
  async function send({ req, row, inv, token, sendMail, me, room = false }) {
    const link = R.linkFor(origin(req), token) + (room ? '&room=1' : '');
    if (!sendMail) return { link, mail: 'not_set_up' };
    const r = await deliver({ req, me, to: inv.email, what: 'invite', content: R.mailFor({ ownerName: me.name || me.email, title: row.title, plannedAt: num(row.planned_at), role: inv.role, link, tz: zoneOf(req), room }) });
    return { link, ...r };
  }
  const hostMailOf = (hm) => (hm ? { hostMail: hm.mail, ...(hm.mailFrom ? { hostMailFrom: hm.mailFrom } : {}) } : {});
  // I35: the host is told. Soft like the invite mail.
  async function sendHostMail({ req, row, me, host }) {
    return deliver({ req, me, to: host.email, what: 'host', content: R.hostMailFor({ plannerName: me.name || me.email, title: row.title, plannedAt: num(row.planned_at), tz: zoneOf(req), link: origin(req).replace(/\/+$/, '') + '/app/scheduled/' }) });
  }

  // ---- schedule, edit, cancel (S13, S19, S20)
  async function openCount(lib, me, now) {
    let n = 0;
    for (const r of await lib.select('LibSession', { planner_id: String(me.userId) })) if (!LS.isTrashed(r) && lifecycle.stateOf(r, now) === 'scheduled') n++;
    return n;
  }
  async function schedule({ lib, me, body, req, now }) {
    const mode = body.mode === undefined ? 'stage' : body.mode;
    if (mode !== 'stage' && mode !== 'meeting') return err(400, 'A scheduled session is a Stage or a Meeting.');
    const at = R.cleanPlannedAt(body.plannedAt, now);
    if (at === null) return err(400, 'That date is not valid.');
    const zoomId = idOf(body.zoomMeetingId);
    // Set up twice is the same session: this person's scheduled row for that Zoom meeting and time is the answer.
    if (zoomId) {
      const same = (await lib.select('LibSession', { zoom_meeting_id: zoomId })).find((r) => String(r.planner_id) === String(me.userId) && !LS.isTrashed(r) && num(r.planned_at) === at && lifecycle.stateOf(r, now) === 'scheduled');
      if (same) return out(200, { session: await view(lib, same, now) });
    }
    if (await openCount(lib, me, now) >= R.MAX_OPEN_SESSIONS) return err(409, 'You have a lot of scheduled sessions open. Cancel one first.');
    const host = R.cleanHost(body.host, me.email);
    if (!host) return err(400, 'That does not look like an email address for the host.');
    const row = {
      code: '', session_key: '', owner_id: String(me.userId), owner_email: R.normEmail(me.email) || '', owner_name: String(me.name || '').slice(0, 80),
      title: R.cleanTitle(body.title), started: 0, ended: 0, youtube_id: '', crew: '[]', mode,
      planned_at: at, cancelled: 0, planner_id: String(me.userId), planner_email: R.normEmail(me.email) || '', planner_name: String(me.name || '').slice(0, 80),
      host_email: host.email, host_name: host.name, zoom_meeting_id: zoomId, legacy_plan: '', host_seen_at: 0, updated: now,
    };
    const r = await lib.insert('LibSession', row);
    const hm = host.email ? await sendHostMail({ req, row, me, host }) : undefined;
    return out(200, { session: await view(lib, { ...row, id: r.id }, now), ...hostMailOf(hm) });
  }
  const isPlannerOf = (row, me) => R.isPlanner(row, me) || (!row.planner_id && R.isOwner(row, me));

  async function edit({ lib, me, row, state, body, req, now }) {
    if (!isPlannerOf(row, me)) return err(403, 'Only the person who scheduled this can change it.');   // I36
    if (state !== 'scheduled') return err(409, 'Only a scheduled session that has not started can change.');   // I5, S20
    if (body.baseRev !== undefined && body.title !== undefined) {
      const c = LS.revCheck(row, body.baseRev);
      if (!c.ok) return out(409, { error: 'conflict', title: row.title || 'Untitled session', rev: c.rev });
    }
    const at = R.cleanPlannedAt(body.plannedAt === undefined ? row.planned_at : body.plannedAt, now);
    if (at === null) return err(400, 'That date is not valid.');
    const patch = { planned_at: at, updated: now };
    if (body.title !== undefined) { patch.title = R.cleanTitle(body.title); patch.rev = LS.revOf(row) + 1; }
    let host = null;
    if (body.host !== undefined) {
      host = R.cleanHost(body.host, me.email);
      if (!host) return err(400, 'That does not look like an email address for the host.');
      patch.host_email = host.email; patch.host_name = host.name;
      if (host.email !== R.normEmail(row.host_email) && num(row.host_seen_at) > 0) patch.host_seen_at = 0;   // a new host has not opened it
    }
    await lib.update('LibSession', row.id, patch);
    const next = { ...row, ...patch };
    const hm = host && host.email && host.email !== R.normEmail(row.host_email) ? await sendHostMail({ req, row: next, me, host }) : undefined;
    // S34: a new time is news to everyone; a host asked just now has the new time in that mail.
    const to = num(row.planned_at) !== at ? await audienceOf(lib, next, me, hm ? host.email : '') : [];
    if (to.length) tellAll({ lib, me, row: next, was: num(row.planned_at), to, req });
    return out(200, { session: await view(lib, next, now, { state }), ...hostMailOf(hm), ...(to.length ? { emailing: to.length } : {}) });
  }
  async function cancel({ lib, me, row, state, req, now }) {
    if (!isPlannerOf(row, me)) return err(403, 'Only the person who scheduled this can change it.');
    if (state === 'cancelled') return out(200, { ok: true });
    if (!R.canCancelState(state)) return err(409, state === 'missed' ? 'This scheduled session was missed.' : 'This session has already started.');   // S19
    await lib.update('LibSession', row.id, { cancelled: now, updated: now });
    const to = state === 'scheduled' ? await audienceOf(lib, row, me) : [];
    if (to.length) tellAll({ lib, me, row: { ...row, cancelled: now }, to, req });
    return out(200, { ok: true, ...(to.length ? { emailing: to.length } : {}) });
  }

  // S34: who hears that the session moved or is off: the host (when that is somebody else) and everyone invited, one mail each, never the person doing it.
  async function audienceOf(lib, row, me, skipHost = '') {
    const list = new Map(), host = R.normEmail(row.host_email);
    if (host && host !== skipHost) list.set(host, 'host');
    for (const i of await invitesOf(lib, row)) { const e = R.normEmail(i.email); if (e && i.state !== 'revoked' && !list.has(e)) list.set(e, i.role); }
    list.delete(R.normEmail(me.email));
    return [...list].map(([email, role]) => ({ email, role }));
  }
  // After the answer, like the early-start mails. The row is read again before each one: moved again, started or cancelled meanwhile means this news is old.
  function tellAll({ lib, me, row, was = 0, to, req }) {
    const off = num(row.cancelled) > 0, base = origin(req).replace(/\/+$/, ''), byName = me.name || me.email, tz = zoneOf(req);
    const run = (async () => {
      for (const p of to) {
        try {
          const cur = await rowOf(lib, row.id);
          if (!cur || num(cur.planned_at) !== num(row.planned_at) || num(cur.cancelled) !== num(row.cancelled) || (!off && num(cur.started) > 0)) return;
          if (!(await audienceOf(lib, cur, me)).some((x) => x.email === p.email)) continue;   // withdrawn meanwhile
          const content = off ? R.cancelledMailFor({ byName, title: row.title, plannedAt: num(row.planned_at), origin: base, tz })
            : R.movedMailFor({ byName, title: row.title, was, plannedAt: num(row.planned_at), role: p.role, link: base + '/app/sessions/#upcoming', tz });
          await deliver({ req, me, to: p.email, what: off ? 'cancelled' : 'moved', content });
        } catch (e) { console.error('change mail not sent', e && e.message ? e.message : String(e)); }
      }
    })().catch((e) => console.error('change mails not sent', e && e.message ? e.message : String(e))).finally(() => sending.delete(run));
    sending.add(run);
  }

  // ---- start (S14, S15): library.js attaches the room save to the row, then tells this hook.
  // The planner keeps Can edit (awaited: the start's answer already has it); and when the start is more than 15 minutes before the planned time, every invitee who
  // has not joined gets one "It has started early" mail with a fresh link (the old one stops, as a resend). The mails leave AFTER the start has answered (the
  // server is long-running): one slow mail never holds the Mac. The attach itself is the once-only guard: a retry finds the row started and never comes here.
  const sending = new Set();   // mail runs still going
  const idle = async () => { while (sending.size) await Promise.all([...sending]); };   // tests and the drain
  async function started({ lib, access, me, row, early = 0, req, now = clock() }) {
    try { await (access || accessFor(lib, req)).planner(row, me.userId); } catch (e) { console.error('planner not given edit', e && e.message ? e.message : String(e)); }
    changed(row);
    if (!(early > 0)) return;
    const run = sendEarly({ lib, me, row, req, now }).catch((e) => console.error('early mails not sent', e && e.message ? e.message : String(e))).finally(() => sending.delete(run));
    sending.add(run);
  }
  async function sendEarly({ lib, me, row, req, now }) {
    for (const listed of await invitesOf(lib, row)) {
      try {
        // Read again just before sending: somebody may have joined or been withdrawn while the earlier mails went.
        const inv = (await lib.select('CrewInvite', { id: String(listed.id) }))[0];
        if (!inv || inv.state === 'joined' || inv.state === 'revoked') continue;
        const token = R.newToken(randomBytes), link = R.linkFor(origin(req), token) + (await isRoom(row) ? '&room=1' : '');
        const r = await deliver({ req, me, to: inv.email, what: 'early', content: R.earlyMailFor({ starterName: me.name || me.email, title: row.title, plannedAt: num(row.planned_at), role: inv.role, link, tz: zoneOf(req) }) });
        // The old link only stops once its replacement has really left; a mail that failed leaves the invite as it was.
        // The one column holds one link, so a write that fails here is tried again: until it lands the new link does not work and the old one does.
        if (r.mail === 'sent') await noteMail(lib, inv.id, { token_hash: R.hashToken(token), mail_state: r.mail, sent_at: now });
      } catch (e) { console.error('early mail not sent', e && e.message ? e.message : String(e)); }
    }
    changed(row);
  }

  // The write after a mail has gone: a few tries, then given up and logged. The row keeps what was written before the mail.
  async function noteMail(lib, id, patch) {
    for (let i = 1; ; i++) {
      try { await lib.update('CrewInvite', id, patch); return; } catch (e) {
        if (i >= 4) { console.error('invite mail result not saved', e && e.message ? e.message : String(e)); return; }
        await new Promise((r) => setTimeout(r, 100 * i));
      }
    }
  }

  // ---- invites
  const NO_CREW = () => err(409, 'A Meeting has no crew. Share the recording with people instead.', { code: 'no_crew' });
  function closedReason(state) {
    return state === 'cancelled' ? 'This scheduled session was cancelled.' : state === 'missed' ? 'This scheduled session has expired.' : 'This session has ended.';
  }
  const isRoom = (row) => saysRoom(row.session_key);
  // The owner inviting somebody again lets them back into a room a helper removed them from (cohost.js barKey).
  async function letBack(row, asOp, r) {
    if (!asOp && onLetBack && row.session_key && r.status === 200 && r.body.invite) await onLetBack(row.session_key, { email: r.body.invite.email });
    return r;
  }
  async function invite({ lib, me, row, state, body, req, now, asOp = false }) {
    if (state !== 'scheduled' && !running(state)) return err(409, closedReason(state), { code: 'missed' });
    if (row.mode === 'meeting') return NO_CREW();   // S27
    const email = R.normEmail(body.email);
    if (!email) return err(400, 'That does not look like an email address.');
    const role = body.role === undefined ? 'moderator' : body.role;
    if (!R.isRole(role)) return err(400, 'bad role');
    if (asOp && role === 'operator') return err(403, "Only the session's owner can invite operators.");   // I42
    const rows = await invitesOf(lib, row);
    const have = rows.find((r) => r.email === email && r.state !== 'revoked');
    if (asOp && have && !sentBy(have, me)) return err(409, 'That person is already invited.');   // I42: an operator never rewrites someone else's invite
    if (!have && rows.filter((r) => r.state !== 'revoked').length >= R.MAX_INVITES) return err(409, 'That is a lot of people for one session.');
    const token = R.newToken(randomBytes), sendMail = body.send !== false;
    // The row, with the new link's hash, is written BEFORE the mail: a write that fails sends nothing, so no mail carries a dead link.
    const patch = { role, token_hash: R.hashToken(token), mail_state: sendMail ? 'sending' : 'not_set_up' };
    let inv;
    if (have) { await lib.update('CrewInvite', have.id, patch); inv = { ...have, ...patch }; }   // I8: a new link, the old one stops
    else {
      inv = { session: String(row.id), email, ...patch, state: 'pending', invited_by: String(me.userId), sent_at: 0, joined_at: 0, created: now };
      inv.id = (await lib.insert('CrewInvite', inv)).id;
    }
    const sent = await send({ req, row, inv: { email, role }, token, sendMail, me, room: body.room === true || await isRoom(row) });
    if (sendMail) {
      const result = { mail_state: sent.mail, ...(sent.mail === 'sent' ? { sent_at: now } : {}) };
      await noteMail(lib, inv.id, result);
      inv = { ...inv, ...result };
    }
    changed(row);
    return out(200, { invite: R.publicInvite(inv, { link: sent.link, mailFrom: sent.mailFrom, by: namesOf(row)[String(inv.invited_by)] || '' }) });
  }
  async function resend({ lib, me, row, state, inv, req, now, body }) {
    if (inv.state === 'revoked') return err(409, 'That invite was withdrawn.');
    if (state !== 'scheduled' && !running(state)) return err(409, state === 'cancelled' ? 'This scheduled session was cancelled.' : state === 'missed' ? 'This scheduled session has expired.' : 'This session is over, so that invite can no longer be used.', { code: 'missed' });   // I49
    const wait = R.resendWait(inv, now);   // I45
    if (wait > 0) return err(429, 'Sent a moment ago. You can send it again in ' + (wait === 1 ? '1 second.' : wait + ' seconds.'), { retryAfter: wait });
    const token = R.newToken(randomBytes);
    const patch = { token_hash: R.hashToken(token), mail_state: 'sending', ...(inv.state === 'expired' ? { state: 'pending' } : {}) };
    await lib.update('CrewInvite', inv.id, patch);   // before the mail, as in invite()
    const sent = await send({ req, row, inv, token, sendMail: true, me, room: (!!body && body.room === true) || await isRoom(row) });
    const result = { mail_state: sent.mail, ...(sent.mail === 'sent' ? { sent_at: now } : {}) };
    await noteMail(lib, inv.id, result);
    changed(row);
    return out(200, { invite: R.publicInvite({ ...inv, ...patch, ...result }, { link: sent.link, mailFrom: sent.mailFrom, by: namesOf(row)[String(inv.invited_by)] || '' }) });
  }
  async function invitesView({ lib, me, found, now }) {
    let { row } = found; const { state, asOp } = found;
    row = await markHostSeen(lib, row, me, state, now);
    const rows = await invitesOf(lib, row);
    const full = await view(lib, row, now, { state });
    await enrich(lib, asOp ? null : me, row, full, state);
    let invites = full.invites;
    // I46: one list for everyone who may see it: an operator sees every invite too (never a link), and `mine` says which ones they may resend or revoke (I42).
    if (asOp) invites = invites.map((i) => ({ ...i, mine: sentBy(rows.find((r) => String(r.id) === i.id) || {}, me) }));
    const canInvite = row.mode === 'meeting' || !(state === 'scheduled' || running(state)) ? [] : asOp ? ['moderator', 'presenter'] : ['operator', 'moderator', 'presenter'];
    const { invites: _drop, recording, ...session } = full;
    return out(200, { session, invites, canInvite, ...(recording ? { recording } : {}) });
  }

  // ---- One Upcoming (S28): scheduled rows that are mine (owner or planner), that name me Host, or that I am invited to; a scheduled session that started shows as Live now.
  const shownState = (st) => st === 'scheduled' || st === 'live';
  async function upcomingFor({ lib, me, now }) {
    const email = R.normEmail(me.email);
    const byId = new Map();
    const add = (rows) => { for (const r of rows) if (!byId.has(String(r.id))) byId.set(String(r.id), r); };
    add(await lib.select('LibSession', { owner_id: String(me.userId) }));
    add(await lib.select('LibSession', { planner_id: String(me.userId) }));
    if (email) add(await lib.select('LibSession', { host_email: email }));
    const sessions = [], hosting = [];
    for (const r of byId.values()) {
      if (LS.isTrashed(r) || !(num(r.planned_at) > 0)) continue;
      const st = await stateOf(r, now);
      if (!shownState(st)) continue;
      const seen = await markHostSeen(lib, r, me, st, now);
      const v = await view(lib, seen, now, { state: st });
      await enrich(lib, me, seen, v, st);
      if (R.isOwner(r, me) || R.isPlanner(r, me)) sessions.push(v);
      else hosting.push({ id: v.id, title: v.title, plannedAt: v.plannedAt, state: v.state, stateWord: v.stateWord, mode: v.mode, ownerName: r.planner_name || r.owner_name || '', invites: v.invites, canStart: st === 'scheduled', ...(v.zoomMeetingId ? { zoomMeetingId: v.zoomMeetingId } : {}), ...(v.earlyStartMin ? { earlyStartMin: v.earlyStartMin } : {}) });
    }
    sessions.sort((a, b) => a.plannedAt - b.plannedAt);
    hosting.sort((a, b) => a.plannedAt - b.plannedAt);
    return { sessions: sessions.slice(0, 100), hosting: hosting.slice(0, 50), invitedTo: await invitedTo({ lib, me, now }) };
  }
  // I32: the sessions somebody else made that this account is invited to: still to come or live. `id` is the invite's, for POST /api/invites/<id>/join.
  // S3: an unscheduled session is listed only while it is live (`unscheduled: true`, `plannedAt` = when it started), never before and never after.
  async function invitedTo({ lib, me, now }) {
    const email = R.normEmail(me.email);
    if (!email) return [];
    const found = [];
    for (const inv of await lib.select('CrewInvite', { email })) {
      if (inv.state === 'revoked') continue;
      const row = await rowOf(lib, inv.session);
      if (gone(row) || R.isOwner(row, me) || R.isPlanner(row, me)) continue;
      const adhoc = !(num(row.planned_at) > 0);
      const st = await stateOf(row, now);
      if (!(adhoc ? st === 'live' : shownState(st))) continue;
      found.push({ id: String(inv.id), session: String(row.id), title: row.title, plannedAt: adhoc ? num(row.started) : num(row.planned_at), ...(adhoc ? { unscheduled: true } : {}), ownerName: row.planner_name || row.owner_name || '', role: inv.role, state: st, stateWord: lifecycle.wordOf(st), inviteState: inv.state === 'joined' ? 'joined' : 'pending', ...(st === 'live' && await isRoom(row) ? { room: true } : {}), ...(row.zoom_meeting_id ? { zoomMeetingId: String(row.zoom_meeting_id) } : {}) });
    }
    return found.sort((a, b) => a.plannedAt - b.plannedAt).slice(0, 50);
  }

  // ---- the one way in (I17 to I23), for the link's token and for the signed-in person's own invite id.
  async function admit({ lib, inv, row, me, headers, now, store, req, saidRoom = false }) {
    if (!(me.deviceId || fromOurPage(headers))) return err(403, 'forbidden');
    const state = await stateOf(row, now);
    const live = R.stateFor(state, inv) === 'live';
    // The knock offer in a wrong-email answer is for presenter invites only, and only while the presenter room is open (crew-signin-only.md).
    const d = R.joinDecision({ sessionState: state, invite: inv, user: me, knockCode: live && inv.role === 'presenter' ? await presenterCodeOfKey(row.session_key) : '' });
    if (!d.ok) {
      if (d.body.state !== 'ended') return out(d.status, d.body);
      // I49: the session is over. Say who to ask, and link the recording when the owner shared it with this signed-in email.
      let link = '';
      try {
        const email = R.normEmail(me.email);
        if (email && (await lib.select('LibAccess', { session: String(row.id), email })).some((a) => !isPassing(a))) link = SM.sessionLink(origin(req), row.id);
      } catch (_) { /* no link: the page says who to ask */ }
      return out(d.status, { ...d.body, ownerName: row.owner_name || '', ...(link ? { recordingLink: link } : {}), ...joinedWords(saidRoom, inv) });
    }
    if (await hostUpdateRequired(store, row.session_key)) return out(409, { error: 'host_update_required', message: "The host's Greenroom app needs updating before this session can run." });
    if (inv.role === 'presenter') {   // not crew: into the stage's presenter room like an allowed knock, no seat in the crew room, and no recording access (S25)
      if (!joinPresenter) return err(404, 'not found');
      const p = await joinPresenter({ key: row.session_key, user: me, now });
      if (!p.ok) return err(p.status, p.error, { state: 'live' });
      if (inv.state !== 'joined') { await lib.update('CrewInvite', inv.id, { state: 'joined', joined_at: now }); changed(row); }   // I23
      return out(200, { code: p.code, presenterCode: p.presenterCode, presenterToken: p.presenterToken, mode: p.mode, slot: p.slot, role: 'presenter', path: '/present/', invite: String(inv.id), session: String(row.id), signedIn: true, needsSignIn: false });
    }
    if (!joinInvited) return err(404, 'not found');
    const r = await joinInvited({ key: row.session_key, user: me, role: inv.role, now });
    if (!r.ok) return err(r.status, r.error, { state: 'live' });
    if (inv.state !== 'joined') { await lib.update('CrewInvite', inv.id, { state: 'joined', joined_at: now }); changed(row); }   // I23
    // S24: crew access at once (the room's own hook says the same, once; this is the same write, never twice).
    try { await accessFor(lib, req).crewJoined(row, me, r.keeps || r.role || inv.role); } catch (e) { console.error('crew access not written', e && e.message ? e.message : String(e)); }
    const { ok, keeps, ...answer } = r;
    return out(200, { ...answer, invite: String(inv.id), session: String(row.id) });   // the invite's own id: the page joins again through it after a server restart
  }

  // The web console for people who are not the owner (S33): an invited operator, or the planner once someone else runs the session. Both go through an invite,
  // so the 2-operator cap, the host's Remove (I33) and rejoining after a restart work as for any crew member. The planner's invite is made the first time.
  async function consoleInvite({ lib, row, me, make = false, now }) {
    const email = R.normEmail(me && me.email);
    if (!email || R.isOwner(row, me)) return null;
    const own = (await invitesOf(lib, row)).filter((i) => R.normEmail(i.email) === email && i.role !== 'presenter');
    const inv = own.find((i) => i.state !== 'revoked') || own.find(R.wasRemoved);
    if (inv) return inv;
    if (!R.isPlanner(row, me)) return null;
    const mine = { session: String(row.id), email, role: 'operator', token_hash: R.hashToken(R.newToken(randomBytes)), mail_state: 'not_set_up', state: 'pending', invited_by: String(me.userId), sent_at: 0, joined_at: 0, created: now || 0 };
    if (make) { mine.id = (await lib.insert('CrewInvite', mine)).id; changed(row); }
    return mine;
  }
  async function canConsole({ lib, row, me }) {
    const i = await consoleInvite({ lib, row, me });
    return !!i && i.role === 'operator' && i.state !== 'revoked';
  }
  // null: this person has no way in here (the library answers).
  async function crewConsole({ lib, row, me, headers, now, store, req }) {
    const inv = await consoleInvite({ lib, row, me, make: true, now });
    return inv ? await admit({ lib, inv, row, me, headers, now, store, req }) : null;
  }

  // ---- routes
  async function libraryRoutes({ method, parts, req, headers, body, now }) {
    const first = parts[0];
    const isSchedule = first === 'schedule' && parts.length === 1;
    const hasId = R.ID_RE.test(String(first));
    const sub = parts[1];
    const patchEdit = hasId && parts.length === 1 && method === 'PATCH' && (body.plannedAt !== undefined || body.host !== undefined);
    const mine = isSchedule || patchEdit || (hasId && parts.length >= 2 && (sub === 'cancel' || sub === 'invites'));
    if (!mine) return null;
    const me = await auth.userFor(req);
    if (!me) return err(401, 'Sign in first.');
    const lib = libFor(req);
    if (method !== 'GET' && !(me.deviceId || fromOurPage(headers))) return err(403, 'forbidden');   // I7
    if (isSchedule) return method === 'POST' ? await schedule({ lib, me, body, req, now }) : err(405, 'method not allowed');
    const found = await sessionFor(lib, first, me, now);
    if (!found) return err(404, 'not found');   // S23: a stranger is told nothing
    const { row, state, asOp } = found;
    if (patchEdit) return asOp ? err(404, 'not found') : await edit({ lib, me, row, state, body, req, now });
    if (asOp && sub !== 'invites') return err(404, 'not found');   // I42: an operator sees the session's invites, nothing else
    if (sub === 'cancel' && parts.length === 2) return method === 'POST' ? await cancel({ lib, me, row, state, req, now }) : err(405, 'method not allowed');
    if (sub !== 'invites') return err(404, 'not found');
    if (parts.length === 2) {
      if (method === 'GET') return await invitesView({ lib, me, found, now });
      if (method === 'POST') return await letBack(row, asOp, await invite({ lib, me, row, state, body, req, now, asOp }));
      return err(405, 'method not allowed');
    }
    if (method !== 'POST') return err(405, 'method not allowed');
    const inv = (await invitesOf(lib, row)).find((r) => String(r.id) === String(parts[2]));
    if (!inv) return err(404, 'not found');
    if (asOp && !sentBy(inv, me)) return err(403, 'You can only change invites you sent.');   // I42
    if (parts[3] === 'resend' && parts.length === 4) return await letBack(row, asOp, await resend({ lib, me, row, state, inv, req, now, body }));
    if (parts[3] === 'share-recording' && parts.length === 4) return asOp ? err(404, 'not found') : await shareRecording({ lib, me, row, inv, state, req, body });   // I49, S26
    // Crew who joined in the meantime have access: withdrawing the invite would only look like removing them.
    if (parts[3] === 'revoke' && parts.length === 4 && inv.state === 'joined' && inv.role !== 'presenter') return err(409, 'They have already joined. Remove them from the crew instead.');
    if (parts[3] === 'revoke' && parts.length === 4) { await lib.update('CrewInvite', inv.id, { state: 'revoked' }); changed(row); return out(200, { ok: true }); }   // I11
    return err(404, 'not found');
  }
  async function invitedJoin({ parts, method, req, headers, now, store }) {
    if (!(parts.length === 2 && parts[1] === 'join')) return err(404, 'not found');
    if (method !== 'POST') return err(405, 'method not allowed');
    const me = await auth.userFor(req);
    if (!me) return err(401, 'Sign in first.');
    const lib = libFor(req);
    const inv = R.ID_RE.test(parts[0]) ? (await lib.select('CrewInvite', { id: parts[0] }))[0] : null;
    const row = inv ? await rowOf(lib, inv.session) : null;
    if (!inv || gone(row) || R.normEmail(inv.email) !== R.normEmail(me.email)) return err(404, 'not found');   // only the invited account sees it is there
    return await admit({ lib, inv, row, me, headers, now, store, req });
  }
  // A closed room's page tells somebody who had joined so. Only a room's page asks (nothing is stored that says a closed session was one).
  const joinedWords = (saidRoom, inv) => (saidRoom && inv.state === 'joined' ? { joined: true } : {});
  async function linkRoutes({ method, parts, req, headers, ip, limits, now, store, query = {}, body = {} }) {
    const token = parts[0];
    const isJoin = parts.length === 2 && parts[1] === 'join';
    if (!(parts.length === 1 || isJoin)) return err(404, 'not found');
    if (isJoin ? method !== 'POST' : method !== 'GET') return err(405, 'method not allowed');
    if (limits && (!limits.allow(isJoin ? 'join' : 'link', ip, now) || limits.blocked(ip, now))) return err(429, 'Slow down a little, then try again.');   // I25
    const lib = libFor(req);
    const inv = R.isToken(token) ? (await lib.select('CrewInvite', { token_hash: R.hashToken(token) }))[0] : null;
    const row = inv ? await rowOf(lib, inv.session) : null;
    if (!inv || gone(row)) { if (limits) limits.miss(ip, now); return err(404, 'This invite link does not work. Ask the host for a new one.'); }
    if (!isJoin) {
      const state = R.stateFor(await stateOf(row, now), inv);
      return out(200, { state, title: row.title, plannedAt: num(row.planned_at), ownerName: row.planner_name || row.owner_name || '', role: inv.role, emailHint: R.emailHint(inv.email), ...(state === 'ended' ? joinedWords(query.room === '1', inv) : {}) });
    }
    const me = await auth.userFor(req);
    if (!me) return err(401, 'Sign in first.');
    return await admit({ lib, inv, row, me, headers, now, store, req, saidRoom: body.room === true });
  }

  async function handle({ method, path, req, headers = (req && req.headers) || {}, query = {}, body = {}, store = null, ip = 'unknown', limits = null, now = clock() }) {
    const p = String(path || '');
    const lm = /^\/api\/library\/sessions\/(.+?)\/?$/.exec(p);
    const im = /^\/api\/invites\/(.+?)\/?$/.exec(p);
    const km = /^\/api\/invite\/(.+?)\/?$/.exec(p);
    if (!lm && !im && !km) return null;
    const b = body && typeof body === 'object' ? body : {};
    try {
      if (lm) return await libraryRoutes({ method, parts: lm[1].split('/').filter(Boolean), req, headers, body: b, now });
      if (im) return await invitedJoin({ parts: im[1].split('/').filter(Boolean), method, req, headers, now, store });
      return await linkRoutes({ method, parts: km[1].split('/').filter(Boolean), req, headers, ip, limits, now, store, query, body: b });
    } catch (e) {
      console.error('sessions error', e && e.message ? e.message : String(e));
      return err(503, 'That did not work. Try again.');
    }
  }

  // I33: the host removed a signed-in crew member from the room. Their invite (on the room's open session, same email) becomes `revoked` and marked removed,
  // so neither the link nor the invited-join door lets them back. The host can invite again: that makes a new invite.
  // The access they got by joining goes too (AC5). A row made by joining is one they "invited" themselves to (crewJoined); anything given by sharing,
  // by End session, by scheduling or of unknown origin stays. Tried twice: nothing else comes back to do it.
  async function onRemoved({ lib, key, user, req = null, now = clock() }) {
    const email = R.normEmail(user && user.email);
    if (!key || !email || !lib) return 0;
    const row = await openRowOf(lib, key);
    if (!row) return 0;
    const uid = String((user && (user.userId || user.id)) || '');
    let ended = false;
    if (uid && email !== R.normEmail(row.planner_email)) {
      for (let tries = 0; tries < 2; tries++) {
        try {
          const was = (await lib.select('LibAccess', { session: String(row.id), email }))[0];
          if (was && (was.role === 'editor' || was.role === 'crew' || isPassing(was)) && String(was.invited_by) === uid) { await accessFor(lib, req).revoke(row, email, { by: row.owner_id }); ended = true; }
          break;
        } catch (e) { console.error('crew access not removed', e && e.message ? e.message : String(e)); }
      }
    }
    let n = 0;
    for (const i of await invitesOf(lib, row)) {
      if (i.email === email && i.state === 'joined') { await lib.update('CrewInvite', i.id, { state: 'revoked', mail_state: 'removed' }); n++; }
    }
    if (n || ended) changed(row);
    return n || (ended ? 1 : 0);
  }
  // The hook the room calls once per signed-in crew person (cohost.js onCrewJoined): the open row gets their access row at once (S24; presenters never, S25).
  async function crewJoined({ lib, key, email, userId, role }) {
    const row = await openRowOf(lib, key);
    if (!row) return '';
    return accessFor(lib).crewJoined(row, { email, userId }, role);
  }

  // A plain notice from Greenroom's own address (the fixed sender), for the other web flows that must tell someone (packages.js: the owner's WorkDrive needs reconnecting).
  async function sendPlain({ req, to, subject, text, html }) {
    const from = mailFrom();
    if (!from) throw new Error('no fixed sender');
    await mail({ req, from, to, subject, text, html });
  }
  return { handle, canConsole, crewConsole, started, idle, onRemoved, crewJoined, openRowOf, deliver, sendPlain, upcomingFor, invitedTo, view, stateOf };
}

module.exports = { makeSessions, originOf };
