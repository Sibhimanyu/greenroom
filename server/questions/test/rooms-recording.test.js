'use strict';
// One recording on the web (site/rooms/recording*.js), and which addresses open it.
const test = require('node:test');
const assert = require('node:assert');
const fs = require('node:fs'), path = require('node:path');
const S = require('../appsail/static-rules');
const SM = require('../appsail/share-mail');
const SITE = path.join(__dirname, '../../short-link/site');
const V = require(path.join(SITE, 'rooms/recording-rules.js'));
const R = require(path.join(SITE, 'rooms/rules.js'));

const at = (address, front) => { const u = new URL(address, 'https://gr.test'); return S.resolve(u.pathname, front, u.search); };

test('every emailed link still opens: a sent recording shows the new page only with ROOMS_FRONT, the rest the older player', () => {
  const room = SM.sessionLink('https://gr.test', '42', true), everyday = SM.sessionLink('https://gr.test', '42');
  assert.equal(at(room, true).file, 'rooms/recording/index.html');
  assert.equal(at(room, false).file, 'app/session/index.html');
  assert.equal(at(everyday, true).file, 'app/session/index.html');
  assert.equal(at('/app/session/?id=42&room=12', true).file, 'app/session/index.html');
  assert.equal(at('/app/session/?room=1&id=42', true).file, 'rooms/recording/index.html');
  assert.ok(S.extraHeaders(at(room, true).file)['Content-Security-Policy']);
  assert.equal(V.sentLink('https://gr.test', '42'), room);
});

test('handing back to the older player never comes round again', () => {
  assert.equal(at(V.oldPlayer('42'), true).file, 'app/session/index.html');
  const d = (more) => Object.assign({ session: { state: 'ended' }, scope: { mode: 'whole' } }, more);
  assert.equal(V.handOff(d()), false);
  assert.equal(V.handOff(d({ takes: [{ no: 1 }] })), false);
  assert.equal(V.handOff(d({ scope: { mode: 'sections', sections: ['a'] } })), true);
  assert.equal(V.handOff(d({ takes: [{ no: 1 }, { no: 2 }] })), true);
  assert.equal(V.handOff(d({ session: { state: 'scheduled' } })), true);
});

test('recording cards open this page', () => {
  const [card] = R.recordings([{ id: '7', title: 'A', started: 1000, ended: 61000, hasPackage: true }], 70000);
  assert.equal(card.href, '/rooms/recording/?id=7');
});

test('what the big picture shows', () => {
  const s = (more) => Object.assign({ hasPackage: false }, more);
  assert.equal(V.stage(s(), 'https://y').kind, 'youtube');
  assert.equal(V.stage(s({ hasPackage: true, cloud: { ready: true, state: 'ready' } }), '').kind, 'cloud');
  assert.equal(V.stage(s({ hasPackage: true, cloud: { ready: true, state: 'uploading', percent: 4 } }), '').kind, 'cloud');   // the earlier copy plays on
  assert.deepEqual([V.stage(s({ cloud: { ready: false, state: 'uploading', percent: 41.6 } }), '').percent, V.stage(s({ cloud: { ready: false, state: 'pending' } }), '').words], [41, 'Waiting to upload']);
  assert.equal(V.stage(s({ cloud: { ready: false, state: 'failed' } }), '').kind, 'stuck');
  assert.equal(V.stage(s({ open: true }), '').kind, 'live');
  assert.equal(V.stage(s({ recorded: false }), '').kind, 'nothing');
  assert.equal(V.stage(s(), '').kind, 'none');
  assert.ok(V.again({ kind: 'uploading' }) && !V.again({ kind: 'stuck' }));
});

test('the team: only those without it, at most 20, with the Mac\u2019s words', () => {
  const mate = (email, role, more) => Object.assign({ email, name: 'N ' + email, role, has: false }, more);
  const list = V.team({ team: [mate('a@x.co', 'operator'), mate('b@x.co', 'moderator', { has: true }), mate('c@x.co', 'presenter'), mate('c@x.co', 'presenter'), mate('d@x.co', 'owner'), mate('', 'presenter'), mate('e@x.co', 'presenter', { name: '' })] }, [{ email: 'A@x.co' }]);
  assert.deepEqual(list.map((m) => [m.email, m.role, m.name]), [['c@x.co', 'Presenter', 'N c@x.co'], ['e@x.co', 'Presenter', 'e@x.co']]);
  assert.equal(V.team({ team: Array.from({ length: 30 }, (_, i) => mate(i + '@x.co', 'presenter')) }, []).length, 20);
  assert.deepEqual(V.team(null, []), []);
  const mac = fs.readFileSync(path.join(__dirname, '../../../App/UI/Rooms/Store/RoomSendTeamRules.swift'), 'utf8');
  for (const words of Object.values(V.TEAM)) assert.ok(mac.includes('"' + words + '"'), words);
  assert.deepEqual(V.suggest(list, ''), []);
  assert.deepEqual(V.suggest(list, 'c@').map((m) => m.email), ['c@x.co']);
});

