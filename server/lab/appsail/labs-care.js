'use strict';
// Looking after a laptop (docs/specs/lab-admin.md LA7) over the LabCare table: what the pages' routes (labs.js) and the laptops' calls
// (labs-agent.js) share. A request goes waiting -> started -> done or failed, or is cancelled or dropped. It is handed to a laptop once.
// Time is applied when the rows are read: there is no timer. Never log an email or an app's name.
const C = require('./labs-care-rules');
const L = require('./labs-rules');

const LATEST_URL = 'https://sibhimanyu.github.io/greenroom/lab/latest';   // docs/lab/latest, as published
const { num } = L;

function makeCare({ clock = Date.now, fetch = globalThis.fetch }) {
  const names = new Map();         // care_id -> {apps, until}: what a reset left open. Held here only, never written down
  let newest = { at: 0, value: null };

  // The newest agent version, or '' when it cannot be read: then nothing is behind and Update is not offered. Read at most every 10 minutes.
  function latest(now = clock()) {
    if (newest.value && now - newest.at < C.LATEST_EVERY) return newest.value;
    const read = async () => {
      try {
        const r = await fetch(LATEST_URL, { signal: AbortSignal.timeout(C.LATEST_WAIT), redirect: 'follow' });
        if (!r.ok) return '';
        const text = String(await r.text()).trim();
        return /^\d{1,5}\.\d{1,5}\.\d{1,5}$/.test(text) ? text : '';
      } catch (_) { return ''; }
    };
    newest = { at: now, value: read() };
    return newest.value;
  }

  // History: who, which laptop, what, and how it ended.
  const note = (v, row, name, result, who = row.by_email) => v.record(row.place, who, 'care', {
    laptop: row.laptop, name, verb: row.verb, result, ...(row.reason ? { reason: row.reason } : {}),
  });

  async function write(v, row, patch) {
    await v.lib.update('LabCare', row.id, patch);
    return { ...row, ...patch };
  }
  // Applies time to rows just read. `nameOf(laptop id)` words the History rows.
  async function settle(v, rows, nameOf, now) {
    const out = [];
    for (const row of rows) {
      const patch = C.lapsed(row, now);
      if (!patch) { out.push(row); continue; }
      const next = await write(v, row, patch);
      await note(v, next, nameOf(row.laptop), next.state);
      out.push(next);
    }
    return out;
  }
  // Every row of one laptop, newest first. Old finished ones are removed.
  async function ofLaptop(v, laptop, now) {
    const rows = await settle(v, await v.lib.select('LabCare', { laptop: laptop.laptop }), () => laptop.name, now);
    const keep = [];
    for (const r of rows) {
      if (!C.open(r) && num(r.asked_ms) < now - C.KEEP_CARE) await v.lib.remove('LabCare', r.id);
      else keep.push(r);
    }
    return keep.sort((a, b) => num(b.asked_ms) - num(a.asked_ms));
  }
  // What is waiting or started on a lab's laptops.
  async function openOfPlace(v, place, nameOf, now) {
    const rows = [...await v.lib.select('LabCare', { place, state: 'waiting' }), ...await v.lib.select('LabCare', { place, state: 'started' })];
    return (await settle(v, rows, nameOf, now)).filter(C.open);
  }

  // The booking running on this laptop now, if any.
  const running = async (v, laptop, now) => (await v.heldOf(laptop.place)).find((b) => b.laptop === laptop.laptop && num(b.starts) <= now && num(b.ends) > now) || null;

  // ---- LA15. The wake address and the network of a laptop: its row, or what this process heard where the row has no such column.
  const heard = new Map();         // laptop -> {mac, net}
  const saw = (laptop, said) => { heard.set(laptop, said); };
  const reachOf = (l) => ({ mac: l.wake_mac || '', net: l.net || '', ...(heard.get(l.laptop) || {}) });
  // The laptop of the lab that would send the wake signal for `target`: there, plugged in, and on the same network. null: none.
  function helperFor(linked, target, now) {
    const { mac, net } = reachOf(target);
    if (!mac || !net) return null;
    return linked.find((l) => {
      const h = C.readHealth(l.health);
      return l.laptop !== target.laptop && !L.asleep(l) && L.online(l, now) && !!h && h.care === 1 && h.on_battery === false && reachOf(l).net === net;
    }) || null;
  }
  // A screen to turn on (`runner` is the laptop itself) or a wake signal (`runner` sends it, for `target`). One of a kind waits at a time.
  async function reach(v, { place, runner, target = runner, verb, who, now }) {
    return v.lock('care:' + runner.laptop, async () => {
      const rows = await ofLaptop(v, runner, now);
      const same = rows.find((r) => C.open(r) && r.verb === verb && (r.target || r.laptop) === target.laptop);
      if (same) return { id: same.care_id };
      if (rows.filter((r) => num(r.asked_ms) > now - 60 * L.MINUTE).length >= C.PER_HOUR) return { status: 429, code: 'too_many', error: 'Too many requests for this laptop in the last hour. Try again later.' };
      const row = { care_id: L.newId(), place, laptop: runner.laptop, verb, state: 'waiting', by_email: who, asked_ms: now, expires_ms: now + C.waitsFor(verb), started_ms: 0, done_ms: 0, reason: '' };
      // Without the column the target is held here only.
      try { await v.lib.insert('LabCare', target === runner ? row : { ...row, target: target.laptop }); } catch (_) { await v.lib.insert('LabCare', row); }
      if (target !== runner) targets.set(row.care_id, target.laptop);
      await v.record(place, who, 'care', { laptop: target.laptop, name: target.name, verb, result: 'asked' });
      return { id: row.care_id };
    });
  }
  const targets = new Map();       // care_id -> laptop, where LabCare has no `target`
  // The last wake asked for this laptop: {state: 'trying' | 'failed'}, or null when none, or it is back.
  async function waking(v, target, now) {
    const rows = [...await v.lib.select('LabCare', { place: target.place, verb: 'wake' })]
      .filter((r) => (r.target || targets.get(r.care_id)) === target.laptop).sort((a, b) => num(b.asked_ms) - num(a.asked_ms));
    const r = rows[0];
    if (!r || num(r.asked_ms) < now - 5 * L.MINUTE || (num(target.seen) > num(r.asked_ms) && !L.asleep(target))) return null;
    if (r.state === 'waiting') return num(r.expires_ms) > now ? { state: 'trying' } : { state: 'failed' };
    if (r.state === 'started') return now - num(r.started_ms) < 2 * C.WAKE_WATCH ? { state: 'trying' } : { state: 'failed' };
    return r.state === 'done' && now - num(r.done_ms) < C.WAKE_WATCH ? { state: 'trying' } : { state: 'failed' };
  }

  // ---- a request from an admin. -> {id} | {status, code, error}
  async function ask(v, { place, laptop, verb, who, now }) {
    const no = (status, code, error) => ({ status, code, error });
    return v.lock('care:' + laptop.laptop, async () => {
      const health = C.readHealth(laptop.health);
      if (!health || health.care !== 1) return no(409, 'old_agent', 'This laptop’s agent cannot take requests yet.');
      if (verb === 'update') {
        const to = await latest(now);
        if (!to) return no(409, 'no_version', 'The newest version cannot be checked just now. Try again later.');
        if (!C.behind(laptop.version, to)) return no(409, 'newest', 'This laptop already has the newest version.');
      }
      const rows = (await ofLaptop(v, laptop, now)).filter((r) => !C.REACH.includes(r.verb));
      if (rows.some((r) => r.state === 'started')) return no(409, 'care_running', 'The laptop is busy with another request. Wait for it to finish.');
      // One update may wait, and one other request beside it.
      if (rows.some((r) => r.state === 'waiting' && (r.verb === 'update') === (verb === 'update'))) return no(409, 'care_waiting', 'A request is already waiting for this laptop.');
      if (verb !== 'update') {
        const booked = await running(v, laptop, now);
        if (booked && booked.email !== who) return no(409, 'in_use', 'Somebody has this laptop booked right now.');
        if (health.session && L.online(laptop, now)) return no(409, 'session', 'A session is running on this laptop.');
      }
      if (rows.filter((r) => num(r.asked_ms) > now - 60 * L.MINUTE).length >= C.PER_HOUR) return no(429, 'too_many', 'Too many requests for this laptop in the last hour. Try again later.');
      const row = { care_id: L.newId(), place, laptop: laptop.laptop, verb, state: 'waiting', by_email: who, asked_ms: now, expires_ms: now + C.waitsFor(verb), started_ms: 0, done_ms: 0, reason: '' };
      await v.lib.insert('LabCare', row);
      await note(v, row, laptop.name, 'asked');
      return { id: row.care_id };
    });
  }

  // ---- taking a waiting request back. -> {ok} | {status, code, error} | null (no such request of this laptop)
  async function cancel(v, { laptop, id, who, now }) {
    return v.lock('care:' + laptop.laptop, async () => {
      const found = (await v.lib.select('LabCare', { care_id: id, laptop: laptop.laptop }))[0];
      if (!found) return null;
      const [row] = await settle(v, [found], () => laptop.name, now);
      if (row.state === 'started') return { status: 409, code: 'started', error: 'The laptop already started it.' };
      if (row.state !== 'waiting') return { status: 409, code: 'not_waiting', error: 'It is not waiting any more.' };
      const next = await write(v, row, { state: 'cancelled', done_ms: now });
      await note(v, next, laptop.name, 'cancelled', who);
      return { ok: true };
    });
  }

  // ---- a laptop that left or was removed: nothing waits for it any more. History has the leaving itself, so no rows of their own.
  async function forget(v, laptop, now) {
    return v.lock('care:' + laptop.laptop, async () => {
      for (const r of (await v.lib.select('LabCare', { laptop: laptop.laptop })).filter(C.open)) await write(v, r, { state: 'cancelled', done_ms: now });
    });
  }

  // ---- what a `here` is answered with: one request, or null. Never while a session runs; while somebody else's booking runs only the
  // asker's own booking lets it through, and an update waits for the end.
  async function hand(v, laptop, health, now) {
    if (health.care !== 1) return null;
    return v.lock('care:' + laptop.laptop, async () => {
      const read = [...await v.lib.select('LabCare', { laptop: laptop.laptop, state: 'waiting' }), ...await v.lib.select('LabCare', { laptop: laptop.laptop, state: 'started' })];
      const rows = await settle(v, read, () => laptop.name, now);
      // LA15: a screen or a wake signal goes at once, also during a session, whatever else is running.
      const now1 = rows.find((r) => r.state === 'waiting' && C.REACH.includes(r.verb));
      if (now1) {
        const extra = now1.verb === 'wake' ? await macFor(v, now1.target || targets.get(now1.care_id)) : null;
        if (now1.verb !== 'wake' || extra) {
          await write(v, now1, { state: 'started', started_ms: now });
          return { id: now1.care_id, name: now1.verb, ...(extra ? { mac: extra } : {}) };
        }
      }
      if (health.session || rows.some((r) => r.state === 'started' && !C.REACH.includes(r.verb))) return null;
      const waiting = rows.filter((r) => r.state === 'waiting' && C.VERBS.includes(r.verb))
        .sort((a, b) => (a.verb === 'update') - (b.verb === 'update') || num(a.asked_ms) - num(b.asked_ms));
      if (!waiting.length) return null;
      const booked = await running(v, laptop, now);
      const row = waiting.find((r) => !booked || booked.email === r.by_email);
      if (!row) return null;
      await write(v, row, { state: 'started', started_ms: now });
      return { id: row.care_id, name: row.verb };
    });
  }

  // Only ever the address that laptop itself reported.
  const macFor = async (v, id) => { const l = id ? await v.one('LabLaptop', { laptop: id }) : null; return (l && reachOf(l).mac) || null; };

  // ---- what the laptop says about one. false: not a request of this laptop.
  async function did(v, laptop, { id, state, reason, left_open: left }, now) {
    return v.lock('care:' + laptop.laptop, async () => {
      const row = (await v.lib.select('LabCare', { care_id: id, laptop: laptop.laptop }))[0];
      if (!row) return false;
      // A late answer still counts after the server gave up waiting for it; a finished or cancelled request never changes.
      const late = row.state === 'failed' && row.reason === 'no_answer';
      if (!C.open(row) && !late) return true;
      if (state === 'started') {
        if (row.state === 'waiting') await write(v, row, { state: 'started', started_ms: now });
        return true;
      }
      if (state === 'busy') {
        if (late) return true;
        if (row.verb === 'update') { await write(v, row, { state: 'waiting', started_ms: 0 }); return true; }
        await note(v, await write(v, row, { state: 'dropped', done_ms: now, reason: 'busy' }), laptop.name, 'dropped');
        return true;
      }
      const next = await write(v, row, { state, done_ms: now, reason: state === 'failed' ? (C.REASONS.includes(reason) ? reason : 'other') : '' });
      const apps = row.verb === 'reset' ? C.leftOpen(left) : [];
      if (apps.length) names.set(row.care_id, { apps, until: now + C.LEFT_OPEN_MS });
      if (!C.REACH.includes(row.verb)) await note(v, next, laptop.name, state);
      return true;
    });
  }

  // The apps a reset left open, for an hour.
  function leftOpen(id, now) {
    for (const [k, x] of names) if (x.until <= now) names.delete(k);
    const x = names.get(id);
    return x ? x.apps : [];
  }

  return { latest, ofLaptop, openOfPlace, running, ask, cancel, forget, hand, did, leftOpen, reach, saw, reachOf, helperFor, waking };
}

module.exports = { makeCare, LATEST_URL };
