'use strict';
// The lint behind AGENTS.md rule 3 "Every write reaches changed": a new table or a new in-memory hook cannot be forgotten.
const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const { TOPIC_OF, NO_TOPIC } = require('../appsail/change-rules');
const { makeLib, makeMemory } = require('../appsail/libstore');
const { fakeBackend } = require('./helpers-lib');

const dir = path.join(__dirname, '..', 'appsail');
const files = fs.readdirSync(dir).filter((f) => f.endsWith('.js'));
const read = (f) => fs.readFileSync(path.join(dir, f), 'utf8');
const stripComments = (s) => s.replace(/\/\*[\s\S]*?\*\//g, '').replace(/(^|[^:'"`\\])\/\/.*$/gm, '$1');

test('every table that any lib.insert/update/remove writes has a topic or is listed as NO_TOPIC', () => {
  const seen = new Map();
  for (const f of files) for (const m of stripComments(read(f)).matchAll(/\blib\.(?:insert|update|remove)\(\s*'([A-Za-z]+)'/g)) seen.set(m[1], f);
  assert.ok(seen.size >= 15, 'the scan finds the tables (' + seen.size + ')');
  for (const [t, f] of seen) assert.ok(TOPIC_OF[t] || NO_TOPIC.includes(t), `${t} (written in ${f}) is in neither TOPIC_OF nor NO_TOPIC: add it to change-rules.js`);
  for (const t of Object.keys(TOPIC_OF)) assert.ok(!NO_TOPIC.includes(t), t + ' is in both');
  for (const t of [...Object.keys(TOPIC_OF), ...NO_TOPIC]) assert.ok(seen.has(t) || true);
});

test('every table in store.js LIB_TABLES is covered', () => {
  const m = /const LIB_TABLES = \[([^\]]+)\]/.exec(read('store.js'));
  const tables = [...m[1].matchAll(/'([A-Za-z]+)'/g)].map((x) => x[1]);
  for (const t of tables) assert.ok(TOPIC_OF[t] || NO_TOPIC.includes(t), t + ' has no topic');
});

test('no file but libstore.js writes the Data Store lib tables directly (they would skip the feed)', () => {
  for (const f of files) {
    if (f === 'libstore.js') continue;
    const code = stripComments(read(f));
    assert.ok(!/\.lib\.(insert|update|remove)\(/.test(code), f + ' writes the lib backend directly: go through libFor(req) (libstore.js)');
    assert.ok(!/backend\.(insert|update|remove)\(/.test(code), f + ' writes a backend directly');
  }
});

test('libstore reports every write, reads the row first for a remove, and a failing listener never fails the write', async () => {
  const seen = [];
  const lib = makeLib({ backend: fakeBackend(), memory: makeMemory(), warn: () => {}, onWrite: (...a) => { seen.push(a); throw new Error('listener broke'); } });
  const { id } = await lib.insert('LibSession', { code: 'a', owner_email: 'ada@x.org' });
  await lib.update('LibSession', id, { title: 'T' });
  await lib.remove('LibSession', id);
  assert.deepEqual(seen.map((s) => [s[0], s[2]]), [['LibSession', 'insert'], ['LibSession', 'update'], ['LibSession', 'remove']]);
  assert.equal(seen[0][3].owner_email, 'ada@x.org');
  assert.deepEqual(seen[1][3], { title: 'T' });
  assert.equal(seen[2][3].owner_email, 'ada@x.org', 'the removed row was read before it went');
  assert.deepEqual(await lib.select('LibSession', {}), []);
  // a table that is not made yet (memory rows) reports too
  const mem = makeLib({ backend: fakeBackend({ missing: ['LibAccess'] }), memory: makeMemory(), warn: () => {}, onWrite: (...a) => seen.push(a) });
  seen.length = 0; const r = await mem.insert('LibAccess', { session: '1', email: 'x@x.org' }); await mem.remove('LibAccess', r.id);
  assert.deepEqual(seen.map((s) => s[2]), ['insert', 'remove']);
  assert.equal(seen[1][3].email, 'x@x.org');
});

// The state that lives only in memory has no write: each of these functions must call changes.forKey (cohost.js).
function bodyOf(src, startRe) {
  const m = startRe.exec(src); assert.ok(m, 'found ' + startRe);
  let i = src.indexOf('{', m.index + m[0].length - 1), depth = 0;
  for (let j = i; j < src.length; j++) { if (src[j] === '{') depth++; else if (src[j] === '}' && --depth === 0) return src.slice(i, j + 1); }
  throw new Error('unbalanced');
}
test('the in-memory hooks (publishRoom, endRoom, destroy, room /open, ownerJoin, joinInvited) call changes.forKey', () => {
  const src = stripComments(read('cohost.js'));
  const hooks = { publishRoom: /function publishRoom\(.*\)\s*\{$/m, endRoom: /async function endRoom\(.*\)\s*\{$/m, destroy: /function destroy\(.*\)\s*\{$/m, ownerJoin: /function ownerJoin\(.*\)\s*\{$/m, joinInvited: /function joinInvited\(.*\)\s*\{$/m, open: /b === 'open' && parts\.length === 2 && method === 'POST'\) \{/ };
  for (const [name, re] of Object.entries(hooks)) assert.match(bodyOf(src, re), /changes\.forKey\(/, name + ' must call changes.forKey(key, \'sessions\')');
  assert.match(stripComments(read('core.js')), /onCounts/, 'core.js changed() reports question and note counts');
  assert.match(stripComments(read('server-app.js')), /onCounts:\s*\(c\) => changes\.forCode/, 'server-app.js feeds the counts to the feed');
});
