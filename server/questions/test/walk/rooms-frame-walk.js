'use strict';
// The control page's one frame, in headless Chrome, through the real request code with a made-up service and Mac: a Moderator
// and an Operator at six sizes, every panel. It measures that the head and the dock never move when panels open and close, that
// open panels beside each other are one width, that nothing is cut off or scrolls sideways, and that every press is 44 px.
//   node server/questions/test/walk/rooms-frame-walk.js   (WALK_SHOTS=<folder> keeps pictures; WALK_PHOTO=<jpg> is the live picture)
const fs = require('node:fs'), path = require('node:path');
const { start, wait } = require('./chrome');

const shots = process.env.WALK_SHOTS ? path.resolve(process.env.WALK_SHOTS) : '';
const PHOTO = fs.readFileSync(process.env.WALK_PHOTO || path.join(__dirname, '../../../short-link/site/shared/pictures/small-meeting.jpg'));
const failures = [];
let checked = 0, browser;
const check = (ok, what) => { checked += 1; if (!ok) failures.push(what); };

const SIZES = [['1440x860', { w: 1440, h: 860 }], ['1100x760', { w: 1100, h: 760 }], ['768x1024', { w: 768, h: 1024, mobile: true }],
  ['390x844', { w: 390, h: 844, mobile: true }], ['360x640', { w: 360, h: 640, mobile: true }], ['844x390', { w: 844, h: 390, mobile: true }]];
const layouts = [['auto', 'Auto'], ['screenAndSpeaker', 'Screen and speaker'], ['sideBySide', 'Side by side'], ['activeSpeaker', 'Active speaker'], ['everyone', 'Everyone'], ['screenOnly', 'Screen only']];
const q = (id, text, name, status) => ({ id, text, name, votes: 0, status, created: String(10 - id) });
const state = () => ({
  room: true, sessionName: 'Design weekly', recording: true, paused: false, can: ['mic', 'door', 'chat', 'questions', 'audience', 'shareStart', 'layout', 'mark', 'muteEveryone', 'remove', 'cameraPick'],
  micOn: true, cameras: [{ id: 'c1', name: 'Desk camera', on: true }], roomCameras: [{ id: 'c1', name: 'Desk camera', on: true }, { id: 'c2', name: 'Wide camera', on: false }], microphones: [{ id: 'm1', name: 'Podium mic' }, { id: 'm2', name: 'Table mic' }], micSelection: 'm1', roomMicSafe: true,
  share: { id: 's1', name: 'Keynote', on: false }, layouts: layouts.map(([id, title]) => ({ id, title })), layout: 'screenAndSpeaker', audience: { on: true, parts: [] },
  presenter: {}, slideCards: [], door: [{ id: 'd1', name: 'Sam' }], people: [{ id: 'host', name: 'Ada', you: true }, { id: 'u1', name: 'Tom' }, { id: 'u2', name: 'Priya' }],
  chat: [{ id: 'l1', name: 'Tom', text: 'Good morning everyone', at: 1 }, { id: 'l2', name: 'Ada, Host', text: 'We start in two minutes.', at: 2 }, { id: 'l3', name: 'You', text: 'Questions are open, send them any time.', at: 3, mine: true }],
  questions: [q(1, 'How do you decide what to cut?', 'Priya', 'shown'), q(2, 'Will the slides be shared after this?', 'Tom', 'new'), q(3, 'Which of these would you do first with a small team?', 'Maya', 'new'), q(4, 'Does this work for remote groups too?', '', 'new')],
  questionsAnytime: true, questionsLink: 'x', clip: { available: false },
});
const records = [
  { kind: 'note', id: 'n1', seq: 1, by: { id: 'me', name: 'Maya' }, text: 'Good pace here', at: 1, take: 250 },
  { kind: 'note', id: 'n2', seq: 2, by: { id: 'x', name: 'Maya' }, text: 'Slide 6 was too small to read', at: 2, take: 572 },
  { kind: 'message', id: 'p1', seq: 3, from: { id: 'host', name: 'Ada' }, to: 'me', text: 'Can you watch the door?', at: 3 },
];
const roomNow = () => ({ host: 'live', ended: false, recording: 'on', takeNo: 1, startedAt: Date.now() - 724000, pausedAt: null, pausedTotalMs: 0, now: Date.now() });
const sent = [];
function api(method, p, query, body) {
  const m = /^\/api\/invites\/([12])\/join$/.exec(p);
  if (m) return [200, { code: '000000', id: 'me', cohostToken: 'tok', role: m[1] === '1' ? 'moderator' : 'operator', signedIn: false, needsSignIn: false }];
  if (/\/preview$/.test(p)) return [200, PHOTO];
  if (/\/records$/.test(p)) return [200, { records: query.get('after') === '0' ? records : [], last: '3' }];
  if (/\/poll$/.test(p)) return [200, { rev: 1, state: state(), room: roomNow(), mac: { online: true }, acks: [], cohosts: [], previewN: 1 }];
  if (/\/(action|question|note|message)$/.test(p)) { sent.push(body); return [200, { ok: true }]; }
  return [404, {}];
}
let rev = 1;
let playing = 'moderator';
function push() {
  browser.sse('room', roomNow()); browser.sse('state', { rev: ++rev, state: state() }); browser.sse('mac', { online: true });
  browser.sse('cohosts', { cohosts: [{ id: 'me', name: 'Maya', role: playing, signedIn: false }] });
  browser.sse('preview', { n: 1 });
}

