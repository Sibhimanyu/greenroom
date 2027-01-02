'use strict';
// CR50: a press sends talk.on and the voice to the laptop while the server is asked; a refusal takes both back. The microphone is
// kept ready a short while. A stand-in microphone: a tone, never a real one.
const test = require('node:test');
const assert = require('node:assert/strict');
const { studio } = require('./helpers-live');
const { browser, laptops, sleep, CHROME } = require('./helpers-browser');

test('talk goes to the laptop from the press, is taken back when refused, and the next press asks for no new microphone', { skip: !CHROME && 'no Chrome here', timeout: 180000 }, async (t) => {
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
    window.__mic = { asked: 0, calls: [], voices: [], give: null, answer: null, refuse: false };
    const replace = RTCRtpSender.prototype.replaceTrack;
    RTCRtpSender.prototype.replaceTrack = function (t) { window.__mic.voices.push(t ? t.readyState : 'none'); return replace.call(this, t); };
    navigator.mediaDevices.getUserMedia = () => new Promise((done) => {
      window.__mic.asked++;
      window.__mic.give = () => { const a = new AudioContext(), out = a.createMediaStreamDestination(); a.createOscillator().connect(out); window.__mic.track = out.stream.getAudioTracks()[0]; done(out.stream); };
    });
    const real = window.fetch;
    window.fetch = (url, o) => {
      if (String(url).endsWith('/talk')) {
        window.__mic.calls.push(JSON.parse(o.body).on);
        if (window.__mic.refuse) return new Promise((done) => { window.__mic.answer = () => done(new Response(JSON.stringify({ error: 'Somebody else is talking.' }), { status: 409 })); });
        if (window.__mic.calls.length === 1) return new Promise((done) => { window.__mic.answer = () => done(real(url, o)); });
      }
      return real(url, o);
    };
  })()`);
  const key = (type) => ada.eval(`document.querySelector('.lv-talk').dispatchEvent(new KeyboardEvent('${type}', { key: ' ', bubbles: true }))`);
  const said = async () => (await fakes.got()).filter((x) => x.msg.type.startsWith('talk.')).map((x) => x.msg.type);

  await key('keydown');
  await ada.until('window.__mic.calls.length === 1');
  assert.equal(await ada.eval('window.__mic.asked'), 1, 'the server was asked while the microphone had not answered');
  for (const end = Date.now() + 10000; (await said()).length < 1 && Date.now() < end;) await sleep(100);
  assert.deepEqual(await said(), ['talk.on'], 'the laptop was told at the press');
  await ada.eval('window.__mic.give()');
  await ada.until('window.__mic.voices.includes("live")');
  await ada.eval('window.__mic.answer()');   // only now does the server say yes: the voice was already on its way
  await sleep(300);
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
  for (const end = Date.now() + 10000; (await said()).length < 5 && Date.now() < end;) await sleep(100);
  assert.equal((await said())[4], 'talk.on', 'sent before the server refused');
  await ada.eval('window.__mic.voices.length = 0; window.__mic.answer()');
  await ada.until('document.body.innerText.includes("Somebody else is talking.")');
  await key('keyup');
  await sleep(500);
  assert.deepEqual((await said()).slice(4), ['talk.on', 'talk.off']);
  assert.equal(await ada.eval('window.__mic.voices.at(-1)'), 'none', 'the voice is taken off');
  assert.equal(await ada.eval('window.__mic.track.readyState'), 'ended');

  await ada.eval('document.querySelector(".lv-segs [data-k=\\"seglaptop\\"]").click()');
  await ada.click('Details and permissions');
  await ada.click('Connection details', 'dialog');
  await ada.until('!!document.querySelector("dialog.lb dl")');
  assert.match(await ada.text(), /Sound buffer[\s\S]*Round trip/);
});
