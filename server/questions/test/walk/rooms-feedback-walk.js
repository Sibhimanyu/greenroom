'use strict';
// Feedback and questions from end to end in headless Chrome: the REAL service (fake Data Store), the real pages (control, ask,
// recording) and a made-up Mac that does what the Mac does: takes the web's commands, records, and sends the question list.
//   node test/walk/rooms-feedback-walk.js     (WALK_SHOTS=<folder> keeps pictures)
const http = require('node:http'), path = require('node:path');
const { start, wait } = require('./chrome');
const { makeFakeDatastore } = require('../fake-datastore');
const { makeTables } = require('../../appsail/tables');
const { makeStore } = require('../../appsail/store');
const { makeApp } = require('../../appsail/server-app');
const { makeAuth } = require('../../appsail/auth');
const { serveStatic } = require('../../appsail/static');

const SITE = path.join(__dirname, '../../../short-link/site');
const shots = process.env.WALK_SHOTS ? path.resolve(process.env.WALK_SHOTS) : '';
const IDS = { 'ada@example.com': ['1001', 'Ada'], 'asha@example.com': ['2001', 'Asha Rao'], 'di@example.com': ['2004', 'Di Moss'], 'vi@example.com': ['2009', 'Vi Sen'] };
const as = (email) => `document.cookie = 'who=${email}; path=/';`;
const LONG = 'Could you please explain, once more and slowly, how the numbers on the third slide were put together, and whether they include the people who joined late? '.repeat(2).slice(0, 280);
const OTHER = 'क्या आप आख़िरी स्लाइड फिर से दिखा सकते हैं? 最後のスライドをもう一度 🙏';
const failures = [];
let checked = 0;
const check = (ok, what) => { checked += 1; if (!ok) failures.push(what); return ok; };

