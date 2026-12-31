'use strict';
// Audience reactions and the session's name (stage-mode.md S9 "Audience reactions"; crew-catalyst-sync.md K9, K10).
const test = require('node:test');
const assert = require('node:assert');
const { EventEmitter } = require('node:events');
const crypto = require('node:crypto');
const R = require('../appsail/rules');
const { handle } = require('../appsail/core');
const { makeCohost } = require('../appsail/cohost');
const { makeReactions, BUCKET_MS } = require('../appsail/reactions');
const { makeLimits } = require('../appsail/limits');
const { makeViewCache } = require('../appsail/viewcache');

// ---- emoji and set validation
test('one emoji: flags, skin tones, ZWJ sequences, keycaps count as one; text and several are refused', () => {
  for (const ok of ['😀', '❤️', '👍🏽', '🇮🇳', '👨‍👩‍👧‍👦', '🏳️‍🌈', '🏴󠁧󠁢󠁥󠁮󠁧󠁿', '1️⃣', '🤔']) assert.ok(R.singleEmoji(ok), ok);
  for (const bad of ['a', 'ab', '1', '#', '', ' ', '😀😀', '😀a', 'a😀', '😀 ', '<b>', 7, null, undefined, {}, '🇮', 'x'.repeat(50)]) assert.strictEqual(R.singleEmoji(bad), null, String(bad));
  // a text-style heart gets its emoji marker, so it is the same key as the default heart
  assert.strictEqual(R.singleEmoji('❤'), '❤️');
});

test('the five: exactly five distinct single emoji', () => {
  assert.ok(R.validateReactionSet(R.DEFAULT_REACTIONS).ok);
  assert.ok(!R.validateReactionSet(R.DEFAULT_REACTIONS.slice(0, 4)).ok);
  assert.ok(!R.validateReactionSet([...R.DEFAULT_REACTIONS, '🔥']).ok);
  assert.ok(!R.validateReactionSet(['😀', '😀', '👍', '👏', '🤔']).ok);
  assert.ok(!R.validateReactionSet(['😀', 'hi', '👍', '👏', '🤔']).ok);
  assert.ok(!R.validateReactionSet('😀😀😀😀😀').ok);
  assert.deepStrictEqual(R.parseReactionSet('not json'), R.DEFAULT_REACTIONS);
  assert.deepStrictEqual(R.parseReactionSet(JSON.stringify(['🔥', '😀', '👍', '👏', '🤔'])), ['🔥', '😀', '👍', '👏', '🤔']);
});

test('a session name: 1 to 80 characters once cleaned', () => {
  assert.deepStrictEqual(R.validateCrewTitle('  Intro   to\nGreenroom '), { ok: true, title: 'Intro to Greenroom' });
  assert.ok(R.validateCrewTitle('x'.repeat(80)).ok);
  assert.ok(!R.validateCrewTitle('x'.repeat(81)).ok);
  assert.ok(!R.validateCrewTitle('   ').ok);
  assert.ok(!R.validateCrewTitle(5).ok);
});

// ---- the module, with a clock and timers the test moves
function rig({ take = 7, store = null } = {}) {
  let now = 1_000_000_003_000;   // a bucket starts 3 s before this
  const timers = [];
  const logs = [];
  const crew = [], mac = [];
  const rx = makeReactions({ clock: () => now, setTimer: (fn, ms) => { const t = { fn, at: now + ms, unref() {} }; timers.push(t); return t; }, clearTimer: (t) => { if (t) t.dead = true; }, log: (m) => logs.push(m) });
  rx.attach({ takeFor: () => take, crew: (code, p) => crew.push({ code, ...p }), mac: (code) => mac.push({ code, at: now }) });
  const advance = async (ms) => {
    const to = now + ms;
    for (;;) {
      const due = timers.filter((t) => !t.dead && !t.done && t.at <= to).sort((a, b) => a.at - b.at)[0];
      if (!due) break;
      now = Math.max(now, due.at); due.done = true; due.fn();
    }
    now = to;
    await new Promise((r) => setImmediate(r));
  };
  const session = { code: '123456', is_open: true };
  const tap = (emoji, device = 'device-aaaa0001', o = {}) => rx.react({ session: o.session || session, body: { emoji, device }, store, now, ...o });
  return { rx, crew, mac, logs, advance, tap, session, now: () => now };
}
const memStore = (o = {}) => {
  const s = { buckets: [], cfg: null, calls: 0 };
  return Object.assign(s, {
    async insertReactionBucket(code, b) { s.calls++; if (o.missing) return false; if (o.fail) throw new Error('boom'); s.buckets.push({ code, ...JSON.parse(JSON.stringify(b)) }); return true; },
    async listReactionBuckets(code, after) { if (o.missing) return []; return s.buckets.filter((b) => b.code === code && b.t > after).map(({ code: _c, ...b }) => b); },
    async setReactionConfig(code, set, on) { if (o.noColumn) return false; s.cfg = { code, set, on }; return true; },
  });
};

