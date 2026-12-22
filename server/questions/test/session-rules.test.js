'use strict';
// crew-invites.md: the pure rules (session-rules.js, docs/specs/one-session.md).
const test = require('node:test');
const assert = require('node:assert/strict');
const R = require('../appsail/session-rules');

const DAY = R.DAY;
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

test('S6 S8 the state of a link, from the session state (never stored)', () => {
  assert.equal(R.stateFor('scheduled', inv()), 'planned');
  assert.equal(R.stateFor('missed', inv()), 'expired');
  assert.equal(R.stateFor('live', inv()), 'live');
  assert.equal(R.stateFor('notEnded', inv()), 'live');   // the room decides at the door
  assert.equal(R.stateFor('ended', inv({ state: 'joined' })), 'ended');
  assert.equal(R.stateFor('unexpected', inv()), 'ended');
  assert.equal(R.stateFor('cancelled', inv()), 'canceled');
  assert.equal(R.stateFor('live', inv({ state: 'revoked' })), 'revoked');
  assert.equal(R.stateFor('live', null), 'revoked');
});

test('S8 invite words: Invited, Didn\'t join, Cancelled, Missed, joined, revoked; an old stored expired reads as pending', () => {
  for (const st of ['scheduled', 'live']) assert.equal(R.inviteState(inv(), st), 'pending', st);
  for (const st of ['ended', 'unexpected', 'notEnded', 'missed']) assert.equal(R.inviteState(inv(), st), 'missed', st);
  assert.equal(R.inviteState(inv(), 'cancelled'), 'cancelled');
  assert.equal(R.inviteState(inv({ state: 'joined' }), 'ended'), 'joined');
  assert.equal(R.inviteState(inv({ state: 'revoked' }), 'ended'), 'revoked');
  assert.equal(R.inviteState(inv({ state: 'expired' }), 'scheduled'), 'pending');
  assert.deepEqual(R.applyInviteStates([inv({ state: 'expired' }), inv({ state: 'joined' })], 'ended').map((i) => i.state), ['missed', 'joined']);
});

test('S14 S19 who can start or cancel: only a scheduled session', () => {
  assert.ok(R.canStartState('scheduled') && R.canCancelState('scheduled'));
  for (const st of ['live', 'ended', 'cancelled', 'missed', 'unexpected', 'notEnded']) assert.ok(!R.canStartState(st) && !R.canCancelState(st), st);
});

test('S23 who manages: owner, planner, host; the early-start minutes', () => {
  const row = { owner_id: '1', planner_id: '2', host_email: 'Host@x.org', planned_at: 10 * 60000 * 10, started: 0 };
  assert.ok(R.canManage(row, { userId: '1' }) && R.canManage(row, { userId: 2 }) && R.canManage(row, { userId: '3', email: 'host@x.org' }));
  assert.ok(!R.canManage(row, { userId: '3', email: 'other@x.org' }));
  assert.ok(!R.isPlanner({ planner_id: '' }, { userId: '' }));
  assert.equal(R.earlyStartMin(row, 0), 100);
  assert.equal(R.earlyStartMin(row, 100 * 60000 - 15 * 60000), 0);   // exactly 15 minutes early is not early
  assert.equal(R.earlyStartMin(row, 100 * 60000 - 15 * 60000 - 1), 15);   // one millisecond more than 15 minutes is early
  assert.equal(R.earlyStartMin(row, 100 * 60000 - 14 * 60000), 0);
  assert.equal(R.earlyStartMin({ ...row, started: 5 }, 0), 0);
  assert.equal(R.earlyStartMin({ ...row, planned_at: 0 }, 0), 0);
  assert.ok(R.earlyStartMin(row, 100 * 60000 - 16 * 60000) === 16);
});

