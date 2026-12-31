'use strict';
// The live pages in a headless Chrome, against Lab's real server code, with a pretend laptop (helpers-browser.js). Skipped without Chrome.
const test = require('node:test');
const assert = require('node:assert/strict');
const { studio, emailOf, must } = require('./helpers-live');
const { CHROME, browser, laptops, sleep } = require('./helpers-browser');

const playing = (sel) => `(() => { const v = document.querySelector(${JSON.stringify(sel)}); return !!v && !v.hidden && v.videoWidth > 0 && v.currentTime > 0; })()`;

test('a session from start to end, with a pretend laptop', { skip: !CHROME && 'no Chrome here', timeout: 120000 }, async (t) => {
  const s = await studio({ laptops: 2 });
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
  await ada.until('document.body.innerText.includes("Lab-02 is not connected")', 20000);
  assert.equal(await ada.has('Try again now'), true);
  await ada.click('Open Lab-01');

  // End (9h, 9j)
  await ada.click('End session');
  await ada.click('End session', 'dialog');
  await ada.until('document.body.innerText.includes("Session ended")');
  assert.match(await ada.text(), /The crew no longer has access/);
  assert.deepEqual(ada.errors.filter((e) => !/ERR_BLOCKED|heresay|status of (404|409)/i.test(e)), []);
});
