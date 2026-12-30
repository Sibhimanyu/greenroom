'use strict';
// Day 28, reactions (the questions page's own layout and flight: ask-walk.js): its emoji row on a phone and a laptop (there, big enough, before and after asking, and
// the tap reaches the service), and the rooms control page with reactions and raised hands (#demo=reacting), in headless
// Chrome against a made-up service. WALK_SHOTS=<folder> keeps small pictures. Needs Chrome, so not part of `npm test`:
//   node server/questions/test/walk/reactions-walk.js
const path = require('node:path'), fs = require('node:fs');
const { start, wait } = require('./chrome');

const shots = process.env.WALK_SHOTS ? path.resolve(process.env.WALK_SHOTS) : '';
if (shots) fs.mkdirSync(shots, { recursive: true });
const LAPTOP = { w: 1440, h: 900 }, PHONE = { w: 390, h: 844, mobile: true };
const EMOJI = ['\u{1F44F}', '\u{1F44D}', '\u2764\uFE0F', '\u{1F602}', '\u{1F389}'];
const failures = [], taps = [], asked = [];
let checked = 0, browser, recording = 'on', anytime = true, off = false, v = 1;
const check = (name, ok, what) => { checked += 1; if (!ok) failures.push(name + ': ' + what); };
const room = () => ({ host: 'live', ended: false, recording, takes: 1, takeNo: 1 });
const session = () => ({ title: 'Design weekly', open: true, ...(anytime ? { anytime: true, ...(off ? { questionsOff: true } : {}) } : {}), v, everyoneSees: false, room: room(), reactions: { enabled: true, emoji: EMOJI }, questions: asked.slice() });
function api(method, p, query, body) {
  if (/^\/api\/questions\/session\/482913(\/public)?$/.test(p) && method === 'GET') return [200, session()];
  if (p === '/api/questions/482913/react') { taps.push(body.emoji); return [200, { ok: true }]; }
  if (p === '/api/questions/session/482913/question') { asked.push({ id: '1', text: body.text, name: '', status: 'new', votes: 0, created: '1', mine: true }); return [201, { id: '1' }]; }
  return [404, { error: 'not found' }];
}
// Every emoji button: all six in the window sideways, 44 px or more, the first screen of the page, and above (or beside) the box.
const ROW = `(() => { const b = [...document.querySelectorAll('#react-row .rbtn')], box = document.getElementById('text').getBoundingClientRect();
  if (document.getElementById('react').hidden || b.length !== 6) return 'no row';
  if (document.documentElement.scrollWidth > innerWidth) return 'page scrolls sideways';
  for (const x of b) { const r = x.getBoundingClientRect(), at = document.elementFromPoint(r.left + r.width / 2, r.top + r.height / 2);
    if (r.width < 44 || r.height < 44) return 'small: ' + r.width + 'x' + r.height;
    if (r.top < 0 || r.bottom > innerHeight || r.left < 0 || r.right > innerWidth) return 'off the first screen at ' + Math.round(r.top);
    if (!x.contains(at)) return 'covered';
    if (getComputedStyle(x).opacity !== '1' && !x.classList.contains('cool')) return 'faded';
    if (r.top < box.bottom) return 'over the question box'; }
  return ''; })()`;
const tapRow = (i) => `(() => { document.querySelectorAll('#react-row .rbtn')[${i}].click(); return true; })()`;

