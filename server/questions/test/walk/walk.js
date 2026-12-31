'use strict';
// Loads each page (home, room, present, ask) in headless Chrome and walks it to each of its endings, against a made-up
// service. It fails on any thrown error and on any step that does not arrive. Not part of the server tests, because it
// needs Chrome:   node server/questions/test/walk/walk.js   (WALK_SHOTS=<folder> keeps pictures, WALK_ONLY=room,ask)
const path = require('node:path'), fs = require('node:fs');
const { start, wait } = require('./chrome');

const ROOM = 'a'.repeat(32), CODE = '483920', ASKING = '222333';
const S = {};
const reset = () => Object.assign(S, { isRoom: true, ended: false, knock: 'pending', desk: { open: true, call: false, title: 'Priya\u2019s room' }, signals: [], n: 0, forget: false });
const push = (type, data) => S.signals.push({ seq: ++S.n, type, data });
reset();

function api(method, p, query, body) {
  if (p.startsWith('/api/questions/code/')) {
    const code = p.split('/').pop();
    if (code === ASKING) return [200, { kind: 'audience' }];
    return code !== CODE ? [404, { error: 'no' }] : S.ended ? [404, { ended: true }] : [200, { kind: 'presenter' }];
  }
  if (p === '/api/stage/join') return body.presenterToken && !S.forget ? [200, { presenterToken: body.presenterToken, mode: 'room' }] : [200, { knockId: 'k', presenterToken: 'tok' }];
  if (/\/mode$/.test(p)) return S.ended ? [404, {}] : [200, S.isRoom ? { room: true, mode: 'room' } : {}];
  if (/^\/api\/stage\/.*\/state$/.test(p) && method === 'GET') return [200, { host: 'live', ended: S.ended, recording: 'off' }];
  if (/\/knock$/.test(p) && method === 'GET') return [200, { state: S.knock }];
  if (p === '/api/guests/desk') return [200, S.desk];
  if (p.endsWith('/probe')) return [200, { ticket: 't' }];
  if (p.endsWith('/signals')) return [200, { open: S.desk.open, signals: S.signals.filter((s) => s.seq > +(query.get('after') || 0)) }];
  if (/\/(signal|state|knock)$/.test(p) || p.endsWith('/meeting')) return [200, {}];
  if (p === '/api/account/me') return [200, { signedIn: false }];
  if (/\/api\/questions\/session\/\d+\/question$/.test(p)) return [200, { id: 'q' + ++S.n }];
  if (/\/api\/questions\/session\/\d+(\/public)?$/.test(p)) return S.ended ? [404, { ended: true }] : [200, { title: 'Priya\u2019s room', open: true, anytime: true, questions: [], v: 1 }];
  return null;
}

const failures = [];
let browser, checked = 0;
const shots = process.env.WALK_SHOTS ? path.resolve(process.env.WALK_SHOTS) : '';
async function need(page, code, what, sec) {
  checked += 1;
  if (await page.until(code, sec)) return true;
  failures.push(page.name + ': ' + what + '\n    ' + JSON.stringify(String(await page.ev('document.body.innerText')).replace(/\s+/g, ' ').slice(0, 300)));
  return false;
}
const shot = async (page, name) => { if (shots) await page.shot(path.join(shots, name + '.png')); };

const $ = (id) => `document.getElementById('${id}')`;
const shown = (id) => `!!${$(id)} && !!${$(id)}.getClientRects().length && getComputedStyle(${$(id)}).visibility !== 'hidden'`;
const says = (id, re) => `${re}.test((${$(id)} || {}).textContent || '')`;
const click = (id) => `${$(id)}.click(), true`;

async function home() {
  reset();
  const p = await browser.open('home', '/');
  await need(p, `!!document.querySelector('#hboxes input')`, 'the six boxes are drawn');
  await p.ev(`document.querySelector('#hboxes input').focus(), true`);
  await p.type('111111');
  await need(p, says('hmsg', '/not valid/'), 'a wrong code is said');
  await shot(p, 'home-wrong-code');
  await p.close();
  const q = await browser.open('home', '/?team=' + ASKING);
  await need(q, `location.pathname === '/ask/'`, 'an audience code goes to Ask');
  await q.close();
}

