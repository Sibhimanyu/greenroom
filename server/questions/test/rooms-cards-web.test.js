'use strict';
// Your rooms on the web (site/rooms/cards.js): what is on screen, the words, and saving that is never lost. The service's
// half is rooms-cards.test.js; the pages are walked by walk/rooms-cards-walk.js.
const test = require('node:test');
const assert = require('node:assert');
const C = require('../../short-link/site/rooms/cards.js');
const cat = require('../../short-link/site/rooms/catalogue.json');
const S = require('../appsail/static-rules');

const ID = 'AAAAAAAA-0000-4000-8000-000000000001';
const row = (field) => cat.sections.flatMap((s) => s.rows).find((r) => r.field === field);
const values = (field, fields) => C.choices(row(field), fields).map((c) => c.value);
const own = [{ id: 'o1', name: 'Slides and me', parts: [{ role: 'screen', rect: { x: 0, y: 0, w: 1, h: 1 } }] },
  { id: 'o2', name: 'Ask us', parts: [{ role: 'code', rect: { x: 0, y: 0, w: 1, h: 1 } }] }];

test('addresses: a room, a new one, a shared one; and the pages are served', () => {
  assert.deepStrictEqual(C.setupTarget('#new'), { kind: 'new' });
  assert.deepStrictEqual(C.setupTarget('#' + ID.toLowerCase()), { kind: 'room', id: ID });
  assert.strictEqual(C.setupTarget('#nonsense'), null);
  assert.strictEqual(C.token('#abcDEF0123456789_-xyzQ'), 'abcDEF0123456789_-xyzQ');
  assert.strictEqual(C.token('#a b'), '');
  const open = (host) => C.openHref(ID, host);
  assert.strictEqual(open('greenroom.catalystappsail.in'), 'greenroom://room?id=' + ID);
  for (const host of ['greenroom-50047860247.development.catalystappsail.in', 'localhost', '127.0.0.1']) {
    assert.strictEqual(open(host), 'greenroom-rooms://room?id=' + ID, host);
  }
  assert.strictEqual(open('development.example.com'), 'greenroom://room?id=' + ID, 'only the service\u2019s own kind of address');
  for (const page of ['setup', 'get']) {
    assert.strictEqual(S.resolve('/rooms/' + page + '/').file, 'rooms/' + page + '/index.html');
    assert.deepStrictEqual(S.resolve('/rooms/' + page), { redirect: '/rooms/' + page + '/', status: 301 });
    assert.strictEqual(S.extraHeaders('rooms/' + page + '/index.html')['Content-Security-Policy'], S.HELPER_CSP);
  }
});

test('a row or a choice is there only when it can matter', () => {
  const fields = (f) => C.sections(cat, f).flatMap((s) => s.rows.map((r) => r.field));
  assert.ok(!fields({}).includes('recordingLayout') && !fields({}).includes('audienceLayout') && !fields({}).includes('callCameras'));
  assert.ok(fields({ separateRecording: true, audienceScreen: true, callCameras: 'corner' }).filter((f) => ['recordingLayout', 'audienceLayout', 'callCameras'].includes(f)).length === 3);
  assert.ok(!values('audienceLayout', {}).includes('recording') && values('audienceLayout', { separateRecording: true }).includes('recording'));
  assert.ok(!values('audienceLayout', {}).includes('parts:picture'), 'a picture only where the room has it');
  assert.ok(values('audienceLayout', { audienceLayout: 'parts:picture' }).includes('parts:picture'));
});

test('own layouts are offered; one with the code to ask is for the audience alone', () => {
  assert.deepStrictEqual(values('recordingLayout', { ownLayouts: own }).filter((v) => v.startsWith('own:')), ['own:o1']);
  assert.deepStrictEqual(values('audienceLayout', { ownLayouts: own }).filter((v) => v.startsWith('own:')), ['own:o1', 'own:o2']);
});

