// Key stability on large public sites: normal page loads, reading and scrolling only (no clicks, forms or sign-in).
// Each page is loaded three times: twice in one window size and once narrower. Nothing is sent anywhere by the test.
//   node public.js url [url ...]
'use strict';
const { launch, wait } = require('./chrome');

const SIZES = [['first', 1280, 800], ['reload', 1280, 800], ['narrow', 800, 900]];

async function load(chrome, url, width, height) {
  const page = await chrome.open(url, { width, height, settle: 3500 });
  for (let i = 0; i < 3; i++) { await page.run('scrollBy(0, innerHeight)').catch(() => {}); await wait(400); }
  await page.run('scrollTo(0, 0)').catch(() => {});
  await wait(1200);
  const title = await page.run('document.title').catch(() => '');
  const nodes = await page.run('document.querySelectorAll("*").length').catch(() => 0);
  const top = (await page.frames())[0];
  const from = chrome.messages.length;
  const ms = await page.iso('(() => { const s = performance.now(); __lab.layout(); return performance.now() - s; })()');
  await wait(200);
  const layout = chrome.messages.slice(from).filter(m => m.session === page.session && m.context === top.iso && m.msg.k === 'layout').pop();
  return { page, title, nodes, ms, els: layout ? layout.msg.els.map(e => e.el).filter(e => !e.frame) : [] };
}
const plain = h => (h || '').split(/[?#]/)[0];
const said = e => e.tag + '|' + e.name + '|' + plain(e.href);
const alike = (a, b) => a.name === b.name || (a.href && plain(a.href) === plain(b.href));

async function site(chrome, url) {
  const loads = {};
  for (const [name, w, h] of SIZES) {
    loads[name] = await load(chrome, url, w, h);
    if (name === 'first') {
      const l = loads.first;
      if (l.els.length < 10 || /just a moment|are you a robot|access denied|captcha|verify you are/i.test(l.title)) return console.log(`${url}: not read (${l.els.length} elements, "${l.title}")`);
    }
  }
  const a = loads.first;
  const dupes = a.els.length - new Set(a.els.map(e => e.key)).size;
  const kinds = {};
  for (const e of a.els) kinds[e.key[0]] = (kinds[e.key[0]] || 0) + 1;
  let line = `${url}\n  ${a.nodes} nodes, ${a.els.length} elements, ${dupes} duplicate keys, key kinds ${JSON.stringify(kinds)}, layout pass ${a.ms.toFixed(0)} ms`;
  for (const other of ['reload', 'narrow']) {
    const b = loads[other];
    const byKey = new Map(b.els.map(e => [e.key, e]));
    const count = list => list.reduce((m, e) => m.set(said(e), (m.get(said(e)) || 0) + 1), new Map());
    const na = count(a.els), nb = count(b.els);
    // "same element" by what it says and where it leads, where that is one element on both loads.
    const pairs = a.els.filter(e => (e.name || e.href) && na.get(said(e)) === 1 && nb.get(said(e)) === 1).map(e => [e, b.els.find(x => said(x) === said(e))]);
    const kept = pairs.filter(([x, y]) => x.key === y.key).length;
    const suspect = a.els.filter(e => byKey.has(e.key) && !alike(e, byKey.get(e.key)));
    // Asked of the other load's page: found, and does what was found say the same?
    const sample = a.els.filter((_, i) => i % Math.max(1, Math.floor(a.els.length / 60)) === 0);
    const found = await b.page.iso(`(${JSON.stringify(sample)}).map(p => { const r = __lab.find(p); if (!r.el) return null; const q = __lab.print(r.el); return [q.name, q.href]; })`);
    let right = 0, doubtful = 0, unsure = 0;
    found.forEach((f, i) => { if (!f) unsure++; else if (alike(sample[i], { name: f[0], href: f[1] })) right++; else doubtful++; });
    line += `\n  ${other.padEnd(7)} same key ${kept}/${pairs.length} (${pairs.length ? Math.round(100 * kept / pairs.length) : 0}%); one key, other words and address: ${suspect.length}; find: ${right} right, ${doubtful} doubtful, ${unsure} unsure of ${sample.length}`;
    if (process.env.VERBOSE) {
      for (const [x, y] of pairs.filter(([x, y]) => x.key !== y.key).slice(0, 4)) line += `\n    changed ${x.key} -> ${y.key} ${JSON.stringify([x.tag, x.name, x.ctx, x.id, plain(x.href), x.path.slice(-3).join(' ')])}`;
      for (const e of suspect.slice(0, 3)) line += `\n    suspect ${JSON.stringify([e.tag, e.name, plain(e.href), byKey.get(e.key).name, plain(byKey.get(e.key).href)])}`;
    }
  }
  console.log(line);
  for (const l of Object.values(loads)) await l.page.close();
}

(async () => {
  for (const url of process.argv.slice(2, 12)) {
    const chrome = await launch({ seconds: 150, extra: ['--disable-background-networking', '--disable-component-update', '--disable-sync', '--disable-extensions'] });
    try { await site(chrome, url); } catch (e) { console.log(url + ': ' + e.message.split('\n')[0]); }
    const errors = chrome.errors.filter(e => /__lab|labSend|<anonymous>:\d+/.test(e) && !/https?:/.test(e));
    if (errors.length) console.log('  recorder errors:', errors.slice(0, 3));
    await chrome.close();
  }
  process.exit(0);
})();
