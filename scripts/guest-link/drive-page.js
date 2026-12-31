'use strict';
// Drives the room page in headless Chrome (fake camera and microphone) over its debugging port: types a name, asks to
// join, then reports what the page shows. The Mac's side (line/main.swift) and this one take turns through empty files
// in <marks>. Nothing outside this Mac is reached: Chrome resolves no other name, and going to the call is only seen.
// Usage: node drive-page.js <debug port> <page address> <marks>
const fs = require('node:fs');
const [port, address, marks] = process.argv.slice(2);
const wait = (ms) => new Promise((r) => setTimeout(r, ms));
(async () => {
  let target;
  for (let i = 0; i < 100 && !target; i++) {
    try { target = (await (await fetch(`http://127.0.0.1:${port}/json/list`)).json()).find((t) => t.type === 'page'); } catch (_) { /* not up yet */ }
    if (!target) await wait(100);
  }
  const socket = new WebSocket(target.webSocketDebuggerUrl);
  await new Promise((r) => { socket.onopen = r; });
  let n = 0; const waiting = new Map(); let gone = [];
  socket.onmessage = (m) => {
    const o = JSON.parse(m.data);
    if (waiting.has(o.id)) { waiting.get(o.id)(o); waiting.delete(o.id); }
    if (o.method === 'Page.frameRequestedNavigation' && /zoom\.us/.test(o.params.url)) gone.push(o.params.url);
  };
  const send = (method, params) => new Promise((r) => { waiting.set(++n, r); socket.send(JSON.stringify({ id: n, method, params })); });
  const page = async (code) => (await send('Runtime.evaluate', { expression: code, returnByValue: true, awaitPromise: true })).result?.result?.value;
  const until = async (test, seconds) => { for (let i = 0; i < seconds * 10; i++) { if (await test()) return true; await wait(100); } return false; };
  const shows = (code, seconds) => until(() => page(code), seconds);
  const marked = (name) => until(() => fs.existsSync(`${marks}/${name}`), 60);
  const mark = (name) => fs.writeFileSync(`${marks}/${name}`, '');
  let failed = 0;
  const report = (ok, what) => { if (!ok) failed++; console.log(`${ok ? 'ok  ' : 'FAIL'} page: ${what}`); };
  const join = async () => {
    await send('Page.navigate', { url: 'about:blank' });
    await send('Page.navigate', { url: address });
    const asks = await shows(`!!document.getElementById('join') && !document.getElementById('join').hidden`, 20);
    gone = [];
    await page(`document.getElementById('name').value = 'Asha'; document.getElementById('join').requestSubmit(); true`);
    return asks;
  };
  const says = (words, seconds) => shows(`(document.getElementById('status') || {}).textContent?.includes(${JSON.stringify(words)})`, seconds);
  await send('Page.enable', {});

  report(await join(), 'asks only for a name');
  report(await shows(`!document.getElementById('room').hidden`, 30), 'is in the room once let in');
  report(await shows(`document.getElementById('picture').videoWidth > 0`, 20), 'sees the room\u2019s picture');
  await page(`document.getElementById('line').value = 'hello'; document.getElementById('say').requestSubmit(); true`);
  report(await shows(`document.getElementById('chat').textContent.includes('welcome')`, 20), 'gets the host\u2019s line');

  report(await shows(`!document.getElementById('who').hidden && document.getElementById('to').options[1].textContent === 'To Priya'`, 10), 'is offered a private line to the host');
  const pick = (value) => page(`(() => { const t = document.getElementById('to'); t.value = '${value}'; t.dispatchEvent(new Event('change')); return document.getElementById('readers').textContent; })()`);
  report(await pick('host') === 'Only Priya will read this.', 'says who will read it');
  await page(`document.getElementById('line').value = 'just you'; document.getElementById('say').requestSubmit(); true`);
  report(await page(`document.getElementById('to').value === '' && document.getElementById('readers').textContent === 'Everyone in the room will read this.'`), 'is back to everyone after sending');
  report(await page(`document.getElementById('chat').textContent.includes('You, to Priya')`), 'shows it as private');
  if (process.env.GUEST_SHOT) {
    await page(`if (document.getElementById('chatButton').getAttribute('aria-expanded') !== 'true') document.getElementById('chatButton').click(); true`);
    await pick('host');
    for (const [name, width, height, mobile] of [['wide', 1100, 720, false], ['phone', 390, 780, true]]) {
      await send('Emulation.setDeviceMetricsOverride', { width, height, deviceScaleFactor: 1, mobile });
      await wait(600);
      fs.writeFileSync(`${process.env.GUEST_SHOT}-${name}.png`, Buffer.from((await send('Page.captureScreenshot', {})).result.data, 'base64'));
    }
    await send('Emulation.clearDeviceMetricsOverride', {});
    await pick('');
  }
  report(await says('Moving everyone to the same call', 30), 'is told it is moving');
  report(await until(() => gone.length === 1, 20), 'goes to the call\u2019s address, once');
  await marked('moved');

  await join();
  report(await says('on a call', 30), 'a new page with a call on waits to be let in');
  await marked('asked');
  report(gone.length === 0, 'and has no address for the call while it waits');
  report(await until(() => gone.length === 1, 30), 'let in, it goes to the call');
  await wait(2500);
  mark('straight-done');

  await marked('call-over');
  // A browser that can't reach the Mac: a connection only through a relay, and there is none.
  const blocked = await send('Page.addScriptToEvaluateOnNewDocument', { source: `const Real = window.RTCPeerConnection; window.RTCPeerConnection = function (c) { return new Real({ ...c, iceTransportPolicy: 'relay' }); };` });
  await join();
  report(await says('couldn\u2019t start', 60), 'is told the call couldn\u2019t start, and keeps waiting');
  mark('told');
  report(await until(() => gone.length === 1, 30), 'goes to the call once it is up');
  mark('away-done');
  await send('Page.removeScriptToEvaluateOnNewDocument', { identifier: blocked.result.identifier });

  await marked('direct-again');
  await join();
  report(await shows(`!document.getElementById('room').hidden`, 30), 'connects directly again once the call is gone');
  await wait(3000);
  await page(`document.getElementById('leave').click(); true`);
  await wait(500);
  socket.close();
  process.exit(failed ? 1 : 0);
})();
