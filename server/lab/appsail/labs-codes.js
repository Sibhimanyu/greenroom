'use strict';
// The six-digit code a laptop shows (LA5 step 1). Stored only as a keyed hash: the key is made from a secret the app already has, so that two
// servers agree and a copy of the table gives no code away. No secret set: no laptop can join.
const crypto = require('node:crypto');

function makeCodes({ env }) {
  const secret = env.WORKDRIVE_TOKEN_KEY || env.ZOHO_CLIENT_SECRET || '';
  const key = secret ? crypto.createHmac('sha256', secret).update('greenroom-lab-join-code').digest() : null;
  return {
    ready: !!key,
    make: () => String(crypto.randomInt(0, 1000000)).padStart(6, '0'),
    hash: (code) => (key ? crypto.createHmac('sha256', key).update(String(code)).digest('hex') : ''),
  };
}
// What the Laptops page calls a laptop that is on its way in: from its fingerprint, without saying it.
const joinId = (fingerprint) => crypto.createHash('sha256').update('greenroom-lab-join:' + fingerprint).digest('hex').slice(0, 32);

module.exports = { makeCodes, joinId };
