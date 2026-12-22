'use strict';
// S3 and S8 (resilient-cloud-design.md section 8). Drain (the SIGTERM path): the instance stops taking streams, finishes its writes, tells every client to
// reconnect, and goes. Memory guard: at the hard level the audience's streams go first and the Mac and the crew are never shed.
const test = require('node:test');
const assert = require('node:assert/strict');
const L = require('./lib');
const { MOVED_FRAME } = require('../../appsail/drain');

// A clock for the drain's timers, so a drain of 8 seconds takes no time.
function timers() {
  let now = 0, id = 0; const q = [];
  return { now: () => now, setTimer: (fn, ms) => { const t = { fn, at: now + ms, id: ++id, unref() {} }; q.push(t); return t; },
    advance(ms) { const end = now + ms; for (;;) { q.sort((a, b) => a.at - b.at || a.id - b.id); const t = q.find((x) => x.at <= end); if (!t) break; q.splice(q.indexOf(t), 1); now = t.at; t.fn(); } now = end; } };
}
const tick = (n = 8) => new Promise((r) => setTimeout(r, n));

test('SIGTERM path: new streams refused (503, Retry-After 1), writes still served and kept, every stream told `retry: 500` + moved (never bye), the server closes and exits in time; the Mac and crew come back on another instance with nothing lost', () => L.withShared(async (h) => {
  const T = timers(), exits = [], log = [];
  const X = await h.instance('instX', { drainOptions: { setTimer: T.setTimer, random: () => 0.5, exit: (c) => exits.push([c, T.now()]), log: (m) => log.push(m) } });
  const Y = await h.instance('instY');
  const s = await L.macUp(h);
  const crew = await L.crew(h, s, L.BOB, Y);
  assert.equal((await X.post('/api/stage/session', { code: s.teamCode }, s.hk)).status, 200);
  const mac = await L.sse(X.url + '/api/cohost/' + s.teamCode + '/host/stream', { ...L.V, ...s.hk });
  const web = await L.sse(X.url + '/api/cohost/' + s.teamCode + '/stream?t=' + crew.token);
  const aud = [];
  for (let i = 0; i < 6; i++) aud.push(await L.sse(X.url + '/api/questions/session/' + s.code + '/stream?deviceId=dev-1234567' + i));
  await L.pump(h, [X, Y], 300);
  assert.equal(X.app.streamsOpen.size(), 8, 'every SSE of the app is in the registry');

  // In-flight work that only X holds or has just accepted: reaction taps (a bucket in memory), an action, a question.
  for (const [i, e] of ['👍', '🔥', '👍'].entries()) assert.equal((await X.post('/api/questions/' + s.code + '/react', { emoji: e, device: 'device-aaaa000' + i })).status, 200);
  assert.equal((await L.act(X, s, crew, 'a1')).status, 200);
  assert.equal((await L.ask(X, s, 'Last words', 'dev-12345678')).status, 201);
  assert.equal((await X.get('/health')).status, 200);

  const done = X.app.drain.start({ server: { closeIdleConnections: () => log.push('idle'), close: (cb) => { log.push('close'); setImmediate(cb); } } });
  assert.equal((await X.get('/health')).status, 503, '/health says draining at once');
  const refusedAud = await fetch(X.url + '/api/questions/session/' + s.code + '/stream?deviceId=dev-9999999');
  assert.equal(refusedAud.status, 503); assert.equal(refusedAud.headers.get('retry-after'), '1'); await refusedAud.text();
  const refusedCrew = await fetch(X.url + '/api/cohost/' + s.teamCode + '/stream?t=' + crew.token);
  assert.equal(refusedCrew.status, 503); await refusedCrew.text();
  const refusedChanges = await fetch(X.url + '/api/account/changes', { headers: { 'x-test-user': L.ADA, 'x-greenroom': '1', accept: 'text/event-stream' } });
  assert.equal(refusedChanges.status, 503); await refusedChanges.text();
  // Short requests are still served while draining: a late action is accepted (and kept).
  assert.equal((await L.act(X, s, crew, 'a2')).status, 200, 'a write that arrives during the drain is served');
  assert.equal(Y.app.drain.draining(), false, 'the flag is this app\'s own: Y is untouched');
  assert.equal((await Y.get('/health')).status, 200);

  T.advance(2600); await tick(30);   // every batch of stream endings has gone (jitter at most 2 s after 0.5 s)
  for (const st of [mac, web, ...aud]) await st.ended;
  for (const st of [mac, web, ...aud]) {
    const moved = st.frames.filter((f) => f.event === 'moved');
    assert.equal(moved.length, 1, 'told to move once');
    assert.ok(st.frames.some((f) => f.retry === '500'), 'with retry: 500');
    assert.ok(!st.frames.some((f) => f.event === 'bye'), 'never bye (the crew page would treat it as removed)');
  }
  assert.equal(X.app.streamsOpen.size(), 0);
  T.advance(500); await done; await tick(10);
  assert.deepEqual(log.filter((x) => x === 'idle' || x === 'close'), ['idle', 'close']);
  assert.deepEqual(exits.map((e) => e[0]), [0], 'exits cleanly');
  assert.ok(exits[0][1] <= 8000, 'by the 8 s deadline');
  assert.equal(log.filter((m) => /flush failed/.test(m)).length, 0);

  // What X held was flushed: the reaction bucket is in the Data Store, and the Mac and crew on Y lose nothing.
  const buckets = await h.store.listReactionBuckets(s.code, 0);
  assert.equal(buckets.reduce((n, b) => n + Object.values(b.counts).reduce((a, c) => a + c, 0), 0), 3, 'the three taps were saved by the flush');
  const mac2 = await L.sse(Y.url + '/api/cohost/' + s.teamCode + '/host/stream?after=0', { ...L.V, ...s.hk });
  await L.pump(h, [Y], 800);
  assert.deepEqual(L.hostFrames(mac2, 'action').map((f) => f.json.data.id), ['a1', 'a2'], 'both actions, once each, on the instance the Mac moved to');
  const pub = (await Y.get('/api/questions/session/' + s.code + '/public?deviceId=dev-12345678')).body.questions.map((q) => q.text);
  assert.deepEqual(pub, ['Last words']);
  await mac2.close();
}));

