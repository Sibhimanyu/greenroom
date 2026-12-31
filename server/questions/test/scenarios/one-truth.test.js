'use strict';
// Cross-surface scenarios (one-truth plan B3): the real app on an in-memory Data Store, asked the way each surface asks.
// After every step the owner, the host, the invitees and the Mac must all tell the same story. 
const test = require('node:test');
const assert = require('node:assert/strict');
const { start } = require('./harness');

const ADA = 'ada@x.org', BOB = 'bob@x.org', CY = 'cy@x.org', ZED = 'zed@x.org';   // ZED has nothing to do with anything: the feed must never move for them
const upOf = (surf) => (surf.upcoming.body.items || [])[0];
const invitesOf = async (h, id, email = ADA) => (await h.web(email).get('/api/library/sessions/' + id + '/invites')).body;
const invUrl = (id) => '/api/library/sessions/' + id + '/invites';
// A session scheduled on the web and started from the Mac: the one row that is on Upcoming while it runs.
async function scheduledStart(h, { title = 'Optics' } = {}) {
  const made = await h.web(ADA).post('/api/library/sessions/schedule', { title, plannedAt: h.now(), mode: 'stage' });
  assert.equal(made.status, 200, made.text);
  const s = await h.macStart(ADA, { title, session: made.body.session.id });
  assert.equal(s.saved.status, 200, s.saved.text);
  assert.equal(s.id, made.body.session.id, 'the same row turned live');
  return s;
}
const joinToken = (inv) => inv.link.split('#i=')[1];
const withH = async (fn) => { const h = await start(); try { await fn(h); } finally { await h.stop(); } };
const withH2 = async (opts, fn) => { const h = await start(opts); try { await fn(h); } finally { await h.stop(); } };

test('1. start on the Mac: the owner sees open, the session is live, Upcoming and the invitee agree', () => withH(async (h) => {
  const f0 = await h.feeds([ADA, BOB, ZED]);
  const s = await scheduledStart(h);
  assert.equal(s.opened.status, 200);
  assert.equal(s.saved.body.open, true);
  const f1 = await h.feeds([ADA, BOB, ZED]);
  assert.deepEqual(h.moved(f0, f1, 'sessions'), [ADA], 'the owner\'s sessions moved, nobody else\'s');
  assert.deepEqual(h.moved(f0, f1, 'plans'), [ADA]);
  assert.equal(f1[ADA].epoch, f0[ADA].epoch);
  const inv = await h.web(ADA).post(invUrl(s.id), { email: BOB, role: 'moderator', send: false });
  assert.equal(inv.status, 200);
  const f2 = await h.feeds([ADA, BOB, ZED]);
  assert.deepEqual(h.moved(f1, f2, 'plans').sort(), [ADA, BOB], 'the invitee\'s plans moved with the owner\'s');
  assert.deepEqual(h.moved(f1, f2, 'devices'), [], 'nothing about devices');

  for (const email of [ADA, BOB]) {
    const f = await h.surfaces(email);
    for (const k of ['sessions', 'trash', 'upcoming', 'connections']) assert.equal(f[k].status, 200, email + ' ' + k);
  }
  const owner = await h.surfaces(ADA);
  assert.equal(owner.rows.length, 1);
  assert.equal(owner.words[s.id], 'live');
  assert.equal(owner.rows[0].state, 'live');
  assert.equal(owner.upcoming.body.items.length, 1, 'one row, never a plan beside it');
  assert.equal(upOf(owner).state, 'live', 'Upcoming says the same as the list');
  const invitee = await h.surfaces(BOB);
  assert.equal(upOf(invitee).state, 'live');
  assert.equal(upOf(invitee).relation, 'invited');
  assert.equal(invitee.trash.body.sessions.length, 0);
}));