(async () => {
  const fake = makeFakeDatastore({});
  const store = makeStore(makeTables({ zcql: fake.zcql, ds: fake.ds, warn: () => {} }));
  let app;
  const lookup = async (req) => {
    const e = req.headers['x-test-user'] || decodeURIComponent((/(?:^|; )who=([^;]+)/.exec(req.headers.cookie || '') || [])[1] || '');
    return IDS[e] ? { user_id: IDS[e][0], email_id: e, first_name: IDS[e][1] } : null;
  };
  const auth = makeAuth({ lookup, libFor: (req) => app.libFor(req) });
  app = makeApp({ storeFor: () => store, auth, env: { MAIL_FROM: '' }, roomsOptions: { holdMs: 50, stepMs: 20 } });
  const server = http.createServer((req, res) => {
    const url = new URL(req.url, 'http://x');
    if (url.pathname.startsWith('/api/')) return app.handler(req, res);
    return serveStatic(req, res, url, SITE);
  });
  await new Promise((r) => server.listen(0, '127.0.0.1', r));
  const base = 'http://127.0.0.1:' + server.address().port;
  const raw = async (method, p, { headers = {}, body } = {}) => {
    const r = await fetch(base + p, { method, headers: { 'content-type': 'application/json', ...headers }, body: body && JSON.stringify(body) });
    return { status: r.status, body: await r.json().catch(() => ({})) };
  };
  const call = async (method, p, o) => {
    const r = await raw(method, p, o);
    if (r.status >= 300) throw new Error(method + ' ' + p + ' ' + r.status + ' ' + JSON.stringify(r.body));
    return r.body;
  };

  // ---- the made-up Mac
  const dc = (await call('POST', '/api/account/link', { body: { name: 'A Mac' } })).deviceCode;
  await call('POST', `/api/account/link/${dc}/approve`, { headers: { 'x-test-user': 'ada@example.com', 'x-greenroom': '1' }, body: {} });
  const mac = { authorization: 'Bearer ' + (await call('GET', `/api/account/link/${dc}`)).token, 'x-greenroom-version': '9.0.0' };
  const room = 'walk-feedback-00000001';
  let seq = 0, rev = 0, session = '', code = '', aud = '', host = null, after = 0, online = true, busy = false, cid = 0;
  const done = new Set();
  const is = { questions: false, rec: 'off', take: 0, list: [] };
  const helpers = (o) => call('POST', '/api/rooms/helpers', { headers: mac, body: { room, ...o } });
  const snapshot = () => ({
    room: true, sessionName: 'Design weekly', hostName: 'Ada', recording: is.rec !== 'off', paused: is.rec === 'paused', everyoneSees: true,
    questionsAnytime: true, ...(is.questions ? {} : { questionsOff: true }), questionsLink: 'http://127.0.0.1/ask/#' + aud, can: ['door', 'chat', 'questions', 'muteEveryone'],
    questions: is.questions ? is.list : [], cameras: [], microphones: [], presenter: {}, slideCards: [], door: [], people: [], chat: [],
  });
  const tick = async () => {
    if (!online || !host || busy) return;
    busy = true;
    try {
      const got = await call('GET', `/api/cohost/${code}/host/actions?after=${after}`, { headers: host });
      after = got.last || after;
      for (const e of got.events || []) {
        if (e.type !== 'action') continue;
        const a = e.data;
        if (done.has(a.id)) continue;   // as the Mac does: a command is taken once
        done.add(a.id);
        if (a.type === 'setQuestions') { is.questions = a.on; await call('POST', `/api/questions/session/${aud}/open`, { headers: host, body: { anytime: true, questions: a.on } }); }
        await call('POST', `/api/cohost/${code}/ack`, { headers: host, body: { id: a.id, ok: true } });
      }
      is.list = (await call('GET', `/api/questions/session/${aud}/questions`, { headers: host })).questions
        .map((q) => ({ id: String(q.id), text: q.text, name: q.name, votes: q.votes, status: q.status, created: String(q.created) }))
        .sort((a, b) => b.created - a.created).slice(0, 100);   // as the Mac does (CoHostRules.maxQuestions)
      await call('POST', `/api/cohost/${code}/state`, { headers: host, body: { rev: ++rev, state: snapshot() } });
      await call('POST', `/api/cohost/${code}/ping`, { headers: host, body: {} });
    } catch (e) { failures.push('the made-up Mac: ' + e.message); online = false; }
    busy = false;
  };
  const here = () => call('POST', '/api/rooms/here', { headers: mac, body: { room, seq: ++seq, name: 'Design weekly', since: 1, recording: is.rec, recordingMs: 0, people: 3, session } });
  const record = async (kind, state) => {
    is.rec = state;
    if (kind === 'rec.start') is.take += 1;
    await call('POST', `/api/cohost/${code}/event`, { headers: host, body: { kind, cid: 'm' + ++cid, take_no: is.take, ...(kind === 'rec.start' ? {} : { take_ms: 20000 }) } });
  };
  const connect = async () => {
    const made = await call('POST', '/api/questions/session', { body: { title: 'Design weekly', teamCode: true } });
    aud = made.code; code = made.teamCode; host = { ...mac, 'x-host-key': made.hostKey };
    session = String((await call('POST', '/api/library/sessions', { headers: host, body: { code: aud, title: 'Design weekly', started: Date.now() - 1000 } })).id);
    await call('POST', `/api/cohost/${code}/open`, { headers: host, body: {} });
    await call('POST', `/api/questions/session/${aud}/open`, { headers: host, body: { anytime: true, questions: false } });
    await call('POST', `/api/questions/session/${aud}/settings`, { headers: host, body: { everyoneSees: true } });
  };
  await here();
  await connect();
  await here();
  const beat = setInterval(tick, 500);
  const slow = setInterval(() => { if (online) here().catch(() => {}); }, 5000);
  const helperCode = (await helpers()).code;
  const letIn = async (email, role) => {
    const post = (body) => call('POST', '/api/rooms/helper/' + helperCode, { headers: { 'x-test-user': email, 'x-greenroom': '1' }, body });
    await post({ ask: true });
    const a = (await helpers()).asks.find((x) => x.email === email);
    await helpers({ answer: { person: a.person, ask: a.ask, role } });
  };

  const browser = await start(() => null);
  const text = (p) => p.ev('document.body.innerText');
  const until = async (p, code_, what) => { checked += 1; if (await p.until(code_, 14)) return true; failures.push(p.name + ': ' + what + '\n    ' + JSON.stringify(String(await text(p)).replace(/\s+/g, ' ').slice(0, 400))); return false; };
  const need = (p, re, what) => until(p, `${re}.test(document.body.innerText)`, what);
  const gone = (p, re, what) => until(p, `!${re}.test(document.body.innerText)`, what);
  const shot = async (p, name) => {
    check(await p.ev('document.documentElement.scrollWidth <= innerWidth'), p.name + ': sideways scroll at ' + name);
    if (shots) await p.shot(path.join(shots, name + '.png'));
  };
  const press = (p, words, within = 'body') => p.ev(`(() => { const b = [...document.querySelectorAll('${within} button')].filter((x) => x.getClientRects().length && !x.disabled).find((x) => x.textContent.trim().replace(/\\d+$/, '') === ${JSON.stringify(words)}); if (b) b.click(); return !!b; })()`);
  const tap = async (p, words, within) => { checked += 1; for (let i = 0; i < 100; i++) { if (await press(p, words, within)) return true; await wait(80); } failures.push(p.name + ': no press "' + words + '"'); return false; };
  // A panel is opened from the dock by its name; on a phone the dock is the tab row (a Moderator arrives on Chat).
  const tab = (p, name) => p.ev(`(() => { const b = [...document.querySelectorAll('.tabs button')].find((x) => x.textContent.replace(/\\d+$/, '') === '${name}'); if (!b) return false; if (b.getAttribute('aria-pressed') !== 'true') b.click(); return true; })()`);
  const panel = async (p, name) => { await until(p, `!!document.querySelector('.tabs button')`, 'the tabs'); checked += 1; if (!(await tab(p, name))) failures.push(p.name + ': no tab ' + name); };
  const onBox = (p, q, words) => p.until(`(() => { const box = [...document.querySelectorAll('.q, .box')].find((x) => x.textContent.includes(${JSON.stringify(q)})); const b = box && [...box.querySelectorAll('button')].find((x) => x.textContent === ${JSON.stringify(words)} && !x.disabled); if (b) b.click(); return !!b; })()`, 10).then((ok) => check(ok, p.name + ': no "' + words + '" on ' + q.slice(0, 30)));
  const write = (p, selector, words) => p.ev(`(() => { const i = document.querySelector(${JSON.stringify(selector)}); i.value = ${JSON.stringify(words)}; i.dispatchEvent(new Event('input')); const send = i.parentNode.querySelector('.grc-send'); if (send) send.click(); else i.dispatchEvent(new KeyboardEvent('keydown', { key: 'Enter', bubbles: true })); })(), true`);
  const badge = (p) => p.ev(`(([...document.querySelectorAll('.tabs button')].find((b) => /Feedback/.test(b.textContent)) || document.body).querySelector('em') || {}).textContent || ''`);
  const rows = (s) => fake.data.Question.filter((q) => q.status === s);

  const PHONE = { w: 390, h: 844, mobile: true }, LAPTOP = { w: 1440, h: 900 };
  try {
    await letIn('di@example.com', 'moderator');
    await letIn('asha@example.com', 'operator');
    const mod = await browser.open('moderator', base + '/rooms/control/#helper=' + helperCode, { ...PHONE, init: as('di@example.com') });
    const op = await browser.open('operator', base + '/rooms/control/#helper=' + helperCode, { ...PHONE, init: as('asha@example.com') });

    // ---- before anything: both are there and say where they stand
    for (const p of [mod, op]) {
      await panel(p, 'Questions');
      await need(p, '/Questions are off\\./', 'off is said');
      await panel(p, 'Feedback');
      await need(p, '/The recording hasn’t started yet\\.[\\s\\S]*kept at its moment/', 'before a recording');
      check(!(await p.ev('!!document.querySelector("[data-key=note]")')), p.name + ': a box before the recording');
    }
    await shot(mod, 'feedback-before-phone');

    // ---- questions: on, asked, voted, shown, answered, hidden
    await panel(mod, 'Questions');
    await shot(mod, 'questions-off-phone');
    check(!(await press(mod, 'Turn on questions')), 'a Moderator has no press to turn questions on');
    await panel(op, 'Questions');
    await until(op, `(() => { const s = document.querySelector('[data-key=questions]'); if (s && s.getAttribute('aria-checked') === 'false') s.click(); return !!s; })()`, 'the Questions switch');
    await need(mod, '/Nothing asked yet\\./', 'turned on');
    const asker = await browser.open('audience named', base + '/ask/#' + aud, { ...PHONE, init: "localStorage.setItem('gr.name', 'Mira');" });
    const quiet = await browser.open('audience unnamed', base + '/ask/#' + aud, PHONE);
    const askOn = async (p, q) => {
      await until(p, `!!document.querySelector('#ask-form') && !document.querySelector('#ask-form').hidden`, 'the ask box');
      await p.ev(`(() => { const t = document.getElementById('text'); t.value = ${JSON.stringify(q)}; t.dispatchEvent(new Event('input')); document.getElementById('send').click(); })(), true`);
      await until(p, `document.getElementById('text').value === ''`, 'sent: ' + q.slice(0, 20));
    };
    await askOn(asker, 'Can you show the last slide again?');
    await askOn(quiet, OTHER);
    await askOn(asker, LONG);
    await shot(asker, 'ask-phone');
    for (const p of [mod, op]) { if (p === op) await panel(op, 'Questions'); await need(p, '/last slide again[\\s\\S]*/', 'the question reaches the helper'); await need(p, '/Mira/', 'with who asked'); await need(p, '/最後のスライド/', 'in any language'); }
    await until(quiet, `[...document.querySelectorAll('#list li, li')].some((li) => li.textContent.includes('last slide') && li.querySelector('button.vote'))`, 'a list to vote on');
    await quiet.ev(`[...document.querySelectorAll('li')].find((li) => li.textContent.includes('last slide')).querySelector('button.vote').click(), true`);
    await need(mod, '/Mira · 1 vote/', 'the vote');
    await shot(mod, 'questions-new-phone');

    // two helpers press Show at once, on two questions
    await Promise.all([onBox(mod, 'last slide', 'Show'), onBox(op, '最後のスライド', 'Show')]);
    await wait(2500);
    check(rows('shown').length === 1, 'exactly one is on screen after two Shows at once: ' + rows('shown').length);
    const up = (rows('shown')[0] || {}).text || '';
    await until(mod, `[...document.querySelectorAll('.q.onair')].length === 1`, 'the moderator sees what is up');
    await until(op, `[...document.querySelectorAll('.q.onair')].length === 1`, 'the operator sees what is up');
    await shot(op, 'questions-shown-phone');
    await onBox(mod, up.slice(0, 12), 'Take off');
    await until(mod, `!document.querySelector('.q.onair')`, 'taken off');
    await onBox(mod, 'last slide', 'Answered');
    await until(op, `![...document.querySelectorAll('.q')].some((x) => x.textContent.includes('last slide'))`, 'answered leaves the list');
    await onBox(mod, 'the third slide', 'Hide');
    await tap(mod, 'Hide', '.dialog');
    await until(op, `![...document.querySelectorAll('.q')].some((x) => x.textContent.includes('third slide'))`, 'hidden leaves the list');

    // the Mac goes away for a moment: what is asked meanwhile arrives when it is back
    online = false;
    await askOn(asker, 'Asked while the Mac was away?');
    await wait(1500); online = true;
    await need(op, '/Asked while the Mac was away/', 'it arrives when the Mac is back');

    // 200 questions
    for (let i = 0; i < 200; i++) await store.insertQuestion({ session_code: aud, text: 'Question number ' + (i + 1), name: '', votes: 0, status: 'new', device_id: 'many-' + i, created: Date.now(), kept: false });
    const another = await call('POST', `/api/questions/session/${aud}/question`, { body: { text: 'And one more', name: 'Omar', deviceId: 'omar-device-000001' } });
    check(!!another.id, 'asking still works with many');
    await until(mod, `document.querySelectorAll('.q').length > 90 && document.querySelectorAll('.q').length <= 101`, '200 asked: the newest hundred, as the Mac sends them');
    check(await mod.ev('document.documentElement.scrollWidth <= innerWidth'), 'sideways scroll with 200');
    fake.data.Question = fake.data.Question.filter((q) => !/^Question number/.test(q.text));

    // ---- recording: the box comes by itself; lines arrive live, counted, edited, deleted
    await panel(mod, 'Feedback');
    await record('rec.start', 'on');
    await until(mod, '!!document.querySelector("[data-key=note]")', 'the box comes by itself');
    await askOn(asker, 'Asked while recording?');
    await panel(op, 'Feedback');
    await panel(op, 'Questions');   // away again
    await write(mod, '[data-key=note]', 'Good example of the new flow here.');
    await need(mod, '/Good example of the new flow[\\s\\S]*You, at 0:\\d\\d/', 'who and when');
    await until(op, `[...document.querySelectorAll('.tabs button')].some((b) => /Feedback/.test(b.textContent) && b.querySelector('em'))`, 'counted on the tab while away');
    check((await badge(op)) === '1', 'the count is 1: ' + (await badge(op)));
    await shot(op, 'feedback-count-phone');
    await panel(op, 'Feedback');
    await need(op, '/Good example of the new flow/', 'the line, live');
    check((await badge(op)) === '', 'read, so no count');
    check(!(await op.ev('[...document.querySelectorAll(".box.note button")].length')), 'another helper cannot edit or delete it');
    await write(op, '[data-key=note]', 'Speak a little slower. ' + OTHER);
    await need(mod, '/Speak a little slower/', 'and the other way');
    await tap(mod, 'Edit', '.box.note');
    await until(mod, '!!document.querySelector(".noterow.edit input")', 'edits where it stands');
    await shot(mod, 'feedback-edit-phone');
    await write(mod, '.noterow.edit input', 'Great example of the new flow.');
    await need(op, '/Great example of the new flow/', 'the edit arrives');
    await write(mod, '[data-key=note]', 'A line to delete');
    await need(op, '/A line to delete/', 'arrived');
    await onBox(mod, 'A line to delete', 'Delete');
    await need(mod, '/Delete this feedback\\?/', 'asked first');
    await shot(mod, 'feedback-delete-phone');
    await tap(mod, 'Cancel', '.dialog');
    await need(mod, '/A line to delete/', 'Cancel keeps it');
    await onBox(mod, 'A line to delete', 'Delete');
    await tap(mod, 'Delete', '.dialog');
    await gone(op, '/A line to delete/', 'deleted for everyone');

    await record('rec.pause', 'paused');
    await wait(900);
    await write(mod, '[data-key=note]', 'Written while paused.');
    await need(op, '/Written while paused\\./', 'paused: kept');
    await record('rec.resume', 'on');

    // the owner, on the web, may delete anybody's line
    const owner = await browser.open('owner', base + '/rooms/control/#r=' + session, { ...LAPTOP, init: as('ada@example.com') });
    await panel(owner, 'Feedback');
    await onBox(owner, 'Speak a little slower', 'Delete');
    await tap(owner, 'Delete', '.dialog');
    await gone(mod, '/Speak a little slower/', 'the owner deleted it');
    await shot(owner, 'feedback-owner-laptop');
    await owner.close();

    await record('rec.stop', 'off');
    await need(mod, '/The recording has stopped\\./', 'stopped');
    await need(mod, '/Great example of the new flow/', 'the lines stay readable');
    await until(mod, '!document.querySelector("[data-key=note]")', 'the box goes');
    await shot(mod, 'feedback-stopped-phone');
    {
    // ---- watching back on the web: who sees Feedback
    await call('POST', `/api/library/sessions/${session}/share`, { headers: { 'x-test-user': 'ada@example.com', 'x-greenroom': '1' }, body: { email: 'vi@example.com', role: 'view' } });
    for (const [size, tag] of [[LAPTOP, 'laptop'], [PHONE, 'phone']]) {
      const o = await browser.open('recording one-owner ' + tag, base + '/rooms/recording/?id=' + session, { ...size, init: as('ada@example.com') });
      await need(o, '/Feedback[\\s\\S]*Great example of the new flow/', 'the Feedback list');
      check(await o.ev('!!document.querySelector(".said-card.notes")'), o.name + ': not the rooms page');
      await need(o, '/Mira/', 'questions with the asker');
      checked += 1; if (await o.ev('/\\bNotes\\b|A line to delete|Speak a little slower/.test(document.body.innerText)')) failures.push(o.name + ': "Notes", or a deleted line');
      await o.ev(`document.querySelector('.said-card.notes').scrollIntoView(), true`);
      await shot(o, 'recording-one-owner-' + tag);
      await o.close();
    }
    const v = await browser.open('sent to', base + '/rooms/recording/?id=' + session, { ...PHONE, init: as('vi@example.com') });
    await need(v, '/Design weekly/', 'the person it was sent to');
    await wait(1200);
    checked += 1; if (await v.ev('/Great example|Written while paused|Feedback\\n\\d/.test(document.body.innerText)')) failures.push('a person it was only sent to sees feedback');
    await v.close();

    }
    await record('rec.start', 'on');
    await until(mod, '!!document.querySelector("[data-key=note]")', 'a new recording brings the box back');
    await write(mod, '[data-key=note]', 'In the second recording.');
    await need(mod, '/In the second recording\\.[\\s\\S]*/', 'written in take 2');
    await record('rec.stop', 'off');

    {
    // ---- watching back on the web: who sees Feedback
    for (const [size, tag] of [[LAPTOP, 'laptop'], [PHONE, 'phone']]) {
      const o = await browser.open('recording two-owner ' + tag, base + '/rooms/recording/?id=' + session, { ...size, init: as('ada@example.com') });
      await need(o, '/Feedback[\\s\\S]*Great example of the new flow/', 'the Feedback list');
      await need(o, '/Mira/', 'questions with the asker');
      checked += 1; if (await o.ev('/\\bNotes\\b|A line to delete|Speak a little slower/.test(document.body.innerText)')) failures.push(o.name + ': "Notes", or a deleted line');
      await shot(o, 'recording-two-owner-' + tag);
      await o.close();
    }
    const v2 = await browser.open('sent to', base + '/rooms/recording/?id=' + session, { ...PHONE, init: as('vi@example.com') });
    await need(v2, '/Design weekly/', 'the person it was sent to');
    await wait(1200);
    checked += 1; if (await v2.ev('/Great example|Written while paused|Feedback\\n\\d/.test(document.body.innerText)')) failures.push('a person it was only sent to sees feedback');
    await v2.close();

    }
    // ---- off again
    const desk = await browser.open('moderator laptop', base + '/rooms/control/#helper=' + helperCode, { ...LAPTOP, init: as('di@example.com') });
    await need(desk, '/Design weekly[\\s\\S]*Questions/', 'on a laptop');
    await panel(desk, 'Questions');
    await shot(desk, 'moderator-laptop');
    await call('POST', `/api/questions/session/${aud}/open`, { headers: host, body: { anytime: true, questions: false } });
    is.questions = false;
    await need(desk, '/Questions are off\\./', 'off again');
    const late = await raw('POST', `/api/questions/session/${aud}/question`, { body: { text: 'Too late?', deviceId: 'late-device-0000001' } });
    check(late.status === 409, 'no asking while off: ' + late.status + ' ' + JSON.stringify(late.body) + ' mac ' + JSON.stringify([is.questions, online, busy, rev]));
    await desk.close();

    // ---- the room closed and opened again: an empty list, questions off
    online = false; await wait(1200);
    await call('POST', `/api/questions/session/${aud}/close`, { headers: host, body: { end: true } });
    await call('POST', `/api/cohost/${code}/end`, { headers: host, body: {} }).catch(() => {});
    await wait(800);
    is.questions = false; is.list = []; after = 0; rev = 0; is.take = 0;
    session = ''; await here(); await connect(); await here(); online = true; await wait(1500);
    await mod.ev('location.reload(), true'); await wait(500);
    await panel(mod, 'Questions');
    await need(mod, '/Questions are off\\./', 'a new room visit starts clean');
    await panel(mod, 'Feedback');
    await need(mod, '/The recording hasn’t started yet\\./', 'and so does feedback');
    checked += 1; if (await mod.ev('/Great example/.test(document.body.innerText)')) failures.push('last time’s feedback is still there');
  } catch (e) { failures.push(String((e && e.stack) || e)); } finally {
    clearInterval(beat); clearInterval(slow);
    failures.push(...browser.errors);
    await browser.stop();
    app.stop(); server.closeAllConnections(); server.close();
  }
  console.log(checked + ' checks, ' + failures.length + ' failed');
  failures.forEach((f) => console.log(' - ' + f));
  process.exit(failures.length ? 1 : 0);
})();
