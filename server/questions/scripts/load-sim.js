#!/usr/bin/env node
'use strict';
// Load simulation for the audience path (resilient-cloud-design.md section 8, Phase 9). NOT part of `npm test`.
//   node scripts/load-sim.js [--audience 500] [--seconds 20] [--qpm 1] [--vpm 3] [--react-bursts 1]
// One real makeApp (memory cache, in-memory Data Store, no network latency to either) listening on a local port, with a live take running; N audience pages each
// hold an SSE stream and, on average, post --qpm questions a minute, --vpm votes a minute, and tap reactions in 10 s bursts. Every client has its own address
// (X-Forwarded-For), the way a real audience does, so the per-IP limits behave as in production.
// Reports p50/p95/max of each request kind and of the delivery delay (a question posted -> the `change` frame on a stream), the process RSS (start, peak, end;
// it includes the simulated clients, which live in the same process), 429s (rate limits answering, not failures), streams refused and streams dropped mid-run.
// What it does NOT measure: Catalyst Cache or Data Store latency, a second instance, the platform's proxy. Read the numbers as this process's own ceiling.
const http = require('node:http');
const path = require('node:path');

const arg = (name, dflt) => { const i = process.argv.indexOf('--' + name); return i > 0 && process.argv[i + 1] !== undefined ? Number(process.argv[i + 1]) : dflt; };
const N = arg('audience', 500), SECONDS = arg('seconds', 20), QPM = arg('qpm', 1), VPM = arg('vpm', 3), BURSTS = arg('react-bursts', 1);

const pct = (xs, p) => { if (!xs.length) return 0; const s = [...xs].sort((a, b) => a - b); return s[Math.min(s.length - 1, Math.floor(p * s.length))]; };
const fmt = (xs) => xs.length ? `n=${xs.length} p50=${pct(xs, 0.5).toFixed(1)}ms p95=${pct(xs, 0.95).toFixed(1)}ms max=${Math.max(...xs).toFixed(1)}ms` : 'n=0';
const ipOf = (i) => `10.${(i >> 16) & 255}.${(i >> 8) & 255}.${i & 255}`;
const deviceOf = (i) => 'dev-' + String(i).padStart(8, '0');
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));

