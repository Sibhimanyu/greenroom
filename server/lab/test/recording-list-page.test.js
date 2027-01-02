// Recordings: the picture an uploaded recording gets, its notes found by search, and who is told them (a hidden browser).
'use strict';
const test = require('node:test');
const assert = require('node:assert');
const { must } = require('./helpers-live');
const { setup, upload } = require('./helpers-recording');
const { browser, CHROME } = require('./helpers-browser');

test('Recordings: picture, All / Mine / Shared with me, search by notes', { skip: !CHROME && 'no Chrome here', timeout: 120000 }, async (t) => {
  const s = await setup();
  let b = null;
  t.after(async () => { if (b) await b.close(); await s.close(); });
  b = await browser();
  await s.begin();
  const take = await s.record(0);
  must(await s.do('ada', 'say', { kind: 'note', text: 'stuck at the coupon box', laptop: s.ids[0] }));
  s.w.tick(20000); await s.beat(); await s.stop(0);
  await upload(s, take);
  const ada = await b.page({ who: 'ada' });
  await ada.goto(s.w.base + '/recordings/');
  // The laptop's own still, through the same rights as the video.
  const got = await ada.eval("(async () => { const list = await (await fetch('/api/lab/sessions', { headers: { 'X-Greenroom': '1' } })).json(); const x = list.sessions[0]; const r = await fetch(x.cloud.thumb); return [x.notes, r.status, r.headers.get('content-type'), (await r.arrayBuffer()).byteLength]; })()");
  assert.deepStrictEqual(got, ['stuck at the coupon box', 200, 'image/jpeg', 500]);
  await ada.until("document.querySelector('.lb-find') && !document.querySelector('.lb-find').hidden");
  const type = (words) => ada.eval(`(() => { const i = document.querySelector('.lb-search input'); i.value = ${JSON.stringify(words)}; i.dispatchEvent(new Event('input')); })()`);
  await type('coupon');
  await ada.until("document.querySelectorAll('.lb-rc').length === 1");
  await type('nothing like it');
  await ada.until("/No recording matches/.test(document.body.innerText)");
  await type('');
  await ada.click('Shared with me', '.lb-find');
  await ada.until("/What people share with you shows up here/.test(document.body.innerText)");
  assert.deepStrictEqual(ada.errors.filter((e) => !/ERR_BLOCKED|heresay/i.test(e)), []);
});
