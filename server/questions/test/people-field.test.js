'use strict';
// docs/specs/people-picker.md P14 to P19: the pure rules of the web box (rows, keys, chips), and that every web email box uses it.
const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const P = require('../../short-link/site/shared/people-field-rules.js');

const SITE = path.join(__dirname, '..', '..', 'short-link', 'site');
const people = [{ email: 'meera@x.org', name: 'Meera Iyer', source: 'recent' }, { email: 'maya@x.org', name: 'Maya Chen', source: 'org' }];

test('P17 "Add <email>" is the first row for a full email nobody suggested', () => {
  const rows = P.rowsFor({ text: 'new.person@x.org', people, chips: [], org: 'ok' });
  assert.deepEqual(rows[0], { kind: 'add', email: 'new.person@x.org' });
  assert.equal(P.rowLabel(rows[0]), 'Add new.person@x.org');
  assert.equal(rows.length, 3);
});

test('P17 no "Add" row for a half-typed address, an empty box, a suggested address or a chip already there', () => {
  assert.equal(P.rowsFor({ text: 'new@x', people: [], chips: [], org: 'ok' }).length, 0);
  assert.ok(!P.rowsFor({ text: '', people: [], chips: [], org: 'ok' }).some((r) => r.kind === 'add'), 'an empty box has no Add row (only the hint, P22)');
  assert.deepEqual(P.rowsFor({ text: 'MEERA@x.org', people, chips: [], org: 'ok' }).map((r) => r.kind), ['person', 'person']);
  assert.equal(P.rowsFor({ text: 'a@x.org', people: [], chips: ['A@x.org'], org: 'ok' }).length, 0);
});

test('P14 a recent person carries the Recent tag, an org person does not; a name may be missing', () => {
  const rows = P.rowsFor({ text: '', people: people.concat([{ email: 'zed@x.org', name: '', source: 'org' }]), chips: [], org: 'ok' });
  assert.deepEqual(rows.map((r) => r.recent), [true, false, false]);
  assert.equal(P.rowLabel(rows[0]), 'Meera Iyer, meera@x.org, recent');
  assert.equal(P.rowLabel(rows[2]), 'zed@x.org');
});

test('P16 people already chosen are not offered again', () => {
  const rows = P.rowsFor({ text: '', people, chips: ['meera@x.org'], org: 'ok' });
  assert.deepEqual(rows.map((r) => r.email), ['maya@x.org']);
});

test('P18 the connect row is last, for needs_connect and needs_reconnect only, and says so in words', () => {
  for (const org of ['needs_connect', 'needs_reconnect']) {
    const rows = P.rowsFor({ text: '', people, chips: [], org });
    assert.equal(rows[rows.length - 1].kind, 'connect');
  }
  assert.equal(P.rowLabel({ kind: 'connect' }), 'Connect WorkDrive to search your organisation');
  assert.match(P.rowLabel({ kind: 'connect', reconnect: true }), /^Reconnect WorkDrive/);
  for (const org of ['ok', 'refused', 'unavailable', undefined]) assert.ok(!P.rowsFor({ text: '', people, chips: [], org }).some((r) => r.kind === 'connect'), String(org));
  assert.equal(P.rowsFor({ text: '', people: [], chips: [], org: 'needs_connect' }).length, 1, 'with nobody recent the box still says how to connect');
});

