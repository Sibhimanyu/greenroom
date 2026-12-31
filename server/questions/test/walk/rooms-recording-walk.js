'use strict';
// One recording (/rooms/recording/) in headless Chrome, light and dark, laptop and phone: the owner sending it, somebody
// it was sent to, still uploading, not found and signed out; then the player, its marks and reactions, its keys and the Send
// panel. A stand-in service answers; every name is made up. Not part of the server tests:
//   node server/questions/test/walk/rooms-recording-walk.js [states|player|shapes]   (WALK_SHOTS=<folder> keeps pictures)
const fs = require('node:fs'), path = require('node:path');
const { start, wait } = require('./chrome');
const { clips } = require('./clips');

const shots = process.env.WALK_SHOTS ? path.resolve(process.env.WALK_SHOTS) : '';
const failures = [];
let checked = 0, browser, mode = 'owner', shared = [], calls = [], anyOn = false, preview = null, made = {};

const now = Date.now(), DAY = 86400000;
const person = (email, role, canEdit) => ({ email, role: role || 'invited', canEdit: !!canEdit });
const detail = () => {
  const view = mode === 'viewer', up = mode === 'uploading';
  return {
    session: { id: '7', state: 'ended', title: 'Book reading', started: now - DAY, ended: now - DAY + 42 * 60000, rev: 1, youtubeId: mode === 'youtube' ? 'dQw4w9WgXcQ' : '', owner: { name: 'Ada Lane' },
      hasPackage: !up && mode !== 'youtube', canEdit: !view, you: { role: view ? 'view' : 'owner' },
      cloud: mode === 'youtube' ? undefined : up ? { ready: false, state: 'uploading', percent: 64 } : { ready: true, state: 'ready', thumb: '/shared/pictures/raised-hand.jpg' } },
    scope: { mode: 'whole' }, canShare: !view,
    people: view ? undefined : [person('ada@example.com', 'owner')].concat(shared.map((e) => person(e))),
    chat: up ? [] : [{ from: 'Priya Nair', text: 'I loved the ending.', take: 12 }, { from: 'Sam Ortiz', text: 'Can we read that page again?', take: 41 }, { from: 'Jo Park', text: 'Thank you, see you next week.', take: 80 }],
    questions: up ? [] : [{ name: 'Sam Ortiz', text: 'What happens to the sister after chapter four?', votes: 5, take: 42 }, { name: '', text: 'Which edition is this?', votes: 0, take: 60 }],
    // Sent to a viewer here too, which the real service never does: the page must not draw it for one.
    reactionGraph: up ? undefined : { step: 10, total: 48, steps: [[0, { '👏': 1 }], [10, { '👏': 8, '❤️': 2 }], [20, { '😂': 1 }], [30, { '👏': 2 }], [40, { '👏': 9, '❤️': 3 }], [50, { '❤️': 2 }], [60, { '👍': 2 }], [70, { '👏': 7, '👍': 4 }], [80, { '👏': 7 }]].map(([take, counts]) => ({ takeNo: 1, take, counts })) },
    notes: [], messages: [],
  };
};
const TEAM = [{ email: 'maya.chen@example.com', name: 'Maya Chen', role: 'operator', has: false }, { email: 'omar@example.com', name: 'Omar Haddad', role: 'moderator', has: false }, { email: 'priya.nair@example.com', name: 'Priya Nair', role: 'presenter', has: false }];

