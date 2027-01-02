// The buttons nothing else presses, in a hidden browser: the Laptop and Test parts, the tester's camera, the note tags, and in Admin
// and Today what keeps a laptop awake, wakes it and gives a booking up.
'use strict';
const test = require('node:test');
const assert = require('node:assert');
const { studio, here, must, emailOf, HEALTH, HOUR } = require('./helpers-live');
const { browser, laptops, sleep } = require('./helpers-browser');

const q = (sel) => `document.querySelector(${JSON.stringify(sel)})`;
const press = async (p, sel) => { await p.until('!!' + q(sel)); await p.eval(q(sel) + '.click()'); };
const errors = (p) => p.errors.filter((e) => !/ERR_BLOCKED|heresay/i.test(e));

test('session page: play through, open, prepare, put back, the tester’s camera, the note tags', { timeout: 120000 }, async (t) => {
  const s = await studio({ laptops: 1 });
  await s.begin();
  const b = await browser();
  let fakes;
  t.after(async () => { if (fakes) await fakes.stop(); await b.close(); await s.w.close(); });
  s.extras = [{ caps: ['draw'], commands: ['audio.list_outputs', 'audio.set_output', 'apps.list', 'apps.open', 'apps.open_url', 'test.prepare', 'test.finish'] }];
  fakes = await laptops(b, s);
  const ada = await b.page({ who: 'ada' });
  await ada.goto(s.w.base + '/live/?id=' + s.id);
  await ada.until('!!' + q('.lv-row [data-k="draw"]'), 30000);
  await fakes.tab.until('[...window.fake.peers.values()].some((p) => p.channels.keys && p.channels.keys.readyState === "open")', 30000);
  await sleep(1000);
  const sent = async (name) => (await fakes.got()).filter((x) => x.msg.type === 'command' && x.msg.name === name).map((x) => x.msg);
  const answer = async (name, more) => {
    const m = (await sent(name)).at(-1);
    assert.ok(m, 'not sent: ' + name);
    const text = JSON.stringify({ type: 'command.result', request_id: m.request_id, name, ok: true, ...more });
    await fakes.tab.eval(`(() => { for (const p of window.fake.peers.values()) p.channels.keys && p.channels.keys.readyState === 'open' && p.channels.keys.send(${JSON.stringify(text)}); })()`);
    await sleep(200);
    return m;
  };

  // Play through: the laptop's outputs, and the one picked.
  await press(ada, '.lv-segs [data-k="seglaptop"]');
  await sleep(300);
  await answer('audio.list_outputs', { outputs: [{ id: 'in', name: 'Built-in speakers', current: true }, { id: 'hp', name: 'Headphones' }] });
  await press(ada, '.lv-side [data-k="output"]');
  await ada.eval('[...document.querySelectorAll(".lv-side [role=menuitem], body > [role=menu] [role=menuitem]")].find((x) => /Headphones/.test(x.innerText)).click()');
  await sleep(200);
  assert.strictEqual((await sent('audio.set_output')).at(-1).device, 'hp');

  // Open a website, then an app.
  await press(ada, '.lv-side [data-k="open"]');
  await ada.until('!!' + q('dialog input'));
  await ada.eval(q('dialog input') + '.value = "shop.example.com"; ' + q('dialog form') + '.requestSubmit()');
  await sleep(300);
  assert.strictEqual((await sent('apps.open_url')).at(-1).url, 'https://shop.example.com');
  assert.strictEqual(await ada.eval('!!' + q('dialog[open]')), false);
  // Another scheme is refused in the dialog, and nothing is sent.
  await press(ada, '.lv-side [data-k="open"]');
  await ada.until('!!' + q('dialog input'));
  await ada.eval(q('dialog input') + '.value = "ftp://example.com"; ' + q('dialog form') + '.requestSubmit()');
  await sleep(300);
  assert.match(await ada.eval(q('dialog') + '.innerText'), /That is not a web address\./);
  assert.strictEqual((await sent('apps.open_url')).length, 1);
  await ada.click('Close', 'dialog');
  await press(ada, '.lv-side [data-k="open"]');
  await sleep(200);
  await answer('apps.list', { apps: [{ bundle_id: 'com.example.notes', name: 'Notes' }] });
  await ada.click('Notes', 'dialog');
  await sleep(200);
  assert.strictEqual((await sent('apps.open')).at(-1).bundle_id, 'com.example.notes');

  // Prepare asks first; Put the laptop back does not.
  await press(ada, '.lv-segs [data-k="segtest"]');
  await press(ada, '.lv-side [data-k="prepare"]');
  await sleep(200);
  assert.strictEqual((await sent('test.prepare')).length, 0, 'asks first');
  await ada.click('Prepare', 'dialog');
  await sleep(300);
  assert.strictEqual((await answer('test.prepare')).preset.dnd, true);
  await ada.until(q('.lv-side') + '.innerText.includes("Ready for the test.")');
  await press(ada, '.lv-side [data-k="putback"]');
  await sleep(300);
  assert.strictEqual((await answer('test.finish')).after.dnd_off, true);
  await ada.until(q('.lv-side') + '.innerText.includes("Put back.")');

  // The tester's camera: moved round the four corners, hidden, shown again.
  await ada.until(q('.lv-camwrap') + ' && !' + q('.lv-camwrap') + '.hidden');
  const corner = () => ada.eval(q('.lv-camwrap') + '.className.replace("lv-camwrap", "").trim()');
  const seen = [await corner()];
  for (let i = 0; i < 4; i++) { await press(ada, '[data-k="cammove"]'); await sleep(100); seen.push(await corner()); }
  assert.strictEqual(new Set(seen.slice(0, 4)).size, 4, seen.join());
  assert.strictEqual(seen[4], seen[0]);
  await press(ada, '[data-k="camhide"]');
  await sleep(100);
  assert.deepStrictEqual(await ada.eval(`[${q('.lv-camwrap')}.hidden, ${q('[data-k="camshow"]')}.hidden]`), [true, false]);
  await press(ada, '[data-k="camshow"]');
  await sleep(100);
  assert.deepStrictEqual(await ada.eval(`[${q('.lv-camwrap')}.hidden, ${q('[data-k="camshow"]')}.hidden]`), [false, true]);

  // Note tags, by button and by key. What is typed goes with the tag.
  await press(ada, '.lv-segs [data-k="segcrew"]');
  await ada.eval(q('.lv-say2 input') + '.value = "stuck on the address"');
  for (const tag of ['confused', 'bug', 'quote', 'delight']) { await press(ada, `[data-k="tag${tag}"]`); await sleep(300); }
  await ada.eval('document.activeElement && document.activeElement.blur()');
  for (const n of ['1', '2', '3', '4']) { await ada.key('keyDown', n, 'Digit' + n, { text: n }); await ada.key('keyUp', n, 'Digit' + n); await sleep(300); }
  await sleep(500);
  assert.deepStrictEqual(await ada.eval('[...document.querySelectorAll(".lv-feed li")].length'), 8);
  assert.match(await ada.eval(q('.lv-feed') + '.innerText'), /stuck on the address/);
  assert.strictEqual(await ada.eval(q('.lv-say2 input') + '.value'), '');
  assert.deepStrictEqual(errors(ada), []);
});

