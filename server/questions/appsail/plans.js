'use strict';
// Crew invites and planned sessions (docs/specs/crew-invites.md I1 to I30). The routes, over the Data Store tables CrewPlan and CrewInvite (libstore.js keeps their
// rows in memory until the tables exist). The decisions are in plans-rules.js; this file reads, writes and answers.
//   Owner (the web cookie with X-Greenroom, or the Mac's device token; same gate as the library):
//   POST /api/plans {title, plannedAt}                         -> {plan}
//   POST /api/plans {title, live:{code}}  + X-Host-Key          -> {plan}   a plan bound to the live room at once (I27)
//   (I34 to I37: a plan has a Host; `host:{email,name}|null` on the planner's plans, `hosting:[{id,title,plannedAt,state,ownerName,invites,canStart}]` for plans that name me)
//   GET  /api/plans[?upcoming=1]                               -> {plans:[{id, title, plannedAt, state, sessionCode?, invites:[{id, email, role, state, mail, link?}]}], invitedTo:[{id, title, plannedAt, ownerName, role, state, inviteState}]}
//   POST /api/plans/<id>/rename {title, plannedAt} | /cancel | /start {code} + X-Host-Key (I26)
//   POST /api/plans/<id>/invites {email, role, send}           -> {invite:{id, email, role, state, mail, link}}   the link is in this answer only (I9)
//   POST /api/plans/<id>/invites/<iid>/resend                  -> {invite (new link)}   the old link stops (I10)
//   POST /api/plans/<id>/invites/<iid>/revoke                  -> {ok}
//   POST /api/plans/invited/<inviteId>/join   (signed in; the invited account only)  -> the same answer as the link's join (I32)
//   Anyone with the link:
//   GET  /api/invite/<token>                                   -> {state, title, plannedAt, ownerName, role, emailHint}   no sign-in (I14)
//   POST /api/invite/<token>/join   (signed in)                -> crew: {code, id, cohostToken, role, invite, signedIn, needsSignIn, notice?}  |  presenter: {code, presenterCode, presenterToken, mode, slot, role:'presenter', path:'/present/', invite, signedIn, needsSignIn}
//                                                                 | 403 wrong_email {emailHint, knockCode?, knockPath?: '/present/' (presenter invites only, room open)} | 409 {state}   (I17 to I24; crew-signin-only.md)
//   endBound({lib, me, key, now})   End session: the live plans bound to that room end (I29); library.js calls it. {server:true} (no `me`): the server ended a lost session (10 min), every live plan bound to it ends.
// makePlans({ auth, libFor, joinInvited, codeOfKey, mail, mailFrom, origin, clock, randomBytes })
//   joinInvited({key, user, role, now})  cohost.joinInvited;   codeOfKey(key) cohost.codeOfKey
//   joinPresenter({key, user, now})  stage.admitInvited (role presenter);   presenterCodeOfKey(key) stage.codeOfKey
//   mail({req, from, to, subject, text, html}) throws when it could not send (Catalyst Mail by default);   mailFrom() -> the sender address or ''
const crypto = require('node:crypto');
const R = require('./plans-rules');
const ML = require('./mail-layout');
const { fromOurPage } = require('./auth');
const { sameHash } = require('./sealing');
const { sessionKey } = require('./ledger-rules');
const { findTeamSession } = require('./team');
const { makeLifecycle } = require('./lifecycle');
const { makeSessionAccess, normEmail: accessEmail } = require('./session-access');
const SM = require('./share-mail');
const PS = require('./package-state');

