'use strict';
const test = require('node:test');
const assert = require('node:assert');
const fs = require('node:fs');
const path = require('node:path');
const R = require('../../short-link/site/room/rules');

const dir = path.join(__dirname, '../../short-link/site/room');
// The page's scripts, in the order the page loads them, and all of them but the rules and the camera read as one text.
const SCRIPTS = [...fs.readFileSync(path.join(dir, 'index.html'), 'utf8').matchAll(/<script src="\/room\/([^"]+)"/g)].map((m) => m[1]);
const source = (file) => fs.readFileSync(path.join(dir, file), 'utf8');
const PAGE = () => SCRIPTS.filter((f) => f !== 'rules.js' && f !== 'media.js').map(source).join('\n');

test('the room id is read from the fragment and nothing else', () => {
  assert.strictEqual(R.roomId('#' + 'a'.repeat(32)), 'a'.repeat(32));
  assert.strictEqual(R.roomId('#' + 'a'.repeat(31)), '');
  assert.strictEqual(R.roomId('#../x'), '');
});

test('what is sent again, and what is never followed', () => {
  assert.ok(R.retryable(429) && R.retryable(503) && R.retryable(undefined));
  assert.ok(!R.retryable(400) && !R.retryable(403));
  assert.strictEqual(R.safeURL('javascript:alert(1)'), '');
});

test('a lost connection is made again once, then given up', () => {
  assert.strictEqual(R.recovery(1000, false), 'wait');
  assert.strictEqual(R.recovery(R.RESTART_MS, false), 'restart');
  assert.strictEqual(R.recovery(R.RESTART_MS, true), 'wait');
  assert.strictEqual(R.recovery(R.GIVE_UP_MS, true), 'giveUp');
});

test('the probe asks for no camera or microphone, and no help from outside', () => {
  const js = PAGE();
  const link = source('link.js');
  const probe = link.slice(link.indexOf('function probe'), link.indexOf('async function seat'));
  const join = js.slice(js.indexOf('async function join'), js.indexOf('async function enter'));
  // Your own camera is media.js's, for the preview; nothing of it goes into the try.
  for (const part of [probe, join]) assert.ok(part.length > 100 && !/getUserMedia|getDisplayMedia|enumerateDevices/.test(part));
  assert.match(probe, /iceServers: \[\]/);
  assert.ok(!/stun:|turn:/.test(js));
  for (const file of SCRIPTS) {
    assert.ok(!/innerHTML|outerHTML|insertAdjacentHTML|document\.write/.test(fs.readFileSync(path.join(dir, file), 'utf8')), file);
  }
});

test('a phone is offered no screen to share', () => {
  const media = { getDisplayMedia() {} };
  assert.ok(R.canShare({ mediaDevices: media, userAgent: 'Macintosh' }));
  assert.ok(!R.canShare({ mediaDevices: media, userAgent: 'iPhone Mobile' }));
  assert.ok(!R.canShare({ mediaDevices: {}, userAgent: 'Macintosh' }));
});

// Night 1, item 5: thrown out only when the connection is gone too.
test('a refused poll changes nothing while the connection is up', () => {
  assert.ok(R.thrownOut(403, false) && R.thrownOut(404, false));
  assert.ok(!R.thrownOut(403, true));
  assert.ok(!R.thrownOut(429, false) && !R.thrownOut(undefined, false));
});

// Item 6.
test('a room closed for 15 seconds with no connection has lost its host', () => {
  assert.ok(!R.hostGone(0, 99999, false), 'open');
  assert.ok(!R.hostGone(1000, 1000 + R.GONE_MS, false));
  assert.ok(R.hostGone(1000, 1001 + R.GONE_MS, false));
  assert.ok(!R.hostGone(1000, 99999, true), 'connected: the Mac is there');
  assert.strictEqual(R.GONE_MS, 15000);
});

