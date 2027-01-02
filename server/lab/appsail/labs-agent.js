'use strict';
// What a laptop's agent calls (docs/specs/lab-admin.md LA5, LA7): join, joined, confirm, here, did, leave, and for live sessions (../API-live.md)
// live and signal, which live.js answers once the signature is checked, and upload (recording-upload.js). No account and no cookie: only the signature of the laptop's own key.
// Only the answer to `here` carries a request, by name, from the fixed list of LA7.
// Never log a code, a key, a name or what a laptop reports.
const crypto = require('node:crypto');
const L = require('./labs-rules');
const C = require('./labs-care-rules');
const { makeLeaving } = require('./labs-leaving');
const { makeShared } = require('./lab-shared');
const { joinId } = require('./labs-codes');

const BODY_MAX = 8192;
const SIGNAL_BODY_MAX = 16384;     // one WebRTC description
const LIVE_CALLS_A_MINUTE = 3000;  // per address: live and signal, every second from each laptop in a session
// How long a laptop's row is held in memory for those two. A laptop removed or gone meanwhile is in no session: live.js lets go of it at once.
const LAPTOP_KEPT_MS = 60000;
const CALLS_A_MINUTE = 600;        // per address: a lab's laptops share one and ask every 3 seconds while joining
const JOINS_A_MINUTE = 10;         // per address
const MAX_JOINING = 500;           // codes live at once
const NONCES_MAX = 50000;
const HEX64 = /^[0-9a-f]{64}$/;
const POLLS = ['live', 'signal', 'joined'];
const MAC = /^[0-9a-f]{2}(:[0-9a-f]{2}){5}$/;
const WAKE_AHEAD_MS = 7 * 24 * 3600 * 1000;

const { num } = L;

