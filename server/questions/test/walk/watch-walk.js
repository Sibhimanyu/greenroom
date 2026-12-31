'use strict';
// "Anyone with the link" (/watch/) in headless Chrome. Two parts: a link from the everyday Greenroom, compared with the page
// as it was before the Rooms look (the files of that commit, side by side: the same markup, files asked for and picture),
// and a Rooms link in every state at four sizes. A stand-in service answers; every name is made up. Not part of the server
// tests:   node server/questions/test/walk/watch-walk.js   (WALK_SHOTS=<folder> keeps pictures; WALK_PART=everyday|rooms)
const fs = require('node:fs'), path = require('node:path'), os = require('node:os'), { execFileSync } = require('node:child_process');

const shots = process.env.WALK_SHOTS ? path.resolve(process.env.WALK_SHOTS) : '';
const part = process.env.WALK_PART || '';
const ROOT = path.join(__dirname, '../../../..');
const SITE = path.join(ROOT, 'server/short-link/site');
const BEFORE = '201558f0';
const TOKEN = 'x'.repeat(43);
const failures = [];
let checked = 0, mode = 'ok', rooms = false, asked = 0;

const NAME = 'Quarterly walkthrough for the whole customer support team and everybody who joined this month';
function api(method, p) {
  if (p !== '/api/anylink/v') return null;
  asked += 1;
  const flag = rooms ? { rooms: true } : {};
  if (mode === 'off') return [404, { error: 'This link is off, or never was.' }];
  if (mode === 'notready') return [404, { error: 'The video is not ready. Try again later.', ...flag }];
  if (mode === 'busylink') return [429, { error: 'Too many tries at this link. Try again in a minute.', ...flag }];
  if (mode === 'busy') return [429, { error: 'Too many tries from here. Try again later.' }];
  if (mode === 'away') return [503, { error: 'That did not work. Try again.' }];
  return [200, { name: NAME, lengthSeconds: 2520, url: mode === 'broken' ? '/app/none.mp4' : '/app/demo-clip.mp4', picture: '/shared/pictures/raised-hand.jpg', expiresAt: Date.now() + 600000, ...flag }];
}
const OFFLINE = `;(() => { const f = window.fetch; window.__down = true; window.fetch = (u, o) => (window.__down && String(u).includes('/api/anylink/') ? Promise.reject(new TypeError('offline')) : f(u, o)); })();`;

async function need(p, code, what) {
  checked += 1;
  if (await p.until(code, 8)) return true;
  failures.push(p.name + ': ' + what + '\n    ' + JSON.stringify(String(await p.ev('document.body.innerText')).replace(/\s+/g, ' ').slice(0, 250)));
  return false;
}
const same = (a, b, what) => { checked += 1; if (a !== b) failures.push(what + '\n    before: ' + String(a).slice(0, 300) + '\n    now:    ' + String(b).slice(0, 300)); };
const says = (re) => `${re}.test(document.body.innerText)`;

// The walk's stand-in serves one folder, so each copy of the site gets a stand-in of its own.
function harness(site) {
  process.env.WALK_SITE = site;
  delete require.cache[require.resolve('./chrome')];
  return require('./chrome');
}

function siteBefore() {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'watch-before-'));
  fs.cpSync(SITE, dir, { recursive: true });
  for (const f of ['watch/index.html', 'watch/watch.js', 'watch/watch.css', 'site.css', 'logo.svg']) {
    fs.writeFileSync(path.join(dir, f), execFileSync('git', ['-C', ROOT, 'show', BEFORE + ':server/short-link/site/' + f]));
  }
  return dir;
}

// How many pixels of two pictures differ, counted in a page of its own.
async function differing(browser, a, b) {
  const p = await browser.open('compare', '/favicon.svg', { w: 200, h: 200 });
  const n = await p.ev(`(async () => { const read = async (d) => { const i = new Image(); i.src = 'data:image/png;base64,' + d; await i.decode();
    const c = new OffscreenCanvas(i.width, i.height).getContext('2d'); c.drawImage(i, 0, 0); return c.getImageData(0, 0, i.width, i.height).data; };
    const x = await read(${JSON.stringify(a)}), y = await read(${JSON.stringify(b)}); if (x.length !== y.length) return 1e9; let n = 0;
    for (let k = 0; k < x.length; k += 4) if (x[k] !== y[k] || x[k + 1] !== y[k + 1] || x[k + 2] !== y[k + 2]) n++; return n; })()`);
  await p.close();
  return n;
}

