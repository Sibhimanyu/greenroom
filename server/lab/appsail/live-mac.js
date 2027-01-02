'use strict';
// Sessions of the Lab Mac app (docs/specs/lab-crew.md CR39; ../API-live.md): /api/labs/live/mac. One person, one laptop, over the same log,
// claims and upkeep as a web session (live.js hands them in), so bookings, roles, removal and "one use at a time" are the same rules. What
// differs: the Mac connects to the laptop itself, with a `mac` permit bound to its certificate. Never log a permit or a fingerprint.
const L = require('./labs-rules');
const F = require('./live-fold');
const C = require('./labs-care-rules');
const { mayUseLabs } = require('./lab-who');

const HEX64 = /^[0-9a-f]{64}$/;
const NAME = 'Mac session';

const out = (status, body) => ({ status, body });
const err = (status, error, code, extra = {}) => out(status, { error, code, ...extra });
const notFound = () => err(404, 'not found', 'not_found');
const notReady = () => err(503, 'Live sessions are not available yet.', 'not_ready');

// A certificate fingerprint, with or without colons and capitals, as 64 hex characters; else ''.
const fingerprintOf = (v) => { const s = typeof v === 'string' && v.length <= 95 ? v.replace(/:/g, '').toLowerCase() : ''; return HEX64.test(s) ? s : ''; };

