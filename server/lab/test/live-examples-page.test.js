// The session page takes the laptop's examples (Lab/Agent/protocol-examples/laptop-to-page.json) as they are written, the bad ones too.
'use strict';
const test = require('node:test');
const assert = require('node:assert');
const fs = require('node:fs');
const path = require('node:path');
const { studio } = require('./helpers-live');
const { browser, laptops, sleep } = require('./helpers-browser');

const back = JSON.parse(fs.readFileSync(path.join(__dirname, '../../../Lab/Agent/protocol-examples/laptop-to-page.json'), 'utf8'));
const good = (pick) => back.good.find(pick);
const of = (type) => good((m) => m.type === type);

test('heat, command.result, device.info and test.progress from the examples', { timeout: 90000 }, async (t) => {
  const s = await studio({ laptops: 1 });
  await s.begin();
  const b = await browser();
  let fakes;
  t.after(async () => { if (fakes) await fakes.stop(); await b.close(); await s.w.close(); });
  s.extras = [{ caps: ['heat'], commands: ['power.lock', 'power.sleep', 'test.prepare'] }];
  fakes = await laptops(b, s);
  const ada = await b.page({ who: 'ada' });
  await ada.goto(s.w.base + '/live/?id=' + s.id);
  await ada.until('!!document.querySelector(\'.lv-segs [data-k="seglaptop"]\')', 30000);
  const q = (sel) => `document.querySelector('${sel}')`;
  const press = async (k) => { await ada.until('!!' + q(`[data-k="${k}"]`), 30000); await ada.eval(q(`[data-k="${k}"]`) + '.click()'); };
  const say = async (text) => { await fakes.tab.eval(`(() => { for (const p of window.fake.peers.values()) p.channels.keys && p.channels.keys.readyState === 'open' && p.channels.keys.send(${JSON.stringify(text)}); })()`); await sleep(150); };
  const give = (m) => say(JSON.stringify(m));
  const side = () => ada.eval(q('.lv-side') + '.innerText');
  const commands = async () => (await fakes.got()).filter((x) => x.msg.type === 'command').map((x) => x.msg);
  await fakes.tab.until('[...window.fake.peers.values()].some((p) => p.channels.keys && p.channels.keys.readyState === "open")', 30000);
  await sleep(1000);

  for (const m of back.bad) await say(m.text);
  await press('seglaptop');
  await give(of('device.levels'));
  await give(of('device.info'));
  await ada.until(q('.lv-side') + '.innerText.includes("Battery 80%")');
  assert.deepEqual(await ada.eval('[...document.querySelectorAll(".lv-level output")].map((o) => o.textContent)'), ['50%', '80%']);
  await press('details');
  await ada.until('!!document.querySelector("dialog")');
  assert.match(await ada.eval(q('dialog') + '.innerText'), /MacBook Air[\s\S]*27\.0/);
  await ada.click('Done', 'dialog');

  // A result answers the command with its id: a good one says nothing, a failed one says the laptop's reason.
  await press('lock');
  await sleep(200);
  await give({ ...good((m) => m.type === 'command.result' && m.ok), request_id: (await commands()).at(-1).request_id });
  assert.equal(await ada.eval('document.body.innerText.includes("This device cannot do that.")'), false);
  await press('lock');
  await sleep(200);
  await give({ ...good((m) => m.type === 'command.result' && !m.ok), request_id: (await commands()).at(-1).request_id });
  await ada.until('document.body.innerText.includes("This device cannot do that.")');

  await press('segtest');
  await give(of('test.progress'));
  assert.match(await side(), /quit apps \(1 of 3\)/);

  await press('segheat');
  await press('heatclicks');
  await sleep(300);
  for (const m of back.good.filter((x) => x.type.startsWith('heat.') && x.type !== 'heat.reset')) await give(m);
  await sleep(300);
  assert.match(await side(), /2 clicks/);
  await give(of('heat.reset'));
  await sleep(300);
  assert.match(await side(), /0 clicks/);
  assert.deepEqual(ada.errors.filter((e) => !/ERR_BLOCKED|heresay/i.test(e)), []);
});
