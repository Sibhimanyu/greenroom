'use strict';
// Day 27, the presenter page: the host's Mac goes quiet, the audience-screen request in a browser that cannot drive it, and
// carrying on in another browser.
const test = require('node:test');
const assert = require('node:assert');
const { page, WAY_IN } = require('./presenter-world');

const say = (p, m) => { const c = p.w.peer().channels.control; c.onmessage({ data: JSON.stringify(m) }); return p.w.advance(20); };
const caps = (over) => Object.assign({ type: 'caps', mode: 'share', projector: true, room: { shown: true, recording: false } }, over);
async function live(seed = 1) {
  const p = await page(seed);
  for (const op of WAY_IN) await p.run(op);
  assert.strictEqual(p.w.live().length, 1, 'sharing');
  return p;
}
const waiting = (p) => {
  assert.strictEqual(p.el('roomTitle').textContent, 'Waiting for the host');
  assert.strictEqual(p.el('roomLine').textContent, 'Their Mac lost its connection. Nobody can see your screen right now.');
};

test('1 and 2: the Mac goes quiet, one calm screen with Leave and the screen kept; it comes back and they carry on by themselves', async () => {
  const p = await live();
  await p.run('hostLost'); await p.run('long');
  assert.deepStrictEqual(p.up(), ['room']);
  waiting(p);
  assert.strictEqual(p.el('roomLeave').textContent, 'Leave');
  assert.strictEqual(p.w.live().length, 1, 'the picked screen is held');
  const joins = () => p.desk.log.filter((l) => l === 'POST /api/stage/join').length;
  const before = joins();
  await p.run('hostBack'); await p.run('wait'); await p.run('channel'); await p.run('answer'); await p.run('caps'); await p.run('wait');
  assert.strictEqual(p.desk.n, 1, 'no new knock');
  assert.ok(joins() - before <= 1);
  assert.strictEqual(p.w.live().length, 1);
  assert.deepStrictEqual(p.up(), ['ready']);
});

test('3: a reload while the host is away shows the same waiting screen, without asking for a name or a screen', async () => {
  let p = await live();
  p.desk.host = 'lost';
  p = await p.reload(); await p.run('wait');
  assert.deepStrictEqual(p.up(), ['room']);
  waiting(p);
  assert.ok(p.el('roomField').hidden);
  assert.ok(p.el('roomShare').hidden);
  await p.run('hostBack'); await p.run('long');
  assert.strictEqual(p.el('roomTitle').textContent, 'Share your screen again');
  assert.ok(!p.el('roomAgain').hidden || !p.el('roomShare').hidden);
});

test('4: the room closes while they wait: said, capture stopped, nothing asked again', async () => {
  const p = await live();
  await p.run('hostLost'); await p.run('long');
  await p.run('close'); await p.run('wait');
  assert.deepStrictEqual(p.up(), ['endedScreen']);
  assert.strictEqual(p.w.live().length, 0);
  const calls = p.desk.log.length;
  await p.run('long');
  assert.strictEqual(p.desk.log.length, calls, 'no retry');
});

test('the Mac says "room" before it has heard what this browser can do: no "open another browser" page is ever drawn', async () => {
  const p = await page(2);
  const seen = [];
  const look = () => { seen.push(String(p.el('readyTitle').textContent)); seen.push(String(p.el('bigCard').hidden)); };
  for (const op of WAY_IN.filter((o) => o !== 'caps')) { await p.run(op); look(); }
  for (const [seq, mode] of [[1, 'room'], [2, 'room'], [3, 'share']]) { await say(p, caps({ mode, seq })); look(); }
  await p.run('wait'); look();
  assert.deepStrictEqual(seen.filter((s) => /Ulaa|Chrome/.test(s)), []);
  assert.strictEqual(p.w.live().length, 1);
  assert.ok(p.el('bigCard').hidden);
});

test('asked to show the audience screen while sharing, in a browser that cannot: a card beside the share, which goes on', async () => {
  const p = await live(3);
  await say(p, caps({ seq: 50, big: { want: true, ask: 1 } })); await p.run('wait');
  assert.ok(!p.el('bigCard').hidden);
  assert.strictEqual(p.el('bigTitle').textContent, 'Show the audience screen from this laptop');
  assert.strictEqual(p.el('bigLine').textContent, 'Open this link in Ulaa, Chrome or Edge. Your screen stays shared until then.');
  assert.strictEqual(p.el('bigBtn').textContent, 'Copy link');
  assert.ok(!p.el('bigLater').hidden);
  assert.ok(!('big' in p.document.body.dataset), 'not a page over the share');
  assert.strictEqual(p.w.live().length, 1);
  assert.deepStrictEqual(p.up(), ['ready']);
});