test('a tap: one emoji counted, text refused, bad device refused', async () => {
  const x = rig();
  assert.strictEqual((await x.tap('👍')).status, 200);
  assert.strictEqual((await x.tap('hello')).status, 400);
  assert.strictEqual((await x.tap('😀😀')).status, 400);
  assert.strictEqual((await x.tap('👍', 'short')).status, 400);
  assert.strictEqual((await x.rx.react({ session: x.session, body: null, now: x.now() })).status, 400);
  x.rx.flush('123456');
  assert.deepStrictEqual((await x.rx.closedAfter(null, '123456', 0)).buckets.map((b) => b.counts), [{ '👍': 1 }]);
});

test('a closed session takes no reactions (409)', async () => {
  const x = rig();
  const r = await x.tap('👍', 'device-aaaa0001', { session: { code: '123456', is_open: false } });
  assert.strictEqual(r.status, 409);
});

test('per device: one at a time, as the page holds it, with a little room for uneven travel', async () => {
  const x = rig();
  assert.strictEqual((await x.tap('👍')).status, 200);
  const refused = await x.tap('🔥');
  assert.strictEqual(refused.status, 429);                 // no burst: nothing to pass the page's rule by
  assert.strictEqual(refused.body.retryMs, 1300);
  assert.strictEqual((await x.tap('👍', 'device-bbbb0002')).status, 200);   // another device is not affected
  await x.advance(1000);
  assert.strictEqual((await x.tap('👍')).status, 429);
  await x.advance(400);                                    // a flight apart, 200 ms uneven
  assert.strictEqual((await x.tap('👍')).status, 200);
  assert.strictEqual((await x.tap('👍')).status, 429);
});

test('per IP: the limiter is asked, and its refusal is a 429', async () => {
  const x = rig();
  const limits = makeLimits();
  let ok = 0;
  for (let i = 0; i < 700; i++) { const r = await x.tap('👍', 'device-' + String(10000 + i), { ip: '9.9.9.9', limits }); if (r.status === 200) ok++; else assert.strictEqual(r.status, 429); }
  assert.strictEqual(ok, 600);
  assert.strictEqual((await x.tap('👍', 'device-zzzz0001', { ip: '8.8.8.8', limits })).status, 200);
});

test('ten-second buckets: counts per emoji, the take second from the room, closed by the timer and saved', async () => {
  const store = memStore();
  let take = 3;
  const x = rig({ store });
  x.rx.attach({ takeFor: () => take });
  await x.tap('👍', 'device-aaaa0001');
  await x.tap('👍', 'device-bbbb0002');
  await x.tap('🔥', 'device-cccc0003');
  const t0 = Math.floor(x.now() / BUCKET_MS) * BUCKET_MS;
  take = 99;
  await x.advance(BUCKET_MS);   // the bucket's time is up: it closes by itself
  assert.strictEqual(store.buckets.length, 1);
  assert.deepStrictEqual(store.buckets[0], { code: '123456', t: t0, take: 3, counts: { '👍': 2, '🔥': 1 } });
  await x.tap('👏', 'device-aaaa0001');
  await x.advance(BUCKET_MS);
  assert.strictEqual(store.buckets.length, 2);
  assert.strictEqual(store.buckets[1].take, 99);
  assert.strictEqual(store.buckets[1].t, t0 + BUCKET_MS);
  // no rows per tap
  assert.strictEqual(store.calls, 2);
  const got = await x.rx.closedAfter(store, '123456', t0);
  assert.deepStrictEqual(got.buckets.map((b) => b.t), [t0 + BUCKET_MS]);
  assert.strictEqual(got.last, t0 + BUCKET_MS);
});

test('no take in the room: take is null', async () => {
  const store = memStore();
  const x = rig({ take: null, store });
  await x.tap('👍'); x.rx.flush('123456'); await x.advance(0);
  assert.strictEqual(store.buckets[0].take, null);
});

test('the QReaction table missing (false) or failing keeps buckets in memory and still serves them', async () => {
  for (const o of [{ missing: true }, { fail: true }]) {
    const store = memStore(o);
    const x = rig({ store });
    await x.tap('👍'); await x.advance(BUCKET_MS);
    assert.strictEqual(store.buckets.length, 0);
    const got = await x.rx.closedAfter(store, '123456', 0);
    assert.deepStrictEqual(got.buckets.map((b) => b.counts), [{ '👍': 1 }]);
    if (o.fail) assert.ok(x.logs.length >= 1);
  }
});

