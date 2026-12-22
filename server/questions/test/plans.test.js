'use strict';
// crew-invites.md: the routes (plans.js) with a live room (cohost.js), the library's End session, and the mail.
const test = require('node:test');
const assert = require('node:assert/strict');
const crypto = require('node:crypto');
const { handle } = require('../appsail/core');
const { makeCohost } = require('../appsail/cohost');
const { makeStage } = require('../appsail/stage');
const { makeViewCache } = require('../appsail/viewcache');
const { makeAuth } = require('../appsail/auth');
const { makeLibrary } = require('../appsail/library');
const { makePlans } = require('../appsail/plans');
const R = require('../appsail/plans-rules');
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

// A live room, Ada's open LibSession row for it, the cohost module, the library with the plans hook, and the plans routes with a mail stub.
async function setup({ mailFrom = 'greenroom@x.org', mailThrows = false, own = null } = {}) {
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
  const plans = makePlans({ auth, libFor: () => lib, joinInvited: (o) => cohost.joinInvited({ ...o, now: ROOM_NOW }), crewFor: (...k) => cohost.crewOf(...k), codeOfKey: (k) => cohost.codeOfKey(k), joinPresenter: (o) => stage.admitInvited({ ...o, now: ROOM_NOW }), presenterCodeOfKey: (k) => stage.codeOfKey(k, ROOM_NOW), mail, inviterMail: own ? async (m) => { own.calls.push(m); return own.answer(m); } : null, mailFrom: () => mailFrom, onInvitesChanged: (k) => pushed.push(k), origin: () => 'https://gr.test' });
  removed = (o) => plans.onRemoved({ ...o, lib });
  const library = makeLibrary({ auth, libFor: () => lib, crewFor: (...c) => cohost.crewOf(...c), onSessionEnded: (o) => plans.endBound(o), onServerEnded: (o) => plans.endBound(o) });
  const T = Date.now();
  const pcall = (user, method, path, body = {}, o = {}) => plans.handle({ method, path, req: { user, headers: o.headers || {} }, headers: o.headers || PAGE, query: o.query || {}, body, store, ip: o.ip || '9.9.9.9', limits: o.limits || null, now: o.now || T });
  const lcall = (user, method, path, body = {}, headers = PAGE) => library.handle({ method, path, req: { user, headers: {} }, headers, body, store, now: T });
  const mac = { ...host };   // the Mac's calls: the host key (and, on the real server, the device token)
  const startRoom = async (title = 'Optics', user = ADA) => (await pcall(user, 'POST', '/api/plans', { title, live: { code: aud } }, { headers: { ...PAGE, ...mac } })).body.plan;
  const tokenOf = (link) => /#i=([0-9a-f]{64})$/.exec(link)[1];
  const invite = async (planId, email, role = 'operator', user = ADA) => (await pcall(user, 'POST', `/api/plans/${planId}/invites`, { email, role, send: true })).body.invite;
  return { pushed, library, stage, scall, store, cohost, call, code, aud, host, hostKey, lib, plans, pcall, lcall, mails, T, mac, startRoom, tokenOf, invite };
}
async function knocked(c, name, role) {
  const j = await c.call('POST', '/join', { body: { code: c.code, name } });
  const r = await c.call('POST', `/${c.code}/admit`, { headers: c.host, body: { id: j.body.knockId, allow: true, role } });
  assert.equal(r.status, 200);
  return j.body.knockId;
}
const join = (c, user, token) => c.pcall(user, 'POST', `/api/invite/${token}/join`);
const look = (c, token) => c.pcall(null, 'GET', `/api/invite/${token}`);

test('I1 I2 I6 a plan: made, listed for its owner only, upcoming leaves out the ended', async () => {
  const c = await setup();
  const made = await c.pcall(ADA, 'POST', '/api/plans', { title: '  Optics  ', plannedAt: c.T + 3600000 });
  assert.equal(made.status, 200);
  assert.deepEqual({ ...made.body.plan, id: 'x' }, { id: 'x', title: 'Optics', plannedAt: c.T + 3600000, state: 'planned', stateWord: '', host: null, invites: [], invitedCount: 0 });
  const mine = await c.pcall(ADA, 'GET', '/api/plans');
  assert.equal(mine.body.plans.length, 1);
  assert.equal((await c.pcall(MAYA, 'GET', '/api/plans')).body.plans.length, 0);
  assert.equal((await c.pcall(MAYA, 'GET', `/api/plans/${made.body.plan.id}`)).status, 404);   // I1: not there for anyone else
  assert.equal((await c.pcall(MAYA, 'POST', `/api/plans/${made.body.plan.id}/cancel`)).status, 404);
  assert.equal((await c.pcall(null, 'GET', '/api/plans')).status, 401);
  assert.equal((await c.pcall(ADA, 'POST', '/api/plans', { title: 'x' }, { headers: {} })).status, 403);   // I7
  assert.equal((await c.pcall(ADA, 'POST', '/api/plans', { title: 'x', plannedAt: 'never' })).status, 400);
  const old = await c.pcall(ADA, 'POST', '/api/plans', { title: 'Old', plannedAt: c.T - 9 * R.DAY });
  const up = await c.pcall(ADA, 'GET', '/api/plans', {}, { query: { upcoming: '1' } });
  assert.deepEqual(up.body.plans.map((p) => p.title), ['Optics']);
  const all = await c.pcall(ADA, 'GET', '/api/plans');
  assert.equal(all.body.plans.find((p) => p.id === old.body.plan.id).expired, true);
});

test('I4 I5 cancel and rename', async () => {
  const c = await setup();
  const p = (await c.pcall(ADA, 'POST', '/api/plans', { title: 'A', plannedAt: c.T + 1000 })).body.plan;
  const ren = await c.pcall(ADA, 'POST', `/api/plans/${p.id}/rename`, { title: 'B', plannedAt: c.T + 5000 });
  assert.equal(ren.body.plan.title, 'B'); assert.equal(ren.body.plan.plannedAt, c.T + 5000);
  const inv = await c.invite(p.id, 'maya@zoho.com');
  assert.equal((await c.pcall(ADA, 'POST', `/api/plans/${p.id}/cancel`)).status, 200);
  assert.equal((await c.pcall(ADA, 'POST', `/api/plans/${p.id}/cancel`)).status, 200);   // twice is fine
  assert.equal((await c.pcall(ADA, 'POST', `/api/plans/${p.id}/rename`, { title: 'C' })).status, 409);
  assert.equal((await c.pcall(ADA, 'POST', `/api/plans/${p.id}/invites`, { email: 'raj@zoho.com' })).status, 409);
  assert.equal((await look(c, c.tokenOf(inv.link))).body.state, 'canceled');
});

