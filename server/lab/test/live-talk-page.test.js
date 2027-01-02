'use strict';
// CR50: Talk asks the microphone and the server at the same time, sends nothing when refused, and keeps the microphone ready a short
// while. A stand-in microphone: a tone, never a real one.
const test = require('node:test');
const assert = require('node:assert/strict');
const { studio } = require('./helpers-live');
const { browser, laptops, sleep, CHROME } = require('./helpers-browser');

test('talk starts both at once, nothing is sent when refused, and the next press asks for no new microphone', { skip: !CHROME && 'no Chrome here', timeout: 180000 }, async (t) => {
  const s = await studio();
  const b = await browser();
  await s.begin();
  const fakes = await laptops(b, s);
  t.after(async () => { await fakes.stop(); await b.close(); await s.w.close(); });
  const ada = await b.page({ who: 'ada' });
  await ada.goto(s.w.base + '/live/?id=' + s.id);
  await ada.until('!!document.querySelector(".lv-talk:not(:disabled)")', 40000);
  // The stand-in answers only when told to; the calls to /talk are counted, and can be refused.
  await ada.eval(`(() => {
    window.__mic = { asked: 0, calls: [], give: null, refuse: false };
    navigator.mediaDevices.getUserMedia = () => new Promise((done) => {
      window.__mic.asked++;
      window.__mic.give = () => { const a = new AudioContext(), out = a.createMediaStreamDestination(); a.createOscillator().connect(out); window.__mic.track = out.stream.getAudioTracks()[0]; done(out.stream); };
    });
    const real = window.fetch;
    window.fetch = (url, o) => {
      if (String(url).endsWith('/talk')) {
        window.__mic.calls.push(JSON.parse(o.body).on);
        if (window.__mic.refuse) return Promise.resolve(new Response(JSON.stringify({ error: 'Somebody else is talking.' }), { status: 409 }));
      }
      return real(url, o);
    };
  })()`);
  const key = (type) => ada.eval(`document.querySelector('.lv-talk').dispatchEvent(new KeyboardEvent('${type}', { key: ' ', bubbles: true }))`);
  const said = async () => (await fakes.got()).filter((x) => x.msg.type.startsWith('talk.')).map((x) => x.msg.type);

  await key('keydown');
  await ada.until('window.__mic.calls.length === 1');
  assert.equal(await ada.eval('window.__mic.asked'), 1, 'the server was asked while the microphone had not answered');
  assert.deepEqual(await said(), []);
  await ada.eval('window.__mic.give()');
  for (const end = Date.now() + 10000; (await said()).length < 1 && Date.now() < end;) await sleep(100);
  await key('keyup');
  await sleep(500);
  assert.deepEqual(await said(), ['talk.on', 'talk.off']);
  assert.equal(await ada.eval('window.__mic.track.readyState'), 'live', 'kept ready');

  await key('keydown');
  await sleep(800);
  await key('keyup');
  await sleep(500);
  assert.equal(await ada.eval('window.__mic.asked'), 1);
  assert.deepEqual(await said(), ['talk.on', 'talk.off', 'talk.on', 'talk.off']);

  await ada.eval('window.__mic.refuse = true');
  await key('keydown');
  await ada.until('document.body.innerText.includes("Somebody else is talking.")');
  await key('keyup');
  await sleep(500);
  assert.equal((await said()).length, 4, 'nothing was sent');
  assert.equal(await ada.eval('window.__mic.track.readyState'), 'ended');

  await ada.click('More');
  await ada.eval('[...document.querySelectorAll(".lv-more [role=menuitem]")].find((x) => x.innerText.startsWith("Connection details")).click()');
  await ada.until('!!document.querySelector("dialog.lb dl")');
  assert.match(await ada.text(), /Sound buffer[\s\S]*Round trip/);
});
