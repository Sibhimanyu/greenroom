'use strict';
// The web app's pure rules (site/app/rules.js): navigation, demo switch, people words, dates, list filtering and sorting, timeline, tabs, reaction bars, share parsing.
const test = require('node:test');
const assert = require('node:assert/strict');
const R = require('../../short-link/site/app/rules.js');

const at = (y, m, d, h = 12, mi = 0) => new Date(y, m - 1, d, h, mi).getTime();
const NOW = at(2026, 12, 18, 15, 0);

const hm = (ms) => new Date(ms).toLocaleTimeString(undefined, { hour: 'numeric', minute: '2-digit' });
test('the sidebar has Home, Sessions and Shared with me; a session lights the list it came from', () => {
  assert.deepEqual(R.NAV.map((n) => n.label), ['Home', 'Sessions', 'Shared with me']);
  assert.ok(R.NAV.every((n) => n.href.startsWith('/app/')), 'nothing leaves the app');
  assert.equal(R.activeNav('session', true), 'sessions');
  assert.equal(R.activeNav('session', false), 'shared');
  assert.equal(R.activeNav('account'), 'account');
  assert.equal(R.ACCOUNT.href, '/app/account/');
});

test('demo mode is for localhost only', () => {
  assert.equal(R.demoMode('localhost', '#demo', null), true);
  assert.equal(R.demoMode('127.0.0.1', '', '1'), true, 'remembered for the tab');
  assert.equal(R.demoMode('greenroom.catalystappsail.in', '#demo', '1'), false);
  assert.equal(R.demoMode('localhost', '', null), false);
  assert.equal(R.demoMode('evil.localhost.example.com', '#demo', null), false);
});

test('initials, first name, greeting, tone', () => {
  assert.equal(R.initials('Ada Lovelace'), 'AL');
  assert.equal(R.initials('  ada   king  lovelace '), 'AL');
  assert.equal(R.initials('Meera'), 'ME');
  assert.equal(R.initials('', 'bo@x.org'), 'B');
  assert.equal(R.initials('', ''), '?');
  assert.equal(R.firstName('Ada Lovelace'), 'Ada');
  assert.equal(R.firstName('', 'bo@x.org'), 'Bo');
  assert.equal(R.greeting(8, 'Ada'), 'Good morning, Ada');
  assert.equal(R.greeting(13, ''), 'Good afternoon');
  assert.equal(R.greeting(22, 'Ada'), 'Good evening, Ada');
  assert.ok([0, 1, 2].includes(R.tone('Ada')));
  assert.equal(R.tone('Ada'), R.tone('Ada'));
});

test('role words and what each role may do with sharing', () => {
  assert.equal(R.roleLabel('invited'), 'Can view');
  assert.equal(R.roleLabel('editor'), 'Can edit');
  assert.equal(R.roleLabel('owner'), 'Owner');
  assert.equal(R.roleLabel('mystery'), 'Can view', 'unknown reads as the least');
  assert.deepEqual(R.sharePlan('owner', true), { canInvite: true, canRemove: true, canChangeRole: true, canSetVideo: true, canScope: true, canChangeScope: true });
  assert.deepEqual(R.sharePlan('editor', true), { canInvite: true, canRemove: false, canChangeRole: false, canSetVideo: false, canScope: true, canChangeScope: false }, 'Can edit invites onward, never removes or re-roles (W150), and scopes only a new person (SC14)');
  assert.deepEqual(R.sharePlan('invited', false), { canInvite: false, canRemove: false, canChangeRole: false, canSetVideo: false, canScope: false, canChangeScope: false }, 'Can view cannot invite');
});

test('dates and lengths read in plain words', () => {
  assert.equal(R.dayLabel(at(2026, 12, 18, 9), NOW), 'Today');
  assert.equal(R.dayLabel(at(2026, 12, 17, 23, 50), NOW), 'Yesterday');
  assert.equal(R.dayLabel(at(2026, 12, 5), NOW), '5 Dec');
  assert.equal(R.dayLabel(at(2025, 3, 2), NOW), '2 Mar 2025');
  assert.equal(R.dayLabel(0, NOW), '');
  // the reader's locale decides the clock; one format everywhere in the web app
  assert.equal(R.timeOf(at(2026, 12, 18, 9, 5), 'en-GB'), '9:05');
  assert.equal(R.timeOf(at(2026, 12, 18, 16, 5), 'en-US').replace(/\s/g, ' '), '4:05 PM');
  assert.equal(R.timeOf(at(2026, 12, 18, 9, 5)), hm(at(2026, 12, 18, 9, 5)));
  assert.equal(R.lengthLabel(0, 1), '');
  assert.equal(R.lengthLabel(1000, 20000), 'under a minute');
  assert.equal(R.lengthLabel(0 + 1, 1 + 42 * 60000), '42 min');
  assert.equal(R.lengthLabel(1, 1 + 72 * 60000), '1 h 12 min');
  assert.equal(R.lengthLabel(1, 1 + 120 * 60000), '2 h');
  assert.equal(R.plural(1, 'note'), '1 note');
  assert.equal(R.plural(0, 'note'), '0 notes');
  assert.equal(R.plural(2, 'person', 'people'), '2 people');
  assert.equal(R.clock(75), '1:15');
  assert.equal(R.clock(3725), '1:02:05');
});

const LIST = [
  { id: '1', title: 'Quarterly review', started: 300, mine: true, owner: { name: 'Ada' }, crew: [{ name: 'Meera' }] },
  { id: '2', title: 'Optics, week 3', started: 100, mine: true, owner: { name: 'Ada' }, crew: [] },
  { id: '3', title: 'Design critique', started: 200, mine: false, owner: { name: 'Meera Iyer' }, crew: [] },
];
test('lists: mine / shared / all, text filter over title, owner and crew, sort by date', () => {
  assert.deepEqual(R.view(LIST, { view: 'mine' }).map((s) => s.id), ['1', '2'], 'newest first by default');
  assert.deepEqual(R.view(LIST, { view: 'mine', dir: 'old' }).map((s) => s.id), ['2', '1']);
  assert.deepEqual(R.view(LIST, { view: 'shared' }).map((s) => s.id), ['3']);
  assert.deepEqual(R.view(LIST, { q: 'OPTICS' }).map((s) => s.id), ['2'], 'case does not matter');
  assert.deepEqual(R.view(LIST, { q: 'meera' }).map((s) => s.id), ['1', '3'], 'owner and crew names count');
  assert.deepEqual(R.view(LIST, { q: 'week review' }).map((s) => s.id), [], 'every word must match');
  assert.deepEqual(R.view(LIST, { q: '  ' }).length, 3);
  assert.deepEqual(R.view(null, {}), []);
  assert.deepEqual(R.counts(LIST), { mine: 2, shared: 1, cloud: 0 });
  assert.equal(R.recent(LIST, 'mine', 1)[0].id, '1');
  assert.equal(LIST[0].id, '1', 'the input list is not reordered');
});

test('facts line and the YouTube thumbnail', () => {
  assert.equal(R.facts({ started: at(2026, 12, 18, 9), ended: at(2026, 12, 18, 10), mine: true }, NOW), 'Today · 1 h');
  assert.equal(R.facts({ started: at(2026, 12, 17, 9), ended: 0, mine: false, owner: { name: 'Meera' } }, NOW), 'Yesterday · by Meera');
  assert.equal(R.thumb('M7lc1UVf-VE'), 'https://i.ytimg.com/vi/M7lc1UVf-VE/mqdefault.jpg');
  assert.equal(R.thumb('x"><script>'), '', 'only a clean id makes an address');
  assert.equal(R.thumb(''), '');
});

test('emails to share with: split, lower-cased, de-duplicated, bad ones named', () => {
  const p = R.parseEmails('Ada@X.org, bo@x.org;ada@x.org\nnot-an-email  cy@y.io');
  assert.deepEqual(p.valid, ['ada@x.org', 'bo@x.org', 'cy@y.io']);
  assert.deepEqual(p.invalid, ['not-an-email']);
  assert.deepEqual(R.parseEmails(''), { valid: [], invalid: [] });
  assert.equal(R.accessWord(true), 'edit');
  assert.equal(R.accessWord(false), 'view');
});

const DETAIL = {
  notes: [{ id: 'n1', by: 'Bo', role: 'operator', text: 'Nice', at: 2000, take: 12, reactions: { '👍': 2, x: 0 } }, { id: 'n2', by: 'Cy', role: '', text: 'No take', at: 500, take: null, reactions: {} }],
  questions: [{ id: 'q1', text: 'Why?', name: '', votes: 3, status: 'answered', at: 1000 }],
  messages: [], reactions: { total: 0, byEmoji: {} },
};
test('timeline: notes and questions in time order; only a note with a take time can seek', () => {
  const t = R.timeline(DETAIL);
  assert.deepEqual(t.map((x) => x.id), ['n2', 'q1', 'n1']);
  assert.deepEqual(t.map((x) => x.seek), [null, null, 12]);
  assert.equal(t[1].who, 'Audience');
  assert.equal(t[1].answered, true);
  assert.equal(R.emoji(t[2].reactions), '👍 2', 'zero counts are left out');
  assert.equal(R.timeline({}).length, 0);
});

test('tabs: Timeline, Questions, Feedback always; Messages and Reactions only with something in them', () => {
  assert.deepEqual(R.tabs(DETAIL).map((t) => [t.id, t.count]), [['timeline', 3], ['questions', 1], ['notes', 2]]);
  assert.equal(R.tabs(DETAIL)[2].label, 'Feedback', 'the crew notes are called Feedback on the page (docs/specs/feedback.md)');
  assert.equal(R.LANES.find((l) => l.id === 'notes').label, 'Feedback');
  const more = R.tabs({ ...DETAIL, messages: [{}], reactions: { total: 9, byEmoji: {} } });
  assert.deepEqual(more.map((t) => t.id), ['timeline', 'questions', 'notes', 'messages', 'reactions']);
});

test('reaction bars: one per 10 s from the start, folded when long, peak found', () => {
  const s = 1_000_000;
  const g = R.reactionBars([{ t: s + 5000, take: 5, n: 2 }, { t: s + 25000, take: 25, n: 7 }, { t: s - 10000, n: 99 }, { t: s + 999999999, n: 99 }], s, s + 60000);
  assert.equal(g.bars.length, 6);
  assert.deepEqual(g.bars.map((b) => b.n), [2, 0, 7, 0, 0, 0], 'outside the session is ignored');
  assert.equal(g.bars[2].h, 1);
  assert.equal(g.bars[2].take, 25);
  assert.equal(g.bars[1].take, null);
  assert.deepEqual(R.peak(g), g.bars[2]);
  const long = R.reactionBars([{ t: s + 5000, n: 1 }], s, s + 10 * 3600 * 1000, 120);
  assert.ok(long.bars.length <= 120 && long.step > 1 && long.seconds === long.step * 10);
  assert.equal(R.peak(R.reactionBars([], s, s + 30000)), null);
  assert.equal(R.reactionBars(null, s, 0).bars.length, 1, 'a session with no end still draws');
});

test('a code typed on Home: audience, presenter (the old word team still read), or nothing', () => {
  assert.equal(R.codeHint('audience'), 'ask');
  assert.equal(R.codeHint('presenter'), 'present');
  assert.equal(R.codeHint('team'), 'present');
  assert.equal(R.codeHint('x'), 'none');
});

test('last used words', () => {
  assert.equal(R.lastSeenLabel(0, NOW), 'Never used');
  assert.equal(R.lastSeenLabel(at(2026, 12, 18, 9), NOW), 'Last used today');
  assert.equal(R.lastSeenLabel(at(2026, 12, 13), NOW), 'Last used 13 Dec');
});

