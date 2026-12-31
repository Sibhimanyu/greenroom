'use strict';
// Day 27: a Rooms room whose Mac goes quiet. 20 s: lost. 10 minutes: closed, for every page. Everyday sessions are as before.
const test = require('node:test');
const assert = require('node:assert');
const { EventEmitter } = require('node:events');
const { handle } = require('../appsail/core');
const { makeStage } = require('../appsail/stage');
const { makeMemoryCache } = require('../appsail/live-cache');

function fakeStore() {
  const s = { sessions: {} };
  return Object.assign(s, { async getSession(c) { return s.sessions[c] || null; }, async getSessionByTeamCode(c) { return Object.values(s.sessions).find((x) => x.team_code === c) || null; }, async createSession(x) { s.sessions[x.code] = x; } });
}
function fakeRes() {
  const r = new EventEmitter();
  r.chunks = []; r.write = (c) => { r.chunks.push(c); return true; }; r.end = () => r.emit('close'); r.text = () => r.chunks.join('');
  return r;
}
let n = 0;
const rnd = (len) => Buffer.alloc(len, 0).map((_, i) => (++n * 31 + i * 7) % 251);

async function setup({ room = true } = {}) {
  const clock = { t: 100000 };
  const store = fakeStore();
  const real = makeMemoryCache({ clock: () => clock.t });
  const puts = [];
  const cache = { ...real, put: (k, ...a) => { if (String(k).startsWith('rh:')) puts.push(clock.t); return real.put(k, ...a); } };
  const gone = [];
  const stage = makeStage({ randomBytes: rnd, setInterval: () => ({ unref() {} }), startSeq: 0, clock: () => clock.t, liveCache: cache, onHostGone: (x) => gone.push(x) });
  const made = (await handle({ method: 'POST', path: '/api/questions/session', body: { title: 't', teamCode: true }, store, now: clock.t, randomBytes: rnd })).body;
  if (room) Object.values(store.sessions)[0].anytime = true;
  const host = { 'x-host-key': made.hostKey };
  const call = (method, path, o = {}) => stage.handle({ method, path: '/api/stage' + path, headers: o.headers || {}, query: o.query || {}, body: o.body, store, now: clock.t, ip: '1.1.1.1', limits: null });
  await call('POST', '/session', { headers: host, body: { code: made.teamCode } });
  const code = made.teamCode;
  const beat = () => call('GET', `/${code}/signals`, { headers: host, query: { role: 'host', after: '0' } });
  const after = async (ms) => { clock.t += ms; await stage.tick(clock.t); };
  const mode = async () => (await call('GET', `/${code}/mode`));
  const join = async () => {
    const j = (await call('POST', '/join', { body: { presenterCode: code, name: 'Pat', canPresent: true } })).body;
    await call('POST', `/${code}/admit`, { headers: host, body: { id: j.knockId, allow: true } });
    return j.presenterToken;
  };
  return { clock, stage, call, code, host, beat, after, mode, join, puts, gone, made };
}

test('1: quiet for 20 s, the Mac is lost: the presenter is told so, on the stream and by /mode', async () => {
  const c = await setup();
  const token = await c.join();
  const res = fakeRes();
  c.stage.subscribe(res, (await c.call('GET', `/${c.code}/stream`, { headers: { 'x-presenter-token': token }, query: { role: 'presenter' } })).stream, { now: c.clock.t });
  await c.after(19000);
  assert.strictEqual((await c.mode()).body.host, 'live');
  await c.after(2000);
  assert.strictEqual((await c.mode()).body.host, 'lost');
  assert.match(res.text().split('event: room').pop(), /"host":"lost"/);
  assert.strictEqual((await c.call('GET', `/${c.code}/state`)).body.host, 'lost');
});

test('2: the Mac comes back with the same code: live again, the same token still works, no new knock', async () => {
  const c = await setup();
  const token = await c.join();
  await c.after(60000);
  assert.strictEqual((await c.mode()).body.host, 'lost');
  await c.beat();
  await c.after(0);
  assert.strictEqual((await c.mode()).body.host, 'live');
  const again = await c.call('POST', '/join', { body: { presenterCode: c.code, presenterToken: token, canPresent: true } });
  assert.strictEqual(again.status, 200);
  assert.strictEqual(again.body.presenterToken || token, token);
  assert.deepStrictEqual((await c.beat()).body.signals.filter((s) => s.type === 'knock' && s.seq > 2), []);
});

