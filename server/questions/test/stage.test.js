'use strict';
const test = require('node:test');
const assert = require('node:assert');
const { EventEmitter } = require('node:events');
const { handle } = require('../appsail/core');
const { makeStage } = require('../appsail/stage');
const { makeLimits } = require('../appsail/limits');

function fakeStore() {
  const s = { sessions: {} };
  return Object.assign(s, { async getSession(c) { return s.sessions[c] || null; }, async createSession(x) { s.sessions[x.code] = x; } });
}
function fakeRes() {
  const r = new EventEmitter();
  r.chunks = []; r.ended = false;
  r.write = (c) => { r.chunks.push(c); return true; };
  r.end = () => { if (!r.ended) { r.ended = true; r.emit('close'); } };
  r.text = () => r.chunks.join('');
  return r;
}
const noTimers = () => ({ unref() {} });
let n = 0;
const rnd = (len) => Buffer.alloc(len, 0).map((_, i) => (++n * 31 + i * 7) % 251);

async function setup(opts = {}) {
  const store = fakeStore();
  const stage = makeStage({ randomBytes: rnd, setInterval: noTimers, probe: opts.probe });
  const created = await handle({ method: 'POST', path: '/api/questions/session', body: { title: 't' }, store, now: 1000, randomBytes: rnd });
  const { code, hostKey } = created.body;
  const call = (method, path, o = {}) => stage.handle({ method, path: '/api/stage' + path, headers: o.headers || {}, query: o.query || {}, body: o.body, store, now: o.now || 2000, ip: o.ip || '1.1.1.1', limits: o.limits || null });
  const host = { 'x-host-key': hostKey };
  const reg = await call('POST', '/session', { headers: host, body: { code } });
  return { store, stage, call, code, hostKey, host, presenterCode: reg.body.presenterCode, reg };
}
async function joined(ctx) {
  const j = await ctx.call('POST', '/join', { body: { presenterCode: ctx.presenterCode } });
  return { token: j.body.presenterToken, pres: { 'x-presenter-token': j.body.presenterToken }, j };
}

test('session: needs the questions host key; code is six chars; unknown/expired are 404', async () => {
  const c = await setup();
  assert.strictEqual(c.reg.status, 200);
  assert.match(c.reg.body.presenterCode, /^[23456789A-HJKMNP-Z]{6}$/);
  assert.notStrictEqual(c.reg.body.presenterCode, c.code);
  assert.strictEqual((await c.call('POST', '/session', { headers: { 'x-host-key': 'wrong' }, body: { code: c.code } })).status, 403);
  assert.strictEqual((await c.call('POST', '/session', { body: { code: c.code } })).status, 403);
  assert.strictEqual((await c.call('POST', '/session', { headers: c.host, body: { code: 'ZZZZZZ' } })).status, 404);
  assert.strictEqual((await c.call('POST', '/session', { headers: c.host, body: {} })).status, 404);
  assert.strictEqual((await c.call('POST', '/session', { headers: c.host, body: { code: c.code }, now: 1000 + 25 * 3600 * 1000 })).status, 404);
});

test('join: only the presenter code works (never the audience code); token is 32 random bytes', async () => {
  const c = await setup();
  assert.strictEqual((await c.call('POST', '/join', { body: { presenterCode: c.code } })).status, 404);   // the audience code
  assert.strictEqual((await c.call('POST', '/join', { body: { presenterCode: 'ABC234' } })).status, 404);
  assert.strictEqual((await c.call('POST', '/join', { body: {} })).status, 404);
  const { token } = await joined(c);
  assert.match(token, /^[0-9a-f]{64}$/);
  const a = (await c.call('POST', '/join', { body: { presenterCode: c.presenterCode.toLowerCase() } })).body.presenterToken;
  assert.notStrictEqual(a, token);
});

test('a code expires with the questions session', async () => {
  const c = await setup();
  assert.strictEqual((await c.call('POST', '/join', { body: { presenterCode: c.presenterCode }, now: 1000 + 25 * 3600 * 1000 })).status, 404);
});

