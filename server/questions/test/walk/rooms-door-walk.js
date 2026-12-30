'use strict';
// A full room on the control page, in headless Chrome: who is waiting is said once (under the head only while People does not
// show it) and never goes unseen; four or six panels each keep room to be read; long names are one line with the whole name in
// our own tip; the keyboard is never lost; a new line and a new request are read out once; reduced motion moves nothing.
//   node server/questions/test/walk/rooms-door-walk.js   (WALK_SHOTS=<folder> keeps pictures, named r2-…)
const fs = require('node:fs'), path = require('node:path');
const { start, wait } = require('./chrome');

const shots = process.env.WALK_SHOTS ? path.resolve(process.env.WALK_SHOTS) : '';
const PHOTO = fs.readFileSync(path.join(__dirname, '../../../short-link/site/shared/pictures/small-meeting.jpg'));
const failures = [];
let checked = 0, browser;
const check = (ok, what) => { checked += 1; if (!ok) failures.push(what); };

const LONG = 'Bartholomew Maximiliano Venkataraghavan-Oyelaran Featherston';
const PEOPLE = [LONG, 'சுப்பிரமணியன் வெங்கடேஸ்வரன் கிருஷ்ணமூர்த்தி', 'Priya', 'Tom'];
const q = (i) => ({ id: i, text: 'Will the slides be shared after this?', name: PEOPLE[i % 4], votes: 0, status: 'new', created: String(100 - i) });
const tile = { x: .03, y: .06, w: .94, h: .88, k: 'person' };
let door = [], lines = [], people = [], rev = 1, playing = 'operator';
const reset = (waiting) => {
  door = waiting.map((name, i) => ({ id: 'd' + i, name }));
  lines = Array.from({ length: 30 }, (_, i) => ({ id: 'l' + i, name: PEOPLE[i % 4], text: 'Yes, I can see it now.', at: i }));
  people = [{ id: 'host', name: 'Ada', you: true }].concat(Array.from({ length: 20 }, (_, i) => ({ id: 'u' + i, name: PEOPLE[i % 4] + ' ' + i, remove: true })));
};
const state = () => ({
  room: true, sessionName: 'Design weekly', recording: true, paused: false, can: ['mic', 'door', 'chat', 'questions', 'layout', 'display', 'remove', 'muteEveryone'],
  micOn: true, cameras: [], microphones: [], layouts: ['Auto', 'Everyone', 'Side by side', 'Active speaker'].map((title, i) => ({ id: 'l' + i, title, group: 'main', tiles: [tile] })), layout: 'l0',
  displays: [{ id: 'dp1', name: 'LG TV', at: 'display', show: { kind: 'audience', layout: 'c1', title: 'Your room', tiles: [tile] }, choices: ['c1'] }], displayChoices: [{ id: 'c1', title: 'Your room', kind: 'audience', tiles: [tile] }],
  presenter: {}, slideCards: [], door, people, chat: lines, questions: Array.from({ length: 8 }, (_, i) => q(i + 1)), questionsAnytime: true, questionsLink: 'x', clip: { available: false },
});
const records = Array.from({ length: 6 }, (_, i) => ({ kind: 'note', id: 'n' + i, seq: i + 1, by: { id: 'me', name: 'Maya' }, text: 'Good pace here.', at: i, take: i * 30 }));
const roomNow = () => ({ host: 'live', ended: false, recording: 'on', takeNo: 1, startedAt: Date.now() - 600000, pausedAt: null, pausedTotalMs: 0, now: Date.now() });
const crew = () => [{ id: 'me', name: 'Maya', role: playing }];
function api(method, p, query) {
  const m = /^\/api\/invites\/([12])\/join$/.exec(p);
  if (m) return [200, { code: '000000', id: 'me', cohostToken: 'tok', role: m[1] === '1' ? 'moderator' : 'operator', signedIn: false, needsSignIn: false }];
  if (/\/preview$/.test(p)) return [200, PHOTO];
  if (/\/records$/.test(p)) return [200, { records: query.get('after') === '0' ? records : [], last: '6' }];
  if (/\/poll$/.test(p)) return [200, { rev, state: state(), room: roomNow(), mac: { online: true }, acks: [], cohosts: crew(), previewN: 1 }];
  if (/\/(action|question|note|message)$/.test(p)) return [200, { ok: true }];
  return [404, {}];
}
const push = () => { browser.sse('room', roomNow()); browser.sse('state', { rev: ++rev, state: state() }); browser.sse('mac', { online: true }); browser.sse('cohosts', { cohosts: crew() }); browser.sse('preview', { n: 1 }); };