test('2. invite a moderator from the operator\'s console: owner, Upcoming and the invitee show it', () => withH(async (h) => {
  const s = await scheduledStart(h);
  const g0 = await h.feeds([ADA, BOB, CY, ZED]);
  const opInv = (await h.web(ADA).post(invUrl(s.id), { email: BOB, role: 'operator', send: false })).body.invite;
  const joined = await h.web(BOB).post('/api/invite/' + joinToken(opInv) + '/join', {});
  assert.equal(joined.status, 200);
  assert.equal(joined.body.role, 'operator');
  // The join answer names the session, and the console may invite moderators and presenters only.
  assert.equal(joined.body.session, s.id);
  const console_ = await invitesOf(h, s.id, BOB);
  assert.deepEqual(console_.canInvite, ['moderator', 'presenter']);
  const mod = await h.web(BOB).post(invUrl(s.id), { email: CY, role: 'moderator', send: false });
  assert.equal(mod.status, 200);
  assert.equal((await h.web(BOB).post(invUrl(s.id), { email: 'dee@x.org', role: 'operator', send: false })).status >= 400, true, 'an operator cannot invite an operator');

  const g1 = await h.feeds([ADA, BOB, CY, ZED]);
  assert.deepEqual(h.moved(g0, g1, 'plans').sort(), [ADA, BOB, CY], 'owner, the operator who joined and the moderator he invited all hear it');
  assert.deepEqual(h.moved(g0, g1, 'sessions').sort(), [ADA, BOB], 'the operator joining moves the live row (crew count) for those who see it');
  const owner = await h.surfaces(ADA);
  const invites = (await invitesOf(h, s.id)).invites;
  assert.deepEqual(invites.map((i) => [i.email, i.role, i.state]), [[BOB, 'operator', 'joined'], [CY, 'moderator', 'pending']]);
  assert.equal(invites[1].by, 'Bob', 'the owner can see who invited');
  const invitee = await h.surfaces(CY);
  assert.equal(invitee.upcoming.body.items.length, 1);
  assert.equal(upOf(invitee).role, 'moderator');
  assert.equal(upOf(invitee).state, 'live');
  assert.equal(upOf(invitee).relation, 'invited');
  const op = await h.surfaces(BOB);
  assert.equal(upOf(op).inviteState, 'joined');
}));

test('3. end on the Mac: no surface says live, the session is ended', () => withH(async (h) => {
  const s = await scheduledStart(h);
  await h.web(ADA).post(invUrl(s.id), { email: CY, role: 'moderator', send: false });
  const e0 = await h.feeds([ADA, CY, ZED]);
  const { closed, ended } = await h.macEnd(ADA, s);
  assert.equal(closed.status, 200);
  assert.equal(ended.status, 200);
  const e1 = await h.feeds([ADA, CY, ZED]);
  assert.deepEqual(h.moved(e0, e1, 'sessions').sort(), [ADA, CY], 'ending moves the owner and the invitee of the session, not an unrelated account');
  assert.deepEqual(h.moved(e0, e1, 'plans').sort(), [ADA, CY]);

  const owner = await h.surfaces(ADA);
  assert.equal(owner.words[s.id], 'ended');
  const after = await invitesOf(h, s.id);
  assert.equal(after.session.state, 'ended');
  assert.equal(after.invites[0].state, 'missed', 'Didn\'t join, never stuck Pending');
  assert.equal(owner.rows[0].open, undefined);
  assert.ok(owner.rows[0].ended > 0);
  assert.equal(owner.upcoming.body.items.some((i) => i.state === 'live'), false, 'Upcoming holds no live item');
  const invitee = await h.surfaces(CY);
  assert.equal(invitee.upcoming.body.items.some((i) => i.state === 'live'), false, 'the invitee is not told it is live');
}));

test('10. smoke test: every reachable /api/schedule, /api/invite, /api/library and /api/account route answers 200', () => withH(async (h) => {
  const s = await scheduledStart(h);
  const inv = (await h.web(ADA).post(invUrl(s.id), { email: BOB, role: 'moderator', send: false })).body.invite;
  const me = h.web(ADA), mac = h.mac(ADA);
  const routes = [
    [me, invUrl(s.id)], [mac, invUrl(s.id)], [h.anon, '/api/invite/' + joinToken(inv)],
    [me, '/api/library/sessions'], [me, '/api/library/sessions?trashed=1'], [me, '/api/library/sessions/' + s.id], [mac, '/api/library/sessions'], [mac, '/api/library/packages'],
    [me, '/api/account/me'], [mac, '/api/account/me'], [me, '/api/account/devices'], [me, '/api/account/connections'], [me, '/api/schedule/upcoming'],
  ];
  for (const [who, path] of routes) { const r = await who.get(path); assert.equal(r.status, 200, 'GET ' + path + ' -> ' + r.status + ' ' + r.text); }
  assert.equal((await h.web(BOB).post('/api/invite/' + joinToken(inv) + '/join', {})).status, 200);
  // The live lists answer with a weak ETag and a repeat is a 304 (the check that would have caught the 500 on every list call).
  for (const path of ['/api/library/sessions', '/api/library/sessions/' + s.id]) {
    const first = await me.get(path), tag = first.headers.get('etag');
    assert.ok(tag, path + ' has an ETag');
    assert.equal((await me.get(path, { 'if-none-match': tag })).status, 304, path + ' revalidates');
  }
}));