test('closed buckets are read from the store after a restart, merged with memory', async () => {
  const store = memStore();
  const a = rig({ store });
  await a.tap('👍'); await a.advance(BUCKET_MS);
  const fresh = makeReactions();   // a restarted server: nothing in memory
  const got = await fresh.closedAfter(store, '123456', 0);
  assert.strictEqual(got.buckets.length, 1);
  assert.deepStrictEqual(got.buckets[0].counts, { '👍': 1 });
});

test('the open bucket is offered separately, never as closed', async () => {
  const x = rig();
  await x.tap('👍');
  const got = await x.rx.closedAfter(null, '123456', 0);
  assert.deepStrictEqual(got.buckets, []);
  assert.deepStrictEqual(got.open.counts, { '👍': 1 });
});

test('crew fan-out: at most once a second, only while taps come in, with recent (10 s) and total', async () => {
  const x = rig();
  for (let i = 0; i < 4; i++) await x.tap('👍', 'device-aaaa000' + i);
  assert.strictEqual(x.crew.length, 1);                  // the first tap goes at once
  assert.deepStrictEqual(x.crew[0].recent, { '👍': 1 });
  await x.advance(400);
  await x.tap('🔥', 'device-bbbb0001');
  assert.strictEqual(x.crew.length, 1);                  // inside the second: held
  await x.advance(700);
  assert.strictEqual(x.crew.length, 2);                  // one trailing event carries everything since
  assert.deepStrictEqual(x.crew[1].recent, { '👍': 4, '🔥': 1 });
  assert.deepStrictEqual(x.crew[1].total, { '👍': 4, '🔥': 1 });
  await x.advance(5000);
  assert.strictEqual(x.crew.length, 2);                  // no taps, no events
  await x.advance(6000);
  await x.tap('👏', 'device-cccc0001');
  assert.deepStrictEqual(x.crew[2].recent, { '👏': 1 });   // the older taps left the 10 s window
  assert.deepStrictEqual(x.crew[2].total, { '👍': 4, '🔥': 1, '👏': 1 });
});

test('Mac nudge: after a bucket closes, never more than one every 5 seconds', async () => {
  const x = rig();
  await x.tap('👍');
  assert.strictEqual(x.mac.length, 0);                   // nothing to pull until a bucket closes
  await x.advance(8000);                                 // the first bucket closed by its timer
  assert.strictEqual(x.mac.length, 1);
  await x.tap('👍');                                     // the next bucket
  x.rx.flush('123456');                                  // closed less than 5 s after the nudge
  assert.strictEqual(x.mac.length, 1);                   // held
  await x.advance(3000);
  assert.strictEqual(x.mac.length, 1);
  await x.advance(1100);
  assert.strictEqual(x.mac.length, 2);                   // sent once the 5 s are over
});

// ---- through core and the co-host room
function fakeStore() {
  const s = { sessions: {}, qs: {}, n: 100000, buckets: [], columns: true };
  return Object.assign(s, {
    async getSession(c) { return s.sessions[c] || null; },
    async getSessionByTeamCode(c) { return Object.values(s.sessions).find((x) => x.team_code === c) || null; },
    async createSession(x) { s.sessions[x.code] = x; },
    async setTitle(c, t) { s.sessions[c].title = t; },
    async setReactionConfig(c, set, on) { if (!s.columns) return false; Object.assign(s.sessions[c], { reaction_set: JSON.stringify(set), reactions_on: on }); return true; },
    async insertReactionBucket(code, b) { s.buckets.push({ code, ...b }); return true; },
    async listReactionBuckets(code, after) { return s.buckets.filter((b) => b.code === code && b.t > after); },
    async listQuestions() { return []; }, async listFeatured() { return []; },
    async countRecentQuestions() { return 0; },
    async insertCrewRecord() { return true; }, async listCrewRecords() { return []; }, async deleteCrewRecords() {},
  });
}
function fakeRes() {
  const r = new EventEmitter();
  r.chunks = []; r.ended = false;
  r.write = (c) => { r.chunks.push(c); return true; };
  r.end = () => { if (!r.ended) { r.ended = true; r.emit('close'); } };
  r.text = () => r.chunks.join('');
  return r;
}
const events = (res, name) => [...res.text().matchAll(new RegExp('event: ' + name + '\\ndata: (.*)\\n\\n', 'g'))].map((m) => JSON.parse(m[1]));
let n = 0;
const rnd = (len) => Buffer.alloc(len, 0).map((_, i) => (++n * 31 + i * 7) % 251);

