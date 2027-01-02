// Today says where a recording that is not up yet is, in the words of Recordings (a hidden browser).
'use strict';
const test = require('node:test');
const assert = require('node:assert');
const { must } = require('./helpers-live');
const { setup, recording } = require('./helpers-recording');
const { browser, CHROME } = require('./helpers-browser');

test('Today: a recording on its way says so', { skip: !CHROME && 'no Chrome here', timeout: 120000 }, async (t) => {
  const s = await setup();
  // Registered before the browser: one that does not start must not leave the server running.
  let b = null;
  t.after(async () => { if (b) await b.close(); await s.close(); });
  b = await browser();
  await s.begin();
  must(await s.do('ada', 'record', { laptops: [s.ids[0]], on: true }));
  const n = (await s.agent(0)).session.take;
  await s.agent(0, { rec: { session: s.id, take: n, state: 'on' } });
  s.w.tick(20000); await s.beat(); await s.stop(0);
  must(await s.up(n, 'start', { bytes: recording(n).list.reduce((a, f) => a + f.size, 0) }));
  const ada = await b.page({ who: 'ada' });
  await ada.goto(s.w.base + '/');
  await ada.until('/My recordings[\\s\\S]*Uploading/.test(document.body.innerText)');
  await ada.shot('/tmp/lab-today-upload.png');
  assert.deepStrictEqual(ada.errors.filter((e) => !/ERR_BLOCKED|heresay/i.test(e)), []);
});