test('cloud: cloudInfo labels, the cloud filter and count, the Mac link, sizes, cloud-only', () => {
  const mineShared = { mine: true, sharedCount: 2, owner: { name: 'Ada' }, cloud: { versions: 3 } };
  const info = R.cloudInfo(mineShared);
  assert.deepEqual([info.label, info.versionsLabel, info.sharedLabel, info.storedIn, info.ready], ['In the cloud', '3 versions', 'Shared with 2 people', 'Stored in your WorkDrive', true]);
  assert.equal(R.cloudInfo({ mine: true, sharedCount: 1, cloud: { versions: 1 } }).sharedLabel, 'Shared with 1 person');
  assert.equal(R.cloudInfo({ mine: true, sharedCount: 1, cloud: { versions: 1 } }).versionsLabel, '1 version');
  const other = R.cloudInfo({ mine: false, owner: { name: 'Meera Iyer' }, cloud: { versions: 0 } });
  assert.deepEqual([other.versionsLabel, other.sharedLabel, other.storedIn], ['', '', 'Saved in Greenroom']);
  assert.equal(R.cloudInfo({ mine: true, sharedCount: 0, cloud: { versions: 0 } }).sharedLabel, 'Not shared');
  assert.equal(R.cloudInfo({ mine: true }), null);
  const L = LIST.map((s) => (s.id === '2' ? { ...s, hasPackage: true } : s));
  assert.deepEqual(R.view(L, { cloud: true }).map((s) => s.id), ['2']);
  assert.equal(R.counts(L).cloud, 1);
  assert.equal(R.openInMacLink('12'), 'greenroom://session?id=12');
  assert.equal(R.sizeLabel(12345), '12 KB'); assert.equal(R.sizeLabel(5200000), '5.2 MB'); assert.equal(R.sizeLabel(3400000000), '3.4 GB');
  assert.equal(R.cloudOnly({ cloud: {}, crewCount: 0, youtubeId: '', noteCount: 0 }), true);
  assert.equal(R.cloudOnly({ cloud: {}, noteCount: 2 }), false);
  assert.equal(R.cloudOnly({ crewCount: 0 }), false);
});

test('the session video: YouTube first, then the cloud copy, else none; browser support and stale addresses', () => {
  assert.equal(R.videoSource({ youtubeId: 'abcdefg', cloud: { ready: true } }), 'youtube');
  assert.equal(R.videoSource({ youtubeId: '', cloud: { ready: true } }), 'cloud');
  assert.equal(R.videoSource({ youtubeId: '', cloud: { ready: false } }), 'none');
  assert.equal(R.videoSource({ youtubeId: '' }), 'none');
  assert.equal(R.canPlayHere('video/mp4', () => 'maybe'), true);
  assert.equal(R.canPlayHere('video/quicktime', () => ''), false);
  assert.equal(R.canPlayHere('', () => 'probably'), false);
  assert.equal(R.previewStale(NOW + 3600000, NOW), false);
  assert.equal(R.previewStale(NOW + 60000, NOW), true);
  assert.equal(R.previewStale(undefined, NOW), true);
  assert.match(R.UNPLAYABLE, /Open it in the Greenroom app/);
});

// ---- the timeline under the video (docs/specs/session-timeline.md)
const REC = { v: 1, startedAt: 1_000_000, length: 600, pauses: [[1_100_000, 1_130_000]], clips: [{ id: 'c2', start: 300, end: 360 }, { id: 'c1', start: 60, end: 180 }, { id: 'c3', start: 100, end: 200 }],
  questions: [{ id: 'q1', asked: 90, shows: [[120, 150], [320, null]], answered: 151 }, { id: 'q2', asked: null, shows: [], answered: null }] };
const TL = {
  session: { started: 1_000_000, ended: 1_700_000 },
  recording: REC,
  notes: [{ id: 'n1', at: 1_050_000, take: 50, takeEnd: 130, text: 'Section: the demo' }, { id: 'n2', at: 1_060_000, take: 70, text: 'A pin' }, { id: 'n3', at: 1_500_000, take: null, text: 'Written when idle' }, { id: 'n4', at: 1_070_000, take: 80, takeEnd: 80, text: 'Zero-length end' }],
  questions: [{ id: 'q1', at: 1_090_000, text: 'Will it scale to a thousand people?', status: 'answered' }, { id: 'q2', at: 1_000_500, text: 'Asked before recording', status: 'new' }, { id: 'q3', at: 1_300_000, text: 'Not in the recording facts', status: 'new' }],
};

test('wallToVideo: pauses are taken out, a moment in a pause or outside the recording has no place, unknown pauses mean unknown', () => {
  assert.equal(R.wallToVideo(1_050_000, REC), 50);
  assert.equal(R.wallToVideo(1_200_000, REC), 170, '30 s of pause before it');
  assert.equal(R.wallToVideo(1_110_000, REC), null, 'inside a pause');
  assert.equal(R.wallToVideo(999_000, REC), null, 'before it began');
  assert.equal(R.wallToVideo(1_900_000, REC), null, 'after the end');
  assert.equal(R.wallToVideo(1_050_000, { startedAt: 1_000_000 }), null, 'pauses unknown');
  assert.equal(R.wallToVideo(1_050_000, { startedAt: 1_000_000, pauses: [] }), 50);
  assert.equal(R.wallToVideo(1_050_000, null), null);
});

test('buildModel: clips, question pins and on-screen ranges, notes as pins or sections; the rest are unplaced with a reason, never guessed', () => {
  const m = R.buildModel(TL);
  const by = new Map(m.items.map((x) => [x.ref, x]));
  assert.deepEqual(m.items.filter((x) => x.kind === 'clip').map((x) => [x.label, x.start, x.end]), [['Clip 1', 60, 180], ['Clip 2', 100, 200], ['Clip 3', 300, 360]], 'numbered by start');
  const q1 = by.get('question:q1');
  assert.deepEqual(q1.marks, [{ start: 90, end: null, part: 'ask' }, { start: 120, end: 150, part: 'show' }, { start: 320, end: 600, part: 'show' }], 'an open end runs to the end of the recording');
  assert.equal(by.get('note:n1').end, 130); assert.equal(by.get('note:n2').end, null);
  assert.equal(by.get('note:n4').end, null, 'an end that is not after the start is a pin');
  assert.equal(by.get('note:n3').placed, false); assert.match(by.get('note:n3').why, /nothing was recording/);
  assert.equal(by.get('question:q2').placed, false); assert.match(by.get('question:q2').why, /before the recording began/);
  // q3 is not in the Mac's facts, but the pauses are known, so its wall time is placed: 1_300_000 is 300 s in, less the 30 s pause
  assert.equal(by.get('question:q3').start, 270);
  assert.deepEqual(m.unplaced.map((x) => x.id), ['q2', 'n3'], 'unplaced in the order they happened');
  assert.equal(m.duration, 600);
});

test('buildModel: without recording facts questions cannot be placed, and notes with a take still can', () => {
  const m = R.buildModel({ session: { started: 0, ended: 1e6 }, notes: [{ id: 'n', at: 5, take: 30, text: 'x' }], questions: [{ id: 'q', at: 6, text: 'y' }] });
  assert.equal(m.placed.length, 1); assert.match(m.unplaced[0].why, /without the recording/);
  assert.equal(R.buildModel({}).duration, 60);
  // the real video's length wins, and marks past it are unplaced
  const short = R.buildModel(TL, { duration: 200 });
  assert.equal(short.duration, 200);
  assert.equal(short.items.find((x) => x.id === 'c2').placed, false);
  assert.match(short.items.find((x) => x.id === 'c2').why, /past the end/);
  assert.equal(short.items.find((x) => x.id === 'c1').end, 180);
  assert.equal(R.buildModel(TL, { duration: 150 }).items.find((x) => x.id === 'c1').end, 150, 'a range is cut at the end of the video');
});

test('relations: a question in a clip, a clip in a note section, partly overlapping clips, what a range holds', () => {
  const m = R.buildModel(TL);
  const rel = m.relations;
  assert.ok(rel.get('question:q1').in.includes('clip:c1'), 'the pin at 90 and the on-screen 120 to 150 are inside clip 1 (60 to 180)');
  assert.ok(rel.get('clip:c1').has.includes('question:q1'));
  assert.ok(rel.get('note:n2').in.includes('note:n1') && rel.get('note:n2').in.includes('clip:c1'), 'a pin at 70 is in the 50 to 130 section and in clip 1');
  assert.ok(rel.get('clip:c1').overlaps.includes('clip:c3') && rel.get('clip:c3').overlaps.includes('clip:c1'), 'clips 60 to 180 and 100 to 200 only partly overlap');
  assert.ok(!rel.get('clip:c1').has.includes('clip:c3'));
  assert.ok(rel.get('question:q1').in.includes('clip:c2') === false, 'the 320 to 600 showing is not inside the clip 300 to 360');
  assert.ok(rel.get('clip:c2').overlaps.includes('question:q1'), 'but they overlap');
  const chips = R.relationChips('question:q1', rel, new Map(m.items.map((x) => [x.ref, x])));
  assert.ok(chips.in.some((c) => c.text === 'In clip 1') && chips.in.some((c) => /During feedback/.test(c.text)));
  const holds = R.relationChips('clip:c1', rel, new Map(m.items.map((x) => [x.ref, x])));
  assert.match(holds.has[0].text, /^Holds 1 question, 3 notes?$|^Holds .*question/);
  assert.deepEqual(R.relationChips('nope', rel, new Map()), { in: [], has: [], overlaps: [] });
});

test('timeline list: questions now seek when the recording knows where they were; notes carry their end', () => {
  const t = R.timeline(TL);
  const q1 = t.find((x) => x.id === 'q1'), q2 = t.find((x) => x.id === 'q2'), n1 = t.find((x) => x.id === 'n1');
  assert.equal(q1.seek, 90); assert.equal(q2.seek, null); assert.match(q2.why, /before the recording/);
  assert.equal(n1.seek, 50); assert.equal(n1.end, 130);
});

test('packRows: overlapping marks stack into rows, touching ones share, a pin takes its width', () => {
  const marks = [{ ref: 'a', start: 0, end: 10 }, { ref: 'b', start: 5, end: 15 }, { ref: 'c', start: 10, end: 20 }, { ref: 'd', start: 6, end: null }, { ref: 'e', start: 6.5, end: null }];
  const p = R.packRows(marks, 2);
  assert.equal(p.at.get('a|0'), 0); assert.equal(p.at.get('b|5'), 1); assert.equal(p.at.get('c|10'), 0, 'starts where a ends');
  assert.equal(p.at.get('d|6'), 2); assert.equal(p.at.get('e|6.5'), 3, 'two pins closer than a pin width do not cover each other');
  assert.equal(p.rows, 4);
  assert.equal(R.packRows([], 1).rows, 1);
  assert.equal(R.packRows([{ ref: 'a', start: 1, end: null }, { ref: 'b', start: 10, end: null }], 2).rows, 1);
});

test('laneMarks hides a lane; heat bins reactions by take second and counts the unplaceable apart', () => {
  const m = R.buildModel(TL);
  assert.ok(R.laneMarks(m, ['clips']).every((x) => x.lane !== 'clips'));
  assert.equal(R.laneMarks(m, []).filter((x) => x.ref === 'question:q1').length, 3);
  const h = R.heat([{ take: 5, n: 3 }, { take: 55, n: 9 }, { take: null, n: 4 }, { take: 9999, n: 1 }], 100, 10);
  assert.equal(h.bins.length, 10); assert.equal(h.bins[0].n, 3); assert.equal(h.bins[5].n, 9); assert.equal(h.bins[5].h, 1); assert.equal(h.unplaced, 5);
  assert.equal(R.heat([], 50).top, 0);
});

test('stepping, the active ranges and the section a range plays', () => {
  assert.equal(R.stepTo([10, 30, 30, 60], 10, 1), 30); assert.equal(R.stepTo([10, 30, 60], 60, 1), null);
  assert.equal(R.stepTo([10, 30, 60], 30.2, -1), 10, 'the one you stand on is skipped'); assert.equal(R.stepTo([10, 30], 5, -1), null);
  const m = R.buildModel(TL);
  assert.deepEqual(R.activeAt(m, 125).sort(), ['clip:c1', 'clip:c3', 'note:n1', 'question:q1']);
  assert.deepEqual(R.activeAt(m, 5), []);
  assert.deepEqual(R.sectionOf(m.items.find((x) => x.id === 'c1')), { start: 60, end: 180 });
  assert.equal(R.sectionOf(m.items.find((x) => x.id === 'n2')), null);
  assert.equal(R.sectionOf(m.items.find((x) => x.id === 'n3')), null);
  assert.equal(R.spanLabel(65, 130), '1:05 to 2:10'); assert.equal(R.spanLabel(65, null), '1:05');
});

