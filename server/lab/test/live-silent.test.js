'use strict';
// A laptop that is not heard from while a session is on, and an order to record it never confirms; and calls from Lab's pages that get no answer.
const test = require('node:test');
const assert = require('node:assert/strict');
const { studio, here, must } = require('./helpers-live');
const { browser, CHROME } = require('./helpers-browser');
const R = require('../web/live/live-rules');
const L = require('../web/lab-rules');

const SEC = 1000;

async function started() {
  const s = await studio();
  s.id = must(await s.start('ada')).session;
  await s.beat();
  return s;
}
const record = (s, on = true) => s.do('ada', 'record', { laptops: [s.ids[0]], on });
// Time passes with Ada's page asking and the laptop silent.
const silent = (s, ms) => s.pass(ms, ['ada'], false);

test('not heard for 30 seconds is not connected', async () => {
  const s = await started();
  try {
    await silent(s, 29 * SEC);
    assert.equal((await s.laptop()).connected, true);
    await silent(s, 2 * SEC);
    const l = await s.laptop();
    assert.equal(l.connected, false);
    assert.ok(l.lostAt > 0);
    assert.equal((await record(s)).body.code, 'offline');
  } finally { await s.w.close(); }
});

test('an order the laptop never confirms is withdrawn: it does not start when it comes back', async () => {
  const s = await started();
  try {
    must(await record(s));
    assert.equal((await s.laptop()).rec.asked, s.w.clock.now);
    await silent(s, 59 * SEC);
    assert.equal((await s.laptop()).rec.state, 'starting');
    await silent(s, 2 * SEC);
    assert.deepEqual([(await s.laptop()).rec.state, (await s.laptop()).rec.problem], ['off', 'no_answer']);
    s.w.tick(3600 * SEC);
    const a = await s.agent(0);
    assert.ok(a.session === null || a.session.record === false);
  } finally { await s.w.close(); }
});

test('cancelling an order nothing answered is done at once, and nothing of it stays', async () => {
  const s = await started();
  try {
    must(await record(s));
    await silent(s, 25 * SEC);
    must(await record(s, false));
    assert.deepEqual([(await s.laptop()).rec.state, (await s.laptop()).rec.problem], ['off', '']);
    assert.equal((await s.agent(0)).session.record, false);
    must(await s.do('ada', 'end'));
    assert.deepEqual(must(await s.get('ada')).ended.takes, []);
  } finally { await s.w.close(); }
});

test('the words: since when, what to check, no answer, and nothing recorded', () => {
  const at = new Date(2027, 0, 2, 12, 11).getTime();
  const lap = (more) => ({ laptop: 'a', name: 'Lab-01', tester: 'Tester 1', connected: true, lostAt: 0, finishing: '', rec: { state: 'off', take: 0, since: 0 }, ...more });
  assert.equal(R.lost(lap({ lostAt: at })), 'Lab-01 has not been heard since 12:11\u00a0PM');
  const starting = lap({ rec: { state: 'starting', take: 1, since: 0, asked: at } });
  assert.equal(R.recordButton(starting, at + 19000).words, 'Starting…');
  assert.deepEqual([R.recordButton(starting, at + 20000).words, R.recordButton(starting, at + 20000).on], ['Cancel recording', false]);
  assert.equal(R.notRecording(starting), 'Not recording: Lab-01 has not answered');
  const snap = { you: { email: 'a@example.com' }, crew: [], laptops: [starting] };
  assert.deepEqual(R.endWords(snap), ['Nothing was recorded on Lab-01: it has not begun to record.']);
  const away = lap({ connected: false, lostAt: at, rec: { state: 'on', take: 1, since: at - 60000 } });
  assert.deepEqual(R.endWords({ ...snap, laptops: [away] }), ['Lab-01 has not been heard since 12:11\u00a0PM. Its recording stops and is saved when it is back.']);
  assert.match(L.why({ status: 0, body: { sent: false } }), /Nothing was changed/);
  assert.match(L.why({ status: 0, body: { sent: true } }), /not known whether/);
});

test('in the page: a dialog with no answer comes back, and End can be pressed again; a silent laptop is said and offers no Record', { skip: !CHROME && 'no Chrome here', timeout: 120000 }, async (t) => {
  const s = await studio();
  const { w } = s;
  const b = await browser();
  t.after(async () => { await b.close(); await w.close(); });
  w.clock.now = Date.now();
  await s.beat();
  s.id = must(await s.start('ada')).session;
  await s.beat();
  const ada = await b.page({ who: 'ada' });
  await ada.goto(w.base + '/live/?id=' + s.id);
  await ada.until('document.body.innerText.includes("End session")');
  // A network that never answers an end, until it is put right.
  await ada.eval('window.GreenroomSignin.LIMIT = 1500');
  await ada.stall('/end');
  await ada.click('End session');
  await ada.click('End session', 'dialog');
  await ada.until('(document.querySelector("dialog[open] .msg") || {}).textContent.includes("not known whether")', 15000);
  assert.equal(await ada.has('End session', 'dialog'), true);
  await ada.stall('');
  await ada.click('End session', 'dialog');
  await ada.until('document.body.innerText.includes("Session ended")');
  assert.equal(await ada.eval('!!document.querySelector("dialog[open]")'), false);

  w.clock.now = Date.now();
  await s.beat();
  s.id = must(await s.start('ada')).session;
  await s.beat();
  w.clock.now += 40 * SEC;
  await ada.goto(w.base + '/live/?id=' + s.id);
  await ada.until('document.body.innerText.includes("has not been heard since")');
  assert.match(await ada.text(), /Check that it is awake and has internet\./);
  assert.equal(await ada.has('Record Lab-01'), false);
});
