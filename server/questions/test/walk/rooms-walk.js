'use strict';
// The rooms web app (/rooms/, /rooms/control/) in headless Chrome: every #demo state at laptop and phone size, then the real
// net code against a made-up service and Mac (press, wait, answer, Mac quiet, room closed). Fails on any thrown error, a
// sideways scroll or a button under 44 px. Not part of the server tests, because it needs Chrome:
//   node server/questions/test/walk/rooms-walk.js        (WALK_SHOTS=<folder> keeps pictures, named webapp-*.png)
const path = require('node:path');
const { start, wait } = require('./chrome');

const failures = [];
let checked = 0, browser;
const shots = process.env.WALK_SHOTS ? path.resolve(process.env.WALK_SHOTS) : '';
const LAPTOP = { w: 1280, h: 800 }, PHONE = { w: 390, h: 844, mobile: true }, SIDE = { w: 844, h: 390, mobile: true };

async function need(page, code, what, seconds = 8) {
  checked += 1;
  if (await page.until(code, seconds)) return true;
  failures.push(page.name + ': ' + what + '\n    ' + JSON.stringify(String(await page.ev('document.body.innerText')).replace(/\s+/g, ' ').slice(0, 300)));
  return false;
}
const says = (re) => `${re}.test(document.body.innerText)`;
// Every button that can be seen is 44 px or more, inside the window sideways, and the page does not scroll sideways.
const SIZES = `(() => { const out = []; if (document.documentElement.scrollWidth > innerWidth) out.push('page is ' + document.documentElement.scrollWidth + ' wide');
  for (const b of document.querySelectorAll('button, a.button, a.back, input')) { const r = b.getBoundingClientRect(); if (!r.width || getComputedStyle(b).visibility === 'hidden') continue;
    if (r.height < 43.5 || r.width < 43.5) out.push((b.textContent || b.getAttribute('aria-label') || b.tagName) + ' is ' + Math.round(r.width) + 'x' + Math.round(r.height));
    if (r.right > innerWidth + 1 || r.left < -1) out.push((b.textContent || b.tagName) + ' runs off the side'); }
  for (const [q, name] of [['.dock', 'the buttons are'], ['.tabs', 'the tabs are']]) { const e = document.querySelector(q); if (e && e.getClientRects().length && e.getBoundingClientRect().bottom > innerHeight + 1) out.push(name + ' below the window'); }
  return out.join('; '); })()`;
async function sizes(page) { checked += 1; const bad = await page.ev(SIZES); if (bad) failures.push(page.name + ': ' + bad); }