test('P15 arrow keys move and wrap; Down opens a closed list', () => {
  const s = (o) => ({ open: true, active: -1, count: 3, text: 'm', chips: 0, multi: false, ...o });
  assert.deepEqual(P.keyAction(s(), 'ArrowDown'), { type: 'move', active: 0 });
  assert.deepEqual(P.keyAction(s({ active: 2 }), 'ArrowDown'), { type: 'move', active: 0 });
  assert.deepEqual(P.keyAction(s({ active: 1 }), 'ArrowUp'), { type: 'move', active: 0 });
  assert.deepEqual(P.keyAction(s({ active: 0 }), 'ArrowUp'), { type: 'move', active: 2 });
  assert.deepEqual(P.keyAction(s({ active: -1 }), 'ArrowUp'), { type: 'move', active: 2 });
  assert.deepEqual(P.keyAction(s({ open: false }), 'ArrowDown'), { type: 'open', active: 0 });
  assert.deepEqual(P.keyAction(s({ open: false }), 'ArrowUp'), { type: 'open', active: 2 });
  assert.deepEqual(P.keyAction(s({ count: 0 }), 'ArrowDown'), { type: 'none' });
});

test('P15 Enter and Tab pick the highlighted row; with none highlighted they keep their normal job', () => {
  const s = (o) => ({ open: true, active: 1, count: 3, text: 'm', chips: 0, multi: false, ...o });
  assert.deepEqual(P.keyAction(s(), 'Enter'), { type: 'pick' });
  assert.deepEqual(P.keyAction(s(), 'Tab'), { type: 'pick' });
  assert.deepEqual(P.keyAction(s({ active: -1 }), 'Enter'), { type: 'none' }, 'Enter submits the form');
  assert.deepEqual(P.keyAction(s({ active: -1 }), 'Tab'), { type: 'none' }, 'Tab moves on');
  assert.deepEqual(P.keyAction(s({ open: false }), 'Enter'), { type: 'none' });
  assert.deepEqual(P.keyAction(s(), 'Tab', true), { type: 'none' }, 'Shift+Tab goes back');
});

test('P15 Escape closes an open list and leaves a closed one to the dialog', () => {
  assert.deepEqual(P.keyAction({ open: true, active: -1, count: 2, text: '', chips: 0, multi: false }, 'Escape'), { type: 'close' });
  assert.deepEqual(P.keyAction({ open: false, active: -1, count: 2, text: '', chips: 0, multi: false }, 'Escape'), { type: 'none' });
});

test('P16 Backspace in an empty several-email box removes the last chip, and only then', () => {
  const s = (o) => ({ open: false, active: -1, count: 0, text: '', chips: 2, multi: true, ...o });
  assert.deepEqual(P.keyAction(s(), 'Backspace'), { type: 'removeChip' });
  assert.deepEqual(P.keyAction(s({ text: 'a' }), 'Backspace'), { type: 'none' });
  assert.deepEqual(P.keyAction(s({ chips: 0 }), 'Backspace'), { type: 'none' });
  assert.deepEqual(P.keyAction(s({ multi: false }), 'Backspace'), { type: 'none' });
});

test('P16 typed text becomes chips at a comma, semicolon, space or new line; the word being typed stays', () => {
  assert.deepEqual(P.chipsFromText('a@x.org,'), { emails: ['a@x.org'], rest: '' });
  assert.deepEqual(P.chipsFromText('a@x.org'), { emails: [], rest: 'a@x.org' });
  assert.deepEqual(P.chipsFromText('a@x.org, B@x.org; c@x.org d@x'), { emails: ['a@x.org', 'b@x.org', 'c@x.org'], rest: 'd@x' });
  assert.deepEqual(P.chipsFromText('maya, '), { emails: [], rest: 'maya' }, 'a finished word that is not an email stays to be fixed');
  assert.deepEqual(P.chipsFromText(''), { emails: [], rest: '' });
});

test('P16 the value the page reads is every chip then the text in the box', () => {
  assert.equal(P.valueOf(['a@x.org', 'b@x.org'], ' c@x.org '), 'a@x.org, b@x.org, c@x.org');
  assert.equal(P.valueOf([], ''), '');
  assert.equal(P.valueOf(['a@x.org'], ''), 'a@x.org');
});

