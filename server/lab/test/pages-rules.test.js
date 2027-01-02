// The words and sums behind the labs pages (web/lab-rules.js), in whatever time zone this runs in.
'use strict';
const test = require('node:test');
const assert = require('node:assert');
const fs = require('node:fs');
const path = require('node:path');
const L = require('../web/lab-rules.js');

const at = (y, m, d, h = 0, min = 0) => new Date(y, m - 1, d, h, min).getTime();
const NOW = at(2026, 12, 31, 9, 30);

test('days: one pair of exact times for each day, at the same hours', () => {
  const r = L.days(at(2027, 1, 4), at(2027, 1, 6), 10 * 60, 13 * 60, NOW);
  assert.deepStrictEqual(r.days, [4, 5, 6].map((d) => ({ starts: at(2027, 1, d, 10), ends: at(2027, 1, d, 13) })));
});

test('days: a day that is over is left out, and what cannot be asked for says why', () => {
  assert.strictEqual(L.days(at(2026, 12, 30), at(2027, 1, 1), 600, 660, NOW).days.length, 2);   // today at 10 is still to come
  assert.match(L.days(0, at(2027, 1, 1), 600, 660, NOW).error, /first and the last/);
  assert.match(L.days(at(2027, 1, 2), at(2027, 1, 1), 600, 660, NOW).error, /before the first/);
  assert.match(L.days(at(2027, 1, 1), at(2027, 1, 1), 660, 600, NOW).error, /after the start/);
  assert.match(L.days(at(2027, 1, 1), at(2027, 3, 1), 600, 660, NOW).error, /31 days/);
  assert.match(L.days(at(2026, 12, 1), at(2026, 12, 2), 600, 660, NOW).error, /passed/);
  assert.match(L.days(at(2028, 6, 1), at(2028, 6, 1), 600, 660, NOW).error, /within a year/);
});

test('date ranges and hours read back in short words', () => {
  assert.strictEqual(L.dateRange([at(2027, 1, 4), at(2027, 1, 5), at(2027, 1, 6)]), 'Mon 4 to Wed 6 Jan');
  assert.strictEqual(L.dateRange([at(2026, 12, 31), at(2027, 1, 1)]), 'Thu 31 Dec to Fri 1 Jan');
  assert.strictEqual(L.dateRange([at(2027, 1, 4), at(2027, 1, 6)]), 'Mon 4, Wed 6 Jan');
  assert.strictEqual(L.dateRange([]), '');
  assert.strictEqual(L.hoursLabel([{ starts: at(2027, 1, 4, 10), ends: at(2027, 1, 4, 13) }, { starts: at(2027, 1, 5, 10), ends: at(2027, 1, 5, 13) }]), '10:00\u00a0AM to 1:00\u00a0PM');
  assert.strictEqual(L.hoursLabel([{ starts: at(2027, 1, 4, 10), ends: at(2027, 1, 4, 13) }, { starts: at(2027, 1, 5, 11), ends: at(2027, 1, 5, 13) }]), 'different each day');
});

test('a week starts on Monday', () => {
  assert.strictEqual(L.weekStart(NOW), at(2026, 12, 28));
  assert.strictEqual(L.weekStart(at(2027, 1, 3, 23)), at(2026, 12, 28));
  assert.strictEqual(L.weekLabel(at(2026, 12, 28)), '28 Dec 2026 to 3 Jan 2027');
  assert.strictEqual(L.weekLabel(at(2027, 1, 4), at(2027, 1, 5)), '4 Jan to 10 Jan');
  assert.strictEqual(L.weekLabel(at(2026, 12, 7), at(2027, 1, 5)), '7 Dec to 13 Dec 2026');
});


