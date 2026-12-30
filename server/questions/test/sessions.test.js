'use strict';
// one-session.md and crew-invites.md: the routes on the one session row (sessions.js) with a live room (cohost.js), the library's saves, and the mail.
const test = require('node:test');
const assert = require('node:assert/strict');
const crypto = require('node:crypto');
const { handle } = require('../appsail/core');
const { makeCohost } = require('../appsail/cohost');
const { makeStage } = require('../appsail/stage');
const { makeViewCache } = require('../appsail/viewcache');
const { makeAuth } = require('../appsail/auth');
const { makeLibrary } = require('../appsail/library');
const { makeSessions } = require('../appsail/sessions');
const R = require('../appsail/session-rules');
const { fakeLib } = require('./helpers-lib');

const ADA = { user_id: 1, email_id: 'ada@x.org', first_name: 'Ada', last_name: 'Lovelace' };
const MAYA = { user_id: 7, email_id: 'maya@zoho.com', first_name: 'Maya' };
const RAJ = { user_id: 8, email_id: 'raj@zoho.com', first_name: 'Raj' };
const PAGE = { 'x-greenroom': '1' };
const ROOM_NOW = 3000;

function fakeStore() {
  const s = { sessions: {}, qs: {}, n: 100000, rows: [] };
  return Object.assign(s, {
    async getSession(c) { return s.sessions[c] || null; },
    async getSessionByTeamCode(c) { return Object.values(s.sessions).find((x) => x.team_code === c) || null; },
    async createSession(x) { s.sessions[x.code] = x; },
    async closeSession(c) { s.sessions[c].is_open = false; },
    async openSession(c, openedMs, expiresAt) { Object.assign(s.sessions[c], { is_open: true, opened_ms: openedMs, expires_at: expiresAt }); },
    async getQuestion(id) { return s.qs[id] || null; },
    async listQuestions() { return []; },
    async insertQuestion() { return '1'; },
    async setStatus() {}, async countRecentQuestions() { return 0; }, async setReply() {}, async setText() {}, async setEveryoneSees() {},
    async countSessionQuestions() { return 0; }, async listFeatured() { return []; },
    async insertSessionEvent(key, ev) { const seq = s.rows.length + 1; s.rows.push({ code: key, item: JSON.parse(JSON.stringify({ ...ev, seq })) }); return { seq }; },
    async listSessionEvents(key, { after = 0 } = {}) { return s.rows.filter((r) => r.code === key && r.item.seq > after).map((r) => JSON.parse(JSON.stringify(r.item))); },
    async upsertSessionState() { return true; }, async listSessionState() { return []; }, async deleteSessionLedger() {},
  });
}
let n = 0;
const rnd = (len) => Buffer.alloc(len, 0).map((_, i) => (++n * 31 + i * 7) % 251);
const noTimers = () => ({ unref() {} });

// A live room, the cohost module, the library with the start hook, and the sessions routes with a mail stub. `pcall` answers as server-app does: sessions.js first, else library.js.
async function setup({ mailFrom = 'greenroom@x.org', mailThrows = false, own = null, room = false } = {}) {
  const store = fakeStore(), cache = makeViewCache();
  const made = await handle({ method: 'POST', path: '/api/questions/session', body: { title: 't', teamCode: true }, store, now: 1000, randomBytes: rnd });
  const { code: aud, teamCode: code, hostKey } = made.body;
  store.sessions[aud].is_open = true; store.sessions[aud].everyone_sees = false;
  const cohost = makeCohost({ legacyKnock: true, randomBytes: crypto.randomBytes, setInterval: noTimers, startSeq: 0, requireSignIn: true, clock: () => ROOM_NOW, onRemoved: (o) => removed(o) });
  let removed = async () => 0;
  const call = (method, path, o = {}) => cohost.handle({ method, path: '/api/cohost' + path, headers: o.headers || {}, query: o.query || {}, body: o.body, raw: null, store, now: ROOM_NOW, ip: '1.1.1.1', limits: null, cache, notify: () => {}, user: o.user || (async () => null) });
  const host = { 'x-host-key': hostKey };
  await call('POST', `/${code}/open`, { headers: host, body: {} });
  // The stage's presenter room for the same session (crew-signin-only.md): a presenter invite is let into it.
  const stage = makeStage({ randomBytes: rnd, setInterval: noTimers, startSeq: 0 });
  const scall = (method, path, o = {}) => stage.handle({ method, path: '/api/stage' + path, headers: o.headers || {}, query: o.query || {}, body: o.body, store, now: o.now || ROOM_NOW, ip: '1.1.1.1', limits: null });
  await scall('POST', '/session', { headers: host, body: { code } });
  const { lib } = fakeLib();
  const auth = makeAuth({ lookup: async (req) => req.user || null, libFor: () => lib });
  const mails = [];
  const pushed = [];
  const mail = async (m) => { if (mailThrows) throw new Error('smtp down'); mails.push(m); };
  const sessions = makeSessions({ saysRoom: async () => room, auth, libFor: () => lib, joinInvited: (o) => cohost.joinInvited({ ...o, now: ROOM_NOW }), crewFor: (...k) => cohost.crewOf(...k), codeOfKey: (k) => cohost.codeOfKey(k), joinPresenter: (o) => stage.admitInvited({ ...o, now: ROOM_NOW }), presenterCodeOfKey: (k) => stage.codeOfKey(k, ROOM_NOW), mail, inviterMail: own ? async (m) => { own.calls.push(m); return own.answer(m); } : null, mailFrom: () => mailFrom, onInvitesChanged: (k) => pushed.push(k), origin: () => 'https://gr.test' });
  removed = (o) => sessions.onRemoved({ ...o, lib });
  const library = makeLibrary({ auth, libFor: () => lib, crewFor: (...c) => cohost.crewOf(...c), onStarted: (o) => sessions.started(o) });
  const T = Date.now();
  const pcall = async (user, method, path, body = {}, o = {}) => {
    const args = { method, path, req: { user, headers: o.headers || {} }, headers: o.headers || PAGE, query: o.query || {}, body, store, ip: o.ip || '9.9.9.9', limits: o.limits || null, now: o.now || T };
    return (await sessions.handle(args)) || library.handle(args);
  };
  const lcall = (user, method, path, body = {}, headers = PAGE, now = T) => library.handle({ method, path, req: { user, headers: {} }, headers, body, store, now });
  const mac = { ...host };   // the Mac's calls: the host key (and, on the real server, the device token)
  const SAVE = '/api/library/sessions';
  const schedule = async (user = ADA, body = {}, o = {}) => (await pcall(user, 'POST', SAVE + '/schedule', { mode: 'stage', title: 'Optics', plannedAt: T, ...body }, o)).body.session;
  // The Mac's room save; with `session` it turns that scheduled row live.
  const save = (user, body = {}, { headers = { ...PAGE, ...mac }, now = T } = {}) => lcall(user, 'POST', SAVE, { code: aud, title: 'Optics', started: T - 600000, ...body }, headers, now);
  // A session scheduled and then started from the Mac: the live row invites go on.
  const startRoom = async (title = 'Optics', user = ADA) => {
    const s = await schedule(user, { title });
    const r = await save(user, { title, session: s.id });
    assert.equal(r.status, 200, JSON.stringify(r.body));
    return s;
  };
  const end = (user = ADA, o = {}) => save(user, { ended: T }, o);
  const tokenOf = (link) => /#i=([0-9a-f]{64})$/.exec(link)[1];
  const url = (id, rest = '') => `${SAVE}/${id}/invites${rest}`;
  const invite = async (id, email, role = 'operator', user = ADA) => (await pcall(user, 'POST', url(id), { email, role, send: true })).body.invite;
  const view = async (id, user = ADA, o = {}) => (await pcall(user, 'GET', url(id), {}, o)).body;
  const listed = async (user = ADA, o = {}) => (await pcall(user, 'GET', SAVE, {}, o)).body.sessions;
  const rowOf = async (id) => (await lib.select('LibSession', { id: String(id) }))[0];
  const upcoming = (user, now = T) => sessions.upcomingFor({ lib, me: { userId: String(user.user_id), email: user.email_id, name: [user.first_name, user.last_name].filter(Boolean).join(' ') }, now });
  return { pushed, library, stage, scall, store, cohost, call, code, aud, host, hostKey, lib, sessions, pcall, lcall, mails, T, mac, schedule, save, startRoom, end, tokenOf, url, invite, view, listed, rowOf, upcoming };
}
async function knocked(c, name, role) {
  const j = await c.call('POST', '/join', { body: { code: c.code, name } });
  const r = await c.call('POST', `/${c.code}/admit`, { headers: c.host, body: { id: j.body.knockId, allow: true, role } });
  assert.equal(r.status, 200);
  return j.body.knockId;
}
const join = (c, user, token) => c.pcall(user, 'POST', `/api/invite/${token}/join`);
const look = (c, token) => c.pcall(null, 'GET', `/api/invite/${token}`);

test('I1 I2 I6 S13 a scheduled session: made, listed for its owner only, upcoming leaves out the missed', async () => {
  const c = await setup();
  const made = await c.pcall(ADA, 'POST', '/api/library/sessions/schedule', { title: '  Optics  ', plannedAt: c.T + 3600000, mode: 'stage' });
  assert.equal(made.status, 200);
  assert.deepEqual({ ...made.body.session, id: 'x' }, { id: 'x', title: 'Optics', plannedAt: c.T + 3600000, state: 'scheduled', stateWord: '', mode: 'stage', host: null, planner: { name: 'Ada Lovelace' }, earlyStartMin: 60, invites: [], invitedCount: 0 });
  const id = made.body.session.id;
  assert.equal((await c.listed()).length, 1);
  assert.equal((await c.listed(MAYA)).length, 0);
  assert.equal((await c.pcall(MAYA, 'GET', c.url(id))).status, 404);   // I1: not there for anyone else
  assert.equal((await c.pcall(MAYA, 'POST', `/api/library/sessions/${id}/cancel`)).status, 404);
  assert.equal((await c.pcall(null, 'POST', '/api/library/sessions/schedule', {})).status, 401);
  assert.equal((await c.pcall(ADA, 'POST', '/api/library/sessions/schedule', { title: 'x' }, { headers: {} })).status, 403);   // I7
  assert.equal((await c.pcall(ADA, 'POST', '/api/library/sessions/schedule', { title: 'x', plannedAt: 'never' })).status, 400);
  assert.equal((await c.pcall(ADA, 'POST', '/api/library/sessions/schedule', { title: 'x', mode: 'record' })).status, 400);   // S3
  const old = await c.schedule(ADA, { title: 'Old', plannedAt: c.T - 9 * R.DAY });
  assert.deepEqual((await c.upcoming(ADA)).sessions.map((p) => p.title), ['Optics']);
  assert.equal((await c.listed()).find((p) => p.id === old.id).state, 'missed');
});