test('I8 I9 I12 an invite: link in the answer once, only a hash stored, mail sent', async () => {
  const c = await setup();
  const p = (await c.pcall(ADA, 'POST', '/api/plans', { title: 'Optics', plannedAt: c.T + 1000 })).body.plan;
  const r = await c.pcall(ADA, 'POST', `/api/plans/${p.id}/invites`, { email: 'Maya@Zoho.com', role: 'moderator', send: true });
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
  assert.equal(rows[0].token_hash, R.hashToken(c.tokenOf(inv.link)));
  assert.ok(!JSON.stringify(rows).includes(c.tokenOf(inv.link)));
  const listed = (await c.pcall(ADA, 'GET', '/api/plans')).body.plans[0].invites[0];
  assert.ok(!('link' in listed));   // the link is never listed again
  assert.equal((await c.pcall(ADA, 'POST', `/api/plans/${p.id}/invites`, { email: 'not an email' })).status, 400);
  assert.equal((await c.pcall(ADA, 'POST', `/api/plans/${p.id}/invites`, { email: 'x@y.org', role: 'boss' })).status, 400);
  // the same email again: one invite, the role updates, the old link stops (I8)
  const again = (await c.pcall(ADA, 'POST', `/api/plans/${p.id}/invites`, { email: 'maya@zoho.com', role: 'operator', send: false })).body.invite;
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
  const p = (await c.pcall(ADA, 'POST', '/api/plans', { title: 'Optics', plannedAt: c.T + 1000 })).body.plan;
  const inv = await c.invite(p.id, 'maya@zoho.com', 'moderator');
  const r = await look(c, c.tokenOf(inv.link));
  assert.equal(r.status, 200);
  assert.deepEqual(r.body, { state: 'planned', title: 'Optics', plannedAt: c.T + 1000, ownerName: 'Ada Lovelace', role: 'moderator', emailHint: 'm***@zoho.com' });
  assert.equal((await look(c, 'f'.repeat(64))).status, 404);
  assert.equal((await look(c, 'nonsense')).status, 404);
});

test('I18 not live: joining says so and admits nobody', async () => {
  const c = await setup();
  const p = (await c.pcall(ADA, 'POST', '/api/plans', { title: 'Optics', plannedAt: c.T })).body.plan;
  const inv = await c.invite(p.id, 'maya@zoho.com');
  const j = await join(c, MAYA, c.tokenOf(inv.link));
  assert.equal(j.status, 409); assert.equal(j.body.state, 'planned');
  const list = await c.call('GET', `/${c.code}/cohosts`, { headers: c.host });
  assert.equal(list.body.cohosts.length, 0);
});

test('I26 starting binds the plan to the room: the Mac proves the room with its host key', async () => {
  const c = await setup();
  const p = (await c.pcall(ADA, 'POST', '/api/plans', { title: 'Optics', plannedAt: c.T })).body.plan;
  const inv = await c.invite(p.id, 'maya@zoho.com');
  assert.equal((await c.pcall(ADA, 'POST', `/api/plans/${p.id}/start`, { code: c.aud })).status, 403);   // no host key
  assert.equal((await c.pcall(ADA, 'POST', `/api/plans/${p.id}/start`, { code: c.aud }, { headers: { ...PAGE, 'x-host-key': 'wrong' } })).status, 403);
  const s = await c.pcall(ADA, 'POST', `/api/plans/${p.id}/start`, { code: c.aud }, { headers: { ...PAGE, ...c.mac } });
  assert.equal(s.status, 200); assert.equal(s.body.plan.state, 'live'); assert.equal(s.body.plan.sessionCode, c.aud);
  assert.equal(s.body.plan.invites[0].state, 'pending');
  assert.equal((await c.pcall(ADA, 'POST', `/api/plans/${p.id}/start`, { code: c.aud }, { headers: { ...PAGE, ...c.mac } })).status, 200);   // a retry
  assert.equal((await look(c, c.tokenOf(inv.link))).body.state, 'live');
  assert.equal((await c.pcall(MAYA, 'POST', `/api/plans/${p.id}/start`, { code: c.aud }, { headers: { ...PAGE, ...c.mac } })).status, 403);   // someone else's plan (I36)
});

test('I27 the live-console invite makes a plan bound to the room, once', async () => {
  const c = await setup();
  const a = await c.startRoom('On the fly');
  assert.equal(a.state, 'live'); assert.equal(a.sessionCode, c.aud);
  const b = await c.startRoom('Again');
  assert.equal(b.id, a.id);
  const none = await c.pcall(ADA, 'POST', '/api/plans', { title: 'x', live: { code: c.aud } });
  assert.equal(none.status, 403);
  const bad = await c.pcall(ADA, 'POST', '/api/plans', { title: 'x', live: { code: '000000' } }, { headers: { ...PAGE, ...c.mac } });
  assert.equal(bad.status, 403);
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
  const listed = (await c.pcall(ADA, 'GET', '/api/plans')).body.plans[0].invites[0];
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
  const r = await c.pcall(ADA, 'POST', `/api/plans/${room.id}/invites/${inv.id}/resend`, {}, { now: c.T + 61000 });
  assert.equal(r.status, 200);
  assert.notEqual(r.body.invite.link, inv.link);
  assert.equal(c.mails.length, 2);
  assert.equal((await look(c, c.tokenOf(inv.link))).status, 404);
  assert.equal((await join(c, MAYA, c.tokenOf(inv.link))).status, 404);
  assert.equal((await join(c, MAYA, c.tokenOf(r.body.invite.link))).status, 200);
  assert.equal((await c.pcall(MAYA, 'POST', `/api/plans/${room.id}/invites/${inv.id}/resend`, {}, { now: c.T + 61000 })).status, 403);   // Maya is an operator now (I42), but the invite is not hers
  assert.equal((await c.pcall(RAJ, 'POST', `/api/plans/${room.id}/invites/${inv.id}/resend`, {}, { now: c.T + 61000 })).status, 404);   // a stranger
});

test('I11 revoke: the link says so and cannot join', async () => {
  const c = await setup();
  const room = await c.startRoom();
  const inv = await c.invite(room.id, 'maya@zoho.com');
  assert.equal((await c.pcall(ADA, 'POST', `/api/plans/${room.id}/invites/${inv.id}/revoke`)).status, 200);
  assert.equal((await look(c, c.tokenOf(inv.link))).body.state, 'revoked');
  const j = await join(c, MAYA, c.tokenOf(inv.link));
  assert.equal(j.status, 409); assert.equal(j.body.state, 'revoked');
  assert.equal((await c.pcall(ADA, 'POST', `/api/plans/${room.id}/invites/${inv.id}/resend`, {}, { now: c.T + 61000 })).status, 409);
  assert.deepEqual((await c.pcall(ADA, 'GET', '/api/plans')).body.plans[0].invites, []);
});

test('I16 expiry: seven days after the plan\'s date the link says expired and the plan cannot start', async () => {
  const c = await setup();
  const at = c.T;
  const p = (await c.pcall(ADA, 'POST', '/api/plans', { title: 'Optics', plannedAt: at })).body.plan;
  const inv = await c.invite(p.id, 'maya@zoho.com');
  const tok = c.tokenOf(inv.link);
  assert.equal((await look(c, tok)).body.state, 'planned');
  assert.equal((await c.pcall(null, 'GET', `/api/invite/${tok}`, {}, { now: at + 7 * R.DAY })).body.state, 'planned');
  const late = at + 7 * R.DAY + 1;
  assert.equal((await c.pcall(null, 'GET', `/api/invite/${tok}`, {}, { now: late })).body.state, 'expired');
  assert.equal((await c.lib.select('CrewInvite', {}))[0].state, 'expired');   // marked when seen
  const start = await c.pcall(ADA, 'POST', `/api/plans/${p.id}/start`, { code: c.aud }, { headers: { ...PAGE, ...c.mac }, now: late });
  assert.equal(start.status, 409);
  assert.equal((await c.pcall(ADA, 'POST', `/api/plans/${p.id}/invites`, { email: 'x@y.org' }, { now: late })).status, 409);
  const listed = (await c.pcall(ADA, 'GET', '/api/plans', {}, { now: late })).body.plans[0];
  assert.equal(listed.expired, true); assert.equal(listed.invites[0].state, 'missed');   // I49
});

