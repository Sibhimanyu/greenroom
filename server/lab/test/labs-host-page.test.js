'use strict';
// LA9 in a hidden browser: a new lab adds admins only and can skip it; People lists the hosts from their bookings, with the booking's actions.
const test = require('node:test');
const assert = require('node:assert/strict');
const { studio, must, emailOf, HOUR } = require('./helpers-live');
const { linkFor } = require('./helpers-labs');
const { browser, CHROME } = require('./helpers-browser');

const button = (label) => `[...document.querySelectorAll('button, a.btn')].some((x) => x.innerText.trim() === ${JSON.stringify(label)} && x.getClientRects().length)`;

test('Add admins can be skipped and has no role; People shows hosts with their booking’s actions', { skip: !CHROME && 'no Chrome here', timeout: 120000 }, async (t) => {
  const s = await studio();
  const { w, place } = s;
  const b = await browser();
  t.after(async () => { await b.close(); await w.close(); });
  w.clock.now = Date.now();
  const ada = await b.page({ who: 'ada' });

  // The third step is reached by a create link only (LA11): through the three steps.
  await ada.goto(w.base + '/new/#' + linkFor(w, 'ada'));
  await ada.until('!!document.getElementById("labname")');
  await ada.eval('document.getElementById("labname").value = "Second lab"');
  await ada.click('Create lab');
  await ada.click('Add a laptop later');
  await ada.until(button('Skip'));
  assert.match(await ada.text(), /Add admins/);
  assert.equal(await ada.eval(`${button('Host')} || ${button('Admin')}`), false, 'no choice of role');
  await ada.eval(`(() => { const i = document.getElementById('lb-email'); i.value = ${JSON.stringify(emailOf('grace'))}; i.dispatchEvent(new Event('input', { bubbles: true })); })()`);
  await ada.click('Add');
  await ada.until(button('Done'));
  assert.match(await ada.text(), /Asked to be admin/);

  const people = () => ada.goto(w.base + '/admin/?place=' + place + '&tab=people');
  await people();
  await ada.until(button('Schedule for somebody'));
  assert.match(await ada.text(), /No hosts/);
  assert.equal(await ada.eval(button('Add admin')), true);

  must(await w.call('ada', 'POST', `/api/labs/${place}/schedule`, { email: emailOf('sam'), laptops: s.ids, days: [{ starts: Date.now() + 24 * HOUR, ends: Date.now() + 26 * HOUR }] }));
  await people();
  await ada.until(button('Cancel booking'));
  assert.match(await ada.text(), /Lab-01\. Next: /);
  for (const label of ['Change', 'Give', 'Remove']) assert.equal(await ada.eval(button(label)), true, label);
  for (const label of ['Make admin', 'Change access', 'Free up']) assert.equal(await ada.eval(button(label)), false, label);
  await ada.click('Cancel booking: ' + emailOf('sam'));
  await ada.click('Cancel booking', 'dialog');
  await ada.until(button('Schedule for somebody'));
  assert.deepEqual(ada.errors.filter((e) => !/ERR_BLOCKED|heresay/i.test(e)), []);
});
