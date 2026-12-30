'use strict';
// /join/ (site/join/rules.js): the invite link, the words for each state, and what the page does next.
const test = require('node:test');
const assert = require('node:assert/strict');
const J = require('../../short-link/site/join/rules.js');

const T = 'ab'.repeat(32);

test('the link hash: only a 64 hex token counts', () => {
  assert.equal(J.parseHash('#i=' + T), T);
  assert.equal(J.parseHash('i=' + T), T);
  assert.equal(J.parseHash('#i=' + T + '&x=1'), T);
  assert.equal(J.parseHash('#i=' + T.slice(1)), null);
  assert.equal(J.parseHash('#i=' + 'z'.repeat(64)), null);
  assert.equal(J.parseHash(''), null);
  assert.equal(J.parseHash(undefined), null);
});

test('every state has words, none with an em dash', () => {
  for (const s of ['planned', 'live', 'ended', 'canceled', 'expired', 'revoked', 'missing', 'whatever']) {
    const p = J.plain(s);
    assert.ok(p.title && typeof p.lede === 'string');
    assert.ok(!/[\u2014\u2013]/.test(p.title + p.lede), s);
  }
  assert.equal(J.plain('planned').title, 'Not started yet');
  assert.equal(J.plain('planned').wait, true);
  assert.equal(J.plain('ended').title, 'This session ended before you joined.');
  assert.equal(J.plain('ended', { room: true }).title, 'This room has ended.');
  assert.equal(J.plain('ended', { room: true }).lede, 'This invite is used up.', 'a room can end by itself: who did it is not said');
  assert.equal(J.plain('canceled').title, 'This session was cancelled');
});

test('what the page does next', () => {
  assert.equal(J.next({ state: 'planned' }, { signedIn: true }), 'wait');
  assert.equal(J.next({ state: 'live' }, { signedIn: false }), 'signin');
  assert.equal(J.next({ state: 'live' }, null), 'signin');
  assert.equal(J.next({ state: 'live' }, { signedIn: true }), 'join');
  for (const s of J.CLOSED.filter((x) => x !== 'ended')) assert.equal(J.next({ state: s }, { signedIn: true }), 'show');
  assert.equal(J.next({ state: 'ended' }, { signedIn: true }), 'join');   // signed in: the join answer says whether the recording was shared
  assert.equal(J.next({ state: 'ended', checked: true }, { signedIn: true }), 'show');
  assert.equal(J.next({ state: 'ended' }, { signedIn: false }), 'show');
  assert.equal(J.next(null, null), 'show');
  assert.equal(J.POLL_MS, 15000);
});

test('what is kept for the crew page, and the knock link', () => {
  const saved = JSON.parse(J.savedCohost({ code: '205236', id: 'abc', cohostToken: 'tok', role: 'moderator', notice: 'x' }));
  assert.deepEqual(saved, { code: '205236', token: 'tok', id: 'abc', role: 'moderator' });
  assert.deepEqual(JSON.parse(J.savedCohost({ code: '205236', id: 'abc', cohostToken: 'tok', role: 'moderator', invite: '77' })).inv, '77');   // the invite it came from, to join again after a restart
  assert.equal(JSON.parse(J.savedCohost({ code: '205236', id: 'abc', cohostToken: 'tok', role: 'moderator', invite: '77', session: '501' })).sid, '501', 'the session row, to invite on');
  assert.equal(J.SAVED, 'gr.cohost');
  assert.equal(J.knockHref('205236', '/present/'), '/present/#205236');   // only a presenter invite is offered a knock
  assert.equal(J.knockHref('205236'), '');
  assert.equal(J.knockHref('205236', '/cohost/'), '');
  assert.equal(J.knockHref('', '/present/'), '');
  assert.equal(J.knockHref('12<script>', '/present/'), '');
  assert.equal(J.roleWords('operator'), 'an operator');
  assert.equal(J.roleWords('moderator'), 'a moderator');
  assert.equal(J.roleWords('presenter'), 'a presenter');
  assert.equal(J.roleName('presenter'), 'Presenter');
});

test('demo states exist on localhost only', () => {
  assert.equal(J.demoState('localhost', '#demo=planned'), 'planned');
  assert.equal(J.demoState('127.0.0.1', '#demo=wrong'), 'wrong');
  assert.equal(J.demoState('localhost', '#demo=bogus'), '');
  assert.equal(J.demoState('greenroom.catalystappsail.in', '#demo=planned'), '');
});

test('I49 after the end: the recording link when shared, else who to ask; cancelled and never-started have their own sentences', () => {
  assert.deepEqual(J.afterEnd({ state: 'ended', recordingLink: '/app/session/?id=5' }), { href: '/app/session/?id=5', text: 'Open the recording' });
  assert.deepEqual(J.afterEnd({ state: 'ended', ownerName: 'Ada Lovelace' }), { text: 'Ask Ada Lovelace for the recording.' });
  assert.equal(J.afterEnd({ state: 'ended' }).text, 'Ask the host for the recording.');
  assert.equal(J.afterEnd({ state: 'canceled', ownerName: 'Ada' }), null);
  assert.equal(J.plain('canceled').title, 'This session was cancelled');
  assert.equal(J.plain('expired').title, 'This session never took place');
});