test('what a send came to, and what was said under the video', () => {
  const name = (e) => e.split('@')[0];
  assert.deepEqual(V.sent([{ email: 'a@x', ok: true, delivery: { mail: 'sent_fallback' } }], name), { bad: false, words: 'Sent to a.' });
  assert.match(V.sent([{ email: 'a@x', ok: true, delivery: { mail: 'failed' } }], name).words, /no email went/);
  assert.match(V.sent([{ email: 'a@x', ok: true, delivery: { mail: 'sent' } }, { email: 'b@x', ok: false, error: 'No.' }], name).words, /^Added a\. No\./);
  assert.deepEqual(V.lists({ chat: [], questions: [{ text: 'Q', name: '', votes: 2, take: 65 }] }), [{ id: 'questions', title: 'Questions', items: [{ text: 'Q', by: 'Someone', at: 65, votes: 2 }] }]);
  assert.equal(V.hasMore({ session: { you: { role: 'view' } } }), false);
  assert.equal(V.hasMore({ session: { you: { role: 'owner' } } }), true);
});

test('never says the words the screens avoid', () => {
  for (const f of ['rooms/recording.js', 'rooms/recording-rules.js', 'rooms/recording/index.html', 'shared/player.js', 'shared/player.css']) {
    const shown = fs.readFileSync(path.join(SITE, f), 'utf8').replace(/\/\/.*$/gm, '');
    assert.ok(!/\b(zoom|class|studio)\b/i.test(shown.replace(/\bclass(:|=| *\+)/g, '').replace(/"class"|class="only"/g, '')), f);
  }
});

const P = require(path.join(SITE, 'shared/player.js'));

test('the player: times, marks joined when close, only kinds and seconds it knows', () => {
  assert.deepEqual([P.clock(0), P.clock(65.9), P.clock(3725), P.clock(-3)], ['0:00', '1:05', '1:02:05', '0:00']);
  const g = P.join([{ at: 40, kind: 'question' }, { at: 10, kind: 'chat' }, { at: 12, kind: 'chat' }, { at: 41, kind: 'chat' }, { at: 500, kind: 'chat' }, { at: 5, kind: 'wave' }], 90, 4);
  assert.deepEqual(g.map((x) => [x.at, x.kind, x.items.length]), [[10, 'chat', 2], [40, 'mixed', 2]]);
});

test('the player: the reactions graph from the service\u2019s ten-second counts', () => {
  const data = { step: 10, total: 19, steps: [{ takeNo: 1, take: 0, counts: { a: 2 } }, { takeNo: 1, take: 760, counts: { a: 9, b: 3 } }, { takeNo: 1, take: 770, counts: { b: 1 } }, { takeNo: 1, take: 9000, counts: { a: 5 } }] };
  const g = P.graph(data, 2900);
  assert.equal(g.heights.length, 120);
  assert.equal(g.total, 15, 'what lies past the end is not drawn or counted');
  assert.equal(P.sentence(g), '15 reactions. The most at 12:40.');
  assert.equal(Math.max(...g.heights), 1);
  // Close stretches add up, at the fullest one's time.
  assert.deepEqual(g.at(770), { at: 760, counts: { a: 9, b: 4 } });
  assert.equal(g.at(2000), null);
  assert.equal(P.graph(data, 90).heights.length, 60);
  for (const nothing of [null, { steps: [] }, { steps: [{ take: 0, counts: {} }] }]) assert.equal(P.graph(nothing, 90), null);
});

test('marks come from the chat and questions the answer holds, and no others', () => {
  const data = { chat: [{ from: 'Priya', text: 'Hi', take: 4 }, { from: 'Sam', text: 'No time' }], questions: [{ name: '', text: 'Why?', votes: 1, take: 9 }], notes: [{ by: 'Maya', text: 'Slower', take: 3 }] };
  assert.deepEqual(V.marks(data), [{ at: 4, kind: 'chat', by: 'Priya', words: 'Hi' }, { at: 9, kind: 'question', by: 'Someone', words: 'Why?' }]);
  assert.deepEqual(V.marks({}), []);
  assert.equal(V.sentYou('', ''), 'The host sent you this. It opens for the account you signed in with.');
});