// What People shows of each waiting card, and what the head says.
const DOOR = `(() => { const list = document.querySelector('.card[data-id="people"] .pbody'), strip = document.querySelector('.waits');
  const open = !!list && !!list.offsetParent;
  const whole = (n) => { const r = n.getBoundingClientRect(), a = list.getBoundingClientRect(), b = list.closest('.panels').getBoundingClientRect(); return r.top >= Math.max(a.top, b.top, 0) - 1 && r.bottom <= Math.min(a.bottom, b.bottom, innerHeight) + 1; };
  const cards = open ? [...list.querySelectorAll('.box.knock')].map((n) => ({ who: n.querySelector('b').textContent, whole: whole(n) })) : [];
  const h = strip && !strip.hidden && strip.offsetParent ? strip.querySelector('h2') : null;
  return JSON.stringify({ open, cards, strip: h ? h.textContent : '' }); })()`;
const once = async (p, what, waiting) => {
  const d = JSON.parse(await p.ev(DOOR));
  const unseen = d.open ? d.cards.filter((c) => !c.whole) : waiting.map((who) => ({ who }));
  if (!d.open) return check(!waiting.length || d.strip.startsWith(waiting[0]), what + ': People is shut and the head says ' + JSON.stringify(d.strip));
  check(d.cards.length === waiting.length, what + ': People lists ' + d.cards.length);
  check(unseen.length ? d.strip.startsWith(unseen[0].who) : !d.strip, what + ': ' + (unseen.length ? 'nobody says ' + unseen[0].who + ', head ' : 'said twice: ') + JSON.stringify(d.strip));
};
// Lines of chat wholly in view, and how tall every open list is.
const ROOM = `(() => { const out = { lines: 0, lists: {}, names: 0 };
  for (const c of document.querySelectorAll('.panels .card')) if (c.offsetParent && !c.classList.contains('ghost')) out.lists[c.dataset.id] = c.querySelector('.pbody').clientHeight;
  const list = document.querySelector('.card[data-id="chat"] .pbody');
  if (list && list.offsetParent) { const a = list.getBoundingClientRect(), b = list.closest('.panels').getBoundingClientRect();
    for (const l of list.querySelectorAll('.line')) { const r = l.getBoundingClientRect(); if (r.top >= Math.max(a.top, b.top, 0) - 1 && r.bottom <= Math.min(a.bottom, b.bottom, innerHeight) + 1) out.lines += 1; const n = l.querySelector('.who'); if (n.getBoundingClientRect().height > 24) out.names += 1; } }
  return JSON.stringify(out); })()`;

async function open(role, size, extra) {
  playing = role;
  const p = await browser.open(role + ' ' + size.w, '/rooms/control/#i=' + (role === 'moderator' ? 1 : 2), Object.assign({ scheme: 'light' }, size));
  if (extra) await extra(p);
  await p.until('!!document.querySelector(".dock .tab")', 8); await wait(500); push();
  await p.until('/Design weekly/.test(document.body.innerText)', 8); await wait(900);
  p.tag = role + ' ' + size.w + 'x' + size.h;
  p.click = async (sel) => { await p.ev(`document.querySelector('${sel}').click(), true`); await wait(350); };
  p.only = async (names) => {
    for (const id of ['chat', 'questions', 'feedback', 'people', 'recording', 'displays']) {
      const t = `document.querySelector('[data-key="tab:${id}"]')`;
      if (await p.ev(`!!${t} && (${t}.getAttribute('aria-pressed') === 'true') !== ${names.includes(id)}`)) await p.click(`[data-key="tab:${id}"]`);
    }
    await wait(700);
  };
  p.picture = async (name) => { if (shots) await p.shot(path.join(shots, `r2-${role}-${size.w}x${size.h}-${name}.png`)); };
  return p;
}

