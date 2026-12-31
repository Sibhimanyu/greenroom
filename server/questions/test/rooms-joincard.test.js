'use strict';
// "Show join card" on the helpers' page: offered to an Operator and a Moderator, on a phone and a laptop, only while the Mac
// says the card would show. The service lets a room's Moderator press it (rooms-helpers.test.js).
const test = require('node:test');
const assert = require('node:assert/strict');
const R = require('../../short-link/site/rooms/rules.js');

const state = (o) => Object.assign({ room: true, can: ['questions'], questions: [], questionsAnytime: true, questionsLink: 'https://greenroom.test/ask/#000000', showJoinCard: false }, o);
const view = (o, m) => R.view(Object.assign({ state: state(o), room: null, role: 'operator', own: false, mac: true, live: true, pending: {}, heard: [], notes: {}, narrow: true, panel: 'questions', now: 0 }, m));
const questions = (v) => (v.panel || v.cards.find((c) => c.id === 'questions'));
const PHONE = {}, LAPTOP = { narrow: false, open: ['questions'] };

test('an Operator and a Moderator have it beside Questions, on a phone and on a laptop', () => {
  for (const role of ['operator', 'moderator']) for (const size of [PHONE, LAPTOP]) {
    const join = questions(view({ joinCardCan: true }, Object.assign({ role }, size))).join;
    assert.deepEqual([join.label, join.type, join.args, join.disabled], ['Show join card', 'setJoinCard', { on: true }, false], role);
    const up = questions(view({ joinCardCan: true, showJoinCard: true, joinCardBy: 'Shown by Meera' }, Object.assign({ role }, size)));
    assert.deepEqual([up.join.label, up.join.args, up.joinBy], ['Hide join card', { on: false }, 'Shown by Meera']);
  }
});

test('not offered while the card would not show: no screen or no code, or an older Mac', () => {
  for (const o of [{ joinCardCan: false }, {}]) {
    assert.equal(questions(view(o)).join, null);
    assert.ok(!view(o, { panel: 'controls' }).panel.groups.some((g) => g.rows.some((x) => x.type === 'setJoinCard')));
  }
});

test('an Operator has it in Controls too, under In the room', () => {
  const rows = view({ joinCardCan: true }, { panel: 'controls' }).panel.groups.find((g) => g.head === 'In the room').rows;
  assert.deepEqual(rows.map((x) => x.type), ['setQuestions', 'setJoinCard']);
});

test('the Mac away: there, but not to be pressed', () => {
  assert.equal(questions(view({ joinCardCan: true }, { mac: false })).join.disabled, true);
});

test('a press on its way already says Hide, with nobody\u2019s name yet', () => {
  const p = questions(view({ joinCardCan: true, joinCardBy: 'Shown by Meera' }, { pending: { 1: { key: 'setJoinCard', type: 'setJoinCard', args: { on: true } } } }));
  assert.deepEqual([p.join.label, p.join.busy, p.joinBy], ['Hide join card', true, '']);
});