async function askPage(size, tag) {
  taps.length = 0; asked.length = 0; recording = 'on';
  const p = await browser.open('ask ' + tag, '/ask/#482913', { ...size, scheme: 'light' });
  check(p.name, await p.until(`document.querySelectorAll('#react-row .rbtn').length === 6 && !!document.getElementById('text').getBoundingClientRect().width`), 'the page comes up with the row');
  await wait(600);
  check(p.name, (await p.ev(ROW)) === '', 'before asking: ' + await p.ev(ROW));
  if (shots) await p.shot(path.join(shots, `ask-before-${tag}.png`));
  await p.ev(tapRow(0)); await wait(400);
  check(p.name, taps.join() === EMOJI[0], 'the tap reached the service: ' + taps.join());
  await p.ev(`(() => { const t = document.getElementById('text'); t.value = 'Will the slides be shared?'; document.getElementById('send').click(); return true; })()`);
  check(p.name, await p.until(`/Will the slides be shared/.test(document.getElementById('list').innerText)`), 'the question is asked');
  await wait(2000); await p.ev('window.scrollTo(0, 0), true');   // past the flight and the row's rest
  check(p.name, (await p.ev(ROW)) === '', 'after asking: ' + await p.ev(ROW));
  await p.ev(tapRow(1)); await wait(400);
  check(p.name, taps.join() === EMOJI[0] + ',' + EMOJI[1], 'a tap after asking reached the service: ' + taps.join());
  if (shots) await p.shot(path.join(shots, `ask-after-${tag}.png`));
  await p.close();
  await notRecording(size, tag);
}

async function look(name, size, ready) {
  taps.length = 0;
  const p = await browser.open(name, '/ask/#482913', { ...size, scheme: 'light' });
  check(p.name, await p.until(ready), 'the page comes up: ' + ready);
  await wait(600);
  return p;
}
// Nothing recording: a room's row is as ever; with its Questions off there is no row and the page says why; a session
// (no `anytime`) keeps today's rule, faded under its reason.
async function notRecording(size, tag) {
  recording = 'off';
  const r = await look('room, not recording ' + tag, size, `document.querySelectorAll('#react-row .rbtn').length === 6`);
  check(r.name, (await r.ev(ROW)) === '', await r.ev(ROW));
  await r.ev(tapRow(0)); await wait(300);
  check(r.name, taps.length === 1, 'the tap goes out before anything records');
  if (shots) await r.shot(path.join(shots, `ask-room-not-recording-${tag}.png`));
  await r.close();
  // Questions switched off under somebody typing, then on again: the page follows by itself (the stream's `change`).
  const q = await look('room, questions off ' + tag, size, `document.querySelectorAll('#react-row .rbtn').length === 6 && document.getElementById('list').children.length === 1`);
  await q.ev(`(() => { const t = document.getElementById('text'); t.value = 'Half a question'; t.dispatchEvent(new Event('input')); return true; })()`);
  off = true; v += 1; browser.sse('change', { v });
  check(q.name, await q.until(`/Questions are off\\./.test(document.body.innerText)`), 'the page hears that Questions are off');
  await wait(300);
  const seen = await q.ev('document.body.innerText');
  check(q.name, seen.split('Questions are off.').length === 2, 'said once: ' + JSON.stringify(seen));
  check(q.name, seen.includes('This page opens up when the host turns them on.') && seen.includes('Will the slides be shared?'), 'the line under it, and their own question: ' + JSON.stringify(seen));
  check(q.name, await q.ev(`['react', 'text', 'send', 'nameEdit'].every((id) => !document.getElementById(id).getClientRects().length)`), 'no row, box, name or Send');
  await q.ev(tapRow(0)); await wait(300);
  check(q.name, taps.length === 0, 'and no tap goes out');
  if (shots) await q.shot(path.join(shots, `ask-room-questions-off-${tag}.png`));
  off = false; v += 1; browser.sse('change', { v });
  check(q.name, await q.until(`!!document.getElementById('send').getClientRects().length && !document.getElementById('send').disabled`), 'the box comes back by itself');
  check(q.name, await q.ev(`document.getElementById('text').value === 'Half a question' && !!document.getElementById('react').getClientRects().length && !document.body.innerText.includes('Questions are off.')`), 'with what was typed, and the row');
  await q.close();
  off = false; anytime = false;
  const e = await look('session, not recording ' + tag, size, `document.body.classList.contains('quiet')`);
  check(e.name, await e.ev(`getComputedStyle(document.querySelector('#react-row .rbtn')).opacity === '0.45' && document.body.innerText.includes('when recording restarts.')`), 'faded, under its reason, as before');
  await e.ev(tapRow(0)); await wait(300);
  check(e.name, taps.length === 0, 'no tap goes out while nothing records');
  if (shots) await e.shot(path.join(shots, `ask-session-not-recording-${tag}.png`));
  await e.close();
  anytime = true; recording = 'on';
}