test('an admin row says who has it, or what comes next, and offers Start session on a free, ready laptop (LA13)', () => {
  const row = (more) => L.adminLaptop({ laptop: 'a', state: 'free', online: true, ...more }, NOW);
  const busy = row({ state: 'in_use', now: { name: 'Lin', ends: at(2026, 12, 31, 12), mine: false } });
  assert.deepStrictEqual([busy.tag.word, busy.line, busy.start], ['Booked', 'Lin, until 12:00\u00a0PM.', false]);
  const free = row({ next: { name: 'Lin', starts: at(2027, 1, 4, 10) } });
  assert.deepStrictEqual([free.tag.word, free.line, free.start], ['Free', 'Next: Lin, Mon 4 Jan, 10:00\u00a0AM.', true]);
  assert.strictEqual(row({ next: { name: 'Lin', starts: at(2026, 12, 31, 16) } }).line, 'Lin has it from 4:00\u00a0PM.');
  assert.strictEqual(row({}).line, 'No bookings coming up.');
  const using = row({ state: 'in_use', using: { name: 'Ada', mine: false } });
  assert.deepStrictEqual([using.tag.word, using.line, using.start], ['In use', 'In use by Ada.', false]);
  const needs = row({ state: 'not_ready', missing: ['accessibility'] });
  assert.deepStrictEqual([needs.tag.word, needs.line, needs.start], ['Not ready', 'Needs Accessibility on that laptop.', false]);
  const off = row({ state: 'not_ready', online: false, seen: NOW - 2 * 3600e3 });
  assert.deepStrictEqual([off.line, off.start], ['Last seen 2 hours ago.', false]);
  // One they still hold from before they were an admin is theirs to start on.
  assert.strictEqual(row({ state: 'in_use', now: { name: 'Ada', ends: at(2026, 12, 31, 12), mine: true } }).start, true);
});

test('an admin row says battery and charging while the laptop is online, and nothing old or missing', () => {
  const row = (more) => L.adminLaptop({ laptop: 'a', state: 'free', online: true, ...more }, NOW);
  assert.strictEqual(row({ battery: 82, charging: true }).battery, 'Battery 82%, charging');
  assert.strictEqual(row({ battery: 0, charging: false }).battery, 'Battery 0%');
  assert.strictEqual(row({}).battery, '');
  const away = row({ online: false, state: 'not_ready', battery: 4, problem: 'battery', seen: NOW - 3600e3 });
  assert.deepStrictEqual([away.tag.word, away.battery, away.warn, away.line], ['Offline', '', '', 'Last seen 1 hour ago.']);
  assert.strictEqual(row({ online: false, problem: 'screen' }).warn, 'Screen Recording is off.');
  const session = row({ session: true });
  assert.deepStrictEqual([session.tag.word, session.line], ['In use', 'In a session now.']);
});

test('what I can use comes from allowed, so a running booking counts after the role ended', () => {
  assert.strictEqual(L.usable({ role: '', laptops: [{ allowed: false }, { allowed: true }] }), true);
  assert.strictEqual(L.usable({ role: 'host', laptops: [] }), true);
  assert.strictEqual(L.usable({ role: '', laptops: [{ allowed: false }] }), false);
});

test('History tells an own cancel from cancelling somebody else\'s', () => {
  assert.strictEqual(L.history({ what: 'cancelled', about: { request: 'x' } }), 'cancelled a booking');
  assert.strictEqual(L.history({ what: 'cancelled', about: { person: 'lin@example.com', name: 'Lin', laptops: ['Corner'] } }), 'cancelled a booking of Lin on Corner');
});

test('the refused account heading names only what the server sent', () => {
  assert.strictEqual(L.domainHeading(['example.com', 'example.org']), 'Labs are only for @example.com and @example.org accounts');
  for (const none of [undefined, [], 'example.com', [1], ['<b>x</b>']]) assert.strictEqual(L.domainHeading(none), 'Labs are only for company accounts');
});

test('errors: the server\'s own words, and plain ones when there are none', () => {
  assert.strictEqual(L.why({ status: 409, body: { error: 'Some of those times are taken.' } }), 'Some of those times are taken.');
  assert.strictEqual(L.why({ status: 404, body: { error: 'not found' } }, 'It is gone.'), 'It is gone.');
  assert.match(L.why({ status: 0 }, '', false), /offline/);
});

test('a poster address is used only when it is one of Lab\'s own', () => {
  const thumb = '/api/lab/sessions/0123456789/thumb?t=ab.cd';
  assert.strictEqual(L.thumb({ cloud: { thumb } }), thumb);
  for (const bad of ['https://example.com/x.jpg', '//example.com/x', '/api/library/sessions/1/thumb?t=a', 7]) assert.strictEqual(L.thumb({ cloud: { thumb: bad } }), '');
});

