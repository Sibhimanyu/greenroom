'use strict';
// Their own Leave says so (`bye` with why "left", plans/rooms/reports/d29-Q3.md); a reload or a closed tab does not.
const test = require('node:test');
const assert = require('node:assert');
const { page, WAY_IN } = require('./presenter-world');

// presenter-world's service keeps only the paths, so the bodies are caught at the door
async function byes(o, way = WAY_IN) {
  const bodies = [];
  const g = await page(9, Object.assign({ tap: (url, init) => { try { const b = JSON.parse(init.body); if (b.type === 'bye') bodies.push(b.data); } catch (_) {} } }, o));
  for (const op of way) await g.run(op);
  g.byes = bodies;
  return g;
}

test('their Leave after Stop sharing: the Mac is told they left', async () => {
  const g = await byes();
  await g.run('stop'); await g.w.advance(500);
  assert.strictEqual(g.el('roomStopLeave').hidden, false, g.up().join());
  await g.run('stopLeave'); await g.w.advance(200);
  assert.deepStrictEqual(g.byes, [{ why: 'left' }]);
});

test('their Cancel on the name screen, let in but not yet sharing: the same', async () => {
  const g = await byes({}, ['name', 'share', 'wait', 'allow', 'wait']);
  assert.strictEqual(g.el('roomLeave').textContent, 'Cancel', g.up().join() + ' ' + g.el('roomTitle').textContent);
  g.el('roomLeave').click(); await g.w.advance(200);
  assert.deepStrictEqual(g.byes, [{ why: 'left' }]);
});

test('a reload, or a closed tab, says nothing of why', async () => {
  const g = await byes();
  g.window.fire('pagehide'); await g.w.advance(200);
  assert.ok(g.byes.length >= 1, 'a bye goes');
  assert.deepStrictEqual(g.byes.filter((d) => d.why), []);
});
