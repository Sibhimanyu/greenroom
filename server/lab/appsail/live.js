'use strict';
// Live sessions (docs/specs/lab-crew.md CR11 to CR35): everything under /api/labs/live for the pages, the laptops' two calls (handed over by
// labs-agent.js once it has checked the signature), and what the rest of labs tells a session (freed, removed). The requests and answers are
// written out in ../API-live.md; the rules of the log are live-fold.js, the tables live-log.js. Who is calling is only ever the account the
// SERVER signed in. Never log an email, a name, a title, chat, a note, a permit or a key.
const crypto = require('node:crypto');
const F = require('./live-fold');
const L = require('./labs-rules');
const C = require('./labs-care-rules');
const M = require('./labs-mail');
const { mayUseLabs, labDomains } = require('./lab-who');
const { fromOurPage } = require('./auth');
const { originOf } = require('./sessions');
const { makeLiveMac } = require('./live-mac');

const API = '/api/labs/live';
const WRITES_A_MINUTE = 240;
const SIGNALS_A_MINUTE = 600;
const SWEEP_MS = 15000;            // how often a session's laptops are checked against the bookings and roles
const EMPTY_MS = 5 * 60000;          // an open session with no line in its log this long after it was made is what a failed start left
const SIGNAL_LIFE = 60000;
const SIGNAL_MAX = 8000;
const SIGNALS_WAITING = 40;
const SIGNALS_AN_ANSWER = 5;
const KINDS = ['offer', 'answer', 'address'];
const WORDS_AT_ONCE = 100;         // CR42: messages emptied when a session ends or an upload does; the sweep takes the rest
const WORDS_A_SWEEP = 500;
const SESSIONS_A_SWEEP = 20;

const out = (status, body) => ({ status, body });
const err = (status, error, code, extra = {}) => out(status, { error, code, ...extra });
const ok = (body = { ok: true }) => out(200, body);
const notFound = () => err(404, 'not found', 'not_found');
const bad = (error) => err(400, error, 'bad_request');
const wrongMethod = () => err(405, 'method not allowed', 'method');
const over = () => err(409, 'The session has ended.', 'ended');
const notYours = () => err(403, 'Your role in this session cannot do that.', 'role');
const gone = () => err(409, 'That laptop is not in this session.', 'gone');
const noWorkDrive = () => err(409, 'The host has not connected WorkDrive: recordings cannot start.', 'host_workdrive');
const noUpload = () => err(409, 'The host has not allowed uploads to WorkDrive: recordings cannot start.', 'host_upload');
const finishing = () => err(409, 'That laptop is being handed back: nothing new starts on it.', 'finishing');
const notRecording = () => err(409, 'That laptop is not recording.', 'not_recording');
const noSection = () => err(409, 'That section was removed.', 'no_section');
const notReady = () => err(503, 'Live sessions are not available yet.', 'not_ready');

const { num } = L;