test('restart keeps the Data Store and loses memory', () => withH(async (h) => {
  const s = await h.macStart(ADA);
  const before = h.url;
  await h.restart();
  assert.notEqual(h.url, before);
  const owner = await h.surfaces(ADA);
  assert.equal(owner.rows.length, 1, 'the row survives');
  assert.equal(owner.rows[0].id, s.id);
  const cohost = await h.mac(ADA).get('/api/cohost/' + s.teamCode + '/state', { 'x-host-key': s.hostKey });
  assert.ok(cohost.status >= 400, 'the room (memory) is gone');
}));

test('advance moves the clock the app reads', () => withH(async (h) => {
  const t0 = h.now();
  const made = (await h.web(ADA).post('/api/library/sessions/schedule', { title: 'Later', plannedAt: t0 + 3600000, mode: 'stage' })).body.session;
  assert.equal(made.state, 'scheduled');
  h.advance(8 * 24 * 3600000);   // never started within 7 days of its time: Missed (S6)
  assert.equal((await h.web(ADA).get('/api/schedule/upcoming')).body.items.length, 0, 'a missed session is no longer upcoming');
  assert.equal((await h.web(ADA).get('/api/library/sessions')).body.sessions[0].state, 'missed');
}));

// Later phases fill these in (one-truth.md B3 and B4).
const MIN10 = 10 * 60 * 1000;
const storedRows = (h) => h.store.lib.select('LibSession', {});

test('4. quit without ending, then advance 10 min: the row is endedUnexpectedly and its invites read Didn\'t join, with no request triggering anything', () => withH(async (h) => {
  const s = await scheduledStart(h);
  await h.web(ADA).post(invUrl(s.id), { email: CY, role: 'moderator', send: false });
  const f0 = await h.feeds([ADA, CY, ZED]);
  // The Mac goes away. A little later nothing has changed yet: the host is lost, the room is still here.
  h.advance(60 * 1000); await h.tick();
  assert.equal((await storedRows(h))[0].ended, 0, 'a minute in, the row is still open');
  h.advance(MIN10); await h.tick();
  // Straight from the Data Store, before any list is asked for: the timers did this, not a request.
  const row = (await storedRows(h))[0];
  assert.ok(Number(row.ended) > 0, 'the row ended by itself');
  assert.equal(row.ended_by, 'lost');
  const f1 = await h.feeds([ADA, CY, ZED]);
  assert.deepEqual(h.moved(f0, f1, 'sessions').sort(), [ADA, CY], 'the feed moved for the owner and the invitee');
  assert.deepEqual(h.moved(f0, f1, 'plans').sort(), [ADA, CY]);
  const owner = await h.surfaces(ADA);
  assert.equal(owner.rows[0].endedUnexpectedly, true);
  assert.equal(owner.rows[0].state, 'unexpected');
  assert.equal(owner.rows[0].stateWord, 'Ended unexpectedly');
  const after = await invitesOf(h, s.id);
  assert.equal(after.session.state, 'unexpected');
  assert.equal(after.invites[0].state, 'missed');
  assert.equal(owner.upcoming.body.items.some((i) => i.state === 'live'), false);
  assert.equal((await h.surfaces(CY)).upcoming.body.items.length, 0);
}));

