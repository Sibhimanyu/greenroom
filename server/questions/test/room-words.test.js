'use strict';
// Day 18: the people in a browser. A room's helper reads the host's words, a room's mail says so, and a room's laptop page
// states only what is true. Everything hangs on a fact only a room sends, so the everyday words are untouched.
const test = require('node:test');
const assert = require('node:assert');
const W = require('../../short-link/site/shared/room-words.js');
const J = require('../../short-link/site/join/rules.js');
const P = require('../../short-link/site/present/rules.js');
const SR = require('../appsail/session-rules.js');
const SM = require('../appsail/share-mail.js');

const BANNED = /\b(crew|sessions?)\b/i;

test('a helper reads the host’s words, and the roles keep their names', () => {
  for (const line of ['Operator', 'Moderator', 'Your role: Moderator', 'Asha · Operator', 'Host Ann · 1 operator · 2 moderators', 'Operators 1 of 2 · Moderators 0',
    'Two operators are already in.', 'Ada invited you as an operator. Sign in with the email this invite was sent to, m***@zoho.com.']) {
    assert.equal(W.words(line), line);
  }
  assert.equal(W.words(' Join the crew '), ' Help in a room ');
  for (const line of ['The host closed this session.', 'Run the session. Keep the record.', 'Everyone on the crew sees all of it.',
    'Ask the host to add your email to their session as an operator or a moderator. Then come back to this page.', 'Only the session\u0027s owner can invite operators.']) {
    assert.doesNotMatch(W.words(line), BANNED, line);
  }
  // What a person typed is not rewritten.
  assert.equal(W.words('Can the crew join the session?'), 'Can the crew join the session?');
});

test('only a room’s invite link says so', () => {
  assert.equal(J.isRoom('#i=' + 'a'.repeat(64) + '&room=1'), true);
  assert.equal(J.isRoom('#i=' + 'a'.repeat(64)), false);
  assert.equal(J.parseHash('#i=' + 'a'.repeat(64) + '&room=1'), 'a'.repeat(64));
  assert.equal(JSON.parse(J.savedCohost({ code: '1', cohostToken: 't', id: 'i', room: true })).room, 1);
  assert.equal('room' in JSON.parse(J.savedCohost({ code: '1', cohostToken: 't', id: 'i' })), false);
});

test('a room’s invite mail has a room’s words; the everyday one is as it was', () => {
  const base = { ownerName: 'Ada', title: 'Optics', role: 'operator', link: 'https://gr.test/join/#i=1' };
  const room = SR.mailFor({ ...base, room: true });
  assert.equal(room.subject, 'Ada asked you to help with Optics');
  assert.match(room.text, /Your role: Operator/);
  assert.doesNotMatch(room.subject + room.text, BANNED);
  assert.match(SR.mailFor({ ...base, role: 'moderator', room: true }).text, /Your role: Moderator/);
  const everyday = SR.mailFor(base);
  assert.equal(everyday.subject, 'Ada invited you to run Optics');
  assert.match(everyday.text, /Operator/);
});

test('a sent recording says it was sent', () => {
  const m = SM.mailFor({ ownerName: 'Ada', title: 'Optics', mode: 'view', link: SM.sessionLink('https://gr.test', '4', true), room: true });
  assert.equal(m.subject, 'Ada sent you a recording: Optics');
  assert.match(m.text, /Sign in with the address this was sent to, to watch it\./);
  assert.match(m.text, /id=4&room=1/);
  assert.doesNotMatch(m.subject + m.text.replace(/https:\S+/g, ''), BANNED);
  assert.equal(SM.sessionLink('https://gr.test', '4'), 'https://gr.test/app/session/?id=4');
  assert.match(SM.mailFor({ ownerName: 'Ada', title: 'Optics', mode: 'view', link: 'x' }).subject, /shared "Optics" with you/);
});

test('the laptop page states only what is true', () => {
  const said = (raw, more) => P.roomShareView({ room: P.roomSaid(raw), standby: false, projector: true, reason: '', back: false, quiet: false, ...more });
  // The title never claims the audience screen; the line says it only when the Mac says it is on air.
  for (const [shown, more, line] of [[true, {}, P.ROOM_ON_LINE], [false, {}, P.ROOM_HOST_LINE], [true, { projector: false }, P.ROOM_HOST_LINE], [true, { reason: 'off' }, P.ROOM_HOST_LINE], [true, { standby: true }, P.ROOM_HOST_LINE]]) {
    const v = said({ recording: false, shown, taken: false }, more);
    assert.deepEqual([v.title, v.line, v.button], ['You’re sharing your screen', line, 'Stop sharing']);
    assert.doesNotMatch(JSON.stringify(v), /audience screen/);
  }
  assert.doesNotMatch(JSON.stringify(said({ recording: false, shown: true, taken: true }, { projector: false })), /recording/);
  assert.match(JSON.stringify(said({ recording: true, shown: true, taken: true }, { projector: false })), /You’re in the recording\./);
  assert.equal(P.roomSaid(undefined), null);
});

test('what the server says to a room’s helper is in the room’s words', () => {
  const fs = require('node:fs'), path = require('node:path');
  const source = ['cohost.js', 'cohost-rules.js', 'sessions.js', 'session-rules.js'].map((f) => fs.readFileSync(path.join(__dirname, '../appsail', f), 'utf8')).join('\n');
  for (const line of ['The crew joins by invite now. Ask the host to add your email.', 'That person is not in the session.', 'Two operators are already in.',
    'This session is full.', 'Only the host can end the session.', 'Only operators see the live picture.', 'This session has ended.',
    'This session is not open on the web yet. Check that Greenroom is running it.', 'The Mac turned off control from the web for this session.']) {
    assert.ok(source.includes(line), 'the server no longer says: ' + line);
    assert.doesNotMatch(W.words(line), BANNED, line);
  }
});