test('I29 End session ends the plan; the link then says the session has ended', async () => {
  const c = await setup();
  const room = await c.startRoom();
  const inv = await c.invite(room.id, 'maya@zoho.com');
  const tok = c.tokenOf(inv.link);
  await join(c, MAYA, tok);
  const started = c.T - 600000;
  const open = await c.lcall(ADA, 'POST', '/api/library/sessions', { code: c.aud, title: 'Optics', started }, { ...PAGE, ...c.mac });
  assert.equal(open.status, 200);
  assert.equal((await look(c, tok)).body.state, 'live');   // saving an open session changes nothing
  const end = await c.lcall(ADA, 'POST', '/api/library/sessions', { code: c.aud, title: 'Optics', started, ended: c.T }, { ...PAGE, ...c.mac });
  assert.equal(end.status, 200);
  assert.equal((await look(c, tok)).body.state, 'ended');
  const j = await join(c, MAYA, tok);
  assert.equal(j.status, 409); assert.equal(j.body.state, 'ended'); assert.equal(j.body.error, 'This session has ended.');
  const p = (await c.pcall(ADA, 'GET', '/api/plans')).body.plans[0];
  assert.equal(p.state, 'ended');
  assert.equal((await c.pcall(ADA, 'POST', `/api/plans/${room.id}/cancel`)).status, 409);
  assert.equal((await c.pcall(ADA, 'POST', `/api/plans/${room.id}/start`, { code: c.aud }, { headers: { ...PAGE, ...c.mac } })).status, 409);   // I30
  assert.deepEqual((await c.pcall(ADA, 'GET', '/api/plans', {}, { query: { upcoming: '1' } })).body.plans, []);
});

test('I28 a skipped plan stays planned when another session starts, and ends nothing', async () => {
  const c = await setup();
  const planned = (await c.pcall(ADA, 'POST', '/api/plans', { title: 'Skipped', plannedAt: c.T })).body.plan;
  const inv = await c.invite(planned.id, 'maya@zoho.com');
  const room = await c.startRoom('Other');
  assert.notEqual(room.id, planned.id);
  const j = await join(c, MAYA, c.tokenOf(inv.link));
  assert.equal(j.status, 409); assert.equal(j.body.state, 'planned');
  await c.lcall(ADA, 'POST', '/api/library/sessions', { code: c.aud, title: 'x', started: c.T - 5000, ended: c.T }, { ...PAGE, ...c.mac });
  const plans = (await c.pcall(ADA, 'GET', '/api/plans')).body.plans;
  assert.equal(plans.find((p) => p.id === planned.id).state, 'planned');
  assert.equal(plans.find((p) => p.id === room.id).state, 'ended');
});

test('I3 limits on plans and invites', async () => {
  const c = await setup();
  for (let i = 0; i < R.MAX_OPEN_PLANS; i++) await c.lib.insert('CrewPlan', { owner_id: '1', state: 'planned', planned_at: c.T, title: 't', created: c.T });
  assert.equal((await c.pcall(ADA, 'POST', '/api/plans', { title: 'one too many' })).status, 409);
  const d = await setup();
  const p = (await d.pcall(ADA, 'POST', '/api/plans', { title: 'Big' })).body.plan;
  for (let i = 0; i < R.MAX_INVITES; i++) assert.equal((await d.pcall(ADA, 'POST', `/api/plans/${p.id}/invites`, { email: `p${i}@x.org`, send: false })).status, 200);
  assert.equal((await d.pcall(ADA, 'POST', `/api/plans/${p.id}/invites`, { email: 'late@x.org', send: false })).status, 409);
});

test('I25 limits: a wrong token counts as a miss, and a blocked address is refused', async () => {
  const c = await setup();
  const { makeLimits } = require('../appsail/limits');
  const limits = makeLimits();
  for (let i = 0; i < 15; i++) await c.pcall(null, 'GET', `/api/invite/${'a'.repeat(63)}${i % 10}`, {}, { limits, ip: '5.5.5.5', now: 1 });
  assert.equal((await c.pcall(null, 'GET', `/api/invite/${'a'.repeat(64)}`, {}, { limits, ip: '5.5.5.5', now: 1 })).status, 429);
});

test('routes that are not ours fall through', async () => {
  const c = await setup();
  assert.equal(await c.plans.handle({ method: 'GET', path: '/api/library/sessions', req: { headers: {} } }), null);
  assert.equal((await c.pcall(ADA, 'DELETE', '/api/plans')).status, 405);
});

test('I32 invitedTo: the plans someone else made that I am invited to, and my own door in', async () => {
  const c = await setup();
  const later = (await c.pcall(ADA, 'POST', '/api/plans', { title: 'Later', plannedAt: c.T + 3 * R.DAY })).body.plan;
  const room = await c.startRoom('Live one');
  await c.invite(later.id, 'Maya@zoho.com', 'moderator');
  const inv = await c.invite(room.id, 'maya@zoho.com', 'operator');
  await c.invite(room.id, 'raj@zoho.com', 'moderator');
  const mine = (await c.pcall(ADA, 'GET', '/api/plans')).body;
  assert.deepEqual(mine.invitedTo, []); assert.deepEqual(mine.hosting, []);   // the owner's own plans are in `plans`
  const got = (await c.pcall(MAYA, 'GET', '/api/plans')).body;
  assert.deepEqual(got.plans, []);
  assert.deepEqual(got.invitedTo.map((x) => [x.title, x.state, x.role, x.inviteState, x.ownerName]), [['Live one', 'live', 'operator', 'pending', 'Ada Lovelace'], ['Later', 'planned', 'moderator', 'pending', 'Ada Lovelace']]);
  assert.equal(got.invitedTo[0].plannedAt, room.plannedAt);
  assert.ok(!JSON.stringify(got).includes('token'));
  // someone else's invite id is not a door for me, and an unlive plan is not either
  assert.equal((await c.pcall(RAJ, 'POST', `/api/plans/invited/${inv.id}/join`)).status, 404);
  assert.equal((await c.pcall(MAYA, 'POST', `/api/plans/invited/${got.invitedTo[1].id}/join`)).status, 409);
  const j = await c.pcall(MAYA, 'POST', `/api/plans/invited/${inv.id}/join`);
  assert.equal(j.status, 200); assert.equal(j.body.role, 'operator'); assert.equal(j.body.code, c.code);
  assert.equal((await c.pcall(MAYA, 'GET', '/api/plans')).body.invitedTo[0].inviteState, 'joined');
  assert.equal((await c.pcall(MAYA, 'POST', `/api/plans/invited/${inv.id}/join`, {}, { headers: {} })).status, 403);
  // revoked, ended and expired ones drop out
  await c.pcall(ADA, 'POST', `/api/plans/${later.id}/invites/${(await c.lib.select('CrewInvite', { plan: later.id }))[0].id}/revoke`);
  await c.lcall(ADA, 'POST', '/api/library/sessions', { code: c.aud, title: 'x', started: c.T - 5000, ended: c.T }, { ...PAGE, ...c.mac });
  assert.deepEqual((await c.pcall(MAYA, 'GET', '/api/plans')).body.invitedTo, []);
  assert.deepEqual((await c.pcall(MAYA, 'GET', '/api/plans', {}, { now: c.T })).body.invitedTo, []);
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
  const byId = await c.pcall(MAYA, 'POST', `/api/plans/invited/${inv.id}/join`);
  assert.equal(byId.status, 403); assert.equal(byId.body.error, 'The host removed you from this session.');
  assert.equal((await look(c, c.tokenOf(inv.link))).body.state, 'revoked');
  assert.equal((await c.call('GET', `/${c.code}/cohosts`, { headers: c.host })).body.cohosts.length, 0);
  assert.deepEqual((await c.pcall(MAYA, 'GET', '/api/plans')).body.invitedTo, []);
  assert.equal((await c.pcall(ADA, 'POST', `/api/plans/${room.id}/invites/${inv.id}/resend`, {}, { now: c.T + 61000 })).status, 409);
  // the other invitee is untouched
  assert.equal((await join(c, RAJ, c.tokenOf(other.link))).status, 200);
  // the host invites Maya again: a new invite, a new link, and she is in
  const fresh = await c.invite(room.id, 'maya@zoho.com', 'moderator');
  assert.notEqual(fresh.id, inv.id);
  assert.equal((await join(c, MAYA, c.tokenOf(fresh.link))).status, 200);
});

