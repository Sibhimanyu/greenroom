'use strict';
// A Rooms room's join card and shown question on the laptop that has the audience screen (day 29): the Mac says `cards`
// and the presenter page draws them over the screen it shows, leaving the everyday question and join words alone.
const test = require('node:test');
const assert = require('node:assert');
const { page, WAY_IN } = require('./presenter-world');
const { element } = require('./page-harness');

const JOIN = { address: 'greenroom.test/ask', code: '483920', qr: '' };
const ASKED = { text: 'How is the group project marked?', name: 'Priya' };

async function inRoom(more) {
  const p = await page(5, Object.assign({ realOverlay: true }, more));
  for (const op of WAY_IN) await p.run(op);
  const c = p.w.peer().channels.control, sent = [];
  const plain = c.send;
  c.send = (m) => { try { sent.push(JSON.parse(m)); } catch (_) {} return plain && plain.call(c, m); };
  const say = async (m) => { c.onmessage({ data: JSON.stringify(m) }); await p.w.advance(1000); };
  const up = (id) => !p.el(id).hidden;
  const stage = () => p.el('stage');
  return { p, say, up, sent, stage, cards: (question, join, ground) => say({ type: 'cards', question, join, ground: ground || '#F5F2EC' }) };
}

test('the page draws the cards the Mac says, in the room\u2019s look, and takes them down', async () => {
  const r = await inRoom();
  await r.cards(null, JOIN);
  assert.deepStrictEqual([r.up('ovJoin'), r.up('ovQuestion'), r.up('ovScrim')], [true, false, true]);
  assert.strictEqual(r.stage().getAttribute('data-look'), 'rooms');
  await r.cards(ASKED, JOIN);
  assert.deepStrictEqual([r.up('ovJoin'), r.up('ovQuestion')], [true, true]);
  assert.strictEqual(r.p.el('qName').textContent, 'Priya asks');
  assert.strictEqual(r.p.el('ovScrim').style.opacity, '0', 'a question never dims the picture');
  assert.ok(r.stage().hasAttribute('data-ground'), 'the layout\u2019s ground behind the moved-down picture');
  assert.match(r.p.el('ovJoin').style.left, /^calc\(var\(--area\) \/ 2 \+ 21 \* var\(--w\)\)$/, 'the join card moves to the right');
  await r.cards({ text: 'Nameless?', name: '' }, null);
  assert.strictEqual(r.p.el('qName').textContent, 'Someone asks');
  assert.strictEqual(r.up('ovJoin'), false);
  await r.cards({ text: 'From the team', name: '', noName: '1' }, null);
  assert.strictEqual(r.p.el('qName').textContent, '', 'no asker: no name line');
  await r.cards({ text: 'And theirs?', name: 'Priya' }, null);
  assert.strictEqual(r.p.el('qName').textContent, 'Priya asks');
  await r.cards(null, null);
  assert.deepStrictEqual([r.up('ovJoin'), r.up('ovQuestion'), r.up('ovScrim'), r.stage().hasAttribute('data-ground')], [false, false, false, false]);
});

test('a room shows nothing until the Mac says `cards`: its everyday question and join words never draw', async () => {
  const r = await inRoom();
  const everyday = async () => {
    await r.say({ type: 'overlay', kind: 'question', card: ASKED });
    await r.say({ type: 'overlay', kind: 'join', card: JOIN });
    assert.deepStrictEqual([r.up('ovQuestion'), r.up('ovJoin'), r.up('ovScrim')], [false, false, false]);
  };
  await everyday();   // an older Mac, or a reload before the first `cards`
  await r.cards(ASKED, null);
  await r.cards(null, null);
  await everyday();
});

test('a room\u2019s font that arrives after the question was measured wraps its lines again', async () => {
  const fonts = Object.assign(element('fonts'), { load: async () => {} });
  const r = await inRoom({ fonts });
  // Where a word sits: two words to a line in the fallback font, all four on one in the room's own.
  let perLine = 2;
  const make = r.p.document.createElement;
  r.p.document.createElement = (t) => {
    const e = make(t);
    Object.defineProperty(e, 'offsetTop', { get: () => Math.floor(['one', 'two', 'three', 'four'].indexOf(e.textContent) / perLine) * 20 });
    return e;
  };
  const box = r.p.el('qText').querySelector('.qwords');
  await r.cards({ text: 'one two three four', name: 'Priya' }, null);
  const lines = () => box.children.filter((c) => c.className === 'qln').map((c) => c.textContent);
  assert.deepStrictEqual(lines(), ['one two', 'three four']);
  box.children.length = 0;
  perLine = 4;
  fonts.fire('loadingdone');
  assert.deepStrictEqual(lines(), ['one two three four']);
});

test('odd words are no card', async () => {
  const r = await inRoom();
  await r.cards({ text: 7 }, { code: '' }, 'red; }');
  assert.deepStrictEqual([r.up('ovJoin'), r.up('ovQuestion')], [false, false]);
});

test('the page tells the Mac it draws cards', async () => {
  const r = await inRoom();
  await r.say({ type: 'caps', mode: 'share', projector: false, seq: 200, room: { shown: true }, big: { want: true, ask: 1 } });
  const big = r.sent.filter((m) => m.type === 'big').pop();
  assert.strictEqual(big && big.cards, true);
});

// The cards on this laptop's audience screen must not go back to the Mac in the shared picture, to get a second set there.
test('with the audience screen on this laptop, sharing that screen is refused', async () => {
  const { ready } = require('./audience-screen-world');
  const g = await ready({ granted: true });
  const track = g.p.w.track;
  g.p.w.track = (kind, label) => {
    const t = track(kind, label);
    if (kind === 'video') t.getSettings = () => ({ displaySurface: 'monitor', width: 1920, height: 1080 });
    return t;
  };
  g.p.el('stepBtn').click();
  await g.wait(1000);
  g.p.el('stepBtn').click();   // Share screen again
  await g.p.run('wait');
  await g.wait(1000);
  assert.deepStrictEqual(g.p.w.live().filter((t) => t.kind === 'video'), [], 'the picked screen is stopped');
  assert.strictEqual(g.p.el('error').textContent, require('../../short-link/site/present/rules').BIG_SCREEN_PICKED_NOTE);
});