async function setup({ room = false } = {}) {
  const store = fakeStore();
  const cache = makeViewCache();
  const made = await handle({ method: 'POST', path: '/api/questions/session', body: { title: 'Old name', teamCode: true }, store, now: 1_700_000_000_000, randomBytes: rnd });
  const { code: aud, teamCode: code, hostKey } = made.body;
  store.sessions[aud].is_open = true;
  if (room) store.sessions[aud].anytime = true;   // a Greenroom Rooms room
  let clock = 1_700_000_005_000;
  const rx = makeReactions({ clock: () => clock });
  const cohost = makeCohost({ legacyKnock: true, randomBytes: crypto.randomBytes, setInterval: () => ({ unref() {} }), startSeq: 0, ...(room ? { liveTruth: true, clock: () => clock } : {}) });
  rx.attach({ takeFor: cohost.takeFor, gate: room ? cohost.gateFor : () => null, crew: cohost.reactionsEvent, mac: cohost.reactionsNudge, tapped: cohost.reactionsTapped,
    anytimeGate: async ({ session, store: s }) => { await cohost.warm(session.code, s); return cohost.questionGate({ session, store: s }); } });
  cohost.tapsFrom(rx.tapsSince);
  const notified = [];
  const call = (method, path, o = {}) => cohost.handle({
    method, path: '/api/cohost' + path, headers: o.headers || {}, query: o.query || {}, body: o.body, raw: null,
    store, now: o.now || (clock += 10), ip: '1.1.1.1', limits: null, cache, notify: (c) => notified.push(c), reactions: rx,
  });
  const audience = (method, path, o = {}) => handle({ method, path: '/api/questions' + path, body: o.body, query: o.query || {}, store, now: o.now || (clock += 10), cache, reactions: rx, notify: (c) => notified.push(c), ip: o.ip || '2.2.2.2', limits: null });
  const host = { 'x-host-key': hostKey };
  await call('POST', `/${code}/open`, { headers: host, body: {} });
  const join = async (name, role) => {
    const j = await call('POST', '/join', { body: { code, name } });
    await call('POST', `/${code}/admit`, { headers: host, body: { id: j.body.knockId, allow: true, role } });
    return { q: { t: j.body.cohostToken }, id: j.body.knockId };
  };
  const hostRes = fakeRes();
  cohost.subscribe(hostRes, (await call('GET', `/${code}/host/stream`, { headers: host })).stream, { ip: '1.1.1.1', now: 5000 });
  const crewRes = async (who) => {
    const res = fakeRes();
    cohost.subscribe(res, (await call('GET', `/${code}/stream`, { query: who.q })).stream, { ip: '1.1.1.1', now: 5000 });
    return res;
  };
  return { store, cohost, rx, call, audience, aud, code, host, join, hostRes, crewRes, notified, cache };
}
const SET = ['🔥', '😀', '👍', '👏', '🤔'];

test('the session answer carries the five and the switch (default five, on)', async () => {
  const c = await setup();
  const s = await c.audience('GET', `/session/${c.aud}`);
  assert.deepStrictEqual(s.body.reactions, { enabled: true, emoji: R.DEFAULT_REACTIONS });
  const p = await c.audience('GET', `/session/${c.aud}/public`);
  assert.deepStrictEqual(p.body.reactions, { enabled: true, emoji: R.DEFAULT_REACTIONS });
  assert.strictEqual(p.body.title, 'Old name');
});

test('POST /api/questions/<code>/react works on the short path and the long one', async () => {
  const c = await setup();
  const a = await c.audience('POST', `/${c.aud}/react`, { body: { emoji: '👍', device: 'device-aaaa0001' } });
  assert.strictEqual(a.status, 200);
  const b = await c.audience('POST', `/session/${c.aud}/react`, { body: { emoji: '🔥', device: 'device-aaaa0002' } });
  assert.strictEqual(b.status, 200);
  assert.strictEqual((await c.audience('POST', `/000000/react`, { body: { emoji: '🔥', device: 'device-aaaa0001' } })).status, 404);
  assert.strictEqual((await c.audience('POST', `/${c.aud}/react`, { body: { emoji: 'no', device: 'device-aaaa0001' } })).status, 400);
});

test('reaction-set: operators, moderators and the host may; anyone else may not', async () => {
  const c = await setup();
  const op = await c.join('Ola', 'operator');
  const mod = await c.join('Mo', 'moderator');
  const path = `/${c.code}/reaction-set`;
  assert.strictEqual((await c.call('POST', path, { body: { emoji: SET } })).status, 403);
  assert.strictEqual((await c.call('POST', path, { query: { t: 'nope' }, body: { emoji: SET } })).status, 403);
  assert.strictEqual((await c.call('GET', path)).status, 403);
  const r1 = await c.call('POST', path, { query: mod.q, body: { emoji: SET } });
  assert.strictEqual(r1.status, 200);
  assert.deepStrictEqual(r1.body.emoji, SET);
  const swapped = ['👏', '🔥', '😀', '👍', '🤔'];
  assert.strictEqual((await c.call('POST', path, { query: op.q, body: { emoji: swapped } })).status, 200);
  assert.strictEqual((await c.call('POST', path, { headers: c.host, body: { emoji: SET } })).status, 200);
  assert.deepStrictEqual((await c.call('GET', path, { query: mod.q })).body.emoji, SET);
});