test('join tells the host `joined`; a second join sends bye to the first presenter and kills its token', async () => {
  const c = await setup();
  const one = await joined(c);
  const hostRes = fakeRes();
  c.stage.subscribe(hostRes, (await c.call('GET', `/${c.presenterCode}/stream`, { headers: c.host, query: { role: 'host' } })).stream, { now: 2000 });
  assert.match(hostRes.text(), /"type":"joined"/);   // replayed
  const presRes = fakeRes();
  const sub = (await c.call('GET', `/${c.presenterCode}/stream`, { headers: one.pres, query: { role: 'presenter' } })).stream;
  c.stage.subscribe(presRes, sub, { now: 2000 });
  const two = await joined(c);
  assert.match(presRes.text(), /event: signal\ndata: .*"type":"bye","data":\{"reason":"replaced"\}/);
  assert.ok(presRes.ended);
  assert.strictEqual(hostRes.text().match(/"type":"joined"/g).length, 2);
  assert.strictEqual((await c.call('POST', `/${c.presenterCode}/signal`, { headers: one.pres, body: { to: 'host', type: 'ice' } })).status, 403);
  assert.strictEqual((await c.call('POST', `/${c.presenterCode}/signal`, { headers: two.pres, body: { to: 'host', type: 'ice' } })).status, 200);
});

test('rotate: a repeat call gives a new code, the old one dies, a live presenter hears bye', async () => {
  const c = await setup();
  const p = await joined(c);
  const res = fakeRes();
  c.stage.subscribe(res, (await c.call('GET', `/${c.presenterCode}/stream`, { headers: p.pres, query: { role: 'presenter' } })).stream);
  const again = await c.call('POST', '/session', { headers: c.host, body: { code: c.code } });
  assert.notStrictEqual(again.body.presenterCode, c.presenterCode);
  assert.match(res.text(), /"type":"bye","data":\{"reason":"rotated"\}/);
  assert.strictEqual((await c.call('POST', '/join', { body: { presenterCode: c.presenterCode } })).status, 404);
  assert.strictEqual((await c.call('POST', '/join', { body: { presenterCode: again.body.presenterCode } })).status, 200);
  assert.strictEqual((await c.call('POST', `/${c.presenterCode}/signal`, { headers: p.pres, body: { to: 'host', type: 'ice' } })).status, 404);
});

test('signals: auth, direction, validation, polling with after', async () => {
  const c = await setup();
  const p = await joined(c);
  const sig = (headers, body) => c.call('POST', `/${c.presenterCode}/signal`, { headers, body });
  assert.strictEqual((await sig({}, { to: 'host', type: 'offer' })).status, 403);
  assert.strictEqual((await sig({ 'x-host-key': 'nope' }, { to: 'presenter', type: 'answer' })).status, 403);
  assert.strictEqual((await sig(c.host, { to: 'host', type: 'answer' })).status, 400);        // to yourself
  assert.strictEqual((await sig(p.pres, { to: 'host', type: 'zap' })).status, 400);
  assert.strictEqual((await sig(p.pres, { to: 'host', type: 'offer', data: { sdp: 'x'.repeat(40000) } })).status, 400);
  const o = await sig(p.pres, { to: 'host', type: 'offer', data: { sdp: 'v=0' } });
  assert.strictEqual(o.status, 200);
  const a = await sig(c.host, { to: 'presenter', type: 'answer', data: { sdp: 'v=0 answer' } });
  assert.ok(a.body.seq > o.body.seq);
  const forHost = await c.call('GET', `/${c.presenterCode}/signals`, { headers: c.host, query: { role: 'host', after: '0' } });
  assert.deepStrictEqual(forHost.body.signals.map((s) => s.type), ['joined', 'offer']);
  const after = await c.call('GET', `/${c.presenterCode}/signals`, { headers: c.host, query: { role: 'host', after: String(forHost.body.signals[0].seq) } });
  assert.deepStrictEqual(after.body.signals.map((s) => s.type), ['offer']);
  const forPres = await c.call('GET', `/${c.presenterCode}/signals`, { headers: p.pres, query: { role: 'presenter' } });
  assert.deepStrictEqual(forPres.body.signals.map((s) => s.data.sdp), ['v=0 answer']);
  // wrong role claimed with the other side's credentials
  assert.strictEqual((await c.call('GET', `/${c.presenterCode}/signals`, { headers: p.pres, query: { role: 'host' } })).status, 403);
  assert.strictEqual((await c.call('GET', `/${c.presenterCode}/signals`, { headers: c.host, query: {} })).status, 400);
  // the browser's EventSource cannot set headers: ?t= works for the presenter only
  assert.strictEqual((await c.call('GET', `/${c.presenterCode}/signals`, { query: { role: 'presenter', t: p.token } })).status, 200);
  assert.strictEqual((await c.call('GET', `/${c.presenterCode}/signals`, { query: { role: 'host', t: p.token } })).status, 403);
});

