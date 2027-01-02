// The side panel in a hidden browser (CR47, CR49): Heatmap asks the laptop and draws, Laptop sends its commands, Chat writes to one person.
'use strict';
const test = require('node:test');
const assert = require('node:assert');
const { studio } = require('./helpers-live');
const { browser, laptops, sleep } = require('./helpers-browser');

test('heatmap, laptop commands and a private message', { timeout: 90000 }, async (t) => {
  const s = await studio({ laptops: 1 });
  await s.begin();
  const b = await browser();
  let fakes;
  t.after(async () => { if (fakes) await fakes.stop(); await b.close(); await s.w.close(); });
  s.extras = [{ caps: ['draw', 'heat', 'ask', 'identify'], commands: ['power.lock', 'power.restart', 'display.appearance', 'test.prepare', 'test.finish'] }];
  fakes = await laptops(b, s);
  const ada = await b.page({ who: 'ada' });
  await ada.goto(s.w.base + '/live/?id=' + s.id);
  await ada.until('!!document.querySelector(".lv-row [data-k=\\"draw\\"]")', 30000);
  const part = (k) => ada.eval(`document.querySelector('.lv-segs [data-k="seg${k}"]').click()`);
  const press = (k) => ada.eval(`document.querySelector('.lv-side [data-k="${k}"]').click()`);
  const sent = async (type) => (await fakes.got()).filter((x) => x.msg.type === type).map((x) => x.msg);
  const say = (m) => fakes.tab.eval(`(() => { for (const p of window.fake.peers.values()) p.channels.keys.readyState === 'open' && p.channels.keys.send(${JSON.stringify(JSON.stringify(m))}); })()`);

  await part('heat');
  assert.deepEqual(await sent('heat'), [], 'nothing is asked until a switch goes on');
  await press('heatclicks');
  await sleep(300);
  assert.deepEqual((await sent('heat')).map((m) => m.on), [true]);
  await say({ type: 'heat.click', t: 5, x: 0.5, y: 0.5 });
  await sleep(300);
  assert.equal(await ada.eval('document.querySelector(".lv-heat").hidden'), false);
  assert.equal(await ada.eval('document.querySelector(".lv-legend").innerText.trim()'), 'Clicks');
  await press('heatclicks');
  await sleep(300);
  assert.deepEqual((await sent('heat')).map((m) => m.on), [true, false]);
  assert.equal(await ada.eval('document.querySelector(".lv-heat").hidden'), true);

  await part('laptop');
  await press('lock');
  await press('restart');
  await sleep(200);
  assert.deepEqual((await sent('command')).map((m) => m.name), ['power.lock'], 'restart asks first');
  await ada.click('Restart Lab-01', 'dialog');
  await sleep(300);
  const restart = (await sent('command')).at(-1);
  assert.deepEqual([restart.name, restart.confirm.length >= 8], ['power.restart', true]);

  await part('crew');
  await press('tabchat');
  await ada.eval('document.querySelector(".lv-to button").click()');
  await ada.eval('[...document.querySelectorAll(".lv-to [role=menuitem]")].find((x) => /Grace/i.test(x.innerText)).click()');
  await ada.until('document.querySelector(".lv-sidenote").textContent === "Private. Not saved, gone when the session ends."');
  await ada.eval('document.querySelector(".lv-say2 input").value = "a quiet word"; document.querySelector(".lv-say2").requestSubmit()');
  await ada.until('!!document.querySelector(".lv-feed li.private")', 30000);
  assert.match(await ada.eval('document.querySelector(".lv-feed li.private").innerText'), /You to Grace[\s\S]*private[\s\S]*a quiet word/);
  // Closing Chat puts To back to Everyone.
  await press('tabnote');
  await press('tabchat');
  assert.match(await ada.eval('document.querySelector(".lv-to button").innerText'), /Everyone/);
  assert.deepEqual(ada.errors.filter((e) => !/ERR_BLOCKED|heresay/i.test(e)), []);
});