test('4b. a session whose room is gone never reads live, even before any sweep has run (D2)', () => withH(async (h) => {
  const s = await scheduledStart(h);
  await h.restart();   // the room is gone with the memory; the stored row is still open
  assert.equal(Number((await storedRows(h))[0].ended), 0);
  const owner = await h.surfaces(ADA);
  assert.equal(owner.rows[0].notEnded, true);
  const view = await invitesOf(h, s.id);
  assert.equal(view.session.state, 'notEnded', 'every surface says what the row says');
  assert.equal(view.session.stateWord, 'Not ended');
  assert.equal(owner.upcoming.body.items.some((i) => i.state === 'live'), false, 'Upcoming never says Live now for it');
  assert.equal(s.id, owner.rows[0].id);
}));

test('5. restart mid-session: the list and the session agree (not ended on both); the Mac\'s /open brings both back to live; the epoch changed', () => withH(async (h) => {
  const s = await scheduledStart(h);
  await h.web(ADA).post(invUrl(s.id), { email: CY, role: 'moderator', send: false });
  const before = await h.feed(ADA);
  await h.restart();
  const after = await h.feed(ADA);
  assert.notEqual(after.epoch, before.epoch, 'a restart changes the epoch so every client re-reads');
  h.advance(2 * 60 * 1000);
  const mid = await h.surfaces(ADA);
  assert.equal(mid.rows[0].notEnded, true);
  assert.equal(mid.rows[0].state, 'notEnded');
  assert.equal((await invitesOf(h, s.id)).session.state, 'notEnded');
  assert.equal((await h.surfaces(CY)).upcoming.body.items.length, 0, 'the invitee is not told it is live');
  // The Mac is still there: its next call opens the room again.
  const back = await h.mac(ADA).post('/api/cohost/' + s.teamCode + '/open', {}, s.hk);
  assert.equal(back.status, 200);
  const ok = await h.surfaces(ADA);
  assert.equal(ok.rows[0].open, true);
  assert.equal(ok.rows[0].state, 'live');
  assert.equal(upOf(ok).state, 'live');
  assert.equal(upOf(await h.surfaces(CY)).state, 'live');
  // Left alone instead, the timer ends both after the grace.
}));

test('5b. restart and nobody comes back: after the grace the timer ends the row, with no request', () => withH(async (h) => {
  const s = await scheduledStart(h);
  await h.restart();
  await h.surfaces(ADA);   // the first request after the restart (gives the timer a context)
  const f0 = await h.feed(ADA);
  h.advance(MIN10 + 60 * 1000); await h.tick();
  assert.ok(Number((await storedRows(h))[0].ended) > 0);
  assert.equal((await invitesOf(h, s.id)).session.state, 'unexpected');
  assert.notEqual((await h.feed(ADA)).topics.sessions, f0.topics.sessions);
  assert.equal(s.id, (await storedRows(h))[0].id);
}));

test('5c. the cleanup job\'s endpoint ends open rows whose room is gone, so a quiet server still catches up', () => withH(async (h) => {
  await h.restart();   // no PURGE_SECRET on this app: the endpoint is off
  assert.equal((await h.anon.post('/api/internal/library-purge', {}, { 'x-purge-secret': 'x' })).status, 404);
  await h.stop();
  const k = await start({ env: { PURGE_SECRET: 'sesame' } });
  try {
    const s = await scheduledStart(k);
    await k.restart();
    k.advance(MIN10 + 60 * 1000);
    assert.equal((await k.anon.post('/api/internal/library-purge', {}, { 'x-purge-secret': 'wrong' })).status, 403);
    const r = await k.anon.post('/api/internal/library-purge', {}, { 'x-purge-secret': 'sesame' });
    assert.equal(r.status, 200, r.text);
    assert.equal(r.body.gone, 1);
    assert.ok(Number((await k.store.lib.select('LibSession', {}))[0].ended) > 0);
    assert.equal((await invitesOf(k, s.id)).session.state, 'unexpected');
  } finally { await k.stop(); }
}));