test('I17 to I19 the join decision', () => {
  const inv0 = inv();
  assert.deepEqual(R.joinDecision({ sessionState: 'live', invite: inv0, user: { email: 'Maya@zoho.com' } }), { ok: true });
  const no = R.joinDecision({ sessionState: 'scheduled', invite: inv0, user: { email: 'maya@zoho.com' } });
  assert.equal(no.status, 409); assert.equal(no.body.state, 'planned');
  const ended = R.joinDecision({ sessionState: 'ended', invite: inv0, user: { email: 'maya@zoho.com' } });
  assert.equal(ended.status, 409); assert.equal(ended.body.state, 'ended'); assert.match(ended.body.error, /has ended/);
  const wrong = R.joinDecision({ sessionState: 'live', invite: inv0, user: { email: 'raj@zoho.com' }, knockCode: '123456' });
  assert.equal(wrong.status, 403);
  assert.equal(wrong.body.code, 'wrong_email');
  assert.equal(wrong.body.error, 'This invite is for m***@zoho.com. Sign in with that email.');   // a crew invite never offers a knock (crew-signin-only.md)
  assert.ok(!('knockCode' in wrong.body));
  const pw = R.joinDecision({ sessionState: 'live', invite: inv({ role: 'presenter' }), user: { email: 'raj@zoho.com' }, knockCode: '123456' });   // a presenter invite does, while the room is open
  assert.equal(pw.body.error, 'This invite is for m***@zoho.com. Sign in with that email, or knock to join.');
  assert.equal(pw.body.knockCode, '123456'); assert.equal(pw.body.knockPath, '/present/');
  assert.ok(!('knockCode' in R.joinDecision({ sessionState: 'live', invite: inv({ role: 'presenter' }), user: { email: 'raj@zoho.com' } }).body));
  assert.ok(R.isRole('presenter') && R.isRole('operator') && R.isRole('moderator') && !R.isRole('owner'));
  assert.ok(!JSON.stringify(wrong.body).includes('maya@'));
  assert.equal(R.joinDecision({ sessionState: 'live', invite: inv0, user: { email: '' } }).status, 403);
  assert.ok(!('knockCode' in R.joinDecision({ sessionState: 'live', invite: inv0, user: { email: 'x@y.org' } }).body));
});

test('answers: the link only when given, mail state is one of three', () => {
  const a = R.publicInvite(inv({ mail_state: 'sent' }), { link: 'L' });
  assert.deepEqual(a, { id: '5', email: 'maya@zoho.com', role: 'operator', state: 'pending', mail: 'sent', link: 'L' });
  assert.ok(!('link' in R.publicInvite(inv())));
  assert.equal(R.publicInvite(inv()).mail, 'not_set_up');
  assert.equal(R.publicInvite(inv({ mail_state: 'weird' })).mail, 'not_set_up');
  const row = (o = {}) => ({ id: '1', title: 'Optics', planned_at: 1000000, mode: 'stage', ...o });
  const p = R.publicSession(row({ code: '123456' }), [inv()], { state: 'live', links: { 5: 'L' } });
  assert.equal(p.sessionCode, '123456'); assert.equal(p.invites[0].link, 'L');
  assert.ok(!('sessionCode' in R.publicSession(row(), [], { state: 'scheduled' })));
  const dead = R.publicSession(row(), [inv(), inv({ id: '6', state: 'joined' }), inv({ id: '7', state: 'revoked' })], { state: 'ended' });
  assert.deepEqual(dead.invites.map((i) => i.state), ['missed', 'joined']); assert.equal(dead.invitedCount, 3);
  assert.equal(R.publicSession(row({ planned_at: 1 }), [], { state: 'scheduled', earlyStartMin: 40 }).earlyStartMin, 40);
  assert.ok(!('earlyStartMin' in R.publicSession(row(), [], { state: 'scheduled' })));
});

test('I12 the mail: subject, role, date, link, and no em dashes', () => {
  const m = R.mailFor({ ownerName: 'Ada', title: 'Optics, week 3', plannedAt: Date.UTC(2026, 11, 21, 14, 5), role: 'moderator', link: 'https://x.test/join/#i=abc' });
  assert.equal(m.subject, 'Ada invited you to run Optics, week 3');
  for (const part of [m.text, m.html, m.subject]) assert.ok(!/\u2014|\u2013/.test(part));
  assert.match(m.text, /Moderator/);
  assert.match(m.text, /Mon 21 Dec 2026, 2:05 pm UTC/);
  assert.match(m.text, /https:\/\/x\.test\/join\/#i=abc/);
  assert.match(m.html, /<a href="https:\/\/x\.test\/join\/#i=abc"/);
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

test('early start mail: plain words, the scheduled time, the new link, no em dashes', () => {
  const m = R.earlyMailFor({ starterName: 'Ada', title: 'Product Review', plannedAt: Date.UTC(2026, 11, 21, 10, 0), role: 'operator', link: 'https://x.test/join/#i=abc', tz: 'Asia/Kolkata' });
  assert.equal(m.subject, 'Product Review has started early');
  assert.match(m.text, /Ada started Product Review early\. It was scheduled for Mon 21 Dec 2026, 3:30 pm IST\. Join now/);
  assert.match(m.text, /https:\/\/x\.test\/join\/#i=abc/);
  for (const part of [m.text, m.html, m.subject]) assert.ok(!/\u2014|\u2013/.test(part));
});