const HOME = [['open', '/with 3 people[\\s\\S]*Your rooms/'], ['recording', '/Recording 12:0/'], ['helping', '/Rooms you help in/'], ['empty', '/Your rooms show here once your Mac is signed in/'], ['signedout', '/Sign in/'], ['error', '/reach Greenroom/']];
const CONTROL = [
  ['ready', 'ready', '/Record/'], ['recording', 'recording', '/12:0\\d/'], ['paused', 'paused', '/Paused/'], ['counting', 'counting', '/Starting/'], ['saving', 'saving', '/Saving/'],
  ['quiet', 'quiet', '/Your Mac is offline/'], ['reconnecting', 'reconnecting', '/Can.t reach the room\\. Reconnecting/'], ['moderator', 'moderator&panel=questions', '/Can you show the last slide/'],
  ['people', 'recording&panel=people', '/wants to present/'], ['questions', 'recording&panel=questions', '/Will this be shared/'], ['feedback', 'recording&panel=feedback', '/Good example/'],
  ['controls-take', 'recording&panel=controls', '/Save the last minute[\\s\\S]*Save the last 2 minutes[\\s\\S]*Save the last 5 minutes/'], ['stop', 'recording&sheet=stop', '/Stop recording\\?[\\s\\S]*Stop and save\\s*Keep recording/'], ['waiting', 'ready&press=record', '/Record/'], ['ended', 'ended', '/room closed/'], ['refused', 'refused', '/open/'],
  ['door', 'ready&panel=people', '/is waiting[\\s\\S]*Let all in[\\s\\S]*Mute everyone/'], ['chat', 'ready&panel=chat', '/link to the slides/'], ['controls', 'ready&panel=controls', '/Recording layout|End/'],
  ['muted', 'muted', '/Mic off/'], ['sharing', 'sharing', '/Sharing/'], ['remove-ask', 'ready&panel=people&sheet=remove', '/Remove Omar\\?/'],
  ['camera-ask', 'ready&panel=people&sheet=camera', '/Stop using iPhone as the second camera\\?[\\s\\S]*Stop using it\\s*Cancel/'],
  ['close-ask', 'recording&panel=controls&sheet=close', '/The recording is saved first/'], ['questions-ask', 'ready&panel=controls&sheet=questions', '/are waiting\\. They are cleared/'],
  ['helper', 'helper&panel=people', '/Noor wants to come in/'], ['mod-door', 'moderator&panel=people', '/Noor wants to come in[\\s\\S]*Moderator, you/'], ['mod-more', 'moderator&panel=questions', '/Waiting, 2/'], ['older', 'older&panel=controls', '/Save the last minute[\\s\\S]*Save the last 2 minutes[\\s\\S]*Save the last 5 minutes/'],
  ['at-door', 'atdoor&panel=people', '/wants to help[\\s\\S]*asha@example\\.com[\\s\\S]*Moderator[\\s\\S]*Operator[\\s\\S]*Not now/'], ['full-door', 'fulldoor&panel=people', '/wants to help[\\s\\S]*Moderator\\s*Not now/'],
  ['asking', 'asking', '/Share your screen and start recording\\?[\\s\\S]*Start\\s*Record without sharing\\s*Not now[\\s\\S]*Not recording yet/'],
  ['problem', 'problem', '/Greenroom can.t hear you/'], ['saved', 'saved', '/Saved on your Mac, 12:34/'], ['notsaved', 'notsaved', '/Nothing usable was saved/'],
  ['hide-ask', 'ready&panel=questions&sheet=hide', '/Hide this question\\?[\\s\\S]*cannot bring it back[\\s\\S]*Hide\\s*Cancel/'],
  ['connecting', 'connecting', '/Connecting to your Mac/'], ['noanswer', 'noanswer', '/Your Mac isn.t answering/'], ['failed', 'failed', '/couldn.t connect/'],
];

async function demos() {
  const jobs = [];
  const one = (title, url, size, re, what, settle, shot) => jobs.push(async () => {
    const p = await browser.open(title, url, size);
    await need(p, says(re), what);
    await wait(settle); await sizes(p);
    if (shots) await p.shot(path.join(shots, `webapp-${shot}.png`));
    await p.close();
  });
  for (const [size, tag] of [[LAPTOP, 'laptop'], [PHONE, 'phone']]) {
    for (const [state, re] of HOME) one('list ' + state + ' ' + tag, '/rooms/#demo=' + state, size, re, 'the list says ' + re, 200, `list-${state}-${tag}`);
    // A laptop has no Controls panel: the layouts and displays are their own, the rest is in the arrows and the dock.
    const laptop = (h, re) => (tag === 'laptop' && /panel=controls/.test(h) ? [h.replace('panel=controls', 'panel=recording'), /sheet/.test(h) ? re : '/Screen only|Record/'] : [h, re]);
    for (const [name, was, want] of CONTROL) for (const [hash, re] of [laptop(was, want)]) one('room ' + name + ' ' + tag, '/rooms/control/#demo=' + hash, size, re, 'the room says ' + re, 700, `room-${name}-${tag}`);
  }
  for (const [name, hash] of [['recording', 'recording'], ['people', 'recording&panel=people']])
    one('room ' + name + ' sideways', '/rooms/control/#demo=' + hash, SIDE, '/Stop/', 'the bar', 700, `room-${name}-sideways`);
  // The demo pages share nothing, so six are looked at side by side.
  await Promise.all(Array.from({ length: 6 }, async () => { for (let job; (job = jobs.shift());) await job(); }));
}

