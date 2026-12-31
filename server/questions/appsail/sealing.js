'use strict';
// The one place the server encrypts, signs and compares secrets (Node crypto only; no seam, one implementation).
//   keyFrom(material, salt, label) -> 32-byte key | null (no material)       HKDF-SHA256, so a raw secret is never used directly
//   box(key).seal(text, aad?, rand?) -> 'v1.<iv>.<tag>.<ct>' | null           AES-256-GCM, base64url parts; aad binds the blob to a context
//   box(key).open(blob, aad?) -> text | null                                  null: no key, wrong key/aad, tampered, not ours
//   signer(key).sign(subject, exp, rand?) -> token | null                     HMAC-SHA256, base64url
//       subject a string -> ticket 'b64(subject).exp.nonce.mac'; subject an object -> claims 'b64(json{...subject, x: exp}).mac'
//   signer(key).verify(token, now) -> subject string | claims object | null   null: no key, bad shape or mac, expired (exp <= now)
//   safeEqual(a, b) / sameHash        constant-time string compare
// Wire formats are frozen: tokens and blobs already stored or handed out must keep opening (test/sealing.test.js holds vectors).
const crypto = require('node:crypto');

const b64 = (b) => Buffer.from(b).toString('base64url');
const safeEqual = (a, b) => {
  const x = Buffer.from(String(a)); const y = Buffer.from(String(b));
  return x.length === y.length && crypto.timingSafeEqual(x, y);
};

function keyFrom(material, salt, label) {
  if (!material || !material.length) return null;
  const ikm = Buffer.isBuffer(material) ? material : Buffer.from(String(material));
  return Buffer.from(crypto.hkdfSync('sha256', ikm, Buffer.from(salt), Buffer.from(label), 32));
}

function box(key) {
  return {
    seal(text, aad, rand = crypto.randomBytes) {
      if (!key) return null;
      const iv = rand(12);
      const c = crypto.createCipheriv('aes-256-gcm', key, iv);
      if (aad !== undefined) c.setAAD(Buffer.from(aad));
      const ct = Buffer.concat([c.update(String(text), 'utf8'), c.final()]);
      return ['v1', b64(iv), b64(c.getAuthTag()), b64(ct)].join('.');
    },
    open(blob, aad) {
      const p = typeof blob === 'string' ? blob.split('.') : [];
      if (!key || p.length !== 4 || p[0] !== 'v1') return null;
      try {
        const d = crypto.createDecipheriv('aes-256-gcm', key, Buffer.from(p[1], 'base64url'));
        if (aad !== undefined) d.setAAD(Buffer.from(aad));
        d.setAuthTag(Buffer.from(p[2], 'base64url'));
        return Buffer.concat([d.update(Buffer.from(p[3], 'base64url')), d.final()]).toString('utf8');
      } catch (_) { return null; }
    },
  };
}

function signer(key) {
  const mac = (body) => crypto.createHmac('sha256', key).update(body).digest('base64url');
  return {
    sign(subject, exp, rand = crypto.randomBytes) {
      if (!key) return null;
      if (typeof subject === 'string') {
        const body = [b64(subject), String(exp), rand(9).toString('base64url')].join('.');
        return body + '.' + mac(body);
      }
      const body = Buffer.from(JSON.stringify({ ...subject, x: exp })).toString('base64url');
      return body + '.' + mac(body);
    },
    verify(token, now) {
      const p = typeof token === 'string' ? token.split('.') : [];
      if (!key || (p.length !== 4 && p.length !== 2)) return null;
      const body = p.slice(0, -1).join('.');
      if (!safeEqual(mac(body), p[p.length - 1])) return null;
      try {
        if (p.length === 4) {                                   // ticket
          if (!(Number(p[1]) > now)) return null;
          return Buffer.from(p[0], 'base64url').toString('utf8') || null;
        }
        const c = JSON.parse(Buffer.from(p[0], 'base64url').toString('utf8'));   // claims
        return c && typeof c === 'object' && Number(c.x) > now ? c : null;
      } catch (_) { return null; }
    },
  };
}

module.exports = { keyFrom, box, signer, safeEqual, sameHash: safeEqual };
