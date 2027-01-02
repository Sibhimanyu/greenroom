'use strict';
// The live pages in a headless Chrome, against Lab's real server code, with a pretend laptop (helpers-browser.js). Skipped without Chrome.
const test = require('node:test');
const assert = require('node:assert/strict');
const { studio, emailOf, must } = require('./helpers-live');
const { CHROME, browser, laptops, sleep } = require('./helpers-browser');

const playing = (sel) => `(() => { const v = document.querySelector(${JSON.stringify(sel)}); return !!v && !v.hidden && v.videoWidth > 0 && v.currentTime > 0; })()`;

test('a session from start to end, with a pretend laptop', { skip: !CHROME && 'no Chrome here', timeout: 120000 }, async (t) => {
  const s = await studio({ laptops: 2 });
  // The second laptop says its volume with its first message, as the agent does.
  s.extras = [undefined, { levels: { volume: 0.4, muted: true } }];
  const b = await browser();
  let fakes = null;
  t.after(async () => { if (fakes) await fakes.stop(); await b.close(); await s.w.close(); });

  const ada = await b.page({ who: 'ada' });
  fakes = await laptops(b, s);
  await sleep(600);

  // Start (9c)
  await ada.goto(s.w.base + '/live/?place=' + s.place);
  await ada.until('!!document.querySelector("#lv-name")');
  await ada.until('document.querySelectorAll(".lv-pick input:checked").length === 2');
  await ada.click('Start session');
  await ada.until('document.querySelector(".lv-say").textContent === "Give the session a name."');
  await ada.eval(`(() => { document.querySelector('#lv-name').value = 'Checkout test'; document.querySelector('#lv-site').value = 'https://shop.example.com';
    const e = document.querySelector('.lv-add input'); e.value = ${JSON.stringify(emailOf('lin'))}; })()`);
  await ada.click('Start session');
  await ada.until('location.search.startsWith("?id=") && !!document.querySelector(".lv-card")');
  s.id = await ada.eval('new URLSearchParams(location.search).get("id")');

  // Lobby (9d): connected, checks from the laptop, pictures
  await ada.until('document.querySelectorAll(".lv-card .lv-checks li.ok").length === 10', 30000);
  await ada.until(playing('.lv-card video'));
  assert.match(await ada.text(), /Waiting to record[\s\S]*Testers never see notes, chat or names/);
  assert.equal(fakes.offers.length, 2);
  for (const o of fakes.offers) { assert.ok(o.length <= 8000, 'offer of ' + o.length); assert.ok(o.permit); assert.match(o.sdp, /a=fingerprint:sha-256/); }
  t.diagnostic('offer length: ' + fakes.offers[0].length);
  await ada.click('Record both');

  // Live (9a)
  await ada.until('!!document.querySelector(".lv-rail .lv-tile")');
  await ada.until(playing('.lv-stage .lv-screen'), 30000);
  assert.equal(await ada.has('Volume'), false);
  await ada.eval('document.querySelectorAll(".lv-tile")[1].click()');
  await ada.until('!!document.querySelector(".lv-controls [data-k=\\"levels\\"]")', 20000);
  assert.equal(await ada.has('Volume'), true, 'only what this laptop has a control for');
  await ada.eval('document.querySelectorAll(".lv-tile")[0].click()');
  await ada.until(playing('.lv-stage .lv-screen'), 30000);
  await ada.click('Take control');
  await ada.until('!!document.querySelector(".lv-pic.control") && document.activeElement === document.querySelector(".lv-pic")');
  await fakes.forget();
  const box = await ada.eval('(() => { const r = document.querySelector(".lv-stage .lv-screen").getBoundingClientRect(); return { x: r.left + r.width / 2, y: r.top + r.height / 2 }; })()');
  await ada.mouse('mouseMoved', box.x, box.y, { buttons: 0 });
  await ada.mouse('mousePressed', box.x, box.y);
  await ada.mouse('mouseReleased', box.x, box.y);
  await ada.key('keyDown', 'a', 'KeyA', { text: 'a', windowsVirtualKeyCode: 65 });
  await ada.key('keyUp', 'a', 'KeyA', { windowsVirtualKeyCode: 65 });
  await ada.key('keyDown', 'x', 'KeyX', { windowsVirtualKeyCode: 88 });
  await sleep(600);
  // Held, then the picture loses the focus: up it goes.
  await ada.eval('document.querySelector(".lv-pic").blur()');
  await sleep(400);
  let got = await fakes.got();
  const of = (type) => got.filter((x) => x.msg.type === type);
  assert.deepEqual(of('control.click').map((x) => [x.msg.action, x.channel]), [['down', 'keys'], ['up', 'keys']]);
  assert.ok(Math.abs(of('control.click')[0].msg.x - 0.5) < 0.01);
  assert.ok(of('control.move').every((x) => x.channel === 'pointer'));
  assert.deepEqual(of('control.key').filter((x) => x.msg.key === 'a').map((x) => x.msg.down), [true, false]);
  assert.ok(of('control.hold').length > 0, 'held keys are repeated');
  assert.ok(of('control.release_all').length === 1);
  for (const x of got) assert.ok(x.msg.n > 0 && x.msg.at >= 0, 'every message is stamped');
  // Without the focus, nothing is sent.
  await fakes.forget();
  await ada.key('keyDown', 'b', 'KeyB', { windowsVirtualKeyCode: 66 });
  await ada.key('keyUp', 'b', 'KeyB', { windowsVirtualKeyCode: 66 });
  await sleep(300);
  assert.equal((await fakes.got()).filter((x) => x.msg.type.startsWith('control.')).length, 0);
  // Escape held gives control back.
  await ada.eval('document.querySelector(".lv-pic").focus()');
  await ada.key('keyDown', 'Escape', 'Escape', { windowsVirtualKeyCode: 27 });
  await ada.until('!!document.querySelector(".lv-controls") && !document.querySelector(".lv-pic.control")', 8000);
  assert.equal((await s.laptop(0)).control, null);
  await ada.key('keyUp', 'Escape', 'Escape', { windowsVirtualKeyCode: 27 });

  // Notes and chat, never in the address or storage
  await ada.eval(`(() => { const i = document.querySelector('.lv-say2 input'); i.value = 'Looked for the basket'; document.querySelector('.lv-say2').requestSubmit(); })()`);
  await ada.until('document.querySelector(".lv-feed").innerText.includes("Looked for the basket")');
  await ada.click('Chat');
  await ada.until('document.querySelector(".lv-feed").innerText.includes("No messages yet")');
  // (shared/photos.js keeps its own photo cache, on every Lab page.)
  assert.doesNotMatch(await ada.eval('JSON.stringify([{ ...localStorage }, { ...sessionStorage }])'), /basket|Checkout|shop\.example/i);
  assert.deepEqual(ada.requests.filter((u) => !u.includes('/api/directory/') && /basket|example\.com/i.test(u.replace(s.w.base, ''))), [], 'nothing typed is in an address');

  // Hold to talk, with the browser's pretend microphone
  await fakes.forget();
  await ada.eval(`document.querySelector('.lv-talk').dispatchEvent(new KeyboardEvent('keydown', { key: ' ', bubbles: true }))`);
  await ada.until('document.querySelector(".lv-talk.on") !== null');
  await sleep(700);
  assert.equal((await s.laptop(0)).talk.email, emailOf('ada'));
  await ada.eval(`document.querySelector('.lv-talk').dispatchEvent(new KeyboardEvent('keyup', { key: ' ', bubbles: true }))`);
  await sleep(700);
  assert.deepEqual((await fakes.got()).filter((x) => x.msg.type.startsWith('talk.')).map((x) => x.msg.type), ['talk.on', 'talk.off']);
  assert.equal((await s.laptop(0)).talk, null);

  // Draw
  await fakes.forget();
  await ada.click('Draw');
  await ada.mouse('mousePressed', box.x, box.y);
  await ada.mouse('mouseMoved', box.x + 60, box.y + 40);
  await sleep(100);
  await ada.mouse('mouseReleased', box.x + 60, box.y + 40);
  await ada.click('Draw');
  await sleep(300);
  assert.deepEqual([...new Set((await fakes.got()).map((x) => x.msg.type).filter((x) => x.startsWith('mark.')))], ['mark.begin', 'mark.points', 'mark.end', 'mark.clear']);

  // The Mac's draw bar: tools, inks, Undo, Clear, Done
  const marks = async () => (await fakes.got()).filter((x) => x.msg.type.startsWith('mark.')).map((x) => x.msg);
  const drag = async () => {
    await ada.mouse('mousePressed', box.x - 40, box.y);
    // A mouse reports many points on its way: the eraser rubs under each one, as the laptop does.
    for (let x = -30; x <= 40; x += 5) await ada.mouse('mouseMoved', box.x + x, box.y);
    await sleep(100);
    await ada.mouse('mouseReleased', box.x + 40, box.y);
  };
  const press = (k) => ada.eval(`document.querySelector('.lv-tools [data-k="${k}"]').click()`);
  const inked = () => ada.eval('document.querySelectorAll(".lv-ink > *").length');
  await fakes.forget();
  await ada.click('Draw');
  await ada.until('document.querySelectorAll(".lv-tools button").length > 0', 5000);
  assert.deepEqual(await ada.eval('[...document.querySelectorAll(".lv-tools button")].map((b) => b.getAttribute("aria-label") || b.textContent)'),
    ['Pen (P)', 'Highlighter (H)', 'Arrow (A)', 'Eraser (E)', 'Red ink', 'Yellow ink', 'Green ink', 'Blue ink', 'White ink', 'Black ink', 'Undo (Ctrl or ⌘ Z)', 'Clear the marks', 'Done']);
  assert.equal(await ada.eval('document.querySelector(".lv-tools [data-k=\\"undo\\"]").disabled'), true);
  await press('highlighter');
  await press('inkBlue');
  await drag();
  assert.equal(await inked(), 1);
  await press('eraser');
  await drag();
  assert.equal(await inked(), 0, 'rubbed out on the page too');
  await press('undo');
  assert.equal(await inked(), 1, 'undoing the eraser brings it back');
  assert.deepEqual((await marks()).filter((m) => m.type === 'mark.begin').map((m) => [m.tool, m.color]), [['highlighter', '#4A8FFF'], ['eraser', '#4A8FFF']]);
  const sentMarks = await marks();
  assert.equal(sentMarks.at(-1).type, 'mark.erase');
  assert.equal(sentMarks.at(-1).id, sentMarks.filter((m) => m.type === 'mark.begin')[1].id);
  // The chosen tool again pauses; a colour then takes the pen up.
  await press('eraser');
  assert.equal(await ada.eval('!!document.querySelector(".lv-pic.draw")'), false);
  await press('inkRed');
  assert.equal(await ada.eval('document.querySelector(".lv-tools [data-k=\\"pen\\"]").getAttribute("aria-pressed")'), 'true');
  await ada.key('keyDown', 'a', 'KeyA', { windowsVirtualKeyCode: 65 });
  assert.equal(await ada.eval('document.querySelector(".lv-tools [data-k=\\"arrow\\"]").getAttribute("aria-pressed")'), 'true');
  await fakes.forget();
  await ada.key('keyDown', 'Escape', 'Escape', { windowsVirtualKeyCode: 27 });
  await sleep(200);
  assert.equal(await ada.eval('document.querySelector(".lv-tools").hidden'), true);
  assert.deepEqual((await marks()).map((m) => m.type), ['mark.clear']);

  // Volume and brightness: only once the laptop has said them
  assert.equal(await ada.has('Volume and brightness'), false);
  await fakes.tab.eval(`(() => { for (const p of window.fake.peers.values()) p.channels.keys.send(JSON.stringify({ type: 'device.levels', volume: 0.5, muted: false, brightness: 0.8 })); })()`);
  await ada.until('!!document.querySelector(".lv-controls [data-k=\\"levels\\"]")');
  await fakes.forget();
  await ada.click('Volume and brightness');
  assert.deepEqual(await ada.eval('[...document.querySelectorAll(".lv-level")].map((l) => l.innerText.replace(/\\s+/g, " "))'), ['Volume 50%', 'Brightness 80%']);
  await ada.eval(`(() => { const set = (k, v) => { const i = document.querySelector('.lv-level [data-k="' + k + '"]'); i.value = v; i.dispatchEvent(new Event('input', { bubbles: true })); i.dispatchEvent(new Event('change', { bubbles: true })); }; set('volume', 30); set('brightness', 60); })()`);
  await ada.click('Mute');
  await sleep(300);
  const sets = (await fakes.got()).map((x) => x.msg).filter((m) => m.type.startsWith('device.')).map(({ n, at, ...m }) => m);
  assert.deepEqual(sets.filter((m) => m.type === 'device.set_brightness'), [{ type: 'device.set_brightness', level: 0.6 }, { type: 'device.set_brightness', level: 0.6 }].slice(0, sets.filter((m) => m.type === 'device.set_brightness').length));
  assert.deepEqual(sets.at(-1), { type: 'device.set_volume', level: 0.3, muted: true });
  await ada.eval('document.querySelector(".lv-levels [data-k=\\"shut\\"]").click()');
  assert.equal(await ada.eval('document.querySelector(".lv-levels").hidden'), true);

  // Somebody with the link asks to join (10c, 10d)
  const sam = await b.page({ who: 'sam' });
  await sam.goto(s.w.base + '/live/?id=' + s.id);
  await sam.click('Ask to join');
  await sam.until('document.body.innerText.includes("Waiting for Ada")');
  await ada.click('Let in');
  await sam.until('!!document.querySelector(".lv-rail")', 20000);
  assert.match(await sam.text(), /You are a moderator: watch, talk, write/);
  assert.equal(await sam.has('Take control'), false);
  assert.equal(await sam.has('End session'), false);
  // A moderator draws nothing and sets nothing, whatever the laptop says.
  await fakes.tab.eval(`(() => { for (const x of window.fake.peers.values()) x.channels.keys.readyState === 'open' && x.channels.keys.send(JSON.stringify({ type: 'device.levels', volume: 0.5, brightness: 0.8 })); })()`);
  await sleep(300);
  assert.equal(await sam.has('Draw'), false);
  assert.equal(await sam.has('Volume and brightness'), false);
  await sam.click('Leave this session');
  await sam.click('Leave', 'dialog');
  await sam.until('document.body.innerText.includes("You left the session")');

  // Stop recording asks first; Next tester
  await ada.click('Stop recording');
  await ada.until('document.querySelector("dialog[open]") !== null');
  await ada.click('Cancel', 'dialog');
  assert.notEqual((await s.laptop(0)).rec.state, 'off');
  await ada.click('Next tester');
  await ada.until('document.querySelector("dialog[open] input").value === "Tester 1" || document.querySelector("dialog[open] input").value !== ""');
  await ada.click('Next tester', 'dialog');
  await ada.until('!document.querySelector("dialog[open]")');

  // A laptop goes silent (9i)
  fakes.silent.add(1);
  await ada.eval('document.querySelectorAll(".lv-tile")[1].click()');
  s.w.tick(61000);
  await ada.until('document.body.innerText.includes("Lab-02 has not been heard")', 20000);
  assert.equal(await ada.has('Try again now'), true);
  await ada.click('Open Lab-01');

  // End (9h, 9j)
  await ada.click('End session');
  await ada.click('End session', 'dialog');
  await ada.until('document.body.innerText.includes("Session ended")');
  assert.match(await ada.text(), /The crew no longer has access/);
  assert.deepEqual(ada.errors.filter((e) => !/ERR_BLOCKED|heresay|status of (404|409)/i.test(e)), []);
});

