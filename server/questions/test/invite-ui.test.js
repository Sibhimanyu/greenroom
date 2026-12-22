'use strict';
// crew-invites.md I47, I48: the words of the shared invite dialog and pending list (site/shared/invite-ui.js), and that the console's own copies agree.
const test = require('node:test');
const assert = require('node:assert/strict');
const { words: W } = require('../../short-link/site/shared/invite-ui.js');
const Rules = require('../../short-link/site/cohost/rules.js');

test('I47 the dialog words match the console rules (one set of words)', () => {
  for (const r of ['operator', 'moderator', 'presenter']) { assert.equal(W.roleName(r), Rules.INVITE_ROLE_NAME[r]); assert.equal(W.roleHelp(r), Rules.inviteRoleHelp(r)); }
  assert.equal(W.defaultRole(['operator', 'moderator']), 'moderator');
  assert.equal(W.defaultRole(['presenter']), 'presenter');
  for (const [i, wanted] of [[{ email: 'a@b.org', mail: 'sent' }, true], [{ email: 'a@b.org', mail: 'failed' }, true], [{ email: 'a@b.org', mail: 'needs_mail' }, true], [{ email: 'a@b.org', mail: 'not_set_up' }, true], [{ email: 'a@b.org', mail: 'none' }, false]]) assert.deepEqual(W.resultLine(i, wanted), Rules.inviteResult(i, wanted));
  assert.equal(W.resultLine({ email: 'a@b.org', mail: 'sent' }, true).text, 'Invite sent to a@b.org');
});

test('I48 a pending row: status words, when it was sent, who sent it', () => {
  assert.deepEqual(W.statusOf({ state: 'pending', mail: 'sent' }), { label: 'Invited \u00B7 not joined yet', tone: 'plain' });
  assert.equal(W.statusOf({ state: 'pending', mail: 'failed' }).label, 'Email not sent');
  assert.equal(W.statusOf({ state: 'pending', mail: 'needs_mail' }).label, 'Email not sent');
  assert.equal(W.statusOf({ state: 'joined', mail: 'sent' }).label, 'Joined');
  assert.equal(W.statusOf({ state: 'expired' }).tone, 'warn');
  const now = 10 * 86400 * 1000;
  assert.equal(W.sentAgo(now - 10000, now), 'just now');
  assert.equal(W.sentAgo(now - 5 * 60000, now), '5 min ago');
  assert.equal(W.sentAgo(now - 3600000, now), '1 hour ago');
  assert.equal(W.sentAgo(now - 5 * 3600000, now), '5 hours ago');
  assert.equal(W.sentAgo(now - 3 * 86400000, now), '3 days ago');
  assert.equal(W.metaLine({ sentAt: now - 5 * 60000, by: 'Ravi' }, now), 'sent 5 min ago \u00B7 by Ravi');
  assert.equal(W.metaLine({}, now), '');
  assert.equal(W.metaLine({ by: 'Ravi' }, now), 'by Ravi');
});

test('I48 pending and joined are apart; revoked never shows', () => {
  const g = W.split([{ state: 'pending' }, { state: 'joined' }, { state: 'expired' }, { state: 'revoked' }]);
  assert.deepEqual(g.pending.map((i) => i.state), ['pending', 'expired']);
  assert.deepEqual(g.joined.map((i) => i.state), ['joined']);
  assert.equal(W.initialsOf('ada.lovelace@x.org'), 'AL');
  assert.equal(W.initialsOf('maya@zoho.com'), 'MA');
});

test('I49 a "Didn\'t join" row: own group, no Resend, Share recording only for the owner with a recording that is not shared yet', () => {
  assert.deepEqual(W.statusOf({ state: 'missed' }), { label: 'Didn\u2019t join', tone: 'plain' });
  assert.deepEqual(W.statusOf({ state: 'missed', recordingShared: true }), { label: 'Recording shared', tone: 'ok' });
  const g = W.split([{ state: 'pending' }, { state: 'expired' }, { state: 'joined' }, { state: 'missed' }]);
  assert.equal(g.pending.length, 2); assert.equal(g.joined.length, 1); assert.equal(g.missed.length, 1);
  assert.deepEqual(W.missedActions({ state: 'missed' }, { available: true, canShare: true }), { share: true, remove: true });
  assert.equal(W.missedActions({ state: 'missed' }, { available: false, canShare: true }).share, false);   // not recorded
  assert.equal(W.missedActions({ state: 'missed' }, { available: true, canShare: false }).share, false);
  assert.equal(W.missedActions({ state: 'missed' }, null).share, false);
  assert.equal(W.missedActions({ state: 'missed', recordingShared: true }, { available: true, canShare: true }).share, false);
});

test('one-session: Didn\u2019t join, Missed, Cancelled, and Share recording for a joined presenter only', () => {
  const rec = { available: true, canShare: true };
  assert.equal(W.statusOf({ state: 'missed' }).label, 'Didn\u2019t join');
  assert.equal(W.statusOf({ state: 'missed' }, 'missed').label, 'Missed');
  assert.equal(W.statusOf({ state: 'cancelled' }, 'cancelled').label, 'Cancelled');
  assert.equal(W.split([{ state: 'cancelled' }]).cancelled.length, 1, 'a cancelled invite is still listed');
  assert.equal(W.joinedShare({ state: 'joined', role: 'presenter' }, rec), true);
  assert.equal(W.joinedShare({ state: 'joined', role: 'operator' }, rec), false, 'crew already have access');
  assert.equal(W.joinedShare({ state: 'joined', role: 'presenter', recordingShared: true }, rec), false);
  assert.equal(W.joinedShare({ state: 'joined', role: 'presenter' }, undefined), false, 'not ended yet');
  assert.equal(W.statusOf({ state: 'joined', recordingShared: true }).label, 'Joined \u00B7 recording shared');
});

test('several people at once: one line for the sent, a reason for the rest, and who failed by name', () => {
  const W = require('../../short-link/site/shared/invite-ui.js').words;
  const a = { email: 'a@x.org', mail: 'sent' }, b = { email: 'b@x.org', mail: 'sent' }, n = { email: 'c@x.org', mail: 'needs_mail' };
  assert.deepEqual(W.resultLines([a], [], true), { tone: 'ok', text: 'Invite sent to a@x.org' });
  assert.deepEqual(W.resultLines([a, b], [], true), { tone: 'ok', text: '2 invites sent' });
  assert.deepEqual(W.resultLines([a, n], [{ email: 'd@x.org', error: 'That person is already invited.' }], true),
    { tone: 'err', text: 'Invite sent to a@x.org\nInvite added. Email not sent: your Zoho Mail is not allowed yet\nd@x.org: That person is already invited.' });
  assert.equal(W.sendLabel(0), 'Send invite'); assert.equal(W.sendLabel(1), 'Send invite'); assert.equal(W.sendLabel(3), 'Send 3 invites');
  assert.deepEqual(W.addresses('A@x.org, a@x.org; b@x.org hari'), { emails: ['a@x.org', 'b@x.org'], bad: ['hari'] });
});