// ---------------------------------------------------------------- the real net code
const S = { rev: 1, sent: [], answer: true, open: true, state: null, told: null, asked: [], seats: 0 };
const fresh = () => Object.assign(S, { rev: 1, sent: [], answer: true, open: true, told: null, asked: [], seats: 0, state: { room: true, sessionName: 'Design weekly', recording: false, paused: false, cameras: [{ id: 'c1', name: 'Camera', on: true }], microphones: [], presenter: {}, slideCards: [], questions: [{ id: '1', text: 'A made-up question?', name: 'Maya', votes: 1, status: 'new', created: '1' }], questionsAnytime: true, questionsLink: 'x', clip: { available: false } } });
const roomNow = () => ({ host: 'live', ended: false, recording: S.state.recording ? 'on' : 'off', takeNo: S.state.recording ? 1 : null, startedAt: S.state.recording ? Date.now() - 1000 : null, pausedAt: null, pausedTotalMs: 0, now: Date.now() });
function push() { browser.sse('room', roomNow()); browser.sse('state', { rev: ++S.rev, state: S.state }); browser.sse('mac', { online: true }); }
function api(method, p, query, body) {
  if (p === '/api/account/me') return [200, { signedIn: true, name: 'Ada Lane', email: 'ada@example.com' }];
  if (p === '/api/account/changes') return [200, {}];
  const told = () => ({ id: S.told.session, here: ROOM, title: 'Design weekly', people: 2, room: roomNow() });
  if (p === '/api/rooms/open') {
    const open = S.told ? [told()] : S.open ? [{ id: '1', title: 'Design weekly', room: roomNow() }] : [];
    return [200, query.get('light') ? { open: S.told ? open : [] } : { open, helping: [], recordings: [] }];
  }
  if (p === '/api/rooms/' + ROOM + '/control') {
    if (!S.told) return [404, { error: 'That room is not open.' }];
    S.asked.push(body);
    return [200, S.told.session ? { state: 'ready', session: S.told.session } : { state: 'connecting' }];
  }
  if (p === '/api/library/sessions/1/console' && S.told && ++S.seats === 1) return [409, { error: 'not yet' }];
  if (p === '/api/library/sessions/1/console') return S.open ? [200, { code: '000000', id: 'me', cohostToken: 'tok', role: 'operator', owner: true }] : [409, { error: 'no' }];
  if (/\/poll$/.test(p)) return [200, { rev: S.rev, state: S.state, room: roomNow(), mac: { online: true }, acks: [], cohosts: [], previewN: 0 }];
  if (/\/records$/.test(p)) return [200, { records: S.records && query.get('after') === '0' ? S.records : [], last: S.records ? '1' : '0' }];
  if (p === '/api/invites/1/join' && S.invited) return [200, { code: '000000', id: 'me', cohostToken: 'tok', role: 'moderator', signedIn: !S.guest }];
  if (p === '/api/invites/1/join' && S.quiet) return [503, { error: 'Can\u2019t reach the host. Try again in a moment.', away: true }];
  if (/\/leave$/.test(p)) { S.left += 1; return [200, { ok: true }]; }
  if (/\/message$/.test(p)) { S.sent.push(Object.assign({ path: 'message' }, body)); return [201, { record: { kind: 'message', id: 'm2', seq: 2, from: { id: 'me', name: 'Lee' }, to: body.to, text: body.text, at: 2 } }]; }
  if (/\/(action|question)$/.test(p) && S.over) return [410, { error: 'ended' }];
  if (/\/(action|question)$/.test(p)) { S.sent.push(Object.assign({ path: p.split('/').pop() }, body)); return [200, { ok: true }]; }
  if (/\/preview$/.test(p)) return [404, {}];
  return null;
}
// The dock's own switch first: a panel may hold a switch of the same name.
const press = (label) => `(() => { const b = [...document.querySelectorAll('.dock .tab'), ...document.querySelectorAll('button')].find((x) => x.textContent.trim().startsWith(${JSON.stringify(label)}) && !x.disabled && x.getClientRects().length); if (!b) return false; if (!b.matches('.dock .tab[aria-pressed="true"]')) b.click(); return true; })()`;   // a panel already open stays open
const isOff = (label) => `[...document.querySelectorAll('button')].some((x) => x.textContent.trim().startsWith(${JSON.stringify(label)}) && x.disabled)`;
const sentNow = async () => { for (let i = 0; i < 60 && !S.sent.length; i++) await wait(50); return S.sent.shift() || {}; };
const check = (page, ok, what) => { checked += 1; if (!ok) failures.push(page.name + ': ' + what); };


