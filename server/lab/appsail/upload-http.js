'use strict';
// One HTTP call to Zoho for the upload permission and the uploads it allows. node:http rather than fetch: the body is made as it is sent, and an answer
// that comes before the body is finished (a refused chunk) is still read: a streamed body starts `headStart` ms after the headers, so that a
// refusal of the headers arrives first (a server that closes while the body is coming can otherwise lose its own answer). `ms` leaves it out.
//   send({method, url, headers, body?, signal?, timeout?, sink?}) -> {status, headers, json, bytes, ms}
//     body: a Buffer, a string or an (async) iterable of Buffers (then Content-Length must be in headers); sink: gets the answer's pieces
//     instead of them being kept. status 0: nobody answered ({code: 'timeout' | 'stopped' | 'network'}).
const http = require('node:http');
const https = require('node:https');

const KEPT_MAX = 2 * 1024 * 1024;

function makeHttp({ rewrite = (url) => ({ url, headers: {} }), headStart = 1000 } = {}) {
  return function send({ method = 'GET', url, headers = {}, body = null, signal = null, timeout = 60000, sink = null }, hops = 0) {
    const started = Date.now();
    let waited = 0;
    const to = rewrite(url);
    return new Promise((resolve) => {
      let done = false, answered = false;
      const end = (r) => {
        if (done) return;
        done = true;
        clearTimeout(timer);
        if (signal) signal.removeEventListener('abort', stop);
        req.destroy();
        resolve({ status: 0, headers: {}, json: null, bytes: 0, ...r, ms: Date.now() - started - waited });
      };
      const fail = (code) => end({ code });
      const stop = () => fail('stopped');
      const u = new URL(to.url);
      const sent = { ...headers, ...to.headers };
      if (typeof body === 'string' || Buffer.isBuffer(body)) sent['Content-Length'] = Buffer.byteLength(body);
      else if (!body && method !== 'GET' && method !== 'OPTIONS') sent['Content-Length'] = 0;
      const req = (u.protocol === 'http:' ? http : https).request(u, { method, headers: sent, agent: false });
      const timer = setTimeout(() => fail('timeout'), timeout);
      // A server that refuses early closes the connection: give its answer a moment before calling it a network failure.
      req.on('error', () => setTimeout(() => { if (!answered) fail('network'); }, 500));
      req.on('response', (res) => {
        answered = true;
        const next = res.headers.location;
        if (res.statusCode >= 300 && res.statusCode < 400 && next && method === 'GET' && hops < 3) {
          res.resume();
          const there = new URL(next, url);
          const h = there.host === new URL(url).host ? headers : {};   // the token never follows to another host
          done = true; clearTimeout(timer); req.destroy();
          return resolve(send({ method, url: there.href, headers: h, signal, timeout, sink }, hops + 1));
        }
        const parts = [];
        let bytes = 0;
        res.on('data', (c) => {
          bytes += c.length;
          if (sink && res.statusCode < 300) sink(c); else if (bytes <= KEPT_MAX) parts.push(c);
        });
        res.on('error', () => fail('network'));
        res.on('aborted', () => fail('network'));
        res.on('end', () => {
          let json = null;
          try { json = JSON.parse(Buffer.concat(parts).toString('utf8')); } catch (_) { /* not JSON */ }
          end({ status: res.statusCode, headers: res.headers, json, bytes });
        });
      });
      if (signal) { if (signal.aborted) return stop(); signal.addEventListener('abort', stop); }
      if (body === null || typeof body === 'string' || Buffer.isBuffer(body)) return req.end(body === null ? undefined : body);
      (async () => {
        req.flushHeaders();
        const from = Date.now();
        await new Promise((r) => { const go = () => { clearTimeout(wait); r(); }; const wait = setTimeout(go, headStart); req.once('response', go); req.once('close', go); });
        waited = Date.now() - from;
        for await (const piece of body) {
          if (done || answered || req.destroyed) break;
          if (!req.write(piece)) await new Promise((r) => { const go = () => { req.off('drain', go); req.off('close', go); r(); }; req.on('drain', go); req.on('close', go); });
        }
        if (!done && !req.destroyed) req.end();
      })().catch(() => fail('network'));
    });
  };
}

module.exports = { makeHttp };
