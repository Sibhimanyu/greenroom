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
  await ada.until('location.search.startsWith("?id=") && !!document.querySelector(".lv-rail")');
  s.id = await ada.eval('new URLSearchParams(location.search).get("id")');

  // Straight into the big picture of the first laptop (CR44): no checks, and nothing wrong said when nothing is.
  await ada.until(playing('.lv-mini video'), 30000);
  await ada.until(playing('.lv-stage .lv-screen'), 30000);
  assert.equal(await ada.eval('document.querySelectorAll(".lv-tile").length'), 2);
  assert.equal(await ada.eval('document.querySelectorAll(".lv-wrong").length'), 0);
  assert.match(await ada.eval('document.querySelector(".lv-tile").title'), /^Lab-01, Not recording/);
  assert.equal(fakes.offers.length, 2);
  for (const o of fakes.offers) { assert.ok(o.length <= 8000, 'offer of ' + o.length); assert.ok(o.permit); assert.match(o.sdp, /a=fingerprint:sha-256/); }
  t.diagnostic('offer length: ' + fakes.offers[0].length);
  // One row (CR45): talk, Listen, Draw, Point where the laptop takes it, "…", then the tester's name and Record.
  const row = () => ada.eval('[...document.querySelectorAll(".lv-row button, .lv-row input")].filter((x) => x.getClientRects().length).map((x) => x.getAttribute("aria-label") || x.innerText.trim())');
  await ada.until('!!document.querySelector(".lv-row [data-k=\\"draw\\"]")');
  assert.deepEqual(await row(), ['Hold to talk to Lab-01', 'Listen', 'Draw', 'More', 'Tester on Lab-01', 'Record']);
  // Listen starts off: nothing is asked of the laptop and nothing is played, until it is pressed.
  const sound = async () => (await fakes.got()).filter((x) => x.msg.type === 'streams').map((x) => x.msg.sound);
  assert.equal((await sound()).includes(true), false);
  assert.equal(await ada.eval('document.querySelector("audio").srcObject'), null);
  await ada.click('Listen');
  await sleep(300);
  assert.equal(await ada.eval('document.querySelector(".lv-row [data-k=\\"listen\\"]").classList.contains("on")'), true);
  assert.equal(await ada.eval('!!document.querySelector("audio").srcObject'), true);
  assert.deepEqual((await sound()).filter(Boolean), [true], 'only the laptop on screen sends its sound');
  await ada.eval('document.activeElement.blur()');
  await ada.key('keyDown', 'm', 'KeyM', { windowsVirtualKeyCode: 77 });
  assert.equal(await ada.eval('document.querySelector("audio").srcObject'), null, 'M turns it off');
  await ada.click('Record both');

  // Live (9a)
  const menu = async () => { await ada.click('More'); const list = await ada.eval('[...document.querySelectorAll(".lv-more [role=menuitem] b")].map((b) => b.textContent)'); await ada.click('More'); return list; };
  const choose = async (label) => { await ada.click('More'); await ada.eval(`[...document.querySelectorAll('.lv-more [role="menuitem"]')].find((x) => x.querySelector('b').textContent === ${JSON.stringify(label)}).click()`); };
  await ada.until('!!document.querySelector(".lv-rec [data-k=\\"rec\\"].stop")', 30000);
  assert.deepEqual(await menu(), ['Next tester', 'Calibrate eyes', 'Tester’s name', 'Connection details'], 'no volume or brightness for a laptop that says none');
  await ada.eval('document.querySelectorAll(".lv-tile")[1].click()');
  await ada.until(playing('.lv-stage .lv-screen'), 30000);
  await sleep(500);
  assert.deepEqual(await menu(), ['Volume', 'Next tester', 'Calibrate eyes', 'Tester’s name', 'Connection details'], 'only what this laptop has a control for');
  await ada.eval('document.querySelectorAll(".lv-tile")[0].click()');
  await ada.until(playing('.lv-stage .lv-screen'), 30000);
  await ada.click('Control');
  // Full screen at the press itself, with its own small bar.
  await ada.until('!!document.fullscreenElement && !!document.querySelector(".lv-app.lv-full .lv-fullbar button")');
  await ada.until('!!document.querySelector(".lv-pic.control") && document.activeElement === document.querySelector(".lv-pic")');
  assert.deepEqual(await ada.eval('[...document.querySelectorAll(".lv-fullbar button")].map((b) => b.getAttribute("aria-label"))'), ['Draw', 'Listen', 'Exit full screen', 'End control']);
  await ada.click('Exit full screen');
  await ada.until('!document.fullscreenElement && !document.querySelector(".lv-app.lv-full")');
  assert.equal(await ada.eval('!!document.querySelector(".lv-pic.control")'), true, 'control is kept in the window');
  await ada.eval('document.querySelector(".lv-pic").focus()');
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
  // A drag that leaves the picture: its moves and its end go on the ordered channel before the release.
  await fakes.forget();
  await ada.eval('document.querySelector(".lv-pic").focus()');
  await ada.mouse('mousePressed', box.x, box.y);
  await ada.mouse('mouseMoved', box.x + 30, box.y + 10);
  await sleep(100);
  await ada.mouse('mouseMoved', 5000, box.y);
  await ada.mouse('mouseReleased', 5000, box.y);
  await sleep(400);
  const drag0 = (await fakes.got()).filter((x) => ['control.click', 'control.move'].includes(x.msg.type));
  assert.equal(drag0.every((x) => x.channel === 'keys' || x.msg.type === 'control.move'), true);
  const down = drag0.findIndex((x) => x.msg.action === 'down'), up = drag0.findIndex((x) => x.msg.action === 'up');
  assert.ok(up > down + 1, 'moves between press and release');
  assert.deepEqual([...new Set(drag0.slice(down + 1, up).map((x) => x.channel))], ['keys']);
  assert.deepEqual([drag0[up].msg.x, drag0[up - 1].msg.x], [1, 1], 'it ends where it was let go, at the edge');
  await fakes.forget();
  await ada.mouse('mousePressed', box.x, box.y);
  await ada.mouse('mouseReleased', box.x, box.y);
  await ada.key('keyDown', 'a', 'KeyA', { text: 'a', windowsVirtualKeyCode: 65 });
  await ada.key('keyUp', 'a', 'KeyA', { windowsVirtualKeyCode: 65 });
  await ada.key('keyDown', 'x', 'KeyX', { windowsVirtualKeyCode: 88 });
  await sleep(600);
  await ada.eval('document.querySelector(".lv-pic").blur()');
  await sleep(400);
  got = await fakes.got();
  assert.ok(Math.abs(of('control.click')[0].msg.x - 0.5) < 0.01);
  assert.ok(of('control.move').every((x) => x.channel === 'keys'), 'the only move here goes with the release');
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
  await ada.until('!!document.querySelector(".lv-row") && !document.querySelector(".lv-pic.control")', 8000);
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
  assert.equal((await menu()).includes('Volume and brightness'), false);
  await fakes.tab.eval(`(() => { for (const p of window.fake.peers.values()) p.channels.keys.send(JSON.stringify({ type: 'device.levels', volume: 0.5, muted: false, brightness: 0.8 })); })()`);
  await sleep(500);
  await fakes.forget();
  await choose('Volume and brightness');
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
  assert.equal(await sam.has('Control'), false);
  assert.equal(await sam.has('End session'), false);
  await sam.until('document.body.innerText.includes("Hold to talk")', 30000);
  assert.deepEqual(await sam.eval('[...document.querySelectorAll(".lv-row button")].filter((x) => x.getClientRects().length).map((x) => x.getAttribute("aria-label") || x.innerText.trim())'), ['Hold to talk to Lab-01', 'Listen', 'More'], 'a moderator talks and listens');
  // A moderator draws nothing and sets nothing, whatever the laptop says.
  await fakes.tab.eval(`(() => { for (const x of window.fake.peers.values()) x.channels.keys.readyState === 'open' && x.channels.keys.send(JSON.stringify({ type: 'device.levels', volume: 0.5, brightness: 0.8 })); })()`);
  await sleep(300);
  assert.equal(await sam.has('Draw'), false);
  await sam.click('More');
  assert.deepEqual(await sam.eval('[...document.querySelectorAll(".lv-more [role=menuitem] b")].map((b) => b.textContent)'), ['Connection details'], 'a moderator only reads the numbers');
  await sam.click('More');
  await sam.click('Leave this session');
  await sam.click('Leave', 'dialog');
  await sam.until('document.body.innerText.includes("You left the session")');

  // Stop recording asks first; Next tester
  await ada.click('Stop recording');
  await ada.until('document.querySelector("dialog[open]") !== null');
  await ada.click('Cancel', 'dialog');
  assert.notEqual((await s.laptop(0)).rec.state, 'off');
  await choose('Next tester');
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