test('zoom and the ruler: fit, zoom keeps the point under the cursor, never past the ends or below 10 s; ticks are round', () => {
  assert.deepEqual(R.fitView(600), { start: 0, end: 600 });
  const z = R.zoomView({ start: 0, end: 600 }, 600, 4, 300);
  assert.deepEqual(z, { start: 225, end: 375 });
  assert.deepEqual(R.zoomView({ start: 0, end: 600 }, 600, 4, 0), { start: 0, end: 150 });
  assert.deepEqual(R.zoomView({ start: 0, end: 600 }, 600, 4, 600), { start: 450, end: 600 });
  assert.equal(R.zoomView({ start: 0, end: 20 }, 600, 100, 10).end - R.zoomView({ start: 0, end: 20 }, 600, 100, 10).start, 10, 'no closer than 10 s');
  assert.deepEqual(R.zoomView({ start: 100, end: 200 }, 600, 0.001, 150), { start: 0, end: 600 }, 'zooming out stops at fit');
  assert.deepEqual(R.panView({ start: 450, end: 600 }, 600, 999), { start: 450, end: 600 }); assert.deepEqual(R.panView({ start: 10, end: 60 }, 600, -999), { start: 0, end: 50 });
  assert.deepEqual(R.revealIn({ start: 0, end: 100 }, 600, 50), { start: 0, end: 100 }); assert.ok(R.revealIn({ start: 0, end: 100 }, 600, 300).end >= 300);
  assert.equal(R.timeAt(0.5, { start: 100, end: 200 }), 150); assert.equal(R.timeAt(2, { start: 100, end: 200 }), 200); assert.equal(R.fracOf(150, { start: 100, end: 200 }), 0.5);
  const t = R.rulerTicks({ start: 0, end: 600 }); assert.equal(t.step, 120); assert.deepEqual(t.ticks.map((x) => x.label), ['0:00', '2:00', '4:00', '6:00', '8:00', '10:00']);
  assert.equal(R.rulerTicks({ start: 3590, end: 3650 }).ticks[0].t % R.rulerTicks({ start: 3590, end: 3650 }).step, 0);
});

test('connections: status words, own-app progress and the patch from a form', () => {
  const R = require('../../short-link/site/app/rules.js');
  assert.deepEqual(R.connectionStatus({ id: 'workdrive', connected: true }), { tone: 'on', text: 'Connected' });
  assert.equal(R.connectionStatus({ id: 'workdrive', connected: false, configured: false }).text, 'Not set up on the server');
  assert.equal(R.connectionStatus({ id: 'zoom', ownApp: { set: false } }).text, 'Coming soon');
  assert.equal(R.connectionStatus({ id: 'youtube', ownApp: { set: true } }).tone, 'on');
  assert.deepEqual(R.connectionStatus({ id: 'youtube', channelCount: 1 }), { tone: 'on', text: 'Connected' });
  assert.equal(R.connectionStatus({ id: 'youtube', channelCount: 0 }).text, 'Not connected');
  assert.equal(R.ownAppProgress({ fields: { a: { set: true }, b: { set: false }, c: { set: true } } }), '2 of 3 saved');
  assert.equal(R.ownAppProgress({ fields: { a: { set: false } } }), '');
  assert.deepEqual(R.ownAppPatch({ a: ' x ', b: '  ', c: 5 }, ['d']), { a: 'x', d: '' });
});
test('cloud state: the web only draws the server’s state; In the cloud means ready, nothing else', () => {
  const c = (o) => R.cloudState({ cloud: o });
  assert.equal(c({ ready: true, state: 'ready' }).label, 'In the cloud');
  assert.equal(c({ ready: false, state: 'uploading', percent: 42 }).label, 'Uploading 42%');
  assert.equal(c({ ready: false, state: 'canceled' }).label, 'Upload cancelled');
  assert.equal(c({ ready: false, state: 'failed' }).label, 'Upload didn’t finish');
  assert.equal(c({ ready: false, state: 'stale' }).label, 'Upload didn’t finish');
  assert.equal(c({ ready: false, state: 'stale' }).hint, 'Open the Mac app to try again.');
  assert.equal(c({ ready: false, state: 'pending' }).ready, false);
  // an update on a ready copy: still in the cloud, with a note; the previous version stays live
  const upd = c({ ready: true, state: 'uploading', percent: 7 });
  assert.deepEqual([upd.label, upd.note, upd.ready], ['In the cloud', 'Updating 7%', true]);
  assert.equal(c({ ready: true, state: 'canceled' }).note, 'Update cancelled');
  assert.equal(c({ ready: true, state: 'failed' }).note, 'Update didn’t finish');
  assert.equal(R.cloudState({}), null);
  // the old servers' answers (no state): ready:false is waiting, otherwise in the cloud
  assert.equal(c({ ready: false }).state, 'pending');
  assert.equal(c({ versions: 1 }).label, 'In the cloud');
  assert.equal(R.cloudInfo({ mine: true, cloud: { ready: false, state: 'canceled' } }).storedIn, 'Not in the cloud yet');
});
test('cloud filter and count include only ready copies; a first upload or a canceled one is not "In the cloud"', () => {
  const L = [
    { id: '1', mine: true, started: 3, cloud: { ready: true, state: 'ready' } },
    { id: '2', mine: true, started: 2, cloud: { ready: false, state: 'uploading', percent: 10 } },
    { id: '3', mine: true, started: 1, cloud: { ready: false, state: 'canceled' } },
    { id: '4', mine: true, started: 0, cloud: { ready: true, state: 'canceled' } },
  ];
  assert.deepEqual(R.view(L, { cloud: true }).map((s) => s.id), ['1', '4']);
  assert.equal(R.counts(L).cloud, 2);
  assert.equal(R.videoSource({ youtubeId: '', cloud: { ready: false, state: 'uploading' } }), 'none');
});
test('thumbnails: YouTube first, then the cloud poster when ready; odd addresses are never used', () => {
  const poster = '/api/library/sessions/12/thumb?t=abc.def_-';
  assert.deepEqual(R.thumbSources({ youtubeId: 'M7lc1UVf-VE', cloud: { ready: true, state: 'ready', thumb: poster } }), ['https://i.ytimg.com/vi/M7lc1UVf-VE/mqdefault.jpg', poster]);
  assert.deepEqual(R.thumbSources({ youtubeId: '', cloud: { ready: true, state: 'ready', thumb: poster } }), [poster]);
  assert.deepEqual(R.thumbSources({ youtubeId: '', cloud: { ready: false, state: 'uploading', thumb: poster } }), [], 'no picture of a copy that is not there');
  for (const bad of ['https://evil.example/x.jpg', '//evil.example/x', 'javascript:alert(1)', '/api/library/sessions/12/thumb?t=a b']) assert.deepEqual(R.thumbSources({ cloud: { ready: true, thumb: bad } }), [], bad);
  assert.deepEqual(R.thumbSources({ cloud: { ready: true, thumb: '/app/demo-thumbs/studio.svg' } }), ['/app/demo-thumbs/studio.svg']);
  assert.deepEqual(R.thumbSources({}), []);
});

// ---- W151 to W155: the action area, the platform, the no-app flow
const ready = (extra) => ({ id: '7', owner: { name: 'Ada' }, mine: true, cloud: { ready: true, state: 'ready', key: 'k', folderId: 'ABC123def456', dc: 'eu' }, hasPackage: true, you: { role: 'owner' }, ...extra });
const ids = (r) => r.actions.map((a) => a.id);

test('who sees which action, by role (W151)', () => {
  const owner = R.sessionActions(ready(), true);
  assert.deepEqual(ids(owner), ['share', 'edit', 'workdrive'], 'owner: Share, Edit in Greenroom, Open in WorkDrive, in that order');
  assert.equal(owner.actions[1].label, 'Edit in Greenroom'); assert.equal(owner.actions[1].href, 'greenroom://session?id=7');
  assert.equal(owner.actions[2].href, 'https://workdrive.zoho.eu/folder/ABC123def456');
  assert.equal(owner.askEdit, '');
  const editor = R.sessionActions(ready({ mine: false, you: { role: 'editor' }, cloud: { ready: true, state: 'ready', key: '', folderId: '', dc: '' } }), true);
  assert.deepEqual(ids(editor), ['share', 'edit'], 'Can edit, WorkDrive state unknown: Share and Edit');
  const folder = { ready: true, state: 'ready', key: '', folderId: 'ABC123def456', dc: 'eu' };
  const ed = (wd) => R.sessionActions(ready({ mine: false, you: { role: 'editor' }, cloud: folder }), true, wd);
  assert.deepEqual(ids(ed(true)), ['share', 'edit', 'workdrive'], 'Can edit with WorkDrive connected: the shared folder opens too (W156)');
  assert.deepEqual(ids(ed(false)), ['share', 'connect'], 'Can edit without WorkDrive: Connect WorkDrive to edit, no edit, no folder');
  assert.equal(ed(false).actions[1].label, 'Connect WorkDrive to edit'); assert.equal(ed(false).actions[1].href, '/app/account/#connections');
  const vw = R.sessionActions(ready({ mine: false, you: { role: 'invited' }, cloud: folder }), false, true);
  assert.deepEqual(ids(vw), [], 'Can view never sees WorkDrive, connected or not');
  assert.deepEqual(ids(R.sessionActions(ready({ you: { role: 'owner' } }), true, false)), ['share', 'edit', 'workdrive'], 'the owner is never asked to connect here');
  const viewer = R.sessionActions(ready({ mine: false, you: { role: 'invited' }, cloud: { ready: true, state: 'ready', key: '', folderId: '', dc: '' } }), false);
  assert.deepEqual(ids(viewer), [], 'Can view: no buttons');
  assert.equal(viewer.askEdit, 'Ask Ada for edit access to edit this in Greenroom.');
  const crew = R.sessionActions(ready({ mine: false, you: { role: 'crew' } }), false);
  assert.deepEqual(ids(crew), [], 'a moderator is a viewer');
  // not in the cloud yet: nothing to open in Greenroom, no WorkDrive link, no hint
  const pending = R.sessionActions(ready({ cloud: { ready: false, state: 'uploading', folderId: 'ABC123def456', dc: 'eu' } }), true);
  assert.deepEqual(ids(pending), ['share']);
  assert.equal(R.sessionActions(ready({ you: { role: 'invited' }, cloud: undefined, hasPackage: false }), false).askEdit, '', 'a session with no cloud copy has nothing to ask about');
  // no folder id or an unknown data centre: no WorkDrive button rather than a wrong link
  assert.deepEqual(ids(R.sessionActions(ready({ cloud: { ready: true, state: 'ready', folderId: '', dc: 'eu' } }), true)), ['share', 'edit']);
  assert.deepEqual(ids(R.sessionActions(ready({ cloud: { ready: true, state: 'ready', folderId: 'ABC123def456', dc: 'mars' } }), true)), ['share', 'edit']);
  assert.equal(R.workdriveFolderUrl('US', 'ABC123def456'), 'https://workdrive.zoho.com/folder/ABC123def456');
  assert.equal(R.workdriveFolderUrl('us', '../evil'), '', 'the id is checked, never pasted raw');
});

test('which device the page is on, and what Edit does there (W153)', () => {
  const MAC = 'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Safari/605.1.15';
  assert.equal(R.platformOf(MAC, 0), 'mac');
  assert.equal(R.platformOf(MAC, 5), 'ios', 'an iPad reports a Mac but has touch');
  assert.equal(R.platformOf('Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15', 5), 'ios');
  assert.equal(R.platformOf('Mozilla/5.0 (Linux; Android 14; Pixel 8) AppleWebKit/537.36 Chrome/120 Mobile Safari/537.36', 5), 'android');
  assert.equal(R.platformOf('Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 Chrome/120 Safari/537.36', 0), 'windows');
  assert.equal(R.platformOf('Mozilla/5.0 (X11; Linux x86_64) Gecko/20100101 Firefox/120.0', 0), 'linux');
  assert.equal(R.platformOf('', 0), 'other');
  assert.deepEqual(['mac', 'ios', 'android', 'windows', 'linux', 'other'].map(R.editRoute), ['try-app', 'needs-mac', 'needs-mac', 'needs-mac', 'needs-mac', 'needs-mac']);
});

