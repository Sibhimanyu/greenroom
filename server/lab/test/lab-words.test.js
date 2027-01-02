// docs/specs/lab-words.md is the one table both apps follow; the website's words must be the ones in it.
'use strict';
const test = require('node:test');
const assert = require('node:assert');
const fs = require('fs');
const path = require('path');
const L = require('../web/lab-rules.js');

const NAME = 'Lab-01';
const SAYS = {
  asleep: () => L.asleep(NAME) + '.',
  locked: () => L.locked(NAME),
  screen_off: () => L.screenOff(NAME),
  on_battery: () => L.ON_BATTERY,
  waking: () => L.waking(NAME, 'trying'),
  wake_failed: () => L.waking(NAME, 'failed'),
  windows_reach: () => L.WINDOWS_REACH,
};
const doc = path.join(__dirname, '../../../docs/specs/lab-words.md');
const rows = () => fs.readFileSync(doc, 'utf8').split('\n').map((l) => /^\| ([a-z_]+) \| (.*) \|$/.exec(l)).filter((m) => m && m[1] !== 'key');

test('every row of the table is what the website says', () => {
  const found = rows();
  assert.deepEqual(found.map((m) => m[1]).sort(), Object.keys(SAYS).sort());
  for (const [, key, words] of found) assert.equal(SAYS[key](), words.replaceAll('{name}', NAME), key);
});

test('an online laptop says only what is wrong with it', () => {
  assert.deepEqual(L.reachLines({ name: NAME }), []);
  assert.deepEqual(L.reachLines({ name: NAME, locked: true, onBattery: true }), [L.locked(NAME), L.ON_BATTERY]);
});

test('the laptop page offers what can work, and says what Windows cannot', () => {
  const page = (laptop) => L.laptopPage({ laptop: { name: NAME, online: true, care: true, ...laptop }, requests: [] }, 1000);
  assert.deepEqual([page({ screenOff: true, os: 'macOS 15' }).wakeScreen, page({ screenOff: true, os: 'Windows 11' }).wakeScreen], [true, false]);
  assert.equal(page({ os: 'Windows 11' }).windows, L.WINDOWS_REACH);
  assert.deepEqual([page({ online: false, canWake: true }).tryWake, page({ online: false }).tryWake, page({ online: false, canWake: true, waking: 'trying' }).tryWake], [true, false, false]);
  assert.equal(page({ stayOnline: false }).stayOnline, false);
  assert.equal(page({}).stayOnline, null);
});