async function everyday() {
  const old = siteBefore();
  const was = harness(old), wasB = await was.start(api);
  const is = harness(SITE), isB = await is.start(api);
  const { wait } = is;
  rooms = false;
  const look = async (b, size, state) => {
    mode = state === 'offline' ? 'ok' : state;
    asked = 0;
    const from = b.seen.length;
    const p = await b.open('everyday ' + state, '/watch/#' + TOKEN, Object.assign({ scheme: 'light' }, size, state === 'offline' ? { after: OFFLINE } : {}));
    const settled = { ok: `document.querySelector('video').readyState >= 2 && document.getElementById('line').textContent === '42:00'`, broken: says('/The video stopped/') }[state]
      || `!document.getElementById('problem').hidden`;
    await need(p, settled, 'settled');
    await wait(1200);
    const out = {
      html: await p.ev(`document.documentElement.outerHTML`),
      files: b.seen.slice(from).map((u) => u.replace(/^http:\/\/127\.0\.0\.1:\d+/, '')).filter((u) => !/demo-clip|none\.mp4|^data:/.test(u)).sort().join(' '),
      title: await p.ev('document.title'),
      asked,
      shot: (await p.c('Page.captureScreenshot', {})).result.data,
    };
    await p.close();
    return out;
  };
  for (const [tag, size] of [['1440', { w: 1440, h: 900 }], ['390', { w: 390, h: 844, mobile: true }]]) {
    for (const state of ['ok', 'off', 'notready', 'busylink', 'busy', 'away', 'offline', 'broken']) {
      const a = await look(wasB, size, state), b = await look(isB, size, state);
      for (const k of ['html', 'files', 'title', 'asked']) same(a[k], b[k], `everyday ${state} ${tag}: ${k}`);
      checked += 1;
      // The browser draws its own video controls not quite the same twice: a few pixels may differ, no more.
      const differ = a.shot === b.shot ? 0 : await differing(isB, a.shot, b.shot);
      if (!(differ <= 200)) {
        failures.push(`everyday ${state} ${tag}: the picture differs in ${differ} pixels`);
        if (shots) { fs.writeFileSync(path.join(shots, `diff-${state}-${tag}-before.png`), Buffer.from(a.shot, 'base64')); fs.writeFileSync(path.join(shots, `diff-${state}-${tag}-now.png`), Buffer.from(b.shot, 'base64')); }
      }
      if (shots && state === 'ok') fs.writeFileSync(path.join(shots, `link-everyday-${tag}.png`), Buffer.from(b.shot, 'base64'));
    }
  }
  failures.push(...isB.errors);
  await wasB.stop(); await isB.stop();
  fs.rmSync(old, { recursive: true, force: true });
}