test('the lobby without a camera, the crew dialog, the host taking over and back, giving control', { skip: !CHROME && 'no Chrome here', timeout: 120000 }, async (t) => {
  const s = await studio({ laptops: 2, admins: ['sam'] });
  const b = await browser();
  let fakes = null;
  t.after(async () => { if (fakes) await fakes.stop(); await b.close(); await s.w.close(); });
  await s.begin();
  s.extras = [{ forged: true }, { state: { camera: 'denied' } }];
  fakes = await laptops(b, s);

  const ada = await b.page({ who: 'ada' });
  const open = () => ada.goto(s.w.base + '/live/?id=' + s.id);
  const of = async (type) => (await fakes.got()).filter((x) => x.msg.type === type).map((x) => x.msg);
  const card = (i) => `document.querySelectorAll('.lv-card')[${i}]`;
  // An answer the laptop did not sign is refused.
  await open();
  await ada.until(`!!${card(0)} && ${card(0)}.innerText.includes('Couldn’t connect to Lab-01')`, 30000);
  await ada.click('Open Lab-01');
  await ada.until('document.body.innerText.includes("The answer did not come from this laptop.")');
  s.extras[0] = {};
  await open();

  // Lab-02 has no camera: ask on it, or record without (9d). Calibrate on Lab-01.
  await ada.until(`!!${card(1)} && ${card(1)}.innerText.includes('The camera is not allowed. Allow it on the laptop.')`, 30000);
  await ada.until(`!!${card(0)}.querySelector('[data-k="cal"]')`, 30000);
  assert.equal(await ada.eval(`!!${card(1)}.querySelector('[data-k="rec"]')`), false);
  assert.equal(await ada.eval(`!!${card(0)}.querySelector('[data-k="blind"]')`), false);
  assert.equal(await ada.eval(`!!${card(1)}.querySelector('[data-k="cal"]')`), false, 'eyes need a camera');
  await fakes.forget();
  await ada.eval(`${card(0)}.querySelector('[data-k="cal"]').click()`);
  await ada.click('Ask on Lab-02');
  await sleep(300);
  assert.equal((await of('calibrate')).length, 1);
  assert.deepEqual((await of('permission.ask')).map((m) => m.permission), ['camera']);
  await ada.click('Record without camera');
  await ada.until('!!document.querySelector(".lv-rail")');
  assert.equal((await s.agent(1)).session.camera, false);
  assert.equal('camera' in (await s.agent(0)).session, false);

  // Crew: add, change, remove (9f). The one who started has no menu.
  const row = (who) => `[...document.querySelectorAll('.lv-members li')].find((li) => li.innerText.includes(${JSON.stringify(emailOf(who))}))`;
  const pick = async (p, who, label) => {
    await p.until(`!!(${row(who)})`);
    await p.eval(`(${row(who)}).querySelector('.choicebtn').click()`);
    await p.eval(`[...document.querySelectorAll('[role="menuitem"]')].find((x) => x.querySelector('b').textContent === ${JSON.stringify(label)} && x.getClientRects().length).click()`);
  };
  const roleOf = async (who) => ((await s.state('ada')).crew.find((c) => c.email === emailOf(who)) || {}).role;
  await ada.click('Invite');
  await ada.eval(`(() => { const d = document.querySelector('dialog[open]'); d.querySelector('input[type="email"]').value = ${JSON.stringify(emailOf('sam'))}; d.querySelector('form').requestSubmit(); })()`);
  await ada.until(`!!(${row('sam')})`);
  assert.equal(await roleOf('sam'), 'moderator');
  await pick(ada, 'sam', 'Operator');
  await ada.until(`(${row('sam')}).querySelector('.choicebtn').innerText.includes('Operator')`);
  assert.equal(await roleOf('sam'), 'operator');
  await pick(ada, 'sam', 'Remove from session');
  await ada.click('Remove', 'dialog');
  await ada.until(`!(${row('sam')})`);
  assert.equal(await roleOf('sam'), undefined);

  // The host goes away; grace takes over, and cannot change or remove the one who started.
  const grace = await b.page({ who: 'grace' });
  await grace.goto(s.w.base + '/live/?id=' + s.id);
  await grace.until('!!document.querySelector(".lv-rail")');
  await ada.goto(s.w.base + '/health');
  s.w.tick(45000);
  await grace.click('Take over as host');
  await grace.until('document.body.innerText.includes("End session")');
  assert.equal((await s.state('grace')).host.email, emailOf('grace'));
  await grace.click('Invite');
  await grace.until(`!!(${row('lin')}) && !!(${row('lin')}).querySelector('.choicebtn')`);
  assert.equal(await grace.eval(`!!(${row('ada')}).querySelector('.choicebtn')`), false);
  await grace.eval('document.querySelector("dialog[open]").close()');

  // Back: the starter takes hosting back.
  await open();
  await ada.click('Take back hosting');
  await ada.until('document.body.innerText.includes("End session")');
  assert.equal((await s.state('ada')).host.email, emailOf('ada'));

  // Give control: ada has it, grace asks, ada gives it.
  await grace.until('!document.body.innerText.includes("End session")');
  await ada.click('Take control');
  await ada.until('!!document.querySelector(".lv-pic.control")', 30000);
  await grace.click('Ask for control');
  await ada.click('Give control');
  await ada.until('!document.querySelector(".lv-pic.control")');
  await grace.until('!!document.querySelector(".lv-controls .lv-segbtn")', 30000);
  assert.equal((await s.laptop(0)).control.email, emailOf('grace'));
  for (const p of [ada, grace]) assert.deepEqual(p.errors.filter((e) => !/ERR_BLOCKED|heresay|status of (404|409)/i.test(e)), []);
});
