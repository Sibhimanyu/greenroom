// Drives the real presenter page (https://greenroom.catalystappsail.in/present/) in headless Chrome against the command-line Mac host
// (the rtc-harness binary, which runs the app's own PresenterRTC / PresenterPeer). No window is shown, no screen is captured:
// getDisplayMedia is replaced by an animated canvas. Plain Node 22 (built-in WebSocket and fetch); no packages.
//
//   node drive.mjs <rtc-harness binary> <scratch dir>
import { spawn } from 'node:child_process';
import { mkdirSync, writeFileSync, rmSync } from 'node:fs';
import { join } from 'node:path';

const [, , HARNESS, SCRATCH] = process.argv;
const PAGE = process.env.PRESENT_URL || 'https://greenroom.catalystappsail.in/present/';
const CHROME = process.env.CHROME || '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome';
const PORT = 9333 + Math.floor(Math.random() * 500);
mkdirSync(SCRATCH, { recursive: true });

const results = [];
const check = (name, ok, note = '') => { results.push({ name, ok: !!ok, note }); console.log(`${ok ? 'PASS' : 'FAIL'}  ${name}${note ? '  (' + note + ')' : ''}`); };
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));

// ---- a three-page PDF, written by hand (xref offsets computed)
function makePDF(pages) {
  const objs = [];
  const add = (s) => { objs.push(s); return objs.length; };
  add('<< /Type /Catalog /Pages 2 0 R >>');
  add(`<< /Type /Pages /Kids [${pages.map((_, i) => `${4 + i * 2} 0 R`).join(' ')}] /Count ${pages.length} >>`);
  add('<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>');
  pages.forEach((t, i) => {
    const content = `BT /F1 72 Tf 60 200 Td (${t}) Tj ET`;
    add(`<< /Type /Page /Parent 2 0 R /MediaBox [0 0 640 360] /Resources << /Font << /F1 3 0 R >> >> /Contents ${5 + i * 2} 0 R >>`);
    add(`<< /Length ${content.length} >>\nstream\n${content}\nendstream`);
  });
  let out = '%PDF-1.4\n'; const offs = [];
  objs.forEach((o, i) => { offs.push(out.length); out += `${i + 1} 0 obj\n${o}\nendobj\n`; });
  const x = out.length;
  out += `xref\n0 ${objs.length + 1}\n0000000000 65535 f \n` + offs.map((o) => String(o).padStart(10, '0') + ' 00000 n \n').join('');
  out += `trailer\n<< /Size ${objs.length + 1} /Root 1 0 R >>\nstartxref\n${x}\n%%EOF\n`;
  return Buffer.from(out, 'latin1');
}
const pdfPath = join(SCRATCH, 'harness-deck.pdf');
writeFileSync(pdfPath, makePDF(['Slide one', 'Slide two', 'Slide three']));

// ---- the Mac host
const events = [];
const host = spawn(HARNESS, [], { stdio: ['pipe', 'pipe', 'inherit'] });
let buf = '';
host.stdout.on('data', (d) => {
  buf += d; let i;
  while ((i = buf.indexOf('\n')) >= 0) { const line = buf.slice(0, i); buf = buf.slice(i + 1); if (line.startsWith('EVT ')) { events.push({ at: Date.now(), line: line.slice(4) }); if (process.env.VERBOSE) console.log('  mac:', line.slice(4)); } }
});
const tell = (cmd) => host.stdin.write(cmd + '\n');
const seen = (re, from = 0) => events.slice(from).find((e) => re.test(e.line));
async function waitMac(re, ms = 20000, from = 0) {
  const t = Date.now() + ms;
  while (Date.now() < t) { const e = seen(re, from); if (e) return e; await sleep(100); }
  return null;
}
const mark = () => events.length;
const movedOf = (pics) => pics.reduce((n, e) => n + Number(/moved=(\d+)/.exec(e.line)?.[1] || 0), 0);

// ---- headless Chrome over CDP
const profile = join(SCRATCH, 'chrome-profile'); rmSync(profile, { recursive: true, force: true });
const chrome = spawn(CHROME, ['--headless=new', `--remote-debugging-port=${PORT}`, `--user-data-dir=${profile}`, '--no-first-run', '--no-default-browser-check',
  '--use-fake-ui-for-media-stream', '--window-size=1280,800', '--disable-gpu', 'about:blank'], { stdio: 'ignore' });
