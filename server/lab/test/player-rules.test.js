'use strict';
// The recording page's words and sums (docs/specs/lab-web.md LW8): web/session/player-rules.js.
const test = require('node:test');
const assert = require('node:assert/strict');
const P = require('../web/session/player-rules');

const lines = (rows) => rows.map((r) => (typeof r === 'string' ? r : JSON.stringify(r))).join('\n');

test('times and days', () => {
  assert.deepEqual([P.clock(0), P.clock(61_999), P.clock(3_600_000 + 65_000), P.clock(-5), P.clock(undefined)], ['0:00', '1:01', '1:01:05', '0:00', '0:00']);
  const at = new Date(2026, 11, 31, 10, 12).getTime();
  assert.equal(P.day(at, at), 'Thu 31 Dec, 10:12\u00a0AM');
  assert.equal(P.day(at, at, true), '31 Dec');
  assert.equal(P.day(at, new Date(2027, 0, 1).getTime(), true), '31 Dec 2026');
  assert.equal(P.day(0, at), '');
});

test('notes: of this take, in time order, with their tag’s name; a broken line is passed over', () => {
  const s = lines([
    { id: 'b', atMs: 9000, text: 'later', timedFrom: 'Take 1', tag: 'bug' },
    { id: 'a', atMs: 1000, text: 'first', timedFrom: 'Take 1', tag: 'confused', tagName: 'Lost' },
    { id: 'c', atMs: 2000, text: 'other take', timedFrom: 'Take 2' },
    { id: 'd', atMs: 3000, text: 'not recording', timedFrom: 'session' },
    { id: 'e', atMs: 4000, text: 'unknown tag', timedFrom: 'Take 1', tag: 'toString' },
    '{ torn',
  ]);
  const n = P.notes(s, 'Take 1', 2);
  assert.deepEqual(n.map((x) => [x.id, x.tag, x.name]), [['a', 'confused', 'Lost'], ['e', 'note', 'Note'], ['b', 'bug', 'Bug']]);
  assert.deepEqual(P.noteFilters(n).map((f) => [f.key, f.count]), [['all', 3], ['confused', 1], ['bug', 1], ['note', 1]]);
  assert.deepEqual(P.noteFilters(n.slice(0, 1)), [], 'one kind needs no filter');
  // a note that names no take belongs to the only take there is
  assert.equal(P.notes(lines([{ atMs: 1, text: 'x' }]), 'Take 1', 1).length, 1);
  assert.equal(P.notes(lines([{ atMs: 1, text: 'x' }]), 'Take 1', 2).length, 0);
});

test('transcript: the chosen screen and the control room', () => {
  const s = JSON.stringify({ segments: [
    { speaker: 'B', startMs: 5000, endMs: 6000, text: 'other screen' }, { speaker: 'A', startMs: 3000, endMs: 4000, text: 'mine' },
    { speaker: P.ROOM, startMs: 1000, endMs: 2000, text: 'room' }, { speaker: 'A', startMs: 7000, text: '' },
  ] });
  assert.deepEqual(P.transcript(s, 'A', 2).map((l) => l.text), ['room', 'mine']);
  assert.deepEqual(P.transcript(s, 'Renamed', 1).map((l) => l.text), ['room', 'mine', 'other screen']);
  assert.deepEqual(P.transcript('nonsense', 'A', 1), []);
});

test('voices: from the transcript, else from the log’s talking', () => {
  assert.deepEqual(P.voices([{ ms: 100, end: 200 }, { ms: 900_000, end: 900_001 }], [], 1000), [{ ms: 100, end: 200 }]);
  const log = [{ kind: 'talk.start', t: 10 }, { kind: 'talk.end', t: 50 }, { kind: 'tester.speech', t: 60, payload: { endMs: 90 } }, { kind: 'talk.start', t: 100 }];
  assert.deepEqual(P.voices([], log, 500), [{ ms: 10, end: 50 }, { ms: 60, end: 90 }, { ms: 100, end: 500 }]);
});

