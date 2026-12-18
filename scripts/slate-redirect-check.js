'use strict';
// Drives system Chrome (headless, DevTools protocol) to each old URL on the local redirect-site and prints where it ended up.
// Usage: node slate-redirect-check.js <base-url> <chrome-binary>
const { spawn } = require('child_process');
const os = require('os');
const fs = require('fs');
const path = require('path');
const [base, chrome] = process.argv.slice(2);
const cases = ['/ask/#483920', '/ask/?c=483920', '/present/#483920', '/cohost/#483920', '/?team=483920', '/?c=483920', '/483920', '/?home=1'];
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
(async () => {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'slate-redirect-'));
  const port = 9300 + Math.floor(Math.random() * 500);
  const proc = spawn(chrome, ['--headless=new', '--disable-gpu', '--no-first-run', '--user-data-dir=' + dir, '--remote-debugging-port=' + port, 'about:blank'], { stdio: 'ignore' });
  try {
    let list;
    for (let i = 0; i < 50 && !list; i++) { try { list = await (await fetch(`http://127.0.0.1:${port}/json`)).json(); } catch (_) { await sleep(200); } }
    const ws = new WebSocket(list.find((x) => x.type === 'page').webSocketDebuggerUrl);
    await new Promise((r) => (ws.onopen = r));
    let id = 0; const wait = new Map();
    ws.onmessage = (m) => { const d = JSON.parse(m.data); if (d.id && wait.has(d.id)) wait.get(d.id)(d); };
    const send = (method, params) => new Promise((r) => { const i = ++id; wait.set(i, r); ws.send(JSON.stringify({ id: i, method, params })); });
    for (const c of cases) {
      await send('Page.navigate', { url: 'about:blank' });
      await send('Page.navigate', { url: base + c });
      await sleep(1000);
      const r = await send('Runtime.evaluate', { expression: 'location.href' });
      console.log(c.padEnd(22) + ' -> ' + (r.result && r.result.result ? r.result.result.value : JSON.stringify(r)));
    }
    ws.close();
  } finally { proc.kill(); await sleep(500); try { fs.rmSync(dir, { recursive: true, force: true }); } catch (_) {} }
})().catch((e) => { console.error(e); process.exit(1); });