let ws, nextId = 1; const pending = new Map(); const consoleLog = [];
function cdp(method, params = {}, sessionId) {
  return new Promise((res, rej) => { const id = nextId++; pending.set(id, { res, rej }); ws.send(JSON.stringify({ id, method, params, sessionId })); });
}
async function connectChrome() {
  for (let i = 0; i < 100; i++) {
    try { const v = await (await fetch(`http://127.0.0.1:${PORT}/json/version`)).json(); ws = new WebSocket(v.webSocketDebuggerUrl); break; } catch { await sleep(200); }
  }
  await new Promise((r, j) => { ws.onopen = r; ws.onerror = j; });
  ws.onmessage = (m) => {
    const d = JSON.parse(m.data);
    if (d.id && pending.has(d.id)) { const p = pending.get(d.id); pending.delete(d.id); d.error ? p.rej(new Error(d.error.message)) : p.res(d.result); }
    else if (d.method === 'Runtime.consoleAPICalled') consoleLog.push(d.params.args.map((a) => a.value ?? a.description).join(' '));
    else if (d.method === 'Runtime.exceptionThrown') consoleLog.push('EXC ' + (d.params.exceptionDetails.exception?.description || d.params.exceptionDetails.text));
  };
}
let sid;
const js = async (expr) => {
  const r = await cdp('Runtime.evaluate', { expression: expr, awaitPromise: true, returnByValue: true }, sid);
  if (r.exceptionDetails) throw new Error(r.exceptionDetails.exception?.description || r.exceptionDetails.text);
  return r.result.value;
};
async function until(expr, ms = 15000) {
  const t = Date.now() + ms;
  while (Date.now() < t) { try { const v = await js(expr); if (v) return v; } catch {} await sleep(150); }
  return null;
}

const INIT = `
  // Record every RTCPeerConnection and its data channels so the driver can read their state.
  (() => {
    const Real = window.RTCPeerConnection; window.__pcs = [];
    window.RTCPeerConnection = function (...a) { const pc = new Real(...a); pc.__ch = []; const mk = pc.createDataChannel.bind(pc); pc.createDataChannel = (...b) => { const c = mk(...b); pc.__ch.push(c); if (b[0] === 'control') { const send = c.send.bind(c); window.__sent = window.__sent || []; c.send = (d) => { window.__sent.push(d); return send(d); }; } return c; }; window.__pcs.push(pc); return pc; };
    window.RTCPeerConnection.prototype = Real.prototype; window.RTCPeerConnection.getSupportedCapabilities = Real.getSupportedCapabilities;
    window.__opened = []; window.open = (...a) => { window.__opened.push(a); return null; };
    // A fake "share this tab": an animated canvas, so no screen is ever captured.
    navigator.mediaDevices.getDisplayMedia = async () => {
      const c = document.createElement('canvas'); c.width = 1280; c.height = 720; const x = c.getContext('2d'); let n = 0;
      const draw = () => { x.fillStyle = 'hsl(' + (n * 7 % 360) + ' 80% 45%)'; x.fillRect(0, 0, 1280, 720); x.fillStyle = '#fff'; x.font = '90px sans-serif'; x.fillText('harness frame ' + n++, 80, 380); };
      draw(); setInterval(draw, 33); return c.captureStream(30);
    };
  })();`;

async function typeCodeAndJoin(code) {
  await js(`(() => { const i = document.getElementById('pcode'); i.value = ${JSON.stringify(code)}; i.dispatchEvent(new Event('input', {bubbles:true})); document.getElementById('codeForm').requestSubmit(); })()`);
}
const CH = `(() => { const pc = window.__pcs[window.__pcs.length - 1]; return pc ? pc.__ch.map(c => c.label + ':' + c.readyState).join(',') : ''; })()`;
const channelsOpen = () => js(CH);

