'use strict';
// Crew invites and planned sessions (docs/specs/crew-invites.md I1 to I30). The routes, over the Data Store tables CrewPlan and CrewInvite (libstore.js keeps their
// rows in memory until the tables exist). The decisions are in plans-rules.js; this file reads, writes and answers.
//   Owner (the web cookie with X-Greenroom, or the Mac's device token; same gate as the library):
//   POST /api/plans {title, plannedAt}                         -> {plan}
//   POST /api/plans {title, live:{code}}  + X-Host-Key          -> {plan}   a plan bound to the live room at once (I27)
//   GET  /api/plans[?upcoming=1]                               -> {plans:[{id, title, plannedAt, state, sessionCode?, invites:[{id, email, role, state, mail, link?}]}], invitedTo:[{id, title, plannedAt, ownerName, role, state, inviteState}]}
//   POST /api/plans/<id>/rename {title, plannedAt} | /cancel | /start {code} + X-Host-Key (I26)
//   POST /api/plans/<id>/invites {email, role, send}           -> {invite:{id, email, role, state, mail, link}}   the link is in this answer only (I9)
//   POST /api/plans/<id>/invites/<iid>/resend                  -> {invite (new link)}   the old link stops (I10)
//   POST /api/plans/<id>/invites/<iid>/revoke                  -> {ok}
//   POST /api/plans/invited/<inviteId>/join   (signed in; the invited account only)  -> the same answer as the link's join (I32)
//   Anyone with the link:
//   GET  /api/invite/<token>                                   -> {state, title, plannedAt, ownerName, role, emailHint}   no sign-in (I14)
//   POST /api/invite/<token>/join   (signed in)                -> {code, id, cohostToken, role, signedIn, needsSignIn, notice?}  | 403 wrong_email | 409 {state}   (I17 to I24)
//   endBound({lib, me, key, now})   End session: the live plans bound to that room end (I29); library.js calls it.
// makePlans({ auth, libFor, joinInvited, codeOfKey, mail, mailFrom, origin, clock, randomBytes })
//   joinInvited({key, user, role, now})  cohost.joinInvited;   codeOfKey(key) cohost.codeOfKey
//   mail({req, from, to, subject, text, html}) throws when it could not send (Catalyst Mail by default);   mailFrom() -> the sender address or ''
const crypto = require('node:crypto');
const R = require('./plans-rules');
const { fromOurPage } = require('./auth');
const { sameHash } = require('./sealing');
const { sessionKey } = require('./ledger-rules');
const { findTeamSession } = require('./team');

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

