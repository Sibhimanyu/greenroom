'use strict';
// POST /api/rooms/guest-mail: a host emails a guest the room's link. No real email: the senders are stubs.
const test = require('node:test');
const assert = require('node:assert/strict');
const http = require('node:http');
const crypto = require('node:crypto');
const { makeApp } = require('../appsail/server-app');
const { makeAuth } = require('../appsail/auth');
const { makeSessions } = require('../appsail/sessions');
const { makeGuestMail, mailFor } = require('../appsail/guest-mail');
const R = require('../appsail/session-rules');

const ADA = { userId: '1', email: 'ada@x.org', name: 'Ada Lovelace' };
const PAGE = { 'x-greenroom': '1' };
const LINK = 'https://us02web.zoom.us/j/123456789?pwd=abc';
const T0 = 1_700_000_000_000;

// The route with its real sender (sessions.deliver), over a stub mailbox and a stub service sender.
function setup({ mailFrom = 'greenroom@x.org', throws = false, own = null } = {}) {
  const s = { now: T0, mails: [], own: [] };
  const sessions = makeSessions({
    auth: null, libFor: () => null, mailFrom: () => mailFrom,
    mail: async (m) => { if (throws) throw new Error('rejected ' + m.to); s.mails.push(m); },
    inviterMail: own ? async (m) => { s.own.push(m); return own; } : null,
  });
  const route = makeGuestMail({ auth: { userFor: async (req) => req.user || null }, deliver: (o) => sessions.deliver(o), origin: () => 'https://gr.test', clock: () => s.now });
  s.send = (body = {}, { user = ADA, headers = PAGE, method = 'POST' } = {}) =>
    route.handle({ method, req: { user, headers }, body: { email: 'guest@y.org', link: LINK, title: 'Optics', ...body } });
  return s;
}

test('signed out, another site and a wrong method send nothing', async () => {
  const s = setup();
  assert.equal((await s.send({}, { user: null })).status, 401);
  assert.equal((await s.send({}, { headers: {} })).status, 403);
  assert.equal((await s.send({}, { method: 'GET' })).status, 405);
  assert.equal(s.mails.length, 0);
  assert.equal((await s.send({}, { user: { ...ADA, deviceId: 'mac' }, headers: {} })).status, 200);   // the Mac needs no page header
});

test('a bad address or a link that is not the meeting service\'s is refused', async () => {
  const s = setup();
  for (const email of ['', 'x', 'a@b', 'a@x.org, b@x.org', 'a@x.org\nBcc: c@x.org', null]) assert.equal((await s.send({ email })).status, 400, String(email));
  for (const link of ['', 'http://zoom.us/j/1', 'https://evil.test/j/1', 'https://zoom.us.evil.test/j/1', 'https://a:b@zoom.us/j/1', 'https://notzoom.us/j/1', 'javascript:alert(1)', 7]) {
    assert.equal((await s.send({ link })).status, 400, String(link));
  }
  assert.equal(s.mails.length, 0);
});

test('the mail: subject, one button, the link under it, everything escaped', async () => {
  const s = setup();
  const r = await s.send({ title: '<script>x</script> & "co"\r\nBcc: z@z.org' }, { user: { ...ADA, name: 'A <b>Ada</b>' } });
  assert.deepEqual(r, { status: 200, body: { mail: 'sent', from: 'greenroom@x.org' } });
  const m = s.mails[0];
  assert.equal(m.to, 'guest@y.org');
  assert.equal(m.subject, 'A <b>Ada</b> invited you to <script>x</script> & "co" Bcc: z@z.org');
  assert.ok(!/<script>|<b>Ada/.test(m.html));
  assert.ok(m.html.includes('&lt;script&gt;x&lt;/script&gt; &amp; &quot;co&quot;'));
  assert.ok(m.html.includes('>Join</a>'));
  assert.ok(m.html.includes('href="' + LINK + '"'));
  assert.ok(m.text.includes('Join:\n' + LINK));
  assert.ok(m.html.includes('https://gr.test/mail/greenroom-mark-light.png'), 'the logo is ours');
  const words = mailFor({ name: 'Ada', title: '', link: LINK, origin: 'https://gr.test' });
  assert.equal(words.subject, 'Ada invited you to a room');
  assert.ok(!/zoom/i.test(words.text.replace(LINK, '')) && !/role|session/i.test(words.text));
});

test('each mail result: own mailbox first, then the service, failed, and nothing to send with', async () => {
  let s = setup({ own: { status: 'sent', from: 'ada@x.org' } });
  assert.deepEqual((await s.send()).body, { mail: 'sent', from: 'ada@x.org' });
  assert.equal(s.mails.length, 0);
  s = setup({ own: { status: 'no_scope' } });
  assert.deepEqual((await s.send()).body, { mail: 'sent', from: 'greenroom@x.org' });
  s = setup({ mailFrom: '' });
  assert.deepEqual((await s.send()).body, { mail: 'needs_mail' });
  s = setup({ mailFrom: '', own: { status: 'failed' } });
  assert.deepEqual((await s.send()).body, { mail: 'failed' });
});

test('a failed send logs no address, even when the sender\'s error names it, and can be tried again at once', async (t) => {
  const logged = [];
  t.mock.method(console, 'error', (...a) => logged.push(a.join(' ')));
  const s = setup({ throws: true });
  assert.deepEqual((await s.send()).body, { mail: 'failed' });
  assert.deepEqual((await s.send()).body, { mail: 'failed' });
  assert.equal(logged.length, 2);
  assert.ok(logged.every((l) => !l.includes('@')), logged.join('|'));
});