test('the audience layout takes the older list of parts with it, and only it', () => {
  assert.deepStrictEqual(C.choose(row('audienceLayout'), 'auto'), { audienceLayout: 'auto', audienceParts: null });
  assert.deepStrictEqual(C.choose(row('recordingLayout'), 'auto'), { recordingLayout: 'auto' });
  const had = C.saver(ID, { name: 'A', fields: { audienceParts: ['chat'] } }, 2);
  const sent = C.next(C.edit(had, C.choose(row('audienceLayout'), 'parts:chat'))).body;
  assert.deepStrictEqual(sent, { room: ID, base: 2, set: { audienceLayout: 'parts:chat', audienceParts: null } });
  assert.deepStrictEqual(C.view(C.edit(had, C.choose(row('audienceLayout'), 'auto'))).fields, { audienceLayout: 'auto' });
});

test('a list of pieces starts from what the Mac does without one, and keeps what it does not know', () => {
  const r = row('secondPieces');
  assert.deepStrictEqual(C.toggled(r, {}, 'chat'), ['everyone']);
  assert.deepStrictEqual(C.toggled(r, { secondPieces: ['later', 'chat'] }, 'everyone'), ['everyone', 'chat', 'later']);
});

test('words: a line for the list, a few lines for a shared room', () => {
  const card = C.card({ name: 'A', fields: { separateRecording: true, recordingLayout: 'sideBySide', guests: true } });
  assert.strictEqual(C.line(card, cat), 'Records Side by side \u00B7 Participants can join');
  assert.strictEqual(C.line(C.card({}), cat), C.NOTHING);
  const lines = C.summary(card, cat);
  assert.ok(lines.some((l) => l.text === 'Participants can join') && lines.some((l) => l.text.startsWith('Side by side')), JSON.stringify(lines));
  assert.deepStrictEqual(C.card(JSON.stringify(card)), card);
});

test('a switch that is on by itself is said only when it is off', () => {
  const said = (fields) => C.line(C.card({ name: 'A', fields }), cat);
  assert.strictEqual(said({ keepsLastFive: true }), C.NOTHING);
  assert.strictEqual(said({ keepsLastFive: false }), 'Last 5 minutes not kept');
  assert.ok(C.summary(C.card({ name: 'A', fields: { keepsLastFive: false } }), cat).some((l) => l.text === 'Last 5 minutes not kept'));
  assert.deepStrictEqual(C.summary(C.card({ name: 'A', fields: { keepsLastFive: true } }), cat), C.summary(C.card({ name: 'A', fields: {} }), cat));
});

test('an open room shows only in Open now, one card for each open room of its name', () => {
  const cards = [1, 2, 3].map((n) => ({ room: ID.slice(0, -1) + n, card: { name: n === 3 ? 'B' : 'A', fields: {} }, updated: n }));
  assert.deepStrictEqual(C.rooms(cards, [{ title: 'A' }], cat).map((r) => r.title), ['B', 'A']);
  assert.strictEqual(C.rooms(cards, [], cat).length, 3);
});

test('the open room is left out by the card id the Mac says, not by its name', () => {
  const other = ID.slice(0, -1) + '2';
  const cards = [ID, other].map((room, i) => ({ room, card: { name: 'A', fields: {} }, updated: 2 - i }));
  assert.deepStrictEqual(C.rooms(cards, [{ title: 'A', saved: other }], cat).map((r) => r.id), [ID]);
  assert.deepStrictEqual(C.rooms(cards, [{ title: 'Renamed since', saved: ID }], cat).map((r) => r.id), [other]);
  assert.deepStrictEqual(C.rooms(cards, [{ title: 'A', saved: ID }, { title: 'A' }], cat), []);
});

test('the recording is a two-way choice: the layout shows only for its own, and is not said twice', () => {
  const r = row('separateRecording');
  assert.strictEqual(r.kind, 'choice');
  assert.deepStrictEqual(C.choose(r, true), { separateRecording: true });
  assert.strictEqual(C.chosen(r, {}).value, false);
  assert.ok(C.segments(C.choices(r, {})));
  const said = (fields) => C.summary(C.card({ fields }), cat).map((l) => l.text).join(' | ');
  assert.strictEqual(said({ separateRecording: false }), r.choices[0].title);
  assert.strictEqual(said({ separateRecording: true, recordingLayout: 'sideBySide' }), 'Side by side');
  assert.strictEqual(said({}), '');
});