// Every way out says what happens next, and the poll is not stopped by the camera question.
test('the page never dead-ends and never waits on the camera question', () => {
  const page = PAGE();
  for (const [name, state] of Object.entries(R.STATES)) {
    assert.ok(state.body.length >= 10, name);
    if (['declined', 'removed', 'full', 'lost', 'hostGone', 'ended', 'left', 'failed'].includes(name)) assert.strictEqual(state.press, 'again', name);
  }
  assert.strictEqual(R.STATES.moving.press, 'open');
  // Every state the page asks for is written: for a guest, or for the second camera's page.
  for (const [, name] of page.matchAll(/(?:show|end)\("(\w+)"/g)) assert.ok(R.STATES[name] || R.PHONE_STATES[name], name);
  for (const [name, state] of Object.entries(R.PHONE_STATES)) assert.ok(state.title && state.body.length >= 10, name);
  assert.ok(!page.includes('await enter()'));
  assert.strictEqual(page.match(/setTimeout\(read,/g).length, 1, 'one poll loop');
});

test('a refused camera or microphone is explained in the browser\u2019s own words', () => {
  const ua = {
    ios: 'Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 Version/18.0 Mobile/15E148 Safari/604.1',
    safari: 'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 Version/18.0 Safari/605.1.15',
    chrome: 'Mozilla/5.0 (Macintosh) AppleWebKit/537.36 Chrome/130.0 Safari/537.36',
    firefox: 'Mozilla/5.0 (Macintosh; rv:132.0) Gecko/20100101 Firefox/132.0',
    android: 'Mozilla/5.0 (Linux; Android 14) AppleWebKit/537.36 Chrome/130.0 Mobile Safari/537.36',
    androidFirefox: 'Mozilla/5.0 (Android 14; Mobile; rv:132.0) Gecko/132.0 Firefox/132.0',
  };
  const said = new Set();
  for (const [browser, agent] of Object.entries(ua)) {
    assert.strictEqual(R.browser(agent), browser);
    said.add(R.mediaProblem('camera', 'NotAllowedError', agent));
  }
  assert.strictEqual(said.size, 6);
  assert.match(R.mediaProblem('camera', 'NotFoundError', ua.chrome), /join without one/);
  assert.match(R.mediaProblem('microphone', 'NotReadableError', ua.chrome), /another app/);
});

test('only web addresses become links, and the words stay as written', () => {
  const parts = R.links('see https://example.com/a. javascript:alert(1) <b>x</b>');
  assert.deepStrictEqual(parts.filter((p) => p.href), [{ text: 'https://example.com/a', href: 'https://example.com/a' }]);
  assert.strictEqual(parts.map((p) => p.text).join(''), 'see https://example.com/a. javascript:alert(1) <b>x</b>');
  assert.deepStrictEqual(R.links(''), []);
});

test('what comes over the channel is read with care', () => {
  assert.strictEqual(R.code('483920'), '483920');
  for (const bad of ['', '12345', '4839201', 'abc123', '../../x', null]) assert.strictEqual(R.code(bad), '');
  assert.deepStrictEqual(R.reply({ name: ' Maya ', text: 'a\n b', extra: 1 }), { name: 'Maya', text: 'a b' });
  for (const bad of [null, {}, { name: 'x' }, { name: 1, text: 'y' }, { name: 'x', text: '' }]) assert.strictEqual(R.reply(bad), null);
});

// Every id the script reaches for is on the page.
test('the script and the page agree', () => {
  const html = fs.readFileSync(path.join(dir, 'index.html'), 'utf8');
  const js = PAGE();
  assert.strictEqual(SCRIPTS[SCRIPTS.length - 1], 'room.js', 'the one that wires the others comes last');
  assert.deepStrictEqual([...SCRIPTS].sort(), fs.readdirSync(dir).filter((f) => f.endsWith('.js')).sort(), 'every script of the folder is on the page');
  for (const [, id] of js.matchAll(/\$\("(\w+)"\)/g)) assert.match(html, new RegExp(`id="${id}"`), id);
  for (const [, src] of html.matchAll(/<script src="([^"]+)"/g)) assert.ok(fs.existsSync(path.join(dir, '..', src)), src);
  assert.ok(!/ on\w+="/.test(html), 'no inline handlers');
});

// Night 3, item 12.
test('the rooms pages are framed by nobody, kept nowhere, not listed, and need no inline script', () => {
  const S = require('../appsail/static-rules');
  for (const file of ['room/index.html', 'room/room.js', 'watch/index.html', 'watch/watch.js']) {
    const h = S.extraHeaders(file);
    assert.match(h['Content-Security-Policy'], /frame-ancestors 'none'/);
    assert.match(h['Content-Security-Policy'], /script-src 'self';/);
    assert.match(h['Content-Security-Policy'], /frame-src 'self'/);
    assert.strictEqual(h['Cache-Control'], 'no-store');
    assert.match(h['X-Robots-Tag'], /noindex/);
  }
  assert.deepStrictEqual(S.extraHeaders('ask/index.html'), {}, 'the questions page can still be framed by the room');
  for (const page of ['room', 'watch']) {
    const html = fs.readFileSync(path.join(__dirname, '../../short-link/site', page, 'index.html'), 'utf8');
    assert.ok(!/<script(?![^>]*\ssrc=)|\sstyle=|\son[a-z]+="/.test(html), page);
  }
});

// What a browser is really sent: the room frames the questions page of this same site.
test('over HTTP, /room/ may frame this site and /ask/ may be framed by it', async () => {
  const { serveStatic } = require('../appsail/static');
  const site = path.join(__dirname, '../../short-link/site');
  const server = require('node:http').createServer((req, res) => serveStatic(req, res, new URL(req.url, 'http://127.0.0.1'), site));
  await new Promise((r) => server.listen(0, '127.0.0.1', r));
  try {
    const get = (p) => fetch(`http://127.0.0.1:${server.address().port}${p}`);
    const room = await get('/room/');
    assert.strictEqual(room.status, 200);
    assert.match(room.headers.get('content-security-policy'), /(^|; )frame-src 'self'(;|$)/);
    const ask = await get('/ask/');
    assert.strictEqual(ask.status, 200);
    assert.strictEqual(ask.headers.get('x-frame-options'), null);
    assert.ok(!/frame-ancestors (?!'self')/.test(ask.headers.get('content-security-policy') || ''));
  } finally { server.close(); }
});

test('a name or a quote is never cut through a character, and a busy room is waited for', () => {
  assert.ok(R.name('a'.repeat(39) + '\u{1F600}').isWellFormed());
  assert.ok(R.snippet('a'.repeat(119) + '\u{1F600}b').isWellFormed());
  assert.strictEqual(R.STATES.busy.body, 'The room is busy. Trying again.');
});

test('an answer to a private line is private, and of a kind nothing else passes on', () => {
  assert.deepStrictEqual(R.outgoing('hi', null), { type: 'chat', text: 'hi' });
  assert.deepStrictEqual(R.outgoing('yes', { name: 'Host', text: 'ready?', secret: true }), { type: 'private', text: 'yes', reply: { name: 'Host', text: 'ready?' } });
  assert.strictEqual(R.outgoing('yes', { name: 'Ben', text: 'ready?' }).type, 'chat');
  assert.strictEqual(R.heading('Host', false, true), 'Host, to you');
  assert.strictEqual(R.heading('You', true, true), 'You, to the host');
  assert.strictEqual(R.heading('Ben', false, false), 'Ben');
});

test('a guest starts a private line to the host, and is told who will read it', () => {
  assert.deepStrictEqual(R.outgoing('psst', null, true), { type: 'private', text: 'psst' });
  assert.strictEqual(R.outgoing('hello', null, false).type, 'chat');
  assert.strictEqual(R.readers(true, 'Priya'), 'Only Priya will read this.');
  assert.strictEqual(R.readers(false, 'Priya'), 'Everyone in the room will read this.');
  assert.strictEqual(R.heading('You', true, true, 'Priya'), 'You, to Priya');
});

test('the host’s first name is used only when the page was sent it', () => {
  assert.equal(R.first('Monday class', 'Asha Rao'), 'Asha');
  assert.equal(R.first('Asha’s room', ''), 'Asha');
  assert.equal(R.first('Asha’s room', 'Host'), 'Asha');
  assert.equal(R.first('Monday class', 'Host'), '');
  assert.equal(R.first('My room', ''), '');
  assert.equal(R.first('', 'asha@example.com'), '');
  assert.equal(R.named(R.STATES.open.body, 'Asha'), 'Asha will let you in.');
  assert.equal(R.named(R.STATES.waiting.title, 'Asha'), 'Waiting for Asha');
  assert.equal(R.named(R.STATES.waiting.title, ''), 'Waiting for the host');
});

// ---- the page itself, against a pretend service (guest-world.js) ----
const { page } = require('./guest-world');
const into = async (g) => { for (const op of ['join', 'channel', 'answer', 'allowed', 'wait']) await g.run(op); assert.strictEqual(g.el('room').hidden, false); };
const rejoin = async (g) => { for (const op of ['again', 'channel', 'answer', 'wait']) await g.run(op); };

test('a page that gives up on a lost line keeps its place and shows it on the next knock', async () => {
  const g = await page(1);
  await into(g);
  await g.run('drop');
  await g.run('long');
  assert.match(g.el('title').textContent, /connection was lost/);
  assert.deepStrictEqual(g.desk.byes || [], [], 'nothing is said');
  await rejoin(g);
  assert.strictEqual(g.desk.knocks[1].was, 't1');
  assert.deepStrictEqual(g.check(), []);
});

test('forgotten with no goodbye, the page says only what it can see: never that the room closed', async () => {
  for (const [shut, title] of [[true, /no longer in the room/], [false, /connection was lost|waited too long/]]) {
    for (const up of [true, false]) {
      const g = await page(1);
      await g.run('join');
      if (up) await g.run('channel');
      else await g.w.advance(8000);
      if (shut) await g.run('shut');
      g.desk.tickets.clear();
      for (let i = 0; i < 3; i++) await g.run('wait');
      assert.match(g.el('title').textContent, title, 'shut ' + shut + ', line up ' + up);
      assert.doesNotMatch(g.el('title').textContent + g.el('status').textContent, /closed/);
    }
  }
});

test('questions turned off while somebody is in: it is said, not just taken away', async () => {
  const g = await page(1);
  await into(g);
  await g.run('roomSays');
  await g.run('roomQuiet');
  assert.strictEqual(g.el('banner').textContent, 'Questions are off now.');
  assert.strictEqual(g.el('askButton').hidden, true);
});

test('the room given a new link: said so, and no Join again on the old one', async () => {
  const g = await page(1);
  await into(g);
  await g.run('byeNewLink');
  assert.strictEqual(g.el('title').textContent, 'The room has a new link');
  assert.match(g.el('status').textContent, /for it\.$/);
  assert.strictEqual(g.el('again').hidden, true);
  assert.deepStrictEqual(g.check(), []);
});

test('leaving, or being removed, gives the place up', async () => {
  for (const [op, again] of [['leave', 'again'], ['removed', 'again']]) {
    const g = await page(1);
    await into(g);
    await g.run(op);
    if (op === 'removed') await g.run('wait');
    for (const next of [again, 'channel', 'answer', 'wait']) await g.run(next);
    assert.strictEqual(g.desk.knocks[1].was, undefined, op);
  }
});

test('a page the desk forgot while it waited says so, and offers to ask again', async () => {
  for (const up of [true, false]) {
    const g = await page(1);
    await g.run('join');
    if (up) await g.run('channel');
    else await g.w.advance(8000);
    assert.match(g.el('title').textContent, /Waiting/);
    g.desk.tickets.clear();
    await g.run('wait');
    await g.run('wait');
    assert.strictEqual(g.el('title').textContent, 'You waited too long', 'line up: ' + up);
    assert.strictEqual(g.el('again').hidden, false);
    assert.strictEqual(g.el('again').textContent, 'Ask again');
  }
});

// Day 28: the host may ask a guest to unmute or to turn their camera on. Only their own press does it.
test('the host\u2019s asks are a card, and only a press turns anything on', () => {
  assert.deepStrictEqual(['mic', 'camera', 'screen', undefined].map(R.asked), ['audio', 'video', '', '']);
  assert.strictEqual(R.named(R.ASKS.audio.title, 'Asha'), 'Asha asks you to unmute');
  assert.strictEqual(R.ASKS.video.title, 'The host asks you to turn on your camera');
  const js = source('room.js');
  const ask = js.split('\n').find((l) => l.includes('m.type === "ask"'));
  assert.ok(ask && !/M\.set|press\(|media\.set/.test(ask), 'the message alone turns nothing on');
  assert.match(js, /if \(yes\) press\(kind, true\);/);
  // Turned off when told, and said.
  assert.match(js, /m\.type === "stopvideo"\) \{ M\.set\("video", false\)/);
  // Only what there is to turn on is offered, and the room is told as that changes.
  assert.deepStrictEqual([R.has({}, "x", false), R.has(null, "", true), R.has(null, "blocked", true), R.has(null, "", false)], [true, true, false, false]);
  assert.match(js, /hasMic: M\.has\("audio"\), hasCamera: M\.has\("video"\)/);
  assert.match(source('media.js'), /addEventListener\("devicechange"/);
  // The Mac offers these only to a page that says it takes them.
  assert.match(source('link.js'), /type: "hello", asks: true/);
  for (const id of ['ask-card', 'askWords', 'askYes', 'askNo']) assert.ok(source('index.html').includes('id="' + id + '"'), id);
});