test('admin and Today: stays online, wake screen, try to wake it, cancel one booking, free up', { timeout: 120000 }, async (t) => {
  const s = await studio({ laptops: 2 });
  const { w, place } = s;
  const b = await browser();
  t.after(async () => { await b.close(); await w.close(); });
  w.clock.now = Date.now() - 5 * 60000;
  const mac = '02:11:22:33:44:55';
  const say = async (i, more) => must(await here(s.laptops[i], { health: { ...HEALTH, screen: 'on', locked: false, on_battery: false, wake_mac: i ? '02:aa:bb:cc:dd:ee' : mac, ...more } }));
  await say(0, { screen: 'off' });
  await say(1);
  // Wake screen is offered for a Mac: the made-up laptops join as Windows ones.
  for (const r of w.data('LabLaptop')) { r.os = 'macOS 27.0'; r.kind = 'MacBook Air'; }
  const ada = await b.page({ who: 'ada' });
  const laptopPage = (i) => ada.goto(w.base + '/admin/?place=' + place + '&tab=laptops&laptop=' + s.ids[i]);

  await laptopPage(0);
  await ada.until('!!' + q('[data-k="stay"]'));
  await press(ada, '[data-k="stay"]');
  await ada.until('/It may go to sleep when nothing is running\\./.test(document.body.innerText)');
  assert.strictEqual((await say(0, { screen: 'off' })).stay_online, false);

  await ada.click('Wake screen');
  await sleep(500);
  assert.strictEqual((await say(0, { screen: 'off' })).do.name, 'screen_on');

  // Five minutes on, only Lab-02 is still there to send the signal.
  w.clock.now = Date.now();
  await say(1);
  await laptopPage(0);
  await ada.click('Try to wake it');
  await sleep(500);
  assert.strictEqual((await say(1)).do.mac, mac);

  // One of two bookings is cancelled from Today; the other stays.
  await say(0);
  const book = async (who, laptop, from, to) => must(await w.call('ada', 'POST', `/api/labs/${place}/schedule`, { email: emailOf(who), laptops: [s.ids[laptop]], days: [{ starts: w.clock.now + from, ends: w.clock.now + to }] }));
  await book('sam', 1, 26 * HOUR, 27 * HOUR);
  await book('sam', 1, 50 * HOUR, 51 * HOUR);
  await book('lin', 0, -60000, HOUR);
  const held = () => w.data('LabBooking').filter((r) => r.state === 'held').length;
  const sam = await b.page({ who: 'sam' });
  await sam.goto(w.base + '/');
  await sam.until('document.querySelectorAll("button[aria-label^=\\"Cancel Lab-02\\"]").length >= 1');
  const before = held();
  await press(sam, 'button[aria-label^="Cancel Lab-02"]');
  await sleep(300);
  assert.strictEqual(held(), before, 'asks first');
  await sam.click('Cancel booking', 'dialog');
  await sleep(800);
  assert.strictEqual(held(), before - 1);

  // Free up, from the block on the calendar.
  await ada.goto(w.base + '/admin/?place=' + place + '&tab=calendar');
  await ada.until('!!document.querySelector(".lb-bk[aria-label^=\\"lin\\" i]")');
  await press(ada, '.lb-bk[aria-label^="lin" i]');
  await ada.click('Free up', 'dialog');
  await sleep(300);
  assert.strictEqual(held(), before - 1, 'asks first');
  await ada.click('Free up', 'dialog[open]:last-of-type');
  await sleep(800);
  assert.strictEqual(held(), before - 2);
  assert.deepStrictEqual([...errors(ada), ...errors(sam)], []);
});