test('reaction-set: validation (five, distinct, single emoji; at least one field)', async () => {
  const c = await setup();
  const path = `/${c.code}/reaction-set`;
  const post = (body) => c.call('POST', path, { headers: c.host, body });
  assert.strictEqual((await post({})).status, 400);
  assert.strictEqual((await post({ emoji: SET.slice(0, 4) })).status, 400);
  assert.strictEqual((await post({ emoji: ['🔥', '🔥', '👍', '👏', '🤔'] })).status, 400);
  assert.strictEqual((await post({ emoji: ['🔥', 'ab', '👍', '👏', '🤔'] })).status, 400);
  assert.strictEqual((await post({ emoji: 'x' })).status, 400);
  assert.strictEqual((await post({ enabled: 'yes' })).status, 400);
  assert.strictEqual((await post({ emoji: SET })).status, 200);
});

test('reaction-set: stored, pushed to ask pages, the crew and the Mac; a missing column keeps it in memory', async () => {
  const c = await setup();
  const mod = await c.join('Mo', 'moderator');
  const stream = await c.crewRes(await c.join('Ana', 'operator'));
  assert.deepStrictEqual(events(stream, 'reactionSet')[0], { enabled: true, emoji: R.DEFAULT_REACTIONS });   // on connect
  const r = await c.call('POST', `/${c.code}/reaction-set`, { query: mod.q, body: { emoji: SET } });
  assert.strictEqual(r.status, 200);
  assert.strictEqual(r.body.stored, undefined);
  assert.strictEqual(JSON.parse(c.store.sessions[c.aud].reaction_set)[0], '🔥');
  assert.ok(c.notified.includes(c.aud));                                      // the bus tells the ask pages
  assert.deepStrictEqual(c.rx.live(c.aud).reactions.emoji, SET);              // and its event carries the set
  assert.deepStrictEqual(events(stream, 'reactionSet').pop(), { enabled: true, emoji: SET, by: { id: mod.id, name: 'Mo' } });
  assert.ok(c.hostRes.text().includes('"type":"reactionSet"'));
  assert.deepStrictEqual((await c.audience('GET', `/session/${c.aud}`)).body.reactions.emoji, SET);
  c.store.columns = false;
  const m = await c.call('POST', `/${c.code}/reaction-set`, { headers: c.host, body: { emoji: R.DEFAULT_REACTIONS } });
  assert.strictEqual(m.status, 200);
  assert.strictEqual(m.body.stored, 'memory');
  assert.deepStrictEqual((await c.audience('GET', `/session/${c.aud}`)).body.reactions.emoji, R.DEFAULT_REACTIONS);
});

test('off and on: the room is told at once, a tap gets 409 "Reactions are off.", on again takes taps', async () => {
  const c = await setup();
  const mod = await c.join('Mo', 'moderator');
  const stream = await c.crewRes(mod);
  const tap = () => c.audience('POST', `/${c.aud}/react`, { body: { emoji: '👍', device: 'device-aaaa0001' } });
  assert.strictEqual((await tap()).status, 200);
  const off = await c.call('POST', `/${c.code}/reaction-set`, { query: mod.q, body: { enabled: false } });
  assert.deepStrictEqual([off.status, off.body.enabled], [200, false]);
  assert.deepStrictEqual(off.body.emoji, R.DEFAULT_REACTIONS);                 // the five are kept
  const refused = await tap();
  assert.strictEqual(refused.status, 409);
  assert.strictEqual(refused.body.error, 'Reactions are off.');
  assert.strictEqual((await c.audience('GET', `/session/${c.aud}/public`)).body.reactions.enabled, false);
  assert.strictEqual(c.rx.live(c.aud).reactions.enabled, false);               // the live event carries it
  assert.strictEqual(events(stream, 'reactionSet').pop().enabled, false);
  assert.strictEqual(c.store.sessions[c.aud].reactions_on, false);
  await c.call('POST', `/${c.code}/reaction-set`, { headers: c.host, body: { enabled: true } });
  assert.strictEqual((await c.audience('POST', `/${c.aud}/react`, { body: { emoji: '👍', device: 'device-aaaa0002' } })).status, 200);   // another device: this one is still resting
});

