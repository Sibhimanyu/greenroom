'use strict';
// The web app's pure rules (site/app/rules.js): navigation, demo switch, people words, dates, list filtering and sorting, timeline, tabs, reaction bars, share parsing.
const test = require('node:test');
const assert = require('node:assert/strict');
const R = require('../../short-link/site/app/rules.js');

const at = (y, m, d, h = 12, mi = 0) => new Date(y, m - 1, d, h, mi).getTime();
const NOW = at(2026, 12, 18, 15, 0);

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
  assert.deepEqual(R.sharePlan('owner', true), { canInvite: true, canRemove: true, canSetVideo: true });
  assert.deepEqual(R.sharePlan('crew', true), { canInvite: true, canRemove: false, canSetVideo: false }, 'an operator invites but never removes');
  assert.deepEqual(R.sharePlan('editor', false), { canInvite: false, canRemove: false, canSetVideo: false });
});

test('dates and lengths read in plain words', () => {
  assert.equal(R.dayLabel(at(2026, 12, 18, 9), NOW), 'Today');
  assert.equal(R.dayLabel(at(2026, 12, 17, 23, 50), NOW), 'Yesterday');
  assert.equal(R.dayLabel(at(2026, 12, 5), NOW), '5 Dec');
  assert.equal(R.dayLabel(at(2025, 3, 2), NOW), '2 Mar 2025');
  assert.equal(R.dayLabel(0, NOW), '');
  assert.equal(R.timeOf(at(2026, 12, 18, 9, 5)), '09:05');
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

test('tabs: Timeline, Questions, Notes always; Messages and Reactions only with something in them', () => {
  assert.deepEqual(R.tabs(DETAIL).map((t) => [t.id, t.count]), [['timeline', 3], ['questions', 1], ['notes', 2]]);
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

test('a code typed on Home: audience, team, or nothing', () => {
  assert.equal(R.codeHint('audience'), 'ask');
  assert.equal(R.codeHint('team'), 'team');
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
  assert.deepEqual([other.versionsLabel, other.sharedLabel, other.storedIn], ['', '', 'Stored in Meera Iyer’s WorkDrive']);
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

test('cloud state: the web only draws the server’s state; In the cloud means ready, nothing else', () => {
  const c = (o) => R.cloudState({ cloud: o });
  assert.equal(c({ ready: true, state: 'ready' }).label, 'In the cloud');
  assert.equal(c({ ready: false, state: 'uploading', percent: 42 }).label, 'Uploading 42%');
  assert.equal(c({ ready: false, state: 'canceled' }).label, 'Upload canceled');
  assert.equal(c({ ready: false, state: 'failed' }).label, 'Upload didn’t finish');
  assert.equal(c({ ready: false, state: 'stale' }).label, 'Upload didn’t finish');
  assert.equal(c({ ready: false, state: 'stale' }).hint, 'Open the Mac app to try again.');
  assert.equal(c({ ready: false, state: 'pending' }).ready, false);
  // an update on a ready copy: still in the cloud, with a note; the previous version stays live
  const upd = c({ ready: true, state: 'uploading', percent: 7 });
  assert.deepEqual([upd.label, upd.note, upd.ready], ['In the cloud', 'Updating 7%', true]);
  assert.equal(c({ ready: true, state: 'canceled' }).note, 'Update canceled');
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