// ---- I34 to I37: the planner picks a Host
const MEERA = { user_id: 9, email_id: 'meera@zoho.com', first_name: 'Meera', last_name: 'Iyer' };
const withHost = async (c, host = 'meera@zoho.com', extra = {}) => (await c.pcall(ADA, 'POST', '/api/plans', { title: 'Hosted', plannedAt: c.T, host, ...extra })).body;
const macHeaders = (c) => ({ ...PAGE, ...c.mac });

test('I34 I35 a plan has a Host: default the planner, set by email, the host is told by mail', async () => {
  const c = await setup();
  const plain = (await c.pcall(ADA, 'POST', '/api/plans', { title: 'Mine', plannedAt: c.T })).body;
  assert.equal(plain.plan.host, null); assert.ok(!('hostMail' in plain));
  assert.equal((await c.pcall(ADA, 'POST', '/api/plans', { title: 'x', host: 'ada@x.org' })).body.plan.host, null, 'the planner as host is no host');
  assert.equal((await c.pcall(ADA, 'POST', '/api/plans', { title: 'x', host: 'nope' })).status, 400);
  const made = await withHost(c, { email: 'Meera@Zoho.com', name: 'Meera' });
  assert.deepEqual(made.plan.host, { email: 'meera@zoho.com', name: 'Meera' });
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
  assert.equal(soft.hostMail, 'failed'); assert.equal(soft.plan.host.email, 'meera@zoho.com');
  // the planner's list carries host, and changing it on a planned plan tells the new host
  const id = made.plan.id;
  const ren = await c.pcall(ADA, 'POST', `/api/plans/${id}/rename`, { host: 'raj@zoho.com' });
  assert.equal(ren.status, 200); assert.equal(ren.body.plan.host.email, 'raj@zoho.com'); assert.equal(ren.body.hostMail, 'sent');
  assert.equal(c.mails.at(-1).to, 'raj@zoho.com');
  const same = await c.pcall(ADA, 'POST', `/api/plans/${id}/rename`, { title: 'Hosted too' });
  assert.equal(same.body.plan.host.email, 'raj@zoho.com'); assert.ok(!('hostMail' in same.body));
  const clear = await c.pcall(ADA, 'POST', `/api/plans/${id}/rename`, { host: '' });
  assert.equal(clear.body.plan.host, null);
});

test('I36 the host sees it under hosting, starts it, and a stranger cannot', async () => {
  const c = await setup();
  const made = (await withHost(c)).plan;
  const inv = await c.invite(made.id, 'maya@zoho.com', 'operator');
  const got = (await c.pcall(MEERA, 'GET', '/api/plans')).body;
  assert.deepEqual(got.plans, []);
  assert.equal(got.hosting.length, 1);
  const h = got.hosting[0];
  assert.deepEqual({ ...h, invites: undefined }, { id: made.id, title: 'Hosted', plannedAt: c.T, state: 'planned', stateWord: '', ownerName: 'Ada Lovelace', invites: undefined, canStart: true });
  assert.deepEqual(h.invites.map((i) => [i.email, i.role, i.state]), [['maya@zoho.com', 'operator', 'pending']]);
  assert.ok(!('link' in h.invites[0]));
  assert.deepEqual((await c.pcall(ADA, 'GET', '/api/plans')).body.hosting, []);
  assert.equal((await c.pcall(RAJ, 'GET', '/api/plans')).body.hosting.length, 0);
  // a stranger: no start (403), no view
  assert.equal((await c.pcall(RAJ, 'POST', `/api/plans/${made.id}/start`, { code: c.aud }, { headers: macHeaders(c) })).status, 403);
  assert.equal((await c.pcall(RAJ, 'GET', `/api/plans/${made.id}`)).status, 404);
  // the host starts it, from the Mac
  const s = await c.pcall(MEERA, 'POST', `/api/plans/${made.id}/start`, { code: c.aud }, { headers: macHeaders(c) });
  assert.equal(s.status, 200); assert.equal(s.body.plan.state, 'live');
  const row = (await c.lib.select('CrewPlan', { id: made.id }))[0];
  assert.equal(row.started_by, '9'); assert.equal(row.host_name, 'Meera Iyer');
  assert.equal((await look(c, c.tokenOf(inv.link))).body.state, 'live');
  const live = (await c.pcall(MEERA, 'GET', '/api/plans')).body.hosting[0];
  assert.equal(live.state, 'live'); assert.equal(live.canStart, false);
  // the planner can start too, and records started_by
  const p2 = (await withHost(c)).plan;
  assert.equal((await c.pcall(ADA, 'POST', `/api/plans/${p2.id}/start`, { code: c.aud }, { headers: macHeaders(c) })).status, 200);
  assert.equal((await c.lib.select('CrewPlan', { id: p2.id }))[0].started_by, '1');
});

test('I36 the host invites, resends and revokes, but cannot cancel, edit or change the host', async () => {
  const c = await setup();
  const made = (await withHost(c)).plan;
  const inv = (await c.pcall(MEERA, 'POST', `/api/plans/${made.id}/invites`, { email: 'maya@zoho.com', role: 'moderator', send: true }));
  assert.equal(inv.status, 200);
  assert.equal(c.mails.at(-1).subject, 'Meera Iyer invited you to run Hosted');
  const id = inv.body.invite.id;
  assert.equal((await c.pcall(MEERA, 'POST', `/api/plans/${made.id}/invites/${id}/resend`, {}, { now: c.T + 61000 })).status, 200);
  assert.equal((await c.pcall(MEERA, 'POST', `/api/plans/${made.id}/invites/${id}/revoke`)).status, 200);
  assert.equal((await c.pcall(MEERA, 'POST', `/api/plans/${made.id}/cancel`)).status, 403);
  assert.equal((await c.pcall(MEERA, 'POST', `/api/plans/${made.id}/rename`, { title: 'Mine now' })).status, 403);
  assert.equal((await c.pcall(MEERA, 'POST', `/api/plans/${made.id}/rename`, { host: 'raj@zoho.com' })).status, 403);
  assert.equal((await c.pcall(RAJ, 'POST', `/api/plans/${made.id}/invites`, { email: 'x@y.org' })).status, 404);
  assert.equal((await c.pcall(ADA, 'GET', '/api/plans')).body.plans[0].status, undefined);
  assert.equal((await c.pcall(ADA, 'POST', `/api/plans/${made.id}/cancel`)).status, 200);   // the planner still can
});

