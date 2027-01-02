'use strict';
// "Times of day" (docs/specs/lab-same.md): every time a person reads is 12-hour, on the pages and in the emails.
const test = require('node:test');
const assert = require('node:assert/strict');
const L = require('../web/lab-rules');
const R = require('../web/live/live-rules');
const W = require('../web/upload-words');
const M = require('../appsail/labs-mail');

const at = (h, m) => new Date(2027, 0, 4, h, m).getTime();
const plain = (s) => s.replace(/\u00a0/g, ' ');

test('pages: midnight, noon, and a day’s end', () => {
  assert.equal(L.time(at(0, 0)), '12:00\u00a0AM');
  assert.equal(L.time(at(0, 30)), '12:30\u00a0AM');
  assert.equal(L.time(at(9, 5)), '9:05\u00a0AM');
  assert.equal(L.time(at(12, 0)), '12:00\u00a0PM');
  assert.equal(L.time(at(20, 0)), '8:00\u00a0PM');
  assert.equal(L.time(at(23, 59)), '11:59\u00a0PM');
  assert.equal(L.end(at(23, 59)), 'midnight');
  assert.equal(L.end(at(0, 0)), 'midnight');
  assert.equal(L.end(at(12, 0)), '12:00\u00a0PM');
  assert.equal(R.timeOfDay(at(16, 0)), '4:00\u00a0PM');
  // A chat message or anything else at the day's last minute is a time like any other.
  for (const f of [R.timeOfDay, W.time]) assert.equal(f(at(23, 59)), '11:59\u00a0PM');
  assert.equal(L.hoursLabel([{ starts: at(16, 0), ends: at(23, 59) }]), '4:00\u00a0PM to midnight');
});

test('pages: the choices of a time list', () => {
  assert.deepEqual([0, 30, 720, 1230, 1439, 1440].map(L.clock).map(plain), ['12:00 AM', '12:30 AM', '12:00 PM', '8:30 PM', 'midnight', 'midnight']);
});

test('emails: the same form, in the sender’s time zone', () => {
  const utc = (d, h, m) => Date.UTC(2027, 0, d, h, m);
  const mail = (rows) => M.mailFor('approved', { lab: 'Lab', rows, link: 'https://lab.example.com/x', tz: 'UTC' }).text;
  assert.match(plain(mail([{ starts: utc(4, 0, 0), ends: utc(4, 12, 0) }])), /Mon 4 Jan 2027, 12:00 AM UTC to 12:00 PM UTC/);
  assert.match(plain(mail([{ starts: utc(4, 16, 0), ends: utc(4, 23, 59) }])), /4:00 PM UTC to midnight UTC/);
  assert.match(mail([{ starts: utc(4, 16, 0), ends: utc(4, 17, 0) }]), /4:00\u00a0PM/);
});