test('crew stream gets `reactions` from taps, to operators and moderators alike', async () => {
  const c = await setup();
  const op = await c.crewRes(await c.join('Ola', 'operator'));
  const mod = await c.crewRes(await c.join('Mo', 'moderator'));
  await c.audience('POST', `/${c.aud}/react`, { body: { emoji: '👍', device: 'device-aaaa0001' } });
  for (const res of [op, mod]) {
    const ev = events(res, 'reactions');
    assert.strictEqual(ev.length, 1);
    assert.deepStrictEqual([ev[0].recent, ev[0].total], [{ '👍': 1 }, { '👍': 1 }]);
    assert.ok(Number.isFinite(ev[0].t));
  }
});

test('GET /reactions: host key only; closed buckets after a time, and the open one apart', async () => {
  const c = await setup();
  const mod = await c.join('Mo', 'moderator');
  await c.audience('POST', `/${c.aud}/react`, { body: { emoji: '👍', device: 'device-aaaa0001' } });
  assert.strictEqual((await c.call('GET', `/${c.code}/reactions`, { query: mod.q })).status, 403);
  assert.strictEqual((await c.call('GET', `/${c.code}/reactions`)).status, 403);
  const open = await c.call('GET', `/${c.code}/reactions`, { headers: c.host });
  assert.deepStrictEqual(open.body.buckets, []);
  assert.deepStrictEqual(open.body.open.counts, { '👍': 1 });
  c.rx.flush(c.aud);
  await new Promise((r) => setImmediate(r));
  const done = await c.call('GET', `/${c.code}/reactions`, { headers: c.host, query: { after: '0' } });
  assert.strictEqual(done.body.buckets.length, 1);
  assert.deepStrictEqual(done.body.buckets[0].counts, { '👍': 1 });
  assert.strictEqual(done.body.open, null);
  assert.strictEqual(c.store.buckets.length, 1);
  const none = await c.call('GET', `/${c.code}/reactions`, { headers: c.host, query: { after: String(done.body.last) } });
  assert.deepStrictEqual(none.body.buckets, []);
});

test('the session name: operators and the host, never a moderator; 1 to 80 characters; pushed everywhere', async () => {
  const c = await setup();
  const op = await c.join('Ola', 'operator');
  const mod = await c.join('Mo', 'moderator');
  const stream = await c.crewRes(mod);
  const path = `/${c.code}/title`;
  const m = await c.call('POST', path, { query: mod.q, body: { title: 'Mine' } });
  assert.deepStrictEqual([m.status, m.body.error], [403, 'That needs an operator.']);
  assert.strictEqual((await c.call('POST', path, { body: { title: 'x' } })).status, 403);
  assert.strictEqual((await c.call('POST', path, { query: op.q, body: { title: '   ' } })).status, 400);
  assert.strictEqual((await c.call('POST', path, { query: op.q, body: { title: 'y'.repeat(81) } })).status, 400);
  assert.strictEqual(c.store.sessions[c.aud].title, 'Old name');
  const ok = await c.call('POST', path, { query: op.q, body: { title: '  Intro to   Greenroom ' } });
  assert.deepStrictEqual([ok.status, ok.body.title], [200, 'Intro to Greenroom']);
  assert.strictEqual(c.store.sessions[c.aud].title, 'Intro to Greenroom');
  assert.deepStrictEqual((await c.audience('GET', `/session/${c.aud}`)).body.title, 'Intro to Greenroom');
  assert.strictEqual((await c.audience('GET', `/session/${c.aud}/public`)).body.title, 'Intro to Greenroom');
  assert.strictEqual(c.rx.live(c.aud).title, 'Intro to Greenroom');            // the live event carries it
  assert.ok(c.notified.includes(c.aud));
  assert.deepStrictEqual(events(stream, 'title').pop(), { title: 'Intro to Greenroom', by: { id: op.id, name: 'Ola' } });
  assert.ok(c.hostRes.text().includes('"type":"title","data":{"title":"Intro to Greenroom","by":{"id":"' + op.id));
  const h = await c.call('POST', path, { headers: c.host, body: { title: 'By the host' } });
  assert.deepStrictEqual([h.status, h.body.title], [200, 'By the host']);
  assert.strictEqual(events(stream, 'title').pop().by.id, 'host');
});

test('the session name: at most 10 a minute', async () => {
  const c = await setup();
  const op = await c.join('Ola', 'operator');
  const codes = [];
  for (let i = 0; i < 12; i++) codes.push((await c.call('POST', `/${c.code}/title`, { query: op.q, body: { title: 'N' + i }, now: 9000 + i })).status);
  assert.deepStrictEqual(codes, [...Array(10).fill(200), 429, 429]);
});

