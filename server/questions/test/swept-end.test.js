'use strict';
// AS6: a session swept as lost ends at its last recorded event, and the owner's Mac may move that end later, never earlier.
const test = require('node:test');
const assert = require('node:assert/strict');
const { start } = require('./scenarios/harness');

const ADA = 'ada@x.org';
const MIN = 60 * 1000;
const rowOf = async (h, id) => (await h.store.lib.select('LibSession', { id: String(id) }))[0];

async function swept(h, { asked = true } = {}) {
  const s = await h.macStart(ADA);
  const t0 = h.now();
  if (asked) {
    h.advance(40 * MIN);
    await h.store.insertQuestion({ session_code: s.code, text: 'still there?', name: '', votes: 0, status: 'new', device_id: 'a'.repeat(16), created: h.now() });
  }
  await h.restart();   // the room is gone with the instance
  h.advance(30 * MIN);
  await h.web(ADA).get('/api/library/sessions');
  await h.app.modules.library.sweepGone({ headers: {} }, h.now(), { force: true });
  return { s, t0 };
}
const withH = async (fn) => { const h = await start(); try { await fn(h); } finally { await h.stop(); } };

test('AS6: the swept end is the last recorded event, at 40 minutes', () => withH(async (h) => {
  const { s, t0 } = await swept(h);
  const row = await rowOf(h, s.id);
  assert.equal(row.ended_by, 'lost');
  assert.equal(Number(row.ended), t0 + 40 * MIN);
}));
test('AS6: nothing recorded ends a millisecond after the start', () => withH(async (h) => {
  const { s, t0 } = await swept(h, { asked: false });
  assert.equal(Number((await rowOf(h, s.id)).ended), t0 + 1);
}));
test('AS6: the Mac moves a lost end later (close, save), never earlier and never past now', () => withH(async (h) => {
  const { s, t0 } = await swept(h);
  const mac = h.mac(ADA), close = (ended) => mac.post('/api/library/sessions/' + s.id + '/close', { ended });
  const early = await close(t0 + 10 * MIN);
  assert.equal(early.body.ended, t0 + 40 * MIN); assert.equal(early.body.already, true);
  const later = await close(t0 + 55 * MIN);
  assert.equal(later.status, 200, later.text); assert.equal(later.body.ended, t0 + 55 * MIN);
  assert.equal(Number((await rowOf(h, s.id)).ended), t0 + 55 * MIN);
  const save = (ended) => mac.post('/api/library/sessions', { code: s.code, title: 'Optics', started: t0, ended }, { 'x-host-key': s.hostKey });
  assert.ok((await save(t0 + 20 * MIN)).status < 300);
  assert.equal(Number((await rowOf(h, s.id)).ended), t0 + 55 * MIN);
  assert.equal((await close(h.now() + 60 * MIN)).body.ended, h.now());
}));
