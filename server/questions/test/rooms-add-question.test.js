// "Add a question" on the rooms control page (site/rooms/control-ask.js and the panel's rules): when the box is there, who
// is named, and that the words stay until the service says yes.
'use strict';
const test = require('node:test');
const assert = require('node:assert');
const fs = require('node:fs'), path = require('node:path');
const ROOMS = path.join(__dirname, '../../short-link/site/rooms');
const R = require(path.join(ROOMS, 'rules.js'));
require(path.join(ROOMS, 'rules-view.js'))(R);
const REC = require(path.join(ROOMS, 'recording-rules.js'));

const state = (over) => Object.assign({ room: true, roomShown: true, sessionName: 'Design weekly', questionsAnytime: true, questionsLink: 'x', can: ['questions'], questions: [
  { id: '1', text: 'a', name: 'Added by Ana · Moderator', votes: 0, status: 'new', created: '4', added: { id: 'c1', name: 'Ana', asker: '' } },
  { id: '2', text: 'b', name: 'Host', votes: 0, status: 'new', created: '3', added: { id: 'host', name: 'Ada', asker: '' } },
  { id: '3', text: 'c', name: 'Host', votes: 0, status: 'new', created: '2', added: { id: 'host', name: 'Ada', asker: 'Ravi' } },
  { id: '4', text: 'd', name: '', votes: 0, status: 'new', created: '1' }] }, over);
const panel = (role, over, more) => {
  const m = Object.assign({ state: state(over), room: null, roomAt: 0, role, own: false, owner: false, live: true, cohosts: [], myId: 'c1', pending: {}, heard: [], notes: {}, noteSeen: {}, messages: {}, seen: {}, talk: '', names: {}, open: ['questions'], now: Date.now() }, more);
  const v = R.view(m);
  return (v.cards || [v.panel]).find((p) => p && p.id === 'questions');
};

for (const role of ['operator', 'moderator']) {
  test(`the box is there for a ${role} only while questions are on and open`, () => {
    assert.ok(panel(role, {}).ask);
    assert.strictEqual(panel(role, { questionsOff: true }).ask, null);
    assert.strictEqual(panel(role, { questionsLink: undefined }).ask, null);
    assert.strictEqual(panel(role, { questionsAnytime: false, recording: false }).ask, null);
    assert.ok(panel(role, { questionsAnytime: false, recording: true }).ask);
  });
}

test('the team reads who added a question, and the typed name stands as any asker’s', () => {
  assert.deepStrictEqual(panel('moderator', {}).rows.map((q) => q.by), ['Added by you', 'Added by Ada', 'Ravi', 'No name']);
  assert.strictEqual(panel('operator', {}, { own: true, myId: 'o1' }).rows[1].by, 'Added by you');
});

test('the recording page names nobody for a team’s question with no name', () => {
  const data = { questions: [{ id: '1', text: 'a', name: '', team: true, take: 3 }, { id: '2', text: 'b', name: '', take: 4 }, { id: '3', text: 'c', name: 'Ravi', team: true, take: 5 }] };
  assert.deepStrictEqual(REC.lists(data)[0].items.map((x) => x.by), ['', 'Someone', 'Ravi']);
  assert.deepStrictEqual(REC.marks(data).map((x) => x.by), ['', 'Someone', 'Ravi']);
});

// The box with stand-in nodes: what is sent, what stays.
function box(answers) {
  const made = [], node = (tag, attrs, ...kids) => { const n = Object.assign({ tag, attrs: attrs || {}, kids, value: '', disabled: !!(attrs && attrs.disabled), classList: { add() {}, toggle() {} }, setAttribute() {}, getAttribute() { return null; }, addEventListener() {} }); made.push(n); return n; };
  let submit, typed;
  global.window = { GrComposer: { make: (o) => { submit = o.submit; typed = o.typed; o.field.oninput = () => {}; } } };
  delete require.cache[path.join(ROOMS, 'control-ask.js')];
  require(path.join(ROOMS, 'control-ask.js'));
  const sent = [];
  let n = 0;
  const ask = global.window.RoomsAskBox({ el: node, R, uid: () => 'c' + ++n, draw: () => {}, seat: () => 's', gone: () => false, net: { question: async (_, body) => { sent.push(body); return answers.shift(); } } });
  const draw = (off) => { made.length = 0; ask.foot({ ask: { off: !!off } }); return { field: made.find((x) => x.tag === 'textarea'), who: made.find((x) => x.tag === 'input'), fail: made.find((x) => x.attrs.class === 'askfail') }; };
  return { ask, draw, sent, type: (text, name) => { typed(text); if (name !== undefined) draw().who.oninput({ target: { value: name, closest: () => null } }); draw(); }, press: async () => { submit(); await new Promise((r) => setImmediate(r)); } };
}

test('a failure keeps the words and says one line; the same words again carry the same id; yes empties the box', async () => {
  const b = box([{ status: 0, body: {} }, { status: 201, body: {} }, { status: 409, body: { error: 'Questions are off.' } }]);
  b.draw();
  b.type('Where do the clips go?', 'Ravi');
  await b.press();
  let now = b.draw();
  assert.deepStrictEqual([now.field.value, now.who.value], ['Where do the clips go?', 'Ravi']);
  assert.strictEqual(now.fail.kids[0], 'Not added. Check your connection.');
  await b.press();
  assert.deepStrictEqual(b.sent[1], b.sent[0], 'a retry is the same question');
  now = b.draw();
  assert.deepStrictEqual([now.field.value, now.who.value, !!now.fail], ['', '', false]);
  b.type('Another', '');
  await b.press();
  assert.strictEqual(b.sent[2].cid === b.sent[0].cid, false);
  assert.strictEqual(b.sent[2].name, undefined, 'no name sends none');
  assert.strictEqual(b.draw().fail.kids[0], 'Not added. Questions are off.');
});

test('a double press adds one, and nothing is sent while the room is out of reach', async () => {
  let let_go;
  const b = box([new Promise((r) => { let_go = r; })]);
  b.draw(true); b.type('q');
  b.draw(true); await b.press();
  assert.strictEqual(b.sent.length, 0);
  b.draw(); await b.press(); await b.press();
  assert.strictEqual(b.sent.length, 1);
  let_go({ status: 201, body: {} });
});

test('both control pages load the box', () => {
  for (const page of ['control', 'helper']) assert.match(fs.readFileSync(path.join(ROOMS, page, 'index.html'), 'utf8'), /\/rooms\/control-ask\.js/);
});