// ---- two instances (resilient-cloud row 23)
test('two instances: crew totals are summed through the cache; one logical bucket per t', async () => {
  const { makeMemoryCache } = require('../appsail/live-cache');
  let now = 1_000_000_003_000;
  const liveCache = makeMemoryCache({ clock: () => now });
  const rows = [];
  const store = { insertReactionBucket: async (code, b) => { rows.push({ ...b, counts: { ...b.counts } }); return true; }, listReactionBuckets: async () => rows.map((r) => ({ ...r })) };
  const mk = (id) => { const crew = []; const rx = makeReactions({ clock: () => now, liveCache, instance: id, setTimer: () => ({ unref() {} }), clearTimer() {} }); rx.attach({ takeFor: () => 7, crew: (c, p) => crew.push(p) }); return { rx, crew }; };
  const A = mk('a'), B = mk('b');
  const session = { code: '123456', is_open: true };
  const tap = (x, emoji, d) => x.rx.react({ session, body: { emoji, device: d }, store, now });
  const settle = async () => { now += 1100; await new Promise((r) => setImmediate(r)); };
  await tap(A, '👍', 'device-aaaa0001'); await settle(); await tap(A, '👍', 'device-aaaa0002'); await settle();
  await tap(B, '👍', 'device-bbbb0001'); await settle(); await tap(B, '🔥', 'device-bbbb0002'); await settle();
  const last = B.crew[B.crew.length - 1];
  assert.deepStrictEqual(last.total, { '👍': 3, '🔥': 1 });
  assert.deepStrictEqual(last.recent, { '👍': 3, '🔥': 1 });
  // an instance silent for more than 15 s drops out of `recent`, not out of the total
  const later = await liveCache.mergeMap('rr:123456', 'a', { total: { '👍': 2 }, recent: { '👍': 2 }, at: now - 20000 }, { ttlHours: 13 });
  assert.ok(later.a);
  // the same 10 s bucket written by both instances: one bucket, counts summed
  now -= 4400; A.rx.flush('123456'); B.rx.flush('123456');
  await new Promise((r) => setImmediate(r));
  assert.strictEqual(rows.length, 2);
  const got = await A.rx.closedAfter(store, '123456', 0);
  assert.strictEqual(got.buckets.length, 1);
  assert.deepStrictEqual(got.buckets[0].counts, { '👍': 3, '🔥': 1 });
});

// ---- day 28: the questions page's taps reach the Mac as they come
const hostEvents = (res, type) => events(res, 'host').filter((e) => e.type === type);
const pause = (ms) => new Promise((r) => setTimeout(r, ms));

test('taps: the Mac hears a tap at once, then only what is new, at most once a second; the buckets stay', async () => {
  const c = await setup();
  const tap = (emoji, n) => c.audience('POST', `/${c.aud}/react`, { body: { emoji, device: 'device-taps-' + String(n).padStart(4, '0') }});
  await pause(5);
  assert.strictEqual(hostEvents(c.hostRes, 'taps').length, 0, 'nothing sent while nothing is tapped');
  assert.strictEqual((await tap('\u{1F44F}', 1)).status, 200);
  await pause(20);
  let got = hostEvents(c.hostRes, 'taps');
  assert.deepStrictEqual(got.map((e) => [e.seq, e.data]), [[0, { recent: { '\u{1F44F}': 1 } }]]);
  assert.ok(!/id: 0\nevent: host/.test(c.hostRes.text()), 'no SSE id: it never moves the action position');
  await tap('\u{1F44F}', 2); await tap('\u{1F44F}', 3); await tap('\u{1F389}', 4);
  await pause(20);
  assert.strictEqual(hostEvents(c.hostRes, 'taps').length, 1, 'held back within the second');
  await pause(1150);
  got = hostEvents(c.hostRes, 'taps');
  assert.strictEqual(got.length, 2);
  assert.deepStrictEqual(got[1].data.recent, { '\u{1F44F}': 2, '\u{1F389}': 1 }, 'increments, not totals');
  c.rx.flush(c.aud);
  const kept = await c.call('GET', `/${c.code}/reactions`, { headers: c.host });
  const total = kept.body.buckets.reduce((n, b) => n + (b.counts['\u{1F44F}'] || 0), 0);
  assert.strictEqual(total, 3);
});

test('taps: a Mac that is only polling gets them in host/actions, once, without moving `last`', async () => {
  const c = await setup();
  c.hostRes.end();
  await c.audience('POST', `/${c.aud}/react`, { body: { emoji: '\u{1F44D}', device: 'device-taps-poll1' } });
  const poll = async () => (await c.call('GET', `/${c.code}/host/actions`, { headers: c.host, query: { after: '0' } })).body;
  const first = await poll();
  assert.deepStrictEqual(first.events.filter((e) => e.type === 'taps').map((e) => [e.seq, e.data.recent]), [[0, { '\u{1F44D}': 1 }]]);
  const second = await poll();
  assert.strictEqual(second.events.filter((e) => e.type === 'taps').length, 0);
  assert.strictEqual(second.last, first.last);
});