test('did the app take over after the link was opened (W154)', () => {
  assert.equal(R.appTookOver({ hidden: false, blurred: false }), false, 'still here and focused: no app');
  assert.equal(R.appTookOver({ hidden: true, blurred: false }), true);
  assert.equal(R.appTookOver({ hidden: false, blurred: true }), true);
  assert.equal(R.appTookOver(null), false);
  assert.ok(R.APP_WAIT_MS >= 1500 && R.APP_WAIT_MS <= 2000);
  assert.deepEqual(R.installSteps('ada@x.org'), ['Install Greenroom and open it.', 'Sign in with ada@x.org.', 'This session is waiting under Shared with you. It also opens by itself.']);
  assert.match(R.installSteps('')[1], /same account/);
});

test('the Download button points at the newest DMG, else the Releases page (W154)', () => {
  const url = (v) => 'https://github.com/Sibhimanyu/greenroom/releases/download/v' + v + '/Greenroom-' + v + '.dmg';
  const rel = [
    { draft: true, assets: [{ name: 'Greenroom-9.dmg', browser_download_url: url('9.0.0') }] },
    { prerelease: true, assets: [{ name: 'Greenroom-8.dmg', browser_download_url: url('8.0.0') }] },
    { assets: [{ name: 'Greenroom-2.zip', browser_download_url: 'https://github.com/Sibhimanyu/greenroom/releases/download/v2/Greenroom-2.zip' }] },
    { assets: [{ name: 'Greenroom-1.2.dmg', browser_download_url: url('1.2.0') }] },
  ];
  assert.equal(R.pickDownload(rel), url('1.2.0'));
  assert.equal(R.pickDownload([{ assets: [{ name: 'x.dmg', browser_download_url: 'https://evil.example/x.dmg' }] }]), R.RELEASES_LATEST, 'only GitHub downloads of this repo');
  assert.equal(R.pickDownload(null), R.RELEASES_LATEST);
  assert.equal(R.RELEASES_LATEST, 'https://github.com/Sibhimanyu/greenroom/releases/latest');
});

// ---- renders and which video plays (W169, W170)
const NOW19 = new Date(2026, 11, 19, 17, 0).getTime();
const at19 = (d, h, m) => new Date(2026, 11, d, h, m).getTime();
test('the render label: "Meera\'s render · <time>", with the day when it is not today', () => {
  assert.equal(R.renderLabel({ by: 'Meera Iyer', at: at19(19, 16, 12) }, NOW19), 'Meera’s render · ' + hm(at19(19, 16, 12)));
  assert.equal(R.renderLabel({ by: 'Meera Iyer', at: at19(18, 9, 3) }, NOW19), 'Meera’s render · Yesterday, ' + hm(at19(18, 9, 3)));
  assert.equal(R.renderLabel({ by: '', at: at19(19, 9, 3) }, NOW19), 'Someone’s render · ' + hm(at19(19, 9, 3)));
});
test('canChoosePlay: owner and editors, never a viewer', () => {
  assert.equal(R.canChoosePlay({ you: { role: 'owner' } }), true);
  assert.equal(R.canChoosePlay({ you: { role: 'editor' } }), true);
  for (const role of ['invited', 'crew']) assert.equal(R.canChoosePlay({ you: { role } }), false, role);
  assert.equal(R.canChoosePlay(null), false);
});
test('renderRows: newest first, what is playing says so, only ready ones can be used, unfinished ones say why', () => {
  const rs = [
    { id: '1', source: 'render:1', name: 'one.mp4', by: 'Ada', at: at19(19, 10, 0), size: 5200000, lengthSeconds: 252, state: 'ready', percent: 100 },
    { id: '2', source: 'render:2', name: 'two.mp4', by: 'Meera', at: at19(19, 16, 12), size: 812000000, lengthSeconds: 0, state: 'ready', percent: 100 },
    { id: '3', source: 'render:3', name: 'three.mp4', by: 'Meera', at: at19(19, 16, 50), size: 100, lengthSeconds: 0, state: 'uploading', percent: 42, mine: true },
    { id: '4', source: 'render:4', name: 'four.mp4', by: 'Meera', at: at19(19, 8, 0), size: 100, lengthSeconds: 0, state: 'failed', percent: 7 },
  ];
  const rows = R.renderRows(rs, { playing: 'render:2', canChoose: true, now: NOW19 });
  assert.deepEqual(rows.map((r) => r.id), ['3', '2', '1', '4']);
  assert.deepEqual(rows.map((r) => [r.inUse, r.canUse]), [[false, false], [true, false], [false, true], [false, false]]);
  assert.deepEqual(rows.map((r) => r.status), ['Sending 42%', '', '', 'Did not finish']);
  assert.equal(rows[1].meta, 'Meera · Today, ' + hm(at19(19, 16, 12)) + ' · 812 MB');
  assert.equal(rows[2].meta, 'Ada · Today, ' + hm(at19(19, 10, 0)) + ' · 5.2 MB · 4:12');
  assert.equal(R.renderRows(rs, { playing: '', canChoose: false, now: NOW19 }).some((r) => r.canUse), false, 'a viewer gets no button');
  assert.deepEqual(R.renderRows(undefined), []);
});
test('videoChoices: ready renders, then the owner export, then the recording; only what exists; the default is marked', () => {
  const rs = [{ id: '1', source: 'render:1', by: 'Meera Iyer', at: at19(19, 16, 12), size: 812000000, lengthSeconds: 252, state: 'ready' }, { id: '2', source: 'render:2', by: 'Ada', at: at19(19, 9, 0), state: 'uploading' }];
  const mine = R.videoChoices({ renders: rs, sources: { export: true, recording: true }, ownerName: 'Ada Lovelace', youAreOwner: true, selected: 'render:1', now: NOW19 });
  assert.deepEqual(mine.map((c) => [c.source, c.label, c.selected]), [['render:1', 'Meera’s render · ' + hm(at19(19, 16, 12)), true], ['export', 'Your export', false], ['recording', 'The recording', false]]);
  assert.equal(mine[0].hint, '812 MB · 4:12');
  const theirs = R.videoChoices({ renders: [], sources: { export: true, recording: false }, ownerName: 'Ada Lovelace', youAreOwner: false, selected: 'export', now: NOW19 });
  assert.deepEqual(theirs.map((c) => [c.source, c.label, c.selected]), [['export', 'Ada’s export', true]]);
  assert.deepEqual(R.videoChoices({}), []);
  assert.equal(R.videoSourceToSend('render:1', 'render:1'), '', 'the default is not sent');
  assert.equal(R.videoSourceToSend('export', 'render:1'), 'export');
  assert.equal(R.videoSourceToSend('', 'export'), '');
});

test('L11 Live now: owner sessions in progress and the ones the person is crew on; ended, unexpected and view-only ones are not', () => {
  const mk = (o) => ({ id: '1', title: 't', started: NOW - 3600000, ended: 0, mine: true, role: 'owner', ...o });
  const list = [
    mk({ id: 'a', open: true, canConsole: true, started: NOW - 600000 }),
    mk({ id: 'b', open: true, started: NOW - 60000 }),                                              // owner, no room: live, no console
    mk({ id: 'c', open: true, mine: false, role: 'crew', started: NOW - 1200000 }),                 // on the crew list
    mk({ id: 'd', open: true, mine: false, role: 'editor' }),                                       // can edit: not a Live card
    mk({ id: 'e', endedUnexpectedly: true }),
    mk({ id: 'f', ended: NOW - 1000 }),
  ];
  assert.deepEqual(R.liveNow(list).map((s) => s.id), ['b', 'a', 'c'], 'newest first');
  assert.equal(R.isLive(list[4]), false);
  assert.deepEqual(R.liveAction(list[0]), { kind: 'console', label: 'Open console', href: '/cohost/#console=a' });
  assert.equal(R.liveAction(list[1]), null, 'no room: nothing to open');
  assert.deepEqual(R.liveAction(list[2]), { kind: 'join', label: 'Join as crew', href: '/cohost/' }, 'crew go through the normal flow: no code in the link');
  assert.equal(R.liveAction(list[5]), null);
  assert.equal(R.liveFor(list[0], NOW), 'Running for 10 min');
  assert.equal(R.liveFor(mk({ started: NOW - 20000 }), NOW), 'Just started');
  assert.equal(R.liveWhere(list[1]), 'Recording on your Mac');
});

// ---- Sections (docs/specs/sections.md)
const SECS = [
  { id: 's1', name: 'Opening', takeNo: 1, startMs: 0, endMs: 20000, source: 'auto' },
  { id: 's2', name: 'Asha’s talk', takeNo: 1, startMs: 20000, endMs: 52000, assignee: { email: 'asha@x.org', name: 'Asha' }, source: 'auto' },
  { id: 's3', name: 'Ben’s talk', takeNo: 1, startMs: 52000, endMs: null, source: 'manual' },
];
const SDETAIL = {
  session: { started: 0, ended: 90000 }, sections: SECS,
  recording: { startedAt: 1000, length: 90, pauses: [], clips: [{ id: 'c1', start: 8, end: 30 }], questions: [{ id: 'q1', asked: 30, shows: [[55, 70]], answered: null }] },
  questions: [{ id: 'q1', text: 'Why?', name: 'Sam', votes: 1, status: 'new', at: 31000 }],
  notes: [{ id: 'n1', by: 'Meera', text: 'Good', take: 25, at: 26000 }, { id: 'n2', by: 'Meera', text: 'Later', take: 60, at: 61000 }],
};

test('the sections lane comes first and the model carries the sections as ranges, outside the relations', () => {
  assert.equal(R.LANES[0].id, 'sections');
  const m = R.buildModel(SDETAIL, {});
  const secs = m.items.filter((x) => x.kind === 'section');
  assert.deepEqual(secs.map((x) => [x.id, x.start, x.end]), [['s1', 0, 20], ['s2', 20, 52], ['s3', 52, 90]], 'an open end runs to the length');
  assert.equal(R.laneMarks(m, []).filter((x) => x.lane === 'sections').length, 3);
  assert.ok(R.laneMarks(m, ['sections']).every((x) => x.lane !== 'sections'));
  assert.ok(!m.relations.get('note:n1').in.some((r) => r.startsWith('section:')), 'a section does not hold things in the chips');
  assert.equal(R.buildModel({ ...SDETAIL, sections: undefined }, {}).items.filter((x) => x.kind === 'section').length, 0, 'an old session has no lane (SC22)');
});

test('clipModel: a part viewer’s timeline is one section, shifted to zero, marks outside dropped, a range cut at the edge', () => {
  const span = R.partSpan(R.sectionList(SDETAIL)[1], { clipStartMs: 18800, startMs: 20000, endMs: 52000 });
  assert.equal(span.len, 32); assert.ok(Math.abs(span.lead - 1.2) < 1e-9);
  const m = R.clipModel(SDETAIL, { ids: ['s2'] }, { id: 's2', startMs: 20000, endMs: 52000, lead: span.lead });
  assert.equal(m.duration, 32);
  assert.deepEqual(m.items.map((x) => x.ref).sort(), ['clip:c1', 'note:n1', 'question:q1', 'section:s2'], 'the other note is later; a clip that began before the section is kept from the section’s start');
  assert.deepEqual([m.items.find((x) => x.ref === 'clip:c1').start, m.items.find((x) => x.ref === 'clip:c1').end], [0, 10]);
  assert.equal(m.items.find((x) => x.ref === 'note:n1').start, 5);
  assert.equal(m.items.find((x) => x.ref === 'section:s2').start, 0);
  assert.equal(m.items.find((x) => x.ref === 'section:s2').end, 32);
  assert.deepEqual(R.clipBuckets([{ take: 19, n: 1 }, { take: 21, n: 2 }, { take: 60, n: 3 }, { take: null, n: 4 }], span), [{ take: 1, n: 2 }]);
});

