'use strict';
// Live bytes in Catalyst Stratus (resilient-cloud-design.md R4, Phase 3): upload chunks, presenter thumbnails and the live preview.
// Nothing here is a Data Store row and nothing is kept in this process: any AppSail instance can write a key and any other can read it.
//
//   put(key, buffer, {contentType?}) -> Promise<void>      (overwrites; throws when Stratus refuses)
//   get(key)       -> Promise<Buffer | null>               (null = no such object)
//   getStream(key) -> Promise<Readable | null>
//   head(key)      -> Promise<boolean>
//   del(key)       -> Promise<void>                         (a missing key is fine)
//   delPrefix(prefix) -> Promise<void>                      (prefix ends with "/": a folder of keys)
//
// The SDK (zcatalyst-sdk-node >= 3.4) has Stratus: app.stratus().bucket(name) gives putObject, getObject (a Readable), headObject, deleteObject
// and deletePath, so the SDK is used (no REST calls). `sdkFor()` returns the Catalyst app object (admin scope); with no bucket set (env LIVE_BUCKET
// unset) makeLiveFilesFromEnv gives the in-memory twin, which is right while AppSail runs one instance.

const missing = (e) => {
  if (!e) return false;
  const s = Number(e.statusCode || e.status || (e.response && e.response.status) || 0);
  return s === 404 || /not.?found|no.?such|does not exist|NoSuchKey/i.test(String(e.code || '') + ' ' + String(e.message || ''));
};

async function collect(stream) {
  const parts = [];
  for await (const c of stream) parts.push(Buffer.isBuffer(c) ? c : Buffer.from(c));
  return Buffer.concat(parts);
}

function makeLiveFiles({ bucket, sdkFor }) {
  if (!bucket || typeof sdkFor !== 'function') throw new Error('makeLiveFiles needs a bucket name and sdkFor()');
  const b = async () => (await sdkFor()).stratus().bucket(bucket);
  return {
    kind: 'stratus',
    async put(key, buffer, meta = {}) {
      await (await b()).putObject(key, buffer, { overwrite: true, ...(meta.contentType ? { contentType: meta.contentType } : {}) });
    },
    async getStream(key) {
      try { return await (await b()).getObject(key); } catch (e) { if (missing(e)) return null; throw e; }
    },
    async get(key) {
      const s = await this.getStream(key);
      return s ? collect(s) : null;
    },
    async head(key) {
      try { return !!(await (await b()).headObject(key, { throwErr: false })); } catch (e) { if (missing(e)) return false; throw e; }
    },
    async del(key) {
      try { await (await b()).deleteObject(key); } catch (e) { if (!missing(e)) throw e; }
    },
    async delPrefix(prefix) {
      if (!/\/$/.test(String(prefix || ''))) throw new Error('delPrefix takes a folder ending in /');
      try { await (await b()).deletePath(prefix); } catch (e) { if (!missing(e)) throw e; }
    },
  };
}

// The same interface in this process (tests, and one instance). `objects` is a Map key -> {buf, contentType}.
function makeMemoryFiles() {
  const objects = new Map();
  const { Readable } = require('node:stream');
  return {
    kind: 'memory',
    objects,
    async put(key, buffer, meta = {}) { objects.set(key, { buf: Buffer.from(buffer), contentType: meta.contentType || '' }); },
    async get(key) { const o = objects.get(key); return o ? Buffer.from(o.buf) : null; },
    async getStream(key) { const o = objects.get(key); return o ? Readable.from([Buffer.from(o.buf)]) : null; },
    async head(key) { return objects.has(key); },
    async del(key) { objects.delete(key); },
    async delPrefix(prefix) { for (const k of [...objects.keys()]) if (k.startsWith(prefix)) objects.delete(k); },
  };
}

function makeLiveFilesFromEnv(env, sdkFor) {
  return env && env.LIVE_BUCKET ? makeLiveFiles({ bucket: env.LIVE_BUCKET, sdkFor }) : makeMemoryFiles();
}

// Keys. `sk` is the session key (ledger-rules isKey), `id` an upload id, `n` a chunk number, `k` a thumbnail key (THUMB_KEY_RE).
const keys = {
  room: (sk) => `live/${sk}/`,
  preview: (sk, pic) => `live/${sk}/preview${pic === 'audience' ? '-audience' : ''}.jpg`,
  thumb: (sk, k) => `live/${sk}/thumb/${k}.jpg`,
  upDir: (sk, id) => `live/${sk}/up/${id}/`,
  chunk: (sk, id, n) => `live/${sk}/up/${id}/${n}`,
  fileDir: (sk, id) => `live/${sk}/file/${id}/`,            // a picture or video of the chat (chat-files.js)
  fileChunk: (sk, id, n) => `live/${sk}/file/${id}/${n}`,
};

module.exports = { makeLiveFiles, makeMemoryFiles, makeLiveFilesFromEnv, keys, missing };