test('activity: pages, clicks and keys, problems', () => {
  const web = JSON.stringify({ events: [
    { t: 100, kind: 'visit.start', url: 'https://www.shop.example.com/?q=secret', title: '(3) Shop' },
    { t: 200, kind: 'click', el: { name: 'Pay', role: 'button' } },
    { t: 250, kind: 'click', button: 'key', el: { role: 'link' } },
    { t: 300, kind: 'visit.start', url: 'https://shop.example.com/basket?x=1', title: '' },
    { t: 400, kind: 'health', what: 'request', status: 500 },
    { t: 500, kind: 'health', what: 'load', status: 200 },
    { t: 600, kind: 'health', what: 'slow', ms: 2400 },
  ] });
  const raw = JSON.stringify({ clicks: [{ t: 9 }], keys: [{ t: 1.5, text: 'Command F' }] });
  const a = P.activity({ web, apps: '', raw });
  assert.deepEqual(a.pages, [{ ms: 100, title: 'Shop', address: 'shop.example.com' }, { ms: 300, title: '/basket', address: '/basket' }]);
  assert.deepEqual(a.inputs.map((i) => [i.ms, i.text, i.key || '']), [[200, 'Clicked “Pay”', ''], [250, 'Used the keyboard on a link', ''], [1500, 'Pressed', 'Command F']]);
  assert.deepEqual(a.problems.map((p) => [p.text, p.detail]), [['A request failed', '500'], ['The page froze', '2.4 s']]);
  assert.equal(a.hasKeys, true);
  assert.equal(JSON.stringify(a).includes('secret'), false);
  // with no page or app to say what was clicked, the machine's clicks are listed
  assert.deepEqual(P.activity({ raw }).inputs.map((i) => i.text), ['Pressed', 'Clicked']);
  assert.equal(P.activity({}).empty, true);
});

test('rows, jumps and tasks', () => {
  const rows = [{ ms: 0 }, { ms: 5000 }, { ms: 9000 }];
  assert.deepEqual([P.currentIndex(rows, 0), P.currentIndex(rows, 4000), P.currentIndex(rows, 8500), P.currentIndex([{ ms: 5000 }], 0)], [0, 1, 2, -1]);
  assert.deepEqual([P.jumpTo(5000), P.jumpTo(300)], [4000, 0]);
  const t = P.tasks([{ name: 'A', from: 0, to: 10 }, { name: '', from: 10, to: 20 }, { name: 'C', from: 30, to: 999 }, { name: 'D', from: 500, to: 600 }], 60_000);
  assert.deepEqual(t, [{ no: 1, name: 'A', ms: 0, end: 10_000 }, { no: 2, name: 'C', ms: 30_000, end: 60_000 }]);
  assert.equal(P.taskAt(t, 30_000).name, 'C');
  assert.equal(P.taskAt(t, 15_000), null);
  // The number it had when it began, whatever its place among this tester's tasks.
  assert.deepEqual(P.tasks([{ name: 'B', n: 2, from: 0, to: 10 }, { name: 'A', n: 1, from: 10, to: 20 }, { name: 'C', n: 'x', from: 30, to: 40 }], 60_000).map((x) => x.no), [2, 1, 3]);
  assert.deepEqual([P.fraction(30, 60), P.fraction(90, 60), P.fraction(1, 0)], [0.5, 1, 0]);
});

test('one clock: a follower waits for its offset, is nudged by a little drift and moved by a lot', () => {
  const f = (o) => P.follow({ offset: 0.5, duration: 100, rate: 1, playing: true, ...o });
  assert.deepEqual(f({ t: 0.2, time: 0 }), { play: false, seek: null, rate: 1 });
  assert.deepEqual(f({ t: 101, time: 100 }), { play: false, seek: null, rate: 1 });
  assert.deepEqual(f({ t: 10.5, time: 10.02 }), { play: true, seek: null, rate: 1 });
  assert.deepEqual(f({ t: 10.5, time: 10.15 }), { play: true, seek: null, rate: 0.95 });
  assert.deepEqual(f({ t: 10.5, time: 9.85 }), { play: true, seek: null, rate: 1.05 });
  assert.deepEqual(f({ t: 10.5, time: 12 }), { play: true, seek: 10, rate: 1 });
  assert.deepEqual(f({ t: 10.5, time: 10.1, playing: false }), { play: false, seek: 10, rate: 1 });
});

