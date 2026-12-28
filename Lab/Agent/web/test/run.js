// Seeded random clicks and scrolls over the made-up sites, then each click's element looked for again as other testers
// would have the page. Wrong is worse than unsure.
//   node run.js                the development sites
//   node run.js --held         the held-out sites
//   options: --clicks N (per site, default 140), --seed N, --parallel N (at most 3), --verbose
'use strict';
const { execFile } = require('child_process');
const { launch, wait } = require('./chrome');
const { serve, VARIANTS } = require('./sites');
const TRUTH = require('./truth');

const arg = (name, fallback) => { const i = process.argv.indexOf('--' + name); return i < 0 ? fallback : process.argv[i + 1]; };
const flag = name => process.argv.includes('--' + name);
const held = flag('held');
const set = held ? require('./heldout') : require('./sites');
const CLICKS = +arg('clicks', 140);
const SEED = +arg('seed', 7);
const OTHERS = ['reload', 'narrow', 'changed', 'lang'];

const path = u => { try { return new URL(u).pathname; } catch (_) { return u; } };

async function prepared(page) {
  const frames = await page.frames();
  for (const f of frames) { await page.evaluate(TRUTH, f.main, f.session); if (f.iso) await page.evaluate(TRUTH, f.iso, f.session); }
  return frames;
}
// Ground truth is read in the isolated world too: a page may have rewritten its own.
const main = (page, f, code) => page.evaluate(code, f.iso, f.session);
const iso = (page, f, code) => page.evaluate(code, f.iso, f.session);

/** Duplicate keys among distinct elements of a page. */
const UNIQUE = `(() => {
  const all = (root, out) => { for (const e of root.querySelectorAll('*')) { out.push(e); if (e.shadowRoot) all(e.shadowRoot, out); } return out; };
  const seen = new Map(), twice = []; let n = 0;
  for (const e of all(document, [])) {
    if (!e.matches('a,button,input,select,textarea,label,summary,option,h1,h2,h3,h4,section,p,span,td,li,div,img,[role]')) continue;
    if (n++ > 900) break;
    const k = window.__lab.print(e).key;
    if (seen.has(k)) twice.push([e.outerHTML.slice(0, 90), seen.get(k).outerHTML.slice(0, 90)]); else seen.set(k, e);
  }
  return { n, twice: twice.slice(0, 5), count: twice.length };
})()`;