test('taps: what one instance counted is told by the instance that holds the Mac, and only once', async () => {
  const { makeMemoryCache } = require('../appsail/live-cache');
  let now = 1_000_000_003_000;
  const liveCache = makeMemoryCache({ clock: () => now });
  const mk = (id) => { const rx = makeReactions({ clock: () => now, liveCache, instance: id, setTimer: () => ({ unref() {} }), clearTimer() {} }); rx.attach({ takeFor: () => 7 }); return rx; };
  const A = mk('a'), B = mk('b');
  const tap = (rx, emoji, d) => rx.react({ session: { code: '123456', is_open: true }, body: { emoji, device: d }, now });
  const sent = new Map();
  const settle = () => new Promise((r) => setImmediate(r));
  await tap(B, '\u{1F44D}', 'device-bbbb0001'); await settle();
  assert.deepStrictEqual(await A.tapsSince('123456', sent), { '\u{1F44D}': 1 });
  assert.deepStrictEqual(await A.tapsSince('123456', sent), {});
  now += 1100;
  await tap(B, '\u{1F44D}', 'device-bbbb0002'); await settle(); await tap(A, '\u{1F44D}', 'device-aaaa0001'); await settle();
  assert.deepStrictEqual(await A.tapsSince('123456', sent), { '\u{1F44D}': 2 });
  // old taps are not news: a Mac that comes back later is not sent them
  await tap(B, '\u{1F389}', 'device-bbbb0003'); await settle();
  now += 7000;
  assert.deepStrictEqual(await A.tapsSince('123456', new Map()), {});
});

// ---- day 28: a room takes reactions whenever it takes questions; a session still only while it records
const EVENT = (c, kind, cid) => c.call('POST', `/${c.code}/event`, { headers: c.host, body: { cid, kind, take_no: 1 } });
const react = (c, emoji, n) => c.audience('POST', `/${c.aud}/react`, { body: { emoji, device: 'device-room-' + String(n).padStart(4, '0') } });
const bucketed = async (c) => { c.rx.flush(c.aud); const got = await c.call('GET', `/${c.code}/reactions`, { headers: c.host, query: { after: '0' } }); return got.body.buckets.map((b) => [b.take_no ?? null, b.counts]); };

test('a room takes a tap before any recording: the Mac hears it, and it is kept nowhere and reaches no later take', async () => {
  const c = await setup({ room: true });
  assert.strictEqual((await react(c, '\u{1F44F}', 1)).status, 200);
  await pause(20);
  assert.deepStrictEqual(hostEvents(c.hostRes, 'taps').map((e) => e.data.recent), [{ '\u{1F44F}': 1 }]);
  assert.deepStrictEqual(await bucketed(c), []);
  assert.strictEqual(c.store.buckets.length, 0);
  assert.strictEqual((await EVENT(c, 'rec.start', 'r1')).status, 201);
  assert.strictEqual((await react(c, '\u{1F389}', 2)).status, 200);
  assert.deepStrictEqual(await bucketed(c), [[1, { '\u{1F389}': 1 }]], 'only the take’s own tap');
  assert.strictEqual((await EVENT(c, 'rec.stop', 'r2')).status, 201);
  assert.strictEqual((await react(c, '\u{1F44D}', 3)).status, 200);
  assert.deepStrictEqual(await bucketed(c), [[1, { '\u{1F389}': 1 }]], 'a tap between takes is not added');
  assert.deepStrictEqual(c.store.buckets.map((b) => b.counts), [{ '\u{1F389}': 1 }]);
});

test('a room refuses reactions while its Questions are off, and once it is closed', async () => {
  const c = await setup({ room: true });
  c.store.sessions[c.aud].questionsOff = true; c.cache.invalidate(c.aud);
  const off = await react(c, '\u{1F44F}', 1);
  assert.deepStrictEqual([off.status, off.body.error], [409, 'Questions are off.']);
  c.store.sessions[c.aud].questionsOff = false; c.store.sessions[c.aud].is_open = false; c.cache.invalidate(c.aud);
  const closed = await react(c, '\u{1F44F}', 2);
  assert.deepStrictEqual([closed.status, closed.body.error], [409, 'This session is closed.']);
  await pause(20);
  assert.strictEqual(hostEvents(c.hostRes, 'taps').length, 0);
});

test('the everyday Greenroom is as before: no reaction until something records', async () => {
  const c = await setup();
  const strict = makeCohost({ legacyKnock: true, liveTruth: true, setInterval: () => ({ unref() {} }), startSeq: 0 });
  c.rx.attach({ gate: strict.gateFor, anytimeGate: async () => assert.fail('a session is never asked as a room') });
  const no = await react(c, '\u{1F44F}', 1);
  assert.deepStrictEqual([no.status, no.body], [409, { error: 'not_recording', phase: 'before' }]);
});