test('memory guard hard level: the audience\'s streams are shed first and new audience reads refused; the Mac and the crew keep streaming, reading and writing; soft only stops NEW audience streams', () => {
  let rssMb = 100;
  return L.withShared(async (h) => {
    const X = await h.instance('instX');   // the harness's rss reading is shared by every app: this one is the one we sample
    const s = await L.macUp(h);
    const crew = await L.crew(h, s, L.BOB, X);
    const mac = await L.sse(X.url + '/api/cohost/' + s.teamCode + '/host/stream', { ...L.V, ...s.hk });
    const web = await L.sse(X.url + '/api/cohost/' + s.teamCode + '/stream?t=' + crew.token);
    const aud = [];
    for (let i = 0; i < 5; i++) aud.push(await L.sse(X.url + '/api/questions/session/' + s.code + '/stream?deviceId=dev-1234567' + i));
    const guard = X.app.guard; const limit = guard.limitBytes() / 1048576;
    assert.equal(guard.sample(), 'ok');
    // Soft (85%): no new audience stream (503), existing ones stay.
    rssMb = limit * 0.86; assert.equal(guard.sample(), 'soft');
    const soft = await fetch(X.url + '/api/questions/session/' + s.code + '/stream?deviceId=dev-8888888'); assert.equal(soft.status, 503); await soft.text();
    assert.ok(aud.every((a) => !a.frames.some((f) => f.event === 'moved')), 'soft does not cut streams');
    // Hard (92%): the audience is cut with `moved` and sent away; the Mac and the crew are not.
    rssMb = limit * 0.93; assert.equal(guard.sample(), 'hard');
    for (const a of aud) await a.ended;
    assert.ok(aud.every((a) => a.frames.filter((f) => f.event === 'moved').length === 1), 'every audience stream shed with moved');
    assert.ok(!mac.frames.some((f) => f.event === 'moved') && !web.frames.some((f) => f.event === 'moved'), 'the host and the crew were not shed');
    assert.equal(X.app.streamsOpen.size(), 2, 'only the Mac and the crew are left');
    const back = await fetch(X.url + '/api/questions/session/' + s.code + '/stream?deviceId=dev-1234567'); assert.equal(back.status, 503); assert.equal(back.headers.get('retry-after'), '2'); await back.text();
    assert.equal((await X.get('/api/questions/session/' + s.code + '/public?deviceId=dev-12345678')).status, 503, 'the audience\'s reads wait');
    // The host and the crew: host-key calls, crew writes, the crew's own reads and a fresh crew stream are all served.
    assert.equal((await L.act(X, s, crew, 'h1')).status, 200, 'crew write');
    assert.equal((await X.get('/api/cohost/' + s.teamCode + '/poll?rev=0', { 'x-cohost-token': crew.token })).status, 200, 'crew read');
    const again = await L.sse(X.url + '/api/cohost/' + s.teamCode + '/stream?t=' + crew.token); assert.equal(again.status, 200, 'a crew stream reconnecting');
    assert.equal((await X.get('/api/cohost/' + s.teamCode + '/cohosts', { ...L.V, ...s.hk })).status, 200, 'host call');
    await L.pump(h, [X], 600);
    assert.deepEqual(L.hostFrames(mac, 'action').map((f) => f.json.data.id), ['h1'], 'the Mac still gets the crew\'s action');
    // Back under: everything comes back.
    rssMb = limit * 0.5; assert.equal(guard.sample(), 'ok');
    const ok = await L.sse(X.url + '/api/questions/session/' + s.code + '/stream?deviceId=dev-1234567'); assert.equal(ok.status, 200);
    for (const x of [mac, web, again, ok]) await x.close();
  }, { rss: () => rssMb * 1048576 });
});
