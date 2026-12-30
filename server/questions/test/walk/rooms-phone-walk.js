'use strict';
// The web app on a phone, in headless Chrome, at 390x844, 360x640, 320x568 and 844x390, each also with a 300px keyboard
// (170 on its side) over the page. A guest in the room, the presenter's team chat, and the room's control page as an
// Operator and a Moderator: write and send by the Send button, the box and the newest line in view above the keyboard,
// nothing wider than the screen, presses at least 44px, the phone's Back, a draft kept, a private line kept nowhere.
// The service, WebRTC and the keyboard are stand-ins. Not part of the server tests:
//   node server/questions/test/walk/rooms-phone-walk.js [guest|team|control]   (WALK_SHOTS=<folder> keeps pictures)
const fs = require('node:fs'), path = require('node:path');
const { start, wait } = require('./chrome');

const shots = process.env.WALK_SHOTS ? path.resolve(process.env.WALK_SHOTS) : '';
const part = process.argv[2] || '';
const failures = [];
let checked = 0, browser;
const check = (ok, what) => { checked += 1; if (!ok) failures.push(what); };
const need = async (p, code, what) => { check(await p.until(code, 8), p.tag + ': ' + what); };
const snap = async (p, name) => { if (shots) await p.shot(path.join(shots, name + '-' + p.size + '.png')); };

const SIZES = [['390', 390, 844, 300], ['360', 360, 640, 300], ['320', 320, 568, 300], ['side', 844, 390, 170]];

// An iPhone's keyboard covers the page without shrinking it: only the part seen gets shorter. `__keys(px)` does that.
const KEYS = `;(() => { let kb = 0; const real = window.visualViewport; const on = new Map();
  const v = { get width() { return real.width; }, get height() { return window.innerHeight - kb; }, get offsetTop() { return 0; }, get offsetLeft() { return 0; }, get scale() { return 1; },
    addEventListener(n, f) { if (!on.has(n)) on.set(n, new Set()); on.get(n).add(f); real.addEventListener(n, f); }, removeEventListener(n, f) { on.get(n) && on.get(n).delete(f); real.removeEventListener(n, f); } };
  Object.defineProperty(window, 'visualViewport', { configurable: true, get: () => v });
  window.__keys = (px) => { kb = px; (on.get('resize') || []).forEach((f) => f()); }; })();`;

async function open(name, url, [size, w, h, kb]) {
  const p = await browser.open(name + ' ' + size, url, { w, h, mobile: true, scheme: 'light', init: 'try { localStorage.setItem("gr.name", "Asha"); } catch (_) {}', after: KEYS });
  p.tag = name + ' ' + size; p.size = size; p.w = w; p.h = h; p.kb = kb;
  p.tap = async (sel) => {
    const at = await p.ev(`(() => { const e = document.querySelector(${JSON.stringify(sel)}); if (!e) return null; const r = e.getBoundingClientRect(); return [r.x + r.width / 2, r.y + r.height / 2]; })()`);
    if (!at) { check(false, p.tag + ': nothing at ' + sel); return; }
    await p.c('Input.dispatchTouchEvent', { type: 'touchStart', touchPoints: [{ x: at[0], y: at[1] }] });
    await p.c('Input.dispatchTouchEvent', { type: 'touchEnd', touchPoints: [] });
    await wait(350);
  };
  p.keys = async (on) => { await p.ev(`__keys(${on ? kb : 0}), true`); await wait(350); };
  return p;
}