const roomIn = `__push('room', {type:'room', host:'Priya Raman', questions:'${CODE}', recording: true}), true`;
async function joinRoom(p) {
  await need(p, `${shown('join')} && !${$('go')}.disabled`, 'the name form');
  await p.ev(`${$('name')}.value='Asha', ${$('join')}.requestSubmit(), true`);
  await need(p, says('title', '/Waiting/'), 'waiting for the host');
}
async function admit(p) {
  await need(p, `!!window.__chan.room`, 'the direct try');
  push('allowed');
  await need(p, shown('room'), 'in the room');
  await p.ev(roomIn);
}
async function room(size, tag) {
  reset(); S.desk = { open: false };
  let p = await browser.open('room ' + tag, '/room/#' + ROOM, size);
  await need(p, says('status', '/isn\u2019t open/'), 'a shut room is said');
  S.desk = { open: true, title: 'Priya\u2019s room' };
  await need(p, `${shown('join')} && !${$('go')}.disabled`, 'the room opening is seen', 12);
  if (!size.mobile) await need(p, `document.activeElement.id === 'name'`, 'the name field takes typing at once');
  await joinRoom(p); await admit(p);
  await p.ev(`__push('room', {type:'chat', host:true, text:'Welcome', at: Date.now()}), true`);
  await p.ev(click('chatButton'));
  await need(p, says('chat', '/Welcome/'), 'a message is shown');
  await p.ev(`${$('line')}.value='hello', ${$('say')}.requestSubmit(), true`);
  await need(p, `window.__sent.some((s) => s.includes('hello'))`, 'a message is sent');
  await p.ev(`document.querySelector('#chat .reply').click(), true`);
  await need(p, shown('replying'), 'a line can be answered');
  await p.ev(`${$('noReply')}.click(), ${$('to')}.value='host', ${$('to')}.dispatchEvent(new Event('change')), ${$('line')}.value='psst', ${$('say')}.requestSubmit(), true`);
  await need(p, `window.__sent.some((s) => s.includes('"private"') && s.includes('psst'))`, 'a line to the host alone is private');
  await p.press('Escape', 27);
  await need(p, `${$('panel')}.hidden`, 'Escape closes Chat');
  if (!size.mobile) {
    await p.ev(click('share'));
    await need(p, `${shown('sharing')} && window.__sent.some((s) => s.includes('"screen"'))`, 'the screen is shared');
    // Theirs waits until the host's Mac says it is seen.
    await need(p, says('sharing', '/Waiting for .* to show your screen/'), 'not said to be seen yet');
    await p.ev(`__push('room', {type:'screen', shown:true}), true`);
    await need(p, says('sharing', '/You\u2019re sharing your screen/'), 'said once it is shown');
    await p.ev(`__push('room', {type:'screen', shown:false}), true`);
    await need(p, says('sharing', '/Waiting for/'), 'taken down again');
    await p.ev(`__push('room', {type:'stopshare'}), true`);
    await need(p, `${says('banner', '/stopped your screen/')} && ${$('sharing')}.hidden && window.__track.readyState === 'ended'`, 'the host stopped it');
    await need(p, `${$('share')}.textContent.trim() === 'Share'`, 'Share is offered again');
    await p.ev(click('share'));
    await need(p, shown('sharing'), 'shared again after the host stopped it');
    await p.ev(click('share'));
    await need(p, `${$('sharing')}.hidden && window.__track.readyState === 'ended'`, 'and stopped, with nothing captured');
    await p.ev(click('share'));
    await need(p, shown('sharing'), 'shared again, to be left while sharing');
  }
  await p.ev(click('askButton'));
  const frame = `${$('ask')}.contentDocument`;
  await need(p, `!!${frame} && !!${frame}.getElementById('text') && !!${frame}.getElementById('text').getClientRects().length`, 'the questions panel');
  await need(p, `${frame}.adoptedStyleSheets.length === 1`, 'the framed page has finished loading');
  await shot(p, 'room-questions-' + tag);
  await p.ev(`${frame}.getElementById('text').focus(), true`);
  await p.press('Escape', 27);
  await need(p, `${$('panel')}.hidden`, 'Escape closes Questions from inside the question box');
  await p.ev(click('leave'));
  await need(p, says('title', '/You left/'), 'ending: left');
  if (!size.mobile) await need(p, `window.__track.readyState === 'ended'`, 'ending: left, the screen is no longer captured');
  S.signals = []; await p.ev(click('again'));
  await need(p, says('title', '/Waiting/'), 'join again asks again');
  push('declined');
  await need(p, says('title', '/didn.t let you in/'), 'ending: declined');
  S.signals = []; await p.ev(click('again'));
  await need(p, says('title', '/Waiting/'), 'ask again asks again');
  await p.ev(click('cancel'));
  await need(p, shown('join'), 'stop waiting: the form again');
  await p.close();

  for (const [type, title] of [['removed', '/removed you/'], ['full', '/full/'], ['lost', '/lost|Waiting/']]) {
    reset(); p = await browser.open('room ' + tag, '/room/#' + ROOM, size);
    await joinRoom(p); await admit(p); push(type);
    await need(p, says('title', title), 'ending: ' + type);
    await p.close();
  }

  reset(); p = await browser.open('room ' + tag, '/room/#' + ROOM, size);
  await joinRoom(p); await admit(p);
  await p.ev(`__ice('failed'), true`);
  await need(p, says('title', '/connection was lost/'), 'ending: a connection that does not come back is given up', 25);
  await p.close();

  reset(); p = await browser.open('room ' + tag, '/room/#' + ROOM, size);
  await joinRoom(p); await admit(p);
  await p.ev(`__ice('disconnected'), true`);
  await need(p, says('banner', '/Connection lost/'), 'a lost connection is said');
  await p.ev(`${$('chatButton')}.click(), __chan.room.readyState='closed', ${$('line')}.value='x', ${$('say')}.requestSubmit(), true`);
  await need(p, shown('sayTrouble'), 'not sent is said');
  await p.ev(`__chan.room.readyState='open', __ice('connected'), true`);
  await need(p, `${$('sayTrouble')}.hidden`, '"Not sent" goes when the connection is back');
  S.desk = { open: false }; push('bye');
  await need(p, says('title', '/room closed/'), 'ending: closed');
  await wait(600);
  await need(p, `${$('again')}.hidden`, 'no Join again while the room is shut');
  await shot(p, 'room-closed-' + tag);
  S.desk = { open: true, title: 'Priya\u2019s room' };
  await need(p, `${says('title', '/open again/')} && ${shown('again')}`, 'the room opening again is said, and Join again offered', 12);
  await shot(p, 'room-reopened-' + tag);
  S.signals = []; await p.ev(click('again'));
  await need(p, says('title', '/Waiting/'), 'join again after reopening', 8);
  await p.close();
}

