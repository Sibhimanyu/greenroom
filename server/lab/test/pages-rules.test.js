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
  assert.strictEqual(L.hoursLabel([{ starts: at(2027, 1, 4, 10), ends: at(2027, 1, 4, 13) }, { starts: at(2027, 1, 5, 10), ends: at(2027, 1, 5, 13) }]), '10:00 to 13:00');
  assert.strictEqual(L.hoursLabel([{ starts: at(2027, 1, 4, 10), ends: at(2027, 1, 4, 13) }, { starts: at(2027, 1, 5, 11), ends: at(2027, 1, 5, 13) }]), 'Different each day');
});

test('a week starts on Monday', () => {
  assert.strictEqual(L.weekStart(NOW), at(2026, 12, 28));
  assert.strictEqual(L.weekStart(at(2027, 1, 3, 23)), at(2026, 12, 28));
  assert.strictEqual(L.weekLabel(at(2026, 12, 28)), '28 Dec 2026 to 3 Jan 2027');
});

test('a laptop line for somebody asking never has a name', () => {
  const lap = { state: 'in_use', freeAt: at(2026, 12, 31, 12), now: { name: 'Lin', email: 'lin@example.com' } };
  assert.strictEqual(L.freeLine(lap, NOW), 'Free from 12:00 today.');
  assert.strictEqual(L.state('something new').word, 'Not ready');
});

test('an admin row says who has it, or what comes next', () => {
  const busy = L.adminLaptop({ laptop: 'a', state: 'in_use', online: true, now: { name: 'Lin', ends: at(2026, 12, 31, 12) } }, [], NOW);
  assert.strictEqual(busy.line, 'Lin, until 12:00.');
  const free = L.adminLaptop({ laptop: 'a', state: 'free', online: true }, [{ laptop: 'a', state: 'held', starts: at(2027, 1, 1, 10) }], NOW);
  assert.strictEqual(free.line, 'Free. Next booking Fri 1 Jan, 10:00.');
  assert.strictEqual(L.adminLaptop({ state: 'not_ready', online: false, seen: NOW - 2 * 3600e3 }, null, NOW).line, 'Last seen 2 hours ago.');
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
  assert.strictEqual(L.cancelWords(b, 'Corner', 'ada@example.com'), 'Lin: Corner, Mon 4 Jan, 10:00 to 13:00. They get an email, and somebody else can then book the time.');
  assert.match(L.cancelWords(b, 'Corner', 'Lin@example.com'), /^Your booking: Corner.*Only this one time/);
});