const FOUR = ['chat', 'questions', 'feedback', 'people'], ALL = FOUR.concat('recording', 'displays');
async function laptops() {
  for (const size of [{ w: 1280, h: 720 }, { w: 1440, h: 900 }]) for (const role of ['moderator', 'operator']) {
    for (const waiting of [[], [LONG, 'Sam', 'Noor']]) {
      reset(waiting);
      const p = await open(role, size);
      for (const [tag, names] of [['four', FOUR], ['all', ALL]].slice(0, role === 'operator' ? 2 : 1)) {
        await p.only(names);
        const what = p.tag + ' ' + tag + (waiting.length ? ' waiting' : '');
        const got = JSON.parse(await p.ev(ROOM));
        if (process.env.DBG) console.log(what, await p.ev(`(() => { const c = document.querySelector('.card[data-id="chat"]'); return JSON.stringify([...c.querySelectorAll('.card > .sheet > *, .phead, .chips, .pbody, .say, .line, .chatlines, .sub, .said')].map((n) => n.className + ':' + Math.round(n.getBoundingClientRect().top) + '+' + Math.round(n.getBoundingClientRect().height))); })()`));
        check(Object.keys(got.lists).join() === names.join(), what + ': open are ' + Object.keys(got.lists));
        check(got.lines >= 3, what + ': ' + got.lines + ' messages in view');
        check(Object.values(got.lists).every((h) => h >= 150), what + ': a list is squeezed ' + JSON.stringify(got.lists));
        check(!got.names, what + ': a name takes two lines');
        // A Moderator has no strip with People shut; here it is open.
        await once(p, what, waiting);
        await p.picture(tag + (waiting.length ? '-waiting' : ''));
      }
      await p.close();
    }
  }
}

async function theDoor() {
  reset([LONG, 'Sam', 'Noor']);
  const p = await open('operator', { w: 1440, h: 900 });
  await p.only(['chat']);
  await once(p, p.tag + ' People shut', [LONG, 'Sam', 'Noor']);
  check(await p.ev(`(() => { const n = document.querySelector('.waits .nm'); return n.scrollWidth >= n.clientWidth && n.getBoundingClientRect().height < 30; })()`), p.tag + ': the name in the strip is not one line');
  await p.picture('strip');
  await p.only(['chat', 'people']);
  await once(p, p.tag + ' People open', [LONG, 'Sam', 'Noor']);
  const list = `document.querySelector('.card[data-id="people"] .pbody')`;
  await p.ev(`${list}.scrollTop = 600, true`); await wait(500);
  await once(p, p.tag + ' read further down', [LONG, 'Sam', 'Noor']);
  door.push({ id: 'd9', name: 'Kim' }); push(); await wait(900);
  check((await p.ev(`${list}.scrollTop`)) > 500, p.tag + ': somebody new moved a list that was being read');
  await once(p, p.tag + ' somebody new, read further down', [LONG, 'Sam', 'Noor', 'Kim']);
  await p.ev(`${list}.scrollTop = 30, true`); await wait(500);
  await p.ev(`document.querySelector('[data-key="say"]').focus(), true`);
  door.push({ id: 'd10', name: 'Lee' }); push(); await wait(900);
  check((await p.ev(`${list}.scrollTop`)) === 30, p.tag + ': somebody new moved People while a line was being typed');
  await p.ev('document.activeElement.blur(), true');
  door.push({ id: 'd11', name: 'Ana' }); push(); await wait(900);
  check((await p.ev(`${list}.scrollTop`)) === 0, p.tag + ': somebody new was not brought into view');
  await once(p, p.tag + ' somebody new', [LONG, 'Sam', 'Noor', 'Kim', 'Lee', 'Ana']);
  await p.close();

  // A phone: the People tab shows them; any other tab says it under the head.
  reset(['Sam']);
  const s = await open('operator', { w: 360, h: 740, mobile: true });
  await s.click('[data-key="tab:people"]'); await wait(600);
  await once(s, s.tag + ' People tab', ['Sam']);
  await s.picture('people-waiting');
  await s.click('[data-key="tab:chat"]'); await wait(600);
  await once(s, s.tag + ' Chat tab', ['Sam']);
  await s.picture('chat-waiting');
  reset([]); push(); await wait(900);
  await s.picture('chat');
  await s.close();
}

