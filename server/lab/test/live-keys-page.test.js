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

test('the clipboard and the further power choices: only what the laptop lists, asked first where the Mac asks, nothing of the clipboard kept', { skip: !CHROME && 'no Chrome here', timeout: 120000 }, async (t) => {
  const s = await studio({ laptops: 1 });
  s.extra = { caps: [], commands: ['power.lock', 'power.sleep', 'power.restart', 'power.display_sleep', 'power.log_out', 'power.shutdown', 'power.keep_awake', 'clipboard.set', 'clipboard.get'],
    results: { 'clipboard.get': { text: 'from the laptop' }, 'clipboard.set': {} } };
  await s.begin();
  let b = null, fakes = null;
  t.after(async () => { if (fakes) await fakes.stop(); if (b) await b.close(); await s.w.close(); });
  b = await browser();
  fakes = await laptops(b, s);
  const p = await b.page({ who: 'ada' });
  await p.goto(s.w.base + '/live/?id=' + s.id);
  await p.until('!!document.querySelector(".lv-screen") && document.querySelector(".lv-screen").videoWidth > 0', 40000);
  // Never the clipboard of the machine the test runs on.
  await p.eval(`window.held = { mine: 'from the crew', got: null }; Object.defineProperty(navigator, 'clipboard', { configurable: true, value: { readText: async () => window.held.mine, writeText: async (x) => { window.held.got = x; } } })`);
  await p.click('Laptop', '.lv-side');
  await p.until('!!document.querySelector("[data-k=\\"powermore\\"]")');
  const press = (k) => p.eval(`document.querySelector('[data-k="${k}"]').click()`);
  const commands = async () => (await fakes.got()).map((x) => x.msg).filter((m) => m.type === 'command' && /^(power|clipboard)\./.test(m.name));
  const pick = async (label) => { await press('powermore'); await p.click(label); };

  await pick('Sleep display');
  for (const [label, words, yes] of [['Shut down\u2026', 'somebody turns it on', 'Shut down Lab-01'], ['Log out\u2026', 'somebody logs in', 'Log out Lab-01']]) {
    await pick(label);
    await p.until(`/${words}/.test(document.body.innerText)`);
    assert.strictEqual((await commands()).some((m) => m.confirm), yes.startsWith('Log out'), 'nothing goes out before the yes');
    await p.click(yes, 'dialog');
    await sleep(300);
  }
  await pick('Keep awake during session');
  await sleep(300);
  assert.deepStrictEqual((await commands()).map((m) => [m.name, m.on === true, /^.{8,}$/.test(m.confirm || '')]),
    [['power.display_sleep', false, false], ['power.shutdown', false, true], ['power.log_out', false, true], ['power.keep_awake', true, false]]);

  await press('control');
  await p.until('!!document.querySelector("[data-k=\\"keys\\"]")');
  assert.match(await p.eval('document.querySelector("[data-k=\\"keys\\"]").innerText'), /Keys, text and clipboard/);
  await press('keys');
  await p.click('Send clipboard', 'dialog');
  await p.until('/Your clipboard is now on Lab-01/.test(document.body.innerText)');
  await press('keys');
  await p.click('Get clipboard', 'dialog');
  await p.until('window.held.got === "from the laptop"');
  assert.deepStrictEqual((await commands()).filter((m) => m.name.startsWith('clipboard.')).map((m) => [m.name, m.text || '']), [['clipboard.set', 'from the crew'], ['clipboard.get', '']]);
  assert.doesNotMatch(await p.eval('document.body.innerText + JSON.stringify(localStorage) + JSON.stringify(sessionStorage)'), /from the (crew|laptop)/);
  assert.deepStrictEqual(p.errors.filter((e) => !/ERR_BLOCKED|heresay/i.test(e)), []);
});
