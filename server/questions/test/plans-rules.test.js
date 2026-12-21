'use strict';
// crew-invites.md: the pure rules (plans-rules.js).
const test = require('node:test');
const assert = require('node:assert/strict');
const R = require('../appsail/plans-rules');

const DAY = R.DAY;
const plan = (o = {}) => ({ id: '1', state: 'planned', planned_at: 1000000, created: 900000, title: 'Optics', ...o });
const inv = (o = {}) => ({ id: '5', email: 'maya@zoho.com', role: 'operator', state: 'pending', ...o });

test('I2 title and date are cleaned', () => {
  assert.equal(R.cleanTitle('  Hello\n  world  '), 'Hello world');
  assert.equal(R.cleanTitle(''), 'Untitled session');
  assert.equal(R.cleanTitle(7), 'Untitled session');
  assert.equal(R.cleanTitle('x'.repeat(300)).length, R.TITLE_MAX);
  assert.equal(R.cleanPlannedAt(undefined, 50), 50);
  assert.equal(R.cleanPlannedAt('', 50), 50);
  assert.equal(R.cleanPlannedAt(1234.9, 50), 1234);
  assert.equal(R.cleanPlannedAt(-5, 50), null);
  assert.equal(R.cleanPlannedAt('soon', 50), null);
  assert.equal(R.cleanPlannedAt(50 + R.MAX_AHEAD_MS + 1, 50), null);
});

test('I14 emails: normalised, and a hint that keeps only the first letter', () => {
  assert.equal(R.normEmail(' Maya@Zoho.com '), 'maya@zoho.com');
  assert.equal(R.normEmail('nope'), '');
  assert.equal(R.emailHint('Maya@Zoho.com'), 'm***@zoho.com');
  assert.equal(R.emailHint('bad'), '');
});

test('I9 tokens: 64 hex, only the hash is kept, the link hash keeps it out of the query', () => {
  const t = R.newToken();
  assert.match(t, /^[0-9a-f]{64}$/);
  assert.ok(R.isToken(t));
  assert.ok(!R.isToken(t.slice(1)));
  assert.notEqual(R.newToken(), t);
  assert.match(R.hashToken(t), /^[0-9a-f]{64}$/);
  assert.notEqual(R.hashToken(t), t);
  assert.equal(R.linkFor('https://x.test/', t), 'https://x.test/join/#i=' + t);
});

test('I15 and I16 the state of a link', () => {
  const p = plan();
  assert.equal(R.stateFor(p, inv(), 1000000), 'planned');
  assert.equal(R.stateFor(p, inv(), 1000000 + 7 * DAY), 'planned');
  assert.equal(R.stateFor(p, inv(), 1000000 + 7 * DAY + 1), 'expired');
  assert.equal(R.stateFor(p, inv({ state: 'expired' }), 1000000), 'expired');
  assert.equal(R.stateFor(plan({ state: 'live' }), inv(), 1000000 + 30 * DAY), 'live');
  assert.equal(R.stateFor(plan({ state: 'ended' }), inv({ state: 'joined' }), 5), 'ended');
  assert.equal(R.stateFor(plan({ state: 'canceled' }), inv(), 5), 'canceled');
  assert.equal(R.stateFor(plan({ state: 'live' }), inv({ state: 'revoked' }), 5), 'revoked');
  assert.equal(R.stateFor(plan({ planned_at: 0 }), inv(), 900000 + 7 * DAY), 'planned');
  assert.equal(R.stateFor(plan({ planned_at: 0 }), inv(), 900000 + 7 * DAY + 1), 'expired');
});

test('I4 and I26 who can start or cancel', () => {
  assert.ok(R.canStart(plan(), 1000000));
  assert.ok(!R.canStart(plan(), 1000000 + 8 * DAY));
  assert.ok(!R.canStart(plan({ state: 'live' }), 1000000));
  assert.ok(!R.canStart(plan({ state: 'ended' }), 1000000));
  assert.ok(R.canCancel(plan()));
  assert.ok(!R.canCancel(plan({ state: 'live' })));
});