test('4: ten minutes without a host closes the room: said once, the code is dead on mode, join and state says it closed', async () => {
  const c = await setup();
  await c.join();
  await c.after(10 * 60000 + 1000);
  assert.strictEqual(c.gone.length, 1);
  await c.after(5000);
  assert.strictEqual(c.gone.length, 1);
  assert.strictEqual((await c.mode()).status, 404);
  assert.strictEqual((await c.call('POST', '/join', { body: { presenterCode: c.code, name: 'Pat' } })).status, 404);
  assert.strictEqual((await c.call('GET', `/${c.code}/state`)).body.ended, true);
});

test('an everyday session is judged as before: an hour of quiet says nothing about the host and closes nothing', async () => {
  const c = await setup({ room: false });
  await c.after(3600 * 1000);
  assert.deepStrictEqual((await c.mode()).body, { mode: null });
  assert.strictEqual(c.gone.length, 0);
  assert.strictEqual(c.puts.length, 0);
});

test('the Mac\u2019s calls are written at most once in 5 s', async () => {
  const c = await setup();
  const start = c.puts.length;
  for (let i = 0; i < 40; i++) { c.clock.t += 500; await c.beat(); }   // 20 s of calls
  assert.ok(c.puts.length - start <= 5, `${c.puts.length - start} writes`);
  assert.ok(c.puts.length > start);
});

test('another browser takes a presenter\u2019s place with a single-use ticket: no knock, the old token dies, the old tab is told', async () => {
  const c = await setup();
  const token = await c.join();
  const pres = { 'x-presenter-token': token };
  const res = fakeRes();
  c.stage.subscribe(res, (await c.call('GET', `/${c.code}/stream`, { headers: pres, query: { role: 'presenter' } })).stream, { now: c.clock.t });
  assert.strictEqual((await c.call('POST', `/${c.code}/handoff`, { query: { t: 'f'.repeat(64) }, body: {} })).status, 403);
  const { ticket } = (await c.call('POST', `/${c.code}/handoff`, { query: { t: token }, body: {} })).body;
  assert.match(ticket, /^[0-9a-f]{64}$/);
  const take = () => c.call('POST', '/join', { body: { presenterCode: c.code, handoff: ticket, canPresent: true } });
  const taken = await take();
  assert.strictEqual(taken.status, 200);
  assert.strictEqual(taken.body.name, 'Pat');
  assert.notStrictEqual(taken.body.presenterToken, token);
  assert.match(res.text(), /"type":"bye","data":\{"reason":"moved"\}/);
  assert.strictEqual((await c.call('POST', `/${c.code}/handoff`, { query: { t: token }, body: {} })).status, 403);
  assert.strictEqual((await take()).status, 410);
});

test('a ticket that was revoked, or is ten minutes old, is refused', async () => {
  const c = await setup();
  const token = await c.join();
  const mint = async () => (await c.call('POST', `/${c.code}/handoff`, { query: { t: token }, body: {} })).body.ticket;
  const take = (ticket) => c.call('POST', '/join', { body: { presenterCode: c.code, handoff: ticket } });
  const revoked = await mint();
  await c.call('POST', `/${c.code}/handoff`, { query: { t: token }, body: { revoke: true } });
  assert.strictEqual((await take(revoked)).status, 410);
  const old = await mint();
  for (let i = 0; i < 61; i++) { c.clock.t += 10000; await c.beat(); }
  assert.strictEqual((await take(old)).status, 410);
});

// Day 31: the Mac says whether a presenter joining now would get the audience screen, and a page not yet in can read it.
test('laptop: said back by /mode and the knock once the Mac says it; absent until then, and for an older Mac', async () => {
  const c = await setup();
  const k = (await c.call('POST', '/join', { body: { presenterCode: c.code, name: 'Pat', canPresent: true } })).body;
  const knock = async () => (await c.call('GET', `/${c.code}/knock`, { query: { t: k.presenterToken } })).body;
  const post = (body) => c.call('POST', `/${c.code}/mode`, { headers: c.host, body });
  await post({ mode: 'share' });
  assert.ok(!('laptop' in (await c.mode()).body) && !('laptop' in await knock()));
  await post({ mode: 'share', laptop: true });
  assert.deepStrictEqual([(await c.mode()).body.laptop, (await knock()).laptop], [true, true]);
  await post({ mode: 'share' });
  assert.strictEqual((await c.mode()).body.laptop, true, 'a post without it changes nothing');
  await post({ mode: 'share', laptop: false });
  assert.deepStrictEqual([(await c.mode()).body.laptop, (await knock()).laptop], [false, false]);
});
