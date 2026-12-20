'use strict';
// Sharing a session tells the person by email, and the answer says what happened (web Share dialog, Mac share sheet).
const test = require('node:test');
const assert = require('node:assert/strict');
const crypto = require('node:crypto');
const { makeAuth } = require('../appsail/auth');
const { makeLibrary } = require('../appsail/library');
const SM = require('../appsail/share-mail');
const { fakeLib } = require('./helpers-lib');

const ADA = { user_id: 1, email_id: 'Ada@X.org', first_name: 'Ada', last_name: 'L' };
const PAGE = { 'x-greenroom': '1' };
const KEY = 'host-key-1';
const T0 = 1_700_000_000_000;
const store = { async getSession(code) { return code === '123456' ? { code, team_code: '654321', title: 'Optics', host_key_hash: crypto.createHash('sha256').update(KEY).digest('hex') } : null; }, async listQuestions() { return []; }, async listCrewRecords() { return []; }, async listReactionBuckets() { return []; } };

async function setup(answer) {
  const { lib, backend } = fakeLib();
  const auth = makeAuth({ lookup: async (req) => req.user || null, libFor: () => lib });
  const sent = [];
  const library = makeLibrary({ auth, libFor: () => lib, crewFor: () => [], origin: () => 'https://gr.test', mailFrom: () => 'greenroom@x.org', deliver: async (o) => { sent.push(o); return typeof answer === 'function' ? answer(o) : answer; } });
  const call = (user, method, path, o = {}) => library.handle({ method, path, req: { user, headers: o.headers || {} }, headers: o.headers || {}, body: o.body || {}, store, now: T0 + 3_600_000 });
  const saved = await call(ADA, 'POST', '/api/library/sessions', { headers: { ...PAGE, 'x-host-key': KEY }, body: { code: '123456', title: 'Optics, week 3', started: T0, ended: T0 + 600_000 } });
  const share = (body) => call(ADA, 'POST', `/api/library/sessions/${saved.body.id}/share`, { headers: PAGE, body });
  return { share, sent, id: saved.body.id, call, backend };
}

test('sharing with a new person sends the email from the sharer\'s own Zoho Mail and says so', async () => {
  const s = await setup({ mail: 'sent', mailFrom: 'ada@x.org' });
  const r = await s.share({ email: 'Di@X.org', role: 'edit' });
  assert.equal(r.status, 200);
  assert.equal(r.body.ok, true);
  assert.deepEqual(r.body.delivery, { email: 'di@x.org', mail: 'sent', via: 'ada@x.org' });
  assert.equal(s.sent.length, 1);
  const m = s.sent[0];
  assert.equal(m.to, 'di@x.org');
  assert.equal(m.content.subject, 'Ada L shared "Optics, week 3" with you');
  assert.ok(m.content.text.includes(`https://gr.test/app/session/?id=${s.id}`));
  assert.ok(m.content.text.includes('Can edit'));
});

test('the delivery answer: fixed sender, not set up, failed, and a throwing sender never fails the share', async () => {
  let s = await setup({ mail: 'sent', via: 'greenroom@x.org' });
  assert.deepEqual((await s.share({ email: 'a@x.org' })).body.delivery, { email: 'a@x.org', mail: 'sent_fallback', via: 'greenroom@x.org' });
  s = await setup({ mail: 'needs_mail' });
  assert.deepEqual((await s.share({ email: 'a@x.org' })).body.delivery, { email: 'a@x.org', mail: 'not_set_up' });
  s = await setup({ mail: 'failed' });
  assert.deepEqual((await s.share({ email: 'a@x.org' })).body.delivery, { email: 'a@x.org', mail: 'failed' });
  s = await setup(() => { throw new Error('boom'); });
  const r = await s.share({ email: 'a@x.org' });
  assert.equal(r.status, 200); assert.equal(r.body.delivery.mail, 'failed');
  assert.equal(s.backend.tables.LibAccess.filter((a) => a.email === 'a@x.org').length, 1, 'the person has access either way');
});

test('a person already shared with is not emailed again, unless the sharer asks (resend)', async () => {
  const s = await setup({ mail: 'sent', mailFrom: 'ada@x.org' });
  await s.share({ email: 'a@x.org' });
  const again = await s.share({ email: 'a@x.org', role: 'edit' });
  assert.equal(again.body.delivery, undefined);
  assert.equal(s.sent.length, 1);
  const resend = await s.share({ email: 'a@x.org', resend: true });
  assert.equal(resend.body.delivery.mail, 'sent');
  assert.equal(s.sent.length, 2);
});

test('refused shares send nothing', async () => {
  const s = await setup({ mail: 'sent', mailFrom: 'ada@x.org' });
  assert.equal((await s.share({ email: 'nonsense' })).status, 400);
  assert.equal((await s.call({ user_id: 9, email_id: 'zed@x.org' }, 'POST', `/api/library/sessions/${s.id}/share`, { headers: PAGE, body: { email: 'a@x.org' } })).status, 404);
  assert.equal(s.sent.length, 0);
});

test('share-mail rules: the words, the link, the delivery mapping', () => {
  assert.equal(SM.sessionLink('https://gr.test/', '42'), 'https://gr.test/app/session/?id=42');
  const m = SM.mailFor({ ownerName: 'Ada\nL', title: 'A <b> "t"', mode: 'view', link: 'https://gr.test/x' });
  assert.equal(m.subject, 'Ada L shared "A <b> "t"" with you');
  assert.ok(m.html.includes('A &lt;b&gt; &quot;t&quot;') && !m.html.includes('<b> "t"'));
  assert.ok(m.text.includes('You can view it.'));
  assert.deepEqual(SM.deliveryOf('a@x.org', { mail: 'sent', mailFrom: 'me@x.org' }), { email: 'a@x.org', mail: 'sent', via: 'me@x.org' });
  assert.deepEqual(SM.deliveryOf('a@x.org', { mail: 'sent' }, { from: 'g@x.org' }), { email: 'a@x.org', mail: 'sent_fallback', via: 'g@x.org' });
  assert.deepEqual(SM.deliveryOf('a@x.org', { mail: 'needs_mail' }), { email: 'a@x.org', mail: 'not_set_up' });
  assert.deepEqual(SM.deliveryOf('a@x.org', { mail: 'failed' }), { email: 'a@x.org', mail: 'failed' });
  assert.deepEqual(SM.deliveryOf('a@x.org', undefined), { email: 'a@x.org', mail: 'not_set_up' });
  assert.equal(SM.invitedAtOf({ CREATEDTIME: '2026-12-18T10:00:00.000Z' }), Date.parse('2026-12-18T10:00:00.000Z'));
  assert.equal(SM.invitedAtOf({}), 0);
});