let exitCode = 0;
try {
  const first = await waitMac(/^code [A-Z0-9]{4,12}$/, 30000);
  check('Mac host got a presenter code from POST /api/stage/session', first, first?.line);
  if (!first) throw new Error('no presenter code');
  let code = first.line.split(' ')[1];

  await connectChrome();
  const { targetId } = await cdp('Target.createTarget', { url: 'about:blank' });
  sid = (await cdp('Target.attachToTarget', { targetId, flatten: true })).sessionId;
  await cdp('Runtime.enable', {}, sid); await cdp('Page.enable', {}, sid); await cdp('DOM.enable', {}, sid);
  await cdp('Page.addScriptToEvaluateOnNewDocument', { source: INIT }, sid);
  await cdp('Page.navigate', { url: PAGE }, sid);
  check('presenter page loaded', await until(`document.readyState === 'complete' && !!document.getElementById('pcode')`, 20000));
  await sleep(800);

  // ---- join + connect
  let m = mark();
  await typeCodeAndJoin(code);
  const joined = await waitMac(/WebRTC\): presenter joined/, 45000, m);
  check('Mac saw `joined` from the service stream (SSE)', joined);
  if (!joined) {
    console.log('  screens:', await js(`[...document.querySelectorAll('section.screen')].filter(s=>!s.hidden).map(s=>s.id).join()+' | '+document.getElementById('knockHead').textContent`)); console.log('  page codeMsg:', await js(`document.getElementById('codeMsg').textContent`), '| conn:', await js(`document.getElementById('chipText').textContent`));
    console.log('  console:', consoleLog.slice(-10).join(' // '));
    console.log('  in-page join:', await js(`fetch('https://greenroom-50047860247.development.catalystappsail.in/api/stage/join',{method:'POST',headers:{'Content-Type':'text/plain;charset=UTF-8'},body:JSON.stringify({presenterCode:'${code}'})}).then(async r=>r.status+' '+await r.text()).catch(e=>'ERR '+e)`));
    console.log('  pcs:', await js(`window.__pcs.length`), 'ice:', await js(`window.__pcs.map(p=>p.iceConnectionState+'/'+p.signalingState).join(',')`));
    throw new Error('stop: no join');
  }
  check('video track attached from the first offer (before any share)', await waitMac(/presenter video track attached/, 20000, m));
  check('ICE connects (Mac link = connected)', await waitMac(/^link connected/, 30000, m));
  check('page shows Connected (header chip, then Choose what to present)', await until(`/Connected/.test(document.getElementById('chipText').textContent)`, 15000) && await until(`!document.getElementById('start').hidden`, 10000), await js(`document.getElementById('chipText').textContent`));
  const ch = await until(`(() => { const s = ${CH}; return /control:open/.test(s) && /upload:open/.test(s) && /slides:open/.test(s) ? s : '' })()`, 10000)
    || await channelsOpen();
  check('three data channels open (control, upload, slides)', /control:open/.test(ch) && /upload:open/.test(ch) && /slides:open/.test(ch), ch);

  // ---- PDF upload -> loaded -> slide PNG
  m = mark();
  const { root } = await cdp('DOM.getDocument', {}, sid);
  const { nodeId } = await cdp('DOM.querySelector', { nodeId: root.nodeId, selector: '#file' }, sid);
  await cdp('DOM.setFileInputFiles', { files: [pdfPath], nodeId }, sid);
  check('Mac saved and loaded the uploaded PDF', await waitMac(/presenter upload done \(pdf\)/, 30000, m));
  check('page shows slide 1 of 3 (`loaded` count)', await until(`document.getElementById('count').textContent.trim() === '1 / 3'`, 20000), await js(`document.getElementById('count').textContent`));
  check('slide PNG came back over `slides` and decoded', await until(`(() => { const i = document.getElementById('slide'); return i.src && i.complete && i.naturalWidth > 100 })()`, 20000),
    await js(`(() => { const i = document.getElementById('slide'); return i.naturalWidth + 'x' + i.naturalHeight })()`));
  check('Mac feed shows the deck', seen(/^feed slides\(current: 1, count: 3\)/, m));
  // next slide with an arrow key
  await cdp('Input.dispatchKeyEvent', { type: 'keyDown', key: 'ArrowRight', code: 'ArrowRight', windowsVirtualKeyCode: 39 }, sid);
  await cdp('Input.dispatchKeyEvent', { type: 'keyUp', key: 'ArrowRight', code: 'ArrowRight', windowsVirtualKeyCode: 39 }, sid);
  check('goto: slide 2 requested, Mac feed follows', await waitMac(/^feed slides\(current: 2, count: 3\)/, 10000, m) && await until(`document.getElementById('count').textContent.trim() === '2 / 3'`, 10000));

  // ---- overlay card Mac -> page
  tell('overlay');
  check('overlay card from the Mac reached the page', await until(`(() => { const t = document.getElementById('ovTitle'); return /Harness card/.test(t.textContent) && !document.getElementById('ovCard').hidden })()`, 10000));
  tell('clearoverlay');

  // ---- reconnect keeps the deck: close the page's control channel; no second upload
  const uploadsBefore = events.filter((e) => /presenter upload starts/.test(e.line)).length;
  m = mark();
  await js(`window.__pcs[window.__pcs.length - 1].__ch[0].close()`);
  check('reconnect: Mac gets a fresh `joined` and connects again', await waitMac(/^link connected/, 30000, m));
  check('reconnect: Mac re-sent `deck`, slide still shown, no second upload', await until(`document.getElementById('count').textContent.trim() === '2 / 3'`, 15000)
    && events.filter((e) => /presenter upload starts/.test(e.line)).length === uploadsBefore);
  await sleep(6000);   // the page waits 4 s for a deck, then probes a slide; a re-upload would show up as a second `upload starts`
  check('reconnect: page did not fall back to re-uploading the PDF', events.filter((e) => /presenter upload starts/.test(e.line)).length === uploadsBefore);
  check('reconnect: slide pictures still flow after reconnect', await js(`(() => { const i = document.getElementById('slide'); return i.complete && i.naturalWidth > 100 })()`));

  // ---- Stop = {"type":"stop"} on control first, capture ended, back to Choose; the link stays; Start resumes at the same slide
  m = mark();
  await js(`window.__sent.length = 0; document.getElementById('stopBtn').click()`);
  const sentStop = await until(`window.__sent.some((d) => /"type":"stop"/.test(d))`, 5000);
  check('Stop: `{"type":"stop"}` sent on the control channel', sentStop, await js(`window.__sent.join(' ')`));
  check('Stop: page is back at Choose what to present, deck remembered', await until(`!document.getElementById('start').hidden && !document.getElementById('resume').hidden && /slide 2 of 3/.test(document.getElementById('resumeDetail').textContent)`, 5000), await js(`document.getElementById('resumeDetail').textContent`));
  await sleep(1500);
  check('Stop: the WebRTC link was kept (no bye, no new join)', !seen(/presenter left/, m) && !seen(/presenter joined/, m));
  await js(`window.__sent.length = 0; document.getElementById('resumeBtn').click()`);
  check('Start: hello then goto at the same slide (index 1)', await until(`(() => { const a = window.__sent.map((d) => d.replace(/\\s/g, '')); const h = a.findIndex((d) => /"type":"hello".*"mode":"pdf"/.test(d)); const g = a.findIndex((d) => /"type":"goto","slide":1\\b/.test(d)); return h >= 0 && g > h; })()`, 5000), await js(`window.__sent.join(' ')`));
  check('Start: slide counter shows 2 / 3 again', await until(`document.getElementById('count').textContent.trim() === '2 / 3'`, 8000));
  for (let n = 2; n <= 3; n++) {
    await js(`window.__sent.length = 0; document.getElementById('stopBtn').click()`);
    const okStop = await until(`window.__sent.some((d) => /"type":"stop"/.test(d)) && !document.getElementById('start').hidden`, 5000);
    await js(`document.getElementById('resumeBtn').click()`);
    check(`Stop then Start works again (round ${n})`, okStop && await until(`!document.getElementById('deck').hidden && document.getElementById('count').textContent.trim() === '2 / 3'`, 8000));
  }
  await js(`document.getElementById('stopBtn').click()`);
  await until(`!document.getElementById('start').hidden`, 5000);
  await js(`document.getElementById('resumeDrop').click()`);

  // ---- stream mode: link -> fake tab share -> frames reach the Mac
  m = mark();
  await js(`(() => { const i = document.getElementById('link'); i.value = 'https://example.com/'; document.getElementById('linkForm').requestSubmit(); })()`);
  check('page offers "Start presenting" after the (fake) share', await until(`!document.getElementById('startGate').hidden`, 15000));
  const frames0 = events.filter((e) => /^picture/.test(e.line)).length;
  await js(`document.getElementById('startBtn').click()`);
  check('stream: Mac received hello and went to streaming', await waitMac(/^feed streaming/, 30000, m));
  await sleep(6000);
  const pics = events.slice(m).filter((e) => /^picture/.test(e.line));
  const moved = pics.reduce((n, e) => n + Number(/moved=(\d+)/.exec(e.line)?.[1] || 0), 0);
  check('stream: video frames arrive at the Mac (picture sequence keeps moving)', moved > 20, `${moved} picture updates, last ${pics.at(-1)?.line}`);
  check('stream: frame size is the shared tab (1280x720)', pics.some((e) => /size=1280x720/.test(e.line)), pics.at(-1)?.line);

  // ---- Stop in stream mode: capture track ends, then a private deck from its own tab streams the same way
  await js(`window.__tracks = []; true`);
  await js(`window.__sent.length = 0; document.getElementById('stopBtn').click()`);
  check('Stop (stream): stop sent, back at Choose, link kept', await until(`window.__sent.some((d) => /"type":"stop"/.test(d)) && !document.getElementById('start').hidden`, 5000)
    && !seen(/presenter left/, m));
  m = mark();
  await js(`(() => { document.getElementById('link').value = 'https://docs.google.com/presentation/d/AbC123/edit'; document.getElementById('privateBtn').click(); })()`);
  check('private deck: "Present it from its own tab" screen', await until(`!document.getElementById('tab').hidden`, 5000));
  await js(`document.getElementById('tabOpen').click()`);
  check('private deck: opens the deck in a normal new tab (noopener)', await js(`window.__opened.length === 1 && window.__opened[0][1] === '_blank' && /noopener/.test(window.__opened[0][2]) && /docs.google.com/.test(window.__opened[0][0])`));
  await js(`document.getElementById('tabShare').click()`);
  await until(`window.__sent.some((d) => /"mode":"stream"/.test(d))`, 10000);
  await sleep(4000);
  const tabPics = events.slice(m).filter((e) => /^picture/.test(e.line));
  check('private deck: Share that tab streams like a link (hello stream sent, frames reach the Mac)', await js(`window.__sent.some((d) => /"mode":"stream"/.test(d))`) && movedOf(tabPics) > 5 && (await js(`!document.getElementById('live').hidden`)), `${movedOf(tabPics)} frames`);
  await js(`window.__sent.length = 0; document.getElementById('liveStop').click()`);
  check('private deck: Stop sends stop and returns to Choose', await until(`window.__sent.some((d) => /"type":"stop"/.test(d)) && !document.getElementById('start').hidden`, 5000));
  m = mark();
  await js(`document.getElementById('resumeBtn').click()`);
  await until(`window.__sent.some((d) => /"mode":"stream"/.test(d))`, 10000);
  await sleep(3000);
  check('private deck: Present it again streams again', movedOf(events.slice(m).filter((e) => /^picture/.test(e.line))) > 5 && await until(`!document.getElementById('live').hidden`, 5000));
  await js(`document.getElementById('liveStop').click()`);

  // ---- the service forgets the stage room (re-created by another client): S12 keeps ONE code per Mac, so the Mac
  // re-creates the stage room under the same code and the presenter can come back with it.
  m = mark();
  tell('rotate');
  check('page was told bye (room replaced) and went back to the code screen', await until(`!document.getElementById('codeScreen').hidden`, 20000));
  await sleep(5000);
  const latest = events.filter((e) => /^code (?!none)/.test(e.line)).at(-1)?.line.split(' ')[1];
  check('the code stays the same after the room is re-created (S12.1)', latest === code, `${code} -> ${latest}`);
  m = mark();
  await typeCodeAndJoin(code);
  const again = await waitMac(/^link connected/, 45000, m);
  check('same code works again: knock, allow, connect', again, code);
  if (!again) {
    console.log('  mac after rotate:', events.slice(m).map((e) => e.line).slice(-25).join(' // '));
    console.log('  page:', await js(`[...document.querySelectorAll('section.screen')].filter(s=>!s.hidden).map(s=>s.id).join() + ' | ' + document.getElementById('chipText').textContent + ' | ' + document.getElementById('connectLine').textContent + ' | ' + document.getElementById('codeMsg').textContent`));
  }
} catch (e) {
  console.log('DRIVER ERROR', e.stack || e); exitCode = 1;
} finally {
  tell('quit'); await sleep(2500);
  const closed = events.find((e) => /did quit closed-session/.test(e.line));
  check('test questions session closed afterwards', closed, closed?.line);
  try { chrome.kill('SIGKILL'); } catch {}
  try { host.kill('SIGKILL'); } catch {}
  rmSync(profile, { recursive: true, force: true });
  if (process.env.VERBOSE) console.log('--- page console ---\n' + consoleLog.slice(-30).join('\n'));
  const failed = results.filter((r) => !r.ok);
  console.log(`\n${results.length - failed.length}/${results.length} checks passed`);
  process.exit(failed.length || exitCode ? 1 : 0);
}