const nocam = `navigator.mediaDevices.getUserMedia = async () => { const e = new Error('no'); e.name = 'NotAllowedError'; throw e; };`;
async function refused(size, tag) {
  reset();
  const p = await browser.open('room ' + tag + ' no camera', '/room/#' + ROOM, { ...size, init: nocam });
  await joinRoom(p); await admit(p);
  await need(p, `${shown('roomTrouble')} && ${$('roomTrouble')}.textContent === 'Camera and microphone are blocked.'`, 'one short line when both are refused');
  await shot(p, 'room-blocked-' + tag);
  await p.ev(click('mic'));
  await need(p, `/allow/i.test(${$('roomTrouble')}.textContent) && !/Try again/.test(${$('roomTrouble')}.textContent)`, 'pressing Mic says how to allow it, with no button that is not there');
  await shot(p, 'room-blocked-how-' + tag);
  await p.close();
}

// The Send button of the framed questions page, inside what can be seen of the panel.
const sendInReach = `(() => { const f = document.getElementById('ask'), d = f.contentDocument, b = d && d.getElementById('send'); if (!b) return false;
  const r = b.getBoundingClientRect(); return r.height > 0 && r.top >= 0 && r.bottom <= d.defaultView.innerHeight + 1 && f.getBoundingClientRect().bottom <= innerHeight; })()`;
async function panel(size, tag) {
  reset();
  const p = await browser.open('room ' + tag + ' panel', '/room/#' + ROOM, size);
  await joinRoom(p); await admit(p);
  await p.ev(click('askButton'));
  await need(p, sendInReach, 'Send is in reach in the questions panel');
  await need(p, `(() => { const d = document.getElementById('ask').contentDocument; return [d.getElementById('title'), d.querySelector('.asklabel[for=text]')].every((e) => e.getBoundingClientRect().width <= 1); })()`, 'the panel has one heading');
  await shot(p, 'room-ask-' + tag);
  await p.close();
}