async function roomsLinks() {
  const { start, wait } = harness(SITE);
  const browser = await start(api);
  rooms = true;
  const sizes = [['1440', { w: 1440, h: 900 }], ['1100', { w: 1100, h: 760 }], ['390', { w: 390, h: 844, mobile: true }], ['844x390', { w: 844, h: 390, mobile: true }]];
  const open = (state, size, url, extra) => {
    mode = state; asked = 0;
    return browser.open('rooms ' + state + ' ' + size.w, url || '/watch/?rooms#' + TOKEN, Object.assign({ scheme: 'light' }, size, extra));
  };
  const snap = async (p, name) => { if (shots) { await wait(600); await p.shot(path.join(shots, 'link-' + name + '.png')); } };
  const fits = `document.documentElement.scrollWidth <= innerWidth`;
  const playing = `!!document.querySelector('.w-box .grp video') && document.querySelector('.grp video').readyState >= 2`;

  for (const [tag, size] of sizes) {
    let p = await open('ok', size);
    await need(p, playing, 'the shared player with the video');
    await need(p, `document.querySelector('.w-name').textContent === ${JSON.stringify(NAME)} && document.querySelector('.w-line').textContent === '42:00'`, 'name and length');
    await need(p, `document.querySelectorAll('video').length === 1 && !document.querySelector('video').controls && !document.querySelector('.grp-mark') && !document.querySelector('a, input[type=email]')`, 'no browser controls, marks, links or sign-in');
    await need(p, `getComputedStyle(document.body).fontFamily.includes('Mona Sans') && getComputedStyle(document.body).backgroundColor === 'rgba(0, 0, 0, 0)' && getComputedStyle(document.documentElement).backgroundColor === 'rgb(255, 255, 255)'`, 'the Rooms look, white');
    await need(p, `(() => { const s = document.querySelector('.grp-stage').getBoundingClientRect(), b = document.querySelector('.grp-bar').getBoundingClientRect(); return Math.abs(s.width - s.height * 16 / 9) < 1.5 && s.width > 300 && b.top >= s.bottom + 4 && b.bottom <= innerHeight; })()`, 'the box in the video\u2019s shape, the bar under it, both in view');
    await need(p, fits, 'nothing sticks out');
    checked += 1;
    if (asked !== 1) failures.push(p.name + ': asked the service ' + asked + ' times');
    await snap(p, 'rooms-' + tag);
    await p.close();
    for (const [state, head] of [['off', 'This link is off'], ['notready', 'Still being made'], ['busylink', 'Too many tries'], ['busy', 'Too many tries'], ['away', 'Greenroom can’t be reached'], ['offline', 'No connection']]) {
      p = await open(state === 'offline' ? 'ok' : state, size, null, state === 'offline' ? { after: OFFLINE } : {});
      await need(p, `(() => { const s = document.querySelector('.w-state'); return !!s && !s.hidden && s.querySelector('h1').textContent === ${JSON.stringify(head)} && !document.querySelector('video'); })()`, state + ': its words, no video');
      await need(p, `document.querySelector('.w-state button').hidden === ${state === 'off'} && !document.body.innerText.includes('Quarterly')`, state + ': another try only where it helps, no name');
      await need(p, fits, state + ': nothing sticks out');
      await snap(p, 'rooms-' + state + '-' + tag);
      if (tag === '390' && state !== 'off') {
        mode = 'ok';
        if (state === 'offline') await p.ev('window.__down = false');
        await p.ev(`document.querySelector('.w-state button').click()`);
        await need(p, playing + ` && document.querySelector('.w-state').hidden`, state + ': Try again plays it');
      }
      await p.close();
    }
  }

  // With dark styles on (WEB_DARK), the page is still readable.
  for (const state of ['ok', 'off']) {
    const d = await open(state, { w: 1440, h: 900 }, null, { scheme: 'dark' });
    await need(d, state === 'ok' ? playing : says('/This link is off/'), 'dark');
    await snap(d, 'rooms-' + state + '-dark-1440');
    await d.close();
  }

  // A link made on the Mac has no `?rooms`: the answer is enough.
  let p = await open('ok', { w: 1440, h: 900 }, '/watch/#' + TOKEN);
  await need(p, playing + ` && document.querySelector('.w-name').textContent.startsWith('Quarterly')`, 'a plain address, a Rooms recording');
  checked += 1;
  if (asked !== 1) failures.push(p.name + ': asked the service ' + asked + ' times');
  await p.press(' ', 32);
  await need(p, `!document.querySelector('.grp video').paused`, 'Space plays');
  // Turned off while it is being watched: the next ask takes the name and the video away.
  mode = 'off';
  await p.ev(`(() => { const v = document.querySelector('.grp video'); v.pause(); const now = Date.now; Date.now = () => now() + 3600000; document.querySelector('.grp-play').click(); })()`);
  await need(p, says('/This link is off/') + ` && !document.body.innerText.includes('Quarterly') && !document.querySelector('video')`, 'off while watching');
  await p.close();
  // A video that will not play says so in the picture's place, with another try; the name stays.
  p = await open('broken', { w: 1100, h: 760 });
  await need(p, says('/The video stopped/') + ` && !!document.querySelector('.grp-again') && document.body.innerText.includes('Quarterly')`, 'a video that fails');
  await snap(p, 'rooms-video-failed-1100');
  await p.close();
  // An address that is no address, and one with nothing after it.
  p = await open('ok', { w: 390, h: 844, mobile: true }, '/watch/?rooms#short');
  await need(p, says('/This link is off/'), 'a cut address');
  await p.close();
  failures.push(...browser.errors);
  await browser.stop();
}

(async () => {
  if (shots) fs.mkdirSync(shots, { recursive: true });
  if (part !== 'rooms') await everyday();
  if (part !== 'everyday') await roomsLinks();
  console.log(failures.length ? failures.join('\n') + '\n' + failures.length + ' FAILED of ' + checked : 'all ' + checked + ' checks passed');
  process.exit(failures.length ? 1 : 0);
})().catch((e) => { console.error(e); process.exit(1); });