// What stays where it is whatever is open: the head, and the dock with each of its buttons. (What waits is said under the head
// only while People does not show it: rooms-door-walk.js.)
const FRAME = `JSON.stringify([...document.querySelectorAll('.roomtop, .dock, .dock .tab, .dock .leave')].filter((e) => e.getClientRects().length).map((e) => { const r = e.getBoundingClientRect(); return [e.className.split(' ')[0], Math.round(r.x), Math.round(r.y), Math.round(r.width), Math.round(r.height)]; }))`;
// The panels on show: name, width, height, top.
const CARDS = `JSON.stringify([...document.querySelectorAll('.panels .card')].filter((c) => c.getClientRects().length && !c.classList.contains('ghost')).map((c) => { const r = c.getBoundingClientRect(); return [c.getAttribute('aria-label'), Math.round(r.width), Math.round(r.height), Math.round(r.y)]; }))`;
// Nothing sideways, nothing outside the window except inside a list that scrolls, every press 44 high, no words cut.
const FITS = `(() => { const out = []; if (document.documentElement.scrollWidth > innerWidth) out.push('sideways ' + document.documentElement.scrollWidth);
  if (document.documentElement.scrollHeight > innerHeight + 1) out.push('the page scrolls');
  const name = (e) => (e.textContent || e.getAttribute('aria-label') || e.placeholder || e.tagName).trim().slice(0, 30);
  for (const e of document.querySelectorAll('button, a.back, input, select, .rec, h1, .role')) {
    const r = e.getBoundingClientRect(); if (!r.width || !e.getClientRects().length) continue;
    const press = /BUTTON|A|INPUT/.test(e.tagName);
    if (press && (r.height < 43.5 || r.width < 43.5)) out.push(name(e) + ' is ' + Math.round(r.width) + 'x' + Math.round(r.height));
    const area = e.closest('.panels'), list = e.closest('.pbody, .chips') || (area && area.scrollHeight > area.clientHeight + 1);   // the panels scroll as a whole
    if (!e.closest('.chips') && (r.right > innerWidth + .5 || r.left < -.5)) out.push(name(e) + ' runs off the side');
    if (!list && (r.bottom > innerHeight + .5 || r.top < -.5)) out.push(name(e) + ' is outside the window');
    const card = e.closest('.card'); if (card && !e.closest('.chips')) { const c = card.getBoundingClientRect(); if (r.right > c.right + .5 || r.left < c.left - .5) out.push(name(e) + ' runs out of its card'); if (!list && r.bottom > c.bottom + .5) out.push(name(e) + ' is cut by its card'); }
  }
  for (const e of document.querySelectorAll('.tool, .status, .tab span, .layout, .text, .pill, .chip, .row > span')) if (e.getClientRects().length && !e.closest('.chips') && e.scrollWidth > e.clientWidth + 1) out.push(name(e) + ' words do not fit');
  for (const b of document.querySelectorAll('.pbody')) if (b.getClientRects().length && b.clientHeight < 60) out.push('a list only ' + b.clientHeight + ' high (' + b.closest('.card').textContent.slice(0, 20) + ')');
  return out.join('; '); })()`;

