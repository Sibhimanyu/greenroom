'use strict';
// Sections on the live page (docs/specs/lab-web.md LW9) in a headless Chrome, with a pretend laptop. Skipped without Chrome.
const test = require('node:test');
const assert = require('node:assert/strict');
const { studio, emailOf, must } = require('./helpers-live');
const { CHROME, browser, laptops, sleep } = require('./helpers-browser');

const BOX = 'document.querySelector(".lv-secin")';
const typing = `!!${BOX} && !${BOX}.hidden && document.activeElement === ${BOX}`;
const shown = 'document.querySelector("button.lv-secname:not([hidden])")';

test('a section is added, named across polls, renamed and removed, and what is typed never reaches the laptop', { skip: !CHROME && 'no Chrome here', timeout: 120000 }, async (t) => {
  const s = await studio({ laptops: 2 });
  const b = await browser();
  let fakes = null;
  t.after(async () => { if (fakes) await fakes.stop(); await b.close(); await s.w.close(); });
  await s.begin();
  fakes = await laptops(b, s);
  const ada = await b.page({ who: 'ada' });
  const names = async (i = 0) => ((await s.laptop(i)).sections || []).map((x) => x.name);
  const enter = (more = {}) => ada.key('keyDown', 'Enter', 'Enter', { windowsVirtualKeyCode: 13, ...more });
  const type = async (words) => { for (const c of words) await ada.key('keyDown', c, 'Key' + c.toUpperCase(), { text: c }); };
  const press = (label) => ada.eval(`[...document.querySelectorAll('.lv-secmenu [role="menuitem"]')].find((x) => (x.getAttribute('aria-label') || x.innerText.trim()).startsWith(${JSON.stringify(label)})).click()`);
  const openMenu = () => ada.eval('document.querySelector(".lv-secmenu .choicebtn").click()');
  const events = () => s.events().filter((e) => e.event.startsWith('sec'));

  await ada.goto(s.w.base + '/live/?place=' + s.place);
  await ada.until('!!document.querySelector("#lv-name")');
  assert.doesNotMatch(await ada.text(), /task/i);

  await ada.goto(s.w.base + '/live/?id=' + s.id);
  await ada.until('!!document.querySelector(".lv-stage .lv-screen:not([hidden])")', 30000);
  await ada.click('Record both');
  await ada.until('!!document.querySelector(\'[data-k="secadd"]:not([hidden])\')', 30000);
  assert.equal(await ada.eval(`${BOX}.hidden && !${shown}`), true, 'one quiet button and no more');
  await ada.click('Control');
  await ada.until('!!document.querySelector(".lv-pic.control") && document.activeElement === document.querySelector(".lv-pic")', 30000);
  await ada.click('Exit full screen');
  await ada.until('!document.fullscreenElement');
  await fakes.forget();

  // Add, and type while the page is polling and somebody else changes things.
  await ada.click('Add section');
  await ada.until(typing);
  await ada.until(`${BOX}.placeholder === "Section 1"`);
  await type('sign');
  must(await s.do('grace', 'say', { laptop: s.ids[0], kind: 'note', text: 'a note from grace' }));
  must(await s.do('grace', 'control', { laptop: s.ids[0], do: 'ask' }));
  await ada.until('document.body.innerText.includes("a note from grace") && document.body.innerText.includes("asks for control")');
  await sleep(1600);
  assert.equal(await ada.eval(typing), true, 'the focus stays');
  assert.equal(await ada.eval(`${BOX}.value`), 'sign');
  await type('up');
  assert.equal((await fakes.got()).filter((x) => x.msg.type === 'control.key').length, 0, 'nothing typed goes to the laptop');
  await enter();
  await ada.until(`!!${shown} && ${shown}.textContent === "signup"`);
  assert.deepEqual(await names(), ['signup']);
  assert.equal(await ada.eval('document.activeElement.getAttribute("data-k")'), 'secname');
  assert.equal(await ada.eval(`/^0:\\d\\d$/.test(document.querySelector(".lv-sectime").textContent)`), true);

  // Command and Return adds one; left empty it is its number.
  await sleep(2100);
  await enter({ modifiers: 4 });
  await ada.until(typing);
  await ada.until(`${BOX}.placeholder === "Section 2"`);
  await ada.eval(`${BOX}.blur()`);
  await ada.until(`!!${shown} && ${shown}.textContent === "Section 2"`);
  assert.equal(events().filter((e) => e.event === 'secName').length, 1);

  // A press on the name renames it; clicking away keeps the name; Escape does not.
  await ada.eval(`${shown}.click()`);
  await ada.until(typing);
  assert.equal(await ada.eval(`${BOX}.value`), 'Section 2');
  await type('pay');
  await ada.eval('document.querySelector(".lv-say2 input").focus()');
  await ada.until(`!!${shown} && ${shown}.textContent === "pay"`);
  await ada.eval(`${shown}.click()`);
  await type('no');
  await ada.key('keyDown', 'Escape', 'Escape', { windowsVirtualKeyCode: 27 });
  await sleep(500);
  assert.deepEqual(await names(), ['signup', 'pay']);

  // The menu: rename an earlier one, add to all recordings, remove after asking.
  await openMenu();
  await press('Rename section “signup”');
  await ada.until(typing);
  await type('register');
  await enter();
  await sleep(600);
  assert.deepEqual(await names(), ['register', 'pay']);
  await sleep(2100);
  await openMenu();
  await press('Add to all recordings');
  await ada.until(typing);
  await type('basket');
  await enter();
  await ada.until(`!!${shown} && ${shown}.textContent === "basket"`);
  await sleep(500);
  assert.deepEqual([await names(0), await names(1)], [['register', 'pay', 'basket'], ['basket']]);
  await openMenu();
  await press('Remove section “pay”');
  await ada.until('!!document.querySelector("dialog[open]")');
  assert.match(await ada.eval('document.querySelector("dialog[open]").innerText'), /belongs to “register”/);
  await ada.click('Cancel', 'dialog');
  assert.equal((await names()).length, 3);
  await openMenu();
  await press('Remove section “pay”');
  await ada.click('Remove section', 'dialog');
  await ada.until('!document.querySelector("dialog[open]")');
  assert.deepEqual(await names(), ['register', 'basket']);

  // A moderator sees the current one, and nothing to press.
  const lin = await b.page({ who: 'lin' });
  await lin.goto(s.w.base + '/live/?id=' + s.id);
  await lin.until('document.querySelector("span.lv-secname") && document.querySelector("span.lv-secname").textContent === "basket"');
  assert.equal(await lin.eval('[...document.querySelectorAll(".lv-sec button, .lv-sec input")].filter((x) => x.getClientRects().length).length'), 0);
  assert.equal(await lin.eval('!!document.querySelector(".lv-sectime").getClientRects().length'), true);

  // The recording stops while a name is typed: it is kept.
  await sleep(2100);
  await ada.click('Add section');
  await ada.until(typing);
  await ada.until(`${BOX}.placeholder === "Section 4"`);
  await type('last');
  fakes.silent.add(0);           // so that the laptop is still saving
  must(await s.do('grace', 'record', { laptops: [s.ids[0]], on: false }));
  await ada.until(`${BOX}.hidden`);
  await sleep(600);
  assert.deepEqual((await names()).at(-1), 'last');
  assert.equal(await ada.eval('!!document.querySelector(\'[data-k="secadd"]:not([hidden])\')'), false);
  assert.deepEqual(ada.errors.filter((e) => !/ERR_BLOCKED|heresay|status of (404|409)/i.test(e)), []);
});