// Nothing wider than the screen, and every press in sight at least 44 by 44.
async function fits(p, what, root = 'body') {
  const d = await p.ev(`(() => { const bad = [];
    for (const e of document.querySelectorAll('${root} button, ${root} a[href], ${root} input, ${root} textarea, ${root} [role=switch]')) { const r = e.getBoundingClientRect(), s = getComputedStyle(e);
      if (e.type === 'file' || r.width < 2 || r.height < 2 || s.visibility === 'hidden' || e.closest('[hidden],[inert]') || r.bottom <= 0 || r.top >= innerHeight) continue;
      if (e.tagName === 'A' && s.display === 'inline') continue;   // a link in a sentence
      if (r.width < 43.5 || r.height < 43.5) bad.push((e.id || e.getAttribute('data-key') || e.className || e.tagName) + ' ' + Math.round(r.width) + 'x' + Math.round(r.height));
      if (r.right > innerWidth + 1 || r.left < -1) { if (!e.closest('.chips, #tray, .hc-tray')) bad.push('off the side: ' + (e.id || e.className)); } }
    return { wide: document.documentElement.scrollWidth - innerWidth, bad }; })()`);
  check(d && d.wide <= 0, p.tag + ': ' + what + ' is ' + (d && d.wide) + 'px wider than the screen');
  check(d && !d.bad.length, p.tag + ': ' + what + ': ' + (d && d.bad.join(', ')));
}
// The box, its button and the newest line: all in what the keyboard leaves.
async function above(p, field, send, last) {
  const d = await p.ev(`(() => { const seen = innerHeight - ${p.kb}; const at = (q) => { const all = document.querySelectorAll(q), e = all[all.length - 1]; if (!e) return null; const r = e.getBoundingClientRect(); return { top: Math.round(r.top), bottom: Math.round(r.bottom), h: Math.round(r.height) }; };
    return { seen, field: at('${field}'), send: at('${send}'), last: at('${last}') }; })()`);
  // The newest line: its end and most of it (a three-line one is taller than a page on its side leaves).
  for (const k of ['field', 'send', 'last']) check(d[k] && d[k].h > 0 && d[k].bottom <= d.seen + 1 && d[k].top >= (k === 'last' ? -d[k].h / 8 : -1), p.tag + ': with the keyboard up the ' + k + ' is not in view ' + JSON.stringify(d[k]) + ' of ' + d.seen);
}