// The whole of a name cut short, in our own tip.
async function tips() {
  const longest = LONG + ' of the Department of Very Long Titles and Other Matters, Second Floor';
  reset([longest]);
  const p = await open('operator', { w: 1100, h: 760 });
  await p.only(['chat']);
  for (const sel of ['.waits .nm', '.chatlines .line .who']) {
    const at = JSON.parse(await p.ev(`(() => { const n = [...document.querySelectorAll('${sel}')].filter((x) => x.scrollWidth > x.clientWidth).pop(); if (!n) return 'null'; const r = n.getBoundingClientRect(); return JSON.stringify([r.x + 5, r.y + r.height / 2, n.getAttribute('data-tip')]); })()`));
    if (!at) { check(sel !== '.waits .nm', p.tag + ': no cut name at ' + sel); continue; }
    await p.c('Input.dispatchMouseEvent', { type: 'mouseMoved', x: at[0], y: at[1] }); await wait(100);
    check((await p.ev(`(document.querySelector('.tip') || {}).textContent`)) === at[2], p.tag + ': no tip on ' + sel);
    await p.c('Input.dispatchMouseEvent', { type: 'mouseMoved', x: 5, y: 5 }); await wait(100);
  }
  await p.ev(`document.querySelector('.waits .nm').focus(), true`); await wait(100);
  check(await p.ev(`!!document.querySelector('.tip')`), p.tag + ': no tip from the keyboard');
  await p.press('Escape', 27);
  check(await p.ev(`!document.querySelector('.tip')`), p.tag + ': Escape leaves the tip');
  await p.close();
}