test('limits: the same address waits as a crew invite does, and an account sends 60 an hour', async () => {
  const s = setup();
  assert.equal((await s.send()).status, 200);
  s.now += 20_000;
  const again = await s.send({ email: 'Guest@Y.org' });
  assert.equal(again.status, 429);
  assert.equal(again.body.retryAfter, (R.RESEND_COOLDOWN_MS - 20_000) / 1000);
  assert.equal((await s.send({}, { user: { userId: '2', email: 'b@x.org' } })).status, 200, 'another account is not held');
  s.now += R.RESEND_COOLDOWN_MS;
  assert.equal((await s.send()).status, 200);
  for (let i = 0; i < 58; i++) assert.equal((await s.send({ email: `g${i}@y.org` })).status, 200, String(i));
  const over = await s.send({ email: 'last@y.org' });
  assert.equal(over.status, 429);
  assert.ok(over.body.retryAfter > 0 && over.body.retryAfter <= 3600);
  s.now += over.body.retryAfter * 1000;
  assert.equal((await s.send({ email: 'last@y.org' })).status, 200);
  assert.equal(s.mails.length, 62);
});

test('two presses at once send one', async () => {
  const s = setup();
  const both = await Promise.all([s.send(), s.send()]);
  assert.deepEqual(both.map((r) => r.status).sort(), [200, 429]);
  assert.equal(s.mails.length, 1);
});

test('the route is served: signed out 401, signed in answered', async () => {
  const auth = makeAuth({ lookup: async (req) => (req.headers['x-test-user'] ? { user_id: '1001', email_id: 'ada@x.org', first_name: 'Ada' } : null), libFor: () => null });
  const h = makeApp({ storeFor: () => ({}), auth, env: { MAIL_FROM: '', PUBLIC_ORIGIN: 'http://greenroom.test' } });
  const server = http.createServer(h.handler);
  await new Promise((r) => server.listen(0, '127.0.0.1', r));
  const post = async (headers, body) => {
    const res = await fetch('http://127.0.0.1:' + server.address().port + '/api/rooms/guest-mail', { method: 'POST', headers: { 'content-type': 'application/json', ...headers }, body });
    return { status: res.status, cors: res.headers.get('access-control-allow-origin'), body: await res.json() };
  };
  const good = JSON.stringify({ email: 'guest@y.org', link: LINK, title: 'Optics' });
  try {
    assert.equal((await post({}, good)).status, 401);
    const r = await post({ 'x-test-user': 'ada', ...PAGE }, good);
    assert.equal(r.status, 200);
    assert.equal(r.body.mail, 'needs_mail');   // no mailbox connected and no service sender here
    assert.equal(r.cors, null);
    assert.equal((await post({ 'x-test-user': 'ada', ...PAGE }, '{')).status, 400);
  } finally { h.stop(); server.closeAllConnections(); await new Promise((r) => server.close(r)); }
});

test('a presenter gets this service\u2019s own /present/#CODE, "Open", and is told no account is needed', async () => {
  const s = setup();
  const link = 'https://greenroom.catalystappsail.in/present/#482913';
  assert.equal((await s.send({ role: 'presenter', link })).status, 200);
  const m = s.mails[0];
  assert.equal(m.subject, 'Ada Lovelace invited you to present in Optics');
  assert.ok(m.text.includes('Type your name and share your screen. No account needed.'));
  assert.ok(m.text.includes('Open:\n' + link));
  assert.ok(m.html.includes('>Open</a>'));
  assert.ok(!/sign in/i.test(m.subject + m.text + m.html));
  assert.equal((await s.send({ email: 'b@y.org', role: 'presenter', link: 'https://greenroom-50047860247.development.catalystappsail.in/present/#000001' })).status, 200);
});

test('a presenter link must be exactly ours; a participant link must still be the meeting service\u2019s', async () => {
  const s = setup();
  const O = 'https://greenroom.catalystappsail.in';
  for (const link of [O + '/present/', O + '/present/#12345', O + '/present/#1234567', O + '/present/#12345a', O + '/present/#123456&x=1', O + '/present/?next=//evil#123456',
    O + '/ask/#123456', O + '/cohost/#123456', O + '/join/#i=1', O + '.evil.test/present/#123456', O + '@evil.test/present/#123456',
    'http://greenroom.catalystappsail.in/present/#123456', 'https://gr.test/present/#123456', 'https://evil.test/present/#123456', LINK]) {
    assert.equal((await s.send({ role: 'presenter', link })).status, 400, link);
  }
  // A forged Host header does not make another site "ours".
  assert.equal((await s.send({ role: 'presenter', link: 'https://evil.test/present/#123456' }, { headers: { ...PAGE, host: 'evil.test', 'x-forwarded-host': 'evil.test' } })).status, 400);
  assert.equal((await s.send({ link: O + '/present/#123456' })).status, 400, 'no role is a participant');
  assert.equal((await s.send({ role: 'participant', link: O + '/present/#123456' })).status, 400);
  for (const role of ['moderator', 'operator', 'host', '', null]) assert.equal((await s.send({ role })).status, 400, String(role));
  assert.equal(s.mails.length, 0);
});

test('the crew invite mail is byte for byte as before', () => {
  const m = R.mailFor({ ownerName: 'Ada Lovelace', title: 'Optics & <b>', plannedAt: 1800000000000, role: 'moderator', link: 'https://gr.test/join/?t=abc', tz: 'UTC' });
  assert.equal(crypto.createHash('sha256').update(JSON.stringify(m)).digest('hex'), '4f816a7a7583bb20e88f4c822caf731336210724464d7f7e40cb348e449344aa');
});
