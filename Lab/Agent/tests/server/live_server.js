'use strict';
// For tests/live.rs: the real server/lab app on 127.0.0.1 (made-up people of example.com, in-memory Data Store, no network) and the
// real live page in a headless Chrome with a throwaway profile and fake devices. The laptop is the real agent, in the Rust test.
// Zoho is the pretend one of the server's own tests; the take is uploaded to it after the session (CR40).
// The two talk in lines: this prints what it did and what it needs, the test answers on standard input.
const http = require('node:http');
const path = require('node:path');
const crypto = require('node:crypto');
const readline = require('node:readline');
const T = path.join(__dirname, '../../../../server/lab/test');
const { world, lab, ENV, PEOPLE, emailOf, must } = require(path.join(T, 'helpers-labs'));
const { browser, sleep } = require(path.join(T, 'helpers-browser'));
const { fakeZoho, CHUNK } = require(path.join(T, 'helpers-upload'));
const A = path.join(T, '../appsail');
const { makeHttp } = require(path.join(A, 'upload-http'));
const WR = require(path.join(A, 'workdrive-rules'));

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
  const z = await fakeZoho({ idPrefix: 'FILEID' });
  const fetch = (url, o) => { const to = z.rewrite(url); return globalThis.fetch(to.url, { ...o, headers: { ...(o && o.headers), ...to.headers } }); };
  const env = { ...ENV, LAB_ORIGIN: base, LAB_PERMIT_KEY: KEY, ZOHO_CLIENT_ID: 'client-id', ZOHO_CLIENT_SECRET: 'client-secret' };
  const w = await world({ env, app: { fetch, uploadSend: makeHttp({ rewrite: z.rewrite, headStart: 20 }), uploadBig: 2 * CHUNK } });
  Object.defineProperty(w.clock, 'now', { get: () => Date.now() }); // the agent signs with the real time
  w.published.version = process.env.LAB_NEWEST;
  app = w.made.handler;
  const place = await lab(w, 'Northside Lab');
  (w.fake.data.WorkDriveLink ||= []).push({ ROWID: 'wd1', user_id: PEOPLE.ada, dc: 'in', zuid: 'z1', refresh_token: WR.encryptToken('MAIN-RT', env), email: emailOf('ada'), created: 1 });
  (w.fake.data.LabUploadPermission ||= []).push({ ROWID: 'up1', user_id: PEOPLE.ada, dc: 'in', zuid: 'z1', refresh_token: WR.encryptToken('NARROW-RT', env), created: 2 });
  say('ZOHO ' + z.base);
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
    // Keeps the connections, to read their own numbers afterwards.
    await ada.eval(`(() => { window.__pcs = []; const R = window.RTCPeerConnection; window.RTCPeerConnection = class extends R { constructor(c) { super(c); window.__pcs.push(this); } }; })()`);
    await ada.until('!!document.querySelector("#lv-name")');
    await ada.until('document.querySelectorAll(".lv-pick input:checked").length === 1', 30000);
    await ada.eval(`(() => { document.querySelector('#lv-name').value = 'Checkout test'; document.querySelector('#lv-site').value = 'https://shop.example.com'; })()`);
    await ada.click('Start session');
    await ada.until('location.search.startsWith("?id=") && !!document.querySelector(".lv-stage")');
    const id = await ada.eval('new URLSearchParams(location.search).get("id")');
    const control = async () => {
      await ada.click('Control');
      await ada.until('!!document.querySelector(".lv-pic.control")');
      await sleep(500);
      if (await ada.has('Exit full screen')) await ada.click('Exit full screen');
    };
    const state = async () => must(await w.call('ada', 'GET', `/api/labs/live/${id}/changes`)).state;
    const laptop = async () => (await state()).laptops[0];
    const until = async (what, f, ms = 20000) => { for (const end = Date.now() + ms; ;) { if (await f()) return; if (Date.now() > end) throw new Error('never: ' + what); await sleep(200); } };

    if (!(await laptop()).key) throw new Error('the page has no key to check the laptop with');

    // One layout, no lobby (CR44): connected, its picture playing, nothing said to be wrong
    await ada.until(playing('.lv-stage .lv-screen'), 30000);
    say('STEP connected ' + (await ada.eval('JSON.stringify(document.querySelector(".lv-stagehead").innerText.replace(/\\s+/g, " "))')));
    await ada.click('Record');
    await ada.until(playing('.lv-stage .lv-screen'), 30000);
    await until('recording on', async () => (await laptop()).rec.state === 'on');
    await ask('CHECK recording');

    // Control: a click, twenty presses timed, one held and let go by losing the focus
    const box = () => ada.eval('(() => { const r = document.querySelector(".lv-stage .lv-screen").getBoundingClientRect(); return { x: r.left + r.width / 2, y: r.top + r.height / 2 }; })()');
    const focus = () => ada.eval('document.querySelector(".lv-pic").focus()');
    const down = (key) => ada.key('keyDown', key, 'Key' + key.toUpperCase(), { text: key, windowsVirtualKeyCode: key.toUpperCase().charCodeAt(0) });
    const up = (key) => ada.key('keyUp', key, 'Key' + key.toUpperCase(), { windowsVirtualKeyCode: key.toUpperCase().charCodeAt(0) });
    await control();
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

    // A bad network: loss and delay both ways, then a good one, then nothing at all while a key is held
    if (!(await ada.eval('!!document.querySelector(".lv-pic.control")'))) await control();
    await ask('FAULT lossy');
    await sleep(1500);
    await focus();
    for (let i = 0; i < 20; i++) { await down('q'); await sleep(40); await up('q'); await sleep(110); }
    await sleep(2000);
    await ask('CHECK lossy');
    // A good line again first: a press more than 500 ms late is dropped by design (PROTOCOL-live.md), and this one has to arrive.
    await ask('FAULT none');
    await sleep(2000);
    await focus();
    await down('z');
    await ask('CHECK pressed');
    await ask('FAULT black');
    await sleep(2600);
    await ask('CHECK black');
    await ask('FAULT none');
    await up('z');
    const before = await ada.eval('document.querySelector(".lv-stage .lv-screen").currentTime');
    await ada.until(`(() => { const v = document.querySelector('.lv-stage .lv-screen'); return !!v && v.currentTime > ${before} + 1; })()`, 30000);
    say('STEP recovered');

    // A moderator joins: sees the laptop, writes in the chat and a note. The host names a section.
    const act = async (who, what, body) => must(await w.call(who, 'POST', `/api/labs/live/${id}/${what}`, body));
    await act('ada', 'crew', { email: emailOf('grace'), role: 'moderator' });
    const grace = await b.page({ who: 'grace' });
    await grace.goto(base + '/live/?id=' + id);
    await grace.until(playing('.lv-stage .lv-screen'), 30000);
    const lap = (await laptop()).laptop;
    await act('grace', 'say', { laptop: lap, kind: 'chat', text: 'Chat words here' });
    await act('grace', 'say', { laptop: lap, kind: 'note', text: 'Note words here' });
    await act('ada', 'section', { do: 'add', laptop: lap, name: 'Find a blue shirt' });
    const refused = await w.call('grace', 'POST', `/api/labs/live/${id}/control`, { laptop: lap, do: 'take' });
    if (refused.status !== 403) throw new Error('a moderator took control: ' + refused.status);
    for (const tab of [grace, ada]) {
      await tab.until('document.body.textContent.includes("Note words here")');
      await tab.eval('[...document.querySelectorAll("button")].find((x) => x.textContent.trim().startsWith("Chat")).click()');
      await tab.until('document.body.textContent.includes("Chat words here")');
    }
    say('STEP crew, chat, note and section');
    await sleep(3000);

    // Stop, next tester, end
    await ada.click('Stop recording');
    await ada.until('document.querySelector("dialog[open]") !== null');
    await ada.click('Stop recording', 'dialog');
    await until('recording off', async () => (await laptop()).rec.state === 'off');
    await ask('CHECK stopped');
    await ada.click('More');   // "Next tester" is in the "…" menu
    await ada.eval('[...document.querySelectorAll(".lv-more button")].find((x) => x.innerText.startsWith("Next tester")).click()');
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
  // The agent sends the take now that the session is over.
  await expect('UPLOADED');
  const names = [...z.files.values()].filter((f) => f.data && f.status === '1').map((f) => f.name);
  const packages = (w.fake.data.LabPackage || []).filter((r) => String(r.pkg_key || '').startsWith('w-'));
  // What the crew wrote is in the recording's folder, and no longer in the log.
  const textOf = (name) => { const f = [...z.files.values()].find((x) => x.name === name && x.data && x.status === '1'); return f ? f.data.toString() : ''; };
  const notes = textOf('notes.jsonl'), chat = textOf('chat.jsonl'), web = textOf('lab-web.json');
  if (!notes.includes('Note words here') || notes.includes('Chat words here')) throw new Error('notes.jsonl: ' + notes);
  if (!chat.includes('Chat words here')) throw new Error('chat.jsonl: ' + chat);
  if (!web.includes('Find a blue shirt') || web.includes('chat.jsonl')) throw new Error('lab-web.json: ' + web);
  for (const end = Date.now() + 10000; JSON.stringify(w.fake.data.LabLiveEvent).includes('words here');) { if (Date.now() > end) throw new Error('the words are still in the log'); await sleep(200); }
  say('STEP the words went with the recording and left the log');

  // The host opens the recording from the list and it plays, with its note and section.
  const list = must(await w.call('ada', 'GET', '/api/lab/sessions')).sessions;
  if (list.length !== 1) throw new Error('recordings: ' + JSON.stringify(list));
  const b2 = await browser();
  try {
    const player = await b2.page({ who: 'ada' });
    await player.goto(base + '/recordings/');
    await player.until('!!document.querySelector("a[href*=session]")', 20000);
    const href = await player.eval('document.querySelector("a[href*=session]").href');
    await player.goto(href);
    try {
      await player.until('!!document.querySelector("video") && [...document.querySelectorAll("video")].some((v) => v.readyState >= 2 && v.videoWidth > 0)', 30000);
      await player.until('document.body.textContent.includes("Note words here") && document.body.textContent.includes("Find a blue shirt")');
    } catch (e) { throw new Error(e.message + ' | page: ' + (await player.text()).replace(/\s+/g, ' ').slice(0, 500) + ' | ' + player.errors.join(' ; ').slice(0, 500)); }
    if (await player.eval('document.body.textContent.includes("Chat words here")')) throw new Error('the chat is on the recording page');
    await player.eval('(() => { for (const v of document.querySelectorAll("video")) { v.muted = true; v.play().catch(() => {}); } })()');
    await player.until('[...document.querySelectorAll("video")].some((v) => v.currentTime > 1)', 20000);
    say('STEP the recording plays');
  } finally { await b2.close(); }
  say('ZOHOHAS ' + JSON.stringify({ names, packages: packages.map((r) => r.status || r.state) }));
  await w.close();
  await z.close();
  process.exit(0);
})().catch((e) => { say('FAIL ' + String(e && e.stack || e).replace(/\n/g, ' | ')); process.exit(1); });
