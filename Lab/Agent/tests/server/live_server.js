'use strict';
// For tests/live.rs: the real server/lab app on 127.0.0.1 (made-up people of example.com, in-memory Data Store, no network) and the
// real live page in a headless Chrome with a throwaway profile and fake devices. The laptop is the real agent, in the Rust test.
// The two talk in lines: this prints what it did and what it needs, the test answers on standard input.
const http = require('node:http');
const path = require('node:path');
const crypto = require('node:crypto');
const readline = require('node:readline');
const T = path.join(__dirname, '../../../../server/lab/test');
const { world, lab, ENV, PEOPLE, emailOf, must } = require(path.join(T, 'helpers-labs'));
const { browser, sleep } = require(path.join(T, 'helpers-browser'));

const say = (line) => process.stdout.write(line + '\n');
const lines = readline.createInterface({ input: process.stdin });
const waiting = [], arrived = [];
lines.on('line', (l) => { const w = waiting.shift(); if (w) w(l); else arrived.push(l); });
lines.on('close', () => process.exit(0));
const hear = () => new Promise((r) => { if (arrived.length) r(arrived.shift()); else waiting.push(r); });
const expect = async (word) => { const l = await hear(); if (!l.startsWith(word)) throw new Error('expected ' + word + ', heard ' + l); return l.slice(word.length).trim(); };
// Tell the test, and wait until it has done it.
const ask = async (line) => { say(line); await expect('OK'); };

const playing = (sel) => `(() => { const v = document.querySelector(${JSON.stringify(sel)}); return !!v && !v.hidden && v.videoWidth > 0 && v.currentTime > 0; })()`;
const KEY = crypto.generateKeyPairSync('ed25519').privateKey.export({ format: 'der', type: 'pkcs8' }).toString('base64');