function api(method, p, q, body) {
  calls.push({ method, p, body });
  if (p === '/api/account/me') return mode === 'out' ? [200, { signedIn: false }] : [200, { signedIn: true, name: mode === 'viewer' ? 'Priya Nair' : 'Ada Lane', email: mode === 'viewer' ? 'priya.nair@example.com' : 'ada@example.com' }];
  if (p === '/api/library/sessions/7') return mode === 'gone' ? [404, {}] : [200, detail()];
  if (p === '/api/library/sessions/7/preview') return preview || [200, { url: '/app/demo-clip.mp4', poster: '/shared/pictures/raised-hand.jpg', expiresAt: Date.now() + 3600000 }];
  if (p === '/api/library/sessions/7/team') return [200, { team: TEAM.map((m) => Object.assign({}, m, { has: shared.includes(m.email) })) }];
  if (p === '/api/library/sessions/7/share') { shared.push(body.email); return [200, { ok: true, delivery: { mail: 'sent' } }]; }
  if (p === '/api/library/sessions/7/unshare') { shared = shared.filter((e) => e !== body.email); return [200, { ok: true }]; }
  if (p === '/api/anylink/owner/7') { if (method === 'POST') anyOn = body.on; return [200, method === 'POST' && body.on ? { token: 'x'.repeat(43), page: '/watch/#' + 'x'.repeat(43) } : { on: anyOn }]; }
  return null;
}

async function need(p, code, what) {
  checked += 1;
  if (await p.until(code, 8)) return true;
  failures.push(p.name + ': ' + what + '\n    ' + JSON.stringify(String(await p.ev('document.body.innerText')).replace(/\s+/g, ' ').slice(0, 250)));
  return false;
}
const says = (re) => `${re}.test(document.body.innerText)`;
// The Catalyst form cannot load off the web: one button stands in for it in the pictures.
const FORM = `;(() => { let S; Object.defineProperty(window, 'GreenroomSignin', { configurable: true, get: () => S, set: (v) => { S = v;
  v.loadSdk = async () => ({ auth: { signIn: (id) => { const b = document.createElement('button'); b.type = 'button'; b.className = 'quiet'; b.textContent = 'Continue with Zoho'; document.getElementById(id).append(b); } } }); } }); })();`;
const click = (words) => `(() => { const b = [...document.querySelectorAll('button')].find((e) => e.getAttribute('aria-label') === ${JSON.stringify(words)} || e.textContent === ${JSON.stringify(words)}); if (!b) return false; b.click(); return true; })()`;

async function snap(p, name, height) {
  if (!shots) return;
  await wait(900);
  await p.shot(path.join(shots, 'recording-' + name + '.png'), height);
  // The first picture over a video can come half drawn (the capture, not the page: the second of the same state is whole).
  await p.shot(path.join(shots, 'recording-' + name + '.png'), height);
}