test('I17 to I19 the join decision', () => {
  const live = plan({ state: 'live' });
  assert.deepEqual(R.joinDecision({ plan: live, invite: inv(), user: { email: 'Maya@zoho.com' }, now: 5 }), { ok: true });
  const no = R.joinDecision({ plan: plan(), invite: inv(), user: { email: 'maya@zoho.com' }, now: 5 });
  assert.equal(no.status, 409); assert.equal(no.body.state, 'planned');
  const ended = R.joinDecision({ plan: plan({ state: 'ended' }), invite: inv(), user: { email: 'maya@zoho.com' }, now: 5 });
  assert.equal(ended.status, 409); assert.equal(ended.body.state, 'ended'); assert.match(ended.body.error, /has ended/);
  const wrong = R.joinDecision({ plan: live, invite: inv(), user: { email: 'raj@zoho.com' }, now: 5, knockCode: '123456' });
  assert.equal(wrong.status, 403);
  assert.equal(wrong.body.code, 'wrong_email');
  assert.equal(wrong.body.error, 'This invite is for m***@zoho.com. Sign in with that email.');   // a crew invite never offers a knock (crew-signin-only.md)
  assert.ok(!('knockCode' in wrong.body));
  const pw = R.joinDecision({ plan: live, invite: inv({ role: 'presenter' }), user: { email: 'raj@zoho.com' }, now: 5, knockCode: '123456' });   // a presenter invite does, while the room is open
  assert.equal(pw.body.error, 'This invite is for m***@zoho.com. Sign in with that email, or knock to join.');
  assert.equal(pw.body.knockCode, '123456'); assert.equal(pw.body.knockPath, '/present/');
  assert.ok(!('knockCode' in R.joinDecision({ plan: live, invite: inv({ role: 'presenter' }), user: { email: 'raj@zoho.com' }, now: 5 }).body));
  assert.ok(R.isRole('presenter') && R.isRole('operator') && R.isRole('moderator') && !R.isRole('owner'));
  assert.ok(!JSON.stringify(wrong.body).includes('maya@'));
  assert.equal(R.joinDecision({ plan: live, invite: inv(), user: { email: '' }, now: 5 }).status, 403);
  assert.ok(!('knockCode' in R.joinDecision({ plan: live, invite: inv(), user: { email: 'x@y.org' }, now: 5 }).body));
});

test('answers: the link only when given, mail state is one of three', () => {
  const a = R.publicInvite(inv({ mail_state: 'sent' }), { link: 'L' });
  assert.deepEqual(a, { id: '5', email: 'maya@zoho.com', role: 'operator', state: 'pending', mail: 'sent', link: 'L' });
  assert.ok(!('link' in R.publicInvite(inv())));
  assert.equal(R.publicInvite(inv()).mail, 'not_set_up');
  assert.equal(R.publicInvite(inv({ mail_state: 'weird' })).mail, 'not_set_up');
  const p = R.publicPlan(plan({ state: 'live', session_code: '123456' }), [inv()], { 5: 'L' });
  assert.equal(p.sessionCode, '123456'); assert.equal(p.invites[0].link, 'L');
  assert.ok(!('sessionCode' in R.publicPlan(plan(), [])));
});

test('I12 the mail: subject, role, date, link, and no em dashes', () => {
  const m = R.mailFor({ ownerName: 'Ada', title: 'Optics, week 3', plannedAt: Date.UTC(2026, 11, 21, 14, 5), role: 'moderator', link: 'https://x.test/join/#i=abc' });
  assert.equal(m.subject, 'Ada invited you to run Optics, week 3 on Greenroom');
  for (const part of [m.text, m.html, m.subject]) assert.ok(!/\u2014|\u2013/.test(part));
  assert.match(m.text, /Moderator/);
  assert.match(m.text, /Mon 21 Dec 2026, 14:05 UTC/);
  assert.match(m.text, /https:\/\/x\.test\/join\/#i=abc/);
  assert.match(m.html, /<a href="https:\/\/x\.test\/join\/#i=abc">/);
  const evil = R.mailFor({ ownerName: 'A<b>', title: '<script>', plannedAt: 0, role: 'operator', link: 'https://x.test/' });
  assert.ok(!evil.html.includes('<script>'));
});

test('I45 resendWait: a minute from the last mail that left; none sent means no wait', () => {
  assert.equal(R.RESEND_COOLDOWN_MS, 60000);
  assert.equal(R.resendWait(inv({ sent_at: 1000 }), 1000), 60);
  assert.equal(R.resendWait(inv({ sent_at: 1000 }), 1000 + 59500), 1);
  assert.equal(R.resendWait(inv({ sent_at: 1000 }), 1000 + 60000), 0);
  assert.equal(R.resendWait(inv({ sent_at: 0 }), 5), 0);
  assert.equal(R.resendWait(inv(), 5), 0);
  assert.equal(R.publicInvite(inv({ sent_at: 77 })).sentAt, 77);
  assert.ok(!('sentAt' in R.publicInvite(inv({ sent_at: 0 }))));
});