test('12 h rule: a session open for 12 hours with nobody ending it moves the feed once, with no write', () => withH(async (h) => {
  const s = await h.macStart(ADA);   // the room dies and the row end by themselves long before; make the row a roomless one instead
  await h.macEnd(ADA, s);
  const mac = h.mac(ADA);
  const rec = await mac.post('/api/library/sessions', { key: 'abc123', title: 'Record', started: h.now() });
  assert.equal(rec.status, 200);
  const f0 = await h.feeds([ADA, ZED]);
  h.advance(12 * 3600 * 1000 + 1000); await h.surfaces(ADA); await h.tick();
  const f1 = await h.feeds([ADA, ZED]);
  assert.deepEqual(h.moved(f0, f1, 'sessions'), [ADA]);
  assert.equal((await h.surfaces(ADA)).rows.find((r) => r.id === rec.body.id).endedUnexpectedly, true);
  h.advance(60 * 1000); await h.tick();
  assert.deepEqual(h.moved(f1, await h.feeds([ADA, ZED]), 'sessions'), [], 'told once');
}));
test('6. trash on the web: sessions and trash move for the owner, restore moves them back; nobody else hears it', () => withH(async (h) => {
  const s = await h.macStart(ADA);
  await h.macEnd(ADA, s);
  const t0 = await h.feeds([ADA, ZED]);
  const gone = await h.web(ADA).post('/api/library/sessions/' + s.id + '/trash', {});
  assert.equal(gone.status, 200);
  const t1 = await h.feeds([ADA, ZED]);
  assert.deepEqual(h.moved(t0, t1, 'sessions'), [ADA]);
  assert.deepEqual(h.moved(t0, t1, 'trash'), [ADA]);
  assert.equal((await h.mac(ADA).get('/api/library/sessions')).body.sessions.length, 0, 'the Mac\'s list lost it');
  assert.equal((await h.mac(ADA).get('/api/library/sessions?trashed=1')).body.sessions.length, 1, 'and its bin has it');
  const back = await h.web(ADA).post('/api/library/sessions/' + s.id + '/restore', {});
  assert.equal(back.status, 200);
  const t2 = await h.feeds([ADA, ZED]);
  assert.deepEqual(h.moved(t1, t2, 'sessions'), [ADA]);
  assert.deepEqual(h.moved(t1, t2, 'trash'), [ADA]);
  assert.equal((await h.mac(ADA).get('/api/library/sessions')).body.sessions.length, 1);
  assert.deepEqual(h.moved(t0, t2, 'plans'), [], 'trash does not touch plans');
}));
test('7. reconnect YouTube: needsReconnect is false on /channels, and connections moved', async () => {
  const YT = require('../../appsail/youtube-rules');
  const CR = require('../../appsail/connect-rules');
  const env = { CONNECTIONS_KEY: Buffer.alloc(32, 7).toString('base64'), GOOGLE_CLIENT_ID: 'gid-123456', GOOGLE_CLIENT_SECRET: 'gsecret' };
  const fetch = async (url, o = {}) => {
    if (url === YT.TOKEN_ENDPOINT) {
      const f = new URLSearchParams(o.body);
      if (f.get('refresh_token') === 'probe') return { ok: false, status: 400, json: async () => ({ error: 'invalid_grant' }) };
      return { ok: true, status: 200, json: async () => ({ access_token: 'AT', refresh_token: 'RT-new' }) };
    }
    if (url === YT.CHANNELS_URL) return { ok: true, status: 200, json: async () => ({ items: [{ id: 'UC1', snippet: { title: 'My channel', thumbnails: {} } }] }) };
    return { ok: true, status: 200, json: async () => ({}) };
  };
  await withH2({ env, fetch }, async (h) => {
    const uid = h.userId(ADA);
    // A channel connected through an older app: its token was issued by a client that is not the one in use.
    await h.store.lib.insert('ConnectionToken', { user_id: uid, service: 'youtube', account_id: 'UC1', label: 'My channel', avatar: '', app: 'greenroom:00000000', token: YT.sealToken('RT-old', uid, 'UC1', env), created: h.now(), updated: h.now() });
    assert.equal((await h.web(ADA).get('/api/connections/youtube/channels')).body.channels[0].needsReconnect, true);
    const c0 = await h.feeds([ADA, ZED]);
    const state = YT.signTicket('s', CR.withCtx(uid, {}), env, h.now());
    const cb = await h.web(ADA).get('/api/connections/youtube/callback?state=' + encodeURIComponent(state) + '&code=abc');
    assert.equal(cb.status, 200, cb.text);
    const c1 = await h.feeds([ADA, ZED]);
    assert.deepEqual(h.moved(c0, c1, 'connections'), [ADA], 'connections moved for the account, and only for it');
    const after = (await h.web(ADA).get('/api/connections/youtube/channels')).body;
    assert.equal(after.channels[0].needsReconnect, false);
    assert.equal((await h.surfaces(ADA)).connections.status, 200);
  });
});
test('8. a session that recorded nothing: recorded:false, no cloud', () => withH(async (h) => {
  const s = await h.macStart(ADA);
  // Something happened in the room (a chat line) but no take ever started.
  assert.equal((await h.mac(ADA).post('/api/library/sessions/' + s.id + '/event', { cid: 'c1', kind: 'chat', at: h.now() + 1000, data: { from: 'Sam', text: 'Hello' } })).status, 201);
  await h.macEnd(ADA, s);
  const owner = await h.surfaces(ADA);
  assert.equal(owner.rows[0].recorded, false);
  assert.equal(owner.rows[0].cloud, undefined);
  assert.equal(owner.rows[0].hasPackage === true, false);
}));
test('9. share, then unshare: the sharee\'s sessions moved both times, an unrelated account\'s never', () => withH(async (h) => {
  const s = await h.macStart(ADA);
  await h.macEnd(ADA, s);
  const a0 = await h.feeds([ADA, BOB, ZED]);
  const shared = await h.web(ADA).post('/api/library/sessions/' + s.id + '/share', { email: BOB });
  assert.equal(shared.status, 200, shared.text);
  const a1 = await h.feeds([ADA, BOB, ZED]);
  assert.deepEqual(h.moved(a0, a1, 'sessions').sort(), [ADA, BOB].sort());
  assert.equal((await h.web(BOB).get('/api/library/sessions')).body.sessions.length, 1, 'the sharee sees it');
  const un = await h.web(ADA).post('/api/library/sessions/' + s.id + '/unshare', { email: BOB });
  assert.equal(un.status, 200, un.text);
  const a2 = await h.feeds([ADA, BOB, ZED]);
  assert.deepEqual(h.moved(a1, a2, 'sessions').sort(), [ADA, BOB].sort(), 'the sharee hears the unshare too');
  assert.equal((await h.web(BOB).get('/api/library/sessions')).body.sessions.length, 0);
  assert.deepEqual(h.moved(a0, a2, 'trash'), []);
}));

