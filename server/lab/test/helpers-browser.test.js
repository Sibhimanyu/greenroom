'use strict';
// The hidden browser's own limits: a Chrome that does not start must not keep a test file running.
const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { browser } = require('./helpers-browser');

test('a Chrome that never says it is ready is given up on and stopped', { skip: process.platform === 'win32', timeout: 30000 }, async (t) => {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'grlab-nochrome-'));
  t.after(() => fs.rmSync(dir, { recursive: true, force: true }));
  const fake = path.join(dir, 'chrome'), pidFile = path.join(dir, 'pid');
  fs.writeFileSync(fake, '#!/bin/sh\necho $$ > ' + pidFile + '\nexec sleep 60\n', { mode: 0o755 });
  await assert.rejects(browser({ chrome: fake, startMs: 1500 }), /did not start/);
  const pid = Number(fs.readFileSync(pidFile, 'utf8'));
  await new Promise((r) => setTimeout(r, 500));
  assert.throws(() => process.kill(pid, 0), /ESRCH/);
});
