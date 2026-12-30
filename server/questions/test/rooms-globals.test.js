'use strict';
// The rooms pages load many scripts into one window: a name two of them set is taken over by the later one, silently.
const test = require('node:test');
const assert = require('node:assert');
const fs = require('fs');
const path = require('path');

test('no two rooms scripts set the same global', () => {
  const dir = path.join(__dirname, '../../short-link/site/rooms');
  const owners = new Map();
  for (const file of fs.readdirSync(dir).filter((f) => f.endsWith('.js'))) {
    for (const [, name] of fs.readFileSync(path.join(dir, file), 'utf8').matchAll(/\b(?:window|root|self|globalThis)\.([A-Za-z_$][\w$]*)\s*=(?!=)/g)) {
      owners.set(name, (owners.get(name) || new Set()).add(file));
    }
  }
  assert.ok(owners.has('RoomsNet'), 'the scripts were read');
  assert.deepStrictEqual([...owners].filter(([, files]) => files.size > 1).map(([name, files]) => `${name}: ${[...files].join(', ')}`), []);
});