async function control(hash, size, tag, code, what, shot) {
  const p = await browser.open(shot + ' ' + tag, '/rooms/control/#demo=reacting' + hash, { ...size, scheme: 'light' });   // light, as the live service sends them
  check(p.name, await p.until(code), what + ' ' + JSON.stringify(String(await p.ev('document.body.innerText')).replace(/\s+/g, ' ').slice(0, 300)));
  await wait(900);
  check(p.name, await p.ev('document.documentElement.scrollWidth <= innerWidth'), 'no sideways scroll');
  // Every press on a person's row stays inside the row: "Lower hand" must not push "Remove" over the edge.
  check(p.name, await p.ev(`[...document.querySelectorAll('.person button')].filter((b) => b.getClientRects().length).every((b) => { const r = b.getBoundingClientRect(), row = b.closest('.person').getBoundingClientRect(); return r.right <= row.right + 1 && r.left >= row.left - 1; })`), 'a press runs out of its row');
  if (shots) await p.shot(path.join(shots, `${shot}-${tag}.png`));
  return p;
}

// Which reactions show: under the Recording switch once it is on. Off ones carry how many came, "+" has the picker.
async function filter(size, tag, sw) {
  const f = await control(sw, size, tag, `!!document.querySelector('[data-key="recordingReactions"]')`, 'the switch', 'web-operator-filter-closed');
  const press = (key) => f.ev(`(() => { const e = [...document.querySelectorAll('[data-key="${key}"]')].find((b) => b.getClientRects().length); e.click(); return true; })()`);
  const pressed = (key, on) => `[...document.querySelectorAll('[data-key="${key}"]')].some((b) => b.getClientRects().length && b.getAttribute('aria-pressed') === '${on}')`;
  const see = async (name) => {
    await f.ev(`(() => { const e = [...document.querySelectorAll('.which')].find((b) => b.getClientRects().length); e.scrollIntoView({ block: 'end' }); return true; })()`);
    if (shots) await f.shot(path.join(shots, `web-${name}-${tag}.png`));
  };
  check(f.name, await f.ev(`!document.querySelector('[data-key="shown:recording"]')`), 'no choice while the switch is off');
  await press('recordingReactions');
  check(f.name, await f.until(`!!document.querySelector('[data-key="shown:recording"]')`), 'the choice comes with the switch');
  await press('shown:recording');
  check(f.name, await f.until(`[...document.querySelectorAll('.which .dot-emoji[aria-pressed]')].filter((b) => b.getClientRects().length).length === 7`), 'five chosen and two more that came');
  check(f.name, await f.ev(`[...document.querySelectorAll('.which button')].filter((b) => b.getClientRects().length).every((b) => { const r = b.getBoundingClientRect(); return r.width >= 44 && r.height >= 44 && r.left >= 0 && r.right <= innerWidth; })`), 'every press is 44 px and in the window');
  await see('operator-filter');
  await press('shown:recording:\u{1F525}');
  check(f.name, await f.until(pressed('shown:recording:\u{1F525}', true)), 'one that came is let in');
  await press('shown:recording:\u{1F44F}');
  check(f.name, await f.until(pressed('shown:recording:\u{1F44F}', false)), 'and one is taken out');
  await press('add:recording');
  check(f.name, await f.until(`[...document.querySelectorAll('.which .grid')].some((b) => b.getClientRects().length)`), 'the picker opens');
  await see('operator-filter-add');
  await press('shown:recording:\u{1F680}');
  check(f.name, await f.until(pressed('shown:recording:\u{1F680}', true)), 'added from the picker');
  await press('shown:recording:all');
  check(f.name, await f.until(`![...document.querySelectorAll('.which .dot-emoji')].some((b) => b.getClientRects().length) && /Everything/.test(document.body.innerText)`), 'Everything: no buttons');
  await see('operator-filter-all');
  await f.close();
  const m = await control('&role=moderator&panel=people', size, tag, `!!document.querySelector('.person')`, 'moderator', 'web-moderator-filter');
  check(m.name, await m.ev(`!document.querySelector('.which, [data-key^="shown:"]')`), 'a moderator has no choice to make');
  await m.close();
}

