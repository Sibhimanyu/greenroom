// A hidden Chrome with a throwaway profile, driven over CDP the way the Lab service drives it: the recorder in an
// isolated world of every page and frame, `labSend` bound only there.
'use strict';
const { spawn, execFileSync } = require('child_process');
const fs = require('fs');
const os = require('os');
const path = require('path');

const CHROME = '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome';
const WORLD = 'greenroomlab';
const RECORDER = fs.readFileSync(path.join(__dirname, '..', 'recorder.js'), 'utf8');
const wait = ms => new Promise(r => setTimeout(r, ms));

async function launch({ extra = [], seconds = 240 } = {}) {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'labrec-'));
  const child = spawn(CHROME, ['--headless=new', '--remote-debugging-port=0', '--user-data-dir=' + dir, '--no-first-run', '--no-default-browser-check',
    '--site-per-process', '--disable-renderer-backgrounding', '--disable-backgrounding-occluded-windows', '--disable-background-timer-throttling',
    '--mute-audio', '--use-mock-keychain', '--password-store=basic', ...extra, 'about:blank'], { stdio: ['ignore', 'ignore', 'pipe'] });
  let closed = false;
  const cleanup = () => {
    if (closed) return;
    closed = true;
    child.kill('SIGKILL');
    // Its renderers carry the profile's path: only our own are ended.
    try { execFileSync('pkill', ['-9', '-f', dir], { stdio: 'ignore' }); } catch (_) { /* none left */ }
    for (let i = 0; i < 5; i++) { try { fs.rmSync(dir, { recursive: true, force: true }); break; } catch (_) { execFileSync('sleep', ['0.2']); } }
  };
  process.on('exit', cleanup);
  for (const s of ['SIGINT', 'SIGTERM']) process.on(s, () => process.exit(1));
  const timer = setTimeout(() => { console.error('TIMEOUT'); process.exit(2); }, seconds * 1000);
  timer.unref();
  const url = await new Promise((ok, no) => {
    let text = '';
    child.stderr.on('data', d => { text += d; const m = text.match(/ws:\S+/); if (m) ok(m[0]); });
    child.on('exit', () => no(Error('Chrome quit')));
  });
  const ws = new WebSocket(url);
  await new Promise(r => { ws.onopen = r; });
  let id = 0;
  const waiting = new Map();
  const messages = [];
  const sessions = new Map(); // sessionId -> { contexts: Map(frameId -> {iso, main}), targetId, parent }
  const errors = [];
  const events = [];
  const send = (method, params = {}, sessionId) => new Promise((ok, no) => {
    const i = ++id;
    waiting.set(i, { ok, no, method });
    ws.send(JSON.stringify({ id: i, method, params, sessionId }));
  });
  async function prepare(s, record) {
    await send('Runtime.enable', {}, s);
    await send('Page.enable', {}, s);
    if (record) {
      await send('Runtime.addBinding', { name: 'labSend', executionContextName: WORLD }, s);
      await send('Page.addScriptToEvaluateOnNewDocument', { source: RECORDER, worldName: WORLD, runImmediately: true }, s);
    }
    await send('Target.setAutoAttach', { autoAttach: true, waitForDebuggerOnStart: true, flatten: true }, s);
    await send('Runtime.runIfWaitingForDebugger', {}, s).catch(() => {});
  }
  ws.onmessage = m => {
    const d = JSON.parse(m.data);
    if (d.id) {
      const w = waiting.get(d.id);
      waiting.delete(d.id);
      if (d.error) w.no(Error(w.method + ': ' + d.error.message)); else w.ok(d.result);
      return;
    }
    const s = sessions.get(d.sessionId);
    if (d.method === 'Runtime.bindingCalled' && d.params.name === 'labSend') {
      let body;
      try { body = JSON.parse(d.params.payload); } catch (e) { errors.push('unparsable: ' + d.params.payload.slice(0, 80)); return; }
      const at = Date.now();
      for (const o of [].concat(body)) messages.push({ session: d.sessionId, context: d.params.executionContextId, raw: JSON.stringify(o), at, msg: o });
    } else if (d.method === 'Runtime.executionContextCreated' && s) {
      const c = d.params.context, frame = c.auxData && c.auxData.frameId;
      if (!frame) return;
      const entry = s.contexts.get(frame) || {};
      if (c.name === WORLD) entry.iso = c.id; else if (c.auxData.isDefault) entry.main = c.id;
      s.contexts.set(frame, entry);
    } else if (d.method === 'Runtime.exceptionThrown') {
      const e = d.params.exceptionDetails;
      errors.push((e.exception && e.exception.description || e.text) + ' @' + e.url + ':' + e.lineNumber);
    } else if (d.method === 'Target.attachedToTarget' && d.params.targetInfo.type === 'iframe') {
      sessions.set(d.params.sessionId, { contexts: new Map(), targetId: d.params.targetInfo.targetId, parent: d.sessionId, record: s ? s.record : true });
      prepare(d.params.sessionId, s ? s.record : true).catch(() => {});
    } else if (d.method === 'Target.detachedFromTarget') {
      sessions.delete(d.params.sessionId);
    } else if (d.method) {
      events.push(d.method);
      if (d.method === 'Page.javascriptDialogOpening') send('Page.handleJavaScriptDialog', { accept: true }, d.sessionId).catch(() => {});
    }
  };

  async function open(url, { width = 1280, height = 720, dpr = 1, record = true, settle = 500, metrics = {} } = {}) {
    const { targetId } = await send('Target.createTarget', { url: 'about:blank', newWindow: true });
    const { sessionId } = await send('Target.attachToTarget', { targetId, flatten: true });
    sessions.set(sessionId, { contexts: new Map(), targetId, record });
    await prepare(sessionId, record);
    await send('Emulation.setDeviceMetricsOverride', { width, height, deviceScaleFactor: dpr, mobile: false, ...metrics }, sessionId);
    await send('Emulation.setFocusEmulationEnabled', { enabled: true }, sessionId);
    const page = tab(sessionId, targetId, width, height);
    await page.go(url, settle);
    return page;
  }

  function tab(session, targetId, width, height) {
    const evaluate = async (expression, contextId, s = session) => {
      const r = await send('Runtime.evaluate', { expression, returnByValue: true, awaitPromise: true, contextId }, s);
      if (r.exceptionDetails) throw Error(r.exceptionDetails.exception && r.exceptionDetails.exception.description || r.exceptionDetails.text);
      return r.result.value;
    };
    /** Every frame of the page, the top one first: {session, frameId, url, iso, main}. */
    async function frames() {
      const out = [];
      const mine = [session, ...[...sessions].filter(([, v]) => v.parent === session).map(([k]) => k)];
      for (const s of mine) {
        let tree;
        try { tree = (await send('Page.getFrameTree', {}, s)).frameTree; } catch (_) { continue; }
        const walk = node => {
          const c = sessions.get(s) && sessions.get(s).contexts.get(node.frame.id);
          if (c && c.main) out.push({ session: s, frameId: node.frame.id, url: node.frame.url, iso: c.iso, main: c.main });
          (node.childFrames || []).forEach(walk);
        };
        walk(tree);
      }
      return out;
    }
    const mouse = (type, x, y, extra = {}) => send('Input.dispatchMouseEvent', { type, x, y, button: type === 'mouseMoved' ? 'none' : 'left', clickCount: 1, ...extra }, session);
    return {
      session, targetId, width, height, frames, evaluate, mouse,
      cdp: (method, params) => send(method, params, session),
      /** In the page's own world. */
      run: expression => evaluate(expression),
      /** In the recorder's world of the top frame. */
      async iso(expression) { const f = (await frames())[0]; return evaluate(expression, f.iso, f.session); },
      async go(url, settle = 500) {
        await send('Page.navigate', { url }, session);
        for (let i = 0; i < 100; i++) {
          await wait(50);
          try { if (await evaluate('document.readyState') === 'complete') break; } catch (_) { /* between pages */ }
        }
        await wait(settle);
      },
      async click(x, y, extra = {}) {
        await mouse('mouseMoved', x, y);
        await mouse('mousePressed', x, y, extra);
        await mouse('mouseReleased', x, y, extra);
      },
      async key(key, code, vk, text) {
        await send('Input.dispatchKeyEvent', { type: 'keyDown', key, code, windowsVirtualKeyCode: vk, text }, session);
        await send('Input.dispatchKeyEvent', { type: 'keyUp', key, code, windowsVirtualKeyCode: vk }, session);
      },
      type: text => send('Input.insertText', { text }, session),
      async close() { await send('Target.closeTarget', { targetId }).catch(() => {}); sessions.delete(session); },
    };
  }

  return { open, send, messages, errors, events, wait, async close() { try { ws.close(); } catch (_) { /* gone */ } cleanup(); clearTimeout(timer); } };
}

module.exports = { launch, wait, RECORDER };
