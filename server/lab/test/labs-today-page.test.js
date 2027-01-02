'use strict';
// LA13 and LA14 in a hidden browser: Today for somebody who books and for an admin, and Start session from Admin, Laptops.
const test = require('node:test');
const assert = require('node:assert/strict');
const { studio, must, emailOf, HOUR } = require('./helpers-live');
const { browser, CHROME } = require('./helpers-browser');

// A zone in which it is about noon now, so that "later today" is today whenever this runs. It is not the zone node runs in.
const off = 12 - new Date().getUTCHours();
const ZONE = off === 0 ? 'UTC' : 'Etc/GMT' + (off > 0 ? '-' + off : '+' + -off);

test('Today shows one’s own bookings, or who booked today to an admin; an admin starts from Admin, Laptops', { skip: !CHROME && 'no Chrome here', timeout: 180000 }, async (t) => {
  const s = await studio({ laptops: 2 });
  const { w, place } = s;
  const b = await browser();
  t.after(async () => { await b.close(); await w.close(); });
  w.clock.now = Date.now();
  const beat = async () => { for (const l of s.laptops) must(await require('./helpers-live').here(l)); };
  await beat();
  const pageOf = async (who) => { const p = await b.page({ who }); await p.zone(ZONE); return p; };
  const book = async (who, laptop, from, to) => must(await w.call('ada', 'POST', `/api/labs/${place}/schedule`, { email: emailOf(who), laptops: [s.ids[laptop]], days: [{ starts: w.clock.now + from, ends: w.clock.now + to }] }));
  const today = async (p) => { await p.goto(w.base + '/'); await p.until('/Recordings of your sessions show here\\./.test(document.body.innerText)'); return p.text(); };
  const errors = (p) => p.errors.filter((e) => !/ERR_BLOCKED|heresay/i.test(e));

  const ada = await pageOf('ada'), sam = await pageOf('sam'), lin = await pageOf('lin');
  assert.match(await today(ada), /Booked today[\s\S]*Nobody has booked a laptop today\./);
  assert.match(await today(sam), /Nothing booked today[\s\S]*Ask for a laptop to run a test\./);
  assert.equal(await sam.has('Ask for a laptop'), true);

  await book('sam', 1, 3 * HOUR, 4 * HOUR);
  await book('lin', 0, -60000, HOUR);
  let text = await today(sam);
  assert.match(text, /Lab-02[\s\S]*You can start at \d+:\d\d [AP]M\./);
  assert.match(text, /Booked/);
  assert.doesNotMatch(text, /Nothing booked today|My bookings|My laptops today|Ask to use/);
  assert.equal(await sam.has('Start session'), false);
  assert.equal(await sam.eval('!!document.querySelector(".lb-lead button[aria-label^=\\"Cancel Lab-02\\"]")'), true);

  text = await today(lin);
  assert.match(text, /Lab-01[\s\S]*Yours until \d+:\d\d [AP]M/);
  assert.match(text, /Ready/);
  assert.equal(await lin.eval('new URL(document.querySelector(".lb-lead a.btn").href).searchParams.get("laptop")'), s.ids[0]);

  text = await today(ada);
  assert.match(text, /Booked today[\s\S]*Lin[\s\S]*Lab-01[\s\S]*Sam[\s\S]*Lab-02/);
  assert.doesNotMatch(text, /Nothing booked|Ask for|Ask to use|Nobody has booked/);
  assert.equal(await ada.has('Start session'), false);
  assert.equal(await ada.has('Cancel booking'), false);
  assert.equal(await ada.has('Open laptops'), true);

  // The request page offers an admin nothing to book.
  await ada.goto(w.base + '/request/?place=' + place);
  await ada.until('/You can use any free laptop/.test(document.body.innerText)');
  assert.equal(await ada.has('Book'), false);

  await beat();
  await ada.goto(w.base + '/admin/?place=' + place + '&tab=laptops');
  await ada.until('document.querySelectorAll("li.lb-lap").length === 2');
  assert.equal(await ada.has('Start session on Lab-01'), false, 'Lin has it now');
  assert.equal(await ada.has('Start session on Lab-02'), true);
  text = await ada.text();
  assert.match(text, /Booked[\s\S]*Lin, until \d+:\d\d [AP]M\./);
  assert.match(text, /Sam has it from \d+:\d\d [AP]M\./);
  assert.match(text, /Free/);
  await ada.click('Start session on Lab-02');
  await ada.until('!!document.querySelector(".lv-pick input")');
  assert.equal(await ada.eval('[...document.querySelectorAll(".lv-pick input")].filter((i) => i.checked).map((i) => i.getAttribute("aria-label")).join()'), 'Use Lab-02');
  assert.match(await ada.text(), /Sam has it from \d+:\d\d [AP]M/);
  for (const p of [ada, sam, lin]) assert.deepEqual(errors(p), []);
});
