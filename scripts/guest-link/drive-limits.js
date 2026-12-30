'use strict';
// The limits: too many connections, a busy room, a guest the Mac loses, and somebody turned away. Made-up guests are
// plain requests to the desk. Drives the room page in headless Chrome (fake camera and microphone) over its debugging port: types a name, asks to
// join, then reports what the page shows. The Mac's side (line/main.swift) and this one take turns through empty files
// in <marks>. Nothing outside this Mac is reached: Chrome resolves no other name, and going to the call is only seen.
// Usage: node drive-limits.js <debug port> <page address> <marks>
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
  const mark = (name) => fs.writeFileSync(`${marks}/${name}`, '');
  let failed = 0;
  const report = (ok, what) => { if (!ok) failed++; console.log(`${ok ? 'ok  ' : 'FAIL'} page: ${what}`); };
  const says = (words, seconds) => shows(`(document.getElementById('status') || {}).textContent?.includes(${JSON.stringify(words)})`, seconds);
  const titled = (words, seconds) => shows(`(document.getElementById('title') || {}).textContent?.includes(${JSON.stringify(words)})`, seconds);
  const inRoom = (seconds) => shows(`!document.getElementById('room').hidden`, seconds);

  const url = new URL(address), room = url.hash.slice(1);
  const desk = async (path, ticket, body) => {
    const got = await fetch(url.origin + '/api/guests/desk' + path, { method: body ? 'POST' : 'GET', body: body && JSON.stringify(body),
      headers: { 'x-room': room, ...(ticket ? { 'x-guest-ticket': ticket } : {}) } });
    return { status: got.status, ...(await got.json()) };
  };
  await until(async () => (await desk('', '')).open, 20);

  // More connections than the Mac holds.
  const tries = [];
  for (let i = 0; i < 60; i++) tries.push({ ticket: (await desk('/probe', '', {})).ticket, told: false });
  for (const t of tries) await desk('/signal', t.ticket, { type: 'offer', data: { sdp: 'v=0\r\no=- 1 1 IN IP4 127.0.0.1\r\ns=-\r\nt=0 0\r\n' } });
  const listen = async () => { for (const t of tries) if (!t.told) t.told = ((await desk('/signals?after=0', t.ticket)).signals || []).some((s) => s.type === 'busy'); };
  await wait(4000);
  await listen();
  const early = tries.filter((t) => t.told).length;
  report(early === 4, `60 try at once: the 4 past the Mac's 56 connections are told to try again (${early})`);
  await wait(11000);
  await listen();
  report(tries.every((t) => t.told), 'and those that never knock are told the same, not left');

  // A full door: the page says so, keeps trying, and gets in.
  const door = [];
  for (let i = 0; i < 40; i++) {
    const ticket = (await desk('/probe', '', {})).ticket;
    await desk('/knock', ticket, { name: 'W' + i });
    door.push(ticket);
  }
  const join = async (name) => {
    await send('Page.navigate', { url: 'about:blank' });
    await send('Page.navigate', { url: address });
    await shows(`!!document.getElementById('join') && !document.getElementById('join').hidden && !document.getElementById('go').disabled`, 20);
    // Every connection the page makes is kept, so this can cut one as a failing network would.
    await page(`const Real = window.RTCPeerConnection; window.__pcs = []; window.RTCPeerConnection = function (c) { const p = new Real(c); window.__pcs.push(p); return p; }; const say = window.fetch.bind(window); window.__said = []; window.fetch = (u, o) => { window.__said.push(String((o && o.body) || '')); return say(u, o); }; true`);
    await page(`document.getElementById('name').value = ${JSON.stringify(name)}; document.getElementById('join').requestSubmit(); true`);
  };
  await join('Asha');
  report(await says('The room is busy. Trying again.', 30), 'a full door: the room is busy, trying again');
  report(await shows(`window.__said.some((b) => b.includes('"bye"'))`, 5), 'and hands its ticket back while it waits');
  mark('all');
  await wait(3000);
  for (const ticket of door) await desk('/signal', ticket, { type: 'bye' });
  report(await says('as soon as they say yes', 40), 'with room again it gets to the door by itself');
  mark('admit');
  report(await inRoom(30), 'and is let in');

  // The Mac loses them: told, and the same browser comes straight back.
  await page(`window.__pcs.at(-1).close(); true`);
  report(await titled('Your connection was lost', 60), 'lost by the Mac, and told so');
  await join('Asha');
  report(await inRoom(30), 'comes back in with no second Let in');
  await page(`document.getElementById('leave').click(); true`);
  await wait(1000);

  // Refused twice: both counted, though the page says goodbye the moment it hears.
  for (const time of [1, 2]) {
    await join('Nope');
    report(await titled('didn\u2019t let you in', 30), `refused (${time})`);
    await wait(1500);
  }
  await join('Nope');
  report(await titled('isn\u2019t letting you in', 30), 'turned away the third time: both refusals counted');

  mark('done');
  socket.close();
  process.exit(failed ? 1 : 0);
})();