test('part playback: the section’s clock maps to the file’s, clamps, and stops at the end', () => {
  const span = { startMs: 20000, endMs: 52000, lead: 1.2, len: 32 };
  assert.ok(Math.abs(R.partSeek(0, span) - 1.2) < 1e-9);
  assert.ok(Math.abs(R.partSeek(99, span) - 33.2) < 1e-9, 'clamped to the end');
  assert.equal(R.partSeek(-5, span), 1.2);
  assert.equal(R.partAtEnd(33.2, span), true); assert.equal(R.partAtEnd(30, span), false);
  assert.equal(R.partBefore(0.5, span), true); assert.equal(R.partBefore(1.2, span), false);
  assert.equal(R.inPart(25, span), true); assert.equal(R.inPart(52, span), false); assert.equal(R.inPart(null, span), false);
  assert.equal(R.partState(200, { url: 'u' }), 'ready'); assert.equal(R.partState(404, { code: 'clip_pending' }), 'pending');
  assert.equal(R.partState(403, { code: 'section_only' }), 'denied'); assert.equal(R.partState(500, {}), 'failed');
  assert.equal(R.partPending({ name: 'Asha’s talk', assignee: { name: 'Asha Rao' } }), 'Asha’s part is being prepared');
  assert.equal(R.partPending({ name: 'Opening' }), 'Opening is being prepared');
});

test('viewerScope and partChoices: none for the owner, part or whole for a scoped reader', () => {
  assert.equal(R.viewerScope(SDETAIL), null);
  assert.equal(R.viewerScope({ scope: { mode: 'whole' } }), null, 'mode whole is no limit');
  assert.deepEqual(R.viewerScope({ scope: { mode: 'sections', video: 'part', sections: ['s2'] } }), { mode: 'part', ids: ['s2'] });
  assert.deepEqual(R.viewerScope({ scope: { mode: 'sections', video: 'whole', sections: ['s2', 's3'] } }), { mode: 'whole', ids: ['s2', 's3'] });
  assert.equal(R.isPart({ scope: { mode: 'sections', video: 'part', sections: ['s1'] } }), true); assert.equal(R.isPart({ scope: { mode: 'sections', video: 'whole', sections: ['s1'] } }), false);
  assert.deepEqual(R.partChoices({ ...SDETAIL, scope: { mode: 'sections', video: 'part', sections: ['s3', 's2'] } }).map((x) => x.id), ['s2', 's3']);
});

test('sectionEditPlan: the owner and Can edit people edit; Can view and crew do not; sharing follows the server’s say', () => {
  assert.deepEqual(R.sectionEditPlan('owner', true), { canEdit: true, canAdd: true, canRename: true, canMove: true, canAssign: true, canRemove: true, canShare: true });
  assert.equal(R.sectionEditPlan('editor', false).canShare, false);
  for (const r of ['invited', 'crew', 'operator']) assert.equal(R.sectionEditPlan(r, true).canEdit, false);
});

test('sectionMoveCall: a start moves its own start; a shared end is the later section’s start; nothing under one second', () => {
  const list = R.sectionList(SDETAIL);
  assert.deepEqual(R.sectionMoveCall(list, 's2', 'start', 22.34, 90000), { action: 'move', id: 's2', startMs: 22340 });
  assert.deepEqual(R.sectionMoveCall(list, 's2', 'end', 55, 90000), { action: 'move', id: 's3', startMs: 55000 }, 'the shared edge belongs to the next one');
  assert.equal(R.sectionMoveCall(list, 's2', 'start', 20, 90000), null, 'unchanged');
  assert.deepEqual(R.sectionMoveCall(list, 's2', 'start', 60, 90000), { action: 'move', id: 's2', startMs: 51000 }, 'never past the end minus a second');
  assert.deepEqual(R.sectionMoveCall(list, 's2', 'start', 0.2, 90000), { action: 'move', id: 's2', startMs: 1000 }, 'not before the previous start plus a second');
  const gap = [{ id: 'a', takeNo: 1, startMs: 0, endMs: 10000 }, { id: 'b', takeNo: 1, startMs: 30000, endMs: null }];
  assert.deepEqual(R.sectionMoveCall(gap, 'a', 'end', 20, 90000), { action: 'move', id: 'a', endMs: 20000 }, 'a gap: its own end');
  assert.deepEqual(R.sectionMoveCall(gap, 'a', 'end', 50, 90000), { action: 'move', id: 'a', endMs: 30000 }, 'but not over the next');
  assert.deepEqual(R.sectionAddCall(list, 12.5, '', 1), { action: 'add', name: 'Section 4', startMs: 12500, takeNo: 1 });
  assert.equal(R.sectionAddCall(list, 1, '  Q&A   time ', 2).name, 'Q&A time');
});

test('share scope: the line, the body, the error, and only Can view takes one', () => {
  const p = { email: 'a@x.org', role: 'invited', scope: { mode: 'sections', sections: ['s2'], video: 'part' } };
  assert.equal(R.scopeLine(p, R.sectionList(SDETAIL)), 'Shared: Asha’s talk · only their part');
  assert.equal(R.scopeLine({ scope: { sections: ['s1', 's2'], video: 'whole' } }, R.sectionList(SDETAIL)), 'Shared: Opening, Asha’s talk · whole video, their feedback');
  assert.equal(R.scopeLine({ scope: { sections: ['s1', 's2', 's3'], video: 'part' } }, R.sectionList(SDETAIL)), 'Shared: 3 sections · only their part');
  assert.equal(R.scopeLine({ email: 'b@x.org' }, []), '', 'an old row is a whole share');
  assert.equal(R.scopeLine({ scope: { mode: 'whole' } }, []), '');
  const d = { mode: 'sections', ids: ['s2'], video: 'whole' };
  assert.deepEqual(R.scopeBody(d, 'view'), { mode: 'sections', sections: ['s2'], video: 'whole' });
  assert.deepEqual(R.scopeBody({ mode: 'whole', ids: [], video: 'part' }, 'view', true), { mode: 'whole' }, 'widening an existing person says so');
  assert.equal(R.clipLine({ state: 'uploading', percent: 40 }), 'Part clip: preparing (40%)'); assert.equal(R.clipLine({ state: 'ready', stale: true }), 'Part clip: out of date, a new one is needed'); assert.equal(R.clipLine({ state: 'none' }), '');
  assert.equal(R.scopeBody(d, 'edit'), null); assert.equal(R.scopeBody({ mode: 'whole', ids: [], video: 'part' }, 'view'), null);
  assert.equal(R.scopeError({ mode: 'sections', ids: [], video: 'part' }, 'view'), 'Pick at least one section.');
  assert.equal(R.scopeError({ mode: 'sections', ids: [], video: 'part' }, 'edit'), '');
  assert.deepEqual(R.scopeToggle(d, 's3').ids, ['s2', 's3']); assert.deepEqual(R.scopeToggle(d, 's2').ids, []);
  assert.deepEqual(R.scopeDraft(null), { mode: 'whole', ids: [], video: 'part' });
});

test('one-session: the state words come from the server, the mode tag says Stage or Meeting · Zoom', () => {
  assert.equal(R.stateWord({ state: 'live', stateWord: 'Live now', open: true }), 'Live now');
  assert.equal(R.stateWord({ state: 'scheduled', stateWord: '' }), 'Scheduled');
  // lists show a chip only for the exceptions: their headings already say Upcoming, Past and Live now
  for (const s of [{ state: 'scheduled' }, { state: 'ended', stateWord: 'Ended' }, { state: 'live', stateWord: 'Live now' }]) assert.equal(R.chipWord(s), '');
  for (const w of ['Cancelled', 'Missed', 'Ended unexpectedly', 'Not ended']) assert.equal(R.chipWord({ state: 'x', stateWord: w }), w);
  assert.equal(R.chipWord({ state: 'ended', stateWord: 'Ended', recorded: false }), 'Not recorded');
  // an unscheduled session is under Live now only, never Upcoming
  const items = [{ id: 'j1', session: '9', relation: 'invited', state: 'live', unscheduled: true }, { id: 'j2', session: '10', relation: 'invited', state: 'ended', unscheduled: true }, { id: '11', state: 'scheduled' }];
  assert.deepEqual(R.splitUpcoming(items, []).live.map((i) => i.id), ['j1']);
  assert.deepEqual(R.splitUpcoming(items, []).upcoming.map((i) => i.id), ['11']);
  for (const w of ['Ended', 'Cancelled', 'Missed', 'Ended unexpectedly', 'Not ended']) assert.equal(R.stateWord({ state: 'x', stateWord: w }), w);
  assert.equal(R.stateWord({ state: 'ended', stateWord: 'Ended', recorded: false }), 'Not recorded');
  assert.equal(R.stateWord({ state: 'live', stateWord: 'Live now', recorded: false, open: true }), 'Live now');
  assert.deepEqual([{ state: 'live' }, { state: 'scheduled' }, { state: 'missed' }, { state: 'cancelled' }, { state: 'ended' }].map(R.stateTone), ['live', 'plain', 'warn', 'quiet', 'quiet']);
  assert.deepEqual(['stage', 'meeting', 'record', undefined].map(R.modeTag), ['Stage', 'Meeting · Zoom', 'Recording', 'Stage']);
  assert.equal(R.hasCrew({ mode: 'meeting' }), false);
  assert.equal(R.hasCrew({ mode: 'stage' }), true);
});

test('crew invites: invite lines, what a scheduled session allows, and Live now, Upcoming and Past', () => {
  assert.deepEqual(R.inviteLine({ state: 'joined', mail: 'sent' }), { label: 'Joined', tone: 'ok', copy: false });
  assert.deepEqual(R.inviteLine({ state: 'pending', mail: 'sent' }), { label: 'Sent', tone: 'plain', copy: false });
  assert.deepEqual(R.inviteLine({ state: 'pending', mail: 'not_set_up' }), { label: 'Email not set up', tone: 'warn', copy: true });
  assert.equal(R.inviteLine({ state: 'pending', mail: 'failed' }).copy, true);
  assert.equal(R.inviteLine({ state: 'expired', mail: 'sent' }).label, 'Expired');
  assert.equal(R.inviteLine({ state: 'missed', mail: 'sent' }).label, 'Didn’t join');
  assert.equal(R.inviteLine({ state: 'cancelled', mail: 'sent' }).label, 'Cancelled');
  assert.deepEqual(R.scheduledActions({ state: 'scheduled' }, 'owner'), { edit: true, cancel: true });
  assert.deepEqual(R.scheduledActions({ state: 'scheduled' }, 'crew'), { edit: false, cancel: false }, 'the host does not edit or cancel');
  for (const state of ['live', 'ended', 'cancelled', 'missed']) assert.deepEqual(R.scheduledActions({ state }, 'owner'), { edit: false, cancel: false }, state);
  assert.deepEqual(['scheduled', 'cancelled', 'missed', 'live', 'ended'].map((state) => R.isPlanOnly({ state, started: 0 })), [true, true, true, false, false]);
  const items = [{ kind: 'session', id: '1', state: 'live' }, { kind: 'session', id: '9', session: '2', state: 'live', relation: 'invited' }, { kind: 'session', id: '3', state: 'scheduled' }, { kind: 'zoom', id: 'zoom-1' }];
  const split = R.splitUpcoming(items, [{ id: '1' }]);
  assert.deepEqual(split.live.map((i) => i.id), ['9'], 'a live one the library already shows is not shown twice');
  assert.deepEqual(split.upcoming.map((i) => i.id), ['3', 'zoom-1']);
  const rows = [
    { id: 'a', mine: true, state: 'ended', started: 50, ended: 60 }, { id: 'b', mine: true, state: 'scheduled', started: 0, plannedAt: 90 },
    { id: 'c', mine: true, state: 'live', started: 80, open: true }, { id: 'd', mine: true, state: 'cancelled', started: 0, plannedAt: 70 },
    { id: 'e', mine: true, state: 'missed', started: 0, plannedAt: 40 },
  ];
  assert.deepEqual(R.past(rows, { view: 'mine' }).map((s) => s.id), ['d', 'a', 'e'], 'scheduled is in Upcoming, live in Live now');
  assert.deepEqual(R.view(rows, { view: 'mine' }).map((s) => s.id), ['c', 'd', 'a', 'e'], 'no list of what happened shows a scheduled one');
});