function makeLabsAgent({ store, care, codes, live, status, uploads = null, env = process.env, clock = Date.now, deliver = null }) {
  const leaving = makeLeaving({ live, care, deliver, link: () => String(env.LAB_ORIGIN || '').replace(/\/+$/, '') + '/' });
  // What a signature is for: this server and no other. From the setting only, never from the request's Host header.
  const host = L.hostOf(env.LAB_ORIGIN);
  const hits = new Map();          // name -> [ms]
  const shared = makeShared({ clock });
  const nonces = new Map();        // fingerprint:nonce -> until
  const laptops = new Map();       // laptop id -> {row, linked, until}: a laptop in a session asks every second
  async function laptopRow(v, id, now) {
    const kept = laptops.get(id);
    if (kept && kept.until > now) return kept;
    const row = await v.one('LabLaptop', { laptop: id });
    if (!row) return null;
    if (laptops.size > 2000) laptops.clear();
    const next = { row, linked: row.state === 'linked' && !!(await v.place(row.place)), until: 0 };
    next.until = now + (next.linked ? LAPTOP_KEPT_MS : 10000);
    laptops.set(id, next);
    return next;
  }
  // The server's public key, for an agent that can run sessions to pin (API-live.md). Others are answered as they always were.
  const permitKey = (body) => (body.live === 1 && live.publicKey() ? { permit_key: live.publicKey() } : {});

  function allow(name, max, now) {
    const arr = (hits.get(name) || []).filter((t) => now - t < L.MINUTE);
    if (arr.length >= max) { hits.set(name, arr); return false; }
    arr.push(now); hits.set(name, arr);
    if (hits.size > 20000) hits.clear();
    return true;
  }
  // False when this nonce was used before. Kept as long as a request with it could pass the clock check.
  function fresh(key, now) {
    if (nonces.size >= NONCES_MAX) for (const [k, until] of nonces) if (until <= now) nonces.delete(k);
    if (nonces.get(key) > now) return false;
    if (nonces.size >= NONCES_MAX) nonces.clear();
    nonces.set(key, now + 2 * L.SKEW_MS);
    return true;
  }

  // The signed times of this process's last `here` and `asleep` from each laptop: the two calls may arrive in either order.
  const woken = new Map(), slept = new Map();

  async function handle({ method, path, req, headers = (req && req.headers) || {}, raw, ip = 'unknown', now = clock() }) {
    const m = /^\/api\/labs\/agent\/(join|joined|confirm|here|asleep|did|leave|live|signal|upload)\/?$/.exec(path || '');
    if (!m) return null;
    const answer = (status, body) => ({ status, body: { ...body, time: now } });
    const err = (status, error, code) => answer(status, { error, code });
    const badRequest = () => err(400, 'bad request', 'bad_request');
    const gone = () => err(404, 'That code is no longer waiting. Run the join command again.', 'expired');
    const what = m[1];
    try {
      if (method !== 'POST') return err(405, 'method not allowed', 'method');
      if (!host) return err(503, 'Labs are not available yet.', 'not_ready');
      const often = what === 'live' || what === 'signal';
      if (!(often ? allow('live:' + ip, LIVE_CALLS_A_MINUTE, now) : allow(ip, CALLS_A_MINUTE, now))) return err(429, 'Too many calls.', 'slow_down');
      const time = String(headers['x-lab-time'] || ''), nonce = String(headers['x-lab-nonce'] || ''), signature = headers['x-lab-signature'];
      if (!Buffer.isBuffer(raw) || raw.length > (what === 'signal' || what === 'upload' ? SIGNAL_BODY_MAX : BODY_MAX) || !/^[0-9]{1,16}$/.test(time) || !/^[0-9a-f]{32}$/.test(nonce)) return badRequest();
      let body;
      try { body = JSON.parse(raw.toString('utf8')); } catch (_) { return badRequest(); }
      if (!body || typeof body !== 'object') return badRequest();
      if (Math.abs(now - Number(time)) > L.SKEW_MS) return err(401, 'This computer’s clock is wrong. Set it and try again.', 'clock');

      // Checks the signature with a key and uses up the nonce: null when both are right, else the answer. This instance remembers every
      // nonce; one of a call that changes something is also written where the other instances see it. The polls are not: they come every
      // second, and one played again writes nothing new.
      const refused = async (key, fingerprint) => {
        if (!key || !L.signatureOk(key.key, { host, method, path, time, nonce, body: raw }, signature)) return err(401, 'bad signature', 'signature');
        const used = fingerprint + ':' + nonce;
        const ok = fresh(used, now) && (POLLS.includes(what) || await shared.once(v.lib, used, 2 * L.SKEW_MS));
        return ok ? null : err(401, 'used before', 'replay');
      };
      const v = store(req);

      if (what === 'join') {
        const key = L.parseKey(body.key);
        const name = L.clean(body.name, L.NAME_MAX);
        if (!key || body.fingerprint !== key.fingerprint || !name) return badRequest();
        const no = await refused(key, key.fingerprint);
        if (no) return no;
        if (!codes.ready) return err(503, 'Labs are not available yet.', 'not_ready');
        if (!allow('join:' + ip, JOINS_A_MINUTE, now)) return err(429, 'Too many calls.', 'slow_down');
        // The laptop's earlier code goes, and so do the ones that ran out.
        let live = 0;
        for (const j of await v.lib.select('LabJoin', {})) {
          if (num(j.expires) <= now || j.fingerprint === key.fingerprint) await v.lib.remove('LabJoin', j.id); else live++;
        }
        if (live >= MAX_JOINING) return err(429, 'Too many laptops are joining. Try again shortly.', 'slow_down');
        let code = '', hash = '';
        for (let i = 0; i < 10 && !code; i++) {
          const c = codes.make(), h = codes.hash(c);
          if (!(await v.lib.select('LabJoin', { code_hash: h })).length) { code = c; hash = h; }
        }
        if (!code) return err(503, 'Try again.', 'unavailable');
        const expires = now + L.CODE_MS;
        await v.lib.insert('LabJoin', {
          code_hash: hash, fingerprint: key.fingerprint, public_key: key.der64, name, kind: L.clean(body.kind, L.NAME_MAX), os: L.clean(body.os, L.NAME_MAX),
          version: L.clean(body.version, 40), expires, place: '', state: 'waiting', tries: 0,
        });
        return answer(200, { code, expires });
      }

      if (what === 'joined' || what === 'confirm') {
        const fingerprint = typeof body.fingerprint === 'string' && HEX64.test(body.fingerprint) ? body.fingerprint : '';
        if (!fingerprint || (what === 'confirm' && typeof body.yes !== 'boolean')) return badRequest();
        return await v.lock('join:' + fingerprint, async () => {
          const row = (await v.lib.select('LabJoin', { fingerprint }))[0];
          if (!row) return what === 'joined' ? answer(200, { state: 'expired' }) : gone();
          const no = await refused(L.parseKey(row.public_key), fingerprint);
          if (no) return no;
          const live = num(row.expires) > now;
          const place = live && row.place ? await v.place(row.place) : null;
          if (what === 'joined') {
            if (live && row.state === 'waiting') return answer(200, { state: 'waiting' });
            return answer(200, live && row.state === 'claimed' && place ? { state: 'claimed', lab: place.name } : { state: 'expired' });
          }
          const said = await confirm(v, row, place, body.yes, answer, gone, now);
          if (said.body.laptop) Object.assign(said.body, permitKey(body));
          return said;
        });
      }

      if (what === 'did' && !(L.isId(body.id) && C.ANSWERS.includes(body.state))) return badRequest();
      if (often) {
        const known = L.isId(body.laptop) ? await laptopRow(v, body.laptop, now) : null;
        if (!known) return err(404, 'not found', 'not_found');
        const no = await refused(L.parseKey(known.row.public_key), known.row.fingerprint);
        if (no) return no;
        if (!known.linked) return answer(200, { state: 'removed' });
        if (what === 'live') return answer(200, { state: 'linked', ...(await live.agentLive(v, known.row, body)) });
        const wrong = await live.agentSignal(v, known.row, body);
        return wrong ? err(wrong.status, wrong.error, wrong.code) : answer(200, { state: 'linked' });
      }

      // here, did, leave, upload: a laptop that is in a lab, or was. Rows are never deleted, so an id that is not there is not one of ours.
      const laptop = L.isId(body.laptop) ? await v.one('LabLaptop', { laptop: body.laptop }) : null;
      if (!laptop) return err(404, 'not found', 'not_found');
      const no = await refused(L.parseKey(laptop.public_key), laptop.fingerprint);
      if (no) return no;
      const linked = laptop.state === 'linked' && !!(await v.place(laptop.place));
      if (!linked) return answer(200, { state: 'removed' });
      if (what === 'upload') {
        const r = await uploads.agent(v, laptop, body, req);
        return answer(r.status, { state: 'linked', ...r.body });
      }
      if (what === 'asleep') {
        // One signed before a `here` that has already arrived is old news.
        if ((woken.get(laptop.laptop) || 0) < Number(time)) {
          slept.set(laptop.laptop, Number(time));
          try { await v.lib.update('LabLaptop', laptop.id, { asleep: Number(time) }); } catch (_) { /* the column is not there yet */ }
          live.laptopSleeps(laptop.laptop, true);
        }
        return answer(200, { state: 'linked' });
      }
      if (what === 'here') {
        woken.set(laptop.laptop, Math.max(woken.get(laptop.laptop) || 0, Number(time)));
        const since = Math.max(num(laptop.asleep), slept.get(laptop.laptop) || 0);
        if (since && Number(time) > since) {
          slept.delete(laptop.laptop);
          if (num(laptop.asleep)) await v.lib.update('LabLaptop', laptop.id, { asleep: 0 });
          live.laptopSleeps(laptop.laptop, false);
        }
        const version = L.clean(body.version, 40);
        const health = C.parseHealth(body);
        // CR42: into the cache; into the row only when it says something new or the row is old.
        await status.here(laptop, { version, health, now }, (patch) => v.lib.update('LabLaptop', laptop.id, patch));
        // CR39: its TLS certificate and Bonjour name, for the Mac app. Apart again, and only when they change.
        const tls = typeof body.tls === 'string' && HEX64.test(body.tls) ? body.tls : '';
        const bonjour = L.clean(body.bonjour, 64);
        if (tls && bonjour && (laptop.tls_fp !== tls || laptop.bonjour_id !== bonjour)) {
          try { await v.lib.update('LabLaptop', laptop.id, { tls_fp: tls, bonjour_id: bonjour }); } catch (_) { /* the columns are not there yet */ }
        }
        // LA15: its wake address and which network it is on (a hash of the address it calls from). Shown to nobody, logged nowhere.
        const wake = String((body.health && body.health.wake_mac) || '').toLowerCase();
        if (MAC.test(wake) && ip !== 'unknown') {
          const net = crypto.createHash('sha256').update('net:' + ip).digest('hex').slice(0, 32);
          care.saw(laptop.laptop, { mac: wake, net });
          if (laptop.wake_mac !== wake || laptop.net !== net) {
            try { await v.lib.update('LabLaptop', laptop.id, { wake_mac: wake, net }); } catch (_) { /* the columns are not there yet */ }
          }
        }
        // LA7 "never during a test": a session holding the laptop counts, whatever the agent says.
        const held = health.care === 1 && !!(await live.holds(v, laptop.place, laptop.laptop));
        const next = await care.hand(v, { ...laptop, seen: now }, held ? { ...health, session: true } : health, now);
        // LA15: stay on while plugged in unless an admin said no; and when its bookings begin, to wake itself before them.
        const starts = (await v.heldOf(laptop.place)).filter((b) => b.laptop === laptop.laptop && num(b.starts) > now && num(b.starts) < now + WAKE_AHEAD_MS)
          .map((b) => num(b.starts)).sort((a, b) => a - b).slice(0, 5);
        return answer(200, { state: 'linked', ...(next ? { do: next } : {}), ...(num(laptop.stay_off) === 1 ? { stay_online: false } : {}), ...(starts.length ? { wake_before: starts } : {}), ...permitKey(body) });
      }
      if (what === 'did') {
        const known = await care.did(v, laptop, body, now);
        return known ? answer(200, { state: 'linked' }) : err(404, 'not found', 'not_found');
      }
      await leaving.laptopLeaves(v, laptop, { what: 'laptop_left', now, req });
      laptops.delete(laptop.laptop);
      return answer(200, { state: 'removed' });
    } catch (e) {
      console.error('labs agent error', what, e && (e.code || e.name) ? e.code || e.name : 'unknown');
      return { status: 503, body: { error: 'Try again later.', code: 'unavailable' } };
    }
  }

  // The yes or no on the laptop, after an admin typed its code. Only a yes makes the laptop.
  async function confirm(v, row, place, yes, answer, gone, now) {
    const mine = async () => (await v.lib.select('LabLaptop', { fingerprint: row.fingerprint, state: 'linked' }))
      .sort((a, b) => num(a.created) - num(b.created) || (a.laptop < b.laptop ? -1 : 1));
    if (!place) return gone();
    if (row.state === 'joined' && yes) {                     // the same yes again: its answer was lost
      const have = (await mine()).find((l) => l.place === place.place);
      return have ? answer(200, { laptop: have.laptop }) : gone();
    }
    if (row.state !== 'claimed') return gone();
    if (!yes) {
      await v.lib.update('LabJoin', row.id, { state: 'refused' });
      return answer(200, { state: 'refused' });
    }
    // A laptop belongs to one lab: whatever it was before ends here.
    for (const old of await mine()) {
      await leaving.laptopLeaves(v, old, { what: 'laptop_left', now, req: v.req });
      laptops.delete(old.laptop);
    }
    await v.lib.insert('LabLaptop', {
      laptop: L.newId(), place: place.place, name: row.name, kind: row.kind || '', os: row.os || '', version: row.version || '',
      fingerprint: row.fingerprint, public_key: row.public_key, seen: now, state: 'linked', created: now,
    });
    // Two servers may both have added it: the first stays.
    const [kept, ...extra] = await mine();
    for (const l of extra) await v.lib.update('LabLaptop', l.id, { state: 'removed' });
    await v.lib.update('LabJoin', row.id, { state: 'joined' });
    await v.record(place.place, '', 'laptop_added', { laptop: kept.laptop, name: kept.name });
    return answer(200, { laptop: kept.laptop });
  }

  return { handle, joinId };
}

module.exports = { makeLabsAgent, BODY_MAX, SIGNAL_BODY_MAX };