// ---------- a guest in the room
const guestApi = (method, p) => {
  if (method === 'GET' && p === '/api/guests/desk') return [200, { open: true, title: 'Studio B' }];
  if (p === '/api/guests/desk/probe') return [201, { ticket: 'b'.repeat(32) }];
  if (p === '/api/guests/desk/signals') return [200, { open: true, signals: [] }];
  return [200, { ok: true }];
};
async function guest(size) {
  const p = await open('guest', '/room/#' + 'a'.repeat(32), size);
  await need(p, `document.querySelector('#title').textContent === 'Join Studio B'`, 'the room is found');
  await fits(p, 'before coming in'); await snap(p, 'guest-before');
  await p.ev(`(() => { const n = document.querySelector('#name'); n.value = 'Asha'; n.dispatchEvent(new Event('input')); document.querySelector('#go').click(); return true; })()`);
  await need(p, `window.__chan.room && window.__chan.room.readyState === 'open'`, 'the channel');
  await p.ev(`__push('room', { type: 'allowed' }), __push('room', { type: 'room', questions: '', recording: true, files: true, host: 'Ada' }), true`);
  await need(p, `!document.querySelector('#room').hidden`, 'let in');
  await wait(300); await fits(p, 'the room'); await snap(p, 'guest-room');
  await p.tap('#chatButton');
  for (let i = 0; i < 12; i++) await p.ev(`__push('room', { type: 'chat', from: 'Maya', text: 'Line ${i}: can everyone hear at the back?', at: Date.now() }), true`);
  await wait(200);
  await need(p, `document.querySelector('#sendLine').classList.contains('empty') && document.querySelector('#sendLine').getAttribute('aria-label') === 'Send'`, 'a Send button, dim');
  await fits(p, 'chat'); await snap(p, 'guest-chat');
  await p.tap('#line');
  await p.c('Input.insertText', { text: 'Yes, clearly.' });
  await p.press('Enter', 13);
  await need(p, `document.querySelector('#line').value.length > 0`, 'Return on a phone sends nothing');
  await p.ev(`(() => { const l = document.querySelector('#line'); l.value = 'Yes, clearly.\\nThe sound is good here,\\nand the slides are sharp.'; l.dispatchEvent(new Event('input')); return true; })()`);
  await p.keys(true);
  await above(p, '#line', '#sendLine', '#chat li');
  check(await p.ev(`document.querySelector('#line').getBoundingClientRect().height > 70`), p.tag + ': the box did not grow');
  check(await p.ev(`getComputedStyle(document.querySelector('.bar')).display === 'none'`), p.tag + ': the controls stay under the keyboard');
  await fits(p, 'typing'); await snap(p, 'guest-typing');
  await p.tap('#sendLine');
  await need(p, `__sent.some((s) => s.includes('sharp')) && document.querySelector('#line').value === '' && document.activeElement.id === 'line'`, 'sent by Send, the box empty and the keyboard still up');
  await above(p, '#line', '#sendLine', '#chat li');
  // Reading older lines, a new one moves nothing.
  await p.keys(false);
  const top = await p.ev(`(() => { const c = document.querySelector('#chat'); c.scrollTop = 0; c.dispatchEvent(new Event('scroll')); return c.scrollTop; })()`);
  await p.ev(`__push('room', { type: 'chat', from: 'Omar', text: 'One more thing.', at: Date.now() }), true`);
  await need(p, `document.querySelector('#chat').scrollTop === ${top} && !document.querySelector('#newer').hidden`, 'it stays put and says "New messages"');
  await snap(p, 'guest-older');
  await p.tap('#newer');
  await need(p, `(() => { const c = document.querySelector('#chat'); return c.scrollHeight - c.scrollTop - c.clientHeight < 8 && document.querySelector('#newer').hidden; })()`, 'the press goes to it');
  // Who reads it: our own sheet, with its X; Back closes it and leaves the chat.
  await p.ev(`(() => { document.querySelector('#who').hidden = false; return true; })()`);
  await p.tap('#to');
  await need(p, `!!document.querySelector('.grm.sheet .grm-x')`, 'a sheet with its X');
  await fits(p, 'the sheet', '.grm'); await snap(p, 'guest-sheet');
  await p.ev('history.back(), true'); await wait(400);
  await need(p, `!document.querySelector('.grm') && !document.querySelector('#panel').hidden`, 'Back closes the sheet and nothing else');
  await p.tap('#to'); await p.tap('.grm-x'); await wait(300);
  await need(p, `!document.querySelector('.grm') && !document.querySelector('#panel').hidden && !!history.state && !history.state.grm`, 'its X closes it and gives the step back');
  // A half-written line survives Back to the room, and the room is not left without asking.
  await p.ev(`(() => { const l = document.querySelector('#line'); l.value = 'half a thought'; l.dispatchEvent(new Event('input')); return true; })()`);
  await p.ev('history.back(), true'); await wait(400);
  await need(p, `document.querySelector('#panel').hidden && !document.querySelector('#room').hidden`, 'Back closes the chat');
  await p.ev('history.back(), true'); await wait(400);
  await need(p, `!!document.querySelector('.grm') && /Leave the room/.test(document.querySelector('.grm').textContent) && !document.querySelector('#room').hidden`, 'Back in the room asks first');
  await snap(p, 'guest-leave');
  await p.tap('.grm-x');
  await p.tap('#chatButton');
  await need(p, `document.querySelector('#line').value === 'half a thought' && !document.querySelector('#sendLine').classList.contains('empty')`, 'the draft is still there');
  // Not sent: said, with Try again, and the words kept.
  await p.ev(`__chan.room.readyState = 'closed', true`);
  await p.tap('#sendLine');
  await need(p, `!document.querySelector('#sayAgain').hidden && document.querySelector('#line').value === 'half a thought'`, '"Not sent" with Try again');
  await fits(p, 'not sent'); await snap(p, 'guest-notsent');
  await p.ev(`__chan.room.readyState = 'open', true`); await p.tap('#sayAgain');
  await need(p, `document.querySelector('#sayAgain').hidden && document.querySelector('#line').value === ''`, 'Try again sends it');
  check(await p.ev(`!JSON.stringify([localStorage, sessionStorage, location.href, history.state]).includes('half a thought')`), p.tag + ': a line is kept on the phone');
  await p.close();
}