test('browsers send the presenter token as ?t= (no custom header, so no CORS preflight)', async () => {
  const c = await setup({ probe: async () => ({ mode: 'direct', src: 'https://a.com/' }) });
  const p = await joined(c);
  const sig = await c.call('POST', `/${c.presenterCode}/signal`, { query: { t: p.token }, body: { to: 'host', type: 'offer', data: { sdp: 'v=0' } } });
  assert.strictEqual(sig.status, 200);
  assert.strictEqual((await c.call('POST', `/${c.presenterCode}/signal`, { query: { t: 'wrong' }, body: { to: 'host', type: 'offer' } })).status, 403);
  assert.strictEqual((await c.call('POST', '/link', { query: { t: p.token }, body: { url: 'a.com' } })).body.mode, 'direct');
  assert.strictEqual((await c.call('POST', '/link', { query: { t: 'wrong' }, body: { url: 'a.com' } })).status, 403);
});

test('SSE: signals arrive live, replay from Last-Event-ID, and only to their destination', async () => {
  const c = await setup();
  const p = await joined(c);
  const hostRes = fakeRes(), presRes = fakeRes();
  const hs = (await c.call('GET', `/${c.presenterCode}/stream`, { headers: c.host, query: { role: 'host' } })).stream;
  c.stage.subscribe(hostRes, hs, { now: 2000 });
  c.stage.subscribe(presRes, (await c.call('GET', `/${c.presenterCode}/stream`, { query: { role: 'presenter', t: p.token } })).stream, { now: 2000 });
  await c.call('POST', `/${c.presenterCode}/signal`, { headers: p.pres, body: { to: 'host', type: 'offer', data: { sdp: 'o' } } });
  await c.call('POST', `/${c.presenterCode}/signal`, { headers: c.host, body: { to: 'presenter', type: 'answer', data: { sdp: 'a' } } });
  assert.match(hostRes.text(), /"type":"offer"/);
  assert.doesNotMatch(hostRes.text(), /"type":"answer"/);
  assert.match(presRes.text(), /"type":"answer"/);
  assert.doesNotMatch(presRes.text(), /"type":"offer"/);
  // reconnect with Last-Event-ID skips what was seen
  const again = await c.call('GET', `/${c.presenterCode}/stream`, { headers: { ...c.host, 'last-event-id': '1' }, query: { role: 'host' } });
  assert.strictEqual(again.stream.after, 1);
  const r2 = fakeRes(); c.stage.subscribe(r2, again.stream, { now: 2000 });
  assert.doesNotMatch(r2.text(), /"type":"joined"/);
  assert.match(r2.text(), /"type":"offer"/);
});

test('SSE caps: two per role per session (oldest dropped), per IP, and cleanup on close', async () => {
  const c = await setup();
  const subs = [];
  for (let i = 0; i < 3; i++) {
    const r = fakeRes();
    const stream = (await c.call('GET', `/${c.presenterCode}/stream`, { headers: c.host, query: { role: 'host' } })).stream;
    assert.ok(c.stage.subscribe(r, stream, { ip: '9.9.9.9' }));
    subs.push(r);
  }
  assert.ok(subs[0].ended);
  assert.ok(!subs[1].ended && !subs[2].ended);
  assert.strictEqual(c.stage.stats().streams, 2);
  subs[1].end(); subs[2].end();
  assert.strictEqual(c.stage.stats().streams, 0);
  // per IP: 8
  let admitted = 0;
  for (let i = 0; i < 12; i++) {
    const cx = await setup();
    const stream = (await cx.call('GET', `/${cx.presenterCode}/stream`, { headers: cx.host, query: { role: 'host' } })).stream;
    if (cx.stage.subscribe(fakeRes(), stream, { ip: '7.7.7.7' })) admitted++;
  }
  assert.strictEqual(admitted, 12);   // separate stages: separate counters
  const one = await setup(); let ok = 0;
  const sessions = [];
  for (let i = 0; i < 10; i++) {
    const created = await handle({ method: 'POST', path: '/api/questions/session', body: {}, store: one.store, now: 1000, randomBytes: rnd });
    const reg = await one.call('POST', '/session', { headers: { 'x-host-key': created.body.hostKey }, body: { code: created.body.code } });
    sessions.push({ reg, key: created.body.hostKey });
  }
  for (const s of sessions) {
    const stream = (await one.call('GET', `/${s.reg.body.presenterCode}/stream`, { headers: { 'x-host-key': s.key }, query: { role: 'host' } })).stream;
    if (one.stage.subscribe(fakeRes(), stream, { ip: '5.5.5.5' })) ok++;
  }
  assert.strictEqual(ok, 8);
});