test('feed route: JSON snapshot for the cookie and the Mac, 401 signed out, SSE with the first v frame, a 7th stream per account refused', () => withH(async (h) => {
  assert.equal((await h.anon.get('/api/account/changes')).status, 401);
  const web = await h.web(ADA).get('/api/account/changes'), mac = await h.mac(ADA).get('/api/account/changes');
  assert.equal(web.status, 200);
  assert.deepEqual(Object.keys(web.body.topics).sort(), ['connections', 'devices', 'plans', 'sessions', 'trash']);
  assert.equal(mac.body.epoch, web.body.epoch);
  const open = () => fetch(h.url + '/api/account/changes', { headers: { 'x-test-user': ADA, accept: 'text/event-stream' } });
  const first = await open();
  assert.equal(first.status, 200);
  assert.match(first.headers.get('content-type'), /text\/event-stream/);
  const reader = first.body.getReader();
  let text = ''; while (!text.includes('event: v')) text += Buffer.from((await reader.read()).value).toString();
  assert.match(text, /event: v\ndata: {"epoch":"[0-9a-f]+","topics":{/);
  // a change reaches the open stream, coalesced
  await h.web(ADA).post('/api/library/sessions/schedule', { title: 'Later', plannedAt: h.now() + 3600000, mode: 'stage' });
  while (!text.includes('event: change')) text += Buffer.from((await reader.read()).value).toString();
  assert.match(text, /event: change\ndata: {"topic":"plans"/);
  const more = []; for (let i = 0; i < 5; i++) more.push(await open());
  assert.equal((await open()).status, 429, 'six streams are the most one account may hold');
  await reader.cancel(); for (const r of more) await r.body.cancel();
}));
