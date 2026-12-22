'use strict';
// Shared pieces of the chaos tests (resilient-cloud-design.md section 8). Real apps from scenarios/harness.js on one Data Store and one live cache.
const assert = require('node:assert/strict');
const { start } = require('../scenarios/harness');

const ADA = 'ada@x.org', BOB = 'bob@x.org';
const V = { 'x-greenroom-version': '99.0.0' };
const WEB = (email) => ({ 'x-test-user': email, 'x-greenroom': '1' });
const joinToken = (inv) => inv.link.split('#i=')[1];

// Moves the fake clock in small steps, ticking every instance's fan-out and clock step, with a real pause for the cache and the sockets.
async function pump(h, insts, ms = 800) {
  for (let t = 0; t < ms; t += 100) { h.advance(100); for (const i of insts) { await i.app.modules.fanout.tick(); await i.app.tick(); } await new Promise((r) => setTimeout(r, 5)); }
}
// An SSE connection: frames [{event, id, data, json}] as they arrive; `ended` resolves when the server closes it.
async function sse(url, headers = {}) {
  const ac = new AbortController();
  const res = await fetch(url, { headers, signal: ac.signal });
  if (res.status !== 200) { await res.text(); return { status: res.status, frames: [], close: async () => {}, ended: Promise.resolve() }; }
  const frames = []; let buf = '';
  const reader = res.body.getReader(); const dec = new TextDecoder();
  const loop = (async () => { try { for (;;) { const { value, done } = await reader.read(); if (done) return; buf += dec.decode(value); let i; while ((i = buf.indexOf('\n\n')) >= 0) { const raw = buf.slice(0, i); buf = buf.slice(i + 2); const f = {}; for (const line of raw.split('\n')) { const m = /^(event|id|data|retry): ?(.*)$/.exec(line); if (m) f[m[1]] = m[2]; } if (f.event || f.data || f.retry) { try { f.json = f.data ? JSON.parse(f.data) : null; } catch (_) { /* text */ } frames.push(f); } } } } catch (_) { /* aborted or reset */ } })();
  return { status: 200, frames, ended: loop, close: async () => { ac.abort(); await loop; } };
}
const hostFrames = (st, type) => st.frames.filter((f) => f.event === 'host' && f.json && f.json.type === type && f.json.seq > 0);
const sig = (st, type) => st.frames.filter((f) => f.event === 'signal' && f.json && f.json.type === type);

const invite = async (h, s, email, role) => (await h.web(ADA).post('/api/plans/' + s.planned.body.plan.id + '/invites', { email, role, send: false })).body.invite;
async function crew(h, s, email, inst, role = 'operator') {
  const tok = joinToken(await invite(h, s, email, role));
  const r = inst ? await inst.post('/api/invite/' + tok + '/join', {}, WEB(email)) : await h.web(email).post('/api/invite/' + tok + '/join', {});
  assert.equal(r.status, 200, r.text);
  return { id: r.body.id, token: r.body.cohostToken };
}
const act = (inst, s, c, id, on = true) => inst.post('/api/cohost/' + s.teamCode + '/action', { id, rev: 1, type: 'setPaused', on }, { 'x-cohost-token': c.token });
const ack = (inst, s, id, extra = {}) => inst.post('/api/cohost/' + s.teamCode + '/ack', { id, ok: true, ...extra }, { ...V, ...s.hk });
const asHost = (inst, s) => ({ get: (p) => inst.get(p, { ...V, ...s.hk }), post: (p, b) => inst.post(p, b, { ...V, ...s.hk }) });
// The Mac starts a session with a take running (questions are taken only then).
async function macUp(h) {
  const s = await h.macStart(ADA);
  s.hk = { ...V, ...s.hk };
  assert.equal((await h.mac(ADA).post('/api/questions/session/' + s.code + '/open', {}, s.hk)).status, 200);
  const rec = await h.mac(ADA).post('/api/cohost/' + s.teamCode + '/event', { cid: 'r1', kind: 'rec.start' }, s.hk);
  assert.equal(rec.status, 201, rec.text);
  return s;
}
const ask = (inst, s, text, device) => inst.post('/api/questions/session/' + s.code + '/question', { text, deviceId: device || 'dev-' + Math.random().toString(16).slice(2, 12) });
const withShared = async (fn, opts = {}) => { const h = await start({ shared: true, ...opts }); try { await fn(h); } finally { await h.stop(); } };

module.exports = { ADA, BOB, V, WEB, pump, sse, hostFrames, sig, crew, act, ack, asHost, macUp, ask, withShared };