const ROOM = 'opening-aaaaaaaa-0001';
async function waiting() {
  fresh(); S.told = null; S.open = false;
  const list = await browser.open('list waiting', '/rooms/', PHONE);
  await need(list, says('/Open a room on your Mac/'), 'nothing open yet');
  S.told = { session: '' };
  await need(list, says('/with 2 people/'), 'a room opened on the Mac shows by itself', 25);   // the page looks every 4 s; a busy Mac holds its timers back
  await need(list, `!!document.querySelector('a[href="/rooms/control/#w=${ROOM}"]')`, 'it leads to the waiting page');
  await list.ev(`document.querySelector('[data-key="control"]').click(), true`);
  await need(list, says('/Connecting to your Mac/'), 'waiting is said');
  S.open = true; S.told = { session: '1' };
  await wait(5000); push();
  await need(list, says('/Record/'), 'and the room comes up by itself');
  check(list, S.asked[0] && S.asked[0].again === true && S.asked.slice(1).every((b) => !b.again), 'one press, then looks: ' + JSON.stringify(S.asked));
  check(list, S.seats === 2, 'a seat refused just after connecting is asked for again');
  check(list, await list.ev(`location.hash === '#r=1'`), 'the address is the room now');
  await list.close();
}

// The room's own controls through the real request code: offered from the Mac's list, asked first where it matters, sent with what was seen.
async function controls(size, tag) {
  fresh();
  Object.assign(S.state, { can: ['mic', 'door', 'chat', 'shareStart', 'close', 'mark', 'layout'], micOn: true, door: [{ id: 'd1', name: 'Noor' }], chat: [], share: { id: 's1', name: 'Keynote', on: false },
    layouts: [{ id: 'same', title: 'Same as my view' }, { id: 'auto', title: 'Auto' }], layout: 'auto', close: { token: 't1', title: 'End the room?', text: 'The room keeps its setup for next time.', button: 'End' } });
  const p = await browser.open('room controls ' + tag, '/rooms/control/#r=1', size);
  await wait(700); push();
  await need(p, `!!document.querySelector('.link') && document.querySelector('.link').textContent === '' && !!document.querySelector('.tool')`, 'connected: nothing is said');
  await need(p, press('Mic'), 'mute');
  let got = await sentNow();
  check(p, got.type === 'setRoomMic' && got.on === false, 'mute was sent: ' + JSON.stringify(got));
  await need(p, press('Participants'), 'People opens');
  await need(p, press('Let in'), 'let in');
  got = await sentNow();
  check(p, got.type === 'door' && got.allow === true && got.ids.join() === 'd1', 'the door was answered: ' + JSON.stringify(got));
  if (size === PHONE) await need(p, press('Controls'), 'Controls');   // the room's buttons are on Controls
  await need(p, press('Share'), 'Share');
  await need(p, says('/Your Mac.s screen will be shown to everyone/'), 'sharing asks first');
  check(p, S.sent.length === 0, 'nothing sent before the answer');
  await p.ev(`[...document.querySelectorAll('.dialog button')].find((b) => b.textContent === 'Share screen').click(), true`);
  got = await sentNow();
  check(p, got.type === 'shareStart' && got.shareId === 's1', 'share names what was asked about: ' + JSON.stringify(got));
  // Chat: the box empties at once; the line says it is sending until the Mac says it wrote it.
  await need(p, press('Chat'), 'Chat');
  await need(p, `!!document.querySelector('.say textarea:not(:disabled)')`, 'a message box, with nothing written yet');
  await p.ev(`document.querySelector('.say textarea').focus(), true`);
  await p.type('Hello all');
  // On a phone Return makes a new line: Send sends.
  if (size === PHONE) await p.ev(`document.querySelector('[data-key="sendsay"]').click(), true`); else await p.press('Enter', 13);
  got = await sentNow();
  check(p, got.type === 'chatSend' && got.text === 'Hello all', 'the line was sent: ' + JSON.stringify(got));
  check(p, await p.ev(`document.querySelector('.say textarea').value === '' && /Sending/.test(document.querySelector('.chatlines').textContent)`), 'said to be sending until the Mac answers');
  S.state = Object.assign({}, S.state, { chat: [{ id: 'x', name: 'You', text: 'Hello all', at: 1, mine: true }] });
  push(); browser.sse('ack', { id: got.id, ok: true, seq: 2 });
  await need(p, `!/Sending|Not sent/.test(document.querySelector('.chatlines').textContent) && document.activeElement === document.querySelector('.say textarea')`, 'the line is written and the typing kept');
  await need(p, says('/Hello all/'), 'the line is in the chat');
  // Close room: a question about what has changed goes.
  await p.ev('document.activeElement.blur(), true'); await wait(400);   // the keyboard put away, the tabs are back
  if (size === PHONE) await need(p, press('Controls'), 'Controls');
  await need(p, press('End'), 'End');
  await need(p, says('/The room keeps its setup/'), 'in the Mac\u2019s words');
  S.state = Object.assign({}, S.state, { close: { token: 't2', title: 'End the room?', text: 'The recording is saved first.', button: 'End' } });
  push();
  await need(p, `document.querySelector('.dialog').hidden`, 'what would be lost changed, so the question went');
  await need(p, press('End'), 'End again');
  await p.ev(`document.querySelector('.dialog button.danger').click(), true`);
  got = await sentNow();
  check(p, got.type === 'closeRoom' && got.token === 't2', 'closed with what was seen: ' + JSON.stringify(got));
  await sizes(p);
  await p.close();
}