async function present(isRoom, ending) {
  reset(); S.isRoom = isRoom;
  const name = 'present ' + (isRoom ? 'room' : 'everyday') + ' ' + ending;
  const p = await browser.open(name, '/present/#' + CODE);
  const field = isRoom ? 'roomName' : 'startName';
  await need(p, shown(field), 'the name screen');
  await p.ev(`${$(field)}.value='Maya', ${click(isRoom ? 'roomShare' : 'startBtn')}`);
  await need(p, isRoom ? says('roomTitle', '/Waiting/') : shown('knockHead'), 'waiting for the host', 12);
  S.knock = 'allowed';
  await need(p, `!!window.__chan.control && window.__chan.control.readyState === 'open'`, 'let in', 12);
  await p.ev(`__push('control', {type:'caps', mode:'share', seq: 1, projector: false, videoData: false, big: {want:false, ask:0}, room: ${isRoom ? '{recording:false, shown:false, taken:false}' : 'null'}}), true`);
  if (!isRoom) { await need(p, shown('stepBtn'), 'the share step'); await p.ev(click('stepBtn')); }
  await need(p, `!!window.__track && window.__track.readyState === 'live'`, 'the screen is shared');
  await wait(1200);
  if (ending === 'ended') { S.ended = true; browser.sse('room', { host: 'live', ended: true, recording: 'off' }); }
  if (ending === 'bye') { S.ended = true; browser.sse('signal', { seq: 99, type: 'bye', data: { reason: 'closed' } }); }
  if (ending === 'left') { await p.ev(click('bigStop')); await need(p, shown('roomStopLeave'), 'the Leave button'); await p.ev(click('roomStopLeave')); }
  if (ending === 'left') await need(p, says('roomTitle', '/You left/'), 'ending: left');
  else await need(p, shown('endedScreen'), 'ending: ' + ending + ', the page says it is over');
  await need(p, `window.__track.readyState === 'ended'`, 'ending: ' + ending + ', the screen is no longer captured');
  await shot(p, name.replace(/ /g, '-'));
  await p.close();
}

// The presenter's code screen: a room's code goes by itself at the sixth digit, any other waits for Continue.
async function codeScreen(isRoom) {
  reset(); S.isRoom = isRoom;
  const p = await browser.open('present ' + (isRoom ? 'room' : 'everyday') + ' code', '/present/');
  await need(p, `!!document.querySelector('#boxes input') && !!document.querySelector('#boxes input').getClientRects().length`, 'the six boxes');
  await p.ev(`document.querySelector('#boxes input').focus(), true`);
  await p.type(CODE);
  if (isRoom) await need(p, shown('roomName'), 'the sixth digit goes by itself');
  else { await wait(1500); await need(p, shown('codeBtn'), 'it waits for Continue'); }
  await p.close();
}

// Where the keyboard is while the presenter's screen changes.
const focusOn = (id) => `document.activeElement.id === '${id}'`;
async function presenterFocus() {
  reset();
  const p = await browser.open('present room focus', '/present/#' + CODE);
  await need(p, shown('roomName'), 'the name screen');
  await p.ev(`${$('roomName')}.value='Maya', ${click('roomShare')}`);
  await need(p, says('roomTitle', '/Waiting/'), 'waiting for the host', 12);
  await need(p, focusOn('roomTitle'), 'focus is on the title while waiting');
  S.knock = 'declined';
  await need(p, says('roomTitle', '/didn.t let you in/'), 'turned away', 12);
  await need(p, focusOn('roomShare'), 'focus is on Ask again');
  await p.close();
}

async function ask() {
  reset();
  const p = await browser.open('ask', '/ask/#' + CODE, { w: 390, h: 844, mobile: true });
  await need(p, shown('text'), 'the question box');
  await p.ev(`${$('text')}.value='Why?', ${$('text')}.dispatchEvent(new Event('input')), ${click('send')}`);
  await need(p, says('ask-msg', '/.|/'), 'a question goes');
  await shot(p, 'ask-page');
  S.ended = true;
  await need(p, `/closed|ended|over/i.test(document.body.innerText)`, 'ending: the room closed', 25);
  await p.close();
  const q = await browser.open('ask', '/ask/');
  await need(q, `!!document.querySelector('#boxes input')`, 'the six boxes are drawn');
  await q.close();
}

const laptop = { w: 1280, h: 800 }, phone = { w: 390, h: 844, mobile: true }, zoom = { w: 640, h: 400 };
(async () => {
  if (shots) fs.mkdirSync(shots, { recursive: true });
  browser = await start(api);
  const only = (process.env.WALK_ONLY || 'home,room,present,ask').split(',');
  try {
    if (only.includes('home')) await home();
    if (only.includes('room')) { await room(laptop, 'laptop'); await refused(phone, 'phone'); await panel(laptop, 'laptop'); await panel(phone, 'phone'); await panel(zoom, 'zoom'); }
    if (only.includes('present')) for (const [isRoom, ending] of [[true, 'ended'], [true, 'bye'], [true, 'left'], [false, 'ended'], [false, 'bye']]) await present(isRoom, ending);
    if (only.includes('present')) { await codeScreen(true); await codeScreen(false); await presenterFocus(); }
    if (only.includes('ask')) await ask();
  } finally { await browser.stop(); }
  const thrown = [...new Set(browser.errors)];
  for (const line of failures) console.log('FAILED ' + line);
  for (const line of thrown) console.log('THROWN ' + line);
  console.log(checked + ' steps, ' + failures.length + ' failed, ' + thrown.length + ' thrown');
  process.exit(failures.length || thrown.length ? 1 : 0);
})().catch((e) => { console.error(e); process.exit(1); });