const out = (status, body) => ({ status, body });
const err = (status, error, extra = {}) => out(status, { error, ...extra });
const num = (v) => Number(v) || 0;
const hashKey = (k) => crypto.createHash('sha256').update(String(k)).digest('hex');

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
function makePlans({ hostUpdateRequired = async () => false, auth, libFor, joinInvited = null, crewFor = () => [], crewForShared = null, codeOfKey = () => '', joinPresenter = null, presenterCodeOfKey = () => '', mail = catalystMail, inviterMail = null, onInvitesChanged = null, mailFrom = () => process.env.MAIL_FROM || '', origin = originOf, clock = Date.now, randomBytes = crypto.randomBytes, lifecycle = makeLifecycle({ clock }), accessFor = (lib) => makeSessionAccess({ lib }) }) {
  const live = (p) => p.state === 'live';
  // One-truth rule 1 (D2): a plan bound to a session reports the bound row's status, so a plan stored `live` whose row is not live reads `ended` or `notEnded`
  // here, at once, without waiting for any sweep. `settle` gives the plan the state a client draws; `effective` is the same for code that only needs the state.
  async function effective(lib, plan, now) {
    if (plan.state !== 'live' || !plan.session_key) return lifecycle.planOf(plan, null, now);
    if (lifecycle.prime) await lifecycle.prime([plan.session_key]);
    return lifecycle.planOf(plan, lifecycle.boundRow(await lib.select('LibSession', { session_key: plan.session_key })), now);
  }
  async function settle(lib, plan, v, now) {
    const e = await effective(lib, plan, now);
    if (e.state !== plan.state) { v.state = e.state; v.stateWord = e.stateWord; }
    if (R.isDeadPlan(e.state, false)) v.invites = R.markMissed(v.invites);   // I49
    return v;
  }

  // I49: what the session's recording lets the owner do for people who did not join. `recording`: {available, canShare} on the plan, and `recordingShared` on a
  // missed invite whose email already has access to the saved session. The bound row is the newest library row of the plan's room; no row, not ended, or a cloud
  // copy that is committed with no length (Not recorded) means nothing to share.
  async function boundSession(lib, plan) {
    if (!plan.session_key) return null;
    return lifecycle.boundRow(await lib.select('LibSession', { session_key: plan.session_key }));
  }
  async function recordingAvailable(lib, row) {
    if (!row || !(num(row.ended) > 0)) return false;
    if (row.youtube_id) return true;
    // Only a committed cloud copy with a length is a recording: no copy yet (still uploading, or never recorded) hides Share recording until one lands.
    const pkg = (await lib.select('LibPackage', { session: String(row.id) }))[0];
    return !!(pkg && PS.isLive(pkg) && num(pkg.length_s) > 0);
  }
  async function enrich(lib, me, plan, v, now) {
    if (!v.invites.some((i) => i.state === 'missed')) return v;
    const row = await boundSession(lib, plan);
    if (!row) return v;
    const grant = me ? await accessFor(lib).grantFor(row, me) : null;
    v.recording = { available: await recordingAvailable(lib, row), canShare: !!(grant && grant.canShare), sessionId: String(row.id) };
    const have = new Set((await lib.select('LibAccess', { session: String(row.id) })).map((a) => a.email));
    v.invites = v.invites.map((i) => (i.state === 'missed' && have.has(R.normEmail(i.email)) ? { ...i, recordingShared: true } : i));
    return v;
  }
  // The recording lives with the saved session: the owner picks who gets it, one click, never automatically. Operator invites get Can edit, everyone else Can view.
  async function shareRecording({ lib, me, plan, row, req, now }) {
    const state = (await effective(lib, plan, now)).state;
    const expired = plan.state === 'planned' && now > R.expiresAt(plan);
    if (!R.isDeadPlan(state, expired) || row.state === 'joined' || row.state === 'revoked') return err(409, 'Only people who did not join can be sent the recording.');
    const session = await boundSession(lib, plan);
    if (!session || !(await recordingAvailable(lib, session))) return err(409, 'This session was not recorded.');
    const access = accessFor(lib, req), grant = session ? await access.grantFor(session, me) : null;
    if (!grant || !grant.canShare) return err(403, 'Only the host and people who can edit can share.');
    const email = R.normEmail(row.email), mode = row.role === 'operator' ? 'edit' : 'view';
    const had = (await lib.select('LibAccess', { session: String(session.id) })).some((a) => a.email === email);
    if (had) return out(200, { ok: true, shared: true });
    const r = await access.share(session, grant, email, mode);
    if (r.status !== 200) return out(r.status, r.body);
    let sent = { mail: 'failed' };
    try { sent = await deliver({ req, me, to: email, what: 'share', content: SM.mailFor({ ownerName: me.name || me.email, title: session.title || plan.title || 'Untitled session', mode, link: SM.sessionLink(origin(req), session.id) }) }); } catch (e) { console.error('share mail not sent', e && e.message ? e.message : String(e)); }
    changed(plan);
    return out(200, { ok: true, shared: true, role: mode === 'edit' ? 'editor' : 'invited', delivery: SM.deliveryOf(email, sent, { from: mailFrom() }) });
  }

  // I36: the plan for its planner or its host (the host sees it and may start it, invite, resend and revoke; only the planner edits and cancels).
  async function planFor(lib, id, me) {
    if (!R.ID_RE.test(String(id))) return null;
    const p = (await lib.select('CrewPlan', { id }))[0];
    return p && (R.isPlanner(p, me) || R.isHost(p, me)) ? p : null;
  }
  const invitesOf = (lib, plan) => lib.select('CrewInvite', { plan: String(plan.id) });
  // "Not opened yet" (planner's view of the host): the first time the named host reads the plan, signed in as the host, it is stamped (CrewPlan.host_seen_at). The write goes
  // through the library store, so the `plans` change feed moves by itself and the planner's screens update. Soft: a missing column must never break reading a plan.
  async function markHostSeen(lib, plan, me, now) {
    if (!R.hostFirstOpen(plan, me)) return plan;
    try { await lib.update('CrewPlan', plan.id, { host_seen_at: now }); return { ...plan, host_seen_at: now }; }
    catch (e) { console.error('host_seen_at not stored', e && e.message ? e.message : String(e)); return plan; }
  }

  // I42: an OPERATOR of a planned or live plan (a not-withdrawn operator invite for their email; on a live plan it must have joined) may invite moderators and
  // presenters, and resend or revoke the invites they sent. Everything else on the plan stays the planner's and the host's (404 for them).
  async function operatorPlanFor(lib, id, me, now) {
    if (!R.ID_RE.test(String(id))) return null;
    const p = (await lib.select('CrewPlan', { id }))[0];
    if (!p || !(p.state === 'planned' || p.state === 'live')) return null;
    if (p.state === 'planned' && now > R.expiresAt(p)) return null;
    const mine = (await invitesOf(lib, p)).find((r) => R.isOperatorInvite(r, me, p));
    if (!mine) return null;
    // On a live plan the seat they actually hold counts, not the invite's role: an operator invite that joined as a moderator (seats full, I21) has no right.
    if (p.state === 'live') {
      const email = R.normEmail(me.email);
      const seat = ((await (crewForShared || crewFor)(codeOfKey(p.session_key), p.session_code)) || []).find((c) => c && R.normEmail(c.email) === email);
      if (!seat || seat.role !== 'operator') return null;
    }
    return p;
  }
  const sentBy = (row, me) => !!row.invited_by && String(row.invited_by) === String(me.userId);

  // I46: the invites changed (made, sent again, withdrawn, joined): tell the plan's live room, if it has one (crew stream, and a nudge to the Mac).
  const changed = (plan) => { if (onInvitesChanged && plan && plan.session_key && live(plan)) { try { onInvitesChanged(plan.session_key); } catch (_) { /* a missed nudge is caught by the next refresh */ } } };
  // I46: who sent an invite, by user id: the planner, the host, and whoever sits in the room's crew list.
  function namesOf(plan) {
    const n = {};
    for (const c of (live(plan) ? crewFor(codeOfKey(plan.session_key), plan.session_code) : []) || []) if (c && c.userId && c.name) n[String(c.userId)] = c.name;
    if (plan.owner_name) n[String(plan.owner_id)] = plan.owner_name;
    return n;
  }

  // What an owner's list says about a plan: the invites as the page should show them now (an expired one says so, I15).
  function view(plan, invites, now, links = {}) {
    const p = R.publicPlan(plan, invites.filter((i) => i.state !== 'revoked'), links, namesOf(plan));
    const expired = plan.state === 'planned' && now > R.expiresAt(plan);
    p.stateWord = lifecycle.planOf(plan, null, now, expired).stateWord;
    p.invitedCount = invites.length;   // every invite the plan has had, withdrawn ones too (the page never says "Nobody was invited" over them)
    if (expired) p.expired = true;
    if (R.isDeadPlan(plan.state, expired)) p.invites = R.markMissed(p.invites);   // I49
    return p;
  }

  async function ownerOpenCount(lib, me) {
    const rows = await lib.select('CrewPlan', { owner_id: me.userId });
    return rows.filter((r) => r.state === 'planned' || r.state === 'live').length;
  }

  // The live room a host key proves (the same proof as a library save); null when it does not.
  async function roomFor({ store, code, headers }) {
    const c = typeof code === 'string' ? code.replace(/[\s-]/g, '') : '';
    if (!/^[0-9]{6}$/.test(c) || !store) return null;   // (a session with no key is no room)
    const key = headers['x-host-key'];
    if (typeof key !== 'string' || !key) return null;
    let session = await store.getSession(c);
    if (!session) session = await findTeamSession(store, c);
    if (!session || !sameHash(hashKey(key), session.host_key_hash)) return null;
    const k = sessionKey(session);
    return k ? { code: c, key: k } : null;
  }

  async function create({ lib, me, body, headers, store, req, now }) {
    if (await ownerOpenCount(lib, me) >= R.MAX_OPEN_PLANS) return err(409, 'You have a lot of scheduled sessions open. Cancel one first.');
    const base = { owner_id: String(me.userId), owner_email: R.normEmail(me.email) || '', owner_name: String(me.name || '').slice(0, 80), title: R.cleanTitle(body.title), created: now, updated: now, started: 0, ended: 0, session_code: '', session_key: '' };
    if (body.live !== undefined && body.live !== null) {
      const room = await roomFor({ store, code: body.live && body.live.code, headers });
      if (!room) return err(403, 'forbidden');
      // One plan per live room (I27): the owner's plan already bound to it is the answer.
      const have = (await lib.select('CrewPlan', { session_key: room.key })).find((p) => live(p) && String(p.owner_id) === String(me.userId));
      if (have) return out(200, { plan: view(have, await invitesOf(lib, have), now) });
      const plan = { ...base, planned_at: now, state: 'live', session_code: room.code, session_key: room.key, started: now, host_email: '', host_name: '', started_by: String(me.userId) };
      const r = await lib.insert('CrewPlan', plan);
      return out(200, { plan: view({ ...plan, id: r.id }, [], now) });
    }
    const at = R.cleanPlannedAt(body.plannedAt, now);
    if (at === null) return err(400, 'That date is not valid.');
    const host = R.cleanHost(body.host, me.email);
    if (!host) return err(400, 'That does not look like an email address for the host.');
    const plan = { ...base, planned_at: at, state: 'planned', host_email: host.email, host_name: host.name, started_by: '' };
    const r = await lib.insert('CrewPlan', plan);
    const hm = host.email ? await sendHostMail({ req, plan, me, host }) : undefined;
    return out(200, { plan: view({ ...plan, id: r.id }, [], now), ...hostMailOf(hm) });
  }

  async function list({ lib, me, query, now }) {
    let rows = await lib.select('CrewPlan', { owner_id: me.userId });
    const eff = new Map();   // id -> the state a client draws (D2: from the bound row, not the stored word)
    for (const p of rows) eff.set(String(p.id), await effective(lib, p, now));
    if (query.upcoming === '1') rows = rows.filter((p) => eff.get(String(p.id)).state === 'live' || (p.state === 'planned' && now <= R.expiresAt(p)));   // I6
    rows.sort((a, b) => num(b.planned_at) - num(a.planned_at));
    const plans = [];
    for (const p of rows.slice(0, 100)) plans.push(await enrich(lib, me, p, await settle(lib, p, view(p, await invitesOf(lib, p), now), now), now));
    return out(200, { plans, invitedTo: await invitedTo({ lib, me, now }), hosting: await hosting({ lib, me, now }) });
  }
  // The same three lists, for One Upcoming (upcoming.js): mine still to come or live, ones that name me Host, ones I am invited to.
  async function upcomingFor({ lib, me, now }) { return (await list({ lib, me, query: { upcoming: '1' }, now })).body; }

  // I32: the plans somebody else made that this account is invited to (its email is on a live invite): still to come or live. `id` is the invite's, for
  // POST /api/plans/invited/<id>/join (the signed-in person's own door in, since the link's token is not kept).
  async function invitedTo({ lib, me, now }) {
    const email = R.normEmail(me.email);
    if (!email) return [];
    const found = [];
    for (const row of await lib.select('CrewInvite', { email })) {
      if (row.state === 'revoked') continue;
      const plan = (await lib.select('CrewPlan', { id: row.plan }))[0];
      if (!plan || String(plan.owner_id) === String(me.userId)) continue;
      const e = await effective(lib, plan, now);
      const state = R.stateFor({ ...plan, state: e.state === 'notEnded' ? 'ended' : e.state }, row, now);
      if (state !== 'live' && state !== 'planned') continue;
      found.push({ id: String(row.id), title: plan.title, plannedAt: num(plan.planned_at), ownerName: plan.owner_name || '', role: row.role, state, stateWord: state === 'live' ? 'Live now' : '', inviteState: row.state === 'joined' ? 'joined' : 'pending' });
    }
    return found.sort((a, b) => a.plannedAt - b.plannedAt).slice(0, 50);
  }

  // I36: plans somebody else made that name this account as the Host: still to come or live, with who is coming. `canStart`: it can be started from the Mac now.
  async function hosting({ lib, me, now }) {
    const email = R.normEmail(me.email);
    if (!email) return [];
    const found = [];
    for (const p of await lib.select('CrewPlan', { host_email: email })) {
      const e = await effective(lib, p, now);
      if (R.isPlanner(p, me) || !(e.state === 'live' || (p.state === 'planned' && now <= R.expiresAt(p)))) continue;
      const seen = await markHostSeen(lib, p, me, now);
      const v = await settle(lib, seen, view(seen, await invitesOf(lib, seen), now), now);
      found.push({ id: v.id, title: v.title, plannedAt: v.plannedAt, state: v.state, stateWord: v.stateWord, ownerName: p.owner_name || '', invites: v.invites, canStart: R.canStart(p, now) });
    }
    return found.sort((a, b) => a.plannedAt - b.plannedAt).slice(0, 50);
  }

  // The one way in (I17 to I23), for the link's token and for the signed-in person's own invite id.
  async function admit({ lib, row, plan, me, headers, now, store, req }) {
    if (!(me.deviceId || fromOurPage(headers))) return err(403, 'forbidden');
    const state = R.stateFor(plan, row, now);
    // The knock offer in a wrong-email answer is for presenter invites only, and only while the presenter room is open (crew-signin-only.md).
    const d = R.joinDecision({ plan, invite: row, user: me, now, knockCode: state === 'live' && row.role === 'presenter' ? await presenterCodeOfKey(plan.session_key) : '' });
    if (!d.ok) {
      if (d.body.state !== 'ended') return out(d.status, d.body);
      // I49: the session is over. Say who to ask, and link the recording when the owner shared it with this signed-in email.
      let link = '';
      try {
        const session = await boundSession(lib, plan), email = R.normEmail(me.email);
        if (session && email && (await lib.select('LibAccess', { session: String(session.id), email }))[0]) link = SM.sessionLink(origin(req), session.id);
      } catch (_) { /* no link: the page says who to ask */ }
      return out(d.status, { ...d.body, ownerName: plan.owner_name || '', ...(link ? { recordingLink: link } : {}) });
    }
    if (await hostUpdateRequired(store, plan.session_key)) return out(409, { error: 'host_update_required', message: "The host's Greenroom app needs updating before this session can run." });
    if (row.role === 'presenter') {   // not crew: into the stage's presenter room like an allowed knock, no seat in the crew room
      if (!joinPresenter) return err(404, 'not found');
      const p = await joinPresenter({ key: plan.session_key, user: me, now });
      if (!p.ok) return err(p.status, p.error, { state: 'live' });
      if (row.state !== 'joined') { await lib.update('CrewInvite', row.id, { state: 'joined', joined_at: now }); changed(plan); }   // I23
      return out(200, { code: p.code, presenterCode: p.presenterCode, presenterToken: p.presenterToken, mode: p.mode, slot: p.slot, role: 'presenter', path: '/present/', invite: String(row.id), signedIn: true, needsSignIn: false });
    }
    if (!joinInvited) return err(404, 'not found');
    const r = await joinInvited({ key: plan.session_key, user: me, role: row.role, now });
    if (!r.ok) return err(r.status, r.error, { state: 'live' });
    if (row.state !== 'joined') { await lib.update('CrewInvite', row.id, { state: 'joined', joined_at: now }); changed(plan); }   // I23
    const { ok, ...answer } = r;
    return out(200, { ...answer, invite: String(row.id) });   // the invite's own id: the page joins again through it after a server restart
  }

  // I12 / I35: who the mail comes from. 1. the inviter's own Zoho Mail (their token has the Mail scopes): 'sent' + the address.
  // 2. Catalyst Mail from MAIL_FROM (the fixed sender) when 1 is not possible or failed. 3. nothing: 'needs_mail' (no Mail scopes; the person can allow
  // it) or 'failed' (Zoho Mail was tried and failed and there is no fixed sender). Never logs tokens or bodies.
  async function deliver({ req, me, to, content, what }) {
    let own = { status: 'no_scope' };
    if (inviterMail) { try { own = await inviterMail({ req, me, to, subject: content.subject, html: content.html }); } catch (_) { own = { status: 'failed' }; } }
    if (own.status === 'sent') return { mail: 'sent', mailFrom: own.from || '' };
    const from = mailFrom();
    if (from) {
      try { await mail({ req, from, to, ...content }); return { mail: 'sent', via: from }; }
      catch (e) { console.error(what + ' mail not sent', e && e.message ? e.message : String(e)); return { mail: 'failed' }; }
    }
    return { mail: own.status === 'failed' ? 'failed' : 'needs_mail' };
  }

  async function send({ req, plan, row, token, sendMail, me }) {
    const o = origin(req);
    const link = R.linkFor(o, token);
    if (!sendMail) return { link, mail: 'not_set_up' };
    const r = await deliver({ req, me, to: row.email, what: 'invite', content: R.mailFor({ ownerName: me.name || me.email, title: plan.title, plannedAt: num(plan.planned_at), role: row.role, link, tz: zoneOf(req) }) });
    return { link, ...r };
  }

  const hostMailOf = (hm) => (hm ? { hostMail: hm.mail, ...(hm.mailFrom ? { hostMailFrom: hm.mailFrom } : {}) } : {});
  // I35: the host is told. Soft like the invite mail: 'sent' | 'needs_mail' | 'failed' (+ hostMailFrom when it left from the planner's own Zoho Mail).
  async function sendHostMail({ req, plan, me, host }) {
    return deliver({ req, me, to: host.email, what: 'host', content: R.hostMailFor({ plannerName: me.name || me.email, title: plan.title, plannedAt: num(plan.planned_at), tz: zoneOf(req), link: origin(req).replace(/\/+$/, '') + '/app/scheduled/' }) });
  }

  async function invite({ lib, me, plan, body, req, now, asOp = false }) {
    if (!(plan.state === 'planned' || live(plan))) return err(409, plan.state === 'canceled' ? 'This scheduled session was cancelled.' : 'This session has ended.', { code: 'missed' });
    if (plan.state === 'planned' && now > R.expiresAt(plan)) return err(409, 'This scheduled session has expired.');
    const email = R.normEmail(body.email);
    if (!email) return err(400, 'That does not look like an email address.');
    const role = body.role === undefined ? 'moderator' : body.role;
    if (!R.isRole(role)) return err(400, 'bad role');
    if (asOp && role === 'operator') return err(403, "Only the session's owner can invite operators.");   // I42
    const rows = await invitesOf(lib, plan);
    const have = rows.find((r) => r.email === email && r.state !== 'revoked');
    if (asOp && have && !sentBy(have, me)) return err(409, 'That person is already invited.');   // I42: an operator never rewrites someone else's invite
    if (!have && rows.filter((r) => r.state !== 'revoked').length >= R.MAX_INVITES) return err(409, 'That is a lot of people for one session.');
    const token = R.newToken(randomBytes);
    const sent = await send({ req, plan, row: { email, role }, token, sendMail: body.send !== false, me });
    const patch = { role, token_hash: R.hashToken(token), mail_state: sent.mail, ...(sent.mail === 'sent' ? { sent_at: now } : {}) };
    let row;
    if (have) { await lib.update('CrewInvite', have.id, patch); row = { ...have, ...patch }; }   // I8: a new link, the old one stops
    else {
      row = { plan: String(plan.id), email, ...patch, state: 'pending', invited_by: String(me.userId), sent_at: sent.mail === 'sent' ? now : 0, joined_at: 0, created: now };
      row.id = (await lib.insert('CrewInvite', row)).id;
    }
    changed(plan);
    return out(200, { invite: R.publicInvite(row, { link: sent.link, mailFrom: sent.mailFrom, by: namesOf(plan)[String(row.invited_by)] || '' }) });
  }

  async function resend({ lib, me, plan, row, req, now }) {
    if (row.state === 'revoked') return err(409, 'That invite was withdrawn.');
    if (['ended', 'notEnded'].includes((await effective(lib, plan, now)).state) && plan.state === 'live') return err(409, 'This session is over, so that invite can no longer be used.', { code: 'missed' });   // I49
    if (plan.state === 'canceled' || plan.state === 'ended') return err(409, plan.state === 'canceled' ? 'This scheduled session was cancelled.' : 'This session has ended.', { code: 'missed' });
    if (plan.state === 'planned' && now > R.expiresAt(plan)) return err(409, 'This scheduled session has expired.', { code: 'missed' });
    const wait = R.resendWait(row, now);   // I45
    if (wait > 0) return err(429, 'Sent a moment ago. You can send it again in ' + (wait === 1 ? '1 second.' : wait + ' seconds.'), { retryAfter: wait });
    const token = R.newToken(randomBytes);
    const sent = await send({ req, plan, row, token, sendMail: true, me });
    const patch = { token_hash: R.hashToken(token), mail_state: sent.mail, ...(sent.mail === 'sent' ? { sent_at: now } : {}), ...(row.state === 'expired' ? { state: 'pending' } : {}) };
    await lib.update('CrewInvite', row.id, patch);
    changed(plan);
    return out(200, { invite: R.publicInvite({ ...row, ...patch }, { link: sent.link, mailFrom: sent.mailFrom, by: namesOf(plan)[String(row.invited_by)] || '' }) });
  }

  // I43: the owner's web console on a live session with no plan yet: the plan for that session is found or made from the library row (the owner's own
  // signed-in account proves it, the way the console door does; the Mac's host key is not needed). One plan per live room, as I27.
  async function consolePlan({ lib, me, libId, now }) {
    const row = R.ID_RE.test(String(libId)) ? (await lib.select('LibSession', { id: String(libId) }))[0] : null;
    if (!row || String(row.owner_id) !== String(me.userId)) return err(404, 'not found');
    if (num(row.ended) > 0 || !/^[0-9a-z]{1,13}$/.test(row.session_key || '')) return err(409, 'This session is not live.');
    const have = (await lib.select('CrewPlan', { session_key: row.session_key })).find((p) => live(p) && String(p.owner_id) === String(me.userId));
    if (have) return out(200, { plan: view(have, await invitesOf(lib, have), now), canInvite: ['operator', 'moderator', 'presenter'] });
    if (await ownerOpenCount(lib, me) >= R.MAX_OPEN_PLANS) return err(409, 'You have a lot of scheduled sessions open. Cancel one first.');
    const plan = { owner_id: String(me.userId), owner_email: R.normEmail(me.email) || '', owner_name: String(me.name || '').slice(0, 80), title: R.cleanTitle(row.title), created: now, updated: now, started: now, ended: 0, planned_at: now, state: 'live', session_code: codeOfKey(row.session_key) || '', session_key: row.session_key, host_email: '', host_name: '', started_by: String(me.userId) };
    const r = await lib.insert('CrewPlan', plan);
    return out(200, { plan: view({ ...plan, id: r.id }, [], now), canInvite: ['operator', 'moderator', 'presenter'] });
  }

  async function ownerRoutes({ method, parts, req, headers, query, body, store, now }) {
    const me = await auth.userFor(req);
    if (!me) return err(401, 'Sign in first.');
    const lib = libFor(req);
    if (method === 'POST' && !(me.deviceId || fromOurPage(headers))) return err(403, 'forbidden');   // I7
    if (parts.length === 0) {
      if (method === 'GET') return await list({ lib, me, query, now });
      if (method === 'POST') return await create({ lib, me, body, headers, store, req, now });
      return err(405, 'method not allowed');
    }
    if (parts[0] === 'invited' && parts.length === 3 && parts[2] === 'join' && method === 'POST') {   // I32
      const row = R.ID_RE.test(parts[1]) ? (await lib.select('CrewInvite', { id: parts[1] }))[0] : null;
      const plan = row ? (await lib.select('CrewPlan', { id: row.plan }))[0] : null;
      if (!row || !plan || R.normEmail(row.email) !== R.normEmail(me.email)) return err(404, 'not found');   // only the invited account sees it is there
      return await admit({ lib, row, plan, me, headers, now, store, req });
    }
    if (parts[0] === 'invited' && parts.length === 3 && parts[2] === 'plan' && method === 'POST') {   // I42: the operator's console finds its plan from its own invite
      const row = R.ID_RE.test(parts[1]) ? (await lib.select('CrewInvite', { id: parts[1] }))[0] : null;
      const p = row && R.normEmail(row.email) === R.normEmail(me.email) ? await operatorPlanFor(lib, row.plan, me, now) : null;
      if (!p) return err(404, 'not found');
      return out(200, { plan: { id: String(p.id), title: p.title, state: p.state }, canInvite: ['moderator', 'presenter'] });
    }
    if (parts[0] === 'live' && parts.length === 2 && method === 'POST') return await consolePlan({ lib, me, libId: parts[1], now });   // I43
    let plan = await planFor(lib, parts[0], me), asOp = false;
    if (!plan) { plan = await operatorPlanFor(lib, parts[0], me, now); asOp = !!plan; }
    if (!plan) return parts[1] === 'start' && method === 'POST' && R.ID_RE.test(parts[0]) ? err(403, 'Only the person who scheduled this, or its host, can start it.') : err(404, 'not found');   // I36: a stranger starting is told no, everything else is "not there" (I1)
    const planner = R.isPlanner(plan, me);
    const sub = parts[1];
    if (asOp && !(parts.length === 1 ? method === 'GET' : sub === 'invites')) return err(404, 'not found');   // I42: an operator sees the plan and its own invites, nothing else
    if (parts.length === 1) {
      if (method !== 'GET') return err(405, 'method not allowed');
      plan = await markHostSeen(lib, plan, me, now);
      const rows = await invitesOf(lib, plan), v = await enrich(lib, asOp ? null : me, plan, await settle(lib, plan, view(plan, rows, now), now), now);
      // I46: one list for everyone who may see it: an operator sees every invite too (never a link), and `mine` says which ones they may resend or revoke (I42).
      if (asOp) v.invites = v.invites.map((i) => ({ ...i, mine: sentBy(rows.find((r) => String(r.id) === i.id) || {}, me) }));
      return out(200, { plan: v });
    }
    if (method !== 'POST') return err(405, 'method not allowed');
    if ((sub === 'cancel' || sub === 'rename') && parts.length === 2 && !planner) return err(403, 'Only the person who scheduled this can change it.');   // I36
    if (sub === 'cancel' && parts.length === 2) {
      if (plan.state === 'canceled') return out(200, { ok: true });
      if (!R.canCancel(plan)) return err(409, 'This session has already started.');   // I4
      await lib.update('CrewPlan', plan.id, { state: 'canceled', updated: now });
      return out(200, { ok: true });
    }
    if (sub === 'rename' && parts.length === 2) {
      if (plan.state === 'live' && body.host !== undefined) return err(409, 'The host cannot change once the session has started.');   // I36
      if (plan.state !== 'planned') return err(409, 'Only a scheduled session that has not started can change.');   // I5
      const at = R.cleanPlannedAt(body.plannedAt === undefined ? plan.planned_at : body.plannedAt, now);
      if (at === null) return err(400, 'That date is not valid.');
      const patch = { title: body.title === undefined ? plan.title : R.cleanTitle(body.title), planned_at: at, updated: now };
      let host = null;
      if (body.host !== undefined) {
        host = R.cleanHost(body.host, me.email);
        if (!host) return err(400, 'That does not look like an email address for the host.');
        patch.host_email = host.email; patch.host_name = host.name; if (host.email !== R.normEmail(plan.host_email) && Number(plan.host_seen_at) > 0) patch.host_seen_at = 0;   // a new host has not opened it (only written when there was a stamp to clear)
      }
      await lib.update('CrewPlan', plan.id, patch);
      const next = { ...plan, ...patch };
      const hm = host && host.email && host.email !== R.normEmail(plan.host_email) ? await sendHostMail({ req, plan: next, me, host }) : undefined;   // told when it is a new host
      return out(200, { plan: view(next, await invitesOf(lib, plan), now), ...hostMailOf(hm) });
    }
    if (sub === 'start' && parts.length === 2) {
      const room = await roomFor({ store, code: body.code, headers });
      if (!room) return err(403, 'forbidden');
      if (live(plan) && plan.session_key === room.key) return out(200, { ok: true, plan: view(plan, await invitesOf(lib, plan), now) });   // a retry
      if (!R.canStart(plan, now)) return err(409, plan.state === 'planned' ? 'This scheduled session has expired.' : plan.state === 'canceled' ? 'This scheduled session was cancelled.' : 'This scheduled session has already been used.');   // I26, I30
      const patch = { state: 'live', session_code: room.code, session_key: room.key, started: now, updated: now, started_by: String(me.userId), ...(!planner && !plan.host_name && me.name ? { host_name: String(me.name).slice(0, 80) } : {}) };   // I36
      await lib.update('CrewPlan', plan.id, patch);
      return out(200, { ok: true, plan: view({ ...plan, ...patch }, await invitesOf(lib, plan), now) });
    }
    if (sub === 'invites') {
      if (parts.length === 2) return await invite({ lib, me, plan, body, req, now, asOp });
      const row = (await invitesOf(lib, plan)).find((r) => String(r.id) === String(parts[2]));
      if (!row) return err(404, 'not found');
      if (asOp && !sentBy(row, me)) return err(403, 'You can only change invites you sent.');   // I42
      if (parts[3] === 'resend' && parts.length === 4) return await resend({ lib, me, plan, row, req, now });
      if (parts[3] === 'share-recording' && parts.length === 4) return await shareRecording({ lib, me, plan, row, req, now });   // I49
      if (parts[3] === 'revoke' && parts.length === 4) { await lib.update('CrewInvite', row.id, { state: 'revoked' }); changed(plan); return out(200, { ok: true }); }   // I11
    }
    return err(404, 'not found');
  }

  async function inviteRoutes({ method, parts, req, headers, ip, limits, now, store }) {
    const token = parts[0];
    const isJoin = parts.length === 2 && parts[1] === 'join';
    if (!(parts.length === 1 || isJoin)) return err(404, 'not found');
    if (isJoin ? method !== 'POST' : method !== 'GET') return err(405, 'method not allowed');
    if (limits && (!limits.allow(isJoin ? 'join' : 'link', ip, now) || limits.blocked(ip, now))) return err(429, 'Slow down a little, then try again.');   // I25
    const lib = libFor(req);
    const row = R.isToken(token) ? (await lib.select('CrewInvite', { token_hash: R.hashToken(token) }))[0] : null;
    const plan = row ? (await lib.select('CrewPlan', { id: row.plan }))[0] : null;
    if (!row || !plan) { if (limits) limits.miss(ip, now); return err(404, 'This invite link does not work. Ask the host for a new one.'); }
    const state = R.stateFor(plan, row, now);
    if (state === 'expired' && row.state === 'pending') { try { await lib.update('CrewInvite', row.id, { state: 'expired' }); } catch (_) { /* seen again next time */ } }   // I16
    if (!isJoin) return out(200, { state, title: plan.title, plannedAt: num(plan.planned_at), ownerName: plan.owner_name || '', role: row.role, emailHint: R.emailHint(row.email) });
    const me = await auth.userFor(req);
    if (!me) return err(401, 'Sign in first.');
    return await admit({ lib, row, plan, me, headers, now, store, req });
  }

  async function handle({ method, path, req, headers = (req && req.headers) || {}, query = {}, body = {}, store = null, ip = 'unknown', limits = null, now = clock() }) {
    const p = String(path || '');
    const o = /^\/api\/plans(?:\/(.*?))?\/?$/.exec(p);
    const i = /^\/api\/invite\/(.+?)\/?$/.exec(p);
    if (!o && !i) return null;
    try {
      if (o) return await ownerRoutes({ method, parts: (o[1] || '').split('/').filter(Boolean), req, headers, query, body: body && typeof body === 'object' ? body : {}, store, now });
      return await inviteRoutes({ method, parts: i[1].split('/').filter(Boolean), req, headers, ip, limits, now, store });
    } catch (e) {
      console.error('plans error', e && e.message ? e.message : String(e));
      return err(503, 'That did not work. Try again.');
    }
  }

  // End session (I29): every live plan bound to that room ends (the saver is the planner, its host, or whoever started it), and its links say so.
  // I37: when the session was started by someone other than the planner, the planner gets Can edit on the saved session.
  // `server: true` (the host was silent for 10 minutes and the server ended the session): no person is saving, so every live plan bound to the room
  // ends, with no planner grant. The plan ends at the host's last call (`now`), as the library row does.
  async function endBound({ lib, me, key, now = clock(), sessionId = null, access = null, server = false }) {
    if (!key) return 0;
    let n = 0;
    for (const p of await lib.select('CrewPlan', { session_key: key })) {
      if (!live(p) || !(server || R.isPlanner(p, me) || R.isHost(p, me) || String(p.started_by) === String(me.userId))) continue;
      await lib.update('CrewPlan', p.id, { state: 'ended', ended: now, updated: now });
      n++;
      if (!server && !R.isPlanner(p, me) && access && sessionId && R.normEmail(p.owner_email)) {
        try {
          const row = (await lib.select('LibSession', { id: sessionId }))[0];
          const grant = row && await access.grantFor(row, me);
          if (grant) await access.share(row, grant, p.owner_email, 'edit');
        } catch (e) { console.error('planner not given edit', e && e.message ? e.message : String(e)); }
      }
    }
    return n;
  }

  // I33: the host removed a signed-in crew member from the room. Their invite (on a plan bound to that room, same email) becomes `revoked` and marked removed,
  // so neither the link nor the invited-join door lets them back. The host can invite again: that makes a new invite.
  async function onRemoved({ lib, key, user, now = clock() }) {
    const email = R.normEmail(user && user.email);
    if (!key || !email || !lib) return 0;
    let n = 0;
    for (const p of await lib.select('CrewPlan', { session_key: key })) {
      for (const i of await invitesOf(lib, p)) {
        if (i.email === email && i.state === 'joined') { await lib.update('CrewInvite', i.id, { state: 'revoked', mail_state: 'removed' }); n++; }
      }
      if (n) changed(p);
    }
    return n;
  }

  // A plain notice from Greenroom's own address (the fixed sender), for the other web flows that must tell someone (packages.js: the owner's WorkDrive needs reconnecting).
  async function sendPlain({ req, to, subject, text, html }) {
    const from = mailFrom();
    if (!from) throw new Error('no fixed sender');
    await mail({ req, from, to, subject, text, html });
  }
  return { handle, endBound, onRemoved, deliver, sendPlain, upcomingFor };
}

module.exports = { makePlans, originOf };