async function site(chrome, server, name, seed) {
  let state = seed * 2654435 % 2147483647 || 1;
  const rnd = () => (state = (state * 16807) % 2147483647) / 2147483647;
  const url = variant => `${server.origins.main}/site/${name}?v=${variant}&seed=${variant === 'base' ? 3 : variant === 'reload' ? 11 : 23}`;
  const result = { name, tried: 0, delivered: 0, missed: 0, extra: 0, covered: 0, at: [], xy: [], rect: [], samples: [], unique: {}, variants: {} };
  const page = await chrome.open(url('base'));
  let frames = await prepared(page);
  let sinceLoad = 0, coveredRow = 0;
  while (result.tried < CLICKS && result.covered < CLICKS * 2) {
    if (sinceLoad >= 24 || coveredRow >= 4) { await page.go(url('base'), 350); frames = await prepared(page); sinceLoad = 0; coveredRow = 0; }
    const top = frames[0];
    await main(page, top, `__t.wander(${rnd()},${rnd()},${rnd()})`);
    const inFrame = frames.length > 1 && rnd() < 0.12;
    const i = inFrame ? 1 + Math.floor(rnd() * (frames.length - 1)) : 0;
    const f = frames[i];
    const names = await main(page, f, '__t.list()');
    if (!names.length) { coveredRow++; result.covered++; continue; }
    const t = names[Math.floor(rnd() * names.length)];
    let offset = [0, 0];
    if (inFrame) {
      const list = await main(page, top, '__t.frames()');
      const n = list.findIndex(x => x.src === f.url);
      if (n < 0) { result.covered++; continue; }
      await main(page, top, `__t.reach(${n})`);
    }
    const block = ['start', 'center', 'end', 'nearest'][Math.floor(rnd() * 4)];
    await main(page, f, `__t.aim(${JSON.stringify(t)},'${block}',${!inFrame && rnd() < 0.5 ? Math.round((rnd() - 0.5) * 200) : 0})`);
    await wait(60);
    if (inFrame) { const list = await main(page, top, '__t.frames()'); const x = list.find(q => q.src === f.url); offset = [x.x, x.y]; }
    const s = await main(page, f, `__t.state(${JSON.stringify(t)})`);
    if (!s) { result.covered++; continue; }
    const u = 0.15 + rnd() * 0.7, v = 0.15 + rnd() * 0.7;
    const fx = s.rect[0] + s.rect[2] * u, fy = s.rect[1] + s.rect[3] * v;
    const x = fx + offset[0], y = fy + offset[1];
    const onPage = x > 1 && y > 1 && x < page.width - 1 && y < page.height - 1 && fx > 0 && fy > 0 && fx < s.vw && fy < s.vh;
    if (!onPage || await main(page, f, `__t.hit(${fx},${fy})`) !== t || (inFrame && await main(page, top, `document.elementFromPoint(${x},${y})?.localName`) !== 'iframe')) { result.covered++; coveredRow++; continue; }
    coveredRow = 0;
    const before = chrome.messages.length;
    await page.click(x, y);
    result.tried++;
    sinceLoad++;
    let clicks = [];
    for (let k = 0; k < 20 && !clicks.length; k++) { await wait(10); clicks = chrome.messages.slice(before).filter(m => m.msg.k === 'click'); }
    if (!clicks.length) { result.missed++; if (flag('verbose')) console.error(name, 'missed', t); continue; }
    result.delivered++;
    if (clicks.length > 1) result.extra++;
    const c = clicks[0].msg;
    result.at.push(Math.max(Math.abs(c.at[0] * s.rect[2] - (fx - s.rect[0])), Math.abs(c.at[1] * s.rect[3] - (fy - s.rect[1]))));
    result.xy.push(Math.max(Math.abs(c.xy[0] - (fx + s.scroll[0])), Math.abs(c.xy[1] - (fy + s.scroll[1]))));
    result.rect.push(Math.max(Math.abs(c.rect[0] - s.rect[0] - s.scroll[0]), Math.abs(c.rect[1] - s.rect[1] - s.scroll[1]), Math.abs(c.rect[2] - s.rect[2]), Math.abs(c.rect[3] - s.rect[3])));
    result.samples.push({ t, frame: i ? path(f.url) : '', print: c.el });
  }
  await page.close();

  // The same elements, as another tester has the page.
  const wanted = new Map();
  for (const s of result.samples) wanted.set(s.t + ' ' + s.frame + ' ' + s.print.key + ' ' + s.print.name, s);
  for (const variant of OTHERS) {
    const size = VARIANTS[variant];
    const other = await chrome.open(url(variant), { width: size.width || 1280, height: size.height || 720 });
    const fr = await prepared(other);
    const out = result.variants[variant] = { right: 0, wrong: 0, unsure: 0, absent: 0, sameKey: 0, keys: 0, why: [] };
    let n = 0, dupes = 0, examples = [];
    for (const f of fr) { const q = await iso(other, f, UNIQUE); n += q.n; dupes += q.count; examples = examples.concat(q.twice); }
    result.unique[variant] = { n, dupes, examples: examples.slice(0, 3) };
    for (const s of wanted.values()) {
      const f = s.frame ? fr.find(x => path(x.url) === s.frame) : fr[0];
      if (!f) { out.absent++; continue; }
      await main(other, f, `__t.reveal(${JSON.stringify(s.t)})`);
      if (/^(msg|prof)\d/.test(s.t)) await wait(40);
      const got = await iso(other, f, `(() => { const r = __lab.find(${JSON.stringify(s.print)}); const e = __t.el(${JSON.stringify(s.t)}); return { found: r.el ? __t.owner(r.el) || '(unmarked ' + r.el.localName + ')' : null, how: r.how, why: r.why, has: !!e, print: e ? __lab.print(e) : null }; })()`);
      if (got.print) { out.keys++; if (got.print.key === s.print.key) out.sameKey++; }
      const tag = got.found === null ? (got.has ? 'unsure' : 'absent') : got.found === s.t ? 'right' : 'wrong';
      out[tag]++;
      if (tag === 'wrong' || tag === 'unsure') out.why.push({ tag, t: s.t, got: got.found, why: got.why || got.how, was: brief(s.print), is: got.print && brief(got.print) });
    }
    await other.close();
  }
  // And on the page it came from, loaded again with nothing changed.
  return result;
}
const brief = p => ({ key: p.key, name: p.name, ctx: p.ctx, id: p.id, href: p.href, path: p.path.slice(-4).join(' ') });

async function part(names) {
  const server = await serve(set.sites, set.frames);
  const chrome = await launch({ seconds: 280 });
  const out = [];
  for (const name of names) out.push(await site(chrome, server, name, SEED + name.length));
  const errors = chrome.errors.filter(e => /recorder|__lab|chrome-extension|^TypeError/.test(e));
  await chrome.close();
  server.stop();
  process.stdout.write(JSON.stringify({ out, errors: chrome.errors.slice(0, 8), mine: errors.length }));
  process.exit(0);
}