test('P14 the wait is 200 ms and the call is the search route with the text encoded and cut to 60', () => {
  assert.equal(P.DEBOUNCE_MS, 200);
  assert.equal(P.searchPath(' ma & co '), '/api/directory/search?q=ma%20%26%20co');
  assert.equal(P.searchPath(''), '/api/directory/search?q=');
  assert.equal(decodeURIComponent(P.searchPath('x'.repeat(100)).split('=')[1]).length, 60);
});

test('P14 initials: two words, one word, an email only', () => {
  assert.equal(P.initials('Ada Lovelace', 'a@x.org'), 'AL');
  assert.equal(P.initials('Ada', ''), 'AD');
  assert.equal(P.initials('', 'zed@x.org'), 'Z');
  assert.equal(P.initials('', ''), '?');
});

test('P13 every web email box uses the component, and each page loads it', () => {
  const read = (f) => fs.readFileSync(path.join(SITE, f), 'utf8');
  assert.match(read('app/session/session.js'), /GreenroomPeopleField\.create\(\{ label: "Add people by name or email"[^)]*multi: true/, 'the share dialog (also the onward and the section share)');
  const planned = read('app/planned/planned.js');
  assert.match(planned, /GreenroomPeopleField\.create\(\{ id: "ph"/, 'the host');
  assert.match(planned, /GreenroomInviteUI|IU\.inviteForm/, 'the invite dialog is the shared one');
  assert.match(read('shared/invite-ui.js'), /GreenroomPeopleField\.create\(\{ id: id \+ "E"/, 'the shared invite dialog uses the picker');
  assert.match(read('app/session/sections.js'), /GreenroomPeopleField\.create\(\{ label: "Email"/, 'the section assignee');
  for (const page of ['app/session', 'app/planned']) {
    const html = read(page + '/index.html');
    assert.ok(html.includes('/shared/people-field-rules.js') && html.includes('/shared/people-field.js') && html.includes('/shared/people-field.css'), page);
  }
  // No email box is left behind: no plain email input in the pages that now have the picker.
  for (const f of ['app/session/session.js', 'app/planned/planned.js', 'app/session/sections.js']) assert.ok(!/inputmode: "email"|type: "email"/.test(read(f).replace(/GreenroomPeopleField[^\n]*/g, '')), f + ' has no plain email box');
});

test('P19 the component names the combobox, listbox and option roles, and builds no HTML from text', () => {
  const code = fs.readFileSync(path.join(SITE, 'shared/people-field.js'), 'utf8');
  for (const w of ['role: "combobox"', '"aria-expanded"', '"aria-controls"', 'aria-activedescendant', 'role: "listbox"', 'role: "option"']) assert.ok(code.includes(w), w);
  assert.ok(!/innerHTML|insertAdjacentHTML|document\.write|eval\(/.test(code));
});

test('P20 the styles use tokens only: no colour is typed in', () => {
  const css = fs.readFileSync(path.join(SITE, 'shared/people-field.css'), 'utf8');
  assert.ok(!/#[0-9a-fA-F]{3,8}\b/.test(css.replace(/\/\*[\s\S]*?\*\//g, '')));
});

test('P21 the row carries the zuid, only when it is digits', () => {
  const rows = P.rowsFor({ text: '', people: [{ email: 'a@x.org', name: 'A', source: 'org', zuid: '60012345' }, { email: 'b@x.org', name: 'B', source: 'org' }, { email: 'c@x.org', name: 'C', source: 'org', zuid: '../x' }], chips: [], org: 'ok' });
  assert.deepEqual(rows.map((r) => r.zuid), ['60012345', '', '']);
});

test('P21 the box hands photos to GreenroomPhotos (no photo code of its own)', () => {
  const code = fs.readFileSync(path.join(SITE, 'shared/people-field.js'), 'utf8');
  assert.ok(/GreenroomPhotos\.decorate\(a, email, zuid\)/.test(code));
  assert.ok(/GreenroomPhotos\.remember\(/.test(code), 'what search returned is handed over');
  assert.ok(!/referrerpolicy|naturalWidth/.test(code), 'the photo rules live in photos.js');
});

test('P22 an empty focused box with nobody recent shows one hint row that no key can pick', () => {
  const rows = P.rowsFor({ text: '', people: [], chips: [], org: 'ok' });
  assert.deepEqual(rows, [{ kind: 'hint' }]);
  assert.equal(P.rowLabel(rows[0]), 'Type a name to find someone in your organisation, or paste an email address');
  assert.equal(P.pickableCount(rows), 0);
  // the keys see no pickable row: arrows do nothing, Enter and Tab keep their jobs
  const st = { open: true, active: -1, count: P.pickableCount(rows), text: '', chips: 0, multi: true };
  for (const k of ['ArrowDown', 'ArrowUp', 'Enter', 'Tab']) assert.deepEqual(P.keyAction(st, k), { type: 'none' }, k);
  assert.deepEqual(P.keyAction({ ...st, active: 0 }, 'Enter'), { type: 'none' }, 'even a stale active index picks nothing');
});

test('P22 the hint is only for an empty box: recent people, typed text and the connect row replace it', () => {
  assert.ok(!P.rowsFor({ text: '', people, chips: [], org: 'ok' }).some((r) => r.kind === 'hint'));
  assert.ok(!P.rowsFor({ text: 'zz', people: [], chips: [], org: 'ok' }).some((r) => r.kind === 'hint'), 'typed text with no match shows nothing');
  assert.deepEqual(P.rowsFor({ text: '', people: [], chips: [], org: 'needs_connect' }).map((r) => r.kind), ['connect'], 'the connect row is the hint');
  assert.equal(P.pickableCount(P.rowsFor({ text: '', people, chips: [], org: 'needs_connect' })), 3);
  assert.deepEqual(P.rowsFor({ text: '', people: [{ email: 'a@x.org', source: 'recent' }], chips: ['a@x.org'], org: 'ok' }), [{ kind: 'hint' }], 'everyone suggested is already a chip');
});

test('P22 the box is a search field with no AutoFill hooks, and every field says "Add people by name or email"', () => {
  const code = fs.readFileSync(path.join(SITE, 'shared/people-field.js'), 'utf8');
  assert.ok(/type: "search"/.test(code) && !/inputmode/.test(code) && !/type: "text"/.test(code));
  for (const a of ['data-1p-ignore', 'data-lpignore', 'autocorrect: "off"', 'autocomplete: "off"']) assert.ok(code.includes(a), a);
  assert.ok(/name: uid \+ "-q"/.test(code), 'a name without "email" in it');
  const css = fs.readFileSync(path.join(SITE, 'shared/people-field.css'), 'utf8');
  assert.ok(/search-cancel-button/.test(css));
  assert.equal(P.PLACEHOLDER, 'Add people by name');
  assert.ok(code.includes('data-bwignore') && code.includes('"aria-haspopup": "listbox"'));
  assert.equal(P.plainText('Add people by name or email', 'x'), 'Add people by name');
  assert.equal(P.plainText('Email', 'Person'), 'Person');
  assert.equal(P.plainText('Email address', 'Person'), 'Person');
  assert.equal(P.plainText('You, or type a name', 'x'), 'You, or type a name');
  assert.ok(!/e-?mail/i.test(P.PLACEHOLDER) && /email/.test(P.HINT_TEXT), 'the hint row says emails work too');
  for (const f of ['app/session/session.js', 'app/session/sections.js', 'app/planned/planned.js']) {
    const src = fs.readFileSync(path.join(SITE, f), 'utf8');
    const calls = src.match(/GreenroomPeopleField\.create\(\{[^}]*\}/g) || [];
    assert.ok(calls.length >= 1, f);
    for (const c of calls) assert.ok(c.includes('placeholder: "Add people by name or email"') || c.includes('id: "ph"'), f + ': ' + c);
  }
});
