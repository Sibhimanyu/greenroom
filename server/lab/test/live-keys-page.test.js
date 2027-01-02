// The Laptop part's Keys and text, Type text and Wake screen, against a pretend laptop (a hidden browser).
'use strict';
const test = require('node:test');
const assert = require('node:assert');
const { studio } = require('./helpers-live');
const { browser, laptops, sleep, CHROME } = require('./helpers-browser');

test('keys, typed text and waking the screen reach the laptop as the Mac sends them', { skip: !CHROME && 'no Chrome here', timeout: 120000 }, async (t) => {
  const s = await studio({ laptops: 1 });
  s.extra = { caps: ['draw'], commands: ['power.lock', 'power.display_wake'] };
  await s.begin();
  let b = null, fakes = null;
  t.after(async () => { if (fakes) await fakes.stop(); if (b) await b.close(); await s.w.close(); });
  b = await browser();
  fakes = await laptops(b, s);
  const p = await b.page({ who: 'ada' });
  await p.goto(s.w.base + '/live/?id=' + s.id);
  await p.until('!!document.querySelector(".lv-screen") && document.querySelector(".lv-screen").videoWidth > 0', 40000);
  await p.click('Laptop', '.lv-side');
  await p.until('!!document.querySelector("[data-k=\\"powermore\\"]")');
  // No keys without control.
  assert.strictEqual(await p.eval('!!document.querySelector("[data-k=\\"keys\\"]")'), false);
  const press = (k) => p.eval(`document.querySelector('[data-k="${k}"]').click()`);
  await press('powermore');
  await p.click('Wake screen');
  await press('control');
  await p.until('!!document.querySelector("[data-k=\\"keys\\"]")');
  await press('keys');
  await p.click('Spotlight', 'dialog');
  await press('keys');
  await p.click('Type text\u2026', 'dialog');
  await p.click('Type it', 'dialog');
  await p.until('/Type something first/.test(document.body.innerText)');
  await p.eval(`document.querySelector('dialog textarea').value = 'Ok'`);
  await p.click('Type it', 'dialog');
  await sleep(500);
  const got = (await fakes.got()).map((x) => x.msg);
  assert.ok(got.some((m) => m.type === 'command' && m.name === 'power.display_wake'));
  assert.deepStrictEqual(got.filter((m) => m.type === 'control.key' && m.down).map((m) => [m.key, m.modifiers.join()]), [['Space', 'command'], ['o', 'shift'], ['k', '']]);
  assert.strictEqual(got.filter((m) => m.type === 'control.key' && !m.down).length, 3);
});