test('crew invites: the date box round-trips in local time', () => {
  const ms = at(2026, 12, 21, 14, 5);
  assert.equal(R.toLocalInput(ms), '2026-12-21T14:05');
  assert.equal(R.fromLocalInput('2026-12-21T14:05'), ms);
  assert.equal(R.fromLocalInput(''), null);
  assert.equal(R.fromLocalInput('tomorrow'), null);
});

test('crew invites: the host line and Not opened yet / Opened', () => {
  assert.equal(R.hostLine({ host: { email: 'meera@zoho.com', name: 'Meera' } }), 'Host: Meera');
  assert.equal(R.hostLine({ host: { email: 'meera@zoho.com', name: '' } }), 'Host: meera');
  assert.equal(R.hostLine({ host: null }), '');
  const h = { host: { email: 'm@z.com' }, state: 'scheduled' };
  assert.equal(R.hostSeenLine(h, 1e8), 'Not opened yet');
  assert.equal(R.hostSeenLine({ ...h, hostSeenAt: 1e8 - 5 * 60000 }, 1e8), 'Opened 5 min ago');
  assert.equal(R.hostSeenLine({ ...h, hostSeenAt: 1e8 - 30 * 1000 }, 1e8), 'Opened just now');
  assert.equal(R.hostSeenLine({ ...h, hostSeenAt: 1e8 - 2 * 3600000 }, 1e8), 'Opened 2 hours ago');
  assert.equal(R.hostSeenLine({ host: null, state: 'scheduled' }, 1), '');
  assert.equal(R.hostSeenLine({ ...h, hostingFor: true }, 1), '', 'the host does not see it about themselves');
  assert.equal(R.hostSeenLine({ ...h, state: 'ended' }, 1), '');
  assert.equal(R.hostLine({}), '');
  assert.equal(R.hostSeenLine({ ...h, state: 'live', hostSeenAt: 1e8 }, 1e8), 'Opened just now');
});

test('I12 the words for an invite that left from the inviter, or could not (needs_mail offers the Allow action)', () => {
  assert.deepEqual(R.inviteLine({ state: 'pending', mail: 'needs_mail' }), { label: 'Email not sent', tone: 'warn', copy: true });
  assert.equal(R.MAIL_ALLOW_PATH, '/api/workdrive/connect?mail=1');
  assert.deepEqual(R.mailResult({ email: 'm@z.com', mail: 'sent', mailFrom: 'ada@x.org' }, true), { text: 'Sent from ada@x.org to m@z.com.', allow: false });
  assert.deepEqual(R.mailResult({ email: 'm@z.com', mail: 'sent' }, true), { text: 'Email sent to m@z.com.', allow: false });
  const n = R.mailResult({ email: 'm@z.com', mail: 'needs_mail' }, true);
  assert.equal(n.allow, false); assert.equal(n.text, 'Copy the link and send it yourself.');
  assert.equal(R.mailResult({ email: 'm@z.com', mail: 'failed' }, true).allow, false);
  assert.match(R.mailResult({ email: 'm@z.com', mail: 'not_set_up' }, false).text, /Not emailed/);
});

test('Phase A: the mode word, a Meeting\'s Chat tab, and where a chat line sits (in a recording, or "Not recorded")', () => {
  assert.deepEqual(['meeting', 'stage', 'record', undefined].map((mode) => R.modeLabel({ mode })), ['Meeting · Zoom', 'Stage', 'Recording', '']);
  const tabs = R.tabs({ ...DETAIL, chat: [{ at: 1 }, { at: 2 }] });
  assert.deepEqual(tabs.find((t) => t.id === 'chat'), { id: 'chat', label: 'Chat', count: 2 });
  assert.equal(tabs[0].count, R.tabs(DETAIL)[0].count + 2, 'All holds the chat too');
  assert.equal(R.tabs(DETAIL).some((t) => t.id === 'chat'), false);
  assert.deepEqual(R.chatPlace({ at: 0, take: 65, takeNo: 1 }, 1), { placed: true, label: '1:05', note: '' });
  assert.deepEqual(R.chatPlace({ at: 0, take: 5, takeNo: 2 }, 1), { placed: false, label: '0:05', note: 'Recording 2' });
  const out = R.chatPlace({ at: new Date(2026, 11, 20, 9, 5).getTime(), take: null, takeNo: null }, 1);
  assert.deepEqual([out.placed, out.label.replace(/\s/g, ' '), out.note], [false, hm(at(2026, 12, 18, 9, 5)).replace(/\s/g, ' '), 'Not recorded']);
  assert.equal(R.cloudOnly({ cloud: {}, chatCount: 3 }), false, 'a Meeting with chat is not just a saved package');
});
// ---- time maps (docs/specs/time-maps.md TM13 to TM20)
const seg = (takeNo, a, b, out, rate = 1) => ({ takeNo, src: [a, b], out, rate });
const MAPS = {
  cutStart: { v: 1, length: 88, segs: [seg(1, 2000, 90000, 0)] },                       // the first 2 s cut
  cutThree: { v: 1, length: 87, segs: [seg(1, 3000, 90000, 0)] },                       // the first 3 s cut
  cutMiddle: { v: 1, length: 80, segs: [seg(1, 0, 20000, 0), seg(1, 30000, 90000, 20)] },
  speed: { v: 1, length: 55, segs: [seg(1, 0, 10000, 0), seg(1, 10000, 50000, 10, 2), seg(1, 50000, 90000, 30)] },
  media: { v: 1, length: 95, segs: [{ media: 'intro.mp4', out: 0, len: 5 }, seg(1, 0, 90000, 5)] },
  takes: { v: 1, length: 100, segs: [seg(1, 0, 60000, 0), seg(2, 0, 40000, 60)] },
  reorder: { v: 1, length: 90, segs: [seg(1, 45000, 90000, 0), seg(1, 0, 45000, 45)] },
  section: R.sectionMap(20000, 52000, 1),
};
test('takeToOut: the owner’s example. A question at 5 s with the first 2 s cut is at 3 s; with 3 s cut it is at 2 s', () => {
  assert.equal(R.takeToOut(MAPS.cutStart, 1, 5000), 3);
  assert.equal(R.takeToOut(MAPS.cutThree, 1, 5000), 2);
  assert.equal(R.takeToOut(MAPS.cutStart, 1, 1000), null, 'a moment in the cut part has no place');
  assert.equal(R.takeToOut(MAPS.cutThree, 1, 2999), null);
  assert.equal(R.takeToOut(MAPS.cutThree, 1, 3000), 0);
});
test('takeToOut and outToTake: cut in the middle, speed, inserted media, several takes, reordering, a section clip', () => {
  assert.equal(R.takeToOut(MAPS.cutMiddle, 1, 25000), null);
  assert.equal(R.takeToOut(MAPS.cutMiddle, 1, 40000), 30);
  assert.deepEqual(R.outToTake(MAPS.cutMiddle, 30), { takeNo: 1, ms: 40000 });
  assert.equal(R.takeToOut(MAPS.speed, 1, 30000), 20, 'twice as fast: 20 s of take is 10 s of video');
  assert.equal(R.takeToOut(MAPS.speed, 1, 60000), 40);
  assert.deepEqual(R.outToTake(MAPS.speed, 20), { takeNo: 1, ms: 30000 });
  assert.equal(R.takeToOut(MAPS.media, 1, 4000), 9, 'after 5 s of inserted media');
  assert.equal(R.outToTake(MAPS.media, 2), null, 'the inserted media holds no items');
  assert.equal(R.takeToOut(MAPS.takes, 2, 10000), 70);
  assert.equal(R.takeToOut(MAPS.takes, 3, 10000), null, 'a take the video does not have');
  assert.deepEqual(R.outToTake(MAPS.takes, 70), { takeNo: 2, ms: 10000 });
  assert.equal(R.takeToOut(MAPS.reorder, 1, 50000), 5);
  assert.equal(R.takeToOut(MAPS.reorder, 1, 10000), 55);
  assert.equal(R.takeToOut(MAPS.section, 1, 25000), 5);
  assert.equal(R.takeToOut(MAPS.section, 1, 10000), null);
  assert.equal(R.outToTake(MAPS.cutStart, 99), null, 'past the end');
  assert.equal(R.takeToOut(null, 1, 5), null);
});
test('outToTake is the inverse of takeToOut wherever a moment is kept', () => {
  for (const m of [MAPS.cutStart, MAPS.cutMiddle, MAPS.speed, MAPS.media, MAPS.takes, MAPS.reorder]) {
    for (const ms of [5000, 12000, 33000, 44000, 59000]) {
      const out = R.takeToOut(m, 1, ms);
      if (out === null) continue;
      assert.deepEqual(R.outToTake(m, out), { takeNo: 1, ms }, JSON.stringify([m.length, ms]));
    }
  }
});
test('mapSpan splits a range at a cut and drops one that is wholly cut', () => {
  assert.deepEqual(R.mapSpan(MAPS.cutMiddle, 1, 10, 40), [{ start: 10, end: 30 }], 'a cut in the middle closes up: one stretch of the video');
  assert.deepEqual(R.mapSpan(MAPS.reorder, 1, 40, 50), [{ start: 0, end: 5 }, { start: 85, end: 90 }], 'a reordered video shows the range in two places');
  assert.deepEqual(R.mapSpan(MAPS.cutMiddle, 1, 21, 29), []);
  assert.deepEqual(R.mapSpan(MAPS.cutStart, 1, 0, 5), [{ start: 0, end: 3 }], 'a range that starts in the cut starts where the video does');
  assert.deepEqual(R.mapSpan(MAPS.speed, 1, 10, 50), [{ start: 10, end: 30 }], 'twice as fast: half as long');
  assert.deepEqual(R.mapSpan(MAPS.cutStart, 1, 5, null), [{ start: 3, end: null }]);
});
const TMDETAIL = {
  session: { started: 0, ended: 90000 }, sections: [{ id: 'a', name: 'Opening', takeNo: 1, startMs: 0, endMs: 10000, source: 'auto' }],
  recording: { startedAt: 1000, length: 90, pauses: [], clips: [{ id: 'c1', start: 20, end: 40 }], questions: [{ id: 'q1', asked: 5, shows: [[8, 12]], answered: null }, { id: 'q2', asked: 1, shows: [], answered: null }] },
  questions: [{ id: 'q1', text: 'Why?', name: 'Sam', votes: 1, status: 'new', at: 6000 }, { id: 'q2', text: 'Early', name: 'Sam', votes: 0, status: 'new', at: 2000 }],
  notes: [{ id: 'n1', by: 'M', text: 'Good', take: 5, at: 6000 }, { id: 'n2', by: 'M', text: 'Cut away', take: 1, takeEnd: 1.5, at: 3000 }, { id: 'n3', by: 'M', text: 'Take two', take: 10, takeNo: 2, at: 90000 }],
};
test('buildModel through a map: the example, cut items unplaced with the words, ranges split', () => {
  const m = R.buildModel(TMDETAIL, { map: MAPS.cutStart });
  const by = (ref) => m.items.find((x) => x.ref === ref);
  assert.equal(by('question:q1').start, 3, 'asked at 5 s with the first 2 s cut');
  assert.deepEqual(by('question:q1').marks.map((x) => [x.part, x.start, x.end]), [['ask', 3, null], ['show', 6, 10]]);
  assert.equal(by('note:n1').start, 3);
  assert.equal(by('question:q2').placed, false); assert.equal(by('question:q2').cut, true); assert.equal(by('question:q2').why, 'Cut from this version.');
  assert.equal(by('note:n2').placed, false, 'a note wholly in the cut part');
  assert.equal(by('note:n3').placed, false, 'take 2 is not in this video'); assert.equal(by('note:n3').cut, true);
  assert.equal(by('clip:c1').start, 18); assert.equal(by('clip:c1').end, 38);
  assert.deepEqual([by('section:a').start, by('section:a').end], [0, 8], 'a section that began in the cut starts at the video’s start');
  assert.equal(m.duration, 88); assert.equal(m.cutCount, 3); assert.equal(m.mapped, true);
  const m3 = R.buildModel(TMDETAIL, { map: MAPS.cutThree });
  assert.equal(m3.items.find((x) => x.ref === 'question:q1').start, 2, 'the 3 s cut puts the question at 2 s');
  const mid = R.buildModel(TMDETAIL, { map: MAPS.cutMiddle });
  assert.deepEqual(mid.items.find((x) => x.ref === 'clip:c1').marks.map((x) => [x.start, x.end]), [[20, 30]], 'the clip 20 to 40 keeps only 30 to 40 of the take, which starts at 20 in the video');
});
test('buildModel through several takes, speed and no map at all', () => {
  const t = R.buildModel(TMDETAIL, { map: MAPS.takes });
  assert.equal(t.items.find((x) => x.ref === 'note:n3').start, 70, 'a note of take 2 lands in take 2’s part');
  assert.equal(t.items.find((x) => x.ref === 'note:n1').start, 5);
  const sp = R.buildModel(TMDETAIL, { map: MAPS.speed });
  assert.equal(sp.items.find((x) => x.ref === 'clip:c1').start, 15);
  const plain = R.buildModel(TMDETAIL, {});
  assert.equal(plain.items.find((x) => x.ref === 'note:n1').start, 5); assert.equal(plain.mapped, false); assert.equal(plain.warning, '');
});
test('buildModel for an old video with no map: items stay, faded, with the warning', () => {
  const m = R.buildModel(TMDETAIL, { unknown: true });
  assert.ok(m.items.every((x) => x.faded)); assert.equal(m.warning, R.UNKNOWN_MAP);
  assert.equal(m.items.find((x) => x.ref === 'note:n1').start, 5);
  assert.ok(R.timeline(TMDETAIL, { unknown: true }).every((x) => x.faded));
  assert.equal(R.timeline(TMDETAIL, { map: MAPS.cutStart }).find((x) => x.id === 'q2').cut, true);
});
test('resolveMap: the video’s own map; the recording; an uncut copy by length; otherwise unknown', () => {
  assert.equal(R.resolveMap({ kind: 'render', timeMap: MAPS.cutStart }, 88, 90).mode, 'map');
  assert.equal(R.resolveMap({ kind: 'recording' }, 90, 90).mode, 'identity');
  assert.equal(R.resolveMap(null, 0, 0).mode, 'identity', 'YouTube or nothing yet');
  assert.equal(R.resolveMap({ kind: 'render' }, 90.3, 90).mode, 'identity', 'within half a second: uncut');
  assert.equal(R.resolveMap({ kind: 'export' }, 88, 90).mode, 'unknown');
  assert.equal(R.resolveMap({ kind: 'export' }, 0, 90).mode, 'identity', 'length not known yet');
  assert.equal(R.resolveMap({ kind: 'export' }, 88, 0).mode, 'unknown', 'no recording length to compare with');
  assert.equal(R.resolveMap({ kind: 'render', timeMap: { v: 2 } }, 88, 90).mode, 'unknown', 'a broken map is no map');
});
test('mapBuckets: reaction buckets follow the map; one in a cut loses its place', () => {
  assert.deepEqual(R.mapBuckets([{ take: 5, n: 1 }, { take: 1, n: 2 }, { take: null, n: 3 }], MAPS.cutStart), [{ take: 3, n: 1 }, { take: null, n: 2 }, { take: null, n: 3 }]);
  const same = [{ take: 5, n: 1 }]; assert.equal(R.mapBuckets(same, null), same);
});

