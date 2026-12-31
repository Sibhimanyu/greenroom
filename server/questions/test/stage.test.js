'use strict';
const test = require('node:test');
const assert = require('node:assert');
const { EventEmitter } = require('node:events');
const { handle } = require('../appsail/core');
const { makeStage } = require('../appsail/stage');
const { makeLimits } = require('../appsail/limits');

function fakeStore() {
  const s = { sessions: {} };
  return Object.assign(s, { async getSession(c) { return s.sessions[c] || null; }, async getSessionByTeamCode(c) { return Object.values(s.sessions).find((x) => x.team_code === c) || null; }, async endSession(c, now) { s.sessions[c].expires_at = now; }, async closeSession(c) { s.sessions[c].is_open = false; }, async createSession(x) { s.sessions[x.code] = x; } });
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
  const stage = makeStage({ randomBytes: rnd, setInterval: noTimers, startSeq: 0 });
  const created = await handle({ method: 'POST', path: '/api/questions/session', body: { title: 't', teamCode: true }, store, now: 1000, randomBytes: rnd });
  const { code: audienceCode, teamCode: code, hostKey } = created.body;   // the stage and co-host rooms are the TEAM code's
  void audienceCode;
  const call = (method, path, o = {}) => stage.handle({ method, path: '/api/stage' + path, headers: o.headers || {}, query: o.query || {}, body: o.body, store, now: o.now || 2000, ip: o.ip || '1.1.1.1', limits: o.limits || null });
  const host = { 'x-host-key': hostKey };
  const reg = await call('POST', '/session', { headers: host, body: { code } });
  return { store, stage, call, code, audienceCode, hostKey, host, presenterCode: reg.body.presenterCode, reg };
}
const DAY = 24 * 3600 * 1000;
const HOUR = 3600 * 1000;
// A presenter who knocked and was allowed.
async function joined(ctx, o = {}) {
  const j = await ctx.call('POST', '/join', { body: { presenterCode: ctx.presenterCode, name: o.name === undefined ? 'Pat' : o.name, browser: o.browser, canPresent: o.canPresent }, headers: o.headers, now: o.now });
  const admit = await ctx.call('POST', `/${ctx.presenterCode}/admit`, { headers: ctx.host, body: { id: j.body.knockId, allow: true }, now: o.now });
  return { token: j.body.presenterToken, pres: { 'x-presenter-token': j.body.presenterToken }, j, admit, id: j.body.knockId };
}
// A presenter who knocked and is still waiting.
async function knocked(ctx, o = {}) {
  const j = await ctx.call('POST', '/join', { body: { presenterCode: ctx.presenterCode, name: o.name === undefined ? 'Pat' : o.name, browser: o.browser, canPresent: o.canPresent }, headers: o.headers, now: o.now });
  return { token: j.body.presenterToken, pres: { 'x-presenter-token': j.body.presenterToken }, id: j.body.knockId, j };
}
const hostSignals = async (ctx, after = 0) => (await ctx.call('GET', `/${ctx.presenterCode}/signals`, { headers: ctx.host, query: { role: 'host', after: String(after) } })).body.signals;

test('session: needs the questions host key; the presenter code IS the questions code; unknown/expired are 404', async () => {
  const c = await setup();
  assert.strictEqual(c.reg.status, 200);
  assert.strictEqual(c.reg.body.presenterCode, c.code);
  assert.strictEqual((await c.call('POST', '/session', { headers: { 'x-host-key': 'wrong' }, body: { code: c.code } })).status, 403);
  assert.strictEqual((await c.call('POST', '/session', { body: { code: c.code } })).status, 403);
  assert.strictEqual((await c.call('POST', '/session', { headers: c.host, body: { code: '999999' } })).status, 404);
  assert.strictEqual((await c.call('POST', '/session', { headers: c.host, body: {} })).status, 404);
  assert.strictEqual((await c.call('POST', '/session', { headers: c.host, body: { code: c.code }, now: 1000 + 13 * HOUR })).status, 404);
});

test('join: one code; a wrong code is 404; the pending token is 32 random bytes; every knock gets its own', async () => {
  const c = await setup();
  assert.strictEqual((await c.call('POST', '/join', { body: { presenterCode: '482015', name: 'Pat' } })).status, 404);
  assert.strictEqual((await c.call('POST', '/join', { body: {} })).status, 404);
  const { token, id } = await knocked(c);
  assert.match(token, /^[0-9a-f]{64}$/);
  assert.match(id, /^[0-9a-f]{16}$/);
  const a = (await c.call('POST', '/join', { body: { presenterCode: c.presenterCode.toLowerCase(), name: 'Pat' } })).body.presenterToken;
  assert.notStrictEqual(a, token);
});

test('a code expires with the questions session (12 hours)', async () => {
  const c = await setup();
  assert.strictEqual((await c.call('POST', '/join', { body: { presenterCode: c.presenterCode, name: 'Pat' }, now: 1000 + 11 * HOUR })).status, 200);
  assert.strictEqual((await c.call('POST', '/join', { body: { presenterCode: c.presenterCode, name: 'Pat' }, now: 1000 + 13 * HOUR })).status, 404);
});