function makeLiveMac({ log, permits, domains, rights, linkedLaptops, settle, system, tidy }) {
  // Why the Mac app cannot connect to this laptop, or ''.
  const unready = (laptop, now) => {
    if (!L.online(laptop, now)) return 'offline';
    const h = C.readHealth(laptop.health);
    if (!h || h.live !== 1 || !h.mac || !HEX64.test(laptop.tls_fp || '') || !laptop.bonjour_id) return 'old_agent';
    return L.missingOf(laptop, now).length ? 'permissions' : '';
  };
  // The Mac session on a laptop that belongs to this person, if that is what holds it.
  async function ownOn(v, place, laptop, me) {
    const id = (await log.held(v, place, { fresh: true })).get(laptop);
    if (!id) return '';
    const s = (await settle(v, id)).state;
    return s.mac && !s.ended && s.mac.user === me.userId ? id : '';
  }

  // The laptops this person may use now, over every lab of theirs.
  async function list({ v, me, who, now }) {
    const laptops = [];
    // Labs I am a member of, and labs where a booking of mine is held (LA9: a host has no member row).
    const places = [...await v.memberships(me), ...await v.bookingsOf(me, { state: 'held' })].map((x) => x.place);
    for (const id of new Set(places)) {
      const place = await v.place(id);
      if (!place) continue;
      const may = await rights(v, place, { user: me.userId, email: who });
      const linked = (await linkedLaptops(v, place.place)).filter((l) => may(l.laptop).may);
      if (!linked.length) continue;
      const held = await log.held(v, place.place, { fresh: true });
      for (const l of linked) {
        const id = held.get(l.laptop);
        const s = id ? (await settle(v, id)).state : null;
        const busy = !!s && !!s.n && !s.ended && s.laptops.has(l.laptop) && !(s.mac && s.mac.user === me.userId);
        const why = busy ? 'busy' : unready(l, now);
        laptops.push({ place: place.place, lab: place.name, laptop: l.laptop, name: l.name, kind: l.kind || '', online: L.online(l, now), ready: !why, why, ...L.missingField(l, now), until: may(l.laptop).until, bonjour: l.bonjour_id || '' });
      }
    }
    return out(200, { laptops: laptops.sort((a, b) => a.lab.localeCompare(b.lab) || a.name.localeCompare(b.name)) });
  }

  const permitFor = (ctx, id, laptop, fp) => {
    const now = ctx.now;
    return { permit: permits.sign('mac', { laptop, session: id, person: ctx.me.userId, role: 'host', fp }, now), expires: now + 2 * L.MINUTE };
  };

  async function start(ctx) {
    const { v, me, who, body, now } = ctx;
    const fp = fingerprintOf(body.fingerprint);
    if (!fp) return err(400, 'Which Mac?', 'bad_request');
    const place = await v.place(body.place);
    if (!place || !L.isId(body.laptop)) return notFound();
    if (!permits.ready) return notReady();
    const laptop = (await linkedLaptops(v, place.place)).find((l) => l.laptop === body.laptop);
    if (!laptop) return notFound();
    const may = await rights(v, place, { user: me.userId, email: who });
    if (!may(laptop.laptop).may) return err(409, 'You may not use that laptop now.', 'no_access');
    if (!L.online(laptop, now)) await v.freshen([laptop]);             // never refused as offline from what was held
    const why = unready(laptop, now);
    if (why) return err(409, { asleep: 'The laptop is asleep. Open its lid or press a key.', offline: 'The laptop has not been heard. Check that it is awake and has internet.', old_agent: 'The laptop needs a newer agent.', permissions: 'The laptop is missing a permission.' }[why], why, L.missingField(laptop, now));

    // A Mac app that was quit or crashed starts again: its own earlier session on this laptop gives way.
    const before = await ownOn(v, place.place, laptop.laptop, me);
    if (before) await finish(v, before);

    const id = L.newId();
    if (!await log.claim(v, place.place, laptop.laptop, id)) return err(409, 'The laptop is in another session.', 'busy');
    const letGo = () => log.release(v, place.place, laptop.laptop, id);
    let row = null;
    try {
      row = await v.lib.insert('LabLive', { live_id: id, place: place.place, state: 'open', host_email: who, started_ms: now, ended_ms: 0 });
      const first = await log.append(v, id, me.userId, (s) => (s.n ? null : {
        event: 'start',
        about: {
          place: place.place, lab: place.name, name: NAME, site: '', host: { user: me.userId, email: who, name: L.clean(me.name, L.NAME_MAX) },
          laptops: [{ laptop: laptop.laptop, name: laptop.name, kind: laptop.kind || '', key: laptop.public_key }], nightAt: F.nightAfter(now, body.tz), mac: { fp },
        },
      }));
      if (first.answer) { await letGo(); await v.lib.remove('LabLive', row.id); return first.answer; }
    } catch (e) {
      try { await letGo(); } catch (_) { /* found stale by the next start */ }
      try { if (row) await v.lib.remove('LabLive', row.id); } catch (_) { /* closed later: openSessions */ }
      throw e;
    }
    await log.touch(v, id, me.userId);
    return out(200, { session: id, ...permitFor(ctx, id, laptop.laptop, fp), laptop: { laptop: laptop.laptop, name: laptop.name, fingerprint: laptop.tls_fp, bonjour: laptop.bonjour_id } });
  }

  async function finish(v, id) {
    await system(v, id, (s) => (s.ended ? null : { event: 'end', about: { why: 'host' } }));
    await tidy(v, id);
  }

  // This person's Mac session, upkeep done; null for any other id.
  async function mine(ctx, id, { sweep = false } = {}) {
    const s = (await settle(ctx.v, id, { sweep })).state;
    return s.n && s.mac && s.mac.user === ctx.me.userId ? s : null;
  }
  // Why it is over, as the log says: 'time' the booking ran out, 'freed' or 'removed' or 'lab' access was taken away.
  // The upkeep may find a person who was just removed to be out of time: no longer a member is taken away.
  async function reasonOf(ctx, s) {
    return (s.left.length ? s.left[0].reason : s.reason) || 'host';
  }
  const over = (s) => s.ended || !s.laptops.size || [...s.laptops.values()].some((l) => l.finishing);

  async function state(ctx, id) {
    const s = await mine(ctx, id);
    if (!s) return notFound();
    if (over(s)) return out(200, { state: 'ended', reason: await reasonOf(ctx, s) });
    const seen = await log.seen(ctx.v, id);
    const connected = [...s.laptops.keys()].some((l) => ctx.now - (seen.get(l) || 0) < F.AWAY_MS);
    return out(200, { state: 'on', ready: s.macOn, connected });
  }

  async function renew(ctx, id) {
    const fp = fingerprintOf(ctx.body.fingerprint);
    const s = await mine(ctx, id, { sweep: true });
    if (!s) return notFound();
    if (over(s)) return err(409, 'The session has ended.', 'ended', { reason: await reasonOf(ctx, s) });
    if (fp !== s.mac.fp) return err(409, 'This Mac did not start the session.', 'other_mac');
    if (!permits.ready) return notReady();
    await log.touch(ctx.v, id, ctx.me.userId);
    return out(200, permitFor(ctx, id, [...s.laptops.keys()][0], fp));
  }

  async function end(ctx, id) {
    const s = await mine(ctx, id);
    if (!s) return notFound();
    if (!s.ended) await finish(ctx.v, id);
    return out(200, { ok: true });
  }

  // parts: what follows /api/labs/live/mac
  async function route(ctx, parts) {
    const { method, me } = ctx;
    if (!me.deviceId) return err(403, 'Only the Greenroom Lab app can do this.', 'forbidden');
    const [first, what] = parts;
    const wrong = () => err(405, 'method not allowed', 'method');
    if (!parts.length) return method === 'POST' ? start(ctx) : wrong();
    if (first === 'laptops' && parts.length === 1) return method === 'GET' ? list(ctx) : wrong();
    if (!L.isId(first)) return notFound();
    if (parts.length === 1) return method === 'GET' ? state(ctx, first) : wrong();
    if (parts.length === 2 && (what === 'renew' || what === 'end')) {
      if (method !== 'POST') return wrong();
      return what === 'renew' ? renew(ctx, first) : end(ctx, first);
    }
    return notFound();
  }

  // What the laptop of a Mac session is told (agentLive). `session: null`, so an agent that does not know `mac` sees none.
  async function forLaptop(v, laptop, body, id, s, now) {
    const l = s.laptops.get(laptop.laptop);
    if (!l || l.finishing || !mayUseLabs(s.starter.email, domains())) return { session: null, every: 5000 };
    if (body.mac_ready === id && !s.macOn) await system(v, id, (x) => (x.ended || x.macOn ? null : { event: 'macOn', about: { laptop: laptop.laptop } }));
    const order = permits.sign('macorder', { laptop: laptop.laptop, session: id, person: s.mac.user, role: 'host', fp: s.mac.fp }, now);
    return { session: null, every: 1000, mac: { id, ...(order ? { order } : {}) } };
  }

  return { route, forLaptop };
}

module.exports = { makeLiveMac };