const NAMES = ['chat', 'questions', 'feedback', 'people'];
async function one(role, tag, size) {
  const id = role === 'moderator' ? 1 : 2;
  playing = role;
  const phone = size.w <= 700 || size.h <= 500;
  const p = await browser.open(role + ' ' + tag, '/rooms/control/#i=' + id, Object.assign({ scheme: 'light' }, size));
  await p.until('!!document.querySelector(".dock .tab")', 8); await wait(500); push();
  check(await p.until(`/Design weekly/.test(document.body.innerText) && /12:0/.test(document.body.innerText)`, 8), p.name + ': the room did not come');
  if (role === 'operator') check(await p.until('!!document.querySelector(".picture img")', 8), p.name + ': no picture');
  browser.sse('record', { record: { kind: 'message', id: 'p2', seq: 4, from: { id: 'host', name: 'Ada' }, to: 'me', text: 'And the slides, please.', at: 4 } });
  await wait(600);
  const tabs = JSON.parse(await p.ev('JSON.stringify([...document.querySelectorAll(".dock .tab")].filter((t) => t.getClientRects().length).map((t) => t.dataset.key.slice(4)))'));
  const wanted = role === 'moderator' ? NAMES : phone ? ['controls'].concat(NAMES) : NAMES.concat('recording', 'displays');
  check(tabs.join() === wanted.join(), p.name + ': the dock has ' + tabs);
  const look = async (name) => {
    const bad = await p.ev(FITS);
    check(!bad, p.name + ' ' + name + ': ' + bad);
    if (shots) await p.shot(path.join(shots, `${role}-${tag}-${name}.png`));
  };
  const press = async (key) => { await p.ev(`document.querySelector('[data-key="tab:${key}"]').click(), true`); await wait(350); };
  // A panel on a laptop is a switch: open only these.
  const only = async (names) => {
    for (const key of tabs) if ((await p.ev(`document.querySelector('[data-key="tab:${key}"]').getAttribute('aria-pressed') === 'true'`)) !== names.includes(key)) await press(key);
    return JSON.parse(await p.ev(CARDS));
  };
  let frame = '';
  const still = async (name) => { const now = await p.ev(FRAME); if (!frame) frame = now; else check(now === frame, p.name + ': something moved on ' + name + '\n    ' + frame + '\n    ' + now); };
  if (phone) {
    for (const key of tabs) { await press(key); check(JSON.parse(await p.ev(CARDS)).length === 1, p.name + ': not one panel on ' + key); await still(key); await look(key); }
  } else {
    let cards = await only([]);
    check(!cards.length, p.name + ': panels left open ' + JSON.stringify(cards));
    await still('nothing'); await look('nothing');
    for (const key of tabs) { cards = await only([key]); check(cards.length === 1, p.name + ': ' + key + ' alone ' + JSON.stringify(cards)); await still(key); await look(key); }
    for (const names of [['chat', 'people'], ['chat', 'questions', 'people'], NAMES]) {
      cards = await only(names);
      check(cards.length === names.length, p.name + ': ' + names + ' gave ' + JSON.stringify(cards));
      check(cards.every((c) => Math.abs(c[1] - cards[0][1]) <= 1), p.name + ': widths differ ' + JSON.stringify(cards));
      if (role === 'moderator') {
        check(cards.every((c) => Math.abs(c[2] - cards[0][2]) <= 1), p.name + ': heights differ ' + JSON.stringify(cards));
        check(new Set(cards.map((c) => c[3])).size === (names.length === 4 && size.w < 1340 ? 2 : 1), p.name + ': rows ' + JSON.stringify(cards));
      }
      await still(names.join()); await look(names.join('-'));
    }
  }
  if (role === 'moderator') check(!(await p.ev('!!document.querySelector("[role=switch], .dock .tool, .waits:not([hidden])")')), p.name + ': a Moderator has a switch, a button or a strip');
  else check(await p.ev('[...document.querySelectorAll(".waits, .card[data-id=people]")].some((e) => e.offsetParent && /Sam[\\s\\S]*wants to come in/.test(e.textContent))'), p.name + ': the door is not said anywhere');
  // The cameras are in our own menu, over the page.
  if (role === 'operator') {
    // On a phone the room's buttons are on Controls only.
    if (phone) await press('controls');
    await p.ev(`document.querySelector('[data-key="arrow:camera"]').click(), true`); await wait(300);
    check(await p.ev('/Wide camera/.test((document.querySelector(".grm") || {}).textContent || "")'), p.name + ': the cameras do not open');
    check((await p.ev(FRAME)) === frame, p.name + ': opening a menu moved the frame ' + frame + ' ' + await p.ev(FRAME));
    await look('cameras');
    await p.press('Escape', 27); await wait(200);
  }
  // A long list read to its end stays there while the page redraws itself (twice a second).
  if (!phone) {
    const long = Object.assign(state(), { questions: Array.from({ length: 50 }, (_, i) => q(i + 1, 'Which of these would you do first with a small team?', 'Maya', 'new')) });
    browser.sse('state', { rev: ++rev, state: long });
    if (await p.ev(`document.querySelector('[data-key="tab:questions"]').getAttribute('aria-pressed') !== 'true'`)) await press('questions');
    await wait(800);
    const list = `document.querySelector('.card[data-id="questions"] .pbody')`;
    const at = await p.ev(`(() => { const b = ${list}; b.scrollTop = b.scrollHeight - b.clientHeight - 60; return b.scrollTop; })()`);
    await wait(1200);
    const now = await p.ev(`${list}.scrollTop`);
    check(at > 1000 && now === at, p.name + ': the list was thrown back from ' + at + ' to ' + now);
    push(); await wait(300);
  }
  // The row of conversations stays where it was swiped to.
  if (!phone) {
    const long = Object.assign(state(), { chat: [] });
    browser.sse('state', { rev: ++rev, state: long });
    for (let i = 0; i < 6; i++) browser.sse('record', { record: { kind: 'message', id: 'w' + i, seq: 20 + i, from: { id: 'h' + i, name: 'Somebody with a long name ' + i }, to: 'me', text: 'Hello', at: 9 } });
    if (await p.ev(`document.querySelector('[data-key="tab:chat"]').getAttribute('aria-pressed') !== 'true'`)) await press('chat');
    await wait(800);
    const row = `document.querySelector('.card[data-id="chat"] .chips')`;
    const at = await p.ev(`(() => { const r = ${row}; r.scrollLeft = 200; return r.scrollLeft; })()`);
    await wait(1200);
    const now = await p.ev(`${row}.scrollLeft`);
    check(at > 0 && now === at, p.name + ': the conversations were thrown back from ' + at + ' to ' + now);
    push(); await wait(300);
  }
  // A question before an act keeps the keyboard: Tab stays on its presses, Escape puts it back where it was.
  if (role === 'operator' && !phone) {
    await p.ev(`document.querySelector('[data-key="record"]').focus(), true`);
    await p.ev(`document.querySelector('[data-key="record"]').click(), true`); await wait(300);
    const held = [];
    for (let i = 0; i < 3; i++) { await p.press('Tab', 9); held.push(await p.ev('!!document.activeElement.closest(".dialog")')); }
    await p.press('Escape', 27); await wait(300);
    const back = await p.ev('document.activeElement.getAttribute("data-key")');
    check(held.every(Boolean) && back === 'record', p.name + ': the question lets the keyboard go ' + JSON.stringify([held, back]));
  }
  // Typing on a phone: the box stays in the window with half of it taken by the keyboard.
  if (size.w < 700) {
    await press('chat');
    await p.ev(`document.querySelector('[data-key="say"]').focus(), true`); await wait(300);
    const box = JSON.parse(await p.ev(`(() => { const at = document.documentElement; at.classList.add('typing'); at.style.setProperty('--seen', Math.round(innerHeight * .55) + 'px'); const r = document.querySelector('[data-key="say"]').getBoundingClientRect(); return JSON.stringify([r.top, r.bottom, innerHeight * .55, getComputedStyle(document.querySelector('.dock')).display]); })()`));
    check(box[1] <= box[2] + .5 && box[0] >= 0 && box[3] === 'none', p.name + ': the box is under the keyboard ' + JSON.stringify(box));
    if (shots && tag === '390x844') { await p.ev(`(() => { const c = document.createElement('div'); c.style.cssText = 'position:fixed;left:0;right:0;bottom:0;height:45%;background:#cfd3d6'; document.body.append(c); })(), true`); await p.shot(path.join(shots, `${role}-${tag}-typing.png`)); }
  }
  await p.close();
}

(async () => {
  browser = await start(api);
  const only = process.env.WALK_ONLY || '';
  try { for (const [tag, size] of SIZES) for (const role of ['moderator', 'operator']) if (!only || (role + ' ' + tag).includes(only)) await one(role, tag, size); }
  catch (e) { failures.push(String((e && e.stack) || e)); }
  finally { await browser.stop(); }
  failures.push(...browser.errors.map((e) => 'thrown: ' + e));
  console.log(checked + ' checks, ' + failures.length + ' failed');
  for (const f of failures) console.log('  ' + f);
  process.exit(failures.length ? 1 : 0);
})();