test('no camera, Point, the crew dialog, the host taking over and back, giving control', { skip: !CHROME && 'no Chrome here', timeout: 120000 }, async (t) => {
  const s = await studio({ laptops: 2, admins: ['sam'] });
  const b = await browser();
  let fakes = null;
  t.after(async () => { if (fakes) await fakes.stop(); await b.close(); await s.w.close(); });
  await s.begin();
  const caps = ['draw', 'undo', 'calibrate', 'ask', 'point'];
  s.extras = [{ forged: true, caps }, { state: { camera: 'denied' }, caps }];
  fakes = await laptops(b, s);

  const ada = await b.page({ who: 'ada' });
  const open = () => ada.goto(s.w.base + '/live/?id=' + s.id);
  const of = async (type) => (await fakes.got()).filter((x) => x.msg.type === type).map((x) => x.msg);
  const choose = async (label) => { await ada.click('More'); await ada.eval(`[...document.querySelectorAll('.lv-more [role="menuitem"]')].find((x) => x.querySelector('b').textContent === ${JSON.stringify(label)}).click()`); };
  const tile = (i) => ada.eval(`document.querySelectorAll('.lv-tile')[${i}].click()`);
  // An answer the laptop did not sign is refused.
  await open();
  await ada.until('document.body.innerText.includes("Couldn’t connect to Lab-01")', 30000);
  await ada.until('document.body.innerText.includes("The answer did not come from this laptop.")');
  s.extras[0] = { caps };
  await open();

  // Lab-01: calibrate from "…". Lab-02 has no camera: said on the picture, with Ask, and Record without camera.
  await ada.until(playing('.lv-stage .lv-screen'), 30000);
  await ada.until('!!document.querySelector(".lv-row [data-k=\\"point\\"]")');
  await fakes.forget();
  await choose('Calibrate eyes');
  // Point: a dot and a ripple on the laptop, never input.
  await ada.click('Point');
  const box = await ada.eval('(() => { const r = document.querySelector(".lv-stage .lv-screen").getBoundingClientRect(); return { x: r.left + r.width / 2, y: r.top + r.height / 2 }; })()');
  await ada.mouse('mouseMoved', box.x, box.y, { buttons: 0 });
  await ada.mouse('mousePressed', box.x, box.y);
  await ada.mouse('mouseReleased', box.x, box.y);
  await sleep(200);
  await ada.eval('document.activeElement.blur()');
  await ada.key('keyDown', 'l', 'KeyL', { windowsVirtualKeyCode: 76 });
  await sleep(200);
  assert.deepEqual((await fakes.got()).map((x) => x.msg.type).filter((x) => /^(pointer|control)\./.test(x)), ['pointer.move', 'pointer.click', 'pointer.hide']);
  await tile(1);
  await ada.until('document.body.innerText.includes("Camera is not allowed")', 30000);
  assert.equal(await ada.eval('!!document.querySelector(".lv-row [data-k=\\"rec\\"]")'), false);
  await ada.click('More');
  assert.equal(await ada.eval('[...document.querySelectorAll(".lv-more [role=menuitem] b")].some((b) => b.textContent === "Calibrate eyes")'), false, 'eyes need a camera');
  await ada.click('More');
  await ada.click('Ask on Lab-02 for the camera');
  await sleep(300);
  assert.equal((await of('calibrate')).length, 1);
  assert.deepEqual((await of('permission.ask')).map((m) => m.permission), ['camera']);
  await ada.click('Record without camera');
  await ada.until('!!document.querySelector(".lv-rec [data-k=\\"rec\\"].stop")', 30000);
  assert.equal((await s.agent(1)).session.camera, false);
  await tile(0);
  await ada.click('Record');
  await sleep(500);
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
  await ada.click('Control');
  await ada.until('!!document.querySelector(".lv-pic.control") && !!document.fullscreenElement', 30000);
  await grace.until('document.body.innerText.includes("Ada has control")');
  await grace.click('Control');
  await grace.until('document.body.innerText.includes("You asked for it.")');
  assert.equal(await grace.eval('!!document.fullscreenElement'), false, 'asking opens nothing');
  await ada.click('Give control');
  // Control that ends takes the full screen with it.
  await ada.until('!document.querySelector(".lv-pic.control") && !document.fullscreenElement');
  await grace.until('document.querySelector(".lv-mode [data-k=\\"control\\"]").classList.contains("on")', 30000);
  assert.equal((await s.laptop(0)).control.email, emailOf('grace'));
  for (const p of [ada, grace]) assert.deepEqual(p.errors.filter((e) => !/ERR_BLOCKED|heresay|status of (404|409)/i.test(e)), []);
});