async function main() {
  const { start } = require(path.join(__dirname, '..', 'test', 'scenarios', 'harness'));
  const h = await start({});
  const clockTimer = setInterval(() => h.advance(100), 100);   // the app's clock follows real time
  const origin = new URL(h.url);
  const agent = new http.Agent({ keepAlive: true, maxSockets: Infinity });
  const lat = { question: [], vote: [], react: [], public: [], delivery: [] };
  const count = { ok: 0, limited: 0, failed: 0, refusedStreams: 0, dropped: 0, connected: 0 };

  // The Mac's side: a session, open, with a take running.
  const mac = h.mac('ada@x.org');
  const s = await h.macStart('ada@x.org', { plan: false });
  const hk = { ...s.hk, 'x-greenroom-version': '99.0.0' };
  await mac.post('/api/questions/session/' + s.code + '/open', {}, hk);
  await mac.post('/api/questions/session/' + s.code + '/settings', { everyoneSees: true }, hk);
  const rec = await mac.post('/api/cohost/' + s.teamCode + '/event', { cid: 'r1', kind: 'rec.start' }, hk);
  if (rec.status !== 201) throw new Error('take did not start: ' + rec.status);

  const request = (method, p, ip, body) => new Promise((resolve) => {
    const t = process.hrtime.bigint();
    const data = body ? JSON.stringify(body) : null;
    const req = http.request({ host: origin.hostname, port: origin.port, method, path: p, agent, headers: { 'x-forwarded-for': ip, ...(data ? { 'content-type': 'application/json', 'content-length': Buffer.byteLength(data) } : {}) } }, (res) => {
      const chunks = []; res.on('data', (c) => chunks.push(c)); res.on('end', () => {
        let json = null; try { json = JSON.parse(Buffer.concat(chunks).toString() || 'null'); } catch (_) { /* not JSON */ }
        resolve({ status: res.statusCode, json, ms: Number(process.hrtime.bigint() - t) / 1e6 });
      });
    });
    req.on('error', () => resolve({ status: 0, json: null, ms: Number(process.hrtime.bigint() - t) / 1e6 }));
    if (data) req.write(data); req.end();
  });
  const bad = {};
  const tally = (kind, r) => { if (r.status >= 200 && r.status < 300) { count.ok++; lat[kind].push(r.ms); } else if (r.status === 429) count.limited++; else { count.failed++; const k = kind + ' ' + r.status + (r.json && r.json.error ? ' ' + r.json.error : ''); bad[k] = (bad[k] || 0) + 1; } };

  // The streams. Each notes when a `change` frame arrives; the probe measures delivery.
  const pendingProbe = new Map();   // probe id -> posted-at (hrtime ms)
  let closing = false, lastProbeAt = 0;
  const streams = [];
  const openStream = (i) => new Promise((resolve) => {
    const req = http.request({ host: origin.hostname, port: origin.port, path: `/api/questions/session/${s.code}/stream?deviceId=${deviceOf(i)}`, agent: new http.Agent({ keepAlive: false }), headers: { 'x-forwarded-for': ipOf(i), accept: 'text/event-stream' } }, (res) => {
      if (res.statusCode !== 200) { count.refusedStreams++; res.resume(); return resolve(false); }
      count.connected++; streams.push(req);
      let seenFor = 0;   // the first change frame after each probe is its delivery; later ones are other people's questions
      res.on('data', (c) => { if (lastProbeAt && seenFor !== lastProbeAt && c.includes('event: change')) { seenFor = lastProbeAt; if (i % 10 === 0) lat.delivery.push(performance.now() - lastProbeAt); } });
      res.on('close', () => { if (!closing) count.dropped++; });
      resolve(true);
    });
    req.on('error', () => { if (!closing) { count.refusedStreams++; } resolve(false); });
    req.end();
  });

  const rss = { start: process.memoryUsage().rss, peak: 0 };
  const rssTimer = setInterval(() => { rss.peak = Math.max(rss.peak, process.memoryUsage().rss); }, 250);
  const tConnect = Date.now();
  for (let i = 0; i < N; i += 100) await Promise.all(Array.from({ length: Math.min(100, N - i) }, (_, k) => openStream(i + k)));
  const connectMs = Date.now() - tConnect;
  rss.afterConnect = process.memoryUsage().rss;

  // The Mac keeps the take alive: a ping every 5 s (host calls older than 20 s make the room lost, and questions stop).
  const macPing = setInterval(() => { mac.post('/api/cohost/' + s.teamCode + '/ping', {}, hk).catch(() => {}); }, 5000);

  // The workload: each client is a Poisson process per kind.
  const qids = [];
  let running = true;
  const loop = async (i, perMin, fn) => {
    if (perMin <= 0) return;
    const mean = 60000 / perMin;
    await sleep(Math.random() * mean);   // spread the first one
    while (running) { await fn(i); await sleep(-Math.log(1 - Math.random()) * mean); }
  };
  const clients = [];
  for (let i = 0; i < N; i++) {
    clients.push(loop(i, QPM, async () => { const r = await request('POST', `/api/questions/session/${s.code}/question`, ipOf(i), { text: 'Question number ' + Math.floor(Math.random() * 1e9) + ' from device ' + i, deviceId: deviceOf(i) }); tally('question', r); if (r.json && r.json.id) qids.push(r.json.id); }));
    clients.push(loop(i, VPM, async () => { if (!qids.length) return; const id = qids[Math.floor(Math.random() * qids.length)]; tally('vote', await request('POST', `/api/questions/question/${id}/vote`, ipOf(i), { deviceId: deviceOf(i) })); }));
    // Reaction bursts: in each 10 s window, one client in five taps three times.
    clients.push((async () => { while (running) { await sleep(10000 * Math.random()); if (!running) break; if (Math.random() < 0.2 * BURSTS) for (let k = 0; k < 3; k++) tally('react', await request('POST', `/api/questions/${s.code}/react`, ipOf(i), { emoji: ['👍', '🔥', '👏'][k % 3], device: 'device-' + String(i).padStart(8, '0') })); await sleep(10000); } })());
    // A page that polls /public now and then (a stream's reaction to a change is a re-read).
    clients.push(loop(i, 2, async () => { tally('public', await request('GET', `/api/questions/session/${s.code}/public?deviceId=${deviceOf(i)}`, ipOf(i))); }));
  }
  // The probe: a question every 2 s from a client of its own; the delay until a sampled stream sees `change`.
  const probe = (async () => { await sleep(1000); while (running) { lastProbeAt = performance.now(); tally('question', await request('POST', `/api/questions/session/${s.code}/question`, ipOf(N + 1), { text: 'probe ' + Date.now(), deviceId: deviceOf(N + 1) + '' })); await sleep(2000); } })();

  const t0 = Date.now();
  await sleep(SECONDS * 1000);
  running = false;
  rss.end = process.memoryUsage().rss; rss.peak = Math.max(rss.peak, rss.end);
  const droppedAtEnd = count.dropped;
  closing = true;
  for (const r of streams) r.destroy();
  clearInterval(rssTimer); clearInterval(clockTimer); clearInterval(macPing);
  agent.destroy();
  const mb = (b) => (b / 1048576).toFixed(0) + ' MB';
  console.log(`\nload-sim: ${N} audience streams, ${SECONDS} s, ${QPM} questions/min and ${VPM} votes/min each, reaction bursts x${BURSTS}`);
  console.log(`streams: connected ${count.connected}/${N} in ${connectMs} ms, refused ${count.refusedStreams}, dropped mid-run ${droppedAtEnd}`);
  console.log(`requests: ok ${count.ok}, rate-limited (429) ${count.limited}, failed ${count.failed}`);
  if (count.failed) console.log('  failures: ' + JSON.stringify(bad));
  for (const k of ['question', 'vote', 'react', 'public']) console.log(`  ${k.padEnd(9)} ${fmt(lat[k])}`);
  console.log(`  delivery  ${fmt(lat.delivery)}   (a question posted -> a change frame on a sampled stream)`);
  console.log(`rss: start ${mb(rss.start)}, after connect ${mb(rss.afterConnect)}, peak ${mb(rss.peak)}, end ${mb(rss.end)}   (this process also runs the simulated clients)`);
  await Promise.race([h.stop(), sleep(3000)]);
  void probe; void clients; void t0;
  process.exit(0);
}
main().catch((e) => { console.error(e); process.exit(1); });