function makeLive({ auth, store, log, permits, env = process.env, clock = Date.now, deliver = null, mayUpload = async () => true, statuses = async () => new Map(), care = null }) {
  const domains = () => labDomains(env.LAB_EMAIL_DOMAINS);
  const link = (req, id) => (String(env.LAB_ORIGIN || '').replace(/\/+$/, '') || originOf(req)) + '/live/?id=' + id;
  const hits = new Map();          // name -> [ms]
  function tooMany(name, max, now) {
    const arr = (hits.get(name) || []).filter((t) => now - t < L.MINUTE);
    if (arr.length >= max) { hits.set(name, arr); return true; }
    arr.push(now); hits.set(name, arr);
    if (hits.size > 20000) hits.clear();
    return false;
  }

  async function mail({ req, me, to, kind, lab, id, tz, laptop = '' }) {
    let sent = null;
    try {
      const content = M.mailFor(kind, { lab, by: me.name || me.email, link: link(req, id), tz, laptop });
      sent = deliver ? await deliver({ req, me, to, what: 'lab', quiet: true, content }) : null;
    } catch (_) { sent = null; }
    return !!sent && sent.mail === 'sent';
  }

  // ---- what a session needs of the lab's own tables
  const linkedLaptops = (v, place) => v.lib.select('LabLaptop', { place, state: 'linked' });
  // Whose time a laptop is (CR6, LA9): a booking of theirs running now, or being owner or admin and nobody else's booking. -> {may, until}
  async function rights(v, place, person) {
    const now = clock();
    const member = (await v.members(place.place)).find((m) => (m.user_id ? String(m.user_id) === String(person.user) : L.lower(m.email) === person.email)) || null;
    const held = await v.heldOf(place.place);
    const running = held.filter((b) => num(b.starts) <= now && num(b.ends) > now);
    const may = mayUseLabs(person.email, domains());
    const admin = L.isAdmin(L.roleOf(place, member));
    return (laptop) => {
      const here = running.filter((b) => b.laptop === laptop);
      const mine = here.filter((b) => L.isTheirs(b, person.user, person.email));
      if (may && mine.length) return { may: true, until: Math.max(...mine.map((b) => num(b.ends))) };
      // LA13: on it with no booking, who has it next is said (within a day).
      const next = held.filter((b) => b.laptop === laptop && num(b.starts) > now && num(b.starts) < now + L.DAY).sort((a, b) => num(a.starts) - num(b.starts))[0];
      return { may: may && admin && !here.length, until: 0, ...(next ? { next: { starts: num(next.starts), name: next.name || next.email } } : {}) };
    };
  }

  // ---- the session's own upkeep: there are no timers, so whoever looks first settles what time and the lab have changed
  const system = (v, id, decide) => log.append(v, id, '', decide);
  const lastHeard = (seen, l) => Math.max(seen.get(l.laptop) || 0, l.rec.at || 0);

  async function outOf(v, id, laptop, why, by = '') {
    const r = await system(v, id, (s) => (!s.ended && s.laptops.has(laptop) ? { event: 'out', about: { laptop, why, by } } : null));
    if (r.wrote) await log.release(v, r.c.state.place, laptop, id);
  }
  // Ended sessions keep nothing beside their log.
  async function tidy(v, id) {
    const c = log.entry(id, clock());
    if (c.tidied || !c.state.ended) return;
    const row = await v.one('LabLive', { live_id: id });
    if (row && row.state === 'open') await v.lib.update('LabLive', row.id, { state: 'ended', host_email: c.state.host, ended_ms: c.state.ended });
    await log.clear(v, id, c.state.place);
    c.tidied = true;
    await tried(() => scrub(v, id, WORDS_AT_ONCE));
  }

  // ---- CR42: the words leave the log once their recording is checked in WorkDrive (live-fold.js removable). The row of each message stays,
  // with its number; only its text is emptied. Safe to do twice, and by two servers at once.
  async function scrub(v, id, max) {
    const s = (await log.refresh(v, id, { fresh: true })).state;
    const done = [];
    try {
      // CR49: private messages go the moment the session has ended, all of them; the rest as CR42 says.
      for (const n of [...(s.ended ? s.private.map((m) => m.n) : []), ...F.removable(s, clock()).slice(0, max)]) {
        for (const row of await v.lib.select('LabLiveEvent', { slot: id + ':' + n })) {
          if (row.event !== 'say' && row.event !== 'psay') continue;
          const about = JSON.parse(row.about);
          if (about.text) await v.lib.update('LabLiveEvent', row.id, { about: JSON.stringify({ ...about, text: '' }) });
        }
        done.push(n);
      }
    } finally {
      // So that a server holding the log in memory lets go of them too.
      if (done.length) await system(v, id, () => ({ event: 'blank', about: { ns: done } }));
    }
    return done.length;
  }
  // The words can wait: what asked for this has done its own work.
  const tried = async (fn) => { try { await fn(); } catch (e) { console.error('lab words not removed', e && (e.code || e.name) ? e.code || e.name : 'unknown'); } };
  // A recording's files are checked in WorkDrive (recording-upload.js). The fact must be written: a failure is the caller's.
  async function filed(v, id, laptop, take, upto, till) {
    await system(v, id, (s) => { const f = s.filed.get(laptop + ':' + take); return f && f.upto >= upto && f.till >= till ? null : { event: 'filed', about: { laptop, take, upto, till } }; });
    await tried(() => scrub(v, id, WORDS_AT_ONCE));
  }

  async function settle(v, id, { sweep = false } = {}) {
    const c = await log.refresh(v, id);
    const s = c.state;
    if (!s.n) return c;
    if (s.ended) { await tidy(v, id); return c; }
    const now = clock();

    if (sweep || now - c.sweptAt >= SWEEP_MS) {
      c.sweptAt = now;
      const place = await v.place(s.place);
      if (!place) await system(v, id, (x) => (x.ended ? null : { event: 'end', about: { why: 'lab' } }));
      else {
        const linked = await linkedLaptops(v, s.place);
        c.next ||= new Map();
        c.until ||= new Map();
        c.missing = new Map(linked.map((x) => [x.laptop, { missing: L.missingOf(x, now), version: x.version, asleep: L.asleep(x), free: lowDisk(x, now), reach: L.reachField(x, now), quiet: !!(C.readHealth(x.health) || {}).microphone }]));
        for (const x of linked) if ('asleep' in x) sleeps.delete(x.laptop);   // the row is newer than what this process was told
        const may = await rights(v, place, s.starter);
        for (const l of [...s.laptops.values()]) {
          if (!linked.some((x) => x.laptop === l.laptop)) { await outOf(v, id, l.laptop, 'removed'); continue; }
          const right = may(l.laptop), allowed = right.may;
          if (allowed && !right.until && right.next) c.next.set(l.laptop, right.next); else c.next.delete(l.laptop);
          if (allowed && right.until) c.until.set(l.laptop, right.until); else c.until.delete(l.laptop);
          if (!allowed && !l.finishing) await system(v, id, (x) => { const y = x.laptops.get(l.laptop); return !x.ended && y && !y.finishing ? { event: 'finishing', about: { laptop: l.laptop, why: 'time' } } : null; });
          if (allowed && l.finishing === 'time') await system(v, id, (x) => { const y = x.laptops.get(l.laptop); return !x.ended && y && y.finishing === 'time' ? { event: 'stay', about: { laptop: l.laptop } } : null; });
        }
      }
    }
    if (s.ended) { await tidy(v, id); return c; }

    // An order to record that was never confirmed is withdrawn: a laptop that comes back later does not begin by surprise.
    for (const l of [...s.laptops.values()]) {
      if (l.rec.state !== 'starting' || now - l.rec.at < F.ORDER_MS) continue;
      await system(v, id, (x) => { const y = x.laptops.get(l.laptop); return !x.ended && y && y.rec.state === 'starting' && clock() - y.rec.at >= F.ORDER_MS ? { event: 'recOff', about: { laptop: l.laptop, take: y.rec.take, problem: 'no_answer' } } : null; });
    }

    // A laptop being handed back leaves once its recording is saved (or nothing has been heard of it for a long while).
    for (const l of [...s.laptops.values()]) {
      if (!l.finishing) continue;
      if (F.recording(l) && now - lastHeard(await log.seen(v, id), l) < F.SILENT_MS) continue;
      await outOf(v, id, l.laptop, l.finishing);
    }
    if (!s.laptops.size) await system(v, id, (x) => (!x.ended && !x.laptops.size ? { event: 'end', about: { why: 'laptops' } } : null));

    // CR14: nobody connected for 30 minutes, or overnight; never during a recording.
    const due = async (x, fresh) => {
      const seen = await log.seen(v, id, { fresh });
      if ([...x.laptops.values()].some((l) => F.recording(l) && clock() - lastHeard(seen, l) < F.SILENT_MS)) return '';
      const last = Math.max(x.started, ...[...x.crew.values()].map((p) => (p.user && seen.get(p.user)) || 0));
      if (clock() >= x.nightAt) return 'night';
      return clock() - last >= F.IDLE_END ? 'idle' : '';
    };
    if (!s.ended && await due(s, false)) {
      await system(v, id, async (x) => { const why = !x.ended && await due(x, true); return why ? { event: 'end', about: { why } } : null; });
    }
    if (s.ended) await tidy(v, id);
    return c;
  }

  // Every open session of a lab, or of all.
  async function openSessions(v, place = '') {
    const rows = await v.lib.select('LabLive', place ? { place, state: 'open' } : { state: 'open' });
    const list = [];
    for (const row of rows) {
      let c = await settle(v, row.live_id);
      // Left by a start that could not write its first line: nothing is in it, and nothing ever will be.
      if (!c.state.n && clock() - num(row.started_ms) >= EMPTY_MS) {
        c = await log.refresh(v, row.live_id, { fresh: true });
        if (!c.state.n) await v.lib.remove('LabLive', row.id);
      }
      if (c.state.n && !c.state.ended) list.push({ id: row.live_id, s: c.state });
    }
    return list;
  }

  // ---- what a page is shown. Nothing here moves by itself, so that `h` changes only when something did.
  const personOf = (s, email) => ({ email, name: (s.crew.get(email) || {}).name || '' });
  const hereAt = (seen, c, now) => !!c && !!c.user && now - (seen.get(c.user) || 0) < F.AWAY_MS;
  const hostAway = (s, seen, now) => !hereAt(seen, s.crew.get(s.host), now) && now - Math.max(s.hostAt, s.started) >= F.AWAY_MS;

  // LA10: what a laptop of the session misses, as the last sweep read it. `askable`: those of Accessibility and Input Monitoring the page may
  // ask for. An agent before 0.1.15 takes only screen, camera and mic from the web, and is told apart by its version.
  function permissionsOf(was, laptop) {
    const x = was && was.get(laptop);
    if (!x || !x.missing.length) return {};
    const askable = x.version && !C.behind(x.version, '0.1.15') ? x.missing.filter((k) => k === 'accessibility' || k === 'input') : [];
    return { missing: x.missing, ...(askable.length ? { askable } : {}) };
  }
  // The bytes free on a laptop that is running out, from its last `here` (a laptop warns its own recorder at the same figure).
  const DISK_LOW = 10e9;
  const lowDisk = (laptop, now) => {
    const h = L.online(laptop, now) ? C.readHealth(laptop.health) : null;
    return h && h.disk_free !== undefined && h.disk_free <= DISK_LOW ? h.disk_free : undefined;
  };
  // A laptop that has just said it sleeps, or woken (labs-agent.js), before the session reads its row again.
  const sleeps = new Map();
  const laptopSleeps = (laptop, yes) => { sleeps.set(laptop, yes); };
  const isAsleep = (missing, laptop) => (sleeps.has(laptop) ? sleeps.get(laptop) : !!(missing && missing.get(laptop) && missing.get(laptop).asleep));
  function snapshot(id, s, seen, me, now, missing, next, until) {
    const role = F.roleOf(s, me);
    const rank = { host: 0, operator: 1, moderator: 2 };
    const crew = [...s.crew.values()].map((c) => ({ email: c.email, name: c.name, role: F.roleOf(s, c.email), here: hereAt(seen, c, now), ...(c.email === s.starter.email ? { starter: true } : {}) }))
      .sort((a, b) => rank[a.role] - rank[b.role] || a.email.localeCompare(b.email));
    const laptops = [...s.laptops.values()].map((l) => {
      const last = seen.get(l.laptop) || 0, asleep = isAsleep(missing, l.laptop), connected = !asleep && now - last < F.LAPTOP_AWAY_MS;
      const control = F.controlOf(l, now), ask = F.askOf(l, now), talk = F.talkOf(l, now);
      return {
        laptop: l.laptop, name: l.name, kind: l.kind || '', ...(l.key ? { key: l.key } : {}), connected, ...(asleep ? { asleep: true } : {}), ...(missing && missing.get(l.laptop) && missing.get(l.laptop).free !== undefined ? { freeBytes: missing.get(l.laptop).free } : {}), lostAt: connected ? 0 : last, tester: l.tester, round: l.round, ...(connected ? { ...permissionsOf(missing, l.laptop), ...((missing && missing.get(l.laptop) && missing.get(l.laptop).reach) || {}) } : {}), ...(until && until.get(l.laptop) ? { until: until.get(l.laptop) } : {}), ...(next && next.get(l.laptop) ? { next: me === s.starter.email ? next.get(l.laptop) : { starts: next.get(l.laptop).starts } } : {}),
        rec: { state: l.rec.state, take: l.rec.take, since: l.rec.since, problem: l.rec.problem, ...(l.rec.state === 'starting' ? { asked: l.rec.at } : {}) },
        ...(F.recording(l) ? { sections: sectionsNow(s, l) } : {}),
        control: control ? { ...personOf(s, control.email), until: control.at + F.CONTROL_IDLE } : null,
        ask: ask ? personOf(s, ask.email) : null, talk: talk ? personOf(s, talk.email) : null, finishing: l.finishing, ...(l.access ? { access: true } : {}),
      };
    });
    const knocks = [...s.knocks.values()].filter((k) => k.state === 'asked').map((k) => ({ email: k.email, name: k.name, at: k.at }));
    return {
      session: id, place: s.place, lab: s.lab, name: s.name, website: s.site, started: s.started,
      you: { email: me, role, starter: me === s.starter.email, mayTakeOver: role === 'operator' && hostAway(s, seen, now), mayTakeBack: me === s.starter.email && s.host !== me },
      host: { ...personOf(s, s.host), away: hostAway(s, seen, now) },
      crew, ...(role === 'host' ? { knocks } : {}), laptops,
      left: s.left.map((x) => ({ laptop: x.laptop, name: x.name, reason: x.reason, ...(x.access ? { access: true } : {}), ...(role === 'host' && x.by ? { by: x.by } : {}), at: x.at })),
    };
  }
  // The sections of the recording being made, with where each begins in it, in seconds, as far as the server knows when it began.
  const sectionsNow = (s, l) => {
    const take = F.takeOf(s, l.laptop, l.rec.take);
    return take && l.rec.since ? take.sections.map((m) => ({ id: m.id, n: m.n, name: F.sectionName(m), from: Math.max(0, m.at - l.rec.since) / 1000 })) : [];
  };
  const everyOf = (s, now) => (now - s.changedAt < L.MINUTE || [...s.laptops.values()].some((l) => F.recording(l) || F.talkOf(l, now)) ? 1000 : 3000);
  const takesOf = (s) => s.takes.filter((t) => t.started).map(({ round, owner, sections, made, ...t }) => ({ ...t, owner: { email: owner.email, name: owner.name } }));
  // Recordings go to the host's WorkDrive (CR15), so none starts for a host who has not connected it.
  const hasWorkDrive = async (v, user) => !!user && (await v.lib.select('WorkDriveLink', { user_id: String(user) })).length > 0;
  // What `who` has not seen yet: the crew's, and the private ones they sent or were sent (CR49).
  const messagesSince = (s, n, who) => [...s.messages, ...s.private.filter((m) => m.email === who || m.to.email === who)].filter((m) => m.n > n).sort((a, b) => a.n - b.n);
  // After the end (CR15): the starter, the last host and whoever owns a recording, unless they were removed.
  const mayKeep = (s, who) => s.crew.has(who) && (who === s.starter.email || who === s.host || takesOf(s).some((t) => t.owner.email === who));
  // Where each finished recording is on its way to WorkDrive (CR40). The link to it is for its owner alone: nobody else may open it.
  async function withUploads(req, id, s, takes, who) {
    const map = await statuses(req, id, s.takes.filter((t) => t.started && t.ended));
    return takes.map((t) => {
      const u = map.get(t.take);
      if (!u) return t;
      const { recording, ...shown } = u;
      return { ...t, upload: recording && t.owner.email === who ? { ...shown, recording } : shown };
    });
  }
  const endedView = async (id, s, who, req) => ({ session: id, place: s.place, lab: s.lab, name: s.name, started: s.started, ended: s.ended, reason: s.reason, takes: await withUploads(req, id, s, takesOf(s), who) });
  // What somebody gets once it is over: all of it for the starter and the last host, the fact alone for the crew.
  const afterEnd = async (id, s, who, req) => (mayKeep(s, who) ? ok({ ended: await endedView(id, s, who, req) }) : s.crew.has(who) ? ok({ ended: {} }) : notFound());

  // A crew member who is looking: their account is noted the first time, and that they are here.
  async function arrive(v, id, c, me, who) {
    const mine = c.state.crew.get(who);
    if (mine.user !== me.userId) {
      await log.append(v, id, me.userId, (s) => { const x = s.crew.get(who); return !s.ended && x && x.user !== me.userId ? { event: 'seen', about: { email: who, user: me.userId, name: L.clean(me.name, L.NAME_MAX) } } : null; });
    }
    await log.touch(v, id, me.userId);
  }

  async function answerFull({ v, me, who, now, req }, id, c, since, h) {
    const s = c.state;
    const state = snapshot(id, s, await log.seen(v, id), who, now, log.entry(id, now).missing, log.entry(id, now).next, log.entry(id, now).until);
    const finished = takesOf(s).filter((t) => t.ended);
    if (finished.length) state.recordings = await withUploads(req, id, s, finished, who);
    const mine = crypto.createHash('sha1').update(JSON.stringify(state)).digest('hex').slice(0, 16);
    return { n: s.n, h: mine, every: everyOf(s, now), now, ...(mine === h ? {} : { state }), items: messagesSince(s, since, who) };
  }

  async function view(ctx, id) {
    const c = await settle(ctx.v, id);
    const s = c.state;
    if (!s.n) return notFound();
    if (s.ended) return afterEnd(id, s, ctx.who, ctx.req);
    if (s.crew.has(ctx.who)) {
      await arrive(ctx.v, id, c, ctx.me, ctx.who);
      return ok(await answerFull(ctx, id, c, 0, ''));
    }
    // Somebody with the link who is not crew: what to ask for, and nothing more (CR27).
    const k = s.knocks.get(ctx.who);
    if (k && k.state === 'removed') return notFound();
    return ok({ session: id, you: k ? k.state : 'outside', name: s.name, lab: s.lab, host: (s.crew.get(s.host) || {}).name || '' });
  }

  async function changes(ctx, id) {
    const { v, me, who, query } = ctx;
    const c = await settle(v, id);
    const s = c.state;
    if (!s.n) return notFound();
    if (s.ended) return afterEnd(id, s, who, ctx.req);
    if (!s.crew.has(who)) return notFound();
    await arrive(v, id, c, me, who);
    const since = Number(query.since);
    const body = await answerFull(ctx, id, c, Number.isSafeInteger(since) && since > 0 ? since : 0, String(query.h || ''));
    if (query.signals === '1' || query.got) {
      const got = new Set(String(query.got || '').split(',').filter(L.isId));
      const mine = (await log.signals(v, id)).filter((x) => x.direction === 'page' && x.person === me.userId && s.laptops.has(x.laptop));
      await log.drop(v, id, mine.filter((x) => got.has(x.signal_id)));
      body.signals = mine.filter((x) => !got.has(x.signal_id)).map((x) => ({ id: x.signal_id, laptop: x.laptop, conn: x.conn, kind: x.kind, data: x.about }));
    }
    return ok(body);
  }

  async function fullLog({ v, who, now }, id) {
    const c = await settle(v, id);
    const s = c.state;
    if (!s.n || !(s.ended ? mayKeep(s, who) : s.crew.has(who))) return notFound();
    const talk = s.talks.map((t, i) => {
      const l = s.laptops.get(t.laptop);
      return { ...t, to: t.to || Math.min(now, l && l.talk && l.talk.span === i ? l.talk.until : now) };
    });
    const takes = takesOf(s).map((t) => ({ ...t, tasks: F.sectionTasks((F.takeOf(s, t.laptop, t.take) || {}).sections, t.started, t.ended || now) }));
    return ok({ items: s.messages, talk, takes });
  }

  // ---- the list, and starting one
  async function mine({ v, me, who }) {
    const sessions = [];
    for (const { id, s } of await openSessions(v)) {
      if (s.mac || !s.crew.has(who)) continue;      // the Mac app's own, no page for it
      sessions.push({ session: id, place: s.place, lab: s.lab, name: s.name, host: (s.crew.get(s.host) || {}).name || '', role: F.roleOf(s, who), started: s.started, laptops: [...s.laptops.values()].map((l) => l.name) });
    }
    return ok({ sessions });
  }

  // Why a laptop cannot be put in a session, or ''.
  const unready = (laptop, now) => {
    if (L.asleep(laptop)) return 'asleep';
    if (!L.online(laptop, now)) return 'offline';
    const health = C.readHealth(laptop.health);
    if (!health || health.live !== 1) return 'old_agent';
    return L.missingOf(laptop, now).length ? 'permissions' : '';
  };
  async function startable({ v, me, who, query, now, req: ctxReq }) {
    const place = await v.place(query.place);
    if (!place) return notFound();
    const may = await rights(v, place, { user: me.userId, email: who });
    const busy = await log.held(v, place.place, { fresh: true });
    const open = new Set((await openSessions(v, place.place)).flatMap(({ s }) => [...s.laptops.keys()]));
    const laptops = (await linkedLaptops(v, place.place)).filter((l) => may(l.laptop).may).map((l) => {
      const why = busy.has(l.laptop) && open.has(l.laptop) ? 'busy' : unready(l, now);
      return { laptop: l.laptop, name: l.name, kind: l.kind || '', online: L.online(l, now), ready: !why, why, ...(me.deviceId ? { bonjour: l.bonjour_id || '', mac: takesMac(l) } : {}), ...L.missingField(l, now), until: may(l.laptop).until, ...(may(l.laptop).next ? { next: may(l.laptop).next } : {}) };
    }).sort((a, b) => a.name.localeCompare(b.name));
    // So that the start page can say that nothing can be recorded yet.
    const workdrive = await hasWorkDrive(v, me.userId);
    return ok({ laptops, workdrive, uploads: workdrive && !!(await mayUpload(me.userId, ctxReq)) });
  }

  async function start(ctx) {
    const { v, me, who, body, now, req } = ctx;
    const place = await v.place(body.place);
    if (!place) return notFound();
    const name = L.clean(body.name, L.NAME_MAX);
    if (!name) return bad('Give the session a name.');
    const site = F.website(body.website);
    if (site === null) return bad('The website must be a web address (http or https), with no user name or password in it.');
    const wanted = L.parseLaptops(body.laptops, F.MAX_LAPTOPS);
    if (wanted.error) return bad(wanted.error);
    if (!wanted.value.length) return bad('Choose at least one laptop.');
    const crew = body.crew === undefined ? [] : body.crew;
    if (!Array.isArray(crew) || crew.length > F.MAX_CREW) return bad(`At most ${F.MAX_CREW} people in the crew.`);
    const invited = new Map();
    for (const person of crew) {
      const email = L.memberEmail(person && person.email, domains());
      if (!email) return bad('Use email addresses of your company.');
      if (!F.ROLES.includes(person.role)) return bad('Crew are operators or moderators.');
      if (email !== who) invited.set(email, person.role);
    }
    if (!permits.ready) return notReady();

    const linked = await linkedLaptops(v, place.place);
    const chosen = wanted.value.map((id) => linked.find((l) => l.laptop === id));
    if (chosen.some((l) => !l)) return notFound();
    const may = await rights(v, place, { user: me.userId, email: who });
    const denied = wanted.value.filter((id) => !may(id).may);
    if (denied.length) return err(409, 'You may not use every one of those laptops now.', 'no_access', { laptops: denied });
    await v.freshen(chosen.filter((l) => !L.online(l, now)));          // never refused as offline from what was held
    const NOT_READY = { asleep: 'A laptop is asleep. Open its lid or press a key.', offline: 'A laptop has not been heard. Check that it is awake and has internet.', old_agent: 'A laptop needs a newer agent for live sessions.', permissions: 'A laptop is missing a permission.' };
    for (const why of Object.keys(NOT_READY)) {
      const list = chosen.filter((l) => unready(l, now) === why).map((l) => l.laptop);
      if (list.length) return err(409, NOT_READY[why], why, { laptops: list });
    }

    const id = L.newId();
    const claimed = [];
    let row = null;
    const letGo = async () => { for (const l of claimed) await log.release(v, place.place, l, id); };
    try {
      const busy = [];
      for (const l of chosen) {
        if (await log.claim(v, place.place, l.laptop, id)) claimed.push(l.laptop); else busy.push(l.laptop);
      }
      if (busy.length) { await letGo(); return err(409, 'A laptop is in another session.', 'busy', { laptops: busy }); }
      row = await v.lib.insert('LabLive', { live_id: id, place: place.place, state: 'open', host_email: who, started_ms: now, ended_ms: 0 });
      const host = { user: me.userId, email: who, name: L.clean(me.name, L.NAME_MAX) };
      const first = await log.append(v, id, me.userId, (s) => (s.n ? null : {
        event: 'start',
        about: {
          place: place.place, lab: place.name, name, site, host,
          laptops: chosen.map((l) => ({ laptop: l.laptop, name: l.name, kind: l.kind || '', key: l.public_key })), nightAt: F.nightAfter(now, body.tz),
        },
      }));
      // Refused (too long for one line of the log): no session, and nothing is held.
      if (first.answer) { await letGo(); await v.lib.remove('LabLive', row.id); return first.answer; }
    } catch (e) {
      try { await letGo(); } catch (_) { /* found stale by the next start */ }
      try { if (row) await v.lib.remove('LabLive', row.id); } catch (_) { /* closed later: openSessions */ }
      throw e;
    }
    await log.touch(v, id, me.userId);
    // LA15: starting a session turns a dark screen on by itself.
    for (const l of chosen) if (L.reachField(l, now).screenOff) await screenOn(v, place.place, l, who, now);
    let all = true;
    for (const [email, role] of invited) {
      await log.append(v, id, me.userId, () => ({ event: 'invite', about: { email, role } }));
      if (!await mail({ req, me, to: email, kind: 'invited', lab: place.name, id, tz: body.tz })) all = false;
    }
    return ok(invited.size ? { session: id, mail: all ? 'sent' : 'not_sent' } : { session: id });
  }

  // LA15. The session goes on whether or not it can be asked.
  const screenOn = async (v, place, laptop, who, now) => { try { if (care) await care.reach(v, { place, runner: laptop, verb: 'screen_on', who, now }); } catch (_) { /* asked again by hand */ } };
  async function wakeScreen(ctx, id) {
    let place = '';
    const r = await act(ctx, id, (s, role) => (role !== 'host' ? { answer: notYours() } : onLaptop(s, ctx.body.laptop, () => { place = s.place; return done(); })));
    if (!place) return r.answer;
    const laptop = (await linkedLaptops(ctx.v, place)).find((l) => l.laptop === ctx.body.laptop);
    if (!laptop) return gone();
    if (!L.reachField(laptop, clock()).screenOff) return err(409, 'Its screen is on already.', 'screen_on');
    await screenOn(ctx.v, place, laptop, ctx.who, clock());
    return ok();
  }

  // ---- everything a crew member does: checked against the log as it is at that moment. `then(s, role, now)` answers {event, about} or {answer}.
  async function act(ctx, id, then, { sweep = false } = {}) {
    const { v, me, who } = ctx;
    const c = await settle(v, id, { sweep });
    if (!c.state.n) return { answer: notFound() };
    if (c.state.crew.has(who) && !c.state.ended) await arrive(v, id, c, me, who);
    const r = await log.append(v, id, me.userId, async (s, now) => {
      if (!s.crew.has(who)) return { answer: notFound() };
      if (s.ended) return { answer: over() };
      return then(s, F.roleOf(s, who), now);
    });
    await tidy(v, id);
    return r;
  }
  const answerOf = async (p, body) => { const r = await p; return r.answer || ok(body); };
  const done = () => ({ answer: ok() });

  // One laptop of the session that may still be worked on.
  const onLaptop = (s, id, then) => {
    const l = L.isId(id) ? s.laptops.get(id) : null;
    if (!l) return { answer: gone() };
    return l.finishing === 'freed' ? { answer: finishing() } : then(l);
  };

  // ---- sections (LW9, CR38): Host and Operator, on a laptop that is recording
  const nameOf = (v) => (typeof v === 'string' && v.length <= F.SECTION_NAME_MAX ? L.clean(v, F.SECTION_NAME_MAX) : null);
  const badName = () => bad(`A name of at most ${F.SECTION_NAME_MAX} characters.`);

  async function addSection(ctx, id) {
    const { laptop, all, ago = 0 } = ctx.body;
    const name = ctx.body.name === undefined ? '' : nameOf(ctx.body.name);
    if (name === null) return badName();
    if (all !== true && !L.isId(laptop)) return bad('Which laptop?');
    if (typeof ago !== 'number' || !(ago >= 0)) return bad('How long ago was that?');
    const pressed = ctx.now - Math.min(ago, F.MAX_AGO);       // the server's time when the request came, less a slow request's delay
    let wanted = [];                                          // {laptop, take, at}
    const near = (take, at) => take.sections.reduce((best, m) => (Math.abs(m.at - at) < F.DOUBLE_MS && (!best || Math.abs(m.at - at) < Math.abs(best.at - at)) ? m : best), null);
    const r = await act(ctx, id, (s, role) => {
      if (!F.mayOperate(role)) return { answer: notYours() };
      let list;
      if (all === true) list = [...s.laptops.values()].filter((l) => l.rec.state === 'on' && l.finishing !== 'freed');
      else {
        const l = s.laptops.get(laptop);
        if (!l) return { answer: gone() };
        if (l.finishing === 'freed') return { answer: finishing() };
        list = l.rec.state === 'on' ? [l] : [];
      }
      if (!list.length) return { answer: notRecording() };
      wanted = list.map((l) => ({ laptop: l.laptop, take: l.rec.take, at: Math.max(l.rec.since, pressed) }));
      const fresh = wanted.filter((x) => !near(F.takeOf(s, x.laptop, x.take), x.at));   // pressed twice, or two people at once: one
      if (fresh.some((x) => { const t = F.takeOf(s, x.laptop, x.take); return t.sections.length >= F.MAX_SECTIONS || t.made >= F.SECTIONS_EVER; })) {
        return { answer: err(409, 'This recording has as many sections as it can hold.', 'full') };
      }
      return fresh.length ? { event: 'secAdd', about: { on: fresh, ...(name ? { name } : {}) } } : done();
    });
    if (r.answer && r.answer.status !== 200) return r.answer;
    const sections = [];
    for (const x of wanted) {
      const take = F.takeOf(r.c.state, x.laptop, x.take), m = take && near(take, x.at);
      if (m) sections.push({ laptop: x.laptop, take: x.take, id: m.id, n: m.n });
    }
    return ok({ ok: true, sections });
  }

  // Rename or remove: `sections` names them, one a recording. Those whose recording is over are left; with none left, that is the answer.
  function changeSections(ctx, id, what) {
    const list = ctx.body.sections;
    if (!Array.isArray(list) || !list.length || list.length > F.MAX_LAPTOPS
      || !list.every((x) => x && L.isId(x.laptop) && Number.isInteger(x.take) && Number.isInteger(x.id))) return bad('Which section?');
    const name = what === 'rename' ? nameOf(ctx.body.name) : '';
    if (name === null) return badName();
    return answerOf(act(ctx, id, (s, role) => {
      if (!F.mayOperate(role)) return { answer: notYours() };
      const on = [];
      let recording = 0, found = 0;
      for (const { laptop, take, id: section } of list) {
        const l = s.laptops.get(laptop);
        if (!l || l.finishing === 'freed' || !F.recording(l) || l.rec.take !== take) continue;
        recording++;
        const m = F.takeOf(s, laptop, take).sections.find((y) => y.id === section);
        if (!m) continue;
        found++;
        if (what === 'remove' || F.sectionName({ n: m.n, name }) !== F.sectionName(m)) on.push({ laptop, take, id: section });
      }
      if (!recording) return { answer: notRecording() };
      if (what === 'rename' && !found) return { answer: noSection() };
      if (!on.length) return done();                                        // already so
      return what === 'remove' ? { event: 'secDel', about: { on } } : { event: 'secName', about: { on, name } };
    }));
  }

  const WRITES = {
    section: (ctx, id) => {
      const what = ctx.body.do;
      if (what === 'add') return addSection(ctx, id);
      return what === 'rename' || what === 'remove' ? changeSections(ctx, id, what) : bad('What about a section?');
    },
    crew: (ctx, id) => invite(ctx, id),
    ask: (ctx, id) => knock(ctx, id),
    answer: (ctx, id) => answerKnock(ctx, id),
    leave: (ctx, id) => answerOf(act(ctx, id, (s, role) => {
      if (role === 'host') return { answer: err(409, 'The host ends the session instead of leaving it.', 'role') };
      if (ctx.who === s.starter.email) return { answer: err(409, 'You started this session: the laptops are yours. You cannot leave it.', 'role') };
      return { event: 'remove', about: { email: ctx.who, left: true } };
    })),
    host: (ctx, id) => {
      const what = ctx.body.do;
      if (what !== 'takeover' && what !== 'takeback') return bad('Take over, or take back?');
      return answerOf(act(ctx, id, async (s, role, now) => {
        if (s.host === ctx.who) return done();
        if (what === 'takeback') return ctx.who === s.starter.email ? { event: 'host', about: { email: ctx.who } } : { answer: notYours() };
        if (role !== 'operator') return { answer: notYours() };
        const seen = await log.seen(ctx.v, id, { fresh: true });
        if (!hostAway(s, seen, now)) return { answer: err(409, 'The host is connected.', 'not_away') };
        return { event: 'host', about: { email: ctx.who } };
      }));
    },
    tester: (ctx, id) => {
      const label = L.clean(ctx.body.label, F.LABEL_MAX);
      if (!label) return bad('Give the tester a name.');
      return answerOf(act(ctx, id, (s, role) => (!F.mayOperate(role) ? { answer: notYours() } : onLaptop(s, ctx.body.laptop, (l) => (l.tester === label ? done() : { event: 'tester', about: { laptop: l.laptop, label } })))));
    },
    next: (ctx, id) => {
      if (!Number.isInteger(ctx.body.round)) return bad('Which tester is there now?');
      const label = L.clean(ctx.body.label, F.LABEL_MAX);
      return answerOf(act(ctx, id, (s, role) => (!F.mayOperate(role) ? { answer: notYours() } : onLaptop(s, ctx.body.laptop, (l) => {
        if (l.finishing) return { answer: finishing() };
        if (l.round !== ctx.body.round) return { answer: err(409, 'Somebody else already moved on to the next tester.', 'changed') };
        return { event: 'next', about: { laptop: l.laptop, label } };
      })), { sweep: true }));
    },
    record: (ctx, id) => {
      const wanted = L.parseLaptops(ctx.body.laptops, F.MAX_LAPTOPS);
      const on = ctx.body.on, camera = ctx.body.camera, microphone = ctx.body.microphone;
      if (wanted.error || !wanted.value.length || typeof on !== 'boolean') return bad('Which laptops, and on or off?');
      if (camera !== undefined && typeof camera !== 'boolean') return bad('With the camera or without?');
      if (microphone !== undefined && typeof microphone !== 'boolean') return bad('With the microphone or without?');
      if (on && !permits.ready) return notReady();
      // The bookings are looked at again first, so that one that has just run out starts nothing.
      return answerOf(act(ctx, id, async (s, role, now) => {
        if (!F.mayOperate(role)) return { answer: notYours() };
        const seen = await log.seen(ctx.v, id);
        const change = [];
        for (const laptop of wanted.value) {
          const l = s.laptops.get(laptop);
          if (!l) return { answer: gone() };
          if (!on) { if (F.recording(l) && l.rec.state !== 'stopping') change.push(laptop); continue; }
          if (l.finishing) return { answer: finishing() };
          if (l.rec.state === 'stopping') return { answer: err(409, 'The last recording is still being saved.', 'stopping') };
          if (F.recording(l)) continue;
          if (isAsleep(log.entry(id, now).missing, laptop) || now - (seen.get(laptop) || 0) >= F.LAPTOP_AWAY_MS) return { answer: err(409, 'That laptop has not been heard. Check that it is awake and has internet.', 'offline', { laptops: [laptop] }) };
          // An older agent would record the microphone all the same: nothing starts instead.
          const known = log.entry(id, now).missing;
          if (microphone === false && !(known && known.get(laptop) && known.get(laptop).quiet)) return { answer: err(409, 'That laptop needs a newer agent to record without the microphone.', 'old_agent', { laptops: [laptop] }) };
          change.push(laptop);
        }
        if (!change.length) return done();
        if (!on) {
          const unanswered = change.filter((x) => now - s.laptops.get(x).rec.at >= F.UNANSWERED_MS || now - (seen.get(x) || 0) >= F.LAPTOP_AWAY_MS);
          return { event: 'rec', about: { laptops: change, on, ...(unanswered.length ? { unanswered } : {}) } };
        }
        // The server's own idea of the host, at this number of the log: never anything the page sent.
        const host = s.crew.get(s.host) || {};
        if (!await hasWorkDrive(ctx.v, host.user)) return { answer: noWorkDrive() };
        // And they are uploaded with the host's create-only permission (CR40).
        if (!await mayUpload(host.user, ctx.req)) return { answer: noUpload() };
        return { event: 'rec', about: { laptops: change, on, owner: { email: s.host, user: host.user, name: host.name }, ...(camera === false ? { camera } : {}), ...(microphone === false ? { microphone } : {}) } };
      }, { sweep: on }));
    },
    control: (ctx, id) => {
      const what = ctx.body.do;
      if (!['take', 'ask', 'yes', 'no', 'release', 'use'].includes(what)) return bad('What about the control?');
      return answerOf(act(ctx, id, (s, role, now) => (!F.mayOperate(role) ? { answer: notYours() } : onLaptop(s, ctx.body.laptop, (l) => {
        const holder = F.controlOf(l, now), mineNow = !!holder && holder.email === ctx.who;
        const event = (w) => ({ event: 'control', about: { laptop: l.laptop, do: w, email: ctx.who } });
        const held = () => ({ answer: err(409, holder ? 'Somebody else has control.' : 'You do not have control.', 'held', holder ? { by: personOf(s, holder.email).name } : {}) });
        if (what === 'take') return mineNow ? done() : holder && role !== 'host' ? held() : event('take');
        if (what === 'ask') {
          if (mineNow) return done();
          if (!holder) return event('take');
          const asked = F.askOf(l, now);
          if (asked) return asked.email === ctx.who ? done() : { answer: err(409, 'Somebody else is already asking.', 'asked') };
          return event('ask');
        }
        if (what === 'release') return mineNow ? event('release') : done();
        if (!mineNow) return held();
        if (what === 'use') return now - holder.at < 20000 ? done() : event('use');
        return F.askOf(l, now) ? event(what) : done();
      }))));
    },
    talk: (ctx, id) => {
      const on = ctx.body.on;
      if (typeof on !== 'boolean') return bad('Talking or not?');
      return answerOf(act(ctx, id, (s, role, now) => {
        const l = L.isId(ctx.body.laptop) ? s.laptops.get(ctx.body.laptop) : null;
        if (!l) return { answer: gone() };
        const talking = F.talkOf(l, now);
        const event = { event: 'talk', about: { laptop: l.laptop, email: ctx.who, on } };
        if (!on) return l.talk && l.talk.email === ctx.who ? event : done();
        if (l.finishing === 'freed') return { answer: finishing() };
        if (talking && talking.email !== ctx.who) return { answer: err(409, 'Somebody else is talking.', 'talking', { by: personOf(s, talking.email).name }) };
        return talking && talking.until - now > 6000 ? done() : event;
      }));
    },
    say: (ctx, id) => {
      const { kind, laptop } = ctx.body;
      if (kind !== 'chat' && kind !== 'note') return bad('Chat or note?');
      if (typeof ctx.body.text !== 'string' || ctx.body.text.length > F.TEXT_MAX) return bad(`At most ${F.TEXT_MAX} characters.`);
      const text = L.clean(ctx.body.text, F.TEXT_MAX);
      // The Mac app's quick tags (LabTagRules.swift): a note only, and with a tag it needs no words.
      const tag = ctx.body.tag === undefined ? '' : String(ctx.body.tag);
      if (tag && (kind !== 'note' || !Object.hasOwn(F.TAGS, tag))) return bad('A note is marked Confused, Bug, Quote or Delight.');
      if (!text && !tag) return bad('Write something.');
      const to = ctx.body.to === undefined ? '' : L.lower(ctx.body.to);
      if (to && (kind !== 'chat' || to === ctx.who)) return bad(to === ctx.who ? 'Write to somebody else.' : 'Notes are for everyone.');
      return answerOf(act(ctx, id, (s) => {
        if (!to && !s.laptops.has(laptop) && !s.left.some((x) => x.laptop === laptop)) return { answer: gone() };
        if (to && !s.crew.has(to)) return { answer: err(409, 'They are not in the session.', 'not_crew') };
        if (s.messages.length + s.private.length >= F.MAX_MESSAGES) return { answer: err(409, 'This session has as many messages as it can hold.', 'full') };
        return to ? { event: 'psay', about: { to, text, email: ctx.who } } : { event: 'say', about: { kind, laptop, text: text || F.TAGS[tag], email: ctx.who, ...(tag ? { tag, ...(text ? {} : { bare: true }) } : {}) } };
      }));
    },
    end: async (ctx, id) => {
      const r = await act(ctx, id, (s, role) => (role === 'host' ? { event: 'end', about: { why: 'host' } } : { answer: notYours() }));
      // Ending twice is fine for whoever could have ended it.
      if (r.answer && r.answer.body.code === 'ended') return r.c.state.host === ctx.who ? ok() : r.answer;
      return r.answer || ok();
    },
    signal: (ctx, id) => signal(ctx, id),
    permit: (ctx, id) => permit(ctx, id),
    'mac-permit': (ctx, id) => macPermit(ctx, id),
    'screen-on': (ctx, id) => wakeScreen(ctx, id),
  };

  async function invite(ctx, id) {
    const { me, body, req } = ctx;
    const email = L.memberEmail(body.email, domains());
    if (!email) return bad('Use an email address of your company.');
    if (!F.ROLES.includes(body.role)) return bad('Crew are operators or moderators.');
    let lab = '';
    const r = await act(ctx, id, (s, role) => {
      if (role !== 'host') return { answer: notYours() };
      if (s.crew.has(email)) return { answer: err(409, 'They are in the session already.', 'already') };
      if (s.crew.size > F.MAX_CREW) return { answer: err(409, 'The crew is full.', 'full') };
      lab = s.lab;
      return { event: 'invite', about: { email, role: body.role } };
    });
    if (r.answer) return r.answer;
    const sent = await mail({ req, me, to: email, kind: 'invited', lab, id, tz: body.tz });
    return ok({ ok: true, mail: sent ? 'sent' : 'not_sent' });
  }

  // Change a role or remove somebody (the host's).
  async function member(ctx, id, remove) {
    const role = ctx.body.role, email = L.lower(ctx.body.email);
    if (!remove && !F.ROLES.includes(role)) return bad('Crew are operators or moderators.');
    return answerOf(act(ctx, id, (s, mineRole) => {
      if (mineRole !== 'host') return { answer: notYours() };
      const target = s.crew.get(email);
      if (!target) return { answer: notFound() };
      if (email === ctx.who || email === s.starter.email) return { answer: err(409, 'The host and whoever started the session cannot be changed.', 'role') };
      if (remove) return { event: 'remove', about: { email, name: target.name } };
      return target.role === role ? done() : { event: 'role', about: { email, role } };
    }));
  }

  async function knock(ctx, id) {
    const { v, me, who } = ctx;
    await settle(v, id);
    const r = await log.append(v, id, me.userId, (s) => {
      if (!s.n || s.ended) return { answer: notFound() };
      if (s.crew.has(who)) return { answer: ok({ you: 'in' }) };
      const k = s.knocks.get(who);
      if (k && k.state === 'asked') return { answer: ok({ you: 'asked' }) };
      if (k && k.times >= F.KNOCKS_EACH) return { answer: err(409, 'The host has not let you in.', 'declined') };
      if ([...s.knocks.values()].filter((x) => x.state === 'asked').length >= F.MAX_KNOCKS) return { answer: err(409, 'Too many people are waiting.', 'full') };
      return { event: 'knock', about: { email: who, user: me.userId, name: L.clean(me.name, L.NAME_MAX) } };
    });
    return r.answer || ok({ you: 'asked' });
  }

  async function answerKnock(ctx, id) {
    const { yes, role } = ctx.body;
    const email = L.lower(ctx.body.email);
    if (typeof yes !== 'boolean' || (yes && !F.ROLES.includes(role))) return bad('Let them in as what?');
    return answerOf(act(ctx, id, (s, mineRole) => {
      if (mineRole !== 'host') return { answer: notYours() };
      const k = s.knocks.get(email);
      if (!k || k.state !== 'asked') return { answer: notFound() };
      if (!yes) return { event: 'decline', about: { email } };
      if (s.crew.size > F.MAX_CREW) return { answer: err(409, 'The crew is full.', 'full') };
      if (!mayUseLabs(email, domains())) return { answer: notFound() };
      return { event: 'invite', about: { email, user: k.user, name: k.name, role } };
    }));
  }

  // A certificate's SHA-256, with or without colons and capitals; else ''.
  const fingerprintOf = (v) => { const s = typeof v === 'string' && v.length <= 95 ? v.replace(/:/g, '').toLowerCase() : ''; return /^[0-9a-f]{64}$/.test(s) ? s : ''; };
  async function permit(ctx, id) {
    const fp = fingerprintOf(ctx.body.fingerprint);
    if (!fp) return bad('Which connection?');
    if (!permits.ready) return notReady();
    let role = '';
    const r = await act(ctx, id, (s, mine) => onLaptop(s, ctx.body.laptop, () => { role = mine; return done(); }));
    if (!role) return r.answer;
    const now = clock();
    const signed = permits.sign('permit', { laptop: ctx.body.laptop, session: id, person: ctx.me.userId, role, fp }, now);
    return ok({ permit: signed, expires: now + 2 * L.MINUTE });
  }

  // CR39 step 2: a linked Mac is one more page. Its permit to each laptop carries its role and its certificate, as a browser's does.
  async function macPermit(ctx, id) {
    if (!ctx.me.deviceId) return err(403, 'Only the Greenroom Lab app can do this.', 'forbidden');
    const fp = fingerprintOf(ctx.body.fingerprint);
    if (!fp) return bad('Which Mac?');
    if (!permits.ready) return notReady();
    let role = '', place = '';
    const r = await act(ctx, id, (s, mine) => onLaptop(s, ctx.body.laptop, () => { role = mine; place = s.place; return done(); }));
    if (!role) return r.answer;
    const laptop = (await linkedLaptops(ctx.v, place)).find((l) => l.laptop === ctx.body.laptop);
    if (!laptop) return gone();
    if (!takesMac(laptop)) return err(409, 'The laptop needs a newer agent.', 'old_agent');
    const now = clock();
    const signed = permits.sign('mac', { laptop: laptop.laptop, session: id, person: ctx.me.userId, role, fp }, now);
    return ok({ permit: signed, expires: now + 2 * L.MINUTE, person: ctx.me.userId, role, laptop: { laptop: laptop.laptop, name: laptop.name, fingerprint: laptop.tls_fp, bonjour: laptop.bonjour_id } });
  }
  const takesMac = (laptop) => { const h = C.readHealth(laptop.health); return !!h && h.mac === 2 && /^[0-9a-f]{64}$/.test(laptop.tls_fp || '') && !!laptop.bonjour_id; };

  const parseSignal = (body) => (L.isId(body.conn) && KINDS.includes(body.kind) && typeof body.data === 'string' && body.data.length > 0 && body.data.length <= SIGNAL_MAX
    ? { conn: body.conn, kind: body.kind, about: body.data } : null);
  async function queue(v, id, laptop, person, direction, msg) {
    const waiting = (await log.signals(v, id)).filter((x) => x.laptop === laptop && x.person === person && x.direction === direction);
    if (waiting.length >= SIGNALS_WAITING) return err(429, 'Too many messages are waiting.', 'slow_down');
    await log.send(v, id, { signal_id: L.newId(), laptop, person, direction, ...msg, expires_ms: clock() + SIGNAL_LIFE });
    return null;
  }
  async function signal(ctx, id) {
    const msg = parseSignal(ctx.body);
    if (!msg) return bad('That is not a message a connection is set up with.');
    let fine = false;
    const r = await act(ctx, id, (s) => onLaptop(s, ctx.body.laptop, () => { fine = true; return done(); }));
    if (!fine) return r.answer;
    return await queue(ctx.v, id, ctx.body.laptop, ctx.me.userId, 'laptop', msg) || ok();
  }

  // ---- the laptop's calls (labs-agent.js has checked that it is this laptop, and that it is in a lab)
  async function sessionOf(v, laptop, { fresh = false } = {}) {
    const id = (await log.held(v, laptop.place, { fresh })).get(laptop.laptop);
    if (!id) return null;
    await log.touch(v, id, laptop.laptop);       // before settling: it is being heard from now
    const c = await settle(v, id);
    if (c.state.n && !c.state.ended && c.state.laptops.has(laptop.laptop)) return { id, c };
    if (c.state.n) await log.release(v, laptop.place, laptop.laptop, id);
    return null;
  }

  // What the laptop says it is doing, when that changes something.
  async function report(v, id, laptop, rec) {
    if (!rec || rec.session !== id || !Number.isInteger(rec.take) || !['on', 'off', 'failed'].includes(rec.state)) return false;
    const r = await log.append(v, id, laptop, (s) => {
      const l = s.laptops.get(laptop);
      if (s.ended || !l || l.rec.take !== rec.take || !F.recording(l)) return null;
      if (rec.state === 'on') return l.rec.state === 'starting' ? { event: 'recOn', about: { laptop, take: rec.take } } : null;
      const problem = F.PROBLEMS.includes(rec.problem) ? rec.problem : '';
      if (l.rec.state === 'stopping') return { event: 'recOff', about: { laptop, take: rec.take, problem } };
      if (l.rec.state === 'on') return { event: 'recOff', about: { laptop, take: rec.take, problem: problem || 'other' } };
      // Asked to start and not recording yet is not news; unable to is.
      return rec.state === 'failed' || problem ? { event: 'recOff', about: { laptop, take: rec.take, problem: problem || 'other' } } : null;
    });
    return r.wrote;
  }

  async function agentLive(v, laptop, body) {
    const none = { session: null, every: 5000 };
    let found = await sessionOf(v, laptop);
    if (!found) return none;
    // A laptop being handed back may have just said its recording is saved: settle that before answering.
    if (await report(v, found.id, laptop.laptop, body.rec)) found = await sessionOf(v, laptop);
    if (!found) return none;
    const { id, c } = found;
    const s = c.state, l = s.laptops.get(laptop.laptop), now = clock();
    if (s.mac) return mac.forLaptop(v, laptop, body, id, s, now);
    const userOf = (held) => (held ? (s.crew.get(held.email) || {}).user || '' : '');
    // Nobody reaches a laptop being taken back: with no crew its agent closes what is open, drawing and levels too.
    const crew = l.finishing === 'freed' ? [] : [...s.crew.values()].filter((p) => p.user && mayUseLabs(p.email, domains())).map((p) => ({ person: p.user, role: F.roleOf(s, p.email) }));
    const record = l.rec.state === 'starting' || l.rec.state === 'on';
    // Said only when it was asked (CR37).
    const without = { ...(record && l.rec.camera === false ? { camera: false } : {}), ...(record && l.rec.microphone === false ? { microphone: false } : {}) };
    const order = permits.sign('order', { laptop: laptop.laptop, session: id, person: userOf({ email: s.host }) || s.starter.user, role: 'host', record, take: l.rec.take, round: l.round, site: s.site, ...without }, now);

    const got = new Set(Array.isArray(body.got) ? body.got.slice(0, 100).filter(L.isId) : []);
    const mine = (await log.signals(v, id)).filter((x) => x.direction === 'laptop' && x.laptop === laptop.laptop);
    await log.drop(v, id, mine.filter((x) => got.has(x.signal_id)));
    const inCrew = new Set(crew.map((p) => p.person));
    const signals = mine.filter((x) => !got.has(x.signal_id) && inCrew.has(x.person)).slice(0, SIGNALS_AN_ANSWER)
      .map((x) => ({ id: x.signal_id, person: x.person, conn: x.conn, kind: x.kind, data: x.about }));

    return {
      every: 1000,
      session: {
        id, ...(order ? { order } : {}), record, ...without, take: l.rec.take, tester: l.tester, crew,
        control: userOf(F.controlOf(l, now)), talk: userOf(F.talkOf(l, now)), signals,
      },
    };
  }

  async function agentSignal(v, laptop, body) {
    const msg = parseSignal(body);
    if (!msg || !L.isId(body.session) || typeof body.person !== 'string') return { status: 400, error: 'bad request', code: 'bad_request' };
    const found = await sessionOf(v, laptop);
    const person = found && found.id === body.session && !found.c.state.mac ? [...found.c.state.crew.values()].find((p) => p.user === body.person) : null;
    if (!person || (found.c.state.laptops.get(laptop.laptop) || {}).finishing === 'freed') return { status: 404, error: 'not found', code: 'not_found' };
    const full = await queue(v, found.id, laptop.laptop, person.user, 'page', msg);
    return full ? { status: full.status, ...full.body } : null;
  }

  // One laptop's own recording of a session, open or over, for its upload: {name, take, tasks, notes, chat (take, seconds), upto, till(seconds), filed} | null.
  async function takeFor(v, id, laptop, take) {
    const s = (await log.refresh(v, id, { fresh: true })).state;
    const found = s.n ? F.takeOf(s, laptop, take) : null;
    if (!found || !found.started) return null;
    const tasks = (t, seconds) => F.sectionTasks(t.sections, t.started, t.ended || t.started + (Number(seconds) || 0) * 1000);
    return { name: s.name, take: found, tasks, nameOf: (person) => s.names.get(person) || '', notes: (t, seconds) => F.takeNotes(s, t, seconds), chat: (t, seconds) => F.takeChat(s, t, seconds), upto: s.n, till: (seconds) => F.endOf(found, seconds), filed: s.filed.has(laptop + ':' + take) };
  }

  // The scheduled and hourly sweep's share of CR42: ended sessions, a few at a time, going round. One that ended a day ago and has nothing left to
  // lose is marked 'clean' and not looked at again. It stops at the first failure; the next run takes it up.
  let sweptTo = 0;
  async function sweepWords(req) {
    const v = store(req);
    await openSessions(v);         // one that nobody looked at since it ran out is ended now
    const rows = (await v.lib.select('LabLive', { state: 'ended' })).sort((a, b) => num(a.started_ms) - num(b.started_ms));
    let left = WORDS_A_SWEEP;
    for (let i = 0; i < Math.min(rows.length, SESSIONS_A_SWEEP) && left > 0; i++) {
      const row = rows[sweptTo++ % rows.length];
      left -= await scrub(v, row.live_id, left);
      const s = (await log.refresh(v, row.live_id)).state;
      if (s.ended && clock() - s.ended >= F.WORDS_WAIT && !F.wordsLeft(s)) await v.lib.update('LabLive', row.id, { state: 'clean' });
    }
  }

  // ---- what the list of recordings reads (recording-list.js). An ended session's log only changes when a recording is deleted.
  const recordings = {
    async session(req, id, { fresh = false } = {}) {
      let c = log.entry(id, clock());
      if (fresh || !c.state.ended) c = await log.refresh(store(req), id);
      return c.state.n ? c.state : null;
    },
    // Sessions since `since` that this person was the owner of: newest first, at most `max`.
    async recent(req, me, since, max) {
      const v = store(req);
      const rows = (await v.lib.select('LabLive', {})).filter((r) => Number(r.started_ms) >= since).sort((a, b) => Number(b.started_ms) - Number(a.started_ms));
      const mine = [];
      for (const r of rows) {
        if (mine.length >= max) break;
        const s = await recordings.session(req, r.live_id);
        if (s && s.takes.some((t) => t.owner && String(t.owner.user) === String(me.userId))) mine.push(r.live_id);
      }
      return mine;
    },
    // A laptop's row, to say whether it is there. Asked again before it is called offline. One that left the lab: {state: 'removed'}.
    async laptop(req, id) {
      const v = store(req);
      const rows = await v.lib.select('LabLaptop', { laptop: id });
      const row = rows.find((r) => r.state === 'linked');
      if (row && !L.online(row, clock())) await v.freshen([row]);
      return row || (rows.length ? { state: 'removed' } : null);
    },
    // The sessions of one lab since `since`, newest first, at most `max`.
    async ofPlace(req, place, since, max) {
      const rows = (await store(req).lib.select('LabLive', { place })).filter((r) => Number(r.started_ms) >= since).sort((a, b) => Number(b.started_ms) - Number(a.started_ms));
      const states = [];
      for (const r of rows.slice(0, max)) { const s = await recordings.session(req, r.live_id); if (s) states.push([r.live_id, s]); }
      return states;
    },
    async gone(req, id, laptop, take) {
      await system(store(req), id, (s) => { const t = F.takeOf(s, laptop, take); return t && !t.gone ? { event: 'gone', about: { laptop, take } } : null; });
    },
  };

  // ---- what the rest of labs tells the sessions. Each acts at once; the sweep would find the same a little later.
  async function holds(v, place, laptop, { fresh = false } = {}) {
    const id = (await log.held(v, place, { fresh })).get(laptop);
    if (!id) return null;
    const c = await settle(v, id);
    return c.state.n && !c.state.ended && c.state.laptops.has(laptop) ? { id, s: c.state } : null;
  }
  // CR25: an admin takes a laptop back. -> {session, host} | null
  async function freeUp(v, place, laptop, by) {
    const found = await holds(v, place, laptop, { fresh: true });
    if (!found) return null;
    const host = found.s.host;
    await system(v, found.id, (s) => { const l = s.laptops.get(laptop); return !s.ended && l && l.finishing !== 'freed' ? { event: 'finishing', about: { laptop, why: 'freed', by } } : null; });
    await settle(v, found.id);
    return { session: found.id, host };
  }
  async function laptopGone(v, place, laptop) {
    const found = await holds(v, place, laptop, { fresh: true });
    if (!found) return;
    await outOf(v, found.id, laptop, 'removed');
    await settle(v, found.id);
  }
  // M2: CR14's courtesy is for a booking running out, not for access an admin ends or narrows. Call before something may do that, then call
  // what this returns: a laptop the session's starter may no longer use is taken back, as when freed.
  async function watch(v, placeId) {
    const place = await v.place(placeId);
    const had = [];
    for (const { id, s } of place ? await openSessions(v, placeId) : []) {
      const may = await rights(v, place, s.starter);
      for (const l of s.laptops.values()) if (may(l.laptop).may) had.push({ id, laptop: l.laptop, starter: s.starter });
    }
    return async () => {
      for (const { id, laptop, starter } of had) {
        if ((await rights(v, place, starter))(laptop).may) continue;
        await system(v, id, (s) => { const l = s.laptops.get(laptop); return !s.ended && l && l.finishing !== 'freed' ? { event: 'finishing', about: { laptop, why: 'freed', access: true } } : null; });
      }
      for (const id of new Set(had.map((h) => h.id))) await settle(v, id);
    };
  }
  // CR7: somebody removed from the lab is out of its sessions at once. If the session was theirs, its laptops are handed back.
  async function personGone(v, place, emails) {
    for (const { id, s } of await openSessions(v, place)) {
      for (const email of emails) {
        if (!s.crew.has(email)) continue;
        if (email === s.starter.email) {
          for (const laptop of [...s.laptops.keys()]) await system(v, id, (x) => (!x.ended && x.laptops.has(laptop) ? { event: 'finishing', about: { laptop, why: 'freed', access: true } } : null));
        }
        await system(v, id, (x) => (!x.ended && x.crew.has(email) ? { event: 'remove', about: { email, name: (x.crew.get(email) || {}).name } } : null));
      }
      await settle(v, id);
    }
  }
  async function labGone(v, place) {
    for (const { id } of await openSessions(v, place)) {
      await system(v, id, (s) => (s.ended ? null : { event: 'end', about: { why: 'lab' } }));
      await tidy(v, id);
    }
  }

  const mac = makeLiveMac({ log, permits, domains, rights, linkedLaptops, settle, system, tidy });

  // ---- the routes
  async function route(ctx, parts) {
    const { method } = ctx;
    if (!parts.length) return method === 'GET' ? mine(ctx) : method === 'POST' ? start(ctx) : wrongMethod();
    const [id, what, extra] = parts;
    if (id === 'laptops' && parts.length === 1) return method === 'GET' ? startable(ctx) : wrongMethod();
    if (id === 'mac') return mac.route(ctx, parts.slice(1));
    if (!L.isId(id) || (await settle(ctx.v, id)).state.mac) return notFound();
    if (parts.length === 1) return method === 'GET' ? view(ctx, id) : wrongMethod();
    if (what === 'changes' && parts.length === 2) return method === 'GET' ? changes(ctx, id) : wrongMethod();
    if (what === 'log' && parts.length === 2) return method === 'GET' ? fullLog(ctx, id) : wrongMethod();
    if (what === 'crew' && parts.length === 3 && (extra === 'change' || extra === 'remove')) {   // the email is in the body, not the address
      return method === 'POST' ? member(ctx, id, extra === 'remove') : wrongMethod();
    }
    if (parts.length === 2 && Object.hasOwn(WRITES, what)) return method === 'POST' ? WRITES[what](ctx, id) : wrongMethod();
    return notFound();
  }

  async function handle({ method, path, req, headers = (req && req.headers) || {}, query = {}, body = {}, now = clock() }) {
    const m = /^\/api\/labs\/live(?:\/(.*?))?\/?$/.exec(path || '');
    if (!m) return null;
    try {
      const me = await auth.userFor(req);
      if (!me) return err(401, 'Sign in first.', 'signed_out');
      if (!mayUseLabs(me.email, domains())) return err(403, 'Greenroom Lab is only for accounts of the company that runs it.', 'labs_domain', { domains: domains() });
      const parts = (m[1] || '').split('/').filter(Boolean);
      if (method !== 'GET') {
        if (!me.deviceId && !fromOurPage(headers)) return err(403, 'forbidden', 'forbidden');
        const signals = parts[1] === 'signal';
        if (tooMany((signals ? 's:' : 'w:') + me.userId, signals ? SIGNALS_A_MINUTE : WRITES_A_MINUTE, now)) return err(429, 'Too many tries. Wait a little, then try again.', 'slow_down');
      }
      const b = body && typeof body === 'object' && !Array.isArray(body) ? body : {};
      return await route({ method, req, me, who: L.lower(me.email), query, body: b, now, v: store(req) }, parts);
    } catch (e) {
      console.error('live error', e && (e.code || e.name) ? e.code || e.name : 'unknown');
      return err(503, 'That did not work. Try again.', 'unavailable');
    }
  }

  return { handle, agentLive, agentSignal, takeFor, filed, sweepWords, recordings, holds, freeUp, watch, laptopSleeps, laptopGone, personGone, labGone, API, publicKey: () => (permits.ready ? permits.publicKey : '') };
}

module.exports = { makeLive, API, SIGNAL_MAX };