// ---------- the states (part "states")
async function states() {
  for (const scheme of ['light', 'dark']) {
    for (const [tag, size] of [['d', { w: 1440, h: 1500 }], ['p', { w: 390, h: 2000, mobile: true }]]) {
      const open = (state, extra) => { mode = state; shared = []; anyOn = false; calls = []; preview = null; return browser.open(state + ' ' + tag + ' ' + scheme, '/rooms/recording/?id=7', Object.assign({ scheme }, size, extra)); };
      const end = (scheme === 'dark' ? '-dark' : '') + '-' + tag;
      let p = await open('owner');
      await need(p, `!!document.querySelector('.grp video') && !!document.querySelector('[data-key="send"]')`, 'the video and Send');
      await need(p, `document.querySelector('.sidebox').hidden && !${says('/Your team in this room|Nobody gets it/')}`, 'sending is closed at first');
      await need(p, `document.documentElement.scrollWidth <= innerWidth`, 'nothing sticks out');
      await snap(p, 'owner' + end);
      await p.ev(`window.__v = document.querySelector('.grp video')`);
      await need(p, click('Send'), 'the Send button');
      await need(p, says('/Your team in this room/'), 'the team');
      await need(p, says('/Anyone with the link/'), 'the link choices');
      checked += 1;
      if (calls.some((c) => c.method === 'POST')) failures.push(p.name + ': opening Send sent something: ' + JSON.stringify(calls.filter((c) => c.method === 'POST')));
      await snap(p, 'send-open' + end);
      await need(p, click('Send to Maya Chen'), 'a Send press');
      await need(p, says('/Sent to Maya Chen\\./'), 'sent');
      await need(p, `document.querySelector('.grp video') === window.__v`, 'the video was not made again');
      const sent = calls.filter((c) => /share$/.test(c.p));
      checked += 1;
      if (sent.length !== 1 || sent[0].body.role !== 'view' || sent[0].body.room !== true) failures.push(p.name + ': one share, view, room: ' + JSON.stringify(sent));
      await need(p, `document.querySelectorAll('.team li').length === 2`, 'Maya left the team list');
      await need(p, click('Send to all'), 'Send to all');
      await need(p, `!document.querySelector('.team') && document.querySelectorAll('.send .group li').length === 4`, 'everyone is on the list');
      await snap(p, 'sent' + end);
      await p.close();
      p = await open('viewer');
      await need(p, says('/Ada Lane sent you this\\. It opens for priya\\.nair@example\\.com\\./'), 'who sent it');
      await need(p, `!document.querySelector('.side') && !document.querySelector('[data-key="send"]') && !${says('/Delete|Rename|Who can watch/')}`, 'no owner controls');
      await need(p, `!!document.querySelector('.grp-mark') && document.querySelector('.grp-rxb').hidden`, 'marks, and no reactions for one it was sent to');
      checked += 1;
      if (calls.some((c) => /team$|anylink/.test(c.p))) failures.push(p.name + ': a viewer asked for the owner\u2019s things');
      await need(p, `!/\\bfalse\\b/.test(document.body.innerText)`, 'no stray words');
      await snap(p, 'viewer' + end);
      await p.close();
      p = await open('uploading');
      await need(p, says('/Still uploading[\\s\\S]*64%/'), 'still uploading');
      await need(p, `!document.querySelector('.grp') && !document.querySelector('.said-card')`, 'no player and no empty cards');
      await snap(p, 'uploading' + end);
      await p.close();
      p = await open('gone', { h: size.mobile ? 844 : 900 });
      await need(p, says('/That recording isn\\u2019t here/'), 'not found');
      await snap(p, 'gone' + end);
      await p.close();
      p = await open('out', { h: size.mobile ? 844 : 900, init: FORM });
      await need(p, says('/Watch the recording/'), 'signed out');
      await snap(p, 'signed-out' + end);
      await p.close();
    }
  }
}

// ---------- the player, marks, keys and the panel (part "player")
const V = `document.querySelector('.grp video')`;
const label = (name) => `!!document.querySelector('.grp [aria-label="${name}"]')`;
const rect = (css) => `(() => { const r = document.querySelector(${JSON.stringify(css)}).getBoundingClientRect(); return { x: r.x, y: r.y, w: r.width, h: r.height }; })()`;
const mouse = async (p, x, y, press) => {
  await p.c('Input.dispatchMouseEvent', { type: 'mouseMoved', x, y });
  if (press) for (const type of ['mousePressed', 'mouseReleased']) await p.c('Input.dispatchMouseEvent', { type, x, y, button: 'left', clickCount: 1 });
  await wait(150);
};
const at = async (p, css, part = 0.5, press = true) => { const r = await p.ev(rect(css)); await mouse(p, r.x + r.w * part, r.y + r.h / 2, press); };
const key = async (p, k, code, text) => {
  await p.c('Input.dispatchKeyEvent', Object.assign({ type: text ? 'keyDown' : 'rawKeyDown', key: k, windowsVirtualKeyCode: code }, text ? { text } : {}));
  await p.c('Input.dispatchKeyEvent', { type: 'keyUp', key: k, windowsVirtualKeyCode: code });
  await wait(150);
};
const space = (p) => key(p, ' ', 32, ' ');
const ready = (p) => need(p, `${V} && ${V}.readyState >= 1 && ${V}.duration > 80`, 'the video is ready');
const near = (p, t, what) => need(p, `Math.abs(${V}.currentTime - ${t}) < 1.6`, what);