(async () => {
  let app = null;
  const server = http.createServer((req, res) => app(req, res));
  await new Promise((r) => server.listen(0, '127.0.0.1', r));
  const base = 'http://127.0.0.1:' + server.address().port;
  const w = await world({ env: { ...ENV, LAB_ORIGIN: base, LAB_PERMIT_KEY: KEY } });
  Object.defineProperty(w.clock, 'now', { get: () => Date.now() }); // the agent signs with the real time
  w.published.version = process.env.LAB_NEWEST;
  app = w.made.handler;
  const place = await lab(w, 'Northside Lab');
  (w.fake.data.WorkDriveLink ||= []).push({ ROWID: 'wd1', user_id: PEOPLE.ada, email: emailOf('ada') });
  say('PORT ' + server.address().port);

  const code = await expect('CODE');
  must(await w.call('ada', 'POST', `/api/labs/${place}/laptops/claim`, { code }));
  say('CLAIMED');
  await expect('READY');

  const b = await browser();
  const ada = await b.page({ who: 'ada' });
  let done = false;
  try {
    await ada.goto(base + '/live/?place=' + place);
    // Keeps the connections, to read their own numbers afterwards. `max-bundle` works round a page limit: each attempt's
    // offer must fit 8000 characters with its permit, and Chrome repeats every candidate on all five m-lines. With the
    // loopback candidates this test needs (and on a laptop with two or three network interfaces) it does not fit.
    await ada.eval(`(() => { window.__pcs = []; const R = window.RTCPeerConnection; window.RTCPeerConnection = class extends R { constructor(c) { super({ ...c, bundlePolicy: 'max-bundle' }); window.__pcs.push(this); } }; })()`);
    await ada.until('!!document.querySelector("#lv-name")');
    await ada.until('document.querySelectorAll(".lv-pick input:checked").length === 1', 30000);
    await ada.eval(`(() => { document.querySelector('#lv-name').value = 'Checkout test'; document.querySelector('#lv-site').value = 'https://shop.example.com'; })()`);
    await ada.click('Start session');
    await ada.until('location.search.startsWith("?id=") && !!document.querySelector(".lv-card")');
    const id = await ada.eval('new URLSearchParams(location.search).get("id")');
    const state = async () => must(await w.call('ada', 'GET', `/api/labs/live/${id}/changes`)).state;
    const laptop = async () => (await state()).laptops[0];
    const until = async (what, f, ms = 20000) => { for (const end = Date.now() + ms; ;) { if (await f()) return; if (Date.now() > end) throw new Error('never: ' + what); await sleep(200); } };

    // The lobby: connected, checks said by the laptop, its pictures playing
    await ada.until('document.querySelectorAll(".lv-card .lv-checks li.ok").length >= 4', 30000);
    await ada.until(playing('.lv-card video'), 30000);
    say('STEP lobby ' + (await ada.eval('JSON.stringify([...document.querySelectorAll(".lv-card .lv-checks li")].map((l) => l.className + ":" + l.innerText.replace(/\\s+/g, " ")))')));
    await ada.click('Record');
    await ada.until('!!document.querySelector(".lv-rail .lv-tile")');
    await ada.until(playing('.lv-stage .lv-screen'), 30000);
    await until('recording on', async () => (await laptop()).rec.state === 'on');
    await ask('CHECK recording');

    // Control: a click, twenty presses timed, one held and let go by losing the focus
    const box = () => ada.eval('(() => { const r = document.querySelector(".lv-stage .lv-screen").getBoundingClientRect(); return { x: r.left + r.width / 2, y: r.top + r.height / 2 }; })()');
    const focus = () => ada.eval('document.querySelector(".lv-pic").focus()');
    const down = (key) => ada.key('keyDown', key, 'Key' + key.toUpperCase(), { text: key, windowsVirtualKeyCode: key.toUpperCase().charCodeAt(0) });
    const up = (key) => ada.key('keyUp', key, 'Key' + key.toUpperCase(), { windowsVirtualKeyCode: key.toUpperCase().charCodeAt(0) });
    await ada.click('Take control');
    await ada.until('!!document.querySelector(".lv-pic.control")');
    await sleep(2500); // the laptop hears who has control within a second or so
    await focus();
    const at = await box();
    await ada.mouse('mouseMoved', at.x, at.y, { buttons: 0 });
    await ada.mouse('mousePressed', at.x, at.y);
    await ada.mouse('mouseReleased', at.x, at.y);
    for (let i = 0; i < 20; i++) {
      say('SENT ' + Date.now());
      await down('a'); await sleep(40); await up('a'); await sleep(110);
    }
    await down('x');
    await sleep(1600);
    await ask('CHECK held');
    await ada.eval('document.querySelector(".lv-pic").blur()');
    await sleep(500);
    await ask('CHECK released');

    // Ten quiet seconds for the test to measure, then the browser's own numbers
    await ask('MEASURE');
    const stats = await ada.eval(`(async () => {
      const out = [];
      for (const pc of window.__pcs.filter((p) => p.connectionState === 'connected')) {
        const all = [...(await pc.getStats()).values()];
        const pair = all.find((s) => s.type === 'candidate-pair' && s.nominated) || {};
        for (const s of all.filter((x) => x.type === 'inbound-rtp')) out.push({ kind: s.kind, mid: s.mid, width: s.frameWidth, frames: s.framesDecoded, dropped: s.framesDropped, fps: s.framesPerSecond, lost: s.packetsLost, packets: s.packetsReceived, pli: s.pliCount, nack: s.nackCount, bytes: s.bytesReceived,
          jitterMs: s.jitterBufferEmittedCount ? 1000 * s.jitterBufferDelay / s.jitterBufferEmittedCount : null, processingMs: s.framesDecoded ? 1000 * s.totalProcessingDelay / s.framesDecoded : null, rttMs: 1000 * (pair.currentRoundTripTime || 0), freezes: s.freezeCount });
      }
      return JSON.stringify(out);
    })()`);
    say('STATS ' + stats);

    // Talk and draw
    await ada.eval(`document.querySelector('.lv-talk').dispatchEvent(new KeyboardEvent('keydown', { key: ' ', bubbles: true }))`);
    await ada.until('document.querySelector(".lv-talk.on") !== null');
    await sleep(2500);
    await ada.eval(`document.querySelector('.lv-talk').dispatchEvent(new KeyboardEvent('keyup', { key: ' ', bubbles: true }))`);
    await sleep(800);
    await ada.click('Draw');
    await ada.mouse('mousePressed', at.x, at.y);
    await ada.mouse('mouseMoved', at.x + 60, at.y + 40);
    await sleep(150);
    await ada.mouse('mouseReleased', at.x + 60, at.y + 40);
    await ada.click('Draw');
    await sleep(500);
    await ask('CHECK talked-and-drew');

    // A bad network: loss and delay both ways, then nothing at all while a key is held
    if (!(await ada.eval('!!document.querySelector(".lv-pic.control")'))) await ada.click('Take control');
    await ada.until('!!document.querySelector(".lv-pic.control")');
    await ask('FAULT lossy');
    await sleep(1500);
    await focus();
    for (let i = 0; i < 20; i++) { await down('q'); await sleep(40); await up('q'); await sleep(110); }
    await sleep(2000);
    await ask('CHECK lossy');
    await focus();
    await down('z');
    await sleep(800);
    await ask('FAULT black');
    await sleep(2600);
    await ask('CHECK black');
    await ask('FAULT none');
    await up('z');
    const before = await ada.eval('document.querySelector(".lv-stage .lv-screen").currentTime');
    await ada.until(`(() => { const v = document.querySelector('.lv-stage .lv-screen'); return !!v && v.currentTime > ${before} + 1; })()`, 30000);
    say('STEP recovered');

    // Stop, next tester, end
    await ada.click('Stop recording');
    await ada.until('document.querySelector("dialog[open]") !== null');
    await ada.click('Stop recording', 'dialog');
    await until('recording off', async () => (await laptop()).rec.state === 'off');
    await ask('CHECK stopped');
    await ada.click('Next tester');
    await ada.until('!!document.querySelector("dialog[open] input") && document.querySelector("dialog[open] input").value !== ""');
    await ada.click('Next tester', 'dialog');
    await ada.until('!document.querySelector("dialog[open]")');
    await sleep(5000);
    await ask('CHECK next-tester');
    await ada.click('End session');
    await ada.click('End session', 'dialog');
    await ada.until('document.body.innerText.includes("Session ended")');
    await sleep(3000);
    await ask('CHECK ended');
    const errors = ada.errors.filter((e) => !/ERR_BLOCKED|heresay|status of (404|409)/i.test(e));
    if (errors.length) throw new Error('page errors: ' + errors.join(' | '));
    done = true;
  } finally {
    if (!done) say('STEP page says: ' + (await ada.text().catch(() => '?')).replace(/\s+/g, ' ').slice(0, 600));
    await b.close();
  }
  say('DONE');
  await w.close();
  process.exit(0);
})().catch((e) => { say('FAIL ' + String(e && e.stack || e).replace(/\n/g, ' | ')); process.exit(1); });
