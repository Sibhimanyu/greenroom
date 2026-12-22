'use strict';
// The web change-feed reducer (server/short-link/site/shared/changes.js; one-truth B1 "Clients -> Web"): which topics fire for a snapshot or a pushed change.
const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const C = require('../../short-link/site/shared/changes.js');
const R = C.reduce;
const SITE = path.join(__dirname, '..', '..', 'short-link', 'site');
const snap = (epoch, o) => ({ epoch, topics: { sessions: 1, trash: 1, plans: 1, connections: 1, devices: 1, ...o } });

test('the first snapshot is only the baseline: nothing fires', () => {
  const r = R.snapshot(R.fresh(), snap('a'));
  assert.deepEqual(r.fire, []);
  assert.equal(r.state.epoch, 'a');
});

test('a snapshot fires exactly the topics whose version moved', () => {
  const s0 = R.snapshot(R.fresh(), snap('a')).state;
  const same = R.snapshot(s0, snap('a'));
  assert.deepEqual(same.fire, []);
  const moved = R.snapshot(s0, snap('a', { plans: 2, devices: 9 }));
  assert.deepEqual(moved.fire.map((f) => f.topic), ['plans', 'devices']);
  assert.ok(moved.fire.every((f) => f.ids === null));
  assert.equal(R.snapshot(moved.state, snap('a', { plans: 2, devices: 9 })).fire.length, 0, 'the same snapshot again is silent');
});

test('a new epoch fires every topic, even ones with equal versions', () => {
  const s0 = R.snapshot(R.fresh(), snap('a')).state;
  const r = R.snapshot(s0, snap('b'));
  assert.deepEqual(r.fire.map((f) => f.topic).sort(), [...C.TOPICS].sort());
  assert.equal(r.state.epoch, 'b');
});

test('a pushed change fires once, passes its ids, and a repeat of the held version is silent', () => {
  const s0 = R.snapshot(R.fresh(), snap('a')).state;
  const r = R.change(s0, { topic: 'sessions', v: 5, ids: [12, '13'] });
  assert.deepEqual(r.fire, [{ topic: 'sessions', ids: ['12', '13'] }]);
  assert.equal(R.change(r.state, { topic: 'sessions', v: 5, ids: ['12'] }).fire.length, 0);
  assert.deepEqual(R.change(r.state, { topic: 'sessions', v: 6 }).fire, [{ topic: 'sessions', ids: null }], 'no ids: the whole list');
  assert.equal(R.change(s0, { topic: 'nope', v: 1 }).fire.length, 0);
});

test('a change already learned from a snapshot does not fire again', () => {
  const s0 = R.snapshot(R.fresh(), snap('a')).state;
  const s1 = R.snapshot(s0, snap('a', { trash: 7 })).state;
  assert.equal(R.change(s1, { topic: 'trash', v: 7 }).fire.length, 0);
});

test('the safety refresh fires every topic as a whole list', () => {
  const r = R.everything(R.fresh());
  assert.equal(r.fire.length, C.TOPICS.length);
  assert.ok(r.fire.every((f) => f.ids === null));
});

test('every web app page loads changes.js before shell.js', () => {
  const walk = (d) => fs.readdirSync(d, { withFileTypes: true }).flatMap((e) => e.isDirectory() ? walk(path.join(d, e.name)) : [path.join(d, e.name)]);
  const pages = walk(path.join(SITE, 'app')).filter((f) => f.endsWith('index.html') && fs.readFileSync(f, 'utf8').includes('/app/shell.js'));
  assert.ok(pages.length >= 6);   // the Scheduled page is now a redirect (one-session)
  for (const f of pages) { const h = fs.readFileSync(f, 'utf8'); assert.ok(h.indexOf('/shared/changes.js') > -1 && h.indexOf('/shared/changes.js') < h.indexOf('/app/shell.js'), f); }
});

test('no web page polls a list on a timer any more', () => {
  const src = (f) => fs.readFileSync(path.join(SITE, f), 'utf8');
  assert.ok(!/keepFresh/.test(src('app/upcoming.js') + src('app/app.js') + src('app/list.js')));
  assert.ok(!/setInterval/.test(src('app/schedule.js') + src('app/list.js')));
  assert.equal(src('app/session/session.js').split('+ "/invites"').length - 1, 1, 'the session page reads its invites in one place, on load and on the change feed');
  assert.match(src('app/session/session.js'), /Changes\.on\("plans"/);
  assert.ok(!/planInvitesFor === key/.test(src('cohost/cohost.js')));
});