async function keyboard() {
  reset(['Sam', 'Noor']);
  const p = await open('operator', { w: 1440, h: 900 });
  await p.only(['chat', 'people']);
  const focus = (sel) => p.ev(`(() => { const e = [...document.querySelectorAll('${sel}')].find((x) => x.offsetParent && !x.disabled); if (e) e.focus(); return !!e; })()`);
  const enter = async () => { await p.c('Input.dispatchKeyEvent', { type: 'keyDown', key: 'Enter', code: 'Enter', windowsVirtualKeyCode: 13, text: '\r' }); await p.c('Input.dispatchKeyEvent', { type: 'keyUp', key: 'Enter', code: 'Enter', windowsVirtualKeyCode: 13 }); await wait(400); };
  const at = () => p.ev(`(() => { const a = document.activeElement; if (!a || a === document.body) return 'lost'; const s = getComputedStyle(a); return (a.getAttribute('data-key') || a.className) + (a.matches(':focus-visible') && s.outlineStyle !== 'none' || a.matches('input') ? '' : ' unseen'); })()`);
  const safe = async (what, ok) => { const where = await at(); check(ok.test(where), p.tag + ': ' + what + ', the keyboard is on ' + where); };
  await p.press('Tab', 9);
  await focus('[data-key="x:chat"]'); await enter();
  await safe('after closing Chat', /^tab:chat$/);
  await enter();
  // The person whose button has the keys leaves.
  await focus('.card[data-id="people"] [data-key="removePerson{}"], .card[data-id="people"] [data-key^="removePerson"]');
  people = people.filter((x) => x.id !== 'u0'); push(); await wait(900);
  await safe('after somebody left', /^(removePerson|pbody)(?!.*unseen)/);
  // The card with the keys disappears: in People, and under the head.
  await focus('.card[data-id="people"] .box.knock button');
  door = []; push(); await wait(900);
  await safe('after the card went', /^pbody$/);
  await focus('.card[data-id="people"] .x'); await enter();
  door = [{ id: 'd3', name: 'Kim' }]; push(); await wait(900);
  await focus('.waits button'); await enter();
  await safe('after Let in', /^(?!lost)(?!.*unseen)/);
  door = []; push(); await wait(900);
  await safe('after the strip went', /^(?!lost)(?!.*unseen)/);
  // Our own menu: Escape closes it and gives the keys back.
  await focus('[data-key="arrow:mic"], [data-key="pick"]');
  const from = await at(); await enter();
  check(await p.ev('!!document.querySelector(".grm")'), p.tag + ': no menu');
  await p.press('Escape', 27); await wait(300);
  check(await p.ev('!document.querySelector(".grm")'), p.tag + ': Escape leaves the menu');
  await safe('after the menu', new RegExp('^' + from + '$'));
  // Told once: a new line, a new request; nothing again on a redraw.
  await p.ev(`(() => { window.__said = []; const n = document.querySelector('[aria-live="polite"]'); new MutationObserver(() => __said.push(n.textContent)).observe(n, { childList: true, characterData: true, subtree: true }); return true; })()`);
  lines = lines.concat({ id: 'new1', name: 'Tom', text: 'Can you hear me?', at: 99 }); push(); await wait(900);
  push(); await wait(1200);
  door = [{ id: 'd4', name: 'Mira' }]; push(); await wait(900);
  push(); await wait(1200);
  const said = JSON.parse(await p.ev('JSON.stringify(__said)'));
  check(said.length === 2 && said[0] === 'Tom: Can you hear me?' && said[1] === 'Mira wants to come in', p.tag + ': read out ' + JSON.stringify(said));
  check(await p.ev(`document.querySelectorAll('[aria-live], [role=status], [role=alert]').length > 0 && ![...document.querySelectorAll('.chatlines, .waits')].some((n) => n.closest('[aria-live], [role=status], [role=alert]'))`), p.tag + ': a redrawn part is live');
  await p.close();

  // Reduced motion: nothing moves, whatever opens and closes.
  reset(['Sam']);
  const still = await open('operator', { w: 1440, h: 900 }, (page) => page.c('Emulation.setEmulatedMedia', { features: [{ name: 'prefers-color-scheme', value: 'light' }, { name: 'prefers-reduced-motion', value: 'reduce' }] }));
  const moving = () => still.ev(`document.getAnimations().filter((a) => a.playState === 'running').map((a) => a.animationName || 'script ' + a.effect.target.className).join()`);
  for (const key of ['tab:questions', 'tab:people', 'tab:chat', 'tab:chat', 'arrow:camera', 'arrow:mic', 'record']) {
    await still.ev(`(() => { const b = document.querySelector('[data-key="${key}"]'); if (b) b.click(); return true; })()`);
    const now = await moving(); check(!now, still.tag + ': moves after ' + key + ': ' + now);
    await still.press('Escape', 27); await wait(150);
  }
  await still.close();
}

(async () => {
  browser = await start(api);
  const only = process.env.WALK_ONLY || '';
  try { for (const part of [laptops, theDoor, tips, keyboard]) if (!only || part.name === only) await part(); }
  catch (e) { failures.push(String((e && e.stack) || e)); }
  finally { await browser.stop(); }
  failures.push(...browser.errors.map((e) => 'thrown: ' + e));
  console.log(checked + ' checks, ' + failures.length + ' failed');
  for (const f of failures) console.log('  ' + f);
  process.exit(failures.length ? 1 : 0);
})();
