// The arrow beside Record in a hidden browser: its switches, and what Record then sends.
'use strict';
const test = require('node:test');
const assert = require('node:assert');
const { studio, here } = require('./helpers-live');
const { browser, laptops, sleep } = require('./helpers-browser');

test('camera and microphone switches beside Record', { timeout: 90000 }, async (t) => {
  const s = await studio({ laptops: 2 });
  await s.begin();
  assert.equal((await here(s.laptops[0], { live: 1, microphone: 1 })).status, 200);
  const b = await browser();
  let fakes;
  t.after(async () => { if (fakes) await fakes.stop(); await b.close(); await s.w.close(); });
  s.extras = [{ caps: ['draw', 'microphone'] }, { caps: ['draw'] }];
  fakes = await laptops(b, s);
  const ada = await b.page({ who: 'ada' });
  await ada.goto(s.w.base + '/live/?id=' + s.id);
  const q = (sel) => `document.querySelector('${sel}')`;
  const press = (k) => ada.eval(q(`[data-k="${k}"]`) + '.click()');
  await ada.until('!!' + q('.lv-row [data-k="recmore"]') + ' && !!' + q('[data-k="recmic"]'), 30000);
  assert.equal(await ada.eval(q('.lv-recpop') + '.hidden'), true);
  await press('recmore');
  await press('reccamera');
  await press('recmic');
  assert.equal(await ada.eval(q('.lv-recpop') + '.hidden'), false, 'the card stays open while its switches are pressed');
  await ada.key('keyDown', 'Escape', 'Escape', { windowsVirtualKeyCode: 27 });
  assert.equal(await ada.eval(q('.lv-recpop') + '.hidden'), true);
  await press('rec');
  await sleep(500);
  const first = (await s.agent(0)).session;
  assert.deepEqual([first.record, first.camera, first.microphone], [true, false, false]);

  // A laptop that cannot leave the microphone out is offered the camera only, and is never asked to.
  await ada.click('Lab-02');
  await ada.until('!!' + q('[data-k="reccamera"]') + ' && !' + q('[data-k="recmic"]'), 30000);
  await press('rec');
  await sleep(500);
  const second = (await s.agent(1)).session;
  assert.deepEqual([second.record, second.camera, 'microphone' in second], [true, false, false]);
  assert.deepEqual(ada.errors.filter((e) => !/ERR_BLOCKED|heresay/i.test(e)), []);
});