// ---------- the control page, as an Operator and as a Moderator
const PHOTO = fs.readFileSync(path.join(__dirname, '../../../short-link/site/shared/pictures/small-meeting.jpg'));
let rev = 1, role = 'operator', refuse = false, sent = [];
const lines = () => Array.from({ length: 30 }, (_, i) => ({ id: 'l' + i, name: ['Maya', 'Omar', 'Priya'][i % 3], text: 'Line ' + i + ': can everyone hear at the back?', at: i }));
const state = () => ({ room: true, sessionName: 'Design weekly', recording: true, paused: false, can: ['mic', 'door', 'chat', 'questions', 'layout', 'remove', 'muteEveryone'],
  micOn: true, cameras: [], microphones: [], layouts: [], presenter: {}, slideCards: [], door: [{ id: 'd1', name: 'Noor' }], people: [{ id: 'host', name: 'Ada', you: true }, { id: 'u2', name: 'Omar', remove: true }],
  chat: lines(), questions: [{ id: '1', text: 'Will the slides be shared?', name: 'Maya', votes: 2, status: 'new', created: '1' }], questionsAnytime: true, questionsLink: 'x', clip: { available: false } });
const roomNow = () => ({ host: 'live', ended: false, recording: 'on', takeNo: 1, startedAt: Date.now() - 600000, pausedAt: null, pausedTotalMs: 0, now: Date.now() });
const crew = () => [{ id: 'me', name: 'Lee', role }, { id: 'p2', name: 'Priya', role: 'operator' }];
function controlApi(method, p, query, body) {
  if (/^\/api\/invites\/[12]\/join$/.test(p)) return [200, { code: '000000', id: 'me', cohostToken: 'tok', role, signedIn: false, needsSignIn: false }];
  if (/\/preview$/.test(p)) return [200, PHOTO];
  if (/\/records$/.test(p)) return [200, { records: [], last: '0' }];
  if (/\/message$/.test(p)) { sent.push(body); return refuse ? [500, { error: 'No.' }] : [200, { ok: true, record: { kind: 'message', id: 'm' + sent.length, seq: sent.length, from: { id: 'me', name: 'Lee' }, to: body.to, text: body.text, at: Date.now() } }]; }
  if (/\/note$/.test(p)) { sent.push(body); return [200, { ok: true, record: { kind: 'note', id: 'n' + sent.length, seq: sent.length, by: { id: 'me', name: 'Lee' }, text: body.text, at: Date.now(), take: 30 } }]; }
  if (/\/action$/.test(p)) { sent.push(body); return [200, { ok: true, seq: 1 }]; }
  if (/\/poll$/.test(p)) return [200, { rev, state: state(), room: roomNow(), mac: { online: true }, acks: [], cohosts: crew(), previewN: 1 }];
  return [200, { ok: true }];
}
const push = () => { browser.sse('room', roomNow()); browser.sse('state', { rev: ++rev, state: state() }); browser.sse('mac', { online: true }); browser.sse('cohosts', { cohosts: crew() }); browser.sse('preview', { n: 1 }); };
const key = (k) => '#app [data-key="' + k + '"]';
async function control(size) {
  for (const who of ['operator', 'moderator']) {
    role = who; refuse = false; sent = [];
    const p = await open(who, '/rooms/control/#i=1', size);
    await need(p, '!!document.querySelector(".dock .tab")', 'the page');
    await wait(500); push();
    await need(p, '/Design weekly/.test(document.body.textContent)', 'the room');
    await wait(700);
    if (who === 'operator') {
      await fits(p, 'Controls'); await snap(p, who + '-controls');
      await p.tap(key('tab:chat'));
    }
    // A Moderator has no Controls page: their header keeps the room's name.
    await need(p, `!!document.querySelector("#app textarea[data-key=say]") && document.querySelector("#app").classList.contains("paged") === ${who === 'operator'}`, 'chat fills the screen');
    const d = await p.ev(`(() => { const r = (q) => document.querySelector(q).getBoundingClientRect(); return { card: r('.card[data-id="chat"]').height, pic: ${who === 'operator'} ? r('#app .frame').width : 0, strip: r('.roomtop').height }; })()`);
    check(d.card > p.h * 0.6, p.tag + ': chat has only ' + d.card + ' of ' + p.h);
    if (who === 'operator') check(d.pic > 0 && d.pic <= 81, p.tag + ': the small picture is ' + d.pic);
    await need(p, '(() => { const l = document.querySelector("#app .card[data-id=chat] .pbody"); return l.scrollHeight - l.scrollTop - l.clientHeight < 8; })()', 'opens at the newest');
    await fits(p, 'chat'); await snap(p, who + '-chat');
    await p.tap(key('say'));
    await p.c('Input.insertText', { text: 'Two minutes.' });
    await p.press('Enter', 13);
    check(!sent.some((b) => b.type === 'chatSend'), p.tag + ': Return sent it');
    await p.ev(`(() => { const b = document.querySelector('${key('say')}'); b.value = 'Two minutes left,\\nthen questions,\\nthen we close.'; b.oninput({ target: b }); return true; })()`);
    await p.keys(true);
    await above(p, '#app textarea[data-key=say]', key('sendsay'), '#app .chatlines .line');
    check(await p.ev('getComputedStyle(document.querySelector("#app .dock")).display === "none"'), p.tag + ': the tabs stay under the keyboard');
    await fits(p, 'typing'); await snap(p, who + '-typing');
    push(); await wait(300);
    check(await p.ev(`(() => { const b = document.querySelector('${key('say')}'); return b.value.startsWith('Two minutes') && b.getBoundingClientRect().height > 60 && document.activeElement === b; })()`), p.tag + ': a new picture loses the box, its height or the typing');
    await p.tap(key('sendsay'));
    await need(p, `document.querySelector('${key('say')}').value === '' && document.activeElement.getAttribute('data-key') === 'say' && /Sending/.test(document.querySelector('.chatlines').textContent)`, 'sent by Send: the box empties, the keyboard stays');
    check(sent.some((b) => JSON.stringify(b).includes('then we close')), p.tag + ': nothing went');
    browser.sse('ack', { seq: 1, id: sent[sent.length - 1].id, ok: false, error: 'The host could not do that.' });
    await need(p, `/Not sent/.test(document.querySelector('.chatlines').textContent) && !!document.querySelector('[data-key^="again:"]')`, '"Not sent" with Try again');
    await snap(p, who + '-notsent');
    await p.keys(false); await p.ev('document.activeElement.blur(), true'); await wait(400);
    await p.tap('#app [data-key^="again:"]');
    browser.sse('ack', { seq: 2, id: sent[sent.length - 1].id, ok: true });
    await need(p, '!/Not sent|Sending/.test(document.querySelector(".chatlines").textContent)', 'Try again sends it');
    // Reading older lines, a new one moves nothing.
    await p.ev('(() => { const l = document.querySelector("#app .card[data-id=chat] .pbody"); l.scrollTop = 0; return true; })()'); await wait(200);
    const more = state(); more.chat = lines().concat({ id: 'new', name: 'Omar', text: 'One more.', at: 99 });
    browser.sse('state', { rev: ++rev, state: more });
    await need(p, 'document.querySelector("#app .card[data-id=chat] .pbody").scrollTop === 0 && !document.querySelector("#app .grc-new").hidden', '"New messages"');
    await snap(p, who + '-older');
    await p.tap('#app .grc-new');
    await need(p, '(() => { const l = document.querySelector("#app .card[data-id=chat] .pbody"); return l.scrollHeight - l.scrollTop - l.clientHeight < 8; })()', 'the press goes to it');
    // A private line: plain who reads it, kept nowhere.
    await p.tap(key('pick'));
    await need(p, '!!document.querySelector(".grm.sheet .grm-x")', 'a sheet with its X');
    await fits(p, 'the sheet', '.grm'); await snap(p, who + '-sheet');
    await p.ev('history.back(), true'); await wait(400);
    await need(p, `!document.querySelector('.grm') && !!document.querySelector('${key('say')}')`, 'Back closes the sheet, to its tab');
    await p.tap(key('pick')); await p.tap('.grm-row[data-id="p2"]');
    await need(p, '/Only you and Priya see this/.test(document.querySelector("#app .to").textContent)', 'who reads it');
    await p.ev(`(() => { const b = document.querySelector('${key('say')}'); b.value = 'just between us'; b.oninput({ target: b }); return true; })()`);
    await snap(p, who + '-private');
    // The draft lives through the other tabs and Back.
    for (const tab of ['questions', 'feedback', 'people']) {
      await p.tap(key('tab:' + tab));
      await fits(p, tab); await snap(p, who + '-' + tab);
    }
    await p.tap(key('tab:feedback'));
    await p.ev(`(() => { const b = document.querySelector('${key('note')}'); b.value = 'Good pace.'; b.oninput({ target: b }); return true; })()`);
    await p.tap(key('note')); await p.keys(true);
    await above(p, '#app textarea[data-key=note]', key('sendnote'), '#app textarea[data-key=note]');
    await p.tap(key('sendnote'));
    await need(p, `document.querySelector('${key('note')}').value === '' && /Good pace/.test(document.querySelector('.card[data-id=feedback] .pbody').textContent)`, 'feedback sent by Send');
    await p.keys(false); await p.ev('document.activeElement.blur(), true'); await wait(400);
    await p.ev('history.back(), true'); await wait(400);
    const home = who === 'operator' ? 'controls' : 'chat';
    await need(p, `document.querySelector('${key('tab:' + home)}').getAttribute('aria-pressed') === 'true'`, 'Back goes from a tab to ' + home);
    if (who === 'operator') await p.tap(key('tab:chat'));
    await need(p, `(document.querySelector('${key('say')}') || {}).value === 'just between us'`, 'the draft is kept');
    check(await p.ev('!JSON.stringify([localStorage, sessionStorage, location.href, history.state, document.title]).includes("between us")'), p.tag + ': a private line is kept or in an address');
    await p.tap(key('sendsay'));
    await need(p, '/just between us/.test(document.querySelector(".chatlines").textContent)', 'the private line');
    if (who === 'operator') {
      // The strip: the time offers Stop, asked; the picture goes back to Controls.
      await p.tap(key('take'));
      await need(p, '/Stop recording/.test(document.querySelector(".dialog:not([hidden])").textContent)', 'the time offers Stop, asked');
      await snap(p, who + '-stop'); await p.tap(key('no'));
      await p.tap('#app .lead');
      await need(p, `document.querySelector('${key('tab:controls')}').getAttribute('aria-pressed') === 'true'`, 'the small picture goes to Controls');
    }
    await p.ev('history.back(), true'); await wait(500);
    await need(p, '/Leave the room/.test((document.querySelector("[role=alertdialog]:not([hidden])") || document.body).textContent) && !!document.querySelector(".dock .tab")', 'Back never leaves without asking');
    await snap(p, who + '-leave');
    await p.close();
  }
}

(async () => {
  if (shots) fs.mkdirSync(shots, { recursive: true });
  const parts = { guest: [guestApi, guest], control: [controlApi, control] };
  for (const [name, [api, run]] of Object.entries(parts)) {
    if (part && part !== name) continue;
    browser = await start(api);
    try { for (const size of SIZES) await run(size); } catch (e) { failures.push(name + ' ' + e.stack); }
    check(!browser.errors.length, name + ': page errors: ' + browser.errors.join(' | '));
    await browser.stop();
  }
  console.log(failures.length ? failures.length + ' failed of ' + checked + ':\n  ' + failures.join('\n  ') : 'rooms-phone-walk: ' + checked + ' passed');
  process.exit(failures.length ? 1 : 0);
})();
