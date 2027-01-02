// The full screen's bar in a hidden browser: the recording clock and Add section beside the rest, on one line; the tester's camera and the
// ending-soon notice over the picture.
'use strict';
const test = require('node:test');
const assert = require('node:assert');
const path = require('node:path');
const { studio, must, emailOf } = require('./helpers-live');
const { browser, laptops, sleep } = require('./helpers-browser');

const MIN = 60000;
const SHOTS = process.env.SHOTS || '';

test('full screen has the recording clock and Add section, one line, with the camera and the ending-soon notice', { timeout: 90000 }, async (t) => {
  const s = await studio();
  // A booking with eight minutes left, so that the notice is due.
  must(await s.w.call('ada', 'POST', `/api/labs/${s.place}/schedule`, { email: emailOf('sam'), laptops: s.ids, days: [{ starts: s.w.clock.now, ends: s.w.clock.now + 30 * MIN }] }));
  s.w.tick(22 * MIN);
  await s.beat();
  s.id = must(await s.start('sam')).session;
  const b = await browser();
  let fakes;
  t.after(async () => { if (fakes) await fakes.stop(); await b.close(); await s.w.close(); });
  s.extra = { caps: ['draw', 'undo'] };
  fakes = await laptops(b, s);
  const sam = await b.page({ who: 'sam' });
  await sam.goto(s.w.base + '/live/?id=' + s.id);
  const q = (sel) => `document.querySelector(${JSON.stringify(sel)})`;
  const seen = (sel) => `[...document.querySelectorAll(${JSON.stringify(sel)})].some((x) => x.getClientRects().length && x.getBoundingClientRect().width > 2)`;
  await sam.until('!!' + q('.lv-row [data-k="rec"]') + ' && ' + seen('.lv-camwrap'), 30000);
  await sam.eval(q('.lv-row [data-k="rec"]') + '.click()');
  await sam.until('!!' + q('.lv-row [data-k="rec"].stop'), 30000);
  await sam.eval(q('[data-k="full"]') + '.click()');
  await sam.until('!!document.fullscreenElement && !!' + q('.lv-full .lv-fullbar .lv-rectag'));
  assert.match(await sam.eval(q('.lv-fullbar .lv-rectag') + '.innerText'), /^Recording\s+\d+:\d\d$/);
  assert.equal(await sam.eval(seen('.lv-fullbar [data-k="secadd"]')), true);
  assert.equal(await sam.eval(seen('.lv-full .lv-camwrap')), true, 'the tester’s camera');
  await sam.until(seen('.lv-full .lv-banner'));
  assert.match(await sam.eval(q('.lv-banner') + '.innerText'), /ends in 10 minutes/);
  assert.equal(await sam.eval('(() => { const r = ' + q('.lv-banner') + '.getBoundingClientRect(); return r.top >= 0 && r.bottom <= innerHeight; })()'), true);

  // A section is added and named there.
  await sam.eval(q('.lv-fullbar [data-k="secadd"]') + '.click()');
  await sam.until('document.activeElement === ' + q('.lv-fullbar .lv-secin'));
  await sam.eval(`(() => { const i = document.activeElement; i.value = 'Finding the bread tins'; i.dispatchEvent(new KeyboardEvent('keydown', { key: 'Enter', bubbles: true })); })()`);
  await sam.until('(' + q('.lv-fullbar button.lv-secname') + ' || {}).textContent === "Finding the bread tins"', 30000);

  // One line: everything on show in the bar is level, and nothing is off either edge. When narrow, pictures only.
  const line = () => sam.eval(`(() => { const bar = ${q('.lv-fullbar')}; const on = [...bar.querySelectorAll('button, .lv-rectag')].filter((x) => x.getClientRects().length && !x.closest('.menu'));
    const mid = on.map((x) => { const r = x.getBoundingClientRect(); return r.top + r.height / 2; });
    return { level: Math.max(...mid) - Math.min(...mid) < 6, inside: on.every((x) => { const r = x.getBoundingClientRect(); return r.left >= 0 && r.right <= innerWidth; }), tight: bar.classList.contains('tight'), n: on.length }; })()`);
  await sleep(300);
  let now = await line();
  assert.deepEqual([now.level, now.inside, now.tight], [true, true, false], JSON.stringify(now));
  if (SHOTS) await sam.shot(path.join(SHOTS, 'full-desktop.png'));
  // With control there are more buttons, and the sentence about Escape is under the picture: still one line, still with words.
  await sam.eval(q('[data-k="fexit"]') + '.click()');
  await sam.until('!document.fullscreenElement');
  await sam.click('Control');
  await sam.until('!!document.fullscreenElement && !!' + q('.lv-full .lv-fullbar [data-k="fend"]'));
  await sleep(300);
  now = await line();
  assert.deepEqual([now.level, now.inside, now.tight], [true, true, false], JSON.stringify(now));
  assert.match(await sam.eval(q('.lv-fullhint') + '.innerText'), /Esc/);
  if (SHOTS) await sam.shot(path.join(SHOTS, 'full-control.png'));

  await sam.size(720, 700, false);
  await sam.until(q('.lv-fullbar') + '.classList.contains("tight")');
  await sleep(300);
  now = await line();
  assert.deepEqual([now.level, now.inside], [true, true], JSON.stringify(now));
  assert.equal(await sam.eval(seen('.lv-fullbar [data-k="secadd"] span')), false, 'a picture only');
  assert.equal(await sam.eval(q('.lv-fullbar [data-k="secadd"]') + '.getAttribute("aria-label")'), 'Add section');
  // Also where the window lays the page out in one column (under 900 px), the picture keeps its place.
  assert.ok(await sam.eval(q('.lv-full .lv-screen') + '.getBoundingClientRect().height > 300'), 'the picture');
  if (SHOTS) await sam.shot(path.join(SHOTS, 'full-narrow.png'));

  // Out of full screen, the sections control is beside Record again.
  await sam.size(1440, 900, false);
  await sam.click('Exit full screen');
  await sam.until('!document.fullscreenElement && !!' + q('.lv-row .lv-ends .lv-sec'));
  assert.equal(await sam.eval(seen('.lv-row [data-k="secadd"]')), true);
  assert.deepEqual(sam.errors.filter((e) => !/ERR_BLOCKED|heresay/i.test(e)), []);
});