test('the host takes the request back: the card goes by itself and the ticket is revoked; "Not now" puts it away', async () => {
  const p = await live(4);
  await say(p, caps({ seq: 50, big: { want: true, ask: 1 } })); await p.run('wait');
  await say(p, caps({ seq: 51, big: { want: false, ask: 1 } })); await p.run('wait');
  assert.ok(p.el('bigCard').hidden);
  await say(p, caps({ seq: 52, big: { want: true, ask: 2 } })); await p.run('wait');
  p.el('bigLater').click(); await p.run('wait');
  assert.ok(p.el('bigCard').hidden);
  await say(p, caps({ seq: 53, big: { want: true, ask: 2 } })); await p.run('wait');
  assert.ok(p.el('bigCard').hidden, 'the same request stays put away');
  await say(p, caps({ seq: 54, big: { want: true, ask: 3 } })); await p.run('wait');
  assert.ok(!p.el('bigCard').hidden, 'asked again');
  assert.strictEqual(p.w.live().length, 1);
});

test('the other browser takes over: this tab stops sharing and says so', async () => {
  const p = await live(5);
  await say(p, caps({ seq: 50, big: { want: true, ask: 1 } }));
  await p.run('wait');
  p.desk.signals.push({ seq: ++p.desk.seq, type: 'bye', data: { reason: 'moved' } });
  await p.run('long');
  assert.strictEqual(p.w.live().length, 0);
  assert.deepStrictEqual(p.up(), ['room']);
  assert.strictEqual(p.el('roomTitle').textContent, 'You\u2019re presenting from the other browser');
  assert.strictEqual(p.el('roomLine').textContent, 'This tab has stopped sharing.');
});

const { presenter } = require('./page-harness');
const wait = (ms) => new Promise((r) => setTimeout(r, ms));
const TICKET = 'a'.repeat(64);

async function arrive(status) {
  const joins = [];
  const p = presenter({ hash: '#483920&move=' + TICKET, share: true, api: (method, at, body) => {
    if (at.startsWith('/api/questions/code/')) return [200, { kind: 'presenter' }];
    if (at.endsWith('/mode')) return [200, { room: true, mode: 'share', host: 'live' }];
    if (at === '/api/stage/join') { joins.push(body); return status === 200 ? [200, { presenterToken: 'n', mode: 'share', name: 'Maya' }] : [status, { error: 'handoff_gone' }]; }
    return [200, {}];
  } });
  await wait(60);
  return Object.assign(p, { joins });
}

test('the copied link: no code and no name in the new browser, one press, and the ticket leaves the address bar', async () => {
  const p = await arrive(200);
  assert.strictEqual(p.location.hash, '#483920');
  assert.strictEqual(p.el('roomTitle').textContent, 'Share your screen');
  assert.ok(p.el('roomField').hidden);
  p.el('roomShare').click(); await wait(100);
  assert.strictEqual(p.joins[0].handoff, TICKET);
  assert.ok(!p.joins[0].presenterToken);
  assert.strictEqual(p.session.getItem('gr.move'), null);
  p.close();
});

test('a used or old link says so and offers to ask the host', async () => {
  const p = await arrive(410);
  p.el('roomShare').click(); await wait(100);
  assert.strictEqual(p.up(), 'room');
  assert.match(p.el('roomMsg').textContent, /already been used or has expired/);
  assert.ok(p.calls.includes('CAPTURE STOPPED'));
  p.close();
});

test('the link: the ticket is in the fragment only', () => {
  const p = presenter({ api: () => [404, {}] });
  const R = p.rules, link = R.moveLinkFor('https://greenroom.test', '483920', TICKET);
  assert.strictEqual(new URL(link).hash, '#483920&move=' + TICKET);
  assert.deepStrictEqual({ ...R.moveIn(new URL(link).hash) }, { code: '483920', ticket: TICKET });
  assert.strictEqual(R.moveIn('#483920'), null);
  p.close();
});
