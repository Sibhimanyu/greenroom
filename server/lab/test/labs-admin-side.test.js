'use strict';
// LA14: Admin's side list on a wide window, tabs on a narrow one, and Lab settings after them.
const test = require('node:test');
const assert = require('node:assert/strict');
const { studio } = require('./helpers-live');
const { browser, CHROME } = require('./helpers-browser');

test('Lab settings holds Rename and Delete; a side list when wide, tabs when not', { skip: !CHROME && 'no Chrome here', timeout: 180000 }, async (t) => {
  const s = await studio({ laptops: 1 });
  const b = await browser();
  t.after(async () => { await b.close(); await s.w.close(); });
  const p = await b.page({ who: 'ada', width: 1440 });
  await p.goto(s.w.base + '/admin/?place=' + s.place + '&tab=people');
  await p.until('/Owner/.test(document.body.innerText)');
  const dir = () => p.eval('getComputedStyle(document.querySelector(".lb-subnav")).flexDirection');
  assert.equal(await dir(), 'column');
  assert.doesNotMatch(await p.text(), /This lab|Delete lab|Rename lab/);
  await p.click('Lab settings');
  await p.until('!!document.querySelector("dialog.lb input[aria-label=\\"Lab name\\"]")');
  assert.match(await p.text(), /The owner hands over ownership first\.[\s\S]*Delete this lab/);
  assert.equal(await p.has('Rename', 'dialog'), true);
  assert.equal(await p.has('Delete lab', 'dialog'), true);
  assert.equal(await p.has('Leave', 'dialog'), false);
  await p.click('Done', 'dialog');
  await p.size(800, 900);
  assert.equal(await dir(), 'row');
  assert.equal(await p.eval('document.documentElement.scrollWidth <= innerWidth'), true);
  assert.deepEqual(p.errors.filter((e) => !/ERR_BLOCKED|heresay/i.test(e)), []);
});