test('I36 changing the host on a live plan is refused', async () => {
  const c = await setup();
  const made = (await withHost(c)).plan;
  await c.pcall(MEERA, 'POST', `/api/plans/${made.id}/start`, { code: c.aud }, { headers: macHeaders(c) });
  const r = await c.pcall(ADA, 'POST', `/api/plans/${made.id}/rename`, { host: 'raj@zoho.com' });
  assert.equal(r.status, 409);
  assert.equal((await c.lib.select('CrewPlan', { id: made.id }))[0].host_email, 'meera@zoho.com');
});

test('I37 after the host\'s session ends, the planner can edit it, and the plan ends', async () => {
  const c = await setup();
  const made = (await withHost(c)).plan;
  const inv = await c.invite(made.id, 'maya@zoho.com');
  await c.pcall(MEERA, 'POST', `/api/plans/${made.id}/start`, { code: c.aud }, { headers: macHeaders(c) });
  const started = c.T - 600000;
  assert.equal((await c.lcall(MEERA, 'POST', '/api/library/sessions', { code: c.aud, title: 'Hosted', started }, macHeaders(c))).status, 200);
  assert.equal((await c.lib.select('LibAccess', {})).filter((a) => a.email === 'ada@x.org').length, 0, 'nothing yet: the session is still open');
  const end = await c.lcall(MEERA, 'POST', '/api/library/sessions', { code: c.aud, title: 'Hosted', started, ended: c.T }, macHeaders(c));
  assert.equal(end.status, 200);
  assert.equal((await c.lib.select('CrewPlan', { id: made.id }))[0].state, 'ended');
  assert.equal((await look(c, c.tokenOf(inv.link))).body.state, 'ended');
  const access = await c.lib.select('LibAccess', { session: end.body.id });
  const ada = access.find((a) => a.email === 'ada@x.org');
  assert.ok(ada, 'the planner has a row'); assert.equal(ada.role, 'editor');
  // and the library says she can edit it
  const detail = await c.lcall(ADA, 'GET', `/api/library/sessions/${end.body.id}`, {}, PAGE);
  assert.equal(detail.status, 200); assert.equal(detail.body.session.canEdit, true);
});

test('I37 a planner who starts their own session gets no extra row', async () => {
  const c = await setup();
  const room = await c.startRoom();
  const started = c.T - 1000;
  const end = await c.lcall(ADA, 'POST', '/api/library/sessions', { code: c.aud, title: 'x', started, ended: c.T }, macHeaders(c));
  const rows = await c.lib.select('LibAccess', { session: end.body.id });
  assert.equal(rows.filter((a) => a.email === 'ada@x.org').length, 1);
  assert.equal(rows.find((a) => a.email === 'ada@x.org').role, 'owner');
  assert.equal((await c.lib.select('CrewPlan', { id: room.id }))[0].state, 'ended');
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
  assert.equal((await c.pcall(ADA, 'GET', '/api/plans')).body.plans.find((p) => p.id === room.id).invites[0].mail, 'sent');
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
  assert.equal((await b.pcall(ADA, 'POST', `/api/plans/${room.id}/invites`, { email: 'raj@zoho.com', send: false })).body.invite.mail, 'not_set_up');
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
  assert.equal((await c.pcall(ADA, 'POST', `/api/plans/${room.id}/invites`, { email: 'raj@zoho.com', role: 'boss' })).status, 400);
  const mine = (await c.pcall(MAYA, 'GET', '/api/plans')).body.invitedTo;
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
  const mine = (await c.pcall(MAYA, 'GET', '/api/plans')).body.invitedTo;
  assert.equal(mine[0].inviteState, 'joined');
});

