'use strict';
// A class joins one link: 40 made-up guests arriving within 55 s from one address, against local-server.js on
// 127.0.0.1, with a made-up Mac that has a call on and presses "Let all in" at 30 s and at 60 s: only those at the door
// at that press. Nothing leaves this machine. Usage: node scripts/guest-link/class-load.js
const { spawn, execFileSync } = require('node:child_process');
const path = require('node:path');
const R = require(path.join(__dirname, '../../server/short-link/site/room/rules.js'));

const GUESTS = 40, ARRIVE_MS = 55000, NAMED_CAP = 48, PRESSES_MS = [30000, 60000];
const CALL = 'https://us05web.zoom.us/j/81234567890?pwd=abc';
const wait = (ms) => new Promise((r) => setTimeout(r, ms));
const seconds = (ms) => (ms / 1000).toFixed(1);
const spread = (list) => { const s = [...list].sort((a, b) => a - b); return s.length ? `middle ${seconds(s[s.length >> 1])} s, worst ${seconds(s[s.length - 1])} s` : 'none'; };

(async () => {
  const server = spawn(process.execPath, [path.join(__dirname, 'local-server.js'), '0'], { stdio: ['ignore', 'pipe', 'inherit'] });
  const port = await new Promise((r) => server.stdout.on('data', (d) => { const m = /PORT (\d+)/.exec(d); if (m) r(m[1]); }));
  const base = `http://127.0.0.1:${port}/api/guests`;
  const call = async (at, { body, headers = {} } = {}) => {
    const got = await fetch(base + at, { method: body ? 'POST' : 'GET', body: body && JSON.stringify(body), headers });
    return { status: got.status, ...(await got.json().catch(() => ({}))) };
  };
  const version = { 'x-greenroom-version': '1.18.0' };
  const made = await call('/room', { body: {}, headers: version });
  const host = { ...version, 'x-room': made.id, 'x-host-key': made.hostKey };
  const asHost = (at, body) => call('/desk' + at, { body, headers: host });
  await asHost('/open', { title: 'Class', meetingURL: CALL, fresh: true });

  const used = () => { const [rss, time] = execFileSync('ps', ['-o', 'rss=,time=', '-p', String(server.pid)]).toString().trim().split(/\s+/);
    return { mb: Number(rss) / 1024, cpu: time.split(':').reduce((n, x) => n * 60 + Number(x), 0) }; };
  const before = used();
  let peak = before.mb, over = false, mostWaiting = 0, asked = 0;
  const turnedBack = {};
  const note = (what) => { turnedBack[what] = (turnedBack[what] || 0) + 1; };

  // The Mac: reads every second, keeps at most ten names, lets in one at a time.
  const door = new Map(), letIn = new Map();
  let after = 0, beat = 0;
  const reading = (async () => {
    while (!over) {
      if (beat++ % 20 === 19) await asHost('/open', { title: 'Class', meetingURL: CALL });
      for (const s of (await asHost('/signals?after=' + after)).signals || []) {
        after = s.seq;
        if (s.type === 'bye') door.delete(s.from);
        if (s.type !== 'knock') continue;
        if (door.size >= NAMED_CAP) { note('the Mac: busy'); await asHost('/signal', { to: s.from, type: 'busy' }); }
        else door.set(s.from, { admitted: false });
      }
      mostWaiting = Math.max(mostWaiting, [...door.values()].filter((g) => !g.admitted).length);
      peak = Math.max(peak, used().mb);
      await wait(1000);
    }
  })();
  // One press lets in the names shown then, all at once (the Mac sends each its own request).
  const refused = {}, pressed = [];
  const began = Date.now();
  const pressing = (async () => {
    for (const when of PRESSES_MS) {
      await wait(began + when - Date.now());
      const shown = [...door].filter(([, g]) => !g.admitted);
      pressed.push(shown.length);
      await Promise.all(shown.map(async ([ticket, g]) => {
        g.admitted = true;
        letIn.set(ticket, Date.now());
        const got = await asHost('/signal', { to: ticket, type: 'move', data: { url: CALL } });
        if (got.status !== 200) refused[got.status] = (refused[got.status] || 0) + 1;
      }));
    }
  })();

  // A page, as room.js does it while a call is on: looks, takes a ticket, knocks to come by the call, asks every 3 s.
  const toWaiting = [], toTold = [], whole = [];
  let gaveUp = 0;
  const page = async (i) => {
    await wait(Math.random() * ARRIVE_MS);
    const came = Date.now(), device = i.toString(16).padStart(32, '0');
    let shown = false, ticket = '';
    const ask = async (at, body) => { asked += 1; return call('/desk' + at, { body, headers: { 'x-room': made.id, ...(ticket ? { 'x-guest-ticket': ticket } : {}) } }); };
    const again = async (why) => {
      note(why);
      if (ticket) await ask('/signal', { type: 'bye' });
      ticket = '';
      await wait(R.BUSY_MS * (1 + Math.random() / 2));
    };
    while (Date.now() - came < 8 * 60000) {
      const room = await ask('');
      if (room.status === 429) { await again('429 looking'); continue; }
      const probe = await ask('/probe', { device });
      if (probe.status === 429) { await again(`429 probe (${probe.error})`); continue; }
      ticket = probe.ticket;
      const knock = await ask('/knock', { name: 'Guest ' + i, away: true });
      if (knock.status === 429) { await again(`429 knock (${knock.error})`); continue; }
      if (!shown) { shown = true; toWaiting.push(Date.now() - came); }
      let seen = 0;
      for (;;) {
        await wait(R.AWAY_POLL_MS);
        const got = await ask('/signals?after=' + seen);
        if (got.status === 429) { note('429 polling'); continue; }
        if (got.status !== 200) break;
        const signals = got.signals || [];
        if (signals.length) seen = signals[signals.length - 1].seq;
        if (signals.some((s) => s.type === 'move')) {
          toTold.push(Date.now() - letIn.get(ticket)); whole.push(Date.now() - came);
          await ask('/signal', { type: 'bye' });
          return;
        }
        if (signals.some((s) => s.type === 'busy')) break;
      }
      await again('sent back to try again');
    }
    gaveUp += 1;
  };

  await Promise.all(Array.from({ length: GUESTS }, (_, i) => page(i)));
  const took = Date.now() - began;
  over = true;
  await Promise.all([reading, pressing]);
  const at = used();
  server.kill();
  console.log(`${GUESTS} guests in ${ARRIVE_MS / 1000} s, Let all in at ${PRESSES_MS.map((t) => t / 1000).join(' s and ')} s: ${pressed.join(' and ')} names`);
  console.log(`  the Mac's requests refused: ${JSON.stringify(refused)}`);
  console.log(`  arriving to "waiting": ${spread(toWaiting)}`);
  console.log(`  Let in to told:        ${spread(toTold)}`);
  console.log(`  arriving to told:      ${spread(whole)}`);
  console.log(`  in: ${whole.length}, gave up: ${gaveUp}, all done after ${seconds(took)} s, most waiting at once: ${mostWaiting}, page requests: ${asked}`);
  console.log(`  server: ${before.mb.toFixed(0)} MB before, ${peak.toFixed(0)} MB at most, ${(at.cpu - before.cpu).toFixed(2)} s of processor (${((at.cpu - before.cpu) / (took / 1000) * 100).toFixed(1)}% of one core)`);
  console.log(`  turned back: ${JSON.stringify(turnedBack)}`);
})().catch((e) => { console.error(e); process.exit(1); });