test('allowing a second presenter sends bye `replaced` to the first presenter and kills its token', async () => {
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

test('closing the room: the presenter hears bye "closed" with a number above the last it saw', async () => {
  const c = await setup();
  const p = await joined(c);
  const res = fakeRes();
  c.stage.subscribe(res, (await c.call('GET', `/${c.presenterCode}/stream`, { headers: p.pres, query: { role: 'presenter' } })).stream);
  const seqs = [...res.text().matchAll(/"seq":(\d+)/g)].map((m) => +m[1]);
  c.stage.closeRoom(c.code);
  const bye = JSON.parse(res.text().match(/data: (\{[^\n]*"type":"bye"[^\n]*\})/)[1]);
  assert.strictEqual(bye.data.reason, 'closed');
  assert.ok(bye.seq > Math.max(0, ...seqs));
  assert.ok(res.ended);
});

test('reset: a repeat /session keeps the code but drops the presenter (bye rotated) and clears knocks', async () => {
  const c = await setup();
  const p = await joined(c);
  const res = fakeRes();
  c.stage.subscribe(res, (await c.call('GET', `/${c.presenterCode}/stream`, { headers: p.pres, query: { role: 'presenter' } })).stream);
  const again = await c.call('POST', '/session', { headers: c.host, body: { code: c.code } });
  assert.match(res.text(), /"type":"bye","data":\{"reason":"rotated"\}/);
  assert.strictEqual(again.body.presenterCode, c.presenterCode);   // same code, fresh state
  assert.strictEqual((await c.call('POST', `/${c.presenterCode}/signal`, { headers: p.pres, body: { to: 'host', type: 'ice' } })).status, 403);   // old token is dead
  assert.strictEqual((await c.call('GET', `/${c.presenterCode}/knock`, { query: { t: p.token } })).status, 403);
  assert.strictEqual((await c.call('POST', '/join', { body: { presenterCode: c.presenterCode, name: 'Pat', presenterToken: p.token } })).body.knockId.length, 16);   // must knock again
});

test('S12.15 kick: the presenter hears bye removed, its token is dead, a reload knocks again; needs the host key', async () => {
  const c = await setup();
  const p = await joined(c);
  const res = fakeRes();
  c.stage.subscribe(res, (await c.call('GET', `/${c.presenterCode}/stream`, { headers: p.pres, query: { role: 'presenter' } })).stream);
  assert.strictEqual((await c.call('POST', `/${c.presenterCode}/kick`, { headers: p.pres })).status, 403);   // the presenter cannot kick itself
  const k = await c.call('POST', `/${c.presenterCode}/kick`, { headers: c.host });
  assert.deepStrictEqual(k.body, { ok: true, removed: true });
  assert.match(res.text(), /"type":"bye","data":\{"reason":"removed"\}/);
  assert.ok(res.ended);
  assert.strictEqual((await c.call('POST', `/${c.presenterCode}/signal`, { headers: p.pres, body: { to: 'host', type: 'ice' } })).status, 403);
  assert.strictEqual((await c.call('GET', `/${c.presenterCode}/knock`, { query: { t: p.token } })).body.state, 'expired');
  const again = await c.call('POST', '/join', { body: { presenterCode: c.presenterCode, name: 'Pat', presenterToken: p.token } });
  assert.strictEqual(again.body.knockId.length, 16);   // a reload must knock and be allowed again
  assert.deepStrictEqual((await c.call('POST', `/${c.presenterCode}/kick`, { headers: c.host })).body, { ok: true, removed: false });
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
  const c = await setup();
  const p = await joined(c);
  const sig = await c.call('POST', `/${c.presenterCode}/signal`, { query: { t: p.token }, body: { to: 'host', type: 'offer', data: { sdp: 'v=0' } } });
  assert.strictEqual(sig.status, 200);
  assert.strictEqual((await c.call('POST', `/${c.presenterCode}/signal`, { query: { t: 'wrong' }, body: { to: 'host', type: 'offer' } })).status, 403);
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
  const again = await c.call('GET', `/${c.presenterCode}/stream`, { headers: { ...c.host, 'last-event-id': '2' }, query: { role: 'host' } });
  assert.strictEqual(again.stream.after, 2);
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
    const created = await handle({ method: 'POST', path: '/api/questions/session', body: { teamCode: true }, store: one.store, now: 1000, randomBytes: rnd });
    const reg = await one.call('POST', '/session', { headers: { 'x-host-key': created.body.hostKey }, body: { code: created.body.teamCode } });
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
  const p = await joined(c);
  const rejoin = (o = {}) => c.call('POST', '/join', { body: { presenterCode: c.presenterCode, name: 'Pat', presenterToken: p.token }, limits, now: 5000, ...o });
  for (let i = 0; i < 10; i++) assert.strictEqual((await rejoin()).status, 200);
  assert.strictEqual((await rejoin()).status, 429);
  assert.strictEqual((await rejoin({ ip: '2.2.2.2' })).status, 200);
  assert.strictEqual((await rejoin({ now: 5000 + 61000 })).status, 200);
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

test('link: presenting links were removed, the endpoint answers 410 gone', async () => {
  const c = await setup();
  const p = await joined(c);
  for (const o of [{ body: { url: 'a.com' } }, { headers: p.pres, body: { url: 'a.com' } }, { query: { t: p.token }, body: { url: 'a.com' } }]) {
    const r = await c.call('POST', '/link', o);
    assert.strictEqual(r.status, 410); assert.deepStrictEqual(r.body, { error: 'gone' });
  }
});

test('unknown routes and codes are 404', async () => {
  const c = await setup();
  assert.strictEqual((await c.call('GET', '/nothing')).status, 404);
  assert.strictEqual((await c.call('POST', '/999999/signal', { headers: c.host, body: { to: 'presenter', type: 'bye' } })).status, 404);
  assert.strictEqual((await c.call('GET', `/${c.presenterCode}/frob`, { headers: c.host })).status, 404);
});

// ---- S12: knock, admit ----
const CHROME_WIN = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/126.0.0.0 Safari/537.36';

test('S12.11 join knocks: the host hears knock with the cleaned name', async () => {
  const c = await setup();
  const a = await knocked(c, { name: '  Priya   Raman  ' });
  const b = await knocked(c, { name: 'Dev', headers: { 'user-agent': CHROME_WIN } });
  const long = await knocked(c, { name: 'n'.repeat(80) });
  const sigs = await hostSignals(c);
  assert.deepStrictEqual(sigs.map((x) => x.type), ['knock', 'knock', 'knock']);
  assert.deepStrictEqual(sigs[0].data, { id: a.id, label: 'Priya Raman', browser: '', canPresent: false });
  assert.deepStrictEqual(sigs[1].data, { id: b.id, label: 'Dev', browser: '', canPresent: false });   // the name wins over the User-Agent
  assert.strictEqual(sigs[2].data.label, 'n'.repeat(40));
  assert.strictEqual(long.j.status, 200);
  assert.strictEqual((await c.call('GET', `/${c.presenterCode}/signals`, { query: { role: 'presenter', t: a.token } })).status, 403);   // not even to read
});

test('S12.11a a presenter must give a name: none, blank or control characters is 400 name_required and nothing knocks; a hop device and a resume need none', async () => {
  const c = await setup();
  for (const name of [undefined, '', '   ', '\n\t\u0000', 42, null]) {
    const r = await c.call('POST', '/join', { body: { presenterCode: c.presenterCode, name } });
    assert.strictEqual(r.status, 400);
    assert.deepStrictEqual(r.body, { error: 'name_required' });
  }
  assert.deepStrictEqual(await hostSignals(c), [], 'no knock reached the host');
  const ok = await c.call('POST', '/join', { body: { presenterCode: c.presenterCode, name: '  Priya  ' } });
  assert.strictEqual(ok.status, 200);
  assert.strictEqual(ok.body.knockId.length, 16);
  const hop = await c.call('POST', '/join', { body: { presenterCode: c.presenterCode, kind: 'hop' } });
  assert.strictEqual(hop.status, 200);
  const p = await joined(c, { name: 'Sam' });
  const back = await c.call('POST', '/join', { body: { presenterCode: c.presenterCode, presenterToken: p.token } });
  assert.strictEqual(back.status, 200);
});

test('S12.11 a knock carries the page\'s browser label (cleaned, 40 characters) and canPresent', async () => {
  const c = await setup();
  const a = await knocked(c, { name: 'Sibhi', browser: 'Chrome 131 on macOS', canPresent: true });
  const b = await knocked(c, { browser: '  <b>Evil</b>\n\u0000 ' + 'x'.repeat(80), canPresent: 'yes' });
  const d = await knocked(c, { browser: 42 });
  const sigs = await hostSignals(c);
  assert.deepStrictEqual(sigs[0].data, { id: a.id, label: 'Sibhi', browser: 'Chrome 131 on macOS', canPresent: true });
  assert.ok(sigs[1].data.browser.length <= 40 && !/[<>\n\u0000]/.test(sigs[1].data.browser) && sigs[1].data.browser.startsWith('b Evil /b'));
  assert.strictEqual(sigs[1].data.canPresent, false);   // only a real true counts
  assert.strictEqual(sigs[2].data.browser, '');
  assert.ok(d.id);
});

test('S12.11 a knock does not drop the allowed presenter', async () => {
  const c = await setup();
  const p = await joined(c);
  await knocked(c);
  assert.strictEqual((await c.call('POST', `/${c.presenterCode}/signal`, { headers: p.pres, body: { to: 'host', type: 'ice' } })).status, 200);
});

test('S12.12 a pending token is refused everywhere: signals, streams, polling; only /knock answers', async () => {
  const c = await setup();
  const k = await knocked(c);
  const code = c.presenterCode;
  assert.strictEqual((await c.call('POST', `/${code}/signal`, { headers: k.pres, body: { to: 'host', type: 'offer', data: {} } })).status, 403);
  assert.strictEqual((await c.call('POST', `/${code}/signal`, { query: { t: k.token }, body: { to: 'host', type: 'offer', data: {} } })).status, 403);
  assert.strictEqual((await c.call('GET', `/${code}/stream`, { query: { role: 'presenter', t: k.token } })).status, 403);
  assert.strictEqual((await c.call('GET', `/${code}/signals`, { query: { role: 'presenter', t: k.token } })).status, 403);
  assert.strictEqual((await c.call('GET', `/${code}/signals`, { query: { role: 'host', t: k.token } })).status, 403);
  assert.strictEqual((await c.call('POST', `/${code}/admit`, { headers: k.pres, body: { id: k.id, allow: true } })).status, 403);   // cannot let itself in
  // a rejoin with a pending token is not a rejoin: it knocks again
  const again = await c.call('POST', '/join', { body: { presenterCode: code, name: 'Pat', presenterToken: k.token } });
  assert.notStrictEqual(again.body.presenterToken, k.token);
  assert.ok(again.body.knockId);
  assert.deepStrictEqual((await c.call('GET', `/${code}/knock`, { query: { t: k.token } })).body, { state: 'pending', mode: null });
});

test('S12.12 knock: states, unknown token, rate limited as signal', async () => {
  const c = await setup();
  const k = await knocked(c);
  const poll = (t, o = {}) => c.call('GET', `/${c.presenterCode}/knock`, { query: { t }, ...o });
  assert.deepStrictEqual((await poll(k.token)).body, { state: 'pending', mode: null });
  assert.strictEqual((await poll('nope')).status, 403);
  assert.strictEqual((await poll(undefined)).status, 403);
  assert.strictEqual((await c.call('GET', '/999999/knock', { query: { t: k.token } })).status, 404);
  const limits = makeLimits(); let last = 0;
  for (let i = 0; i < 601; i++) last = (await poll(k.token, { limits, now: 9000 })).status;
  assert.strictEqual(last, 429);
});

test('S12.11 at most 5 knocks wait; the 6th is 429 with the words; an answer frees a place', async () => {
  const c = await setup();
  const ks = [];
  for (let i = 0; i < 5; i++) ks.push(await knocked(c));
  const sixth = await c.call('POST', '/join', { body: { presenterCode: c.presenterCode, name: 'Pat' } });
  assert.strictEqual(sixth.status, 429);
  assert.strictEqual(sixth.body.error, 'The host already has people waiting. Try again in a minute.');
  await c.call('POST', `/${c.presenterCode}/admit`, { headers: c.host, body: { id: ks[0].id, allow: false } });
  assert.strictEqual((await c.call('POST', '/join', { body: { presenterCode: c.presenterCode, name: 'Pat' } })).status, 200);
});

test('S12.11 a knock unanswered for 2 minutes expires and the host hears knock-gone', async () => {
  const c = await setup();
  const k = await knocked(c, { now: 2000 });
  const other = await knocked(c, { now: 100000 });
  assert.deepStrictEqual((await c.call('GET', `/${c.presenterCode}/knock`, { query: { t: k.token }, now: 121999 })).body, { state: 'pending', mode: null });
  assert.deepStrictEqual((await c.call('GET', `/${c.presenterCode}/knock`, { query: { t: k.token }, now: 122000 })).body, { state: 'expired', mode: null });
  assert.deepStrictEqual((await c.call('GET', `/${c.presenterCode}/knock`, { query: { t: other.token }, now: 122000 })).body, { state: 'pending', mode: null });
  const gone = (await c.call('GET', `/${c.presenterCode}/signals`, { headers: c.host, query: { role: 'host' }, now: 122000 })).body.signals.filter((s) => s.type === 'knock-gone');
  assert.deepStrictEqual(gone.map((s) => s.data), [{ id: k.id }]);
  // too late to allow
  assert.strictEqual((await c.call('POST', `/${c.presenterCode}/admit`, { headers: c.host, body: { id: k.id, allow: true }, now: 122000 })).status, 404);
  // the sweep does it too, without anyone polling
  c.stage.sweep(100000 + 120000);
  const gone2 = (await c.call('GET', `/${c.presenterCode}/signals`, { headers: c.host, query: { role: 'host' }, now: 220000 })).body.signals.filter((s) => s.type === 'knock-gone');
  assert.strictEqual(gone2.length, 2);
});

test('S12.13 admit: needs the host key; unknown, expired or answered ids are 404', async () => {
  const c = await setup();
  const k = await knocked(c);
  const admit = (headers, body) => c.call('POST', `/${c.presenterCode}/admit`, { headers, body });
  assert.strictEqual((await admit({}, { id: k.id, allow: true })).status, 403);
  assert.strictEqual((await admit({ 'x-host-key': 'wrong' }, { id: k.id, allow: true })).status, 403);
  assert.strictEqual((await admit(c.host, { id: 'ffffffffffffffff', allow: true })).status, 404);
  assert.strictEqual((await admit(c.host, {})).status, 404);
  assert.strictEqual((await admit(c.host, { id: k.id, allow: true })).status, 200);
  assert.strictEqual((await admit(c.host, { id: k.id, allow: true })).status, 404);   // already answered
});

test('S12.13 allow: the knock token becomes THE presenter token and opens signals; the host hears joined', async () => {
  const c = await setup();
  const k = await knocked(c);
  const other = await knocked(c);
  const r = await c.call('POST', `/${c.presenterCode}/admit`, { headers: c.host, body: { id: k.id, allow: true } });
  assert.deepStrictEqual(r.body, { ok: true });
  assert.deepStrictEqual((await c.call('GET', `/${c.presenterCode}/knock`, { query: { t: k.token } })).body, { state: 'allowed', mode: null });
  assert.strictEqual((await c.call('POST', `/${c.presenterCode}/signal`, { headers: k.pres, body: { to: 'host', type: 'offer', data: { sdp: 'v=0' } } })).status, 200);
  // the mailbox was cleared, except knocks still waiting; the other knock stays pending
  assert.deepStrictEqual((await hostSignals(c)).map((s) => s.type), ['knock', 'joined', 'offer']);
  assert.deepStrictEqual((await c.call('GET', `/${c.presenterCode}/knock`, { query: { t: other.token } })).body, { state: 'pending', mode: null });
  assert.strictEqual((await c.call('POST', `/${c.presenterCode}/signal`, { headers: other.pres, body: { to: 'host', type: 'ice' } })).status, 403);
});

test('S12.13 decline: the state is declined and the token opens nothing', async () => {
  const c = await setup();
  const k = await knocked(c);
  assert.deepStrictEqual((await c.call('POST', `/${c.presenterCode}/admit`, { headers: c.host, body: { id: k.id, allow: false } })).body, { ok: true });
  assert.deepStrictEqual((await c.call('GET', `/${c.presenterCode}/knock`, { query: { t: k.token } })).body, { state: 'declined', mode: null });
  assert.strictEqual((await c.call('POST', `/${c.presenterCode}/signal`, { headers: k.pres, body: { to: 'host', type: 'ice' } })).status, 403);
  assert.strictEqual((await c.call('POST', '/join', { body: { presenterCode: c.presenterCode, name: 'Pat', presenterToken: k.token } })).body.knockId.length, 16);   // not a rejoin
});

test('S12.4 allowing a second presenter replaces the first: bye `replaced`, old token dead, old knock reads expired', async () => {
  const c = await setup();
  const first = await joined(c);
  const res = fakeRes();
  c.stage.subscribe(res, (await c.call('GET', `/${c.presenterCode}/stream`, { headers: first.pres, query: { role: 'presenter' } })).stream);
  const second = await knocked(c);
  await c.call('POST', `/${c.presenterCode}/admit`, { headers: c.host, body: { id: second.id, allow: true } });
  assert.match(res.text(), /"type":"bye","data":\{"reason":"replaced"\}/);
  assert.ok(res.ended);
  assert.strictEqual((await c.call('POST', `/${c.presenterCode}/signal`, { headers: first.pres, body: { to: 'host', type: 'ice' } })).status, 403);
  assert.deepStrictEqual((await c.call('GET', `/${c.presenterCode}/knock`, { query: { t: first.token } })).body, { state: 'expired', mode: null });
  assert.strictEqual((await c.call('POST', `/${c.presenterCode}/signal`, { headers: second.pres, body: { to: 'host', type: 'ice' } })).status, 200);
});

test('S12.14 rejoin with the allowed token: same token, no knock, host hears joined; a wrong token knocks', async () => {
  const c = await setup();
  const p = await joined(c);
  const before = (await hostSignals(c)).filter((s) => s.type === 'joined').length;
  const r = await c.call('POST', '/join', { body: { presenterCode: c.presenterCode, name: 'Pat', presenterToken: p.token } });
  assert.deepStrictEqual(r.body, { presenterToken: p.token, mode: null });
  const sigs = await hostSignals(c);
  assert.strictEqual(sigs.filter((s) => s.type === 'joined').length, 1);   // the mailbox is cleared on a rejoin, then one new joined
  assert.ok(before === 1);
  assert.strictEqual(sigs.filter((s) => s.type === 'knock').length, 0);
  const wrong = await c.call('POST', '/join', { body: { presenterCode: c.presenterCode, name: 'Pat', presenterToken: 'f'.repeat(64) } });
  assert.ok(wrong.body.knockId);
});

test('S12.5 leaving Stage (the room closes) ends the allowed presenter and every knock', async () => {
  const c = await setup();
  const p = await joined(c);
  const k = await knocked(c);
  const res = fakeRes();
  c.stage.subscribe(res, (await c.call('GET', `/${c.presenterCode}/stream`, { headers: p.pres, query: { role: 'presenter' } })).stream);
  c.stage.closeRoom(c.code, 3000);
  assert.match(res.text(), /"type":"bye"/);
  assert.strictEqual((await c.call('POST', '/join', { body: { presenterCode: c.presenterCode, name: 'Pat', presenterToken: p.token } })).status, 404);
  assert.strictEqual((await c.call('GET', `/${c.presenterCode}/knock`, { query: { t: k.token } })).status, 404);
});

test('S12.10 two rooms never share knocks or presenters', async () => {
  const c = await setup();
  const created = await handle({ method: 'POST', path: '/api/questions/session', body: { teamCode: true }, store: c.store, now: 1000, randomBytes: rnd });
  const other = await c.call('POST', '/session', { headers: { 'x-host-key': created.body.hostKey }, body: { code: created.body.teamCode } });
  const k = await knocked(c);
  assert.strictEqual((await c.call('GET', `/${other.body.presenterCode}/knock`, { query: { t: k.token } })).status, 403);
  assert.strictEqual((await c.call('POST', `/${other.body.presenterCode}/admit`, { headers: c.host, body: { id: k.id, allow: true } })).status, 403);
});

test('S12: a stage room made again under the same code carries its signal numbers on, so a host polling after N sees the new knock', async () => {
  const c = await setup();
  await knocked(c);                                     // seq 1: knock to the host
  const before = await hostSignals(c, 0);
  const last = before.at(-1).seq;
  assert.ok(last >= 1);
  await c.call('POST', '/session', { headers: c.host, body: { code: c.code } });   // the room is made again
  await knocked(c);
  const after = await hostSignals(c, last);
  assert.ok(after.some((s) => s.type === 'knock' && s.seq > last), JSON.stringify(after));
});

test('stream: a keep-alive comment goes down every open stream on the heartbeat, so an idle proxy never closes it', async () => {
  const ticks = [];
  const store = fakeStore();
  const stage = makeStage({ randomBytes: rnd, setInterval: (fn, ms) => { ticks.push({ fn, ms }); return { unref() {} }; } });
  const created = await handle({ method: 'POST', path: '/api/questions/session', body: { title: 't', teamCode: true }, store, now: 1000, randomBytes: rnd });
  const host = { 'x-host-key': created.body.hostKey };
  const call = (method, path, o = {}) => stage.handle({ method, path: '/api/stage' + path, headers: o.headers || {}, query: o.query || {}, body: o.body, store, now: 2000, ip: '1.1.1.1', limits: null });
  const reg = await call('POST', '/session', { headers: host, body: { code: created.body.teamCode } });
  const res = fakeRes();
  stage.subscribe(res, (await call('GET', `/${reg.body.presenterCode}/stream`, { headers: host, query: { role: 'host' } })).stream);
  const beat = ticks.find((t) => t.ms === 5000);
  assert.ok(beat, 'a 5 s heartbeat is set for the stream');
  beat.fn();
  assert.match(res.text(), /: keep-alive\n\n/);
});

test('S9.14 the audience code makes no stage room and a presenter cannot knock with it', async () => {
  const c = await setup();
  assert.strictEqual((await c.call('POST', '/session', { headers: c.host, body: { code: c.audienceCode } })).status, 404);
  assert.strictEqual((await c.call('POST', '/join', { body: { presenterCode: c.audienceCode, name: 'P' } })).status, 404);
  assert.notStrictEqual(c.presenterCode, c.audienceCode);
  assert.strictEqual(c.presenterCode, c.code);
});

test('S9.14 New code: an allowed presenter stays connected, the old code takes no new knock, the new one does', async () => {
  const c = await setup();
  const p = await joined(c);
  const res = fakeRes();
  c.stage.subscribe(res, (await c.call('GET', `/${c.presenterCode}/stream`, { headers: p.pres, query: { role: 'presenter' } })).stream);
  c.stage.rotate(c.code, '555555');
  assert.ok(!res.ended && !/bye/.test(res.text()), 'the presenter is not signed out');
  assert.strictEqual((await c.call('POST', '/join', { body: { presenterCode: c.code, name: 'Pat', presenterToken: p.token } })).status, 200, 'a reload resumes under the old code');
  assert.strictEqual((await c.call('POST', '/join', { body: { presenterCode: c.code, name: 'Other' } })).status, 404);
  const k = await c.call('POST', '/join', { body: { presenterCode: '555555', name: 'Other' } });
  assert.strictEqual(k.status, 200);
  assert.strictEqual((await c.call('POST', `/555555/admit`, { headers: c.host, body: { id: k.body.knockId, allow: true } })).status, 200, 'the host reaches the room by the new code');
  c.stage.closeRoom('555555', 9000);
  assert.strictEqual((await c.call('POST', '/join', { body: { presenterCode: c.code, name: 'Pat', presenterToken: p.token } })).status, 404, 'End session ends every code');
});

test('ending the session does not lock the venue: presenter pages holding the ended code are not guessing; the host is never blocked', async () => {
  const c = await setup();
  const limits = makeLimits();
  const lim = { limits, ip: '7.7.7.7' };
  await handle({ method: 'POST', path: `/api/questions/session/${c.audienceCode}/close`, headers: c.host, body: { end: true }, store: c.store, now: 3000 });
  c.stage.closeRoom(c.code, 3000);
  for (let i = 0; i < 40; i++) {
    assert.equal((await c.call('POST', '/join', { body: { presenterCode: c.code, name: 'Pat' }, now: 4000 + i * 7000, ...lim })).status, 404);
    assert.equal((await c.call('GET', `/${c.code}/knock`, { query: { t: 'x' }, now: 4000 + i * 7000, ...lim })).status, 404);
  }
  assert.equal(limits.blocked("7.7.7.7", 4000 + 40 * 7000), false);
  // A code that was never a session still counts.
  for (let i = 0; i < 14; i++) limits.miss('7.7.7.7', 400000 + i);
  await c.call('POST', '/join', { body: { presenterCode: '999991', name: 'Pat' }, now: 400100, ...lim });   // the 15th: an unknown code does count
  assert.equal((await c.call('POST', '/join', { body: { presenterCode: '999990', name: 'Pat' }, now: 400200, ...lim })).status, 429);
});

test('the host key is never blocked by the wrong-code limit, and a host call keeps the room alive past 12 hours', async () => {
  const c = await setup();
  const limits = makeLimits();
  for (let i = 0; i < 20; i++) limits.miss('8.8.4.4', 2000 + i);
  const path = `/${c.code}/signals`;
  assert.equal((await c.call('GET', path, { query: { role: 'host' }, limits, ip: '8.8.4.4', now: 2500 })).status, 429);
  assert.equal((await c.call('GET', path, { headers: c.host, query: { role: 'host' }, limits, ip: '8.8.4.4', now: 2500 })).status, 200);
  // The room was made at 1000 with the session ending at 12 h: host calls every few hours carry it on.
  for (let h = 5; h <= 40; h += 5) assert.equal((await c.call('GET', path, { headers: c.host, query: { role: 'host' }, now: h * HOUR })).status, 200, `at ${h} h`);
});

test('an open host stream keeps the room alive past 12 hours (the sweep does not drop it)', async () => {
  const c = await setup();
  const res = fakeRes();
  const r = await c.call('GET', `/${c.code}/stream`, { headers: c.host, query: { role: 'host' } });
  assert.ok(c.stage.subscribe(res, r.stream, { now: 2000 }));
  c.stage.sweep(11 * HOUR); c.stage.sweep(20 * HOUR); c.stage.sweep(30 * HOUR);
  assert.equal((await c.call('GET', `/${c.code}/signals`, { headers: c.host, query: { role: 'host' }, now: 30 * HOUR + 1 })).status, 200);
});

// ---- a server restart (docs/specs/stage-webrtc.md S22): the Data Store keeps the session, the rooms are gone
test('restart: the Mac makes its room again under the same code; signal numbers never repeat an older one', async () => {
  const c = await setup();
  const p = await joined(c);
  await c.call('POST', `/${c.presenterCode}/signal`, { headers: p.pres, body: { to: 'host', type: 'offer', data: { sdp: 'o' } } });
  const before = (await hostSignals(c)).map((s) => s.seq);
  // "Restart": a new stage over the same store, started later (its numbers start at its start time).
  const stage2 = makeStage({ randomBytes: rnd, setInterval: noTimers, startSeq: 5000 });
  const call2 = (method, path, o = {}) => stage2.handle({ method, path: '/api/stage' + path, headers: o.headers || {}, query: o.query || {}, body: o.body, store: c.store, now: 3000, ip: '1.1.1.1' });
  assert.strictEqual((await call2('GET', `/${c.presenterCode}/knock`, { query: { t: p.token } })).status, 404);   // the room is gone
  assert.strictEqual((await call2('POST', '/join', { body: { presenterCode: c.presenterCode, name: 'Pat' } })).status, 404);   // "not valid"
  const made = await call2('POST', '/session', { headers: c.host, body: { code: c.code, resume: true } });
  assert.deepStrictEqual(made.body, { presenterCode: c.presenterCode, existed: false });
  const k = await call2('POST', '/join', { body: { presenterCode: c.presenterCode, name: 'Pat' } });   // the presenter knocks again
  assert.strictEqual(k.status, 200);
  const sigs = (await call2('GET', `/${c.presenterCode}/signals`, { headers: c.host, query: { role: 'host', after: '0' } })).body.signals;
  assert.ok(sigs.length > 0 && sigs.every((s) => s.seq > Math.max(...before) && s.seq > 5000));
});

test('restart: {resume:true} on a room that exists keeps it (nobody dropped); without it a repeat is still a reset', async () => {
  const c = await setup();
  const p = await joined(c);
  const k = await knocked(c);
  const res = fakeRes();
  c.stage.subscribe(res, (await c.call('GET', `/${c.presenterCode}/stream`, { headers: p.pres, query: { role: 'presenter' } })).stream);
  const again = await c.call('POST', '/session', { headers: c.host, body: { code: c.code, resume: true } });
  assert.deepStrictEqual(again.body, { presenterCode: c.presenterCode, existed: true });
  assert.doesNotMatch(res.text(), /"type":"bye"/);
  assert.strictEqual((await c.call('GET', `/${c.presenterCode}/knock`, { query: { t: p.token } })).body.state, 'allowed');
  assert.strictEqual((await c.call('GET', `/${c.presenterCode}/knock`, { query: { t: k.token } })).body.state, 'pending');
  // the host key is still needed, and a wrong one creates nothing
  assert.strictEqual((await c.call('POST', '/session', { headers: { 'x-host-key': 'wrong' }, body: { code: c.code, resume: true } })).status, 403);
  assert.strictEqual((await c.call('POST', '/session', { headers: c.host, body: { code: c.code } })).body.existed, false);   // a reset
  assert.match(res.text(), /"type":"bye","data":\{"reason":"rotated"\}/);
});

test('restart: after a New code the stored session holds the current team code, so the room comes back under that one', async () => {
  const c = await setup();
  c.store.setTeamCode = async (code, t) => { c.store.sessions[code].team_code = t; };
  const rot = await handle({ method: 'POST', path: `/api/questions/session/${c.audienceCode}/team-code`, headers: c.host, store: c.store, now: 2500, randomBytes: rnd });
  assert.strictEqual(rot.status, 200);
  const stage2 = makeStage({ randomBytes: rnd, setInterval: noTimers, startSeq: 9000 });
  const old = await stage2.handle({ method: 'POST', path: '/api/stage/session', headers: c.host, body: { code: c.code, resume: true }, store: c.store, now: 3000, ip: '1.1.1.1' });
  assert.strictEqual(old.status, 404);   // the old team code is no longer anyone's
  const fresh = await stage2.handle({ method: 'POST', path: '/api/stage/session', headers: c.host, body: { code: rot.body.teamCode, resume: true }, store: c.store, now: 3000, ip: '1.1.1.1' });
  assert.strictEqual(fresh.body.presenterCode, rot.body.teamCode);
});

// ---- S29: the Mac's room-screen mode rides on the knock answer, so the page knows its flow before any step
test('mode: unknown until the Mac says; the knock answer carries it (null, then share/room)', async () => {
  const c = await setup();
  const p = await knocked(c);
  assert.strictEqual((await c.call('GET', `/${c.presenterCode}/knock`, { query: { t: p.token } })).body.mode, null);
  assert.strictEqual((await c.call('POST', `/${c.presenterCode}/mode`, { headers: c.host, body: { mode: 'share' } })).status, 200);
  const k = await c.call('GET', `/${c.presenterCode}/knock`, { query: { t: p.token } });
  assert.deepStrictEqual([k.body.state, k.body.mode], ['pending', 'share']);
  await c.call('POST', `/${c.presenterCode}/mode`, { headers: c.host, body: { mode: 'room' } });
  assert.strictEqual((await c.call('GET', `/${c.presenterCode}/knock`, { query: { t: p.token } })).body.mode, 'room');
});

test('mode: only the host sets it, and only share or room', async () => {
  const c = await setup();
  assert.strictEqual((await c.call('POST', `/${c.presenterCode}/mode`, { body: { mode: 'share' } })).status, 403);
  assert.strictEqual((await c.call('POST', `/${c.presenterCode}/mode`, { headers: { 'x-host-key': 'wrong' }, body: { mode: 'share' } })).status, 403);
  assert.strictEqual((await c.call('POST', `/${c.presenterCode}/mode`, { headers: c.host, body: { mode: 'hop' } })).status, 400);
  assert.strictEqual((await c.call('POST', `/${c.presenterCode}/mode`, { headers: c.host, body: {} })).status, 400);
});

test('mode: admit {mode} sets it and the allowed answer carries it; a bad word is ignored', async () => {
  const c = await setup();
  const p = await knocked(c);
  const r = await c.call('POST', `/${c.presenterCode}/admit`, { headers: c.host, body: { id: p.id, allow: true, mode: 'share' } });
  assert.strictEqual(r.status, 200);
  const k = await c.call('GET', `/${c.presenterCode}/knock`, { query: { t: p.token } });
  assert.deepStrictEqual([k.body.state, k.body.mode], ['allowed', 'share']);
  const q = await knocked(c);
  await c.call('POST', `/${c.presenterCode}/admit`, { headers: c.host, body: { id: q.id, allow: true, mode: 'nonsense' }, });
  assert.strictEqual((await c.call('GET', `/${c.presenterCode}/knock`, { query: { t: q.token } })).body.mode, 'share', 'a bad word leaves the last good mode');
});

test('mode: session {mode} starts the room with it; resume keeps the room and updates the mode; a rejoin answer carries it', async () => {
  const c = await setup();
  const again = await c.call('POST', '/session', { headers: c.host, body: { code: c.code, mode: 'room' } });
  assert.strictEqual(again.body.existed, false);
  const a = await joined(c);
  assert.strictEqual((await c.call('GET', `/${c.presenterCode}/knock`, { query: { t: a.token } })).body.mode, 'room');
  const res = await c.call('POST', '/session', { headers: c.host, body: { code: c.code, resume: true, mode: 'share' } });
  assert.strictEqual(res.body.existed, true);
  const rejoin = await c.call('POST', '/join', { body: { presenterCode: c.presenterCode, name: 'Pat', presenterToken: a.token } });
  assert.strictEqual(rejoin.body.mode, 'share');
  assert.strictEqual((await c.call('GET', `/${c.presenterCode}/knock`, { query: { t: a.token } })).body.state, 'allowed');
});

test('mode: the present page can ask it before any knock (GET, no token), so a hop device or this Mac never opens a window of its own', async () => {
  const c = await setup();
  assert.strictEqual((await c.call('GET', `/${c.presenterCode}/mode`)).body.mode, null);
  await c.call('POST', `/${c.presenterCode}/mode`, { headers: c.host, body: { mode: 'share' } });
  const r = await c.call('GET', `/${c.presenterCode}/mode`);
  assert.deepStrictEqual([r.status, r.body], [200, { mode: 'share' }]);
  assert.strictEqual((await c.call('GET', '/999999/mode')).status, 404);
});

test('mode: a Rooms room (the questions session carries `anytime`) says room: true; every other answer is as before', async () => {
  const c = await setup();
  const ask = async () => (await c.call('GET', `/${c.presenterCode}/mode`)).body;
  assert.deepStrictEqual(await ask(), { mode: null });
  const s = Object.values(c.store.sessions).find((x) => x.team_code === c.code);
  const down = async () => { throw new Error('down'); };
  const { getSession, getSessionByTeamCode } = c.store;
  Object.assign(c.store, { getSession: down, getSessionByTeamCode: down });
  assert.deepStrictEqual(await ask(), { mode: null });   // a store that cannot say: nothing is claimed
  Object.assign(c.store, { getSession, getSessionByTeamCode });
  s.anytime = true;
  assert.deepStrictEqual(await ask(), { mode: null, room: true, host: 'live' });
  Object.assign(c.store, { getSession: down, getSessionByTeamCode: down });
  assert.deepStrictEqual(await ask(), { mode: null, room: true, host: 'live' });   // once known to be a room, it stays one
});