function makePlans({ auth, libFor, joinInvited = null, codeOfKey = () => '', mail = catalystMail, mailFrom = () => process.env.MAIL_FROM || '', origin = originOf, clock = Date.now, randomBytes = crypto.randomBytes }) {
  const live = (p) => p.state === 'live';

  async function planRow(lib, id, me) {
    if (!R.ID_RE.test(String(id))) return null;
    const p = (await lib.select('CrewPlan', { id }))[0];
    return p && String(p.owner_id) === String(me.userId) ? p : null;   // I1
  }
  const invitesOf = (lib, plan) => lib.select('CrewInvite', { plan: String(plan.id) });

  // What an owner's list says about a plan: the invites as the page should show them now (an expired one says so, I15).
  function view(plan, invites, now, links = {}) {
    const p = R.publicPlan(plan, invites.filter((i) => i.state !== 'revoked'), links);
    const expired = plan.state === 'planned' && now > R.expiresAt(plan);
    if (expired) { p.expired = true; p.invites = p.invites.map((i) => (i.state === 'pending' ? { ...i, state: 'expired' } : i)); }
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

  async function create({ lib, me, body, headers, store, now }) {
    if (await ownerOpenCount(lib, me) >= R.MAX_OPEN_PLANS) return err(409, 'You have a lot of plans open. Cancel one first.');
    const base = { owner_id: String(me.userId), owner_email: R.normEmail(me.email) || '', owner_name: String(me.name || '').slice(0, 80), title: R.cleanTitle(body.title), created: now, updated: now, started: 0, ended: 0, session_code: '', session_key: '' };
    if (body.live !== undefined && body.live !== null) {
      const room = await roomFor({ store, code: body.live && body.live.code, headers });
      if (!room) return err(403, 'forbidden');
      // One plan per live room (I27): the owner's plan already bound to it is the answer.
      const have = (await lib.select('CrewPlan', { session_key: room.key })).find((p) => live(p) && String(p.owner_id) === String(me.userId));
      if (have) return out(200, { plan: view(have, await invitesOf(lib, have), now) });
      const plan = { ...base, planned_at: now, state: 'live', session_code: room.code, session_key: room.key, started: now };
      const r = await lib.insert('CrewPlan', plan);
      return out(200, { plan: view({ ...plan, id: r.id }, [], now) });
    }
    const at = R.cleanPlannedAt(body.plannedAt, now);
    if (at === null) return err(400, 'That date is not valid.');
    const plan = { ...base, planned_at: at, state: 'planned' };
    const r = await lib.insert('CrewPlan', plan);
    return out(200, { plan: view({ ...plan, id: r.id }, [], now) });
  }

  async function list({ lib, me, query, now }) {
    let rows = await lib.select('CrewPlan', { owner_id: me.userId });
    if (query.upcoming === '1') rows = rows.filter((p) => live(p) || (p.state === 'planned' && now <= R.expiresAt(p)));   // I6
    rows.sort((a, b) => num(b.planned_at) - num(a.planned_at));
    const plans = [];
    for (const p of rows.slice(0, 100)) plans.push(view(p, await invitesOf(lib, p), now));
    return out(200, { plans, invitedTo: await invitedTo({ lib, me, now }) });
  }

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
      const state = R.stateFor(plan, row, now);
      if (state !== 'live' && state !== 'planned') continue;
      found.push({ id: String(row.id), title: plan.title, plannedAt: num(plan.planned_at), ownerName: plan.owner_name || '', role: row.role, state, inviteState: row.state === 'joined' ? 'joined' : 'pending' });
    }
    return found.sort((a, b) => a.plannedAt - b.plannedAt).slice(0, 50);
  }

  // The one way in (I17 to I23), for the link's token and for the signed-in person's own invite id.
  async function admit({ lib, row, plan, me, headers, now }) {
    if (!(me.deviceId || fromOurPage(headers))) return err(403, 'forbidden');
    const state = R.stateFor(plan, row, now);
    const d = R.joinDecision({ plan, invite: row, user: me, now, knockCode: state === 'live' ? codeOfKey(plan.session_key) : '' });
    if (!d.ok) return out(d.status, d.body);
    if (!joinInvited) return err(404, 'not found');
    const r = joinInvited({ key: plan.session_key, user: me, role: row.role, now });
    if (!r.ok) return err(r.status, r.error, { state: 'live' });
    if (row.state !== 'joined') await lib.update('CrewInvite', row.id, { state: 'joined', joined_at: now });   // I23
    const { ok, ...answer } = r;
    return out(200, answer);
  }

  async function send({ req, plan, row, token, sendMail, me }) {
    const o = origin(req);
    const link = R.linkFor(o, token);
    if (!sendMail) return { link, mail: 'not_set_up' };
    const from = mailFrom();
    if (!from) return { link, mail: 'not_set_up' };   // I12
    try {
      await mail({ req, from, to: row.email, ...R.mailFor({ ownerName: me.name || me.email, title: plan.title, plannedAt: num(plan.planned_at), role: row.role, link }) });
      return { link, mail: 'sent' };
    } catch (e) { console.error('invite mail not sent', e && e.message ? e.message : String(e)); return { link, mail: 'failed' }; }
  }

  async function invite({ lib, me, plan, body, req, now }) {
    if (!(plan.state === 'planned' || live(plan))) return err(409, plan.state === 'canceled' ? 'This plan was cancelled.' : 'This session has ended.');
    if (plan.state === 'planned' && now > R.expiresAt(plan)) return err(409, 'This plan has expired.');
    const email = R.normEmail(body.email);
    if (!email) return err(400, 'That does not look like an email address.');
    const role = body.role === undefined ? 'moderator' : body.role;
    if (!R.isRole(role)) return err(400, 'bad role');
    const rows = await invitesOf(lib, plan);
    const have = rows.find((r) => r.email === email && r.state !== 'revoked');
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
    return out(200, { invite: R.publicInvite(row, { link: sent.link }) });
  }

  async function resend({ lib, me, plan, row, req, now }) {
    if (row.state === 'revoked') return err(409, 'That invite was withdrawn.');
    if (plan.state === 'canceled' || plan.state === 'ended') return err(409, plan.state === 'canceled' ? 'This plan was cancelled.' : 'This session has ended.');
    if (plan.state === 'planned' && now > R.expiresAt(plan)) return err(409, 'This plan has expired.');
    const token = R.newToken(randomBytes);
    const sent = await send({ req, plan, row, token, sendMail: true, me });
    const patch = { token_hash: R.hashToken(token), mail_state: sent.mail, ...(sent.mail === 'sent' ? { sent_at: now } : {}), ...(row.state === 'expired' ? { state: 'pending' } : {}) };
    await lib.update('CrewInvite', row.id, patch);
    return out(200, { invite: R.publicInvite({ ...row, ...patch }, { link: sent.link }) });
  }

  async function ownerRoutes({ method, parts, req, headers, query, body, store, now }) {
    const me = await auth.userFor(req);
    if (!me) return err(401, 'Sign in first.');
    const lib = libFor(req);
    if (method === 'POST' && !(me.deviceId || fromOurPage(headers))) return err(403, 'forbidden');   // I7
    if (parts.length === 0) {
      if (method === 'GET') return await list({ lib, me, query, now });
      if (method === 'POST') return await create({ lib, me, body, headers, store, now });
      return err(405, 'method not allowed');
    }
    if (parts[0] === 'invited' && parts.length === 3 && parts[2] === 'join' && method === 'POST') {   // I32
      const row = R.ID_RE.test(parts[1]) ? (await lib.select('CrewInvite', { id: parts[1] }))[0] : null;
      const plan = row ? (await lib.select('CrewPlan', { id: row.plan }))[0] : null;
      if (!row || !plan || R.normEmail(row.email) !== R.normEmail(me.email)) return err(404, 'not found');   // only the invited account sees it is there
      return await admit({ lib, row, plan, me, headers, now });
    }
    const plan = await planRow(lib, parts[0], me);
    if (!plan) return err(404, 'not found');
    const sub = parts[1];
    if (parts.length === 1) return method === 'GET' ? out(200, { plan: view(plan, await invitesOf(lib, plan), now) }) : err(405, 'method not allowed');
    if (method !== 'POST') return err(405, 'method not allowed');
    if (sub === 'cancel' && parts.length === 2) {
      if (plan.state === 'canceled') return out(200, { ok: true });
      if (!R.canCancel(plan)) return err(409, 'This session has already started.');   // I4
      await lib.update('CrewPlan', plan.id, { state: 'canceled', updated: now });
      return out(200, { ok: true });
    }
    if (sub === 'rename' && parts.length === 2) {
      if (plan.state !== 'planned') return err(409, 'Only a plan that has not started can change.');   // I5
      const at = R.cleanPlannedAt(body.plannedAt === undefined ? plan.planned_at : body.plannedAt, now);
      if (at === null) return err(400, 'That date is not valid.');
      const patch = { title: body.title === undefined ? plan.title : R.cleanTitle(body.title), planned_at: at, updated: now };
      await lib.update('CrewPlan', plan.id, patch);
      return out(200, { plan: view({ ...plan, ...patch }, await invitesOf(lib, plan), now) });
    }
    if (sub === 'start' && parts.length === 2) {
      const room = await roomFor({ store, code: body.code, headers });
      if (!room) return err(403, 'forbidden');
      if (live(plan) && plan.session_key === room.key) return out(200, { ok: true, plan: view(plan, await invitesOf(lib, plan), now) });   // a retry
      if (!R.canStart(plan, now)) return err(409, plan.state === 'planned' ? 'This plan has expired.' : plan.state === 'canceled' ? 'This plan was cancelled.' : 'This plan has already been used.');   // I26, I30
      const patch = { state: 'live', session_code: room.code, session_key: room.key, started: now, updated: now };
      await lib.update('CrewPlan', plan.id, patch);
      return out(200, { ok: true, plan: view({ ...plan, ...patch }, await invitesOf(lib, plan), now) });
    }
    if (sub === 'invites') {
      if (parts.length === 2) return await invite({ lib, me, plan, body, req, now });
      const row = (await invitesOf(lib, plan)).find((r) => String(r.id) === String(parts[2]));
      if (!row) return err(404, 'not found');
      if (parts[3] === 'resend' && parts.length === 4) return await resend({ lib, me, plan, row, req, now });
      if (parts[3] === 'revoke' && parts.length === 4) { await lib.update('CrewInvite', row.id, { state: 'revoked' }); return out(200, { ok: true }); }   // I11
    }
    return err(404, 'not found');
  }

  async function inviteRoutes({ method, parts, req, headers, ip, limits, now }) {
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
    return await admit({ lib, row, plan, me, headers, now });
  }

  async function handle({ method, path, req, headers = (req && req.headers) || {}, query = {}, body = {}, store = null, ip = 'unknown', limits = null, now = clock() }) {
    const p = String(path || '');
    const o = /^\/api\/plans(?:\/(.*?))?\/?$/.exec(p);
    const i = /^\/api\/invite\/(.+?)\/?$/.exec(p);
    if (!o && !i) return null;
    try {
      if (o) return await ownerRoutes({ method, parts: (o[1] || '').split('/').filter(Boolean), req, headers, query, body: body && typeof body === 'object' ? body : {}, store, now });
      return await inviteRoutes({ method, parts: i[1].split('/').filter(Boolean), req, headers, ip, limits, now });
    } catch (e) {
      console.error('plans error', e && e.message ? e.message : String(e));
      return err(503, 'That did not work. Try again.');
    }
  }

  // End session (I29): every live plan this owner has bound to that room ends, and its links say so.
  async function endBound({ lib, me, key, now = clock() }) {
    if (!key) return 0;
    let n = 0;
    for (const p of await lib.select('CrewPlan', { session_key: key })) {
      if (live(p) && String(p.owner_id) === String(me.userId)) { await lib.update('CrewPlan', p.id, { state: 'ended', ended: now, updated: now }); n++; }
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
    }
    return n;
  }

  return { handle, endBound, onRemoved };
}

module.exports = { makePlans };
