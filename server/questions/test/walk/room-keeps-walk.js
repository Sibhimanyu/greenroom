'use strict';
// Day 29, in headless Chrome: the guest page says in one quiet line that the room keeps its last 5 minutes, before you
// come in and while you are in, gives way to "Recording", and says nothing with the switch off. The service and WebRTC
// are stand-ins. Not part of the server tests:   node server/questions/test/walk/room-keeps-walk.js   (WALK_SHOTS=<folder>)
const path = require('node:path');
const { start, wait } = require('./chrome');

const shots = process.env.WALK_SHOTS ? path.resolve(process.env.WALK_SHOTS) : '';
const LINE = 'This room keeps the last 5 minutes, so what you say or show may be saved.';
const failures = [];
let checked = 0, keeps = true;

const api = (method, p) => {
  if (method === 'GET' && p === '/api/guests/desk') return [200, Object.assign({ open: true, title: 'Studio B' }, keeps ? { keeps: true } : {})];
  if (p === '/api/guests/desk/probe') return [201, { ticket: 'b'.repeat(32) }];
  if (p === '/api/guests/desk/signals') return [200, { open: true, signals: [] }];
  return [200, { ok: true }];
};

async function walk(browser, tag, size) {
  const need = async (page, code, what) => {
    checked += 1;
    if (!(await page.until(code, 8))) failures.push(page.name + ': ' + what + ' ' + JSON.stringify(String(await page.ev('document.body.innerText')).replace(/\s+/g, ' ').slice(0, 300)));
  };
  const shown = (id) => `!document.querySelector('#${id}').hidden && document.querySelector('#${id}').offsetParent !== null || getComputedStyle(document.querySelector('#${id}').parentElement).position === 'fixed' && !document.querySelector('#${id}').hidden`;
  const hidden = (id) => `document.querySelector('#${id}').hidden`;
  const snap = async (page, name) => { if (shots) await page.shot(path.join(shots, name + '-' + tag + '.png')); };

  keeps = true;
  const page = await browser.open('keeps ' + tag, '/room/#' + 'a'.repeat(32), size);
  await need(page, shown('keepsBefore') + ` && document.querySelector('#keepsBefore').textContent === ${JSON.stringify(LINE)}`, 'the line before coming in');
  await snap(page, 'guest-before');
  await page.ev(`(() => { const n = document.querySelector('#name'); n.value = 'Maya'; n.dispatchEvent(new Event('input')); document.querySelector('#go').click(); return true; })()`);
  await need(page, `window.__chan.room && window.__chan.room.readyState === 'open'`, 'the channel');
  await page.ev(`window.__push('room', { type: 'allowed' })`);
  await need(page, `!document.querySelector('#room').hidden`, 'let in');
  const room = (more) => page.ev(`window.__push('room', ${JSON.stringify(Object.assign({ type: 'room', questions: '', recording: false, files: true, host: 'Ada' }, more))})`);
  await room({ keeps: true });
  await need(page, shown('keeps') + ' && ' + hidden('recording'), 'the line while in');
  await snap(page, 'guest-in');
  await room({ keeps: true, recording: true });
  await need(page, hidden('keeps') + ' && ' + shown('recording'), 'Recording takes its place');
  await room({ keeps: false });
  await need(page, hidden('keeps') + ' && ' + hidden('recording'), 'the switch off says nothing');
  await room({ keeps: true });
  await need(page, shown('keeps'), 'turned on while in: the line appears');
  await page.close();

  keeps = false;
  const quiet = await browser.open('off ' + tag, '/room/#' + 'a'.repeat(32), size);
  await need(quiet, `document.querySelector('#title').textContent === 'Join Studio B'`, 'the room is found');
  await need(quiet, hidden('keepsBefore') + ' && ' + hidden('keeps'), 'nothing with the switch off');
  // Waiting at the door, told on the channel.
  await quiet.ev(`(() => { const n = document.querySelector('#name'); n.value = 'Maya'; n.dispatchEvent(new Event('input')); document.querySelector('#go').click(); return true; })()`);
  await need(quiet, `window.__chan.room && window.__chan.room.readyState === 'open'`, 'the channel');
  await quiet.ev(`window.__push('room', { type: 'keeps', on: true })`);
  await need(quiet, shown('keepsBefore'), 'turned on while waiting');
  await quiet.close();
}

(async () => {
  const browser = await start(api);
  try {
    await walk(browser, 'laptop', { w: 1280, h: 800 });
    await walk(browser, 'phone', { w: 390, h: 844, mobile: true });
    for (const e of browser.errors) failures.push(e);
  } finally { await browser.stop(); }
  console.log(`${checked} checked, ${failures.length} failed`);
  for (const f of failures) console.log('  ' + f);
  process.exit(failures.length ? 1 : 0);
})();
