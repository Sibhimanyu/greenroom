'use strict';
// For Lab/Tests/LabJointSessionTests.swift (run by Lab/scripts/joint.sh, never by `npm test`): the real server/lab app on
// 127.0.0.1 with made-up people of example.com and an in-memory Data Store, the pretend Zoho of the upload tests, and one crew
// member in a headless Chrome with a throwaway profile and fake devices. No window, no network beyond this computer.
// The two talk in lines: one command on standard input, one answer on standard output.
const http = require('node:http');
const crypto = require('node:crypto');
const readline = require('node:readline');
const path = require('node:path');
const { world, lab, ENV, PEOPLE, emailOf } = require('./helpers-labs');
const { browser, sleep } = require('./helpers-browser');
const { fakeZoho, CHUNK } = require('./helpers-upload');
const A = path.join(__dirname, '../appsail');
const { makeHttp } = require(path.join(A, 'upload-http'));
const WR = require(path.join(A, 'workdrive-rules'));

const say = (line) => process.stdout.write(line + '\n');
const playing = `(() => { const v = document.querySelector('.lv-stage .lv-screen'); return !!v && !v.hidden && v.videoWidth > 0 && v.currentTime > 0; })()`;

(async () => {
  let app = null;
  const server = http.createServer((req, res) => app(req, res));
  await new Promise((r) => server.listen(0, '127.0.0.1', r));
  const base = 'http://127.0.0.1:' + server.address().port;
  const z = await fakeZoho({ idPrefix: 'FILEID' });
  const fetch = (url, o) => { const to = z.rewrite(url); return globalThis.fetch(to.url, { ...o, headers: { ...(o && o.headers), ...to.headers } }); };
  const KEY = crypto.generateKeyPairSync('ed25519').privateKey.export({ format: 'der', type: 'pkcs8' }).toString('base64');
  const env = { ...ENV, LAB_ORIGIN: base, LAB_PERMIT_KEY: KEY, ZOHO_CLIENT_ID: 'client-id', ZOHO_CLIENT_SECRET: 'client-secret' };
  const w = await world({ env, app: { fetch, uploadSend: makeHttp({ rewrite: z.rewrite, headStart: 20 }), uploadBig: 2 * CHUNK } });
  Object.defineProperty(w.clock, 'now', { get: () => Date.now() }); // the agent signs with the real time
  w.published.version = process.env.LAB_NEWEST;
  app = w.made.handler;
  const place = await lab(w, 'Northside Lab');
  (w.fake.data.WorkDriveLink ||= []).push({ ROWID: 'wd1', user_id: PEOPLE.ada, dc: 'in', zuid: 'z1', refresh_token: WR.encryptToken('MAIN-RT', env), email: emailOf('ada'), created: 1 });
  (w.fake.data.LabUploadPermission ||= []).push({ ROWID: 'up1', user_id: PEOPLE.ada, dc: 'in', zuid: 'z1', refresh_token: WR.encryptToken('NARROW-RT', env), created: 2 });
  // The Mac under test, linked to Ada's account.
  const token = crypto.randomBytes(32).toString('hex');
  (w.fake.data.DeviceLink ||= []).push({ ROWID: 'dev19', user_id: PEOPLE.ada, email: emailOf('ada'), user_name: 'ada', token_hash: crypto.createHash('sha256').update(token).digest('hex'), name: 'Mac', created: Date.now(), last_seen: Date.now() });
  say(JSON.stringify({ base, zoho: z.base, token, place, member: emailOf('grace') }));

  let b = null, tab = null;
  const commands = {
    // Grace opens the session's page and watches the laptop.
    async join({ session }) {
      b = await browser();
      tab = await b.page({ who: 'grace' });
      await tab.goto(base + '/live/?id=' + session);
      await tab.until(playing, 30000);
    },
    async sees({ text, not }) {
      await tab.eval('(() => { const b = document.querySelector(\'[data-k="tab' + (text.tab || 'note') + '"]\'); if (b) b.click(); })()');
      await tab.until('document.body.textContent.includes(' + JSON.stringify(text.words) + ')');
      if (not && await tab.eval('document.body.textContent.includes(' + JSON.stringify(not) + ')')) throw new Error('the page shows: ' + not);
    },
    // Typed into the page's own field and sent with its own button. `to`: a private message to that address.
    async write({ kind, text, to }) {
      await tab.eval('document.querySelector(\'[data-k="tab' + kind + '"]\').click()');
      if (to) {
        await tab.eval('document.querySelector(\'[data-k="to"]\').click()');
        await tab.click('ada');
      }
      await tab.eval('(() => { const i = document.querySelector(".lv-say2 input"); i.value = ' + JSON.stringify(text) + '; i.dispatchEvent(new Event("input", { bubbles: true })); i.closest("form").requestSubmit(); })()');
      await tab.until('document.body.textContent.includes(' + JSON.stringify(text) + ')');
    },
    async playing() { await tab.until(playing, 30000); },
    async errors() {
      const errors = tab.errors.filter((e) => !/ERR_BLOCKED|heresay|status of (404|409)/i.test(e));
      if (errors.length) throw new Error('page errors: ' + errors.join(' | '));
    },
    async zoho() {
      return [...z.files.values()].filter((f) => f.data && f.status === '1' && f.name !== 'private.txt').map((f) => ({ size: String(f.data.length), parent: String(f.parent || f.parentId || ''), name: f.name, text: /\.(jsonl|json)$/.test(f.name) ? f.data.toString() : '' }));
    },
    async recordings() {
      const r = await w.call('ada', 'GET', '/api/lab/sessions');
      return r.body.sessions.length;
    },
  };

  for await (const line of readline.createInterface({ input: process.stdin })) {
    const { cmd, ...args } = JSON.parse(line);
    try {
      say(JSON.stringify({ ok: (await commands[cmd](args)) ?? true }));
    } catch (e) {
      const page = tab ? (await tab.text().catch(() => '?')).replace(/\s+/g, ' ').slice(0, 400) : '';
      say(JSON.stringify({ error: String((e && e.message) || e).replace(/\n/g, ' | ').slice(0, 600), page }));
    }
  }
  if (b) await b.close();
  await w.close();
  await z.close();
  process.exit(0);
})().catch((e) => { say(JSON.stringify({ error: String((e && e.stack) || e).replace(/\n/g, ' | ') })); process.exit(1); });
