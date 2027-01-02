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

  // Something of ours that comes back to us (a create link, labs-links.js): signed under `tag`, which nothing else may use. '' with no key.
  function seal(tag, fields) {
    if (!priv) return '';
    const payload = Buffer.from(JSON.stringify(fields), 'utf8').toString('base64url');
    return payload + '.' + crypto.sign(null, Buffer.from(tag + '\n' + payload, 'utf8'), priv).toString('base64url');
  }
  function unseal(tag, token) {
    const found = typeof token === 'string' && token.length <= 1000 && /^([\w-]+)\.([\w-]{86})$/.exec(token);
    if (!found || !priv) return null;
    try {
      if (!crypto.verify(null, Buffer.from(tag + '\n' + found[1], 'utf8'), crypto.createPublicKey(priv), Buffer.from(found[2], 'base64url'))) return null;
      return JSON.parse(Buffer.from(found[1], 'base64url').toString('utf8'));
    } catch (_) { return null; }
  }

  return { ready: !!priv, kid, publicKey: pub ? pub.toString('base64') : '', sign, seal, unseal };
}

module.exports = { makePermits, TAG, LIFE_MS };