test('saving: one at a time, only what changed, and nothing lost on a bad connection', () => {
  let s = C.saver(ID, { name: 'A', fields: {} }, 1);
  let n = C.next(C.edit(s, { guests: true }));
  assert.deepStrictEqual(n.body, { room: ID, base: 1, set: { guests: true } });
  s = C.edit(n.state, { questions: true }, 'B');
  assert.strictEqual(C.next(s).body, null, 'one at a time');
  let r = C.answered(s, 0, {});
  assert.deepStrictEqual([r.state.note, r.wait], ['offline', 2000]);
  assert.deepStrictEqual(C.view(r.state), { v: 1, name: 'B', fields: { guests: true, questions: true } });
  n = C.next(r.state);
  assert.deepStrictEqual(n.body, { room: ID, base: 1, set: { guests: true, questions: true }, name: 'B' });
  r = C.answered(n.state, 200, { rev: 2, card: { v: 1, name: 'B', fields: { guests: true, questions: true } } });
  assert.deepStrictEqual([r.state.note, r.wait, C.unsaved(r.state), r.state.rev], ['saved', null, false, 2]);
  assert.strictEqual(C.answered(n.state, 503, { retryMs: 9000 }).wait, 9000);
});

test('saving a new room: the name goes beside the fields, never in them', () => {
  const s = C.edit(C.saver(ID, { name: 'Teaching', fields: {} }, 0), { shareOnOpen: true }, 'Teaching');
  assert.deepStrictEqual(C.next(s).body, { room: ID, base: 0, set: { shareOnOpen: true }, name: 'Teaching' });
  const bare = C.next(C.saver(ID, { name: 'New room', fields: {} }, 0)).body;
  assert.deepStrictEqual(bare, { room: ID, base: 0, set: {}, name: 'New room' }, 'an empty one is made too');
});

test('a room no longer on the web is not made again; a refusal is said', () => {
  const sending = C.next(C.edit(C.saver(ID, { name: 'A', fields: {} }, 3), { guests: true })).state;
  for (const status of [404, 410]) {
    const r = C.answered(sending, status, {});
    assert.deepStrictEqual([r.state.note, r.wait, C.next(r.state).body], ['gone', null, null]);
  }
  const no = C.answered(sending, 413, { error: 'Too much.' });
  assert.deepStrictEqual([no.state.note, no.state.error, C.unsaved(no.state)], ['refused', 'Too much.', false]);
  assert.strictEqual(C.answered(sending, 401, {}).state.note, 'signin');
  assert.ok(C.unsaved(C.answered(sending, 401, {}).state));
});

test('a fresh list: newer is taken with the unsent on top; missing is gone, but not a room still being made', () => {
  const s = C.saver(ID, { name: 'A', fields: {} }, 1);
  const got = C.refresh(C.edit(s, { guests: true }), { cards: [{ room: ID, rev: 2, card: { name: 'Mac', fields: {} } }], gone: [] });
  assert.deepStrictEqual(C.view(got), { v: 1, name: 'Mac', fields: { guests: true } });
  assert.strictEqual(C.refresh(s, { cards: [], gone: [] }).note, 'gone');
  assert.strictEqual(C.refresh(C.saver(ID, {}, 0), { cards: [], gone: [] }).note, '');
});

test('adding a shared room: each answer says what to do', () => {
  assert.deepStrictEqual(C.addAnswer(200, { room: ID }), { view: 'added', room: ID });
  assert.strictEqual(C.addAnswer(401).view, 'signin');
  assert.strictEqual(C.addAnswer(404).view, 'stopped');
  for (const status of [0, 429, 503, 409]) assert.strictEqual(C.addAnswer(status, { error: 'x' }).view, 'again');
});