test('rename and delete: who may, the words, what a rename answer means, Recently deleted dates', () => {
  assert.equal(R.canRename({ mine: true }), true);
  assert.equal(R.canRename({ mine: false, canEdit: true }), true);
  assert.equal(R.canRename({ mine: false, canEdit: false }), false);
  assert.equal(R.canDelete({ mine: true }), true);
  assert.equal(R.canDelete({ mine: false, canEdit: true }), false, 'only the owner deletes');
  assert.match(R.DELETE_WORDS, /Recently deleted for 30 days.*Copies on your Macs stay there/);
  assert.deepEqual(R.renameOutcome(200, { title: 'A', rev: 2 }), { kind: 'ok', title: 'A', rev: 2 });
  const c = R.renameOutcome(409, { error: 'conflict', title: 'Theirs', rev: 3 });
  assert.equal(c.kind, 'conflict'); assert.equal(c.message, 'Renamed elsewhere to \u201cTheirs\u201d'); assert.equal(c.rev, 3);
  assert.equal(R.renameOutcome(404, {}).kind, 'gone');
  assert.equal(R.renameOutcome(0, {}).kind, 'failed');
  assert.ok(R.cid().length <= 40);
  assert.equal(R.activeNav('deleted'), 'sessions');
  const now = Date.parse('2027-01-10T10:00:00Z');
  assert.match(R.deletesOn('2027-02-09T10:00:00Z', now), /^Deletes on 9 Feb 2027$/);
  assert.match(R.deletesOn('2027-01-14T10:00:00Z', now), /in 4 days/);
  assert.equal(R.deletesOn('junk', now), '');
});

test('Share dialog words: the button, the access choices, the status line under each person', () => {
  assert.equal(R.shareButtonLabel(0), 'Share'); assert.equal(R.shareButtonLabel(1), 'Share'); assert.equal(R.shareButtonLabel(2), 'Share with 2 people');
  assert.equal(R.shareButtonEnabled(0), false); assert.equal(R.shareButtonEnabled(1), true);
  assert.deepEqual(R.ACCESS_CHOICES.map((c) => c.label), ['Can view', 'Can edit']);
  assert.ok(R.ACCESS_CHOICES[1].hint.includes('new versions'));
  assert.equal(R.sessionLink('https://gr.test/', '7 8'), 'https://gr.test/app/session/?id=7%208');
  assert.equal(R.nameFromEmail('abhinaya.k@x.org'), 'Abhinaya K'); assert.equal(R.nameFromEmail(''), '');
  assert.deepEqual(R.deliveryLine({ mail: 'sent', via: 'ada@x.org' }), { text: 'Invite emailed from your Zoho Mail', tone: 'ok', action: null });
  assert.deepEqual(R.deliveryLine({ mail: 'sent_fallback', via: 'hi@gr.org' }), { text: 'Invite emailed from hi@gr.org', tone: 'ok', action: null });
  assert.equal(R.deliveryLine({ mail: 'not_set_up' }).action, 'copy');
  assert.equal(R.deliveryLine({ mail: 'failed' }).action, 'retry'); assert.equal(R.deliveryLine({ mail: 'failed' }).tone, 'bad');
  assert.equal(R.deliveryLine(undefined).action, 'copy', 'an unknown answer never claims the mail went');
  assert.equal(R.invitedLine(at(2026, 12, 20), NOW), 'Invited 20 Dec'); assert.equal(R.invitedLine(at(2025, 3, 2), NOW), 'Invited 2 Mar 2025'); assert.equal(R.invitedLine(0, NOW), '');
});

test('Share dialog toast: told, partly told, nobody added', () => {
  const sent = { mail: 'sent' }, none = { mail: 'not_set_up' };
  assert.deepEqual(R.shareToast([{ email: 'a', delivery: sent }]), { text: 'Shared with 1 person. Invitation emailed.', bad: false });
  assert.equal(R.shareToast([{ email: 'a', delivery: sent }, { email: 'b', delivery: none }]).text, 'Shared with 2 people. 1 emailed, 1 needs the link sent by hand.');
  assert.equal(R.shareToast([{ email: 'a', delivery: none }]).text, 'Shared with 1 person. 1 needs the link sent by hand.');
  assert.equal(R.shareToast([{ email: 'a', error: 'Nope.' }]).bad, true);
  assert.equal(R.shareToast([{ email: 'a', delivery: sent }, { email: 'b', error: 'x' }]).bad, true);
});

test('LT24: a row the server calls Not ended or Ended unexpectedly is not Live and has no console button; the row says so', () => {
  const a = { id: 'a', open: true, mine: true, canConsole: true, started: 1 };
  const b = { id: 'b', notEnded: true, mine: true, started: 2 };
  const c = { id: 'c', endedUnexpectedly: true, mine: true, started: 3 };
  assert.deepEqual(R.liveNow([a, b, c]).map((s) => s.id), ['a']);
  assert.equal(R.liveAction(b), null); assert.equal(R.liveAction(c), null);
  assert.equal(R.endWord(b), 'Not ended'); assert.equal(R.endWord(c), 'Ended unexpectedly'); assert.equal(R.endWord(a), '');
});

test('I12 which line sits under the invite and share forms (mailNotice), and the resend words once Mail is allowed', () => {
  assert.equal(R.mailNotice(null), null);
  assert.equal(R.mailNotice({ configured: false }), null);
  assert.equal(R.mailNotice({ configured: true, connected: true, mailState: 'on' }), null);
  const ask = { text: 'Send from your own address?', action: 'Connect WorkDrive', href: '/api/workdrive/connect?mail=1' };
  assert.deepEqual(R.mailNotice({ configured: true, connected: false }), ask);
  assert.deepEqual(R.mailNotice({ configured: true, connected: true, mailState: 'off' }), { ...ask, action: 'Connect WorkDrive again' });
  assert.deepEqual(R.mailNotice({ configured: true, connected: true, mailState: 'blocked', mailFrom: 'invites@gr.org' }), { text: 'Your organization doesn\u2019t allow Greenroom to send from your mail. Sharing works; invites come from invites@gr.org.', action: '', href: '', note: '' });
  assert.equal(R.resendLabel('on', 'Resend'), 'Resend from my address'); assert.equal(R.resendLabel('off', 'Resend'), 'Resend');
  assert.equal(R.deliveryLine({ mail: 'sent_fallback', via: 'hi@gr.org' }, 'on').action, 'resend');
  assert.equal(R.deliveryLine({ mail: 'not_set_up' }, 'on').action, 'resend');
  assert.equal(R.deliveryLine({ mail: 'not_set_up' }, 'off').action, 'copy');
  assert.equal(R.deliveryLine({ mail: 'sent', via: 'a@x.org' }, 'on').action, null);
});

