'use strict';
// The look of the web pages, where it is a rule: a room's photo (the Mac repeats this table), the few words under it,
// and which four layouts a strip shows.
const test = require('node:test'), assert = require('node:assert'), fs = require('node:fs'), path = require('node:path');
const R = require('../../short-link/site/rooms/rules.js');
const C = require('../../short-link/site/rooms/cards.js');

// The same table the Mac's RoomPhotoTests reads: {id, fields, photo}, and {taken, next} for a new room's.
const PHOTOS = require('./room-photos.json');

test('a room’s photo: by its kind, else kept steady by its id', () => {
  for (const { id, fields, photo } of PHOTOS.filter((p) => p.photo)) assert.equal(R.photo(id, fields), photo, id + ' ' + JSON.stringify(fields));
  for (const { taken, next } of PHOTOS.filter((p) => p.next)) assert.equal(R.next(taken), next, JSON.stringify(taken));
  for (const name of R.PHOTOS.concat([0, 5, 13, 18, 22].map((h) => R.greeting(h).photo))) assert.ok(fs.existsSync(path.join(__dirname, '../../short-link/site', R.picture(name))), name);
});

test('the greeting follows the hour', () => {
  assert.deepStrictEqual([3, 5, 11, 12, 16, 17, 20, 21].map((h) => R.greeting(h).words.split(' ')[1]), ['evening', 'morning', 'morning', 'afternoon', 'afternoon', 'evening', 'evening', 'evening']);
  assert.equal(R.first({ name: 'Ada Lane' }), 'Ada');
});

test('the few words under a room', () => {
  const blurb = (fields) => C.blurb({ fields });
  assert.equal(blurb({ separateRecording: true, recordingLayout: 'screenAndSpeaker', questions: true }), 'Screen + speaker, with questions');
  // The Mac's own words for each layout, and the same ones without its catalogue.
  const cat = require('../../short-link/site/rooms/catalogue.json');
  const layouts = cat.sections.flatMap((s) => s.rows).find((r) => r.field === 'recordingLayout').choices;
  for (const c of layouts) {
    const card = { fields: { separateRecording: true, recordingLayout: c.value } };
    assert.equal(C.blurb(card, cat), c.title);
    assert.equal(C.blurb(card), c.title);
  }
  assert.equal(blurb({ shareOnOpen: true }), 'Shares your screen');
  assert.equal(blurb({ guests: true }), 'People can join');
  assert.equal(blurb({ recordingLayout: 'sideBySide' }), C.NOTHING);
  assert.equal(blurb({}), C.NOTHING);
});

test('a strip shows four layouts, the chosen one among them', () => {
  const all = ['room', 'auto', 'parts:sharedScreen', 'parts:chat,sharedScreen', 'parts:people,sharedScreen', 'parts:people', 'own:o1'].map((value) => ({ value }));
  const values = (x) => x.map((c) => c.value);
  const usual = C.strip(all, 'audienceLayout', 'parts:chat,sharedScreen');
  assert.deepStrictEqual(values(usual.shown), C.STRIP.audienceLayout);
  assert.deepStrictEqual(values(usual.rest), ['room', 'auto', 'own:o1']);
  const own = C.strip(all, 'audienceLayout', 'own:o1');
  assert.equal(values(own.shown)[3], 'own:o1');
  assert.equal(own.shown.length + own.rest.length, all.length);
  assert.equal(C.strip(all.slice(0, 2), 'audienceLayout', null).shown.length, 2);
});
