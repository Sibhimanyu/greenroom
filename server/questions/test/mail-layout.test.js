'use strict';
// mail-layout.js: the one look of every email: the time zone words, escaping, the button and its fallback link.
const test = require('node:test');
const assert = require('node:assert/strict');
const ML = require('../appsail/mail-layout');
const R = require('../appsail/session-rules');
const SM = require('../appsail/share-mail');

const LINK = 'https://gr.test/join/#i=abc&x=1';

test('whenText: the inviter\'s own zone, a short name, 12-hour clock', () => {
  const t = Date.UTC(2026, 11, 23, 9, 30);   // 15:00 in India
  assert.equal(ML.whenText(t, 'Asia/Kolkata'), 'Wed 23 Dec 2026, 3:00 pm IST');
  assert.equal(ML.whenText(t, 'America/Los_Angeles'), 'Wed 23 Dec 2026, 1:30 am PST');
  assert.equal(ML.whenText(t, 'UTC'), 'Wed 23 Dec 2026, 9:30 am UTC');
  assert.match(ML.whenText(t, 'Europe/London'), /9:30 am GMT$/);
});

test('whenText: a bad or missing zone falls back to UTC', () => {
  const t = Date.UTC(2026, 11, 21, 14, 5);
  for (const bad of ['Mars/Olympus', '', undefined, null, 42, '../../etc', 'x'.repeat(200), '<b>', 'Asia/Kolkata; drop']) {
    assert.equal(ML.cleanZone(bad), 'UTC');
    assert.equal(ML.whenText(t, bad), 'Mon 21 Dec 2026, 2:05 pm UTC');
  }
  assert.equal(ML.cleanZone(' Asia/Tokyo '), 'Asia/Tokyo');
});

test('whenText: daylight saving moves the offset and the name', () => {
  const winter = Date.UTC(2026, 0, 15, 17, 0), summer = Date.UTC(2026, 6, 15, 17, 0);
  assert.equal(ML.whenText(winter, 'America/New_York'), 'Thu 15 Jan 2026, 12:00 pm EST');
  assert.equal(ML.whenText(summer, 'America/New_York'), 'Wed 15 Jul 2026, 1:00 pm EDT');
  assert.match(ML.whenText(winter, 'Europe/London'), /5:00 pm GMT$/);
  assert.match(ML.whenText(summer, 'Europe/London'), /6:00 pm BST$/);
});

test('layout: the button link and the pasted link are the same address; the logo comes from the link\'s origin', () => {
  const m = R.mailFor({ ownerName: 'Priya', title: 'Product Review', plannedAt: Date.UTC(2026, 11, 23, 9, 30), role: 'operator', link: LINK, tz: 'Asia/Kolkata' });
  const hrefs = [...m.html.matchAll(/href="([^"]+)"/g)].map((x) => x[1]);
  const esc = LINK.replace(/&/g, '&amp;');
  assert.ok(hrefs.length >= 2 && hrefs.every((h) => h === esc), 'every link is the invite link');
  assert.ok(m.html.includes('>' + esc + '</a>'), 'the fallback shows the same address');
  assert.ok(m.text.includes(LINK));
  assert.ok(m.html.includes('src="https://gr.test/mail/greenroom-mark-light.png"'));
  assert.match(m.html, /width="32" height="32" alt="Greenroom"/);
  assert.ok(/color-scheme: light only/.test(m.html) && !/prefers-color-scheme/.test(m.html), 'always light');
  assert.match(m.text, /3:00 pm IST/);
  assert.equal(m.subject, 'Priya invited you to run Product Review');
});

test('layout: everything typed is escaped, newlines never reach the subject, an unsafe link makes no button', () => {
  const m = R.mailFor({ ownerName: 'A<img src=x>\nBcc: evil', title: '"><script>alert(1)</script>', plannedAt: 0, role: 'presenter', link: LINK });
  assert.ok(!m.html.includes('<script>') && !m.html.includes('<img src=x>'));
  assert.ok(m.html.includes('&lt;script&gt;'));
  assert.ok(!/[\r\n]/.test(m.subject));
  const js = R.mailFor({ ownerName: 'A', title: 'T', plannedAt: 0, role: 'operator', link: 'javascript:alert(1)' });
  assert.ok(!js.html.includes('javascript:') && !/<a /.test(js.html));
  const s = SM.mailFor({ ownerName: 'Ada', title: '<b>x</b>', mode: 'edit', link: 'https://gr.test/a?b=1&c=2' });
  assert.ok(s.html.includes('&lt;b&gt;x&lt;/b&gt;') && s.html.includes('href="https://gr.test/a?b=1&amp;c=2"'));
  assert.match(s.text, /Can edit/);
});

test('layout: brand rules in the markup (no em dashes, lime never text, button text passes contrast)', () => {
  const mails = [R.mailFor({ ownerName: 'P', title: 'T', plannedAt: 1, role: 'moderator', link: LINK }), R.hostMailFor({ plannerName: 'P', title: 'T', plannedAt: 1, link: LINK }), SM.mailFor({ ownerName: 'P', title: 'T', mode: 'view', link: LINK })];
  for (const m of mails) {
    for (const part of [m.html, m.text, m.subject]) assert.ok(!/\u2014|\u2013/.test(part));
    assert.ok(!/color:\s*#78C000/i.test(m.html), 'lime is a fill only');
    assert.match(m.html, /background-color:#00401C/);   // --brand-deep, the web's primary button, white text
    assert.match(m.html, /Sent by Greenroom on behalf of P\. If you were not expecting this, you can ignore it\./);
  }
});

test('host mail: the Host role line and the download link for someone with no Mac app, in both parts', () => {
  const m = R.hostMailFor({ plannerName: 'Priya', title: 'Product Review', plannedAt: Date.UTC(2026, 11, 23, 9, 30), link: 'https://gr.test/app/scheduled/', tz: 'Asia/Kolkata' });
  assert.equal(m.subject, 'Priya asked you to host Product Review');
  assert.ok(m.text.includes('You start the session from Greenroom on your Mac.'));
  assert.ok(m.html.includes('You start the session from Greenroom on your Mac.'));
  assert.ok(m.html.includes("Don't have Greenroom yet?") || m.html.includes('Don&#39;t have Greenroom yet?'));
  assert.ok(m.html.includes('>Download it for Mac</a>') && m.html.includes('href="' + R.DOWNLOAD_URL + '"'));
  assert.ok(m.text.includes("Don't have Greenroom yet? Download it for Mac: " + R.DOWNLOAD_URL));
});
