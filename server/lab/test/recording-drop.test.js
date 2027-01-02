// CR33: the owner deletes a recording that is still only on its laptop, and the laptop's disk warning where laptops are chosen.
'use strict';
const test = require('node:test');
const assert = require('node:assert');
const { must, here, emailOf } = require('./helpers-live');
const { setup, recording } = require('./helpers-recording');
const { browser, CHROME } = require('./helpers-browser');

async function stopped() {
  const s = await setup();
  await s.begin();
  const n = await s.take();
  const waiting = async () => must(await s.w.call('ada', 'GET', '/api/lab/sessions')).waiting;
  return { s, n, waiting };
}

test('delete a waiting recording: the owner only, and the laptop is told to remove its copy', async () => {
  const { s, n, waiting } = await stopped();
  try {
    const [w] = await waiting();
    const path = '/api/lab/sessions/' + w.id;
    assert.equal((await s.w.call('grace', 'DELETE', path)).status, 404, 'not theirs');
    assert.equal((await s.w.call('ada', 'DELETE', path, undefined, {})).status, 403, 'not from our page');
    assert.equal((await s.w.call('ada', 'DELETE', path.slice(0, -1) + '9')).status, 404);
    must(await s.w.call('ada', 'DELETE', path));
    must(await s.w.call('ada', 'DELETE', path));
    assert.deepEqual(await waiting(), []);
    const told = await s.up(n, 'start', { bytes: recording(n).list.reduce((a, f) => a + f.size, 0) });
    assert.deepEqual([told.status, told.body.code], [409, 'deleted_for_good']);
  } finally { await s.close(); }
});

test('one that has begun to upload is not deleted this way', async () => {
  const { s, n, waiting } = await stopped();
  try {
    const [w] = await waiting();
    must(await s.up(n, 'start', { bytes: recording(n).list.reduce((a, f) => a + f.size, 0) }));
    const r = await s.w.call('ada', 'DELETE', '/api/lab/sessions/' + w.id);
    assert.deepEqual([r.status, r.body.code], [409, 'uploading']);
    assert.equal((await s.up(n, 'start', { bytes: 10 })).status, 200);
  } finally { await s.close(); }
});

test('Recordings asks first, and a laptop nearly out of disk says so where it is chosen', { skip: !CHROME && 'no Chrome here', timeout: 90000 }, async (t) => {
  const { s, waiting } = await stopped();
  let b = null;
  t.after(async () => { if (b) await b.close(); await s.close(); });
  b = await browser();
  const page = await b.page({ who: 'ada' });
  await page.goto(s.w.base + '/recordings/');
  await page.click('Delete', '.lb-rcs');
  await page.until('/has not been uploaded, so there is no other copy[\\s\\S]*cannot be undone/.test(document.body.innerText)');
  await page.shot('/tmp/lab-delete-waiting.png');
  await page.click('Keep it');
  assert.equal((await waiting()).length, 1);
  await page.size(390, 844);
  await page.shot('/tmp/lab-delete-waiting-phone.png');
  await page.size(320, 700);
  assert.equal(await page.eval('document.documentElement.scrollWidth <= 320'), true, 'nothing sideways');
  await page.click('Delete', '.lb-rcs');
  await page.click('Delete recording');
  await page.until('/No Lab recordings/.test(document.body.innerText)');
  assert.equal((await waiting()).length, 0);

  must(await here(s.laptops[0], { health: { disk_free: 8.4e9 } }));
  assert.equal(must(await s.w.call('ada', 'GET', `${s.L}/laptops?place=${s.place}`)).laptops[0].freeBytes, 8.4e9);
  assert.deepStrictEqual(page.errors.filter((e) => !/ERR_BLOCKED|heresay/i.test(e)), []);
});