// The Mac's card, problem line and saved line, live: answered here or there it leaves; hiding a question asks first.
async function meet(size, tag) {
  fresh();
  const ask = { id: 'q1', title: 'Share your screen and start recording?', what: 'Keynote', record: true, buttons: [{ id: 'start', title: 'Start', main: true }, { id: 'recordWithout', title: 'Record without sharing' }, { id: 'notNow', title: 'Not now' }] };
  Object.assign(S.state, { can: ['shareAsk', 'questions'], ask, alert: 'Greenroom can\u2019t hear you.' });
  const p = await browser.open('room meet ' + tag, '/rooms/control/#r=1', size);
  await wait(700); push();
  await need(p, says('/Share your screen and start recording\\?[\\s\\S]*Not recording yet/'), 'the card, and no idle Record');
  await need(p, says('/Greenroom can.t hear you/'), 'the problem line');
  await sizes(p);
  await need(p, press('Record without sharing'), 'answered here');
  const got = await sentNow();
  check(p, got.type === 'shareAnswer' && got.askId === 'q1' && got.choice === 'recordWithout', 'the answer was sent: ' + JSON.stringify(got));
  // Answered (here or on the Mac): the card and the line go with the Mac's next picture.
  delete S.state.ask; delete S.state.alert; push(); browser.sse('ack', { id: got.id, ok: true, seq: 2 });
  await need(p, `document.querySelector('.waits').hidden && document.querySelector('.alertline').hidden`, 'the card and the line went');
  S.state = Object.assign({}, S.state, { saved: { id: 's.1', seconds: 65 } }); push();
  await need(p, says('/Saved on your Mac, 1:05/'), 'saved, with the length');
  // The screen came back: the Mac's line in the same place, answered from here, gone with the Mac's next picture.
  S.state = Object.assign({}, S.state, { can: ['shareAsk', 'questions', 'shareAgain'], again: 'LG TV is back.' }); push();
  await need(p, says('/LG TV is back\\.[\\s\\S]*Share again[\\s\\S]*Not now/'), 'the line and both buttons');
  await sizes(p);
  if (shots) await p.shot(path.join(shots, `webapp-again-${tag}.png`));
  await need(p, press('Share again'), 'Share again');
  const back = await sentNow();
  check(p, back.type === 'shareAgain' && back.words === 'LG TV is back.', 'sent with the line it saw: ' + JSON.stringify(back));
  delete S.state.again; push(); browser.sse('ack', { id: back.id, ok: true, seq: 3 });
  await need(p, `document.querySelector('.waits').hidden`, 'the line went');
  await need(p, press('Questions'), 'Questions');
  await need(p, press('Hide'), 'Hide');
  await need(p, says('/Hide this question\\?/'), 'asks first');
  check(p, S.sent.length === 0, 'nothing sent before the answer');
  await p.ev(`document.querySelector('.dialog button.danger').click(), true`);
  const hid = await sentNow();
  check(p, hid.path === 'question' && hid.action === 'remove', 'then it is hidden: ' + JSON.stringify(hid));
  await p.close();
}