const median = a => a.length ? [...a].sort((x, y) => x - y)[a.length >> 1] : 0;
const max = a => a.length ? Math.max(...a) : 0;

async function all() {
  const names = Object.keys(set.sites);
  const parallel = Math.min(3, +arg('parallel', 3));
  const parts = [];
  for (let i = 0; i < names.length; i += 1) parts.push([names[i]]);
  const results = [], errors = [];
  const started = Date.now();
  let next = 0;
  await Promise.all(Array.from({ length: parallel }, async () => {
    while (next < parts.length) {
      const p = parts[next++];
      const extra = process.argv.slice(2);
      await new Promise(done => execFile(process.execPath, [__filename, '--part', p.join(','), ...extra], { maxBuffer: 1 << 26, timeout: 300000 }, (err, stdout, stderr) => {
        if (stderr) process.stderr.write(stderr);
        try { const r = JSON.parse(stdout); results.push(...r.out); errors.push(...r.errors.map(e => p + ': ' + e)); } catch (_) { errors.push(p + ': no result ' + (err && err.message.slice(0, 300))); }
        done();
      }));
    }
  }));
  results.sort((a, b) => names.indexOf(a.name) - names.indexOf(b.name));
  report(results, errors, (Date.now() - started) / 1000);
}

function report(results, errors, seconds) {
  console.log(`\n${held ? 'HELD-OUT' : 'DEVELOPMENT'} sites, seed ${SEED}, ${seconds.toFixed(0)} s\n`);
  console.log('site       clicks missed double  at px med/max  xy px max  rect px max  dup keys');
  for (const r of results) {
    const dupes = Object.values(r.unique).reduce((s, u) => s + u.dupes, 0);
    console.log(r.name.padEnd(10), String(r.tried).padStart(6), String(r.missed).padStart(6), String(r.extra).padStart(6),
      `  ${median(r.at).toFixed(2)}/${max(r.at).toFixed(2)}`.padEnd(17), max(r.xy).toFixed(2).padStart(8), max(r.rect).toFixed(2).padStart(12), String(dupes).padStart(9));
  }
  console.log('\nfound again (distinct elements): right/wrong/unsure, absent = not on that page and said so; key = same key');
  console.log('site       ' + OTHERS.map(v => v.padEnd(30)).join(''));
  const total = {};
  for (const r of results) {
    console.log(r.name.padEnd(11) + OTHERS.map(v => {
      const o = r.variants[v];
      const t = total[v] || (total[v] = { right: 0, wrong: 0, unsure: 0, absent: 0, sameKey: 0, keys: 0 });
      for (const k of Object.keys(t)) t[k] += o[k];
      return cell(o).padEnd(30);
    }).join(''));
  }
  console.log('TOTAL      ' + OTHERS.map(v => cell(total[v] || {}).padEnd(30)).join(''));
  console.log('\nclicks', results.reduce((s, r) => s + r.tried, 0), 'missed', results.reduce((s, r) => s + r.missed, 0));
  if (flag('verbose')) {
    for (const r of results) for (const v of OTHERS) {
      const seen = new Set();
      for (const w of r.variants[v].why) { const k = w.tag + w.t.replace(/\d+/g, ''); if (seen.has(k)) continue; seen.add(k); console.log(r.name, v, JSON.stringify(w)); }
    }
    for (const r of results) for (const [v, u] of Object.entries(r.unique)) if (u.dupes) console.log('DUP', r.name, v, u.dupes, JSON.stringify(u.examples));
  }
  if (errors.length) console.log('errors:', errors.slice(0, 12));
}
const cell = o => `${o.right}/${o.wrong}/${o.unsure} a${o.absent} key ${o.keys ? Math.round(100 * o.sameKey / o.keys) : 0}%`;

const only = arg('part', '') || arg('only', '');
if (arg('part', '')) part(only.split(',')).catch(e => { console.error(e.stack); process.exit(1); });
else if (only) (async () => {
  const server = await serve(set.sites, set.frames);
  const chrome = await launch({ seconds: 280 });
  const results = [];
  for (const name of only.split(',')) results.push(await site(chrome, server, name, SEED + name.length));
  report(results, chrome.errors.slice(0, 8), 0);
  await chrome.close();
  server.stop();
  process.exit(0);
})().catch(e => { console.error(e.stack); process.exit(1); });
else all();