test('I4 I5 S19 S20 cancel and reschedule', async () => {
  const c = await setup();
  const p = await c.schedule(ADA, { title: 'A', plannedAt: c.T + 1000 });
  const ren = await c.pcall(ADA, 'PATCH', `/api/library/sessions/${p.id}`, { title: 'B', plannedAt: c.T + 5000 });
  assert.equal(ren.body.session.title, 'B'); assert.equal(ren.body.session.plannedAt, c.T + 5000);
  const inv = await c.invite(p.id, 'maya@zoho.com');
  assert.equal((await c.pcall(ADA, 'POST', `/api/library/sessions/${p.id}/cancel`)).status, 200);
  assert.equal((await c.pcall(ADA, 'POST', `/api/library/sessions/${p.id}/cancel`)).status, 200);   // twice is fine
  assert.equal((await c.pcall(ADA, 'PATCH', `/api/library/sessions/${p.id}`, { title: 'C', plannedAt: c.T + 9000 })).status, 409);
  assert.equal((await c.pcall(ADA, 'POST', c.url(p.id), { email: 'raj@zoho.com' })).status, 409);
  assert.equal((await look(c, c.tokenOf(inv.link))).body.state, 'canceled');
});

test('I8 I9 I12 an invite: link in the answer once, only a hash stored, mail sent', async () => {
  const c = await setup();
  const p = await c.schedule(ADA, { plannedAt: c.T + 1000 });
  const r = await c.pcall(ADA, 'POST', c.url(p.id), { email: 'Maya@Zoho.com', role: 'moderator', send: true });
  assert.equal(r.status, 200);
  const inv = r.body.invite;
  assert.deepEqual({ ...inv, id: 'x', link: 'x', sentAt: 1 }, { id: 'x', email: 'maya@zoho.com', role: 'moderator', state: 'pending', mail: 'sent', link: 'x', sentAt: 1, by: 'Ada Lovelace' });
  assert.match(inv.link, /^https:\/\/gr\.test\/join\/#i=[0-9a-f]{64}$/);
  assert.equal(c.mails.length, 1);
  assert.equal(c.mails[0].from, 'greenroom@x.org'); assert.equal(c.mails[0].to, 'maya@zoho.com');
  assert.equal(c.mails[0].subject, 'Ada Lovelace invited you to run Optics');
  assert.ok(c.mails[0].text.includes(inv.link));
  const rows = await c.lib.select('CrewInvite', {});
  assert.equal(rows.length, 1);
  assert.equal(rows[0].session, p.id);   // S2: the invite hangs off the session
  assert.equal(rows[0].token_hash, R.hashToken(c.tokenOf(inv.link)));
  assert.ok(!JSON.stringify(rows).includes(c.tokenOf(inv.link)));
  assert.ok(!('link' in (await c.view(p.id)).invites[0]));   // the link is never listed again
  assert.equal((await c.pcall(ADA, 'POST', c.url(p.id), { email: 'not an email' })).status, 400);
  assert.equal((await c.pcall(ADA, 'POST', c.url(p.id), { email: 'x@y.org', role: 'boss' })).status, 400);
  // the same email again: one invite, the role updates, the old link stops (I8)
  const again = (await c.pcall(ADA, 'POST', c.url(p.id), { email: 'maya@zoho.com', role: 'operator', send: false })).body.invite;
  assert.equal(again.id, inv.id); assert.equal(again.role, 'operator'); assert.equal(again.mail, 'not_set_up');
  assert.equal((await look(c, c.tokenOf(inv.link))).status, 404);
  assert.equal((await look(c, c.tokenOf(again.link))).body.role, 'operator');
  assert.equal((await c.lib.select('CrewInvite', {})).length, 1);
});

test('mail not set up: MAIL_FROM unset and no Zoho Mail scopes gives needs_mail, and the invite still works by link', async () => {
  const c = await setup({ mailFrom: '' });
  const room = await c.startRoom();
  const inv = await c.invite(room.id, 'maya@zoho.com');
  assert.equal(inv.mail, 'needs_mail');
  assert.equal(c.mails.length, 0);
  const j = await join(c, MAYA, c.tokenOf(inv.link));
  assert.equal(j.status, 200); assert.equal(j.body.role, 'operator');
});

test('mail failing is soft: failed, and the link still works', async () => {
  const c = await setup({ mailThrows: true });
  const room = await c.startRoom();
  const inv = await c.invite(room.id, 'maya@zoho.com');
  assert.equal(inv.mail, 'failed');
  assert.equal((await join(c, MAYA, c.tokenOf(inv.link))).status, 200);
});

test('I14 the invite page tells the state and keeps the email hidden', async () => {
  const c = await setup();
  const p = await c.schedule(ADA, { plannedAt: c.T + 1000 });
  const inv = await c.invite(p.id, 'maya@zoho.com', 'moderator');
  const r = await look(c, c.tokenOf(inv.link));
  assert.equal(r.status, 200);
  assert.deepEqual(r.body, { state: 'planned', title: 'Optics', plannedAt: c.T + 1000, ownerName: 'Ada Lovelace', role: 'moderator', emailHint: 'm***@zoho.com' });
  assert.equal((await look(c, 'f'.repeat(64))).status, 404);
  assert.equal((await look(c, 'nonsense')).status, 404);
});

test('I18 not live: joining says so and admits nobody', async () => {
  const c = await setup();
  const p = await c.schedule();
  const inv = await c.invite(p.id, 'maya@zoho.com');
  const j = await join(c, MAYA, c.tokenOf(inv.link));
  assert.equal(j.status, 409); assert.equal(j.body.state, 'planned');
  const list = await c.call('GET', `/${c.code}/cohosts`, { headers: c.host });
  assert.equal(list.body.cohosts.length, 0);
});

test('S14 starting turns the scheduled row live: same id, same invites; the Mac proves the room with its host key', async () => {
  const c = await setup();
  const p = await c.schedule();
  const inv = await c.invite(p.id, 'maya@zoho.com');
  assert.equal((await c.save(ADA, { session: p.id }, { headers: PAGE })).status, 403);   // no host key
  assert.equal((await c.save(ADA, { session: p.id }, { headers: { ...PAGE, 'x-host-key': 'wrong' } })).status, 403);
  assert.equal((await c.save(MAYA, { session: p.id })).status, 404);   // someone else's session (S23)
  const s = await c.save(ADA, { session: p.id });
  assert.equal(s.status, 200); assert.equal(s.body.id, p.id); assert.equal(s.body.scheduled, true);
  const v = await c.view(p.id);
  assert.equal(v.session.state, 'live'); assert.equal(v.session.sessionCode, c.aud);
  assert.equal(v.invites[0].state, 'pending');
  const again = await c.save(ADA, { session: p.id });
  assert.equal(again.status, 200); assert.equal(again.body.id, p.id);   // a retry
  assert.equal((await c.lib.select('LibSession', {})).length, 1);
  assert.equal((await look(c, c.tokenOf(inv.link))).body.state, 'live');
});

test('S16 an ad-hoc start is one row with no planned time: saved twice it is the same row, invites go on it, only its invitees see it, as live, under Live now', async () => {
  const c = await setup();
  const a = await c.save(ADA, { title: 'On the fly' });
  const b = await c.save(ADA, { title: 'On the fly' });
  assert.equal(b.body.id, a.body.id);
  assert.ok(!(Number((await c.rowOf(a.body.id)).planned_at) > 0));
  assert.equal((await c.invite(a.body.id, 'maya@zoho.com', 'moderator')).state, 'pending');
  assert.equal((await c.lib.select('LibSession', {})).length, 1);
  assert.deepEqual(await c.upcoming(ADA), { sessions: [], hosting: [], invitedTo: [] });
  assert.deepEqual((await c.upcoming(MAYA)).invitedTo.map((x) => [x.state, x.unscheduled]), [['live', true]]);
});

test('I20 I23 the invited person walks in with the role: no knock, bound to the account', async () => {
  const c = await setup();
  const room = await c.startRoom();
  const inv = await c.invite(room.id, 'maya@zoho.com', 'operator');
  const j = await join(c, MAYA, c.tokenOf(inv.link));
  assert.equal(j.status, 200);
  assert.equal(j.body.role, 'operator'); assert.equal(j.body.code, c.code);
  assert.match(j.body.cohostToken, /^[0-9a-f]{64}$/);
  assert.equal(j.body.signedIn, true); assert.equal(j.body.needsSignIn, false);
  assert.ok(!('notice' in j.body));
  const list = await c.call('GET', `/${c.code}/cohosts`, { headers: c.host });
  assert.equal(list.body.cohosts.length, 1);
  assert.equal(list.body.cohosts[0].role, 'operator'); assert.equal(list.body.cohosts[0].email, 'maya@zoho.com');
  assert.equal(list.body.cohosts[0].needsSignIn, false);
  // the token works as a crew member's token
  const k = await c.call('GET', `/${c.code}/knock`, { query: { t: j.body.cohostToken } });
  assert.equal(k.body.state, 'allowed');
  const listed = (await c.view(room.id)).invites[0];
  assert.equal(listed.state, 'joined');
});

test('I22 the same account again is the same seat', async () => {
  const c = await setup();
  const room = await c.startRoom();
  const inv = await c.invite(room.id, 'maya@zoho.com', 'operator');
  const a = await join(c, MAYA, c.tokenOf(inv.link));
  const b = await join(c, MAYA, c.tokenOf(inv.link));
  assert.equal(b.status, 200); assert.equal(b.body.id, a.body.id); assert.notEqual(b.body.cohostToken, a.body.cohostToken);
  const list = await c.call('GET', `/${c.code}/cohosts`, { headers: c.host });
  assert.equal(list.body.cohosts.length, 1);
});

test('I19 wrong email: 403 with the hint and no knock offer for crew, nobody admitted', async () => {
  const c = await setup();
  const room = await c.startRoom();
  const inv = await c.invite(room.id, 'maya@zoho.com');
  const j = await join(c, RAJ, c.tokenOf(inv.link));
  assert.equal(j.status, 403);
  assert.equal(j.body.code, 'wrong_email');
  assert.equal(j.body.error, 'This invite is for m***@zoho.com. Sign in with that email.');
  assert.ok(!('knockCode' in j.body) && !('knockPath' in j.body));
  assert.ok(!JSON.stringify(j.body).includes('maya@zoho.com'));
  assert.equal((await c.call('GET', `/${c.code}/cohosts`, { headers: c.host })).body.cohosts.length, 0);
  assert.equal((await join(c, null, c.tokenOf(inv.link))).status, 401);
  assert.equal((await c.pcall(MAYA, 'POST', `/api/invite/${c.tokenOf(inv.link)}/join`, {}, { headers: {} })).status, 403);   // not from our page
});

test('I21 the operator cap holds: a full house joins an invited operator as a moderator, with the line', async () => {
  const c = await setup();
  const room = await c.startRoom();
  await knocked(c, 'One', 'operator'); await knocked(c, 'Two', 'operator');
  const inv = await c.invite(room.id, 'maya@zoho.com', 'operator');
  const j = await join(c, MAYA, c.tokenOf(inv.link));
  assert.equal(j.status, 200);
  assert.equal(j.body.role, 'moderator');
  assert.equal(j.body.notice, 'Operator seats are full. You joined as a moderator.');
  assert.equal(j.body.requested, 'operator');
  const list = await c.call('GET', `/${c.code}/cohosts`, { headers: c.host });
  assert.equal(list.body.cohosts.filter((x) => x.role === 'operator').length, 2);
  // the host can promote them once a seat is free
  const maya = list.body.cohosts.find((x) => x.email === 'maya@zoho.com');
  const one = list.body.cohosts.find((x) => x.name === 'One');
  await c.call('POST', `/${c.code}/remove`, { headers: c.host, body: { id: one.id } });
  const up = await c.call('POST', `/${c.code}/role`, { headers: c.host, body: { id: maya.id, role: 'operator' } });
  assert.equal(up.status, 200);
});

test('I21 a free seat: the operator invite is an operator', async () => {
  const c = await setup();
  const room = await c.startRoom();
  await knocked(c, 'One', 'operator');
  const inv = await c.invite(room.id, 'maya@zoho.com', 'operator');
  assert.equal((await join(c, MAYA, c.tokenOf(inv.link))).body.role, 'operator');
});

test('I10 resend kills the old link and gives a new one', async () => {
  const c = await setup();
  const room = await c.startRoom();
  const inv = await c.invite(room.id, 'maya@zoho.com');
  const r = await c.pcall(ADA, 'POST', c.url(room.id, `/${inv.id}/resend`), {}, { now: c.T + 61000 });
  assert.equal(r.status, 200);
  assert.notEqual(r.body.invite.link, inv.link);
  assert.equal(c.mails.length, 2);
  assert.equal((await look(c, c.tokenOf(inv.link))).status, 404);
  assert.equal((await join(c, MAYA, c.tokenOf(inv.link))).status, 404);
  assert.equal((await join(c, MAYA, c.tokenOf(r.body.invite.link))).status, 200);
  assert.equal((await c.pcall(MAYA, 'POST', c.url(room.id, `/${inv.id}/resend`), {}, { now: c.T + 61000 })).status, 403);   // Maya is an operator now (I42), but the invite is not hers
  assert.equal((await c.pcall(RAJ, 'POST', c.url(room.id, `/${inv.id}/resend`), {}, { now: c.T + 61000 })).status, 404);   // a stranger
});

test('I11 revoke: the link says so and cannot join', async () => {
  const c = await setup();
  const room = await c.startRoom();
  const inv = await c.invite(room.id, 'maya@zoho.com');
  assert.equal((await c.pcall(ADA, 'POST', c.url(room.id, `/${inv.id}/revoke`))).status, 200);
  assert.equal((await look(c, c.tokenOf(inv.link))).body.state, 'revoked');
  const j = await join(c, MAYA, c.tokenOf(inv.link));
  assert.equal(j.status, 409); assert.equal(j.body.state, 'revoked');
  assert.equal((await c.pcall(ADA, 'POST', c.url(room.id, `/${inv.id}/resend`), {}, { now: c.T + 61000 })).status, 409);
  assert.deepEqual((await c.view(room.id)).invites, []);
});

test('I16 S6 S8 missed: seven days after its date the link says expired, the session cannot start, and nothing is written for it', async () => {
  const c = await setup();
  const at = c.T;
  const p = await c.schedule(ADA, { plannedAt: at });
  const inv = await c.invite(p.id, 'maya@zoho.com');
  const tok = c.tokenOf(inv.link);
  assert.equal((await look(c, tok)).body.state, 'planned');
  assert.equal((await c.pcall(null, 'GET', `/api/invite/${tok}`, {}, { now: at + 7 * R.DAY })).body.state, 'planned');
  const late = at + 7 * R.DAY + 1;
  assert.equal((await c.pcall(null, 'GET', `/api/invite/${tok}`, {}, { now: late })).body.state, 'expired');
  assert.equal((await c.lib.select('CrewInvite', {}))[0].state, 'pending');   // S5: nothing writes `expired` any more
  const start = await c.save(ADA, { session: p.id, started: late }, { now: late });
  assert.equal(start.status, 409); assert.equal(start.body.code, 'missed');
  assert.equal((await c.pcall(ADA, 'POST', c.url(p.id), { email: 'x@y.org' }, { now: late })).status, 409);
  const v = await c.view(p.id, ADA, { now: late });
  assert.equal(v.session.state, 'missed'); assert.equal(v.invites[0].state, 'missed');   // I49
});

test('I29 S18 End ends the session; the link then says so, and it cannot be started or cancelled again', async () => {
  const c = await setup();
  const room = await c.startRoom();
  const inv = await c.invite(room.id, 'maya@zoho.com');
  const tok = c.tokenOf(inv.link);
  await join(c, MAYA, tok);
  assert.equal((await c.save(ADA)).status, 200);
  assert.equal((await look(c, tok)).body.state, 'live');   // saving an open session changes nothing
  assert.equal((await c.end()).status, 200);
  assert.equal((await look(c, tok)).body.state, 'ended');
  const j = await join(c, MAYA, tok);
  assert.equal(j.status, 409); assert.equal(j.body.state, 'ended'); assert.equal(j.body.error, 'This session has ended.');
  assert.equal((await c.view(room.id)).session.state, 'ended');
  assert.equal((await c.pcall(ADA, 'POST', `/api/library/sessions/${room.id}/cancel`)).status, 409);
  const reuse = await c.save(ADA, { session: room.id, started: c.T });
  assert.equal(reuse.status, 409); assert.equal(reuse.body.code, 'used');   // I30, S11
  assert.deepEqual((await c.upcoming(ADA)).sessions, []);
});

test('I28 a skipped scheduled session stays scheduled when another starts, and ends nothing', async () => {
  const c = await setup();
  const planned = await c.schedule(ADA, { title: 'Skipped' });
  const inv = await c.invite(planned.id, 'maya@zoho.com');
  const room = await c.startRoom('Other');
  assert.notEqual(room.id, planned.id);
  const j = await join(c, MAYA, c.tokenOf(inv.link));
  assert.equal(j.status, 409); assert.equal(j.body.state, 'planned');
  await c.end();
  assert.equal((await c.view(planned.id)).session.state, 'scheduled');
  assert.equal((await c.view(room.id)).session.state, 'ended');
});

test('I3 limits on scheduled sessions and invites', async () => {
  const c = await setup();
  for (let i = 0; i < R.MAX_OPEN_SESSIONS; i++) await c.lib.insert('LibSession', { owner_id: '1', planner_id: '1', planned_at: c.T, started: 0, ended: 0, cancelled: 0, title: 't' });
  assert.equal((await c.pcall(ADA, 'POST', '/api/library/sessions/schedule', { title: 'one too many' })).status, 409);
  const d = await setup();
  const p = await d.schedule(ADA, { title: 'Big' });
  for (let i = 0; i < R.MAX_INVITES; i++) assert.equal((await d.pcall(ADA, 'POST', d.url(p.id), { email: `p${i}@x.org`, send: false })).status, 200);
  assert.equal((await d.pcall(ADA, 'POST', d.url(p.id), { email: 'late@x.org', send: false })).status, 409);
});

test('I25 limits: a wrong token counts as a miss, and a blocked address is refused', async () => {
  const c = await setup();
  const { makeLimits } = require('../appsail/limits');
  const limits = makeLimits();
  for (let i = 0; i < 15; i++) await c.pcall(null, 'GET', `/api/invite/${'a'.repeat(63)}${i % 10}`, {}, { limits, ip: '5.5.5.5', now: 1 });
  assert.equal((await c.pcall(null, 'GET', `/api/invite/${'a'.repeat(64)}`, {}, { limits, ip: '5.5.5.5', now: 1 })).status, 429);
});

test('routes that are not ours fall through; the /api/plans routes are gone (S22, S31)', async () => {
  const c = await setup();
  for (const [method, path] of [['GET', '/api/library/sessions'], ['GET', '/api/plans'], ['POST', '/api/plans'], ['POST', '/api/plans/invited/1/plan'], ['POST', '/api/plans/live/1'], ['POST', '/api/plans/1/start']]) assert.equal(await c.sessions.handle({ method, path, req: { headers: {} } }), null, path);
  assert.equal((await c.pcall(ADA, 'DELETE', '/api/library/sessions/schedule')).status, 405);
});

test('I32 S28 invitedTo: the sessions someone else made that I am invited to, and my own door in', async () => {
  const c = await setup();
  const later = await c.schedule(ADA, { title: 'Later', plannedAt: c.T + 3 * R.DAY });
  const room = await c.startRoom('Live one');
  await c.invite(later.id, 'Maya@zoho.com', 'moderator');
  const inv = await c.invite(room.id, 'maya@zoho.com', 'operator');
  await c.invite(room.id, 'raj@zoho.com', 'moderator');
  const mine = await c.upcoming(ADA);
  assert.deepEqual(mine.invitedTo, []); assert.deepEqual(mine.hosting, []);   // the owner's own are in `sessions`
  const got = await c.upcoming(MAYA);
  assert.deepEqual(got.sessions, []);
  assert.deepEqual(got.invitedTo.map((x) => [x.title, x.state, x.role, x.inviteState, x.ownerName]), [['Live one', 'live', 'operator', 'pending', 'Ada Lovelace'], ['Later', 'scheduled', 'moderator', 'pending', 'Ada Lovelace']]);
  assert.equal(got.invitedTo[0].plannedAt, room.plannedAt);
  assert.equal(got.invitedTo[0].session, room.id);
  assert.ok(!JSON.stringify(got).includes('token'));
  // someone else's invite id is not a door for me, and an unlive session is not either
  assert.equal((await c.pcall(RAJ, 'POST', `/api/invites/${inv.id}/join`)).status, 404);
  assert.equal((await c.pcall(MAYA, 'POST', `/api/invites/${got.invitedTo[1].id}/join`)).status, 409);
  const j = await c.pcall(MAYA, 'POST', `/api/invites/${inv.id}/join`);
  assert.equal(j.status, 200); assert.equal(j.body.role, 'operator'); assert.equal(j.body.code, c.code); assert.equal(j.body.session, room.id);
  assert.equal((await c.upcoming(MAYA)).invitedTo[0].inviteState, 'joined');
  assert.equal((await c.pcall(MAYA, 'POST', `/api/invites/${inv.id}/join`, {}, { headers: {} })).status, 403);
  // revoked, ended and missed ones drop out
  await c.pcall(ADA, 'POST', c.url(later.id, `/${(await c.lib.select('CrewInvite', { session: later.id }))[0].id}/revoke`));
  await c.end();
  assert.deepEqual((await c.upcoming(MAYA)).invitedTo, []);
});

test('I33 a person the host removed cannot come back through their invite; a new invite can', async () => {
  const c = await setup();
  const room = await c.startRoom();
  const inv = await c.invite(room.id, 'maya@zoho.com', 'operator');
  const other = await c.invite(room.id, 'raj@zoho.com', 'moderator');
  const j = await join(c, MAYA, c.tokenOf(inv.link));
  assert.equal(j.status, 200);
  const rm = await c.call('POST', `/${c.code}/remove`, { headers: c.host, body: { id: j.body.id } });
  assert.equal(rm.status, 200);
  await new Promise((r) => setImmediate(r));
  const again = await join(c, MAYA, c.tokenOf(inv.link));
  assert.equal(again.status, 403); assert.equal(again.body.error, 'The host removed you from this session.');
  const byId = await c.pcall(MAYA, 'POST', `/api/invites/${inv.id}/join`);
  assert.equal(byId.status, 403); assert.equal(byId.body.error, 'The host removed you from this session.');
  assert.equal((await look(c, c.tokenOf(inv.link))).body.state, 'revoked');
  assert.equal((await c.call('GET', `/${c.code}/cohosts`, { headers: c.host })).body.cohosts.length, 0);
  assert.deepEqual((await c.upcoming(MAYA)).invitedTo, []);
  assert.equal((await c.pcall(ADA, 'POST', c.url(room.id, `/${inv.id}/resend`), {}, { now: c.T + 61000 })).status, 409);
  // the other invitee is untouched
  assert.equal((await join(c, RAJ, c.tokenOf(other.link))).status, 200);
  // the host invites Maya again: a new invite, a new link, and she is in
  const fresh = await c.invite(room.id, 'maya@zoho.com', 'moderator');
  assert.notEqual(fresh.id, inv.id);
  assert.equal((await join(c, MAYA, c.tokenOf(fresh.link))).status, 200);
});

// ---- I34 to I37: the planner picks a Host
const MEERA = { user_id: 9, email_id: 'meera@zoho.com', first_name: 'Meera', last_name: 'Iyer' };
const withHost = async (c, host = 'meera@zoho.com', extra = {}) => (await c.pcall(ADA, 'POST', '/api/library/sessions/schedule', { title: 'Hosted', plannedAt: c.T, mode: 'stage', host, ...extra })).body;
const macHeaders = (c) => ({ ...PAGE, ...c.mac });

test('I34 I35 a session has a Host: default the planner, set by email, the host is told by mail', async () => {
  const c = await setup();
  const plain = (await c.pcall(ADA, 'POST', '/api/library/sessions/schedule', { title: 'Mine', plannedAt: c.T })).body;
  assert.equal(plain.session.host, null); assert.ok(!('hostMail' in plain));
  assert.equal((await c.schedule(ADA, { title: 'x', host: 'ada@x.org' })).host, null, 'the planner as host is no host');
  assert.equal((await c.pcall(ADA, 'POST', '/api/library/sessions/schedule', { title: 'x', host: 'nope' })).status, 400);
  const made = await withHost(c, { email: 'Meera@Zoho.com', name: 'Meera' });
  assert.deepEqual(made.session.host, { email: 'meera@zoho.com', name: 'Meera' });
  assert.equal(made.hostMail, 'sent');
  const m = c.mails.at(-1);
  assert.equal(m.to, 'meera@zoho.com');
  assert.equal(m.subject, 'Ada Lovelace asked you to host Hosted');
  assert.match(m.text, /https:\/\/gr\.test\/app\/scheduled\//);
  assert.ok(!/\u2014/.test(m.text + m.subject));
  // soft: no sender set up
  const d = await setup({ mailFrom: '' });
  assert.equal((await withHost(d)).hostMail, 'needs_mail');
  const e = await setup({ mailThrows: true });
  const soft = await withHost(e);
  assert.equal(soft.hostMail, 'failed'); assert.equal(soft.session.host.email, 'meera@zoho.com');
  // changing it on a scheduled session tells the new host
  const id = made.session.id;
  const patch = (body) => c.pcall(ADA, 'PATCH', `/api/library/sessions/${id}`, body);
  const ren = await patch({ host: 'raj@zoho.com' });
  assert.equal(ren.status, 200); assert.equal(ren.body.session.host.email, 'raj@zoho.com'); assert.equal(ren.body.hostMail, 'sent');
  assert.equal(c.mails.at(-1).to, 'raj@zoho.com');
  const same = await patch({ title: 'Hosted too', plannedAt: c.T });
  assert.equal(same.body.session.host.email, 'raj@zoho.com'); assert.ok(!('hostMail' in same.body));
  assert.equal((await patch({ host: '' })).body.session.host, null);
});

test('I36 the host sees it under hosting, starts it and becomes its owner; a stranger cannot', async () => {
  const c = await setup();
  const made = (await withHost(c)).session;
  const inv = await c.invite(made.id, 'maya@zoho.com', 'operator');
  const got = await c.upcoming(MEERA);
  assert.deepEqual(got.sessions, []);
  assert.equal(got.hosting.length, 1);
  const h = got.hosting[0];
  assert.deepEqual({ ...h, invites: undefined }, { id: made.id, title: 'Hosted', plannedAt: c.T, state: 'scheduled', stateWord: '', mode: 'stage', ownerName: 'Ada Lovelace', invites: undefined, canStart: true });
  assert.deepEqual(h.invites.map((i) => [i.email, i.role, i.state]), [['maya@zoho.com', 'operator', 'pending']]);
  assert.ok(!('link' in h.invites[0]));
  assert.deepEqual((await c.upcoming(ADA)).hosting, []);
  assert.equal((await c.upcoming(RAJ)).hosting.length, 0);
  // a stranger: no start, no view (S23)
  assert.equal((await c.save(RAJ, { session: made.id })).status, 404);
  assert.equal((await c.pcall(RAJ, 'GET', c.url(made.id))).status, 404);
  // the host starts it, from the Mac
  const s = await c.save(MEERA, { session: made.id });
  assert.equal(s.status, 200); assert.equal(s.body.id, made.id);
  const row = await c.rowOf(made.id);
  assert.equal(row.owner_id, '9'); assert.equal(row.planner_id, '1'); assert.equal(row.host_name, 'Meera Iyer'); assert.equal(row.title, 'Hosted');
  assert.equal((await look(c, c.tokenOf(inv.link))).body.state, 'live');
  assert.equal((await c.upcoming(MEERA)).sessions[0].state, 'live');
  assert.equal((await c.upcoming(ADA)).sessions[0].state, 'live');   // the planner keeps seeing it (S15)
  // the planner can start their own hosted session too, and then owns it
  const p2 = (await withHost(c)).session;
  assert.equal((await c.save(ADA, { session: p2.id, started: c.T })).status, 200);
  assert.equal((await c.rowOf(p2.id)).owner_id, '1');
});

test('I36 the host invites, resends and revokes, but cannot cancel, edit or change the host', async () => {
  const c = await setup();
  const made = (await withHost(c)).session;
  const inv = await c.pcall(MEERA, 'POST', c.url(made.id), { email: 'maya@zoho.com', role: 'moderator', send: true });
  assert.equal(inv.status, 200);
  assert.equal(c.mails.at(-1).subject, 'Meera Iyer invited you to run Hosted');
  const id = inv.body.invite.id;
  assert.equal((await c.pcall(MEERA, 'POST', c.url(made.id, `/${id}/resend`), {}, { now: c.T + 61000 })).status, 200);
  assert.equal((await c.pcall(MEERA, 'POST', c.url(made.id, `/${id}/revoke`))).status, 200);
  assert.equal((await c.pcall(MEERA, 'POST', `/api/library/sessions/${made.id}/cancel`)).status, 403);
  assert.ok([403, 404].includes((await c.pcall(MEERA, 'PATCH', `/api/library/sessions/${made.id}`, { title: 'Mine now' })).status));
  assert.equal((await c.pcall(MEERA, 'PATCH', `/api/library/sessions/${made.id}`, { host: 'raj@zoho.com' })).status, 403);
  assert.equal((await c.rowOf(made.id)).title, 'Hosted');
  assert.equal((await c.pcall(RAJ, 'POST', c.url(made.id), { email: 'x@y.org' })).status, 404);
  assert.equal((await c.pcall(ADA, 'POST', `/api/library/sessions/${made.id}/cancel`)).status, 200);   // the planner still can
});

test('I36 changing the host on a live session is refused', async () => {
  const c = await setup();
  const made = (await withHost(c)).session;
  await c.save(MEERA, { session: made.id });
  const r = await c.pcall(ADA, 'PATCH', `/api/library/sessions/${made.id}`, { host: 'raj@zoho.com' });
  assert.equal(r.status, 409);
  assert.equal((await c.rowOf(made.id)).host_email, 'meera@zoho.com');
});

test('S15 the planner gets Can edit when the host starts, and keeps it after the end', async () => {
  const c = await setup();
  const made = (await withHost(c)).session;
  const inv = await c.invite(made.id, 'maya@zoho.com');
  assert.equal((await c.save(MEERA, { session: made.id })).status, 200);
  const ada = (await c.lib.select('LibAccess', { session: made.id })).find((a) => a.email === 'ada@x.org');
  assert.ok(ada, 'the planner has a row at start'); assert.equal(ada.role, 'editor');
  assert.equal((await c.end(MEERA)).status, 200);
  assert.equal((await c.lib.select('LibSession', {})).length, 1);
  assert.equal((await look(c, c.tokenOf(inv.link))).body.state, 'ended');
  const detail = await c.lcall(ADA, 'GET', `/api/library/sessions/${made.id}`, {}, PAGE);
  assert.equal(detail.status, 200); assert.equal(detail.body.session.canEdit, true);
});

test('S15 a planner who starts their own session gets no extra access row', async () => {
  const c = await setup();
  const room = await c.startRoom();
  await c.end();
  const rows = await c.lib.select('LibAccess', { session: room.id });
  assert.equal(rows.filter((a) => a.email === 'ada@x.org').length, 1);
  assert.equal(rows.find((a) => a.email === 'ada@x.org').role, 'owner');
});

// I12 / I35: from the inviter's own Zoho Mail, then the fixed sender, then needs_mail.
const ownMail = (answer) => ({ calls: [], answer });
test('I12 an invite goes out from the inviter\'s own Zoho Mail when their token has the Mail scopes', async () => {
  const own = ownMail(() => ({ status: 'sent', from: 'ada@x.org' }));
  const c = await setup({ own });
  const room = await c.startRoom();
  const inv = await c.invite(room.id, 'maya@zoho.com');
  assert.equal(inv.mail, 'sent'); assert.equal(inv.mailFrom, 'ada@x.org');
  assert.equal(c.mails.length, 0, 'the fixed sender was not used');
  assert.equal(own.calls[0].to, 'maya@zoho.com'); assert.equal(own.calls[0].me.email, 'ada@x.org');
  assert.ok(own.calls[0].html.includes(inv.link.replace(/&/g, '&amp;')) || own.calls[0].html.includes(inv.link));
  assert.equal((await c.view(room.id)).invites[0].mail, 'sent');
});
test('I12 their own mail failing falls back to the fixed sender, else failed', async () => {
  const c = await setup({ own: ownMail(() => ({ status: 'failed' })) });
  const room = await c.startRoom();
  const inv = await c.invite(room.id, 'maya@zoho.com');
  assert.equal(inv.mail, 'sent'); assert.ok(!('mailFrom' in inv)); assert.equal(c.mails.length, 1);
  const d = await setup({ mailFrom: '', own: ownMail(() => ({ status: 'failed' })) });
  assert.equal((await d.invite((await d.startRoom()).id, 'maya@zoho.com')).mail, 'failed');
  const t = await setup({ mailFrom: '', own: ownMail(() => { throw new Error('boom'); }) });
  assert.equal((await t.invite((await t.startRoom()).id, 'maya@zoho.com')).mail, 'failed');
});
test('I12 no Mail scopes: the fixed sender when set, else needs_mail; send:false stays not_set_up', async () => {
  const a = await setup({ own: ownMail(() => ({ status: 'no_scope' })) });
  assert.equal((await a.invite((await a.startRoom()).id, 'maya@zoho.com')).mail, 'sent'); assert.equal(a.mails.length, 1);
  const b = await setup({ mailFrom: '', own: ownMail(() => ({ status: 'no_scope' })) });
  const room = await b.startRoom();
  assert.equal((await b.invite(room.id, 'maya@zoho.com')).mail, 'needs_mail');
  assert.equal((await b.pcall(ADA, 'POST', b.url(room.id), { email: 'raj@zoho.com', send: false })).body.invite.mail, 'not_set_up');
});
test('I35 the host mail goes from the planner\'s own Zoho Mail too', async () => {
  const own = ownMail(() => ({ status: 'sent', from: 'ada@x.org' }));
  const c = await setup({ mailFrom: '', own });
  const made = await withHost(c);
  assert.equal(made.hostMail, 'sent'); assert.equal(made.hostMailFrom, 'ada@x.org');
  assert.equal(own.calls[0].to, 'meera@zoho.com');
});

// ---- crew-signin-only.md: presenter invites walk into the stage's presenter room

test('presenter invite: roles allowed, mail says presenter, it lists under invitedTo', async () => {
  const c = await setup();
  const room = await c.startRoom();
  const inv = await c.invite(room.id, 'maya@zoho.com', 'presenter');
  assert.equal(inv.role, 'presenter');
  assert.match(c.mails.at(-1).subject, /invited you to present in Optics/);
  assert.match(c.mails.at(-1).text, /Presenter/);
  assert.equal((await c.pcall(ADA, 'POST', c.url(room.id), { email: 'raj@zoho.com', role: 'boss' })).status, 400);
  const mine = (await c.upcoming(MAYA)).invitedTo;
  assert.equal(mine.length, 1); assert.equal(mine[0].role, 'presenter'); assert.equal(mine[0].state, 'live');
});

test('presenter invite: the link join admits into the stage room (no knock, no crew seat), the token then works like an allowed knock', async () => {
  const c = await setup();
  const room = await c.startRoom();
  const inv = await c.invite(room.id, 'maya@zoho.com', 'presenter');
  const j = await join(c, MAYA, c.tokenOf(inv.link));
  assert.equal(j.status, 200);
  assert.equal(j.body.role, 'presenter'); assert.equal(j.body.path, '/present/');
  assert.equal(j.body.presenterCode, c.code); assert.equal(j.body.code, c.code);
  assert.match(j.body.presenterToken, /^[0-9a-f]{64}$/);
  assert.ok(!('cohostToken' in j.body));
  assert.equal(j.body.slot, 1);
  // the crew room took nobody
  assert.equal((await c.call('GET', `/${c.code}/cohosts`, { headers: c.host })).body.cohosts.length, 0);
  // the host hears `joined` from slot 1
  const sigs = (await c.scall('GET', `/${c.code}/signals`, { headers: c.host, query: { role: 'host', after: '0' } })).body.signals;
  assert.ok(sigs.some((s) => s.type === 'joined' && !s.from));
  // the knock check and the rejoin the presenter page does
  const t = j.body.presenterToken;
  assert.equal((await c.scall('GET', `/${c.code}/knock`, { query: { t } })).body.state, 'allowed');
  const again = await c.scall('POST', '/join', { body: { presenterCode: c.code, presenterToken: t } });
  assert.equal(again.status, 200); assert.equal(again.body.presenterToken, t);
  assert.equal((await c.scall('GET', `/${c.code}/signals`, { query: { role: 'presenter', after: '0', t } })).status, 200);
  // the invite is now joined
  const mine = (await c.upcoming(MAYA)).invitedTo;
  assert.equal(mine[0].inviteState, 'joined');
});

test('presenter invite: the invited-id door is the same, a second device of the same account takes over its own slot', async () => {
  const c = await setup();
  const room = await c.startRoom();
  await c.invite(room.id, 'maya@zoho.com', 'presenter');
  const id = (await c.upcoming(MAYA)).invitedTo[0].id;
  const a = await c.pcall(MAYA, 'POST', `/api/invites/${id}/join`);
  const b = await c.pcall(MAYA, 'POST', `/api/invites/${id}/join`);
  assert.equal(a.status, 200); assert.equal(b.status, 200);
  assert.equal(b.body.slot, 1);   // the same account keeps its slot
  assert.notEqual(a.body.presenterToken, b.body.presenterToken);
  assert.equal((await c.scall('GET', `/${c.code}/knock`, { query: { t: a.body.presenterToken } })).body.state, 'expired');   // the older device was replaced
  assert.equal((await c.scall('GET', `/${c.code}/knock`, { query: { t: b.body.presenterToken } })).body.state, 'allowed');
});

test('presenter invite: other presenters fill other slots; a fifth is refused; crew seats are untouched', async () => {
  const c = await setup();
  const room = await c.startRoom();
  const people = [MAYA, RAJ, { user_id: 9, email_id: 'p3@zoho.com' }, { user_id: 10, email_id: 'p4@zoho.com' }, { user_id: 11, email_id: 'p5@zoho.com' }];
  const slots = [];
  for (const [i, u] of people.entries()) {
    const inv = await c.invite(room.id, u.email_id, 'presenter');
    const j = await join(c, u, c.tokenOf(inv.link));
    if (i < 4) { assert.equal(j.status, 200); slots.push(j.body.slot); } else { assert.equal(j.status, 409); assert.match(j.body.error, /4 presenters/); }
  }
  assert.deepEqual(slots, [1, 2, 3, 4]);
  // two operators can still be invited in, as the presenters do not count against crew seats
  const o1 = await c.invite(room.id, 'o1@zoho.com', 'operator'); const o2 = await c.invite(room.id, 'o2@zoho.com', 'operator');
  assert.equal((await join(c, { user_id: 21, email_id: 'o1@zoho.com' }, c.tokenOf(o1.link))).body.role, 'operator');
  assert.equal((await join(c, { user_id: 22, email_id: 'o2@zoho.com' }, c.tokenOf(o2.link))).body.role, 'operator');
});

test('presenter invite: wrong email offers the knock with the presenter code while the room is open; not live, signed out, removed behave as for crew', async () => {
  const c = await setup();
  const room = await c.startRoom();
  const inv = await c.invite(room.id, 'maya@zoho.com', 'presenter');
  const w = await join(c, RAJ, c.tokenOf(inv.link));
  assert.equal(w.status, 403); assert.equal(w.body.code, 'wrong_email');
  assert.equal(w.body.knockCode, c.code); assert.equal(w.body.knockPath, '/present/');
  assert.equal(w.body.error, 'This invite is for m***@zoho.com. Sign in with that email, or knock to join.');
  assert.ok(!JSON.stringify(w.body).includes('maya@zoho.com'));
  assert.equal((await join(c, null, c.tokenOf(inv.link))).status, 401);
  // the stage room is not open (the Mac has not started Stage): the invited person is told, nobody is admitted, no knock is offered to others
  c.stage.closeRoom(c.code, ROOM_NOW);
  const closed = await join(c, MAYA, c.tokenOf(inv.link));
  assert.equal(closed.status, 409);
  const w2 = await join(c, RAJ, c.tokenOf(inv.link));
  assert.equal(w2.status, 403); assert.ok(!('knockCode' in w2.body));
  // a planned (not live) plan
  const planned = await c.schedule(ADA, { title: 'Later', plannedAt: c.T + 3600000 });
  const later = await c.invite(planned.id, 'maya@zoho.com', 'presenter');
  assert.equal((await join(c, MAYA, c.tokenOf(later.link))).status, 409);
});

test('old links: a crew invite still goes to the crew room, and a presenter invite never takes a crew seat', async () => {
  const c = await setup();
  const room = await c.startRoom();
  const inv = await c.invite(room.id, 'maya@zoho.com', 'moderator');
  const j = await join(c, MAYA, c.tokenOf(inv.link));
  assert.equal(j.status, 200); assert.equal(j.body.role, 'moderator'); assert.ok(j.body.cohostToken); assert.ok(!('presenterToken' in j.body));
});

test('crew-signin-only: a code takes no new crew knock (410 invite_only); a token allowed before the change still rejoins', async () => {
  const c = await setup();
  const strict = makeCohost({ randomBytes: crypto.randomBytes, setInterval: noTimers, startSeq: 0, requireSignIn: true, clock: () => ROOM_NOW });
  const call = (method, path, o = {}) => strict.handle({ method, path: '/api/cohost' + path, headers: o.headers || {}, query: {}, body: o.body, raw: null, store: c.store, now: ROOM_NOW, ip: '1.1.1.1', limits: null, notify: () => {}, user: async () => null });
  await call('POST', `/${c.code}/open`, { headers: c.host, body: {} });
  for (const body of [{ code: c.code, name: 'Ravi' }, { code: '000000', name: 'Ravi' }, { name: 'x' }, { code: c.code, cohostToken: 'nope' }]) {
    const r = await call('POST', '/join', { body });
    assert.equal(r.status, 410, JSON.stringify(body));
    assert.equal(r.body.code, 'invite_only');
    assert.equal(r.body.error, 'The crew joins by invite now. Ask the host to add your email.');
  }
  // a live session survives the deploy: a token that is already allowed (here made by an invite, the same state an old knock's admit leaves) rejoins by code
  const key = require('../appsail/ledger-rules').sessionKey(c.store.sessions[c.aud]);
  const inRoom = await strict.joinInvited({ key, user: { userId: 'u9', email: 'old@x.org', name: 'Old' }, role: 'moderator', now: ROOM_NOW });
  assert.equal(inRoom.ok, true);
  const back = await call('POST', '/join', { body: { code: c.code, cohostToken: inRoom.cohostToken } });
  assert.equal(back.status, 200); assert.equal(back.body.cohostToken, inRoom.cohostToken); assert.equal(back.body.role, 'moderator');
});

test('presenter invite: a presenter the host let in by knock keeps slot 1; the invited one takes slot 2; the host can kick the invited one', async () => {
  const c = await setup();
  const room = await c.startRoom();
  const k = await c.scall('POST', '/join', { body: { presenterCode: c.code, name: 'Knocker' } });
  assert.equal((await c.scall('POST', `/${c.code}/admit`, { headers: c.host, body: { id: k.body.knockId, allow: true } })).status, 200);
  const inv = await c.invite(room.id, 'maya@zoho.com', 'presenter');
  const j = await join(c, MAYA, c.tokenOf(inv.link));
  assert.equal(j.body.slot, 2);
  assert.equal((await c.scall('GET', `/${c.code}/knock`, { query: { t: k.body.presenterToken } })).body.state, 'allowed');   // the knocker is untouched
  const kick = await c.scall('POST', `/${c.code}/kick`, { headers: c.host, body: { role: 'presenter2' } });
  assert.equal(kick.body.removed, true);
  assert.equal((await c.scall('GET', `/${c.code}/knock`, { query: { t: j.body.presenterToken } })).body.state, 'expired');
});

test('I29 the server ending a lost session (host silent 10 min) ends the session, and its link says so', async () => {
  const c = await setup();
  const room = await c.startRoom();
  const inv = await c.invite(room.id, 'maya@zoho.com');
  const tok = c.tokenOf(inv.link);
  await join(c, MAYA, tok);
  assert.equal((await look(c, tok)).body.state, 'live');
  const row = await c.rowOf(room.id);
  assert.ok(row.session_key);
  assert.equal(await c.library.endedByServer({ key: row.session_key, at: c.T - 1000, lib: c.lib }), 1);
  assert.equal((await look(c, tok)).body.state, 'ended');
  assert.equal((await c.view(room.id)).session.state, 'unexpected');   // the row says why it ended (ended_by lost)
  assert.equal(Number((await c.rowOf(room.id)).ended), c.T - 1000);
  assert.equal((await join(c, MAYA, tok)).status, 409);
});

// ---- I42: an operator invites moderators and presenters; the owner's console invites on the row
test('I42 an operator can invite a moderator and a presenter, never an operator, and the mail names the operator', async () => {
  const c = await setup();
  const room = await c.startRoom();
  const inv = await c.invite(room.id, 'maya@zoho.com', 'operator');
  await join(c, MAYA, c.tokenOf(inv.link));
  const opCall = (path, body) => c.pcall(MAYA, 'POST', path, body);
  const m = await opCall(c.url(room.id), { email: 'raj@zoho.com', role: 'moderator', send: true });
  assert.equal(m.status, 200); assert.equal(m.body.invite.role, 'moderator'); assert.equal(m.body.invite.mail, 'sent');
  const last = c.mails[c.mails.length - 1];
  assert.match(last.subject, /^Maya invited you/); assert.equal(last.to, 'raj@zoho.com');
  const pr = await opCall(c.url(room.id), { email: 'pat@zoho.com', role: 'presenter', send: false });
  assert.equal(pr.status, 200); assert.equal(pr.body.invite.role, 'presenter');
  const no = await opCall(c.url(room.id), { email: 'zed@zoho.com', role: 'operator', send: false });
  assert.equal(no.status, 403); assert.equal(no.body.error, "Only the session's owner can invite operators.");
  const rows = await c.lib.select('CrewInvite', {});
  assert.equal(rows.find((r) => r.email === 'raj@zoho.com').invited_by, '7');
  assert.equal(rows.some((r) => r.email === 'zed@zoho.com'), false);
  // the owner's own rules are unchanged: the owner can still invite an operator
  assert.equal((await c.pcall(ADA, 'POST', c.url(room.id), { email: 'zed@zoho.com', role: 'operator', send: false })).status, 200);
});

test('I42 a moderator cannot invite, and an operator who only found the plan by id sees nothing else of it', async () => {
  const c = await setup();
  const room = await c.startRoom();
  const mod = await c.invite(room.id, 'raj@zoho.com', 'moderator');
  await join(c, RAJ, c.tokenOf(mod.link));
  assert.equal((await c.pcall(RAJ, 'POST', c.url(room.id), { email: 'x@zoho.com', role: 'moderator', send: false })).status, 404);
  const op = await c.invite(room.id, 'maya@zoho.com', 'operator');
  await join(c, MAYA, c.tokenOf(op.link));
  assert.equal((await c.pcall(MAYA, 'POST', `/api/library/sessions/${room.id}/cancel`)).status, 404);
  assert.equal((await c.pcall(MAYA, 'PATCH', `/api/library/sessions/${room.id}`, { plannedAt: c.T + 1000 })).status, 404);
  assert.equal((await c.save(MAYA, { session: room.id, started: c.T })).status, 404);
  // an operator who has not joined a LIVE session has no right yet
  const op2 = await c.invite(room.id, 'lee@zoho.com', 'operator');
  assert.equal((await c.pcall({ user_id: 9, email_id: 'lee@zoho.com', first_name: 'Lee' }, 'POST', c.url(room.id), { email: 'q@zoho.com', role: 'moderator', send: false })).status, 404);
  assert.ok(op2);
});

test('I42 an operator revokes only the invites they sent, and sees only those', async () => {
  const c = await setup();
  const room = await c.startRoom();
  const op = await c.invite(room.id, 'maya@zoho.com', 'operator');
  await join(c, MAYA, c.tokenOf(op.link));
  const mine = (await c.pcall(MAYA, 'POST', c.url(room.id), { email: 'raj@zoho.com', role: 'moderator', send: false })).body.invite;
  const owners = await c.invite(room.id, 'pat@zoho.com', 'presenter');
  const view = await c.view(room.id, MAYA);
  assert.deepEqual(view.invites.map((i) => [i.email, i.mine, 'link' in i]), [['maya@zoho.com', false, false], ['raj@zoho.com', true, false], ['pat@zoho.com', false, false]].sort((a, b) => view.invites.findIndex((i) => i.email === a[0]) - view.invites.findIndex((i) => i.email === b[0])));   // I46: all of them, only theirs are `mine`, never a link
  assert.equal((await c.pcall(MAYA, 'POST', c.url(room.id, `/${owners.id}/revoke`))).status, 403);
  assert.equal((await c.pcall(MAYA, 'POST', c.url(room.id, `/${owners.id}/resend`), {}, { now: c.T + 61000 })).status, 403);
  assert.equal((await c.pcall(MAYA, 'POST', c.url(room.id), { email: 'pat@zoho.com', role: 'moderator', send: false })).status, 409);   // not theirs to rewrite
  assert.equal((await c.pcall(MAYA, 'POST', c.url(room.id, `/${mine.id}/resend`), {}, { now: c.T + 61000 })).status, 200);
  assert.equal((await c.pcall(MAYA, 'POST', c.url(room.id, `/${mine.id}/revoke`))).status, 200);
  assert.equal((await c.lib.select('CrewInvite', { id: mine.id }))[0].state, 'revoked');
});

test('I42 S22 the operator console takes the session from its join answer; anyone else gets 404', async () => {
  const c = await setup();
  const room = await c.startRoom();
  const op = await c.invite(room.id, 'maya@zoho.com', 'operator');
  const j = await join(c, MAYA, c.tokenOf(op.link));
  assert.equal(j.body.session, room.id);
  const r = await c.pcall(MAYA, 'GET', c.url(j.body.session));
  assert.equal(r.status, 200); assert.equal(r.body.session.id, room.id); assert.deepEqual(r.body.canInvite, ['moderator', 'presenter']);
  assert.equal((await c.pcall(RAJ, 'GET', c.url(room.id))).status, 404);
  const mod = await c.invite(room.id, 'raj@zoho.com', 'moderator');
  await join(c, RAJ, c.tokenOf(mod.link));
  assert.equal((await c.pcall(RAJ, 'GET', c.url(room.id))).status, 404);   // moderators get no invite right
});

test('I43 the owner invites on the live session row itself, all three roles, and no second row appears', async () => {
  const c = await setup();
  const id = (await c.save(ADA)).body.id;
  assert.equal((await c.pcall(MAYA, 'GET', c.url(id))).status, 404);   // not the owner
  const v = await c.view(id);
  assert.deepEqual(v.canInvite, ['operator', 'moderator', 'presenter']); assert.equal(v.session.state, 'live');
  for (const role of ['operator', 'moderator', 'presenter']) assert.equal((await c.pcall(ADA, 'POST', c.url(id), { email: role + '@zoho.com', role, send: false })).status, 200);
  assert.equal((await c.lib.select('LibSession', {})).length, 1);
});

test('I42 an operator invite that joined as a moderator (operator seats full) has no invite right', async () => {
  const c = await setup();
  const room = await c.startRoom();
  const users = [MAYA, RAJ, { user_id: 9, email_id: 'lee@zoho.com', first_name: 'Lee' }];
  const got = [];
  for (const u of users) { const inv = await c.invite(room.id, u.email_id, 'operator'); got.push((await join(c, u, c.tokenOf(inv.link))).body); }
  assert.deepEqual(got.map((g) => g.role), ['operator', 'operator', 'moderator']);   // Lee asked for operator, holds moderator
  const ask = (u) => c.pcall(u, 'POST', c.url(room.id), { email: 'zed@zoho.com', role: 'moderator', send: false });
  assert.equal((await ask(MAYA)).status, 200);
  assert.equal((await ask(users[2])).status, 404);
  assert.equal((await c.pcall(users[2], 'GET', c.url(room.id))).status, 404);
});

test('I45 resend: once a minute per invite, with the wait in the answer; the list says when it was sent', async () => {
  const c = await setup();
  const room = await c.startRoom();
  const inv = await c.invite(room.id, 'maya@zoho.com', 'moderator');
  const url = c.url(room.id, `/${inv.id}/resend`);
  assert.equal(inv.sentAt, c.T);
  const soon = await c.pcall(ADA, 'POST', url, {}, { now: c.T + 20000 });
  assert.equal(soon.status, 429);
  assert.equal(soon.body.retryAfter, 40);
  assert.match(soon.body.error, /40 seconds/);
  assert.equal(c.mails.length, 1);   // nothing went out, the link did not change
  assert.equal((await join(c, MAYA, c.tokenOf(inv.link))).status, 200);
  const later = await c.pcall(ADA, 'POST', url, {}, { now: c.T + 61000 });
  assert.equal(later.status, 200);
  assert.equal(later.body.invite.sentAt, c.T + 61000);
  assert.equal((await c.pcall(ADA, 'POST', url, {}, { now: c.T + 62000 })).status, 429);   // the clock restarted
  assert.equal((await c.view(room.id, ADA, { now: c.T + 62000 })).invites[0].sentAt, c.T + 61000);
});

test('I46 every change to an invite pushes "invites changed" for the live room, and each invite says who sent it', async () => {
  const c = await setup();
  const room = await c.startRoom();
  c.pushed.length = 0;   // the start itself told the room
  const key = (await c.rowOf(room.id)).session_key;
  const inv = await c.invite(room.id, 'maya@zoho.com', 'operator');
  assert.deepEqual(c.pushed, [key]);   // made
  assert.equal(inv.by, 'Ada Lovelace');
  assert.equal((await c.pcall(ADA, 'POST', c.url(room.id, `/${inv.id}/resend`), {}, { now: c.T + 61000 })).status, 200);
  assert.equal(c.pushed.length, 2);   // sent again
  assert.equal((await c.pcall(ADA, 'POST', c.url(room.id, `/${inv.id}/resend`), {}, { now: c.T + 62000 })).status, 429);
  assert.equal(c.pushed.length, 2);   // a refused resend changes nothing
  const link = (await c.pcall(ADA, 'POST', c.url(room.id, `/${inv.id}/resend`), {}, { now: c.T + 130000 })).body.invite.link;
  assert.equal((await join(c, MAYA, c.tokenOf(link))).status, 200);
  assert.equal(c.pushed.length, 4);   // sent again, then joined
  const mine = (await c.pcall(MAYA, 'POST', c.url(room.id), { email: 'raj@zoho.com', role: 'moderator', send: false })).body.invite;
  assert.equal(c.pushed.length, 5);   // an operator's invite
  assert.equal(mine.by, 'Maya');
  const listed = await c.view(room.id);
  assert.deepEqual(listed.invites.map((i) => [i.email, i.by]), [['maya@zoho.com', 'Ada Lovelace'], ['raj@zoho.com', 'Maya']]);
  assert.equal((await c.pcall(MAYA, 'POST', c.url(room.id, `/${mine.id}/revoke`))).status, 200);
  assert.equal(c.pushed.length, 6);   // withdrawn
  await c.sessions.onRemoved({ lib: c.lib, key, user: { email: 'maya@zoho.com' } });
  assert.equal(c.pushed.length, 7);   // the host removed a joined person
});

// ---- I49 missed invites: "Didn't join", Share recording, the join page after the end
async function endedWith(c, ...emails) {
  const opts = typeof emails[emails.length - 1] === 'object' && !Array.isArray(emails[emails.length - 1]) ? emails.pop() : {};
  const room = await c.startRoom();
  const invs = [];
  for (const [email, role] of emails) invs.push(await c.invite(room.id, email, role));
  await c.end();
  const row = await c.rowOf(room.id);
  if (!opts.unrecorded) await c.lib.insert('LibPackage', { session: String(row.id), state: 'ready', committed: 5, length_s: 120, folder_id: 'f' });   // a real recording
  return { room, invs, row };
}
const share = (c, id, inv, user = ADA) => c.pcall(user, 'POST', c.url(id, `/${inv}/share-recording`));

test('I49 S8 invite words per session state: ended says missed, cancelled says cancelled, past seven days missed; joined stays joined; revoked is gone; live stays pending', async () => {
  const c = await setup();
  const room = await c.startRoom();
  const a = await c.invite(room.id, 'maya@zoho.com', 'moderator'), g = await c.invite(room.id, 'gone@zoho.com', 'moderator');
  await c.invite(room.id, 'raj@zoho.com', 'moderator');
  await join(c, MAYA, c.tokenOf(a.link));
  await c.pcall(ADA, 'POST', c.url(room.id, `/${g.id}/revoke`));
  assert.deepEqual((await c.view(room.id)).invites.map((i) => i.state).sort(), ['joined', 'pending']);
  await c.end();
  const p = await c.view(room.id);
  assert.equal(p.session.state, 'ended');
  assert.deepEqual(p.invites.map((i) => [i.email, i.state]).sort(), [['maya@zoho.com', 'joined'], ['raj@zoho.com', 'missed']]);
  assert.equal(p.session.invitedCount, 3);
  const pl = await c.schedule(ADA, { title: 'Later', plannedAt: c.T + 3600000 });
  await c.invite(pl.id, 'x@zoho.com', 'moderator');
  assert.equal((await c.view(pl.id)).invites[0].state, 'pending');
  await c.pcall(ADA, 'POST', `/api/library/sessions/${pl.id}/cancel`);
  assert.equal((await c.view(pl.id)).invites[0].state, 'cancelled');
  const old = await c.schedule(ADA, { title: 'Old' });
  await c.invite(old.id, 'y@zoho.com', 'moderator');
  assert.equal((await c.view(old.id, ADA, { now: c.T + 7 * R.DAY + 1 })).invites[0].state, 'missed');
});

test('I49 resend is refused for a missed invite (409, plain words); remove is a plain revoke with no mail', async () => {
  const c = await setup();
  const { room, invs } = await endedWith(c, ['raj@zoho.com', 'moderator']);
  const before = c.mails.length;
  const r = await c.pcall(ADA, 'POST', c.url(room.id, `/${invs[0].id}/resend`));
  assert.equal(r.status, 409); assert.equal(r.body.code, 'missed'); assert.ok(!/[\u2014\u2013]/.test(r.body.error));
  assert.equal(c.mails.length, before);
  const rm = await c.pcall(ADA, 'POST', c.url(room.id, `/${invs[0].id}/revoke`));
  assert.equal(rm.status, 200); assert.equal(c.mails.length, before);
  const p = await c.view(room.id);
  assert.deepEqual(p.invites, []); assert.equal(p.session.invitedCount, 1);   // gone from the list, but it had invites: never "Nobody was invited"
});

test('I49 Share recording: operator invite gets Can edit, moderator and presenter Can view, the share email goes, the row says shared', async () => {
  const c = await setup();
  const { room, invs, row } = await endedWith(c, ['op@zoho.com', 'operator'], ['mod@zoho.com', 'moderator'], ['pre@zoho.com', 'presenter']);
  let p = await c.view(room.id);
  assert.deepEqual(p.recording, { available: true, canShare: true, sessionId: String(row.id) });
  assert.ok(p.invites.every((i) => i.state === 'missed' && !i.recordingShared));
  const mailsBefore = c.mails.length;
  for (const i of invs) { const r = await share(c, room.id, i.id); assert.equal(r.status, 200, JSON.stringify(r.body)); assert.match(r.body.delivery.mail, /^sent/); }
  const acc = await c.lib.select('LibAccess', { session: row.id });
  const role = (e) => acc.find((a) => a.email === e).role;
  assert.equal(role('op@zoho.com'), 'editor'); assert.equal(role('mod@zoho.com'), 'invited'); assert.equal(role('pre@zoho.com'), 'invited');
  assert.equal(c.mails.length, mailsBefore + 3);
  assert.ok(c.mails[c.mails.length - 1].html.includes('/app/session/?id=' + row.id));
  assert.ok((await c.view(room.id)).invites.every((i) => i.recordingShared));
  // again: no second mail
  const again = await share(c, room.id, invs[0].id);
  assert.equal(again.status, 200); assert.equal(c.mails.length, mailsBefore + 3);
});

test('S25 S26 a presenter who joined has no access until the owner shares it', async () => {
  const c = await setup();
  const room = await c.startRoom();
  const inv = await c.invite(room.id, 'maya@zoho.com', 'presenter');
  assert.equal((await join(c, MAYA, c.tokenOf(inv.link))).status, 200);
  await c.end();
  await c.lib.insert('LibPackage', { session: room.id, state: 'ready', committed: 5, length_s: 120, folder_id: 'f' });
  const maya = async () => (await c.lib.select('LibAccess', { session: room.id, email: 'maya@zoho.com' }))[0];
  assert.equal(await maya(), undefined);
  assert.equal((await share(c, room.id, inv.id)).status, 200);
  assert.equal((await maya()).role, 'invited');
});

test('I49 Share recording is hidden and refused when not recorded, not over, joined, or not the owner', async () => {
  const c = await setup();
  const { room, invs, row } = await endedWith(c, ['raj@zoho.com', 'moderator'], ['maya@zoho.com', 'moderator'], { unrecorded: true });
  await c.lib.insert('LibPackage', { session: String(row.id), state: 'ready', committed: 5, length_s: 0, folder_id: 'f' });   // a committed copy with no video: Not recorded
  assert.equal((await c.view(room.id)).recording.available, false);
  const r = await share(c, room.id, invs[0].id);
  assert.equal(r.status, 409); assert.equal(r.body.error, 'This session was not recorded.');
  assert.equal((await c.lib.select('LibAccess', { session: row.id })).length, 1);   // only the owner row
  // a live session: nothing to share yet
  const c2 = await setup();
  const room2 = await c2.startRoom(); const i2 = await c2.invite(room2.id, 'raj@zoho.com', 'moderator');
  assert.equal((await share(c2, room2.id, i2.id)).status, 409);
  assert.equal((await c2.view(room2.id)).recording, undefined);
  // someone who is not the owner never reaches it
  const c3 = await setup();
  const e3 = await endedWith(c3, ['raj@zoho.com', 'moderator']);
  assert.equal((await share(c3, e3.room.id, e3.invs[0].id, MAYA)).status, 404);
});

test('I49 a joined crew invite cannot be sent the recording through this route', async () => {
  const c = await setup();
  const room = await c.startRoom();
  const a = await c.invite(room.id, 'maya@zoho.com', 'moderator');
  await join(c, MAYA, c.tokenOf(a.link));
  await c.end();
  assert.equal((await share(c, room.id, a.id)).status, 409);
});

test('I49 the link after the end names the owner, or links the recording when shared with the signed-in email', async () => {
  const c = await setup();
  const { room, invs, row } = await endedWith(c, ['raj@zoho.com', 'moderator']);
  const tok = c.tokenOf(invs[0].link);
  let j = await join(c, RAJ, tok);
  assert.equal(j.status, 409); assert.equal(j.body.state, 'ended'); assert.equal(j.body.ownerName, 'Ada Lovelace'); assert.equal(j.body.recordingLink, undefined);
  await share(c, room.id, invs[0].id);
  j = await join(c, RAJ, tok);
  assert.equal(j.status, 409); assert.ok(j.body.recordingLink.endsWith('/app/session/?id=' + row.id));
  assert.equal((await join(c, MAYA, tok)).body.recordingLink, undefined);   // another account: no link
  assert.equal((await look(c, tok)).body.ownerName, 'Ada Lovelace');
});

// ---- the zone the mail speaks in, and "Not opened yet" for the host
test('the invite and host mails print the inviter\'s own zone (X-Time-Zone), UTC when it is missing or bad', async () => {
  const c = await setup();
  const made = (await withHost(c)).session;   // no header: UTC
  assert.match(c.mails.at(-1).text, / UTC/);
  const z = { headers: { ...PAGE, 'x-time-zone': 'Asia/Kolkata' } };
  await c.pcall(ADA, 'POST', c.url(made.id), { email: 'maya@zoho.com', role: 'moderator', send: true }, z);
  assert.match(c.mails.at(-1).text, / IST/);
  await c.pcall(ADA, 'POST', c.url(made.id), { email: 'maya@zoho.com', role: 'moderator', send: true }, { headers: { ...PAGE, 'x-time-zone': 'Not/AZone' } });
  assert.match(c.mails.at(-1).text, / UTC/);
});

test('host_seen_at rule: only the named host, only the first open, never the planner', () => {
  const row = { owner_id: '1', planner_id: '1', host_email: 'meera@zoho.com', host_seen_at: 0 };
  const meera = { userId: 9, email: 'Meera@Zoho.com' };
  assert.equal(R.hostFirstOpen(row, meera, 'scheduled'), true);
  assert.equal(R.hostFirstOpen(row, { userId: 1, email: 'ada@x.org' }, 'scheduled'), false, 'the planner opening does not count');
  assert.equal(R.hostFirstOpen(row, { userId: 8, email: 'raj@zoho.com' }, 'scheduled'), false, 'a stranger does not count');
  assert.equal(R.hostFirstOpen({ ...row, host_seen_at: 5 }, meera, 'scheduled'), false, 'first open only');
  assert.equal(R.hostFirstOpen(row, meera, 'cancelled'), false);
  assert.equal(R.hostFirstOpen({ ...row, host_email: '' }, { userId: 1, email: 'ada@x.org' }, 'scheduled'), false);
  assert.ok(!('hostSeenAt' in R.publicSession(row, [], { state: 'scheduled' })));
  assert.equal(R.publicSession({ ...row, host_seen_at: 77 }, [], { state: 'scheduled' }).hostSeenAt, 77);
});

test('Not opened yet: the planner sees no hostSeenAt until the host opens it, once; the planner opening changes nothing', async () => {
  const c = await setup();
  const made = (await withHost(c)).session;
  const pl = async () => (await c.upcoming(ADA)).sessions.find((p) => p.id === made.id);
  assert.ok(!('hostSeenAt' in await pl()));
  assert.equal((await c.pcall(ADA, 'GET', c.url(made.id))).status, 200);
  assert.ok(!('hostSeenAt' in await pl()), 'the planner looking is not the host looking');
  await c.upcoming(MEERA);   // the host's list (web, the Mac)
  const first = (await pl()).hostSeenAt;
  assert.ok(first > 0);
  await c.pcall(MEERA, 'GET', c.url(made.id), {}, { now: c.T + 5000 });
  assert.equal((await pl()).hostSeenAt, first, 'the first open stays');
  // a different host starts again as not opened
  await c.pcall(ADA, 'PATCH', `/api/library/sessions/${made.id}`, { host: 'raj@zoho.com' });
  assert.ok(!('hostSeenAt' in await pl()));
});

// ---- early start: more than 15 minutes before the planned time, every pending invitee gets one mail with a fresh link
async function scheduledAhead(c, minutes) {
  const p = await c.schedule(ADA, { title: 'Product Review', plannedAt: c.T + minutes * 60000 });
  const invs = [];
  for (const [email, role] of [['maya@zoho.com', 'operator'], ['raj@zoho.com', 'moderator'], ['pre@zoho.com', 'presenter'], ['gone@zoho.com', 'moderator']]) invs.push((await c.pcall(ADA, 'POST', c.url(p.id), { email, role, send: false })).body.invite);
  await c.pcall(ADA, 'POST', c.url(p.id, `/${invs[3].id}/revoke`));
  return { p, invs };
}
const early = (c) => c.mails.filter((m) => /has started early/.test(m.subject));
const zoned = (c) => ({ headers: { ...PAGE, ...c.mac, 'x-time-zone': 'Asia/Kolkata' } });
const startIt = (c, id) => c.sessions.handle && c.library.handle({ method: 'POST', path: '/api/library/sessions', req: { user: ADA, headers: zoned(c).headers }, headers: zoned(c).headers, body: { code: c.aud, title: 'Room', started: c.T, session: id }, store: c.store, now: c.T });

test('early start: earlyStartMin is on the view; the start mails each pending invitee once, with a new link that works and the old one stopped', async () => {
  const c = await setup();
  const { p, invs } = await scheduledAhead(c, 60);
  assert.equal(p.earlyStartMin, 60);
  assert.equal((await c.upcoming(ADA)).sessions[0].earlyStartMin, 60);
  assert.equal((await startIt(c, p.id)).status, 200);
  await c.sessions.idle();
  assert.deepEqual(early(c).map((m) => m.to).sort(), ['maya@zoho.com', 'pre@zoho.com', 'raj@zoho.com']);
  const m = early(c).find((x) => x.to === 'maya@zoho.com');
  assert.match(m.text, /Ada Lovelace started Product Review early\. It was scheduled for .*IST\. Join now/);
  assert.equal((await look(c, c.tokenOf(invs[0].link))).status, 404, 'the old link stopped');
  const fresh = /#i=([0-9a-f]{64})/.exec(m.text)[1];
  assert.equal((await join(c, MAYA, fresh)).status, 200);
  assert.equal((await startIt(c, p.id)).status, 200);   // a retried start
  await c.sessions.idle();
  assert.equal(early(c).length, 3, 'mailed once');
  assert.ok(!('earlyStartMin' in (await c.view(p.id)).session));
});

test('early start in a room: the link says room=1, with a bare & in the plain text and &amp; in the HTML', async () => {
  const c = await setup({ room: true });
  const { p } = await scheduledAhead(c, 60);
  assert.equal((await startIt(c, p.id)).status, 200);
  await c.sessions.idle();
  const m = early(c).find((x) => x.to === 'maya@zoho.com');
  const link = /https:\/\/gr\.test\/join\/#i=[0-9a-f]{64}&room=1(?![\w&=;])/;
  assert.match(m.text, link);
  assert.ok(!m.text.includes('&amp;'), 'plain text is not escaped');
  const hrefs = [...m.html.matchAll(/href="([^"]*\/join\/#i=[^"]*)"/g)].map((x) => x[1]);
  assert.ok(hrefs.length >= 2, 'the button and the written link');
  for (const h of hrefs) assert.match(h, /#i=[0-9a-f]{64}&amp;room=1$/);
});

test('early start: 15 minutes or less early mails nobody', async () => {
  const c = await setup();
  const { p } = await scheduledAhead(c, 15);
  assert.ok(!('earlyStartMin' in p));
  assert.equal((await startIt(c, p.id)).status, 200);
  assert.equal(early(c).length, 0);
});

test('early start: a mail that fails never blocks the start, and the old link keeps working', async () => {
  const c = await setup({ mailThrows: true });
  const { p, invs } = await scheduledAhead(c, 60);
  const r = await startIt(c, p.id);
  assert.equal(r.status, 200); assert.equal(r.body.id, p.id);
  assert.equal((await look(c, c.tokenOf(invs[0].link))).body.state, 'live');
});

test('early start: a slow mail never delays the start answer; the planner already has access; the mails still go, once', async () => {
  let release; const gate = new Promise((r) => { release = r; });
  const calls = [];
  const c = await setup({ own: { calls, answer: async () => { await gate; return { status: 'sent', from: 'ada@x.org' }; } } });
  const { p, invs } = await scheduledAhead(c, 60);
  const r = await startIt(c, p.id);   // answers while the first mail is still in the air
  assert.equal(r.status, 200);
  assert.equal((await look(c, c.tokenOf(invs[0].link))).body.state, 'live', 'the old link stands until its replacement has left');
  release();
  await c.sessions.idle();
  assert.equal(calls.filter((m) => /has started early/.test(m.subject)).length, 3);
  assert.equal((await look(c, c.tokenOf(invs[0].link))).status, 404);
});

// ---- S34: moved and cancelled
test('S34 a new time mails the host and everyone invited once, never the planner or a withdrawn invite; a new name alone mails nobody', async () => {
  const c = await setup(), { p, invs } = await scheduledAhead(c, 60), edit = (body) => c.pcall(ADA, 'PATCH', '/api/library/sessions/' + p.id, body);
  assert.equal((await edit({ plannedAt: c.T + 3600000, host: 'hana@zoho.com' })).body.emailing, undefined, 'only the host changed');
  await c.sessions.idle(); c.mails.length = 0;
  await edit({ plannedAt: c.T + 3600000, title: 'Renamed' }); await c.sessions.idle();
  assert.equal(c.mails.length, 0);
  assert.equal((await edit({ plannedAt: c.T + 7200000 })).body.emailing, 4);
  await c.sessions.idle();
  assert.deepEqual(c.mails.map((m) => m.to).sort(), ['hana@zoho.com', 'maya@zoho.com', 'pre@zoho.com', 'raj@zoho.com']);
  assert.ok(c.mails.every((m) => m.subject === 'New time: Renamed'));
  assert.match(c.mails.find((m) => m.to === 'maya@zoho.com').text, /Your invite still works/);
  assert.equal((await look(c, c.tokenOf(invs[0].link))).status, 200, 'the old link still works');
  c.mails.length = 0;
  assert.equal((await edit({ plannedAt: c.T + 9000000, host: 'new@zoho.com' })).body.emailing, 3);
  await c.sessions.idle();
  assert.deepEqual(c.mails.filter((m) => m.to === 'new@zoho.com').map((m) => /asked you to host/.test(m.subject)), [true], 'a new host gets one mail');
});
test('S34 cancelling mails everyone once; cancelling twice mails nobody again; a failing mail never blocks it', async () => {
  const c = await setup(), { p } = await scheduledAhead(c, 60), off = (x) => x.pcall(ADA, 'POST', '/api/library/sessions/' + p.id + '/cancel');
  assert.deepEqual((await off(c)).body, { ok: true, emailing: 3 });
  await c.sessions.idle();
  assert.deepEqual(c.mails.map((m) => [m.to, m.subject]).sort(), ['maya', 'pre', 'raj'].map((n) => [n + '@zoho.com', 'Cancelled: Product Review']));
  assert.deepEqual((await off(c)).body, { ok: true }); await c.sessions.idle();
  assert.equal(c.mails.length, 3);
  const f = await setup({ mailThrows: true }), q = (await scheduledAhead(f, 60)).p;
  assert.equal((await f.pcall(ADA, 'POST', '/api/library/sessions/' + q.id + '/cancel')).status, 200); await f.sessions.idle();
});
test('S34 moved again while the mails are going out: the people still waiting hear only the last time', async () => {
  let release; const gate = new Promise((r) => { release = r; }); const got = [];
  const c = await setup({ own: { calls: [], answer: async (o) => { await gate; got.push(o); return { status: 'sent', from: 'ada@x.org' }; } } });
  const { p } = await scheduledAhead(c, 60), edit = (at) => c.pcall(ADA, 'PATCH', '/api/library/sessions/' + p.id, { plannedAt: at });
  await edit(c.T + 8000000); await edit(c.T + 9000000);
  release(); await c.sessions.idle();
  assert.deepEqual(got.map((o) => o.to).sort(), ['maya@zoho.com', 'maya@zoho.com', 'pre@zoho.com', 'raj@zoho.com'], 'one mail had already left; the rest go once');
});

// AS7: the row is written before the mail, so no mail carries a link the row does not know.
const failWrites = (c, when) => {
  const { insert, update } = c.lib;
  let n = 0;
  c.lib.insert = async (t, row) => { if (t === 'CrewInvite' && when(++n)) throw new Error('INTERNAL_SERVER_ERROR'); return insert(t, row); };
  c.lib.update = async (t, id, patch) => { if (t === 'CrewInvite' && when(++n)) throw new Error('INTERNAL_SERVER_ERROR'); return update(t, id, patch); };
  return () => { c.lib.insert = insert; c.lib.update = update; };
};
const hashOf = (link) => require('node:crypto').createHash('sha256').update(/#i=([0-9a-f]{64})$/.exec(link)[1]).digest('hex');
const inviteRows = async (c, id) => c.lib.select('CrewInvite', { session: String(id) });

test('AS7: an invite or resend whose first write fails sends no mail', async () => {
  const c = await setup();
  const room = await c.startRoom();
  let restore = failWrites(c, () => true);
  const r = await c.pcall(ADA, 'POST', c.url(room.id), { email: 'maya@x.org', role: 'operator', send: true }).catch((e) => ({ status: 503, e }));
  assert.ok(r.status >= 500);
  assert.equal(c.mails.length, 0); assert.equal((await inviteRows(c, room.id)).length, 0);
  restore();
  const inv = await c.invite(room.id, 'maya@x.org');
  const before = (await inviteRows(c, room.id))[0];
  restore = failWrites(c, () => true);
  const again = await c.pcall(ADA, 'POST', c.url(room.id, `/${inv.id}/resend`), {}, { now: c.T + 61000 }).catch((e) => ({ status: 503, e }));
  assert.ok(again.status >= 500);
  assert.equal(c.mails.length, 1); assert.equal((await inviteRows(c, room.id))[0].token_hash, before.token_hash);
  restore();
});

test('AS7: the write after the mail failing once is retried; failing for good, the mailed link still matches the row', async () => {
  for (const fails of [(n) => n === 2, (n) => n > 1]) {
    const c = await setup();
    const room = await c.startRoom();
    const restore = failWrites(c, fails);
    const r = await c.pcall(ADA, 'POST', c.url(room.id), { email: 'maya@x.org', role: 'operator', send: true });
    assert.equal(r.status, 200); assert.equal(r.body.invite.mail, 'sent');
    const row = (await inviteRows(c, room.id))[0];
    assert.equal(row.token_hash, hashOf(r.body.invite.link), 'the link in the mail works');
    assert.equal(row.mail_state, fails(3) ? 'sending' : 'sent');
    restore();
  }
});