test('rate limits per IP: 11th join and 601st signal in a minute are refused', async () => {
  const limits = makeLimits();
  const c = await setup();
  for (let i = 0; i < 10; i++) assert.strictEqual((await c.call('POST', '/join', { body: { presenterCode: c.presenterCode }, limits, now: 5000 })).status, 200);
  assert.strictEqual((await c.call('POST', '/join', { body: { presenterCode: c.presenterCode }, limits, now: 5000 })).status, 429);
  assert.strictEqual((await c.call('POST', '/join', { body: { presenterCode: c.presenterCode }, limits, now: 5000, ip: '2.2.2.2' })).status, 200);
  assert.strictEqual((await c.call('POST', '/join', { body: { presenterCode: c.presenterCode }, limits, now: 5000 + 61000 })).status, 200);
  const p = await joined(c);
  const l2 = makeLimits();
  let last = 0;
  for (let i = 0; i < 601; i++) last = (await c.call('POST', `/${c.presenterCode}/signal`, { headers: p.pres, body: { to: 'host', type: 'ice' }, limits: l2, now: 9000 })).status;
  assert.strictEqual(last, 429);
});

test('session creation is rate limited too', async () => {
  const limits = makeLimits(); const c = await setup();
  let last = 0;
  for (let i = 0; i < 21; i++) last = (await c.call('POST', '/session', { headers: c.host, body: { code: c.code }, limits, now: 3000 })).status;
  assert.strictEqual(last, 429);
});

test('link: needs the presenter token; invalid and direct pass through; a mirror gets a key that opens until the presenter leaves', async () => {
  const answers = [
    { mode: 'direct', src: 'https://a.com/' },
    { mode: 'mirror', origin: 'https://b.com', target: '/deck?x=1' },
    { mode: 'mirror', origin: 'https://c.com', target: '/' },
  ];
  const c = await setup({ probe: async () => answers.shift() });
  assert.strictEqual((await c.call('POST', '/link', { body: { url: 'a.com' } })).status, 403);
  assert.strictEqual((await c.call('POST', '/link', { headers: { 'x-presenter-token': 'x' }, body: { url: 'a.com' } })).status, 403);
  const p = await joined(c);
  assert.strictEqual((await c.call('POST', '/link', { headers: p.pres, body: { url: 'a.com' } })).body.mode, 'direct');
  const m = await c.call('POST', '/link', { headers: p.pres, body: { url: 'b.com' } });
  assert.strictEqual(m.body.mode, 'mirror');
  const key = new URL(m.body.src, 'http://x').searchParams.get('k');
  assert.match(m.body.src, /^\/m\/__enter\?k=[0-9a-f]{48}&to=%2Fdeck%3Fx%3D1$/);
  assert.strictEqual(c.stage.mirrorFor(key, 2000).origin.origin, 'https://b.com');
  assert.strictEqual(c.stage.mirrorFor('nope', 2000), null);
  // one origin per presenter session: a new mirror replaces the old key
  const m2 = await c.call('POST', '/link', { headers: p.pres, body: { url: 'c.com' } });
  assert.strictEqual(c.stage.mirrorFor(key, 2000), null);
  const key2 = new URL(m2.body.src, 'http://x').searchParams.get('k');
  assert.strictEqual(c.stage.mirrorFor(key2, 2000).origin.origin, 'https://c.com');
  // a new presenter ends the mirror
  await joined(c);
  assert.strictEqual(c.stage.mirrorFor(key2, 2000), null);
  assert.strictEqual((await c.call('POST', '/link', { headers: p.pres, body: { url: 'c.com' } })).status, 403);   // old token
});

test('mirror key stops working when the questions session expires', async () => {
  const c = await setup({ probe: async () => ({ mode: 'mirror', origin: 'https://b.com', target: '/' }) });
  const p = await joined(c);
  const m = await c.call('POST', '/link', { headers: p.pres, body: { url: 'b.com' } });
  const key = new URL(m.body.src, 'http://x').searchParams.get('k');
  assert.ok(c.stage.mirrorFor(key, 5000));
  assert.strictEqual(c.stage.mirrorFor(key, 1000 + 25 * 3600 * 1000), null);
});

test('link: junk url is invalid, not an error', async () => {
  const c = await setup({ probe: async () => { throw new Error('should not be called'); } });
  const p = await joined(c);
  assert.strictEqual((await c.call('POST', '/link', { headers: p.pres, body: { url: 5 } })).body.mode, 'invalid');
  assert.strictEqual((await c.call('POST', '/link', { headers: p.pres, body: { url: 'x'.repeat(3000) } })).body.mode, 'invalid');
});

test('unknown routes and codes are 404', async () => {
  const c = await setup();
  assert.strictEqual((await c.call('GET', '/nothing')).status, 404);
  assert.strictEqual((await c.call('POST', '/ZZZZZZ/signal', { headers: c.host, body: { to: 'presenter', type: 'bye' } })).status, 404);
  assert.strictEqual((await c.call('GET', `/${c.presenterCode}/frob`, { headers: c.host })).status, 404);
});
