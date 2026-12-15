'use strict';
const test = require('node:test');
const assert = require('node:assert');
const S = require('../appsail/stage-rules');

test('validateSignal: only to the other side, known types, object data', () => {
  assert.deepStrictEqual(S.validateSignal({ to: 'host', type: 'offer', data: { sdp: 'x' } }, 'presenter'), { ok: true, to: 'host', type: 'offer', data: { sdp: 'x' } });
  assert.strictEqual(S.validateSignal({ to: 'host', type: 'offer' }, 'host').ok, false);          // to yourself
  assert.strictEqual(S.validateSignal({ to: 'presenter', type: 'answer' }, 'host').ok, true);
  assert.strictEqual(S.validateSignal({ to: 'host', type: 'nope' }, 'presenter').ok, false);
  assert.strictEqual(S.validateSignal({ to: 'everyone', type: 'ice' }, 'presenter').ok, false);
  assert.strictEqual(S.validateSignal({ to: 'host', type: 'ice', data: [] }, 'presenter').ok, false);
  assert.strictEqual(S.validateSignal({ to: 'host', type: 'ice', data: 'str' }, 'presenter').ok, false);
  assert.strictEqual(S.validateSignal(null, 'host').ok, false);
  assert.deepStrictEqual(S.validateSignal({ to: 'host', type: 'bye' }, 'presenter').data, {});
  for (const t of S.CLIENT_SIGNAL_TYPES) assert.ok(S.validateSignal({ to: 'host', type: t }, 'presenter').ok);
});

test('validateSignal: size cap', () => {
  const big = { sdp: 'x'.repeat(S.MAX_SIGNAL_BYTES + 1) };
  assert.strictEqual(S.validateSignal({ to: 'host', type: 'offer', data: big }, 'presenter').error, 'too large');
  assert.ok(S.validateSignal({ to: 'host', type: 'offer', data: { sdp: 'x'.repeat(8000) } }, 'presenter').ok);
});

test('mailbox: sequence numbers, per-destination delivery, after', () => {
  const box = S.newMailbox();
  const a = S.pushSignal(box, { to: 'host', type: 'offer', data: {} }, 1000);
  const b = S.pushSignal(box, { to: 'presenter', type: 'answer', data: {} }, 1001);
  const c = S.pushSignal(box, { to: 'host', type: 'ice', data: {} }, 1002);
  assert.deepStrictEqual([a.seq, b.seq, c.seq], [1, 2, 3]);
  assert.deepStrictEqual(S.signalsAfter(box, 'host', 0, 1003).map((i) => i.seq), [1, 3]);
  assert.deepStrictEqual(S.signalsAfter(box, 'host', 1, 1003).map((i) => i.seq), [3]);
  assert.deepStrictEqual(S.signalsAfter(box, 'presenter', 0, 1003).map((i) => i.seq), [2]);
  assert.deepStrictEqual(S.signalsAfter(box, 'presenter', 2, 1003), []);
});

test('mailbox: capped per destination, expires, and bounded in bytes', () => {
  const box = S.newMailbox();
  for (let i = 0; i < S.MAILBOX_CAP + 50; i++) S.pushSignal(box, { to: 'host', type: 'ice', data: {} }, 1000);
  S.pushSignal(box, { to: 'presenter', type: 'ice', data: {} }, 1000);
  assert.strictEqual(box.items.filter((i) => i.to === 'host').length, S.MAILBOX_CAP);
  assert.strictEqual(box.items.filter((i) => i.to === 'presenter').length, 1);
  assert.strictEqual(S.signalsAfter(box, 'host', 0, 1000)[0].seq, 51);   // the oldest went
  S.pushSignal(box, { to: 'host', type: 'ice', data: {} }, 1000 + S.MAILBOX_TTL_MS + 1);
  assert.strictEqual(box.items.length, 1);

  const fat = S.newMailbox();
  for (let i = 0; i < 40; i++) S.pushSignal(fat, { to: 'host', type: 'offer', data: { sdp: 'x'.repeat(30000) } }, 5);
  assert.ok(fat.items.reduce((n, i) => n + i.size, 0) <= S.MAILBOX_BYTES + 31000);
  assert.ok(fat.items.length < 40);
});

test('parseAfter reads the query, then Last-Event-ID, and forgives junk', () => {
  assert.strictEqual(S.parseAfter({ after: '7' }, {}), 7);
  assert.strictEqual(S.parseAfter({}, { 'last-event-id': '12' }), 12);
  assert.strictEqual(S.parseAfter({ after: 'x' }, {}), 0);
  assert.strictEqual(S.parseAfter({ after: '-4' }, {}), 0);
  assert.strictEqual(S.parseAfter({}, {}), 0);
});

test('sseFrame is one event named signal with the id', () => {
  const f = S.sseFrame({ seq: 4, to: 'host', type: 'ice', data: { a: 1 } });
  assert.match(f, /^id: 4\nevent: signal\ndata: \{.*\}\n\n$/);
  assert.deepStrictEqual(JSON.parse(f.split('data: ')[1]), { seq: 4, to: 'host', type: 'ice', data: { a: 1 } });
});

test('S12.13 clients cannot send knock or knock-gone; the server-made types are in SIGNAL_TYPES', () => {
  assert.ok(S.SIGNAL_TYPES.includes('knock') && S.SIGNAL_TYPES.includes('knock-gone'));
  for (const type of ['knock', 'knock-gone']) {
    assert.strictEqual(S.validateSignal({ to: 'host', type, data: { id: 'x' } }, 'presenter').ok, false);
    assert.strictEqual(S.validateSignal({ to: 'presenter', type, data: {} }, 'host').ok, false);
  }
});

test('S12.11 knock label: the cleaned name (40 chars), else browser and system from the User-Agent', () => {
  assert.strictEqual(S.knockLabel('  Priya \n  S.  ', 'x'), 'Priya S.');
  assert.strictEqual(S.knockLabel('x'.repeat(60), ''), 'x'.repeat(40));
  assert.strictEqual(S.knockLabel('\u0007\t ', 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/126.0.0.0 Safari/537.36'), 'Chrome on Windows');
  assert.strictEqual(S.knockLabel(5, 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 Chrome/126.0 Safari/537.36 Edg/126.0'), 'Edge on Windows');
  assert.strictEqual(S.knockLabel(undefined, 'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.5 Safari/605.1.15'), 'Safari on Mac');
  assert.strictEqual(S.knockLabel('', 'Mozilla/5.0 (X11; Linux x86_64; rv:127.0) Gecko/20100101 Firefox/127.0'), 'Firefox on Linux');
  assert.strictEqual(S.knockLabel('', 'Mozilla/5.0 (iPhone; CPU iPhone OS 17_5 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) CriOS/126.0 Mobile/15E148 Safari/604.1'), 'Chrome on iPhone');
  assert.strictEqual(S.knockLabel('', undefined), 'A browser');
});
