'use strict';
// The connect result pages in the Rooms style (connected-page.js, ROOMS_FRONT) and the account page's Connections rows.
const test = require('node:test');
const assert = require('node:assert');
const crypto = require('node:crypto');
const W = require('../appsail/workdrive');
const P = require('../appsail/connected-page');
const L = require('../../short-link/site/rooms/library-rules.js');

const withRooms = (on, fn) => {
  const was = process.env.ROOMS_FRONT;
  if (on) process.env.ROOMS_FRONT = '1'; else delete process.env.ROOMS_FRONT;
  try { return fn(); } finally { if (was === undefined) delete process.env.ROOMS_FRONT; else process.env.ROOMS_FRONT = was; }
};
const ICON = '<svg></svg>';
const html = (title, message, ok, opts) => W.shellOf(ICON, 'Foot.')(title, message, ok, W.tail(ok, opts), 200).html;

// Made with the code as it was before the Rooms page existed (commit 2b5c19f27): every kind of card the everyday pages have.
const EVERYDAY = '14fbfd8462d32cde9cccde1faefe1b0ff94f6215b25da53d3982b1f872417157';
const everyday = () => [
  [true, undefined], [true, { tab: true, next: '/app/session/?id=1' }], [true, { next: '/app/planned/' }], [true, { kind: 'youtube' }],
  [false, undefined], [false, { next: '/app/shared/', plain: 'What still works: a session.', note: 'sessions "note"' }],
].map(([ok, o]) => html('A title', 'A message.', ok, o)).join('\n') + JSON.stringify(W.cardOf(ICON)('T', 'M', true, W.tail(true, {})));

test('with ROOMS_FRONT off the pages are what they were, byte for byte', () => {
  withRooms(false, () => assert.equal(crypto.createHash('sha256').update(everyday()).digest('hex'), EVERYDAY));
  const policy = "default-src 'none'; script-src 'self'";
  assert.equal(P.csp(policy, {}), policy);
});

test('with ROOMS_FRONT on: the Rooms card, its words, and no "session"', () => {
  withRooms(true, () => {
    const done = html('YouTube is connected', P.uploadsTo('Ada'), true, { kind: 'youtube' });
    assert.match(done, /Mona Sans/);
    assert.match(done, /<img src="\/logo\.svg" alt="Greenroom"/);
    assert.match(done, /Recordings can now be uploaded to Ada\./);
    assert.match(done, /href="\/rooms\/#recordings">Go to your recordings<\/a><p class="hint">You can close this tab\./);
    assert.ok(!/session|#78C000|gradient|box-shadow|prefers-color-scheme/i.test(done));
    assert.match(done, /prefers-reduced-motion:no-preference/);

    const no = html('Not connected', 'Zoho refused the sign-in.', false, {});
    assert.match(no, /class="card no" role="alert"/);
    assert.match(no, /href="\/rooms\/account\/#connections">Try again</);
    assert.match(html('Not connected', 'x', false, { next: '/rooms/account/#connections' }), /href="\/rooms\/account\/#connections">Try again</);
    const notSetUp = html('WorkDrive is not set up', 'x', false, { retry: false });
    assert.ok(!/Try again/.test(notSetUp) && /Go to your recordings/.test(notSetUp));

    const blocked = html('Blocked', 'x', false, { next: '/app/session/?id=4', plain: 'sharing a session to view', note: 'recording and sharing sessions' });
    assert.ok(!/session(?!\/)/.test(blocked.replace(/\/app\/session/g, '')));
    assert.match(blocked, />Back to the recording<\/a>/);
    assert.match(blocked, /data-copy="recording and sharing recordings"/);
  });
});

test('with ROOMS_FRONT on: the opener is still told, next is kept and checked, names stay escaped', () => {
  withRooms(true, () => {
    const tab = html('WorkDrive is connected', P.WORKDRIVE_DONE, true, { tab: true, kind: 'workdrive' });
    assert.match(tab, /<body data-done="workdrive">/);
    assert.match(tab, /<script src="\/shared\/connect-done\.js">/);
    const next = html('t', 'm', true, { next: '/rooms/account/#connections' });
    assert.match(next, /http-equiv="refresh" content="1;url=\/rooms\/account\/#connections"/);
    assert.match(next, />Back to your account</);
    assert.ok(!/evil/.test(html('t', 'm', true, { next: '//evil.example' })));
    assert.equal(P.backLabel('/rooms/#recordings'), 'Go to your recordings');
    assert.equal(P.backLabel('/app/sessions/?q=a'), 'Go to your recordings');
    const card = W.cardOf(ICON)('Not connected', 'Nothing was connected. You can close this tab.', false, W.tail(false, {}));
    assert.equal(card.match(/You can close this tab\./g).length, 1);
    assert.match(P.csp("default-src 'none'; script-src 'self'"), /img-src 'self'; font-src 'self'; script-src 'self'/);
  });
});

const services = (over = {}) => [
  { id: 'zoom', name: 'Zoom', connected: false }, { id: 'youtube', name: 'YouTube' }, { id: 'workdrive', name: 'WorkDrive', connected: false, configured: true, ...over },
];
const one = (id, svc, tube, drive) => L.connections(svc, tube, drive, true).find((r) => r.id === id);

test('connection rows: connected only when the server says so, one button each', () => {
  assert.deepEqual(L.connections(services(), {}, {}, false).map((r) => [r.name, r.state, r.button, r.own]),
    [['Meetings', 'off', '', false], ['YouTube', 'off', 'connect', false], ['WorkDrive', 'off', 'connect', false]]);
  assert.equal(one('workdrive', services(), {}, { connected: true }).state, 'off');
  assert.equal(one('workdrive', services({ connected: true }), {}, {}).button, 'disconnect');
  const again = one('workdrive', services({ connected: true }), {}, { needsReconnect: true });
  assert.deepEqual([again.state, again.button, again.text], ['again', 'reconnect', L.AGAIN]);
  assert.deepEqual([one('workdrive', services({ configured: false }), {}, {}).button, one('youtube', services(), { configured: false }, {}).text], ['', L.NOT_SET_UP]);
});

test('connection rows: YouTube channels', () => {
  const ok = { id: 'a', name: 'Ada' }, stale = { id: 'b', name: 'Club', needsReconnect: true };
  const single = one('youtube', services(), { configured: true, channels: [ok] }, {});
  assert.deepEqual([single.text, single.button, single.channel.id, single.more, single.lines.length], ['Connected \u00b7 Ada', 'disconnect', 'a', true, 0]);
  assert.deepEqual([one('youtube', services(), { channels: [stale] }, {}).state, one('youtube', services(), { channels: [stale] }, {}).button], ['again', 'reconnect']);
  const two = one('youtube', services(), { configured: true, channels: [ok, stale] }, {});
  assert.deepEqual([two.button, two.state, two.lines.map((c) => c.button)], ['', 'on', ['disconnect', 'reconnect']]);
  const unset = one('youtube', services(), { configured: false, channels: [stale] }, {});
  assert.deepEqual([unset.button, unset.more], ['disconnect', false]);
});