test('the camera box stays inside the picture', () => {
  assert.deepEqual(P.keepInside(-5, 900, 190, 132, 1000, 600), { x: 0, y: 468 });
  assert.deepEqual(P.keepInside(10, 10, 190, 132, 100, 100), { x: 0, y: 0 });
});

test('not uploaded: only what the server says, never a made-up percent', () => {
  assert.equal(P.notReady({ state: 'uploading', percent: 42 }, 'Meera', false).words, 'Meera’s Mac is sending this recording, 42% so far. It plays here when the upload is done. This page checks again by itself.');
  const none = P.notReady({ state: 'uploading', percent: null }, '', true);
  assert.deepEqual([none.percent, none.words.includes('%'), none.words.startsWith('Your Mac')], [null, false, true]);
  assert.deepEqual([P.notReady({ state: 'pending' }).tag, P.notReady({ state: 'failed' }).tag, P.notReady({ state: 'canceled' }).heading, P.notReady(null).heading], ['Waiting', 'Not uploaded', 'Upload cancelled', 'Not uploaded yet']);
});

test('heat: only rows of the right shape, by place and up to now', () => {
  const h = P.heat({ places: [{ id: 1, name: 'Home', spans: [[0, 1000], [5000, 4000]], stillMs: 500, clicks: 2 }, { id: 2, name: 'Gone', spans: [] }],
    clicks: [[100, 0.5, 0.5], [200, 2, 0], 'x'], pointer: [[100, 0.1, 0.1, 0.5], [2000, 0.2, 0.2, 1], [1, 0.1, 0.1]], inputOff: 1 });
  assert.deepEqual(h.places.map((p) => [p.id, p.spans, P.stayed(p)]), [['1', [[0, 1000]], 1000]]);
  assert.deepEqual([h.clicks.length, h.pointer.length, h.inputOff], [1, 2, true]);
  assert.equal(P.heatPoints(h.pointer, h.places[0], null).length, 1);
  assert.equal(P.heatPoints(h.pointer, null, null).length, 2);
  assert.equal(P.heatPoints(h.pointer, null, 150).length, 1);
  assert.deepEqual(P.heat(null), { places: [], clicks: [], pointer: [], inputOff: false });
});

test('gaze: dwell to the next sample, at most two seconds, and its note', () => {
  const g = P.gaze(JSON.stringify({ t: [0, 500, 9000], x: [0.1, 0.2, 0.3], y: [0.1, 0.2, 0.3], calibration: { errorPercent: 6, honestErrorPercent: 9 } }));
  assert.deepEqual(g.points.map((p) => p.w), [0.5, 2, 0.1]);
  assert.deepEqual([g.error, g.honest, g.basic, P.gazeNote(g).warn], [6, true, false, false]);
  assert.equal(P.gazeNote({ error: 20, honest: false }).warn, true);
  assert.equal(P.gazeNote(P.gaze('')).warn, true);
});

test('the map: the app’s grid, blur and ramp', () => {
  assert.deepEqual(P.gridSize(1.6), { columns: 64, rows: 40 });
  assert.deepEqual(P.gridSize(0), { columns: 64, rows: 36 });
  const g = P.grid([{ x: 0.5, y: 0.5, w: 1 }], 1.6, P.SIGMA.clicks);
  assert.equal(Math.max(...g.values), 1);
  assert.equal(g.values[20 * 64 + 32], 1);
  assert.equal(g.values[0], 0);
  assert.equal(P.grid([], 1.6, 2).empty, true);
  const up = P.upsample(g, 6);
  assert.deepEqual([up.columns, up.rows], [384, 240]);
  assert.equal(P.color(0.01)[3], 0);
  assert.deepEqual(P.color(1), [1, 0.886, 0.698, 0.9]);
});