test('the brand pictures: every one named is a file, an unknown background has none, and they are kept a long time', () => {
  const fs = require('node:fs'), path = require('node:path');
  const site = path.join(__dirname, '../../short-link/site');
  const there = (name) => fs.existsSync(path.join(site, 'shared/pictures', name + '.jpg'));
  const R = require(path.join(site, 'rooms/rules.js'));
  const P = require(path.join(site, 'present/rules.js'));
  const helper = require(path.join(site, 'rooms/helper.js'));
  const presets = C.presets(require(path.join(site, 'rooms/catalogue.json')));
  for (const p of presets) assert.ok(there(p.picture) && p.line, p.id);
  assert.equal(C.presets({ presets: [{ id: 'new-one', title: 'New one' }] })[0].picture, '');

  assert.equal(C.background('bg-wood'), '/shared/pictures/bg-wood.webp');
  for (const old of ['normal', 'blur', 'studio', 'bg-../x', undefined]) assert.equal(C.background(old), '');

  const states = ['name', 'again', 'waiting', 'connecting', 'problem', 'left'];
  for (const s of states) assert.ok(there(P.roomPicture(s)), s);
  assert.equal(P.roomPicture('turnedaway'), '');
  assert.equal(helper.picture({ name: '' }), '');
  for (const s of [{ closed: true }, { bad: true }, { name: 'A', me: null }, { name: 'A', me: { name: 'Ada' }, state: 'waiting' }]) assert.ok(there(helper.picture(s)));
  for (const w of [R.waiting(null, 0), R.waiting({ status: 404 }, 0), R.bye('closed'), R.refusal(404, {}, true)]) assert.ok(there(w.art), w.title);

  const S = require('../appsail/static-rules');
  assert.equal(S.extraHeaders('shared/pictures/speaker.jpg')['Cache-Control'], 'public, max-age=2592000');
  assert.deepEqual(S.extraHeaders('shared/join.css'), {});
});

test('a room link: what is typed becomes the same name as on the Mac and the service, and /go/ says where things stand', () => {
  const L = require('../../short-link/site/rooms/link-rules.js'), G = require('../../short-link/site/go/rules.js');
  for (const c of require('./room-names.json').cases) assert.deepEqual([L.typed(c.text), L.name(c.text)], [c.typed, c.name], c.text);
  assert.equal(G.name('#Book-Reading/'), 'book-reading');
  for (const bad of ['', '#ab', '#2024', '#a b', '#' + 'a'.repeat(41)]) assert.equal(G.name(bad), '', bad);
  assert.equal(G.view({ state: 'shut', title: 'Book reading' }).title, 'Book reading isn\u2019t open');
  assert.equal(G.view({ state: 'shut', title: '' }).join, false);
  assert.equal(G.view({ state: 'open', title: 'Book reading' }).join, true);
  assert.equal(G.view({ state: 'unknown' }).title, 'We don\u2019t know this link');
  assert.ok(G.wait(200, 0) >= 8000 && G.wait(429, 0) >= 30000);
  assert.equal(G.address('javascript:alert(1)'), '');
  assert.equal(G.address('https://zoom.us/j/1'), 'https://zoom.us/j/1');
  assert.equal(S.resolve('/go/').file, 'go/index.html');
  assert.equal(S.extraHeaders('go/index.html')['Cache-Control'], 'no-store');
});

test('your own room is first, and says so until it has something of its own to say', () => {
  const other = ID.slice(0, -1) + '2';
  const cards = [{ room: other, card: { name: 'A', fields: { questions: true } }, updated: 9 }, { room: ID, card: { name: 'Mine', fields: { personal: true } }, updated: 1 }];
  const listed = C.rooms(cards, [], cat);
  assert.deepStrictEqual(listed.map((r) => r.title), ['Mine', 'A']);
  assert.strictEqual(listed[0].line, C.OWN);
  assert.strictEqual(C.blurb(C.card(cards[1].card)), C.OWN);
  assert.strictEqual(C.blurb(C.card({ name: 'Mine', fields: { personal: true, questions: true } })), 'With questions');
  assert.strictEqual(C.blurb(C.card({ name: 'A' })), C.NOTHING);
});