async function player() {
  const open = async (name, size, state = 'owner') => {
    mode = state; shared = []; anyOn = false; calls = []; preview = null;
    const p = await browser.open(name, '/rooms/recording/?id=7', Object.assign({ init: 'localStorage.clear();', scheme: 'light' }, size));
    return p;
  };
  let p = await open('player 1440', { w: 1440, h: 900, init: '' });
  await ready(p);
  await need(p, `!${V}.controls && ${V}.getAttribute('controlslist').includes('nodownload') && ${V}.disablePictureInPicture`, 'our controls, no download, no picture in picture');
  await shaped(p, 16 / 9, true);
  await need(p, `document.querySelectorAll('.grp-mark').length === 4`, 'the marks, the close two joined');
  await need(p, `!!document.querySelector('.grp-mark.mixed.many[aria-label^="2 marks from 0:41"]')`, 'the joined one says who');
  await need(p, label('Reactions, 48') + ` && document.querySelector('.grp-rx').hidden`, 'reactions closed at first');
  await snap(p, 'player-1440');
  // keys
  await space(p); await need(p, `!${V}.paused && ${label('Pause')}`, 'space plays');
  await space(p); await need(p, `${V}.paused && ${label('Play')}`, 'space pauses');
  await p.ev(`${V}.currentTime = 20`);
  await key(p, 'ArrowRight', 39); await near(p, 25, 'right is 5 s on');
  await key(p, 'ArrowLeft', 37); await near(p, 20, 'left is 5 s back');
  await key(p, 'ArrowDown', 40); await need(p, `Math.abs(${V}.volume - 0.9) < 0.01`, 'down is quieter');
  await key(p, 'm', 77, 'm'); await need(p, `${V}.muted && ${label('Sound on')}`, 'M mutes');
  await key(p, 'm', 77, 'm'); await need(p, `!${V}.muted`, 'M again');
  await key(p, 'k', 75, 'k'); await need(p, `!${V}.paused`, 'K plays');
  await key(p, 'k', 75, 'k'); await need(p, `${V}.paused`, 'K pauses');
  await key(p, 'f', 70, 'f'); await need(p, `document.fullscreenElement === document.querySelector('.grp') && ${label('Leave full screen')}`, 'F is full screen, the whole player');
  await need(p, `(() => { const s = ${rect('.grp-stage')}, b = ${rect('.grp-bar')}; return s.w === innerWidth && s.h === innerHeight && b.y > s.h / 2 && b.y + b.h < s.h && getComputedStyle(document.querySelector('.grp')).backgroundColor === 'rgb(0, 0, 0)'; })()`, 'the picture fills it on black, the bar over the bottom');
  await snap(p, 'player-full');
  await wait(3000);
  await need(p, `!document.querySelector('.grp').classList.contains('idle')`, 'paused: the bar stays');
  await space(p); await mouse(p, 300, 300);
  await wait(3200);
  await need(p, `document.querySelector('.grp').classList.contains('idle') && getComputedStyle(document.querySelector('.grp-bar')).opacity === '0' && getComputedStyle(${V}).cursor === 'none'`, 'playing in full screen: bar and pointer go');
  await mouse(p, 320, 320);
  await need(p, `!document.querySelector('.grp').classList.contains('idle')`, 'back on a move');
  await wait(3200);
  await key(p, 'ArrowRight', 39);
  await need(p, `!document.querySelector('.grp').classList.contains('idle')`, 'back on a key');
  await space(p);
  await key(p, 'f', 70, 'f'); await need(p, `!document.fullscreenElement`, 'F leaves it');
  // the picture, the timeline, speed
  await at(p, '.grp video', 0.5); await need(p, `!${V}.paused`, 'a press on the picture plays');
  await at(p, '.grp video', 0.5); await need(p, `${V}.paused`, 'and pauses');
  // two presses: full screen, and the picture neither plays nor pauses on the way
  await p.ev(`window.__turns = 0; for (const n of ['play', 'pause']) ${V}.addEventListener(n, () => { window.__turns++; })`);
  const double = async () => { const r = await p.ev(rect('.grp video')); const x = r.x + r.w / 2, y = r.y + r.h / 3;
    for (const clickCount of [1, 2]) for (const type of ['mousePressed', 'mouseReleased']) await p.c('Input.dispatchMouseEvent', { type, x, y, button: 'left', clickCount });
    await wait(500); };
  await double(); await need(p, `!!document.fullscreenElement && window.__turns === 0 && ${V}.paused`, 'a double press is full screen, with no flicker');
  await double(); await need(p, `!document.fullscreenElement && window.__turns === 0`, 'and leaves it');
  await at(p, '.grp-slider', 0.25, false);
  await need(p, `!document.querySelector('.grp-hover').hidden && document.querySelector('.grp-hover').textContent === '0:22'`, 'the time under the pointer');
  await at(p, '.grp-slider', 0.75); await near(p, 67.5, 'a press on the timeline goes there');
  await p.ev(`document.querySelector('.grp-slider').focus()`);
  await key(p, 'Home', 36); await near(p, 0, 'Home on the timeline');
  await key(p, 'ArrowRight', 39); await near(p, 5, 'the timeline\u2019s own arrow moves once');
  await at(p, '.grp-speed');
  await need(p, `document.querySelectorAll('.grp-menu [role="menuitemradio"]').length === 5 && !document.querySelector('.grp-menu').hidden`, 'our own speed menu');
  await snap(p, 'player-speed');
  await key(p, 'ArrowDown', 40); await key(p, 'ArrowDown', 40); await key(p, 'Enter', 13, '\r');
  await need(p, `${V}.playbackRate === 1.5 && document.querySelector('.grp-menu').hidden && ${label('Speed, 1.5 times')}`, 'the speed');
  await at(p, '.grp-speed'); await key(p, 'Escape', 27); await need(p, `document.querySelector('.grp-menu').hidden`, 'Escape closes it');
  // marks, and the times in the cards
  await at(p, '.grp-mark.question', 0.5, false);
  await need(p, `/Question from Someone/.test(document.querySelector('.grp-card').textContent) && /Which edition/.test(document.querySelector('.grp-card').textContent)`, 'a mark says who and what');
  await snap(p, 'player-mark');
  await at(p, '.grp-mark.question'); await near(p, 60, 'and goes there');
  await p.ev(`${V}.pause()`);
  await need(p, click('Play from 1:20'), 'a time in the Chat card'); await near(p, 80, 'goes there');
  // on the page the bar stays while it plays
  await p.ev(`${V}.currentTime = 2; ${V}.playbackRate = 1; document.activeElement.blur(); ${V}.play()`);
  await mouse(p, 5, 300);
  await wait(3600);
  await need(p, `!document.querySelector('.grp').classList.contains('idle') && getComputedStyle(document.querySelector('.grp-bar')).opacity === '1'`, 'the bar stays on the page');
  await p.ev(`${V}.pause()`);
  // the reactions graph
  await at(p, '.grp-rxb');
  await need(p, `!document.querySelector('.grp-rx').hidden && Math.abs(${rect('.grp-rx')}.w - ${rect('.grp-slider')}.w) < 1 && ${rect('.grp-rx')}.h === 40`, 'a 40 px strip over the timeline, on its scale');
  await at(p, '.grp-rx', 0.5, false);
  await need(p, `/0:40/.test(document.querySelector('.grp-card').textContent) && /👏 9/.test(document.querySelector('.grp-card').textContent) && /❤️ 3/.test(document.querySelector('.grp-card').textContent)`, 'the counts by emoji');
  await snap(p, 'reactions-open-1440');
  await at(p, '.grp-rx', 0.5); await near(p, 40, 'a press goes there');
  await need(p, `/48 reactions\\. The most at 0:40\\./.test(document.querySelector('.grp').textContent) && localStorage.getItem('gr.player.reactions') === 'open'`, 'one sentence for a screen reader; remembered');
  await p.c('Page.reload', {}); await ready(p);
  await need(p, `!document.querySelector('.grp-rx').hidden`, 'still open after a reload');
  await at(p, '.grp-rxb'); await need(p, `document.querySelector('.grp-rx').hidden`, 'and closes');
  // an address that ran out, a video that fails
  await p.ev(`${V}.currentTime = 33`); await wait(200);
  calls = [];
  await p.ev(`(() => { const d = Date.now; Date.now = () => d() + 3700000; })()`);
  await at(p, '.grp-play');
  await need(p, `!${V}.paused && ${V}.currentTime > 31 && ${V}.currentTime < 38`, 'a new address, the same second');
  checked += 1;
  if (!calls.some((c) => /preview$/.test(c.p))) failures.push(p.name + ': no new address was asked for');
  await p.ev(`${V}.pause()`);
  preview = [200, { url: '/app/not-there.mp4' }];
  await p.ev(`(() => { const d = Date.now; Date.now = () => d() + 100000; ${V}.src = '/app/gone.mp4'; })()`);
  await need(p, says('/The video stopped/') + ` && !!document.querySelector('.grp-again')`, 'it says so, with Try again');
  await snap(p, 'player-failed');
  preview = null;
  await at(p, '.grp-again'); await ready(p);
  await need(p, `document.querySelector('.grp-fail').hidden`, 'Try again plays it');
  // sending
  await at(p, '[data-key="send"]');
  await need(p, `!document.querySelector('.sidebox').hidden && ${rect('.watch .screen')}.w < ${rect('.watch .cols')}.w - 300`, 'the panel at the side');
  await snap(p, 'send-1440');
  await key(p, 'Escape', 27); await need(p, `document.querySelector('.sidebox').hidden && document.activeElement.getAttribute('data-key') === 'send'`, 'Escape closes, the keys back on Send');
  await at(p, '[data-key="send"]'); await at(p, '.side .x'); await need(p, `document.querySelector('.sidebox').hidden`, 'the X closes');
  await at(p, '[data-key="send"]'); await at(p, '[data-key="send"]'); await need(p, `document.querySelector('.sidebox').hidden`, 'the button again closes');
  await at(p, '[data-key="send"]'); await at(p, '.add input');
  await p.ev(`${V}.pause()`); await p.type('a b f');
  await need(p, `document.querySelector('.add input').value === 'a b f' && ${V}.paused && !document.fullscreenElement`, 'a text field keeps the keys');
  await p.close();

  for (const [name, size] of [['1100', { w: 1100, h: 800 }], ['390', { w: 390, h: 844, mobile: true }], ['360', { w: 360, h: 780, mobile: true }], ['844x390', { w: 844, h: 390, mobile: true }]]) {
    const narrow = size.w < 700;
    p = await open('player ' + name, size);
    await ready(p);
    await need(p, `document.documentElement.scrollWidth <= innerWidth`, 'nothing sticks out');
    if (name === '844x390') await need(p, `(() => { const r = ${rect('.watch .screen')}; return r.y + r.h <= innerHeight; })()`, 'the whole picture in the window');
    await shaped(p, 16 / 9);
    await need(p, `getComputedStyle(document.querySelector('.grp-bar')).display === 'flex' && ${rect('.grp-big')}.w >= 60`, 'before the first play, the big button, and the bar under the picture');
    await at(p, '.grp-big');
    await need(p, `!${V}.paused && getComputedStyle(document.querySelector('.grp-big')).display === 'none'`, 'it plays');
    await p.ev(`${V}.pause()`);
    if (narrow) await need(p, `(() => { const b = document.querySelector('.grp-bar'); return b.scrollWidth <= b.clientWidth && b.getBoundingClientRect().height <= 96 && !document.querySelector('.grp-level')?.offsetParent && !!document.querySelector('.grp-mute').offsetParent; })()`, 'two rows that fit, mute and no volume slider');
    await snap(p, 'player-' + name);
    await need(p, `[...document.querySelectorAll('.grp-bar .grp-b')].filter((b) => b.offsetParent).every((b) => b.getBoundingClientRect().width >= 44 && b.getBoundingClientRect().height >= 44)`, 'big enough to press');
    await need(p, `(() => { const g = document.querySelector('.grp').getBoundingClientRect(); return [...document.querySelectorAll('.grp-bar .grp-b, .grp-bar .grp-slider')].filter((b) => b.offsetParent).every((b) => { const r = b.getBoundingClientRect(), bar = document.querySelector('.grp-bar').getBoundingClientRect(); return r.left >= bar.left && r.right <= bar.right && r.top >= bar.top && r.bottom <= bar.bottom; }); })()`, 'every control inside the bar');
    await need(p, `${rect('.grp-slider')}.w > 120`, 'a timeline to drag along');
    const inside = `(() => { const g = document.querySelector('.grp').getBoundingClientRect(), m = document.querySelector('.grp-menu').getBoundingClientRect(); return !document.querySelector('.grp-menu').hidden && m.top >= g.top && m.bottom <= g.bottom && m.left >= g.left && m.right <= g.right; })()`;
    if (!narrow) {
      await p.ev(click('Reactions, 48'));
      await p.ev(`document.querySelector('.grp-rx').focus()`);
      await snap(p, 'reactions-' + name);
      await p.ev(click('Speed, 1 times'));
      await need(p, inside, 'the speed menu inside the picture');
      await p.ev(click('Speed, 1 times'));
    } else {
      await p.ev(click('More'));
      await need(p, inside + ` && document.querySelectorAll('.grp-menu [role="menuitemradio"]').length === 5 && /Reactions, 48/.test(document.querySelector('.grp-menu').textContent)`, 'More holds speed and reactions');
      await snap(p, 'more-' + name);
      await p.ev(`[...document.querySelectorAll('.grp-menu button')].find((b) => b.textContent === 'Reactions, 48').click()`);
      await need(p, `!document.querySelector('.grp-rx').hidden && document.querySelector('.grp-menu').hidden`, 'the strip opens');
      await p.ev(`document.querySelector('.grp-rx').focus()`);
      await snap(p, 'reactions-' + name);
    }
    await p.ev(`document.querySelector('[data-key="send"]').click()`);
    if (name !== '1100') await need(p, `(() => { const r = document.querySelector('.sidebox').getBoundingClientRect(); return getComputedStyle(document.querySelector('.sidebox')).position === 'fixed' && Math.abs(r.bottom - innerHeight) < 2 && !document.querySelector('.veil').hidden; })()`, 'a sheet from the bottom');
    await snap(p, 'send-' + name);
    await p.ev(click('Close'));
    await need(p, `document.querySelector('.sidebox').hidden && document.querySelector('.veil').hidden`, 'closed');
    await p.close();
  }
}