(async () => {
  browser = await start(api);
  try {
    for (const [size, tag] of [[LAPTOP, 'laptop'], [PHONE, 'phone']]) {
      await askPage(size, tag);
      const edge = `[...document.querySelectorAll('.crowd.edge span')].map((e) => e.textContent).join() === '\u{1F44F} 12,\u2764\uFE0F 4,\u{1F389}'`;
      const a = await control('&panel=people', size, tag, `${edge} && document.querySelectorAll('.person .hand').length === 2 && /Lower hand/.test(document.body.innerText)`, 'operator: edge, hands, Lower hand', 'web-operator-people');
      // On a phone the picture is small on every tab but Controls, and the emoji on it are Controls' only.
      const tab = (id) => a.ev(`(() => { const t = document.querySelector('[data-key="tab:${id}"]'); if (${tag === 'phone'} && t) t.click(); return true; })()`);
      await tab('controls'); await wait(300);
      check(a.name, await a.ev(`(() => { const e = document.querySelector('.crowd.edge').getBoundingClientRect(), f = document.querySelector('.frame').getBoundingClientRect(); return e.right <= f.right && e.bottom <= f.bottom && e.top >= f.top && e.left > f.left + f.width / 2; })()`), 'the edge emoji are inside the picture, on its right');
      await tab('people'); await wait(300);
      await a.ev(`(() => { [...document.querySelectorAll('[data-key="lowerHand:u3"]')].find((b) => b.getClientRects().length).click(); return true; })()`);
      check(a.name, await a.until(`document.querySelectorAll('.person .hand').length === 1`), 'the lowered hand goes');
      await a.close();
      const m = await control('&role=moderator&panel=questions', size, tag, `document.querySelectorAll('.crowd.beside span').length === 3 && !document.querySelector('.crowd.edge span')`, 'moderator: beside Questions', 'web-moderator-questions');
      await m.close();
      const mp = await control('&role=moderator&panel=people', size, tag, `document.querySelectorAll('.person .hand').length === 2 && /Lower hand/.test(document.body.innerText)`, 'moderator: hands', 'web-moderator-people');
      await mp.close();
      const sw = tag === 'laptop' ? '&panel=recordingdisplayspeople' : '&panel=controls';
      const s = await control(sw, size, tag, `document.querySelectorAll('[role="switch"][data-key$="Reactions"]').length >= 2`, 'the two Reactions switches', 'web-operator-switches');
      await s.ev(`(() => { [...document.querySelectorAll('[data-key="audienceReactions"]')].find((b) => b.getClientRects().length).click(); return true; })()`);
      check(s.name, await s.until(`document.querySelector('[data-key="audienceReactions"]').getAttribute('aria-checked') === 'true'`), 'the audience switch turns, asked nothing');
      await s.ev(`(() => { const e = [...document.querySelectorAll('[data-key="recordingReactions"]')].find((b) => b.getClientRects().length); e.scrollIntoView({ block: 'center' }); return true; })()`);
      if (shots) await s.shot(path.join(shots, `web-operator-switches-${tag}.png`));
      await s.close();
      await filter(size, tag, sw);
    }
  } finally { await browser.stop(); }
  failures.push(...browser.errors.map((e) => 'thrown: ' + e));
  console.log(checked + ' checks, ' + failures.length + ' failed');
  for (const f of failures) console.log('  ' + f);
  process.exit(failures.length ? 1 : 0);
})();