// Private conversations through the real request code, as a helper who is not the owner: one draft each, a line that goes to one person.
async function private_(size, tag) {
  fresh();
  S.records = [{ kind: 'message', id: 'm1', seq: 1, from: { id: 'host', name: 'Ada' }, to: 'me', text: 'Can you watch the door?', at: 1 }];
  S.state.can = ['chat']; S.state.chat = [{ id: 'x', name: 'Maya', text: 'Hello all', at: 1 }]; S.invited = true;
  const p = await browser.open('room private ' + tag, '/rooms/control/#i=1', size);
  await wait(700); push();
  if (!(await p.ev('!!document.querySelector(".chips")'))) await need(p, press('Chat'), 'Chat');
  const box = `document.querySelector('.say textarea[data-talk]')`;
  const draft = (text) => p.ev(`(() => { const i = ${box}; i.value = ${JSON.stringify(text)}; i.dispatchEvent(new Event('input')); i.focus(); })(), true`);
  await need(p, says('/Hello all/'), 'Everyone');
  check(p, !(await p.ev(says('/watch the door/'))), 'no private line in Everyone');
  await draft('for everyone');
  await need(p, press('Host'), 'the host\u2019s chip');
  await need(p, `${box}.placeholder === 'Message the host' && ${box}.value === ''`, 'its own empty box');
  await need(p, says('/watch the door/'), 'the private line');
  await draft('Yes, I have it.');
  // On a phone Return makes a new line: Send sends.
  if (size.mobile) await p.ev(`document.querySelector('[data-key="sendsay"]').click(), true`); else await p.press('Enter', 13);
  const got = await sentNow();
  check(p, got.path === 'message' && got.to === 'host' && got.text === 'Yes, I have it.' && got.cid, 'sent privately: ' + JSON.stringify(got));
  await need(p, `${box}.value === '' && /Yes, I have it/.test(document.body.innerText)`, 'shown, and the box empties');
  await need(p, press('Everyone'), 'back');
  await need(p, `${box}.value === 'for everyone'`, 'the draft for everyone was kept');
  // Behind another tab: the title counts what is new, and names nobody.
  const tabbed = (hidden) => p.ev(`(Object.defineProperty(document, 'hidden', { configurable: true, get: () => ${hidden} }), document.dispatchEvent(new Event('visibilitychange')), true)`);
  await need(p, `document.title === '(1) Design weekly - Greenroom Rooms'`, 'the one waiting question, and the chat being read counts for nothing');
  await tabbed(true);
  browser.sse('record', { record: { kind: 'message', id: 'm9', seq: 9, from: { id: 'host', name: 'Ada' }, to: 'me', text: 'Are you there?', at: 9 } });
  await need(p, `document.title === '(2) Design weekly - Greenroom Rooms'`, 'the message too, in the title');
  await tabbed(false);
  browser.sse('record', { record: { kind: 'message', id: 'm3', seq: 3, from: { id: 'host', name: 'Ada' }, to: 'me', text: 'Thank you', at: 3 } });
  await need(p, says('/Ada, to you: Thank you/'), 'a new one says who');
  check(p, await p.ev(`${box}.placeholder === 'Message everyone'`), 'and does not move you');
  await need(p, press('Ada, to you'), 'pressing it');
  await need(p, `${box}.placeholder === 'Message the host'`, 'opens that conversation');
  await sizes(p);
  if (shots) await p.shot(path.join(shots, `webapp-private-${tag}.png`));
  await p.close();
  S.invited = false; S.records = null;
}

// What a helper is told as things change under them.
async function told() {
  fresh(); S.invited = true; S.guest = true; S.left = 0;
  const p = await browser.open('helper told', '/rooms/control/#i=1', PHONE);
  await wait(700); push();
  await need(p, `!!document.querySelector('.tabs button')`, 'in as a Moderator');
  browser.sse('cohosts', { cohosts: [{ id: 'me', name: 'Lee', role: 'operator' }] });
  await need(p, says('/You.re now an Operator/'), 'a new role is said');
  await need(p, `(() => { const b = [...document.querySelectorAll('.leave')].find((x) => x.getClientRects().length); if (b) b.click(); return !!b; })()`, 'Leave');
  await need(p, says('/Leave the room\\?/'), 'asked first');
  check(p, S.left === 0, 'the place is kept until the yes');
  await p.ev(`document.querySelector('.dialog button.danger').click(), true`);
  await need(p, says('/You left the room\\.[\\s\\S]*Enter another code/'), 'gone, and told so');
  check(p, S.left === 1, 'the place is freed: ' + S.left);
  await p.close();
  const q = await browser.open('helper press after the end', '/rooms/control/#i=1', LAPTOP);
  await wait(700); push();
  await need(q, press('Questions'), 'Questions opens');
  await need(q, press('Show'), 'a question to show');
  await sentNow();
  S.over = true;
  await need(q, press('Take off'), 'pressed as the meeting ends');
  await need(q, says('/The meeting has ended[\\s\\S]*Thanks for helping/'), 'told it ended, not the service\u2019s word');
  await q.close();
  S.over = false; S.invited = false; S.guest = false; S.quiet = true;
  const r = await browser.open('helper with a quiet host', '/rooms/control/#i=1', PHONE);
  await need(r, says('/Can.t reach the host/'), 'a quiet host is not called a closed room');
  await r.close(); S.quiet = false;
}