// ---- connect when needed (docs/specs/connect-when-needed.md)
test('CW1 the page refuses a bad next the same way the server does', () => {
  assert.equal(R.cleanNext('/app/session/?id=4'), '/app/session/?id=4');
  for (const bad of ['//evil.example', 'https://evil.example', 'javascript:x', '/\\evil', '/a//b', '/api/library', '', null, 4]) assert.equal(R.cleanNext(bad), '', String(bad));
});
test('CW4 resume: kept by session id, used once, dropped after 30 minutes or when another action asks', () => {
  const mem = {}; const store = { setItem: (k, v) => { mem[k] = v; }, getItem: (k) => (k in mem ? mem[k] : null), removeItem: (k) => { delete mem[k]; } };
  R.resumeSave(store, '7', 'share-resend', { emails: ['a@x.org'] }, 1000);
  assert.equal(R.resumeTake(store, '8', '', 2000), null, 'another session');
  assert.equal(R.resumeTake(store, '7', 'youtube', 2000), null, 'another action leaves it');
  assert.deepEqual(R.resumeTake(store, '7', 'share-resend', 2000), { action: 'share-resend', data: { emails: ['a@x.org'] } });
  assert.equal(R.resumeTake(store, '7', '', 2000), null, 'once');
  R.resumeSave(store, '7', 'youtube', { title: 'T' }, 1000);
  assert.equal(R.resumeTake(store, '7', 'youtube', 1000 + R.RESUME_TTL_MS + 1), null, 'too old');
  assert.equal(Object.keys(mem).length, 0, 'and cleared');
  mem[R.resumeKey('7')] = 'not json'; assert.equal(R.resumeTake(store, '7', '', 5), null);
});
test('CW4 the share dialog says what is missing under an editor, in plain words', () => {
  assert.deepEqual(R.editorLine({ edit: { state: 'needs_connect' } }, 'Meera'), { text: 'Meera needs to connect WorkDrive. We\u2019ll set it up when they do.', action: '' });
  assert.deepEqual(R.editorLine({ edit: { state: 'owner_offline' } }, 'Meera'), { text: 'Reconnect your WorkDrive to finish giving Meera access.', action: 'Reconnect' });
  for (const st of ['active', 'applying', 'refused', 'needs_copy', undefined]) assert.equal(R.editorLine({ edit: { state: st } }, 'M'), null, String(st));
  assert.equal(R.editorLine({}, 'M'), null);
});
test('CW5 CW6 the prompt is a Connect button only for the person whose connection it is; a viewer gets words only', () => {
  assert.deepEqual(R.connectPrompt({ who: 'you', code: 'not_connected', message: 'Connect your WorkDrive in Greenroom to continue.' }), { who: 'you', text: 'Connect your WorkDrive in Greenroom to continue.', action: 'Connect your WorkDrive' });
  assert.deepEqual(R.connectPrompt({ who: 'owner' }, 'Ada'), { who: 'owner', text: 'Ada needs to reconnect WorkDrive. Greenroom has told them.', action: '' });
  assert.equal(R.connectPrompt({ error: 'x' }), null);
});
test('CW7 a YouTube job that failed on an expired token offers Reconnect YouTube', () => {
  assert.equal(R.ytNeedsReconnect({ state: 'failed', code: 'reconnect' }), true);
  assert.equal(R.ytNeedsReconnect({ state: 'failed', code: 'quota' }), false);
  assert.equal(R.ytNeedsReconnect(null), false);
});
test('CW4 after Allow Zoho Mail, the invites that left from the fallback address are the ones sent again', () => {
  const people = [{ email: 'o@x.org', role: 'owner' }, { email: 'a@x.org', role: 'invited', canEdit: false }, { email: 'b@x.org', role: 'editor', canEdit: true }, { email: 'c@x.org', role: 'invited', canEdit: false }];
  const fresh = { 'a@x.org': { mail: 'sent_fallback' }, 'b@x.org': { mail: 'not_set_up' }, 'c@x.org': { mail: 'sent' } };
  assert.deepEqual(R.fallbackResend(fresh, people), [{ email: 'a@x.org', role: 'view' }, { email: 'b@x.org', role: 'edit' }]);
  assert.deepEqual(R.fallbackResend({}, people), []);
});
test('CM3 the Zoom card says what the Mac says, and a failed own app puts Remove first', () => {
  const now = at(2026, 12, 21, 15, 0);
  let v = R.zoomCard({ mac: { connected: true, name: 'Ada', at: at(2026, 12, 21, 14, 5) }, ownApp: { set: true } }, now);
  assert.match(v.macLine, /^Zoom: connected on your Mac \(Ada\) \u00b7 checked (2:05\sPM|14:05)$/i);
  assert.equal(v.problem, ''); assert.equal(v.removeIsPrimary, false);
  assert.equal(R.zoomCard({ mac: { connected: false, name: '', at: now } }, now).macLine, 'Not connected on your Mac');
  assert.equal(R.zoomCard({ mac: null }, now).macLine, 'Not connected on your Mac');
  v = R.zoomCard({ mac: null, problem: 'own_app_broken', ownApp: { set: true } }, now);
  assert.match(v.problem, /own Zoom app/); assert.equal(v.removeIsPrimary, true);
  assert.equal(R.zoomCard({ problem: 'own_app_broken', ownApp: { set: false } }, now).problem, '', 'removed: no problem');
});
test('CM5 the session page offers Reconnect YouTube only when the last upload failed on the YouTube sign-in', () => {
  assert.equal(R.ytReconnectNote({ state: 'failed', code: 'reconnect' }).action, 'Reconnect YouTube');
  assert.equal(R.ytReconnectNote({ state: 'failed', code: 'not_connected' }), null, 'that one is WorkDrive');
  assert.equal(R.ytReconnectNote({ state: 'done' }), null);
  assert.equal(R.ytReconnectNote(null), null);
});

test('I44 a scheduled session lists crew and presenters apart', () => {
  const g = R.splitInvites([{ id: 1, role: 'operator' }, { id: 2, role: 'presenter' }, { id: 3, role: 'moderator' }]);
  assert.deepEqual(g.crew.map((i) => i.id), [1, 3]);
  assert.deepEqual(g.presenters.map((i) => i.id), [2]);
  assert.deepEqual(R.splitInvites(undefined), { crew: [], presenters: [] });
});

test('not recorded: an ended session with recorded:false has the words, no cloud info, and a live one keeps its own', () => {
  const s = { mine: true, ended: 5, started: 1, recorded: false, cloud: { versions: 2, ready: true, state: 'ready' } };
  assert.equal(R.NOT_RECORDED, 'Not recorded');
  assert.equal(R.notRecorded(s), true);
  assert.equal(R.cloudInfo(s), null);
  assert.equal(R.notRecorded({ ...s, recorded: undefined }), false);
  assert.equal(R.notRecorded({ ...s, open: true, ended: 0 }), false);
});

test('live lists: 10 s while a row is live or the list just changed, else 30 s', () => {
  const live = [{ id: '1', open: true, mine: true }], done = [{ id: '2', ended: 5 }];
  assert.equal(R.pollDelay(live, 0, NOW), 10000);
  assert.equal(R.pollDelay(done, 0, NOW), 30000);
  assert.equal(R.pollDelay(done, NOW - 60000, NOW), 10000, 'changed a minute ago');
  assert.equal(R.pollDelay(done, NOW - 130000, NOW), 30000, 'changed over 2 min ago');
  assert.equal(R.pollDelay([{ id: '3', open: true, endedUnexpectedly: true }], 0, NOW), 30000, 'a lost session is not live');
  assert.equal(R.pollDelay(null, 0, NOW), 30000);
});

test('listSignature moves on id, rev, live/ended, recorded and cloud state, and on nothing else', () => {
  const a = { id: '1', title: 'A', rev: 1, open: true, started: 5, ended: 0, recorded: true };
  const sig = R.listSignature([a]);
  assert.equal(R.listSignature([{ ...a, started: 6, title: 'same' }]), sig, 'fields that do not change the screen are ignored');
  assert.notEqual(R.listSignature([{ ...a, open: false, ended: 9 }]), sig, 'ended');
  assert.notEqual(R.listSignature([{ ...a, rev: 2 }]), sig, 'renamed');
  assert.notEqual(R.listSignature([{ ...a, recorded: false }]), sig, 'not recorded');
  assert.notEqual(R.listSignature([{ ...a, cloud: { state: 'uploading', percent: 40 } }]), sig, 'cloud state');
  assert.notEqual(R.listSignature([{ ...a, cloud: { state: 'ready', ready: true } }]), R.listSignature([{ ...a, cloud: { state: 'uploading', percent: 40 } }]));
  assert.notEqual(R.listSignature([a, { id: '2' }]), sig, 'a new session');
  assert.equal(R.listSignature([]), '');
});

test('sessionSignature moves on end, take list and recording facts; sessionPollDelay stops once ended', () => {
  const d = { session: { id: '1', rev: 0, open: true, recorded: true }, takes: [{ no: 1 }] };
  const sig = R.sessionSignature(d);
  assert.equal(R.sessionSignature({ ...d, notes: [1] }), sig);
  assert.notEqual(R.sessionSignature({ ...d, takes: [{ no: 1 }, { no: 2 }] }), sig, 'a new take');
  const part = { ...d, sections: [{ id: 's1', name: 'Asha', takeNo: 1, startMs: 0, endMs: 9 }] };
  assert.notEqual(R.sessionSignature(part), sig, 'a section');
  assert.notEqual(R.sessionSignature({ ...part, sections: [{ ...part.sections[0], name: 'Ben' }] }), R.sessionSignature(part), 'a renamed section');
  assert.notEqual(R.sessionSignature({ session: { ...d.session, open: false, ended: 9 }, takes: d.takes }), sig, 'ended');
  assert.equal(R.sessionPollDelay(d), 10000);
  assert.equal(R.sessionPollDelay({ session: { open: false, ended: 9 } }), 0);
  assert.equal(R.sessionPollDelay(null), 0);
});

test('D5 cloudState: an unknown state is an error word, never "In the cloud"', () => {
  const c = R.cloudState({ cloud: { state: 'archived', ready: true } });
  assert.equal(c.ready, false);
  assert.equal(c.tone, 'warn');
  assert.notEqual(c.label, 'In the cloud');
  assert.equal(R.cloudState({ cloud: { state: 'ready', ready: true } }).label, 'In the cloud');
});

test('I49 "Nobody was invited." never shows for a plan that had invites', () => {
  const R = require('../../short-link/site/app/rules.js');
  assert.equal(R.nobodyWords({ invites: [], invitedCount: 2 }, false), 'The invites for this session were withdrawn.');
  assert.equal(R.nobodyWords({ invites: [], invitedCount: 0 }, false), 'Nobody was invited.');
  assert.match(R.nobodyWords({ invites: [], invitedCount: 0 }, true), /^Nobody invited yet/);
});

test('the list beside the video runs in the video order; unplaced rows sit where they happened', () => {
  const rows = [{ id: 'n', at: 50, seek: 24 }, { id: 'clip', at: 900, seek: 0 }, { id: 'late', at: 100, seek: 77 }, { id: 'u1', at: 60, seek: null }, { id: 'u2', at: 999, seek: null }];
  assert.deepEqual(R.listOrder(rows).map((x) => x.id), ['clip', 'n', 'u1', 'late', 'u2']);
});
test('one row is playing: the latest begun, and the picked one among equals', () => {
  const items = [{ ref: 'a', seek: 0 }, { ref: 'c', seek: 30 }, { ref: 'b', seek: 0 }, { ref: 'd', seek: 24 }];
  assert.equal(R.nowRow(items, 0, 'b').ref, 'b');
  assert.equal(R.nowRow(items, 0, null).ref, 'a');
  assert.equal(R.nowRow(items, 23.9, 'd').ref, 'd');
  assert.equal(R.nowRow(items, 31, 'a').ref, 'c');
  assert.equal(R.nowRow([], 5, null), null);
});

test('S33 Open console is the server\'s word: an operator or planner with canConsole gets it and a Live card; Can edit alone gets neither', () => {
  const op = { id: '7', open: true, started: 1, mine: false, role: 'editor', canConsole: true }, ed = { ...op, id: '8', canConsole: undefined };
  assert.deepEqual(R.liveAction(op), { kind: 'console', label: 'Open console', href: '/cohost/#console=7' });
  assert.equal(R.liveAction(ed), null);
  assert.deepEqual(R.liveNow([op, ed]).map((x) => x.id), ['7']);
});

test('the shared video follows the edit: a take keeps its picker on its own automatic video, and a pinned older choice says so (SV9, SV10)', () => {
  const d = { takes: [{ no: 1 }, { no: 2 }] };
  assert.equal(R.perTake(d, { kind: 'render', takeNo: 2 }), true);
  assert.equal(R.perTake(d, { kind: 'render' }), false);
  assert.equal(R.previewQuery(2, 'recording', ''), '?source=recording&take=2');
  assert.equal(R.previewQuery(2, 'render:4', ''), '?source=render%3A4');
  const renders = [{ source: 'render:1', state: 'ready', at: 1 }, { source: 'render:2', state: 'ready', at: 5, auto: true, takeNo: 1 }];
  assert.equal(R.newerEdit(renders, 'render:1', 0), true);
  assert.equal(R.newerEdit(renders, 'render:2', 0), false);
  assert.equal(R.newerEdit(renders, '', 0), false);
  assert.equal(R.newerEdit(renders, 'recording', 0), true);
  assert.equal(R.newerEdit(renders, 'render:1', 2), false, 'an edit of another take');
  assert.equal(R.newerEdit(renders, 'render:9', 0), false, 'the pinned one is gone: the automatic choice plays');
});