test('presenter invite: the invited-id door is the same, a second device of the same account takes over its own slot', async () => {
  const c = await setup();
  const room = await c.startRoom();
  await c.invite(room.id, 'maya@zoho.com', 'presenter');
  const id = (await c.pcall(MAYA, 'GET', '/api/plans')).body.invitedTo[0].id;
  const a = await c.pcall(MAYA, 'POST', `/api/plans/invited/${id}/join`);
  const b = await c.pcall(MAYA, 'POST', `/api/plans/invited/${id}/join`);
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
  const planned = (await c.pcall(ADA, 'POST', '/api/plans', { title: 'Later', plannedAt: c.T + 3600000 })).body.plan;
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

test('I29 the server ending a lost session (host silent 10 min) ends the bound plan too', async () => {
  const c = await setup();
  const room = await c.startRoom();
  const inv = await c.invite(room.id, 'maya@zoho.com');
  const tok = c.tokenOf(inv.link);
  await join(c, MAYA, tok);
  const started = c.T - 3600000;
  assert.equal((await c.lcall(ADA, 'POST', '/api/library/sessions', { code: c.aud, title: 'Optics', started }, { ...PAGE, ...c.mac })).status, 200);
  assert.equal((await look(c, tok)).body.state, 'live');
  const row = (await c.lib.select('LibSession', {}))[0];
  const planRow = (await c.lib.select('CrewPlan', {}))[0];
  assert.ok(row.session_key && planRow.session_key === row.session_key);
  assert.equal(await c.library.endedByServer({ key: row.session_key, at: c.T - 1000, lib: c.lib }), 1);
  assert.equal((await look(c, tok)).body.state, 'ended');
  const p = (await c.pcall(ADA, 'GET', '/api/plans')).body.plans[0];
  assert.equal(p.state, 'ended');
  assert.equal((await c.lib.select('CrewPlan', {}))[0].ended, c.T - 1000);
  assert.equal((await join(c, MAYA, tok)).status, 409);
});

// ---- I42 / I43: an operator invites moderators and presenters; the owner's web console makes its own plan
test('I42 an operator can invite a moderator and a presenter, never an operator, and the mail names the operator', async () => {
  const c = await setup();
  const room = await c.startRoom();
  const inv = await c.invite(room.id, 'maya@zoho.com', 'operator');
  await join(c, MAYA, c.tokenOf(inv.link));
  const opCall = (path, body) => c.pcall(MAYA, 'POST', path, body);
  const m = await opCall(`/api/plans/${room.id}/invites`, { email: 'raj@zoho.com', role: 'moderator', send: true });
  assert.equal(m.status, 200); assert.equal(m.body.invite.role, 'moderator'); assert.equal(m.body.invite.mail, 'sent');
  const last = c.mails[c.mails.length - 1];
  assert.match(last.subject, /^Maya invited you/); assert.equal(last.to, 'raj@zoho.com');
  const pr = await opCall(`/api/plans/${room.id}/invites`, { email: 'pat@zoho.com', role: 'presenter', send: false });
  assert.equal(pr.status, 200); assert.equal(pr.body.invite.role, 'presenter');
  const no = await opCall(`/api/plans/${room.id}/invites`, { email: 'zed@zoho.com', role: 'operator', send: false });
  assert.equal(no.status, 403); assert.equal(no.body.error, "Only the session's owner can invite operators.");
  const rows = await c.lib.select('CrewInvite', {});
  assert.equal(rows.find((r) => r.email === 'raj@zoho.com').invited_by, '7');
  assert.equal(rows.some((r) => r.email === 'zed@zoho.com'), false);
  // the owner's own rules are unchanged: the owner can still invite an operator
  assert.equal((await c.pcall(ADA, 'POST', `/api/plans/${room.id}/invites`, { email: 'zed@zoho.com', role: 'operator', send: false })).status, 200);
});

test('I42 a moderator cannot invite, and an operator who only found the plan by id sees nothing else of it', async () => {
  const c = await setup();
  const room = await c.startRoom();
  const mod = await c.invite(room.id, 'raj@zoho.com', 'moderator');
  await join(c, RAJ, c.tokenOf(mod.link));
  assert.equal((await c.pcall(RAJ, 'POST', `/api/plans/${room.id}/invites`, { email: 'x@zoho.com', role: 'moderator', send: false })).status, 404);
  const op = await c.invite(room.id, 'maya@zoho.com', 'operator');
  await join(c, MAYA, c.tokenOf(op.link));
  for (const [m, p] of [['POST', 'cancel'], ['POST', 'rename'], ['POST', 'start']]) assert.equal((await c.pcall(MAYA, m, `/api/plans/${room.id}/${p}`, {})).status, 404);
  // an operator who has not joined a LIVE plan has no right yet
  const op2 = await c.invite(room.id, 'lee@zoho.com', 'operator');
  assert.equal((await c.pcall({ user_id: 9, email_id: 'lee@zoho.com', first_name: 'Lee' }, 'POST', `/api/plans/${room.id}/invites`, { email: 'q@zoho.com', role: 'moderator', send: false })).status, 404);
  assert.ok(op2);
});

test('I42 an operator revokes only the invites they sent, and sees only those', async () => {
  const c = await setup();
  const room = await c.startRoom();
  const op = await c.invite(room.id, 'maya@zoho.com', 'operator');
  await join(c, MAYA, c.tokenOf(op.link));
  const mine = (await c.pcall(MAYA, 'POST', `/api/plans/${room.id}/invites`, { email: 'raj@zoho.com', role: 'moderator', send: false })).body.invite;
  const owners = await c.invite(room.id, 'pat@zoho.com', 'presenter');
  const view = (await c.pcall(MAYA, 'GET', `/api/plans/${room.id}`)).body.plan;
  assert.deepEqual(view.invites.map((i) => [i.email, i.mine, 'link' in i]), [['maya@zoho.com', false, false], ['raj@zoho.com', true, false], ['pat@zoho.com', false, false]].sort((a, b) => view.invites.findIndex((i) => i.email === a[0]) - view.invites.findIndex((i) => i.email === b[0])));   // I46: all of them, only theirs are `mine`, never a link
  assert.equal((await c.pcall(MAYA, 'POST', `/api/plans/${room.id}/invites/${owners.id}/revoke`)).status, 403);
  assert.equal((await c.pcall(MAYA, 'POST', `/api/plans/${room.id}/invites/${owners.id}/resend`, {}, { now: c.T + 61000 })).status, 403);
  assert.equal((await c.pcall(MAYA, 'POST', `/api/plans/${room.id}/invites`, { email: 'pat@zoho.com', role: 'moderator', send: false })).status, 409);   // not theirs to rewrite
  assert.equal((await c.pcall(MAYA, 'POST', `/api/plans/${room.id}/invites/${mine.id}/resend`, {}, { now: c.T + 61000 })).status, 200);
  assert.equal((await c.pcall(MAYA, 'POST', `/api/plans/${room.id}/invites/${mine.id}/revoke`)).status, 200);
  assert.equal((await c.lib.select('CrewInvite', { id: mine.id }))[0].state, 'revoked');
});

test('I42 the operator console finds its plan from its own invite; anyone else gets 404', async () => {
  const c = await setup();
  const room = await c.startRoom();
  const op = await c.invite(room.id, 'maya@zoho.com', 'operator');
  await join(c, MAYA, c.tokenOf(op.link));
  const r = await c.pcall(MAYA, 'POST', `/api/plans/invited/${op.id}/plan`);
  assert.equal(r.status, 200); assert.equal(r.body.plan.id, room.id); assert.deepEqual(r.body.canInvite, ['moderator', 'presenter']);
  assert.equal((await c.pcall(RAJ, 'POST', `/api/plans/invited/${op.id}/plan`)).status, 404);
  const mod = await c.invite(room.id, 'raj@zoho.com', 'moderator');
  assert.equal((await c.pcall(RAJ, 'POST', `/api/plans/invited/${mod.id}/plan`)).status, 404);   // moderators get no invite right
});

test('I43 the owner web console makes (or finds) the plan for its live session and may invite all three roles', async () => {
  const c = await setup();
  assert.equal((await c.lcall(ADA, 'POST', '/api/library/sessions', { code: c.aud, title: 'Optics', started: c.T - 1000 }, { ...PAGE, ...c.mac })).status, 200);
  const row = (await c.lib.select('LibSession', {}))[0];
  assert.equal((await c.pcall(MAYA, 'POST', `/api/plans/live/${row.id}`)).status, 404);   // not the owner
  const a = await c.pcall(ADA, 'POST', `/api/plans/live/${row.id}`);
  assert.equal(a.status, 200); assert.deepEqual(a.body.canInvite, ['operator', 'moderator', 'presenter']); assert.equal(a.body.plan.state, 'live');
  const b = await c.pcall(ADA, 'POST', `/api/plans/live/${row.id}`);
  assert.equal(b.body.plan.id, a.body.plan.id);   // one plan per live room
  assert.equal((await c.lib.select('CrewPlan', {})).length, 1);
  for (const role of ['operator', 'moderator', 'presenter']) assert.equal((await c.pcall(ADA, 'POST', `/api/plans/${a.body.plan.id}/invites`, { email: role + '@zoho.com', role, send: false })).status, 200);
});

test('I42 an operator invite that joined as a moderator (operator seats full) has no invite right', async () => {
  const c = await setup();
  const room = await c.startRoom();
  const users = [MAYA, RAJ, { user_id: 9, email_id: 'lee@zoho.com', first_name: 'Lee' }];
  const got = [];
  for (const u of users) { const inv = await c.invite(room.id, u.email_id, 'operator'); got.push((await join(c, u, c.tokenOf(inv.link))).body); }
  assert.deepEqual(got.map((g) => g.role), ['operator', 'operator', 'moderator']);   // Lee asked for operator, holds moderator
  const ask = (u) => c.pcall(u, 'POST', `/api/plans/${room.id}/invites`, { email: 'zed@zoho.com', role: 'moderator', send: false });
  assert.equal((await ask(MAYA)).status, 200);
  assert.equal((await ask(users[2])).status, 404);
  assert.equal((await c.pcall(users[2], 'POST', `/api/plans/invited/${got[2].invite}/plan`)).status, 404);
});

test('I45 resend: once a minute per invite, with the wait in the answer; the list says when it was sent', async () => {
  const c = await setup();
  const room = await c.startRoom();
  const inv = await c.invite(room.id, 'maya@zoho.com', 'moderator');
  const url = `/api/plans/${room.id}/invites/${inv.id}/resend`;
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
  const listed = (await c.pcall(ADA, 'GET', '/api/plans', {}, { now: c.T + 62000 })).body.plans.find((p) => p.id === room.id);
  assert.equal(listed.invites[0].sentAt, c.T + 61000);
});

test('I46 every change to an invite pushes "invites changed" for the live room, and each invite says who sent it', async () => {
  const c = await setup();
  const room = await c.startRoom();
  const key = c.pushed.length ? null : (await c.lib.select('CrewPlan', { id: room.id }))[0].session_key;
  const inv = await c.invite(room.id, 'maya@zoho.com', 'operator');
  assert.deepEqual(c.pushed, [key]);   // made
  assert.equal(inv.by, 'Ada Lovelace');
  assert.equal((await c.pcall(ADA, 'POST', `/api/plans/${room.id}/invites/${inv.id}/resend`, {}, { now: c.T + 61000 })).status, 200);
  assert.equal(c.pushed.length, 2);   // sent again
  assert.equal((await c.pcall(ADA, 'POST', `/api/plans/${room.id}/invites/${inv.id}/resend`, {}, { now: c.T + 62000 })).status, 429);
  assert.equal(c.pushed.length, 2);   // a refused resend changes nothing
  const link = (await c.pcall(ADA, 'POST', `/api/plans/${room.id}/invites/${inv.id}/resend`, {}, { now: c.T + 130000 })).body.invite.link;
  assert.equal((await join(c, MAYA, c.tokenOf(link))).status, 200);
  assert.equal(c.pushed.length, 4);   // sent again, then joined
  const mine = (await c.pcall(MAYA, 'POST', `/api/plans/${room.id}/invites`, { email: 'raj@zoho.com', role: 'moderator', send: false })).body.invite;
  assert.equal(c.pushed.length, 5);   // an operator's invite
  assert.equal(mine.by, 'Maya');
  const listed = (await c.pcall(ADA, 'GET', '/api/plans')).body.plans.find((p) => p.id === room.id);
  assert.deepEqual(listed.invites.map((i) => [i.email, i.by]), [['maya@zoho.com', 'Ada Lovelace'], ['raj@zoho.com', 'Maya']]);
  assert.equal((await c.pcall(MAYA, 'POST', `/api/plans/${room.id}/invites/${mine.id}/revoke`)).status, 200);
  assert.equal(c.pushed.length, 6);   // withdrawn
  await c.plans.onRemoved({ lib: c.lib, key, user: { email: 'maya@zoho.com' } });
  assert.equal(c.pushed.length, 7);   // the host removed a joined person
});

// ---- I49 missed invites: "Didn't join", Share recording, the join page after the end
async function endedWith(c, ...emails) {
  const opts = typeof emails[emails.length - 1] === 'object' && !Array.isArray(emails[emails.length - 1]) ? emails.pop() : {};
  const room = await c.startRoom();
  const invs = [];
  for (const [email, role] of emails) invs.push(await c.invite(room.id, email, role));
  const started = c.T - 600000;
  await c.lcall(ADA, 'POST', '/api/library/sessions', { code: c.aud, title: 'Optics', started }, { ...PAGE, ...c.mac });
  await c.lcall(ADA, 'POST', '/api/library/sessions', { code: c.aud, title: 'Optics', started, ended: c.T }, { ...PAGE, ...c.mac });
  const row = (await c.lib.select('LibSession', {}))[0];
  if (!opts.unrecorded) await c.lib.insert('LibPackage', { session: String(row.id), state: 'ready', committed: 5, length_s: 120, folder_id: 'f' });   // a real recording
  return { room, invs, row };
}
const planOf = async (c, id) => (await c.pcall(ADA, 'GET', `/api/plans/${id}`)).body.plan;

test('I49 missed state per plan state: ended, cancelled and past seven days say missed; joined stays joined; revoked is gone; a live plan stays pending', async () => {
  const c = await setup();
  // live: pending
  const room = await c.startRoom();
  const a = await c.invite(room.id, 'maya@zoho.com', 'moderator'), b = await c.invite(room.id, 'raj@zoho.com', 'moderator'), g = await c.invite(room.id, 'gone@zoho.com', 'moderator');
  await join(c, MAYA, c.tokenOf(a.link));
  await c.pcall(ADA, 'POST', `/api/plans/${room.id}/invites/${g.id}/revoke`);
  let p = await planOf(c, room.id);
  assert.deepEqual(p.invites.map((i) => i.state).sort(), ['joined', 'pending']);
  // ended
  const started = c.T - 600000;
  await c.lcall(ADA, 'POST', '/api/library/sessions', { code: c.aud, title: 'Optics', started }, { ...PAGE, ...c.mac });
  await c.lcall(ADA, 'POST', '/api/library/sessions', { code: c.aud, title: 'Optics', started, ended: c.T }, { ...PAGE, ...c.mac });
  p = await planOf(c, room.id);
  assert.equal(p.state, 'ended');
  assert.deepEqual(p.invites.map((i) => [i.email, i.state]).sort(), [['maya@zoho.com', 'joined'], ['raj@zoho.com', 'missed']]);
  assert.equal(p.invitedCount, 3);
  // cancelled
  const pl = (await c.pcall(ADA, 'POST', '/api/plans', { title: 'Later', plannedAt: c.T + 3600000 })).body.plan;
  await c.invite(pl.id, 'x@zoho.com', 'moderator');
  assert.equal((await planOf(c, pl.id)).invites[0].state, 'pending');
  await c.pcall(ADA, 'POST', `/api/plans/${pl.id}/cancel`);
  assert.equal((await planOf(c, pl.id)).invites[0].state, 'missed');
  // never started, past seven days
  const old = (await c.pcall(ADA, 'POST', '/api/plans', { title: 'Old', plannedAt: c.T })).body.plan;
  await c.invite(old.id, 'y@zoho.com', 'moderator');
  const late = (await c.pcall(ADA, 'GET', `/api/plans/${old.id}`, {}, { now: c.T + 7 * R.DAY + 1 })).body.plan;
  assert.equal(late.invites[0].state, 'missed');
  void b;
});

test('I49 resend is refused for a missed invite (409, plain words); remove is a plain revoke with no mail', async () => {
  const c = await setup();
  const { room, invs } = await endedWith(c, ['raj@zoho.com', 'moderator']);
  const before = c.mails.length;
  const r = await c.pcall(ADA, 'POST', `/api/plans/${room.id}/invites/${invs[0].id}/resend`);
  assert.equal(r.status, 409); assert.equal(r.body.code, 'missed'); assert.ok(!/[\u2014\u2013]/.test(r.body.error));
  assert.equal(c.mails.length, before);
  const rm = await c.pcall(ADA, 'POST', `/api/plans/${room.id}/invites/${invs[0].id}/revoke`);
  assert.equal(rm.status, 200); assert.equal(c.mails.length, before);
  const p = await planOf(c, room.id);
  assert.deepEqual(p.invites, []); assert.equal(p.invitedCount, 1);   // gone from the list, but the plan had invites: never "Nobody was invited"
});

test('I49 Share recording: operator invite gets Can edit, moderator and presenter Can view, the share email goes, the row says shared', async () => {
  const c = await setup();
  const { room, invs, row } = await endedWith(c, ['op@zoho.com', 'operator'], ['mod@zoho.com', 'moderator'], ['pre@zoho.com', 'presenter']);
  let p = await planOf(c, room.id);
  assert.deepEqual(p.recording, { available: true, canShare: true, sessionId: String(row.id) });
  assert.ok(p.invites.every((i) => i.state === 'missed' && !i.recordingShared));
  const mailsBefore = c.mails.length;
  for (const i of invs) { const r = await c.pcall(ADA, 'POST', `/api/plans/${room.id}/invites/${i.id}/share-recording`); assert.equal(r.status, 200, JSON.stringify(r.body)); assert.match(r.body.delivery.mail, /^sent/); }
  const acc = await c.lib.select('LibAccess', { session: row.id });
  const role = (e) => acc.find((a) => a.email === e).role;
  assert.equal(role('op@zoho.com'), 'editor'); assert.equal(role('mod@zoho.com'), 'invited'); assert.equal(role('pre@zoho.com'), 'invited');
  assert.equal(c.mails.length, mailsBefore + 3);
  assert.ok(c.mails[c.mails.length - 1].html.includes('/app/session/?id=' + row.id));
  p = await planOf(c, room.id);
  assert.ok(p.invites.every((i) => i.recordingShared));
  assert.ok(c.pushed !== undefined);
  // again: no second mail
  const again = await c.pcall(ADA, 'POST', `/api/plans/${room.id}/invites/${invs[0].id}/share-recording`);
  assert.equal(again.status, 200); assert.equal(c.mails.length, mailsBefore + 3);
});

test('I49 Share recording is hidden and refused when not recorded, not over, joined, or not the owner', async () => {
  const c = await setup();
  const { room, invs, row } = await endedWith(c, ['raj@zoho.com', 'moderator'], ['maya@zoho.com', 'moderator'], { unrecorded: true });
  await c.lib.insert('LibPackage', { session: String(row.id), state: 'ready', committed: 5, length_s: 0, folder_id: 'f' });   // a committed copy with no video: Not recorded
  const p = await planOf(c, room.id);
  assert.equal(p.recording.available, false);
  const r = await c.pcall(ADA, 'POST', `/api/plans/${room.id}/invites/${invs[0].id}/share-recording`);
  assert.equal(r.status, 409); assert.equal(r.body.error, 'This session was not recorded.');
  assert.equal((await c.lib.select('LibAccess', { session: row.id })).length, 1);   // only the owner row
  // a live plan: nothing to share yet
  const c2 = await setup();
  const room2 = await c2.startRoom(); const i2 = await c2.invite(room2.id, 'raj@zoho.com', 'moderator');
  assert.equal((await c2.pcall(ADA, 'POST', `/api/plans/${room2.id}/invites/${i2.id}/share-recording`)).status, 409);
  assert.equal((await planOf(c2, room2.id)).recording, undefined);
  // someone who is not the plan's owner never reaches it
  const c3 = await setup();
  const e3 = await endedWith(c3, ['raj@zoho.com', 'moderator']);
  assert.equal((await c3.pcall(MAYA, 'POST', `/api/plans/${e3.room.id}/invites/${e3.invs[0].id}/share-recording`)).status, 404);
});

test('I49 a joined invite cannot be sent the recording through this route', async () => {
  const c = await setup();
  const room = await c.startRoom();
  const a = await c.invite(room.id, 'maya@zoho.com', 'moderator');
  await join(c, MAYA, c.tokenOf(a.link));
  const started = c.T - 600000;
  await c.lcall(ADA, 'POST', '/api/library/sessions', { code: c.aud, title: 'Optics', started, ended: c.T }, { ...PAGE, ...c.mac });
  assert.equal((await c.pcall(ADA, 'POST', `/api/plans/${room.id}/invites/${a.id}/share-recording`)).status, 409);
});

test('I49 the link after the end names the owner, or links the recording when shared with the signed-in email', async () => {
  const c = await setup();
  const { room, invs, row } = await endedWith(c, ['raj@zoho.com', 'moderator']);
  const tok = c.tokenOf(invs[0].link);
  let j = await join(c, RAJ, tok);
  assert.equal(j.status, 409); assert.equal(j.body.state, 'ended'); assert.equal(j.body.ownerName, 'Ada Lovelace'); assert.equal(j.body.recordingLink, undefined);
  await c.pcall(ADA, 'POST', `/api/plans/${room.id}/invites/${invs[0].id}/share-recording`);
  j = await join(c, RAJ, tok);
  assert.equal(j.status, 409); assert.ok(j.body.recordingLink.endsWith('/app/session/?id=' + row.id));
  assert.equal((await join(c, MAYA, tok)).body.recordingLink, undefined);   // another account: no link
  assert.equal((await look(c, tok)).body.ownerName, 'Ada Lovelace');
});

// ---- the zone the mail speaks in, and "Not opened yet" for the host
test('the invite and host mails print the inviter\'s own zone (X-Time-Zone), UTC when it is missing or bad', async () => {
  const c = await setup();
  const made = (await withHost(c)).plan;   // no header: UTC
  assert.match(c.mails.at(-1).text, / UTC/);
  const z = { headers: { ...PAGE, 'x-time-zone': 'Asia/Kolkata' } };
  await c.pcall(ADA, 'POST', `/api/plans/${made.id}/invites`, { email: 'maya@zoho.com', role: 'moderator', send: true }, z);
  assert.match(c.mails.at(-1).text, / IST/);
  await c.pcall(ADA, 'POST', `/api/plans/${made.id}/invites`, { email: 'maya@zoho.com', role: 'moderator', send: true }, { headers: { ...PAGE, 'x-time-zone': 'Not/AZone' } });
  assert.match(c.mails.at(-1).text, / UTC/);
});

test('host_seen_at rule: only the named host, only the first open, never the planner', () => {
  const plan = { owner_id: '1', host_email: 'meera@zoho.com', state: 'planned', host_seen_at: 0 };
  assert.equal(R.hostFirstOpen(plan, { userId: 9, email: 'Meera@Zoho.com' }), true);
  assert.equal(R.hostFirstOpen(plan, { userId: 1, email: 'ada@x.org' }), false, 'the planner opening does not count');
  assert.equal(R.hostFirstOpen(plan, { userId: 8, email: 'raj@zoho.com' }), false, 'a stranger does not count');
  assert.equal(R.hostFirstOpen({ ...plan, host_seen_at: 5 }, { userId: 9, email: 'meera@zoho.com' }), false, 'first open only');
  assert.equal(R.hostFirstOpen({ ...plan, state: 'canceled' }, { userId: 9, email: 'meera@zoho.com' }), false);
  assert.equal(R.hostFirstOpen({ ...plan, host_email: '' }, { userId: 1, email: 'ada@x.org' }), false);
  assert.ok(!('hostSeenAt' in R.publicPlan(plan)));
  assert.equal(R.publicPlan({ ...plan, host_seen_at: 77 }).hostSeenAt, 77);
});

test('Not opened yet: the planner sees no hostSeenAt until the host opens it, once; the planner opening changes nothing', async () => {
  const c = await setup();
  const made = (await withHost(c)).plan;
  const pl = async () => (await c.pcall(ADA, 'GET', '/api/plans')).body.plans.find((p) => p.id === made.id);
  assert.ok(!('hostSeenAt' in await pl()));
  assert.equal((await c.pcall(ADA, 'GET', `/api/plans/${made.id}`)).status, 200);
  assert.ok(!('hostSeenAt' in await pl()), 'the planner looking is not the host looking');
  await c.pcall(MEERA, 'GET', '/api/plans');   // the host's list (web Planned page, the Mac)
  const first = (await pl()).hostSeenAt;
  assert.ok(first > 0);
  await c.pcall(MEERA, 'GET', `/api/plans/${made.id}`, undefined, { now: c.T + 5000 });
  assert.equal((await pl()).hostSeenAt, first, 'the first open stays');
  // a different host starts again as not opened
  await c.pcall(ADA, 'POST', `/api/plans/${made.id}/rename`, { host: 'raj@zoho.com' });
  assert.ok(!('hostSeenAt' in await pl()));
});