test('the pages set text as text: no HTML is built from strings, and there is no native alert, confirm or select', () => {
  const web = path.join(__dirname, '..', 'web');
  const files = fs.readdirSync(web, { recursive: true }).filter((f) => f.endsWith('.js'));
  assert.ok(files.length > 8);
  for (const f of files) {
    const code = fs.readFileSync(path.join(web, f), 'utf8');
    assert.doesNotMatch(code, /innerHTML|insertAdjacentHTML|outerHTML|document\.write|(^|[^.\w])(alert|confirm|prompt)\(|createElement\(["']select|el\(["']select/m, f);
  }
});

test('only an approved booking that has not started can be cancelled', () => {
  const b = { state: 'held', starts: NOW + 1 };
  assert.strictEqual(L.canCancel(b, NOW), true);
  assert.strictEqual(L.canCancel({ ...b, starts: NOW }, NOW), false);
  assert.strictEqual(L.canCancel({ ...b, state: 'asked' }, NOW), false);
});

test('the cancel confirmation names the person, the laptop and the time, and says one row for your own', () => {
  const b = { name: 'Lin', email: 'lin@example.com', starts: at(2027, 1, 4, 10), ends: at(2027, 1, 4, 13) };
  assert.strictEqual(L.cancelWords(b, 'Corner', 'ada@example.com'), 'Lin: Corner, Mon 4 Jan, 10:00\u00a0AM to 1:00\u00a0PM. They get an email, and somebody else can then book the time.');
  assert.match(L.cancelWords(b, 'Corner', 'Lin@example.com'), /^Your booking: Corner.*Only this one time/);
});

// ---- looking after a laptop (docs/specs/lab-admin.md LA7)
const lap = (more = {}) => ({ name: 'Lab-04', kind: 'MacBook Pro', os: 'macOS 15.2', version: '0.1.12', seen: NOW, online: true, state: 'free', care: true, behind: true, session: false, ...more });
const req = (verb, state, more = {}) => ({ id: verb + state, verb, state, by: 'ada@example.com', name: 'Ada', asked: NOW - 60000, expires: NOW + 600000, started: NOW - 30000, done: ['waiting', 'started'].includes(state) ? 0 : NOW - 1000, reason: '', ...more });
const HEALTH = { permissions: { screen: true, camera: true, mic: true, accessibility: true, input: true }, battery: 82, charging: true, disk_free: 164e9, session: false };
const view = (laptop = {}, more = {}) => L.laptopPage({ laptop: lap(laptop), newest: '0.1.13', health: HEALTH, healthAt: NOW, next: null, requests: [], ...more }, NOW);

test('a free laptop that is behind: Update, Restart agent and the four actions', () => {
  const m = view();
  assert.deepStrictEqual([m.tag.word, m.update, m.restartAgent, m.actions, m.behind, m.notes], ['Online', 'Update', true, ['reset', 'lock', 'sleep', 'restart'], 'Update available: 0.1.13', []]);
  assert.match(m.sub, /^MacBook Pro · macOS 15\.2 · No bookings coming up$/);
  const current = view({ version: '0.1.13', behind: false });
  assert.deepStrictEqual([current.update, current.words], [null, 'This is the newest version.']);
  const unsure = view({ behind: false }, { newest: '' });
  assert.deepStrictEqual([unsure.update, unsure.words], [null, 'The newest version cannot be checked just now.']);
});

test('where a button cannot work it is not there: booked, in a session, offline, busy, too old, not heard from', () => {
  const now = { name: 'Meera', email: 'meera@example.com', mine: false, starts: NOW - 1, ends: NOW + 3600000 };
  const booked = view({ state: 'in_use', now });
  assert.deepStrictEqual([booked.update, booked.restartAgent, booked.actions, booked.using.title], ['Update when it is free', false, [], 'Meera is using it']);
  assert.match(booked.blocked, /during a booking/);
  const mine = view({ state: 'in_use', now: { ...now, mine: true } });
  assert.deepStrictEqual([mine.update, mine.actions.length], ['Update', 4], 'your own booking stops nothing');
  assert.match(view({ session: true }).blocked, /during a session/);
  const away = view({ online: false, state: 'not_ready', seen: NOW - 7200000 });
  assert.deepStrictEqual([away.tag.word, away.update, away.actions], ['Offline', 'Update when it is back', []]);
  assert.match(away.healthOld, /^Old: from /);
  const busy = view({}, { requests: [req('update', 'started')] });
  assert.deepStrictEqual([busy.tag.word, busy.progress.title, busy.progress.steps.length, busy.update, busy.restartAgent, busy.actions, busy.blockedTitle], ['Updating', 'Updating to 0.1.13', 4, null, false, [], 'Actions wait']);
  assert.match(view({}, { requests: [req('reset', 'started')] }).blocked, /when the reset is done/);
  const old = view({ care: false }, { health: null });
  assert.deepStrictEqual([old.install, old.update, old.restartAgent, old.actions], [true, null, false, []]);
  const unknown = view({ care: null }, { health: null });
  assert.deepStrictEqual([unknown.unknown, unknown.install, unknown.update, unknown.actions], [true, false, null, []]);
});

test('waiting requests can be cancelled, and a waiting update does not block the rest', () => {
  const update = view({}, { requests: [req('update', 'waiting')] });
  assert.deepStrictEqual([update.queued.map((q) => q.button), update.update, update.actions.length, update.restartAgent], [['Cancel the update'], null, 4, true]);
  const lock = view({}, { requests: [req('lock', 'waiting')] });
  assert.deepStrictEqual([lock.queued[0].title, lock.queued[0].button, lock.actions, lock.update], ['Lock is waiting', 'Cancel the lock', [], 'Update']);
});

test('what did not go as asked is said, and only while it matters', () => {
  const titles = (laptop, more) => view(laptop, more).notes.map((n) => n.title);
  const failed = { requests: [req('update', 'failed', { reason: 'start' })] };
  assert.deepStrictEqual(titles({}, failed), ['The update to 0.1.13 did not work']);
  assert.strictEqual(view({}, failed).update, 'Try again');
  assert.deepStrictEqual(titles({ behind: false }, failed), [], 'it caught up');
  assert.deepStrictEqual(titles({}, { health: { ...HEALTH, update_failed: 'download' } }), ['The update to 0.1.13 did not work']);
  assert.deepStrictEqual(titles({}, { requests: [req('reset', 'dropped')] }), ['Reset ran out of time']);
  assert.deepStrictEqual(titles({}, { requests: [req('restart', 'failed', { reason: 'no_answer' })] }), ['No answer about the restart']);
  assert.deepStrictEqual(titles({}, { requests: [req('reset', 'done', { leftOpen: ['Keynote', 'Pages'] })] }), ['Left open after the reset: Keynote and Pages']);
  assert.deepStrictEqual(titles({}, { requests: [req('reset', 'dropped', { done: NOW - 2 * 864e5 })] }), [], 'old news');
  assert.deepStrictEqual(titles({}, { requests: [req('lock', 'cancelled')] }), []);
});

test('health shows only what the laptop reports', () => {
  assert.deepStrictEqual(L.health(HEALTH).items.length, 5);
  assert.strictEqual(L.health(HEALTH).summary, '82% battery, charging. 164 GB free disk space.');
  assert.deepStrictEqual(L.health({ permissions: { camera: false } }), { items: [{ label: 'Camera', on: false }], summary: '' });
  assert.deepStrictEqual(L.health(null), { items: [], summary: '' });
});

test('a row of the list says what is wrong or going on, and Update all says who goes when', () => {
  assert.deepStrictEqual(L.adminLaptop({ laptop: 'a', state: 'free', online: true, problem: 'screen' }, NOW).warn, 'Screen Recording is off.');
  assert.strictEqual(L.adminLaptop({ laptop: 'a', state: 'free', online: true, requests: [{ verb: 'update', state: 'started' }] }, NOW).line, 'No bookings coming up. Updating now.');
  const rows = [lap({ name: 'A' }), lap({ name: 'B', online: false }), lap({ name: 'C', session: true }), lap({ name: 'D', care: false }), lap({ name: 'E', behind: false }), lap({ name: 'F', requests: [req('update', 'waiting')] })];
  assert.deepStrictEqual(L.updatable(rows).map((p) => p.name), ['A', 'B', 'C']);
  assert.strictEqual(L.updateAllWords(L.updatable(rows)), 'A updates now. C is in use, so it updates when it is free. B is offline, so it updates when it is back, within 7 days.');
});

test('History words a request and how it ended, after the name of who asked', () => {
  const say = (verb, result, reason) => L.history({ what: 'care', about: { name: 'Lab-04', verb, result, reason } });
  assert.strictEqual(say('reset', 'asked'), 'asked for a reset of Lab-04');
  assert.strictEqual(say('reset', 'done'), 'reset Lab-04. Done.');
  assert.strictEqual(say('update', 'failed', 'start'), 'asked for an update of Lab-04. Failed.');
  assert.strictEqual(say('sleep', 'done'), 'put Lab-04 to sleep. Done.');
  assert.strictEqual(say('restart_agent', 'done'), 'restarted the agent on Lab-04. Done.');
  assert.strictEqual(say('lock', 'dropped', 'busy'), 'asked for a lock of Lab-04. Not done: it was busy.');
  assert.strictEqual(say('lock', 'cancelled'), 'cancelled a lock of Lab-04');
  assert.strictEqual(L.careSaid({ verb: 'update', state: 'done' }), 'updated it. Done.');
});

test('scheduling for somebody (LA8): who did it, why nothing was booked, and History', () => {
  const day = [{ starts: new Date(2027, 0, 5, 10).getTime(), ends: new Date(2027, 0, 5, 13).getTime() }];
  assert.strictEqual(L.scheduledBy({}), '');
  assert.strictEqual(L.scheduledBy(undefined), '');
  assert.strictEqual(L.scheduledBy({ scheduledBy: 'ada@example.com', scheduledByName: '' }), 'Scheduled by ada@example.com');
  const taken = [{ laptop: 'f', starts: day[0].starts, ends: day[0].ends, held: { name: 'Grace', starts: day[0].starts, ends: new Date(2027, 0, 5, 12).getTime() } }];
  assert.strictEqual(L.scheduleTaken(taken, () => 'Front table'), 'Nothing was scheduled. Grace has Front table on Tue 5 Jan, 10:00\u00a0AM to 12:00\u00a0PM. Change the laptops, days or hours.');
  assert.match(L.scheduleTaken([...taken, ...taken], () => 'Front table'), /1 more time is taken too/);
  assert.match(L.scheduleTaken([], () => ''), /^Nothing was scheduled/);
  assert.strictEqual(L.history({ what: 'scheduled', about: { name: 'Sam', laptops: ['Corner'], days: day } }), 'scheduled Corner for Sam, Tue 5 Jan, 10:00\u00a0AM to 1:00\u00a0PM');
  assert.strictEqual(L.history({ what: 'given', about: { from: 'sam@example.com', person: 'lin@example.com', laptops: ['Corner'], days: day } }), 'gave a booking on Corner from sam@example.com to lin@example.com, Tue 5 Jan, 10:00\u00a0AM to 1:00\u00a0PM');
});

test('a changed booking and a claimed laptop in History, and why a change was refused', () => {
  const at = (d, h) => new Date(2027, 0, d, h).getTime();
  assert.strictEqual(L.history({ what: 'changed', about: { name: 'Sam', laptops: ['Corner'], days: [{ starts: at(5, 10), ends: at(5, 13) }], wasLaptops: ['Window', 'Front'], wasDays: [{ starts: at(4, 9), ends: at(4, 11) }] } }),
    'changed a booking of Sam: now Corner, Tue 5 Jan, 10:00\u00a0AM to 1:00\u00a0PM (was Window and Front, Mon 4 Jan, 9:00\u00a0AM to 11:00\u00a0AM)');
  assert.strictEqual(L.history({ what: 'laptop_claimed', about: { name: 'Window desk' } }), 'entered the code for Window desk');
  assert.match(L.scheduleTaken([], () => '', 'changed'), /^Nothing was changed/);
});

test('a host’s line under People: the laptops, and the booking running or next with its end (LA9)', () => {
  const names = { a: 'Window desk', b: 'Corner laptop' };
  const line = (next) => L.hostLine({ laptops: ['a', 'b'], next }, names, NOW);
  assert.strictEqual(line({ running: true, starts: NOW - 1000, ends: at(2026, 12, 31, 13) }), 'Window desk and Corner laptop. Booked now, until 1:00\u00a0PM.');
  assert.match(line({ running: true, starts: NOW - 1000, ends: at(2027, 1, 1, 1) }), /Booked now, until Fri 1 Jan, 1:00\u00a0AM\.$/);
  assert.match(line({ running: false, starts: at(2027, 1, 4, 10), ends: at(2027, 1, 4, 13) }), /Next: Mon 4 Jan, 10:00\u00a0AM to 1:00\u00a0PM\.$/);
});

// Today is the viewer's own day, whatever time zone this runs in: run around midnight, and in zones far from each other.
test('Today: a booking later the same day is today, around midnight and in another time zone', () => {
  const zone = process.env.TZ;
  try {
    for (const tz of ['Asia/Kolkata', 'America/Los_Angeles', 'Pacific/Kiritimati', 'UTC']) {
      process.env.TZ = tz;
      const row = (d, h, m, mins, laptop = 'a') => ({ laptop, starts: at(2027, 1, d, h, m), ends: at(2027, 1, d, h, m) + mins * 60000 });
      const late = row(2, 23, 30, 25), after = row(3, 0, 15, 45);
      const soon = L.today([after, late], at(2027, 1, 2, 0, 5));
      assert.deepStrictEqual([soon.cards.map((c) => [c.row, c.running]), soon.next], [[[late, false]], after], tz + ' just after midnight');
      const now = L.today([late, after], at(2027, 1, 2, 23, 40));
      assert.deepStrictEqual([now.cards[0].running, now.next], [true, after], tz + ' running, just before midnight');
      const next = L.today([late, after], at(2027, 1, 3, 0, 0));
      assert.deepStrictEqual([next.cards.map((c) => c.row), next.next], [[after], null], tz + ' at midnight');
      // Two laptops have a card each; one laptop booked twice today has its earlier hours.
      const two = L.today([row(2, 15, 0, 60), row(2, 11, 0, 60), row(2, 12, 0, 60, 'b')], at(2027, 1, 2, 9));
      assert.deepStrictEqual(two.cards.map((c) => L.time(c.row.starts)), ['11:00\u00a0AM', '12:00\u00a0PM'], tz);
      const booked = L.bookedToday([{ ...after, state: 'held' }, { ...late, state: 'held' }, { ...row(2, 10, 0, 60), state: 'asked' }], at(2027, 1, 2, 9));
      assert.deepStrictEqual(booked.map((b) => L.time(b.starts)), ['11:30\u00a0PM'], tz);
      assert.strictEqual(L.fromToday({ name: 'Lin', starts: at(2027, 1, 2, 16) }, at(2027, 1, 2, 9)), 'Lin has it from 4:00\u00a0PM.');
      assert.strictEqual(L.fromToday({ name: 'Lin', starts: at(2027, 1, 3, 0, 15) }, at(2027, 1, 2, 23, 50)), '');
    }
  } finally {
    if (zone === undefined) delete process.env.TZ; else process.env.TZ = zone;
  }
});

test('a state the pages do not know is not ready', () => assert.strictEqual(L.state('something new').word, 'Not ready'));

test('the line under a recording on Today: laptop, weekday date, sections', () => {
  const now = new Date(2027, 0, 2, 9).getTime(), at = new Date(2026, 11, 31, 11).getTime();
  assert.equal(L.recLine({ device: 'Lab-01', started: at, sections: 3 }, now), 'Lab-01 \u00b7 Thu 31 Dec \u00b7 3 sections');
  assert.equal(L.recLine({ started: at, sections: 1 }, now), 'Thu 31 Dec \u00b7 1 section');
  assert.equal(L.recLine({ device: 'Lab-01', started: at, sections: 0 }, now), 'Lab-01 \u00b7 Thu 31 Dec');
});

test('Recordings: whose, and a search in names, laptops, people and notes', () => {
  const mine = { title: 'Checkout test - Tester 1', device: 'Lab-01', notes: 'stuck at the coupon box' };
  const theirs = { title: 'Sign-up form - Tester 2', device: 'Lab-02', mine: false, owner: { name: 'Grace Hopper' } };
  assert.ok(L.recMatches(mine, 'all', '') && L.recMatches(mine, 'mine', 'coupon lab-01') && !L.recMatches(mine, 'shared', ''));
  assert.ok(L.recMatches(theirs, 'shared', 'grace sign-up') && !L.recMatches(theirs, 'mine', '') && !L.recMatches(theirs, 'all', 'coupon'));
  assert.deepStrictEqual(L.recNone('all', ' x ')[0], 'No recording matches \u201cx\u201d.');
  assert.deepStrictEqual(L.recNone('shared', ''), ['Nothing here yet', 'What people share with you shows up here.']);
});
