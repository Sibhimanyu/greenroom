'use strict';
const test = require('node:test');
const assert = require('node:assert/strict');
const { mayUseLabs, labDomains } = require('../appsail/lab-who');

test('mayUseLabs: only an address whose part after the last @ is exactly a listed domain', () => {
  const only = 'example.com';
  for (const email of ['ada@example.com', 'ADA@EXAMPLE.COM', '  ada@Example.Com \n', '"a@b"@example.com']) assert.equal(mayUseLabs(email, only), true, email);
  for (const email of ['ada@sub.example.com', 'ada@example.com.evil.test', 'ada@notexample.com', 'ada@example.com.', 'ada@example.co', 'ada@example.com@evil.test', 'example.com', '@example.com', 'ada@', '', 'ada@ example.com', undefined, null, 7, ['ada@example.com']]) {
    assert.equal(mayUseLabs(email, only), false, String(email));
  }
  assert.equal(mayUseLabs('ada@two.example', ' Example.com , two.example ,'), true);
  assert.equal(mayUseLabs('ada@two.example', ['two.example']), true);
  assert.equal(mayUseLabs('ada@\u212Aelvin.example', 'kelvin.example'), false, 'a look-alike letter is not the letter');
});

test('no setting, an empty one or one with no domain in it: nobody', () => {
  for (const setting of [undefined, null, '', '   ', ',,', '@example.com', '*', 'com', []]) {
    assert.deepEqual(labDomains(setting), [], String(setting));
    assert.equal(mayUseLabs('ada@example.com', setting), false, String(setting));
  }
});