async function real() {
  fresh();
  const list = await browser.open('list real', '/rooms/', LAPTOP);
  await need(list, says('/Control this room/'), 'the open room is listed');
  await need(list, `!!document.querySelector('a[href="/rooms/control/#r=1"]')`, 'it leads to its control page');
  await list.close();

  const p = await browser.open('room real', '/rooms/control/#r=1', LAPTOP);
  await wait(700); push();
  await need(p, says('/Record/'), 'the room is shown');
  await need(p, `!!document.querySelector('.link') && document.querySelector('.link').textContent === '' && !!document.querySelector('.tool')`, 'connected: nothing is said');
  await need(p, press('Record'), 'Record can be pressed');
  const rec = await sentNow();
  check(p, rec.type === 'record' && rec.id && Number.isInteger(rec.rev), 'the service was told to record: ' + JSON.stringify(rec));
  await need(p, isOff('Record'), 'Record waits for the Mac');
  S.state = Object.assign({}, S.state, { recording: true });
  push(); browser.sse('ack', { id: rec.id, ok: true, seq: 1 });
  await need(p, says('/Recording\\s+0:0/'), 'the take is shown');
  await need(p, press('Stop'), 'Stop can be pressed');
  await need(p, says('/Stop recording\\?[\\s\\S]*Stop and save\\s*Keep recording/'), 'Stop asks first');
  check(p, S.sent.length === 0, 'nothing was sent before the answer');
  await p.ev(`(() => { const d = document.querySelector('.dialog'); [...d.querySelectorAll('button')].find((b) => /Stop/.test(b.textContent)).click(); })(), true`);
  const stop = await sentNow();
  check(p, stop.type === 'stopRecording' && stop.take === 1, 'the stop names its take: ' + JSON.stringify(stop));
  browser.sse('ack', { id: stop.id, ok: false, error: 'The Mac said no.' });
  await need(p, says('/The Mac said no/'), 'a no from the Mac is said');
  await need(p, press('Questions'), 'Questions opens');
  await need(p, press('Show'), 'a question can be shown');
  const q = await sentNow();
  check(p, q.path === 'question' && q.action === 'show' && q.questionId === '1', 'the question went to the service: ' + JSON.stringify(q));
  browser.sse('mac', { online: false });
  await need(p, says('/Your Mac is offline/'), 'a quiet Mac is said');
  await need(p, isOff('Stop'), 'buttons are off while it is quiet');
  browser.sse('mac', { online: true });
  await need(p, `!(${says('/is offline/')})`, 'and come back alone');
  browser.sse('bye', { reason: 'closed' });
  await need(p, says('/The room closed/'), 'the closed room is said');
  await p.close();

  fresh(); S.open = false;
  const gone = await browser.open('room gone', '/rooms/control/#r=1', PHONE);
  await need(gone, says('/This room isn.t open/'), 'a room that is not open is said');
  await gone.close();
}

(async () => {
  browser = await start(api);
  try { await demos(); await controls(LAPTOP, 'laptop'); await controls(PHONE, 'phone'); await meet(LAPTOP, 'laptop'); await meet(PHONE, 'phone'); await private_(LAPTOP, 'laptop'); await private_(PHONE, 'phone'); await told(); await real(); await waiting(); }
  finally { await browser.stop(); }
  failures.push(...browser.errors.map((e) => 'thrown: ' + e));
  console.log(checked + ' checks, ' + failures.length + ' failed');
  for (const f of failures) console.log('  ' + f);
  process.exit(failures.length ? 1 : 0);
})();
