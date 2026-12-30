'use strict';
// The crew action and snapshot contract (cohost-contract-fixtures.json), server and browser side. The Mac runs the same file in
// Tests/CoHostContractTests.swift: a change to an action on one side only fails one of the two.
const test = require('node:test');
const assert = require('node:assert');
const fs = require('node:fs');
const path = require('node:path');
const C = require('../appsail/cohost-rules.js');
const LV = require('../appsail/live-rules.js');
const R = require('../../short-link/site/cohost/rules.js');
const FIX = require('./cohost-contract-fixtures.json');

const page = (name) => fs.readFileSync(path.join(__dirname, '../../short-link/site/cohost', name), 'utf8');
const validate = (type, args) => C.validateAction(R.makeAction(type, args, 1, 'i1'));

test('every action type has a fixture, and every fixture is a real action', () => {
  assert.deepStrictEqual(FIX.actions.map((a) => a.type).sort(), [...C.ACTION_TYPES].sort());
  assert.deepStrictEqual(FIX.serverActions.map((a) => a.type).sort(), [...C.SERVER_ACTIONS].sort());
  assert.deepStrictEqual(Object.keys(C.ACTION_CAP).sort(), [...C.ACTION_TYPES, ...C.SERVER_ACTIONS].sort());
  for (const a of FIX.actions) assert.ok(a.valid.length && (a.invalid.length || a.valid.every((v) => !Object.keys(v.args).length)), 'invalid cases for ' + a.type);
});

test('valid arguments are cleaned as the Mac is told; invalid ones are refused', () => {
  for (const a of FIX.actions) {
    for (const v of a.valid) assert.deepStrictEqual(validate(a.type, v.args).action, { id: 'i1', rev: 1, type: a.type, ...(v.clean || v.args) }, a.type + ' ' + JSON.stringify(v.args));
    for (const bad of a.invalid) assert.deepStrictEqual(validate(a.type, bad), { ok: false, error: 'bad arguments' }, a.type + ' ' + JSON.stringify(bad));
  }
  for (const a of FIX.serverActions) assert.strictEqual(validate(a.type, a.args).ok, false, a.type + ' is server-made only');
  for (const x of FIX.refused) assert.deepStrictEqual(validate(x.type, {}), { ok: false, error: x.server }, x.type);
});

test('the capability each action needs', () => {
  for (const a of [...FIX.actions, ...FIX.serverActions]) {
    assert.strictEqual(C.ACTION_CAP[a.type], a.cap, a.type);
    for (const role of ['host', 'operator', 'moderator']) assert.strictEqual(C.actionAllowed(role, a.type), C.can(role, a.cap), role + ' ' + a.type);
  }
});

test('every action the web console sends has a fixture', () => {
  const src = page('cohost.js') + '\n' + page('rules.js');
  const sent = new Set();
  for (const re of [/\bact(?::| =) ?"(\w+)"/g, /data-act="(\w+)"/g, /\b(?:Sw|Srow)\([^\n]*?"((?:set|toggle)\w+)"/g]) {
    for (const m of src.matchAll(re)) sent.add(m[1]);
  }
  for (const m of src.matchAll(/\bsend\(([^{\n]*?), (?:\w+ \? )?\{/g)) for (const q of m[1].matchAll(/(?:^|[?:] )"(\w+)"/g)) sent.add(q[1]);
  for (const m of src.matchAll(/askConfirmType:[^\n]*\? "(\w+)"/g)) sent.add(m[1]);
  for (const must of ['record', 'stopRecording', 'removePresenter', 'pickLayout', 'pickSlide', 'pickMic', 'setProjector', 'clip']) assert.ok(sent.has(must), 'the scan no longer finds ' + must);
  // The outbox's verdicts are also written `{ act: ... }` in rules.js; they are never sent.
  const covered = new Set([...FIX.actions.map((a) => a.type), 'drop', 'keep', 'gated']);
  assert.deepStrictEqual([...sent].filter((t) => !covered.has(t)), []);
});

test('the page and the server read the Mac\u2019s snapshot', () => {
  for (const { name, state, web } of FIX.states) {
    const c = R.controls(state, true);
    assert.deepStrictEqual({
      mode: c.mode, recordWords: R.recordWords(state).text, askConfirmType: c.askConfirmType, removePresenterEnabled: c.removePresenterEnabled,
      usePresentationEnabled: c.usePresentationEnabled, clipAvailable: R.clipState(state).available, takeSeconds: C.takeSeconds(state, 0, 0),
      onAirName: LV.onAirName(state), sectionPresenters: R.sectionPresenters(state),
    }, web, name);
  }
});

test('the page reads no snapshot field the Mac does not send', () => {
  // Not snapshot fields: the page's own `st` objects (an action's life, the hold button). `hostName` is only ever sent by the demo (the page and
  // server fall back to "Host"); `notes` is the fallback for a Mac from before the crew records.
  const other = ['at', 'ms', 'via', 'phase', 'hostName', 'notes', 'questionsAnytime', 'questionsOff', 'room', 'roomShown'];   // the last four: only from a room's Mac
  const keys = new Set(Object.keys(FIX.states[0].state));
  const read = [...(page('cohost.js') + page('rules.js')).matchAll(/\b(?:st|state)\.([a-zA-Z_]\w*)/g)].map((m) => m[1]);
  assert.deepStrictEqual([...new Set(read)].filter((k) => !keys.has(k) && !other.includes(k)), []);
});