test('the saved picture’s name and line', () => {
  assert.equal(P.exportName('Take 2', 'Pixel', 'gaze', ''), 'Take 2 Pixel Gaze (Experimental) heatmap.png');
  assert.equal(P.exportName('Take 1', 'A', 'clicks', 'In/out: 1'), 'Take 1 A Clicks heatmap In-out- 1.png');
  assert.equal(P.caption('Take 1', 'A', 'pointer', 'Home'), 'Take 1 · A · Pointer heatmap · Home');
});

test('a web session’s note names its author, and is matched by the take’s file name when the take has another', () => {
  const s = '{"atMs":5,"text":"x","timedFrom":"Take 3","author":"Grace"}';
  assert.deepEqual(P.notes(s, 'Tester 1', 1, 3).map((n) => [n.by, n.name]), [['Grace', 'Note']]);
  assert.equal(P.notes(s, 'Tester 1', 1, 2).length, 0);
});

test('notes: who may delete which (LW12)', () => {
  const [mine, theirs] = P.notes('{"id":"a","atMs":1,"text":"x","addedBy":"me"}\n{"atMs":2,"text":"y"}', 'Take 1', 1, 1);
  assert.deepStrictEqual([mine.real, mine.addedBy, theirs.real], [true, 'me', false]);
  assert.ok(P.mayDeleteNote(mine, { mine: false, canEdit: true, you: 'me' }));
  assert.ok(!P.mayDeleteNote(mine, { mine: false, canEdit: true, you: 'other' }));
  assert.ok(!P.mayDeleteNote(mine, { mine: false, canEdit: false, you: 'me' }));
  assert.ok(P.mayDeleteNote(mine, { mine: true, canEdit: true, you: 'other' }));
  assert.ok(!P.mayDeleteNote(theirs, { mine: true, canEdit: true, you: 'me' }), 'a line with no id cannot be named');
});

test('heat: all three maps are listed, and one with nothing says why (LW12)', () => {
  const heat = P.heat({ pointer: [[10, 0.5, 0.5, 1]], clicks: [] });
  const none = P.gaze('');
  const say = (o) => P.heatModes({ heat, error: '', gaze: none, calibrated: false, web: true, ...o }).map((m) => [m.key, m.ok, m.hint]);
  assert.deepStrictEqual(say({}), [['clicks', false, 'No clicks were recorded'], ['pointer', true, 'Where the pointer rested'], ['gaze', false, 'Eyes were not calibrated']]);
  assert.strictEqual(say({ calibrated: true })[2][2], 'Gaze is not worked out for recordings made on the web yet');
  assert.strictEqual(say({ calibrated: true, web: false })[2][2], 'Gaze has not been worked out for this recording');
  assert.strictEqual(say({ heat: P.heat({}) })[1][2], 'The pointer was not recorded');
  assert.ok(say({ heat: null, error: 'loading' }).every((m) => !m[1] && m[2] === 'Loading\u2026'));
  assert.ok(P.calibrated([{ kind: 'gaze.calibration' }]) && !P.calibrated([{ kind: 'click' }]));
});

test('the heatmap switches go in any mix, and the saved picture says which', () => {
  let on = P.heatSwitch([], 'pointer', true);
  on = P.heatSwitch(on, 'clicks', true);
  assert.deepEqual([on, P.heatWords(on)], [['clicks', 'pointer'], 'clicks and pointer']);
  assert.deepEqual(P.heatSwitch(on, 'clicks', false), ['pointer']);
  assert.match(P.caption('Take 1', 'Lab-01', ['clicks', 'gaze']), /Clicks and Gaze heatmap.*Experimental/);
});
