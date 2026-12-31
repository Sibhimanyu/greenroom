'use strict';
// Signed permissions and orders (CR34; ../API-live.md): Ed25519 with the server's LAB_PERMIT_KEY (PKCS#8 DER, base64). No key, or not an Ed25519
// one: `ready` is false and nothing is signed. Never log the key or anything signed.
const crypto = require('node:crypto');

const TAG = 'greenroom-lab-permit-v1';
const LIFE_MS = 2 * 60 * 1000;     // CR34: at most 2 minutes

function makePermits({ env = process.env } = {}) {
  let priv = null, pub = null;
  try {
    const text = String(env.LAB_PERMIT_KEY || '').trim();
    if (text) {
      const key = crypto.createPrivateKey({ key: Buffer.from(text, 'base64'), format: 'der', type: 'pkcs8' });
      if (key.asymmetricKeyType === 'ed25519') { priv = key; pub = crypto.createPublicKey(key).export({ format: 'der', type: 'spki' }); }
    }
  } catch (_) { priv = null; }
  if (!priv && env.LAB_PERMIT_KEY) console.warn('LAB_PERMIT_KEY is not an Ed25519 private key: no live session can start');
  const kid = pub ? crypto.createHash('sha256').update(pub).digest('hex').slice(0, 16) : '';

  // -> '<payload>.<signature>' (base64url), or '' with no key.
  function sign(kind, fields, now) {
    if (!priv) return '';
    const payload = Buffer.from(JSON.stringify({ kind, kid, ...fields, iat: now, exp: now + LIFE_MS }), 'utf8').toString('base64url');
    return payload + '.' + crypto.sign(null, Buffer.from(TAG + '\n' + payload, 'utf8'), priv).toString('base64url');
  }

  return { ready: !!priv, kid, publicKey: pub ? pub.toString('base64') : '', sign };
}

module.exports = { makePermits, TAG, LIFE_MS };