// ---------- the box is the video's shape, the bar under it
// `ratio`: the video's width over its height. `fits`: the picture, bar and title all in the window.
async function shaped(p, ratio, fits) {
  await need(p, `(() => { const s = ${rect('.grp-stage')}; return Math.abs(s.w - s.h * ${ratio}) < 1.5; })()`, 'the box has the video\u2019s shape');
  await need(p, `(() => { const s = ${rect('.grp-stage')}, b = ${rect('.grp-bar')}, a = ${rect('.watch .main')}; return b.y >= s.y + s.h + 4 && b.w >= s.w - 1 && Math.abs(b.x + b.w / 2 - s.x - s.w / 2) < 1.5 && Math.abs(s.x + s.w / 2 - a.x - a.w / 2) < 1.5; })()`, 'the bar under the picture, both centred');
  await need(p, `document.documentElement.scrollWidth <= innerWidth && getComputedStyle(document.querySelector('.grp')).backgroundColor === 'rgba(0, 0, 0, 0)'`, 'nothing sticks out, nothing coloured behind');
  if (fits) await need(p, `(() => { const r = document.querySelector('.below').getBoundingClientRect(); return scrollY === 0 && r.bottom <= innerHeight; })()`, 'the title row in the window too');
}
async function shapes() {
  if (!made['/made/tall.mp4']) return void failures.push('shapes: ffmpeg is needed to make the videos');
  const sizes = [['1440x800', { w: 1440, h: 800 }, true], ['1920x1080', { w: 1920, h: 1080 }, true], ['1100x600', { w: 1100, h: 600 }], ['390x844', { w: 390, h: 844, mobile: true }]];
  for (const [clip, ratio] of [['wide', 16 / 9], ['four', 4 / 3], ['tall', 9 / 16]]) {
    for (const [name, size, fits] of sizes) {
      for (const who of fits ? ['owner', 'viewer'] : ['owner']) {
        mode = who; shared = []; anyOn = false; calls = []; preview = [200, { url: '/made/' + clip + '.mp4' }];
        const p = await browser.open('shape ' + clip + ' ' + name + ' ' + who, '/rooms/recording/?id=7', Object.assign({ init: 'localStorage.clear();', scheme: 'light' }, size));
        await ready(p);
        await shaped(p, ratio, fits);
        await need(p, `${rect('.grp-slider')}.w > 120`, 'a timeline to drag along under this shape');
        if (who === 'owner') await snap(p, 'shape-' + clip + '-' + name);
        await p.close();
      }
    }
  }
  preview = null;
  // A YouTube frame (its own controls) and the "still uploading" picture: 16 by 9 under the same limit, centred.
  for (const [state, css] of [['youtube', '.watch .screen > iframe'], ['uploading', '.watch .screen > .wait']]) {
    mode = state;
    const p = await browser.open('shape ' + state, '/rooms/recording/?id=7', { w: 1440, h: 800, scheme: 'light' });
    await need(p, `(() => { const e = document.querySelector('${css}'); if (!e) return false; const s = e.getBoundingClientRect(), a = document.querySelector('.watch .main').getBoundingClientRect(); return Math.abs(s.width - s.height * 16 / 9) < 1.5 && s.width < a.width && Math.abs(s.x + s.width / 2 - a.x - a.width / 2) < 1.5 && document.querySelector('.below').getBoundingClientRect().bottom <= innerHeight; })()`, 'its shape, centred, the title in the window');
    await snap(p, 'shape-' + state);
    await p.close();
  }
  // Safari on a phone: no full screen for our box, so the video's own; where there is neither, no button.
  for (const [what, init, there] of [['the video\u2019s own only', 'delete Element.prototype.requestFullscreen; delete Element.prototype.webkitRequestFullscreen; delete HTMLElement.prototype.webkitRequestFullscreen; HTMLVideoElement.prototype.webkitEnterFullscreen = function () { window.__own = true; };', true],
    ['neither', 'delete Element.prototype.requestFullscreen; delete Element.prototype.webkitRequestFullscreen; delete HTMLElement.prototype.webkitRequestFullscreen; delete HTMLVideoElement.prototype.webkitEnterFullscreen;', false]]) {
    mode = 'owner';
    const p = await browser.open('full screen: ' + what, '/rooms/recording/?id=7', { w: 390, h: 844, mobile: true, init, scheme: 'light' });
    await ready(p);
    await need(p, `!!document.querySelector('.grp-full') === ${there}`, 'a full screen button only where it can work');
    if (there) { await p.ev(`document.querySelector('.grp-full').click()`); await need(p, `window.__own === true`, 'it is the video\u2019s own'); }
    await p.close();
  }
}

(async () => {
  if (shots) fs.mkdirSync(shots, { recursive: true });
  made = clips();
  browser = await start(api, { flags: ['--autoplay-policy=no-user-gesture-required'], files: made });
  const part = process.argv[2] || '';
  if (!part || part === 'states') await states();
  if (!part || part === 'player') await player();
  if (!part || part === 'shapes') await shapes();
  await browser.stop();
  const wrong = failures.concat(browser.errors);
  console.log(wrong.length ? wrong.join('\n') : 'all ' + checked + ' checks passed');
  process.exit(wrong.length ? 1 : 0);
})();
