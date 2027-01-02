'use strict';
// Labs (docs/specs/lab-admin.md LA2 to LA4): everything under /api/labs/ that a page calls. The laptops' own calls are labs-agent.js. The
// requests and answers are written out in ../API-labs.md. Looking after a laptop (LA7) is labs-care.js; here are only its routes.
// Who is calling is only ever the account the SERVER signed in (auth.userFor): never an email or id the page sent (LA2).
// Never log an email, a name, a code or what is being tested.
const L = require('./labs-rules');
const C = require('./labs-care-rules');
const { makeLeaving } = require('./labs-leaving');
const M = require('./labs-mail');
const { joinId } = require('./labs-codes');
const { mayUseLabs, labDomains } = require('./lab-who');
const { fromOurPage } = require('./auth');
const { originOf } = require('./sessions');
const { makeLimits } = require('./limits');

const API = '/api/labs';
const MAX_OWNED = 3;               // open labs one person may own
const MAX_WAITING = 10;            // waiting requests one person may have in a lab
const WRITES_A_MINUTE = 60;

const out = (status, body) => ({ status, body });
const err = (status, error, code, extra = {}) => out(status, { error, code, ...extra });
const ok = (body = { ok: true }) => out(200, body);
const notFound = () => err(404, 'not found', 'not_found');
const bad = (error) => err(400, error, 'bad_request');
const badLink = () => err(403, 'This link does not work. Ask for a new one.', 'link');
// LA13: the owner and admins have no bookings.
const isAnAdmin = (name) => err(409, `${name} is an admin and can use any free laptop.`, 'is_admin');
const ownerOnly = () => err(403, 'Only the owner of the lab can do that.', 'owner_only');
const wrongMethod = () => err(405, 'method not allowed', 'method');
const theOwner = () => err(409, 'The owner cannot be changed or removed.', 'owner');
const slow = () => err(429, 'Too many tries. Wait a little, then try again.', 'slow_down');
const takenAnswer = (taken) => err(409, 'Some of those times are taken.', 'taken', { taken });

const { num } = L;
const slot = (b) => ({ starts: num(b.starts), ends: num(b.ends) });
const bySoonest = (a, b) => num(a.starts) - num(b.starts);

function makeLabs({ auth, store, care, codes, links, live, unsent = null, env = process.env, clock = Date.now, deliver = null }) {
  const domains = () => labDomains(env.LAB_EMAIL_DOMAINS);
  const guard = makeLimits();      // wrong laptop codes, per person and per address, as Greenroom's code guard
  const writes = new Map();        // userId -> [ms]
  const link = (req) => (String(env.LAB_ORIGIN || '').replace(/\/+$/, '') || originOf(req)) + '/';
  const leaving = makeLeaving({ live, care, deliver, link });

  function tooMany(userId, now) {
    const arr = (writes.get(userId) || []).filter((t) => now - t < L.MINUTE);
    if (arr.length >= WRITES_A_MINUTE) { writes.set(userId, arr); return true; }
    arr.push(now); writes.set(userId, arr);
    if (writes.size > 20000) writes.clear();
    return false;
  }

  // 'sent' when everyone got it, 'not_sent' otherwise, undefined when there was nobody to tell. Never fails the action.
  async function mail(ctx, to, kind, more) {
    const list = [...new Set(to)].filter(Boolean);
    if (!list.length) return undefined;
    let all = true;
    for (const address of list) {
      let sent = null;
      try {
        const content = M.mailFor(kind, { lab: ctx.place.name, by: ctx.me.name || ctx.me.email, link: link(ctx.req), tz: ctx.body.tz, ...more });
        sent = deliver ? await deliver({ req: ctx.req, me: ctx.me, to: address, what: 'lab', quiet: true, content }) : null;
      } catch (_) { sent = null; }
      if (!sent || sent.mail !== 'sent') all = false;
    }
    return all ? 'sent' : 'not_sent';
  }
  const said = (body, sent) => ok(sent ? { ...body, mail: sent } : body);
  // Who did it and where, for the mails of cancelled bookings (labs-leaving.js).
  const atOf = (ctx) => ({ req: ctx.req, me: ctx.me, tz: ctx.body.tz, lab: { place: ctx.place.place, name: ctx.place.name } });

  const laptopsOf = (v, placeId) => v.lib.select('LabLaptop', { place: placeId, state: 'linked' });
  const namesOf = (laptops) => { const m = new Map(laptops.map((l) => [l.laptop, l.name])); return (id) => m.get(id) || ''; };

  // LA13, for the owner and admins: who is on a laptop with no booking behind it, and who has it next. `found`: the session holding it.
  function forAdmins(found, own, me, now, people = new Map()) {
    const s = found && found.s;
    const next = own.filter((b) => num(b.starts) > now).sort(bySoonest)[0];
    return {
      ...(s && !own.some((b) => num(b.starts) <= now && num(b.ends) > now) ? { using: { name: (s.crew.get(s.starter.email) || {}).name || '', email: s.starter.email, since: s.started, mine: s.starter.email === me } } : {}),
      ...(next ? { next: { ...slot(next), name: next.name || people.get(next.email) || '', email: next.email } } : {}),
    };
  }

  // ---- the list, and a new lab
  async function list({ v, me, who: ctxWho, now }) {
    const places = await v.places();
    const mine = await v.memberships(me);
    const labs = [], offers = [];
    for (const place of places) {
      const member = mine.find((m) => m.place === place.place) || null;
      const held = await v.heldOf(place.place);
      const isMine = (b) => L.isTheirs(b, me.userId, me.email);
      const booked = held.filter(isMine);
      const admin = L.roleOf(place, member);
      const role = admin || (booked.length ? 'host' : '');
      const busy = new Map();
      const linked = await laptopsOf(v, place.place);
      for (const l of linked) { const found = await live.holds(v, place.place, l.laptop); if (found) busy.set(l.laptop, found); }
      const laptops = linked.map((l) => {
        const own = held.filter((b) => b.laptop === l.laptop);
        return { laptop: l.laptop, name: l.name, kind: l.kind || '', state: L.laptopState(l, own, now, busy.get(l.laptop)), freeAt: L.freeAt(own, now), ...L.missingField(l, now), allowed: L.mayUseNow(role, own.filter((b) => num(b.starts) <= now && num(b.ends) > now), isMine), ...(admin ? forAdmins(busy.get(l.laptop), own, ctxWho, now) : {}) };
      }).sort((a, b) => a.name.localeCompare(b.name));
      const offered = L.offeredOf(member);
      labs.push({ place: place.place, name: place.name, role, offered, until: role === 'host' ? Math.max(...booked.map((b) => num(b.ends))) : 0, laptops });
      if (offered) offers.push({ place: place.place, name: place.name, role: offered, by: member.added_by || '' });
    }
    labs.sort((a, b) => a.name.localeCompare(b.name));
    return ok({ me: { email: me.email, name: me.name }, labs, offers });
  }

  // LA11: a lab is made from a create link only, by the address it was made for, once. Its id is the link's, so that a used link finds its
  // lab, also a deleted one. -> the id, or '' for a link that is not good for this person now.
  async function newPlace({ v, who, body, now }) {
    const link = links.read(body.link, now);
    if (!link || link.email !== who) return '';
    return (await v.lib.select('LabPlace', { place: link.place })).length ? '' : link.place;
  }
  const checkLink = async (ctx) => ok({ good: !!(await newPlace(ctx)) });
  async function create(ctx) {
    const { v, me, body, now } = ctx;
    if (!(await newPlace(ctx))) return badLink();
    const name = L.clean(body.name, L.NAME_MAX);
    if (!name) return bad('Give the lab a name.');
    return v.lock('create:' + me.userId, async () => {
      const id = await newPlace(ctx);   // read again: the same link may just have been used
      return id ? open(v, me, id, name, now) : badLink();
    });
  }
  async function open(v, me, id, name, now) {
    if ((await v.places()).filter((p) => String(p.owner_id) === me.userId).length >= MAX_OWNED) {
      return err(429, `You already have ${MAX_OWNED} labs, which is the most one person can have. Delete one to make another.`, 'too_many');
    }
    const email = L.lower(me.email);
    const made = await v.lib.insert('LabPlace', { place: id, name, owner_id: me.userId, owner_email: email, created: now, state: 'open' });
    // Another server may have used the link in the same moment: the row written first stays, any other takes itself back.
    const rows = await v.lib.select('LabPlace', { place: id });
    const order = (id) => BigInt(String(id).replace(/\D/g, ''));   // a ROWID, or 'm<n>' for a row kept in memory
    if (rows.some((p) => order(p.id) < order(made.id))) {
      await v.lib.remove('LabPlace', made.id);
      return badLink();
    }
    try {
      await v.lib.insert('LabMember', { place: id, email, user_id: me.userId, name: L.clean(me.name, L.NAME_MAX), role: 'owner', offered: 'none', laptops: '[]', until: 0, added_by: email, updated: now });
    } catch (e) {
      await v.lib.remove('LabPlace', made.id);
      throw e;
    }
    await v.record(id, email, 'lab_created', { lab: name });
    return ok({ place: id, name });
  }

  async function rename(ctx) {
    const { v, place, body } = ctx;
    const name = L.clean(body.name, L.NAME_MAX);
    if (!name) return bad('Give the lab a name.');
    await v.lib.update('LabPlace', place.id, { name });
    await v.record(place.place, ctx.who, 'lab_renamed', { lab: name, from: place.name });
    return ok({ place: place.place, name });
  }
  async function remove(ctx) {
    const { v, place, body } = ctx;
    if (L.clean(body.name, L.NAME_MAX) !== place.name) return err(409, 'Type the lab’s name to delete it.', 'name_mismatch');
    return said({ ok: true }, await leaving.labLeaves(v, place, await laptopsOf(v, place.place), ctx.who, atOf(ctx)));
  }

  // ---- asking, booking, approving
  const bookingRow = (ctx, request, laptop, day, about) => ({
    booking: L.newId(), request, place: ctx.place.place, laptop, email: L.lower(ctx.me.email), user_id: ctx.me.userId, name: L.clean(ctx.me.name, L.NAME_MAX),
    starts: day.starts, ends: day.ends, state: 'asked', about, decided_by: '', updated: ctx.now,
  });
  const rowOut = (b) => ({ booking: b.booking, laptop: b.laptop, ...slot(b) });

  // LA8: who made a booking for somebody. Rows a person made themself, and rows from before this, say nothing.
  const namesByEmail = async (v, placeId) => new Map((await v.members(placeId)).filter((m) => m.name).map((m) => [m.email, m.name]));
  const scheduled = (b, people) => (b.scheduled_by ? { scheduledBy: b.scheduled_by, scheduledByName: people.get(b.scheduled_by) || '' } : {});

  // The name to refuse a booking with when it would be the owner's or an admin's, else ''.
  async function adminNamed(v, place, email, userId, name = '') {
    const admin = (await v.members(place.place)).find((m) => (m.email === email || (!!userId && String(m.user_id) === String(userId))) && L.roleOf(place, m));
    return admin ? admin.name || name || email : '';
  }

  async function ask(ctx) {
    const { v, me, place, body, now } = ctx;
    if (L.isAdmin(ctx.role)) return isAnAdmin((ctx.member && ctx.member.name) || L.clean(me.name, L.NAME_MAX) || ctx.who);
    const wanted = L.parseLaptops(body.laptops);
    if (wanted.error) return bad(wanted.error);
    if (!wanted.value.length) return bad('Choose at least one laptop.');
    const days = L.parseDays(body.days, now);
    if (days.error) return bad(days.error);
    if (typeof body.about === 'string' && body.about.length > L.ABOUT_MAX) return bad(`Say what will be tested in at most ${L.ABOUT_MAX} characters.`);
    const about = L.clean(body.about, L.ABOUT_MAX);
    const all = await laptopsOf(v, place.place);
    if (!wanted.value.every((id) => all.some((l) => l.laptop === id))) return notFound();
    const request = L.newId(), name = namesOf(all);
    const names = wanted.value.map(name);
    const rowsFor = (laptop) => days.value.map((d) => bookingRow(ctx, request, laptop, d, about));

    const waiting = (await v.bookingsOf(me, { place: place.place, state: 'asked' })).filter((b) => num(b.ends) > now);
    if (new Set(waiting.map((b) => b.request)).size >= MAX_WAITING) return err(429, 'You have many requests waiting here. Wait for an answer, or cancel one.', 'too_many');
    const rows = wanted.value.flatMap(rowsFor);
    for (const r of rows) await v.lib.insert('LabBooking', r);
    await v.record(place.place, ctx.who, 'asked', { request, laptops: names });
    const admins = (await v.members(place.place)).filter((m) => L.isAdmin(L.roleOf(place, m))).map((m) => m.email).filter((e) => e !== ctx.who);
    return said({ request, state: 'asked', rows: rows.map(rowOut) }, await mail(ctx, admins, 'asked', { laptops: names, rows: days.value, about }));
  }

  // Your own waiting and held rows that have not ended: the whole request, or one row of it (`booking`). An owner or admin may also cancel
  // one approved booking of somebody else's that has not started; a running one is for Free up.
  async function cancelBooking(ctx, request) {
    const { v, me, place, body } = ctx;
    const booking = body.booking;
    if (booking !== undefined && !L.isId(booking)) return bad('Which booking?');
    return v.lock('request:' + request, () => leaving.leave(v, place.place, { take: async () => {
      const which = (b) => booking === undefined || b.booking === booking;
      const n = await v.cancel({ place: place.place, request }, (b) => L.isTheirs(b, me.userId, ctx.who) && which(b), ctx.who);
      if (n.length) return async () => { await v.record(place.place, ctx.who, 'cancelled', { request }); return said({ ok: true }, await leaving.cancelled(v, atOf(ctx), n, 'self')); };
      return booking !== undefined && L.isAdmin(ctx.role) ? cancelTheirs(ctx, request, booking) : notFound();
    } }));
  }
  // An admin cancels somebody else's booking that has not begun.
  async function cancelTheirs(ctx, request, booking) {
    const { v, me, place, now } = ctx;
    const b = (await v.bookings({ place: place.place, request, state: 'held' })).find((x) => x.booking === booking);
    if (!b || L.isTheirs(b, me.userId, ctx.who) || num(b.ends) <= now) return notFound();
    if (num(b.starts) <= now) return err(409, 'That booking is running now. Use Free up on the laptop.', 'running');
    await v.patchBooking(b, { state: 'cancelled', decided_by: ctx.who });
    return async () => {
      const laptop = namesOf(await v.lib.select('LabLaptop', { place: place.place }))(b.laptop);
      await v.record(place.place, ctx.who, 'cancelled', { request, laptops: [laptop], person: b.email, name: b.name || '' });
      return said({ ok: true }, await leaving.cancelled(v, atOf(ctx), [b], 'admin'));
    };
  }

  async function mine({ v, me, place, now }) {
    const name = namesOf(await v.lib.select('LabLaptop', { place: place.place }));
    const groups = new Map(), people = await namesByEmail(v, place.place);
    for (const state of ['asked', 'held', 'declined']) {
      for (const b of await v.bookingsOf(me, { place: place.place, state })) {
        if (num(b.ends) <= now) continue;
        if (!groups.has(b.request)) groups.set(b.request, { request: b.request, about: b.about || '', rows: [] });
        groups.get(b.request).rows.push({ ...rowOut(b), laptopName: name(b.laptop), state, ...scheduled(b, people) });
      }
    }
    const requests = [...groups.values()];
    for (const g of requests) g.rows.sort(bySoonest);
    requests.sort((a, b) => bySoonest(a.rows[0], b.rows[0]));
    return ok({ requests });
  }

  async function waiting({ v, place, now }) {
    const name = namesOf(await laptopsOf(v, place.place));
    const held = await v.heldOf(place.place);
    const groups = new Map();
    for (const b of await v.bookings({ place: place.place, state: 'asked' })) {
      if (num(b.ends) <= now) continue;
      if (!groups.has(b.request)) groups.set(b.request, { request: b.request, email: b.email, name: b.name || '', about: b.about || '', asked: num(b.updated), rows: [] });
      groups.get(b.request).rows.push({ ...rowOut(b), laptopName: name(b.laptop), taken: held.some((h) => h.laptop === b.laptop && L.overlaps(h, b)) });
    }
    const requests = [...groups.values()].sort((a, b) => a.asked - b.asked);
    for (const g of requests) g.rows.sort(bySoonest);
    return ok({ requests });
  }

  // The waiting rows of a request that an admin picked: {rows, laptops} | {answer}
  async function picked(ctx, request) {
    const rows = (await ctx.v.bookings({ place: ctx.place.place, request, state: 'asked' })).filter((b) => num(b.ends) > ctx.now);
    if (!rows.length) return { answer: notFound() };
    const asked = [...new Set(rows.map((b) => b.laptop))];
    if (ctx.body.laptops === undefined) return { rows, laptops: asked, all: true };
    const wanted = L.parseLaptops(ctx.body.laptops);
    if (wanted.error) return { answer: bad(wanted.error) };
    if (!wanted.value.length || !wanted.value.every((l) => asked.includes(l))) return { answer: bad('Those laptops are not waiting in this request.') };
    return { rows: rows.filter((b) => wanted.value.includes(b.laptop)), laptops: wanted.value, all: wanted.value.length === asked.length };
  }

  async function approve(ctx, request) {
    const { v, place, body, now } = ctx;
    return v.lock('request:' + request, async () => {
      const pick = await picked(ctx, request);
      if (pick.answer) return pick.answer;
      let days = null;
      if (body.days !== undefined) {
        const d = L.parseDays(body.days, now);
        if (d.error) return bad(d.error);
        days = d.value;
      }
      const asker = pick.rows[0];
      if (!mayUseLabs(asker.email, domains())) return err(409, 'That person may no longer use labs.', 'not_waiting');
      const admin = await adminNamed(v, place, asker.email, asker.user_id, asker.name);
      if (admin) return isAnAdmin(admin);
      const name = namesOf(await laptopsOf(v, place.place));
      const held = [], notHeld = [];
      for (const laptop of pick.laptops) {
        const old = pick.rows.filter((b) => b.laptop === laptop);
        const rows = days
          ? days.map((d) => ({ ...old[0], id: undefined, booking: L.newId(), starts: d.starts, ends: d.ends, decided_by: ctx.who }))
          : old.map((b) => ({ ...b, decided_by: ctx.who }));
        for (const r of rows) { if (r.id === undefined) delete r.id; delete r.CREATEDTIME; delete r.MODIFIEDTIME; delete r.CREATORID; }
        const r = await v.hold(laptop, rows);
        if (!r.held) { notHeld.push({ laptop, taken: r.taken }); continue; }
        if (days) for (const b of old) await v.lib.remove('LabBooking', b.id);   // the other times take their place
        held.push({ laptop, rows: r.held.map((b) => ({ booking: b.booking, ...slot(b) })) });
      }
      let sent;
      if (held.length) {
        const slots = held.flatMap((h) => h.rows);
        const laptops = held.map((h) => h.laptop);
        await v.record(place.place, ctx.who, 'approved', { request, laptops: laptops.map(name), person: asker.email, name: asker.name || '' });
        sent = await mail(ctx, [asker.email], notHeld.length || !pick.all ? 'partly' : 'approved', { laptops: laptops.map(name), rows: slots });
      }
      return said({ held, notHeld }, sent);
    });
  }

  async function decline(ctx, request) {
    const { v, place } = ctx;
    return v.lock('request:' + request, async () => {
      const pick = await picked(ctx, request);
      if (pick.answer) return pick.answer;
      for (const b of pick.rows) await v.patchBooking(b, { state: 'declined', decided_by: ctx.who });
      const name = namesOf(await laptopsOf(v, place.place)), asker = pick.rows[0];
      const names = pick.laptops.map(name);
      await v.record(place.place, ctx.who, 'declined', { request, laptops: names, person: asker.email, name: asker.name || '' });
      return said({ ok: true }, await mail(ctx, [asker.email], 'declined', { laptops: names, rows: pick.rows.map(slot) }));
    });
  }

  // ---- LA8: an owner or admin books for somebody, or hands their booking on
  // The person an admin names: the address, and the account and name the lab already has for it. Neither for somebody new to it.
  async function personFor(v, placeId, email) {
    const rows = await rowsOfPerson(v, placeId, email);
    return { email, user_id: String((rows.find((m) => m.user_id) || {}).user_id || ''), name: (rows.find((m) => m.name) || {}).name || '' };
  }
  const answerFor = (request, person, by, people, rows, laptopRows) => {
    const marks = scheduled({ scheduled_by: by }, people);
    return { request, email: person.email, name: person.name, ...marks, rows: rows.map((b) => ({ ...laptopRows(b), ...marks })) };
  };
  const daysOf = (rows) => [...new Map(rows.map((b) => [num(b.starts) + ':' + num(b.ends), slot(b)])).values()].sort((a, b) => a.starts - b.starts);
  // Who is in the way of these times, laptop by laptop.
  async function inTheWay(v, placeId, laptops, days, replaced = new Set()) {
    const held = (await v.heldOf(placeId)).filter((b) => !replaced.has(b.booking));
    return laptops.flatMap((laptop) => days.flatMap((d) => held.filter((b) => b.laptop === laptop && L.overlaps(b, d)).sort(bySoonest)
      .map((b) => ({ laptop, ...slot(d), held: { name: b.name || '', email: b.email, ...slot(b) } }))));
  }

  async function schedule(ctx) {
    const { v, place, body, now } = ctx;
    const email = L.memberEmail(body.email, domains());
    if (!email) return bad('Use an email address of your company.');
    const wanted = L.parseLaptops(body.laptops);
    if (wanted.error) return bad(wanted.error);
    if (!wanted.value.length) return bad('Choose at least one laptop.');
    const days = L.parseDays(body.days, now);
    if (days.error) return bad(days.error);
    if (typeof body.about === 'string' && body.about.length > L.ABOUT_MAX) return bad(`Say what it is for in at most ${L.ABOUT_MAX} characters.`);
    const about = L.clean(body.about, L.ABOUT_MAX);
    const all = await laptopsOf(v, place.place);
    if (!wanted.value.every((id) => all.some((l) => l.laptop === id))) return notFound();

    return v.lock('people:' + place.place, async () => {
      const person = await personFor(v, place.place, email);
      const admin = await adminNamed(v, place, email, person.user_id, person.name);
      if (admin) return isAnAdmin(admin);
      const by = email === ctx.who ? '' : ctx.who;
      const request = L.newId();
      const held = [];
      const undo = async () => { for (const b of held) await v.lib.remove('LabBooking', b.id); };
      // Always in the same order, so that of two asking for the same laptops at once, on two servers, one can get them.
      const laptops = [...wanted.value].sort();
      try {
        for (const laptop of laptops) {
          const r = await v.hold(laptop, days.value.map((d) => ({
            booking: L.newId(), request, place: place.place, laptop, email, user_id: person.user_id, name: person.name, starts: d.starts, ends: d.ends,
            state: 'asked', about, decided_by: ctx.who, updated: now, ...(by ? { scheduled_by: by } : {}),
          })));
          if (!r.held) {
            await undo();
            const taken = await inTheWay(v, place.place, laptops, days.value);
            return takenAnswer(taken.length ? taken : r.taken.map((t) => ({ laptop, ...t })));
          }
          held.push(...r.held);
        }
      } catch (e) {
        try { await undo(); } catch (_) { /* a laptop wrongly busy, never wrongly shared */ }
        throw e;
      }
      const names = wanted.value.map(namesOf(all));
      await v.record(place.place, ctx.who, 'scheduled', { request, laptops: names, person: email, name: person.name, days: days.value });
      const sent = by ? await mail(ctx, [email], 'scheduled', { laptops: names, rows: days.value, about }) : undefined;
      const people = await namesByEmail(v, place.place);
      return said({ state: 'held', ...answerFor(request, person, by, people, held, rowOut) }, sent);
    });
  }

  // The whole of a booking, to other times or laptops (LA8). The new rows are held first, beside the old ones, which are not in their way;
  // only when all are held do the old ones go.
  async function changeBooking(ctx, request) {
    const { v, place, body, now } = ctx;
    const wanted = L.parseLaptops(body.laptops);
    if (wanted.error) return bad(wanted.error);
    if (!wanted.value.length) return bad('Choose at least one laptop.');
    const days = L.parseDays(body.days, now);
    if (days.error) return bad(days.error);
    if (typeof body.about === 'string' && body.about.length > L.ABOUT_MAX) return bad(`Say what it is for in at most ${L.ABOUT_MAX} characters.`);
    const all = await laptopsOf(v, place.place);
    if (!wanted.value.every((id) => all.some((l) => l.laptop === id))) return notFound();

    return v.lock('people:' + place.place, () => v.lock('request:' + request, () => leaving.leave(v, place.place, { take: async () => {
      const every = await v.bookings({ place: place.place, request });
      const rows = every.filter((b) => b.state === 'held' && num(b.ends) > now).sort(bySoonest);
      if (!rows.length) return notFound();
      if (rows.some((b) => num(b.starts) <= now)) return err(409, 'This booking is running now, so it cannot be changed.', 'running');
      const first = rows[0];
      if (!mayUseLabs(first.email, domains())) return bad('That person may no longer use labs.');
      const admin = await adminNamed(v, place, first.email, first.user_id, first.name);
      if (admin) return isAnAdmin(admin);
      const person = { email: first.email, name: first.name || '', user_id: first.user_id || (await personFor(v, place.place, first.email)).user_id };
      const about = body.about === undefined ? first.about || '' : L.clean(body.about, L.ABOUT_MAX);
      const key = (laptop, d) => laptop + ':' + num(d.starts) + ':' + num(d.ends);
      const was = new Set(rows.map((b) => key(b.laptop, b)));
      const next = wanted.value.flatMap((laptop) => days.value.map((d) => key(laptop, d)));
      if (next.length === was.size && next.every((k) => was.has(k)) && about === (first.about || '')) return err(409, 'Nothing is different.', 'same');

      const old = new Set(rows.map((b) => b.booking));
      const held = [];
      const undo = async () => { for (const b of held) await v.lib.remove('LabBooking', b.id); };
      const laptops = [...wanted.value].sort();
      try {
        for (const laptop of laptops) {
          const r = await v.hold(laptop, days.value.map((d) => ({
            booking: L.newId(), request, place: place.place, laptop, email: person.email, user_id: person.user_id, name: person.name, starts: d.starts, ends: d.ends,
            state: 'asked', about, decided_by: ctx.who, updated: now, ...(first.scheduled_by ? { scheduled_by: first.scheduled_by } : {}),
          })), old);
          if (!r.held) {
            await undo();
            const taken = await inTheWay(v, place.place, laptops, days.value, old);
            return takenAnswer(taken.length ? taken : r.taken.map((t) => ({ laptop, ...t })));
          }
          held.push(...r.held);
        }
        // Another server may have changed, given or cancelled it in the same moment: then ours go again.
        const mineNow = new Set(held.map((b) => b.booking));
        const latest = (await v.bookings({ place: place.place, request, state: 'held' })).filter((b) => num(b.ends) > now && !mineNow.has(b.booking));
        if (latest.length !== old.size || !latest.every((b) => old.has(b.booking) && b.email === person.email)) {
          await undo();
          return err(409, 'Somebody else changed this booking. Look again.', 'changed');
        }
      } catch (e) {
        try { await undo(); } catch (_) { /* a laptop wrongly busy, never wrongly shared */ }
        throw e;
      }
      for (const b of rows) await v.lock(b.laptop, () => v.lib.remove('LabBooking', b.id));

      return async () => {
      const name = namesOf(await v.lib.select('LabLaptop', { place: place.place }));
      const names = wanted.value.map(name), wasNames = [...new Set(rows.map((b) => b.laptop))].map(name);
      await v.record(place.place, ctx.who, 'changed', { request, laptops: names, days: days.value, wasLaptops: wasNames, wasDays: daysOf(rows), person: person.email, name: person.name });
      const sent = person.email === ctx.who ? undefined : await mail(ctx, [person.email], 'changed', { laptops: names, rows: days.value, about });
      const people = await namesByEmail(v, place.place);
      return said(answerFor(request, person, first.scheduled_by || '', people, held, rowOut), sent);
      };
    } })));
  }

  async function give(ctx, request) {
    const { v, place, body, now } = ctx;
    const email = L.memberEmail(body.email, domains());
    if (!email) return bad('Use an email address of your company.');
    return v.lock('people:' + place.place, () => v.lock('request:' + request, () => leaving.leave(v, place.place, { take: async () => {
      const all = await v.bookings({ place: place.place, request });
      const rows = all.filter((b) => b.state === 'held' && num(b.ends) > now).sort(bySoonest);
      if (!rows.length) return notFound();
      if (rows.some((b) => num(b.starts) <= now)) return err(409, 'This booking is running now. Hosting is handed over inside the session.', 'running');
      const from = { email: rows[0].email, name: rows[0].name || '' };
      if (from.email === email) return err(409, 'It is their booking already.', 'same');
      const person = await personFor(v, place.place, email);
      const admin = await adminNamed(v, place, email, person.user_id, person.name);
      if (admin) return isAnAdmin(admin);
      const by = email === ctx.who ? '' : ctx.who;
      const next = L.newId();
      const moved = [];
      // Back to how they were: only the rows that still carry our change. One another server has since given on stays theirs.
      const undo = async () => {
        const ours = new Set((await v.bookings({ place: place.place, request: next })).map((b) => b.booking));
        for (const b of moved.filter((x) => ours.has(x.booking))) await v.patchBooking(b, { request, email: b.email, user_id: b.user_id || '', name: b.name || '', scheduled_by: b.scheduled_by || '', decided_by: b.decided_by || '' });
      };
      try {
        for (const b of rows) {
          await v.patchBooking(b, { request: next, email, user_id: person.user_id, name: person.name, scheduled_by: by, decided_by: ctx.who });
          moved.push(b);
        }
        // Another server may have given or cancelled it in the same moment: then ours go back.
        const now2 = (await v.bookings({ place: place.place, request: next, state: 'held' })).filter((b) => b.email === email);
        if (now2.length !== rows.length) {
          await undo();
          return err(409, 'Somebody else changed this booking. Look again.', 'changed');
        }
      } catch (e) {
        try { await undo(); } catch (_) { /* the rows that moved stay moved: still one person each, never two on one time */ }
        throw e;
      }

      return async () => {
      const name = namesOf(await laptopsOf(v, place.place));
      const names = [...new Set(rows.map((b) => b.laptop))].map(name), days = daysOf(rows);
      await v.record(place.place, ctx.who, 'given', { request: next, laptops: names, person: email, name: person.name, from: from.email, fromName: from.name, days });
      const told = [];
      if (by) told.push(await mail(ctx, [email], 'scheduled', { laptops: names, rows: days, about: rows[0].about || '' }));
      if (from.email !== ctx.who) told.push(await mail(ctx, [from.email], 'given', { laptops: names, rows: days, to: person.name || email }));
      const sent = !told.length ? undefined : told.every((s) => s === 'sent') ? 'sent' : 'not_sent';
      const people = await namesByEmail(v, place.place);
      return said(answerFor(next, person, by, people, rows, rowOut), sent);
      };
    } })));
  }

  const wholeOf = (held, request) => {
    const rows = held.filter((b) => b.request === request);
    return rows.length ? { whole: { laptops: [...new Set(rows.map((b) => b.laptop))], days: daysOf(rows) } } : {};
  };
  async function calendar({ v, place, query, now }) {
    const from = Number(query.from);
    if (!Number.isSafeInteger(from) || from <= 0) return bad('Which week?');
    const week = { starts: from, ends: from + 7 * L.DAY };
    const bookings = [], people = await namesByEmail(v, place.place);
    const held = await v.heldOf(place.place);
    // All of a held booking, also what falls outside this week: giving it on moves all of it.
    const whole = (request) => wholeOf(held, request);
    for (const state of ['held', 'asked']) {
      for (const b of await v.bookings({ place: place.place, state })) {
        if (!L.overlaps(b, week) || (state === 'asked' && num(b.ends) <= now)) continue;
        bookings.push({ ...rowOut(b), request: b.request, state, name: b.name || '', email: b.email, about: b.about || '', ...scheduled(b, people), ...(state === 'held' ? whole(b.request) : {}) });
      }
    }
    bookings.sort(bySoonest);
    return ok({ from: week.starts, to: week.ends, bookings });
  }

  // ---- laptops
  // What the list and the laptop's own page both say about one. `newest` is '' when it cannot be read: then nothing is behind.
  function laptopOut(l, held, newest, me, now, people, found = null) {
    const own = held.filter((b) => b.laptop === l.laptop);
    const running = own.find((b) => num(b.starts) <= now && num(b.ends) > now);
    const health = C.readHealth(l.health), isBehind = C.behind(l.version, newest);
    return {
      laptop: l.laptop, join: joinId(l.fingerprint), name: l.name, kind: l.kind || '', os: l.os || '', version: l.version || '', seen: num(l.seen), online: L.online(l, now),
      state: L.laptopState(l, own, now, found), freeAt: L.freeAt(own, now), created: num(l.created), ...L.missingField(l, now),
      ...forAdmins(found, own, me, now, people),
      stayOnline: num(l.stay_off) !== 1,
      // null: nothing said yet. false: its agent is too old to take requests.
      care: health ? health.care === 1 : null, behind: isBehind, problem: C.problemOf(health, isBehind), session: !!(health && health.session) && L.online(l, now),
      ...(running ? { now: { booking: running.booking, name: running.name || '', email: running.email, mine: running.email === me, ...slot(running), ...scheduled(running, people) } } : {}),
    };
  }
  // Battery and charging for the admins' list (LA7, health at a glance). Only while it is online: an older figure says nothing about now.
  // A laptop that reports none gets none.
  function batteryOf(l, now) {
    const h = L.online(l, now) ? C.readHealth(l.health) : null;
    if (!h || typeof h.battery !== 'number') return {};
    return { battery: h.battery, ...(typeof h.charging === 'boolean' ? { charging: h.charging } : {}) };
  }
  async function laptops({ v, place, who, now }) {
    const held = await v.heldOf(place.place);
    const linked = await laptopsOf(v, place.place);
    const newest = await care.latest(now);
    const open = await care.openOfPlace(v, place.place, namesOf(linked), now);
    const people = await namesByEmail(v, place.place);
    const list = [];
    for (const l of linked) {
      const mine = open.filter((r) => r.laptop === l.laptop);
      list.push({ ...(L.asleep(l) || !L.online(l, now) ? { ...(care.helperFor(linked, l, now) ? { canWake: true } : {}) } : {}), ...laptopOut(l, held, newest, who, now, people, await live.holds(v, place.place, l.laptop)), ...batteryOf(l, now), requests: mine.filter((r) => !C.REACH.includes(r.verb)).map((r) => ({ verb: r.verb, state: r.state })) });
    }
    list.sort((a, b) => a.name.localeCompare(b.name));
    const joining = (await v.lib.select('LabJoin', { place: place.place }))
      .filter((j) => (j.state === 'claimed' || j.state === 'refused') && num(j.expires) > now)
      .map((j) => ({ join: joinId(j.fingerprint), name: j.name, kind: j.kind || '', os: j.os || '', state: j.state, expires: num(j.expires) }));
    return ok({ laptops: list, joining, newest });
  }

  // One laptop's own page: what it reports, its next booking, and the last requests (the ones waiting or started among them).
  async function laptopPage({ v, place, who, now }, l) {
    const held = await v.heldOf(place.place);
    const newest = await care.latest(now);
    const rows = await care.ofLaptop(v, l, now);
    const people = new Map((await v.members(place.place)).map((m) => [m.email, m.name || '']));
    const out1 = (r) => {
      const apps = care.leftOpen(r.care_id, now);
      return {
        id: r.care_id, verb: r.verb, state: r.state, by: r.by_email, name: people.get(r.by_email) || '', asked: num(r.asked_ms), expires: num(r.expires_ms),
        started: num(r.started_ms), done: num(r.done_ms), reason: r.reason || '', ...(apps.length ? { leftOpen: apps } : {}),
      };
    };
    const health = C.readHealth(l.health);
    const next = held.filter((b) => b.laptop === l.laptop && num(b.starts) > now).sort(bySoonest)[0];
    // LA15: whether a wake signal can be tried (never the address), and how the last try went.
    const away = L.asleep(l) || !L.online(l, now);
    const wake = away ? await care.waking(v, l, now) : null;
    return ok({
      laptop: { ...laptopOut(l, held, newest, who, now, people, await live.holds(v, place.place, l.laptop)), ...(away && care.helperFor(await laptopsOf(v, place.place), l, now) ? { canWake: true } : {}), ...(wake ? { waking: wake.state } : {}) },
      newest,
      health: health && health.care === 1 ? health : null,
      healthAt: health && health.care === 1 ? num(l.health_ms) : 0,
      next: next ? { name: next.name || '', email: next.email, ...slot(next), ...scheduled(next, people) } : null,
      // Everything still open, then the last few finished.
      requests: [...rows.filter(C.open), ...rows.filter((r) => !C.open(r)).slice(0, 6)].filter((r) => !C.REACH.includes(r.verb)).map(out1),
    });
  }

  const careAnswer = (r, body) => (r.status ? err(r.status, r.error, r.code) : ok(body));
  // M3: asked when a dialog is about to remove a laptop or delete the lab, never on the polled lists.
  async function unsentAnswer({ v, req, place }, only = null) {
    const count = unsent ? await unsent(req, place.place) : new Map();
    const ids = only ? [only] : (await laptopsOf(v, place.place)).map((l) => l.laptop);
    return ok({ unsent: ids.reduce((n, id) => n + (count.get(id) || 0), 0) });
  }
  // LA15: Wake screen, and Try to wake it (through another laptop of the lab on the same network).
  async function askReach({ v, place, who, now }, laptop, verb) {
    const health = C.readHealth(laptop.health), there = !L.asleep(laptop) && L.online(laptop, now);
    if (verb === 'screen_on') {
      if (!there) return err(409, 'The laptop has not been heard. Check that it is awake and has internet.', 'offline');
      if (!health || health.screen !== 'off') return err(409, 'Its screen is on already.', 'screen_on');
      return careAnswer(...await reached({ place: place.place, runner: laptop, verb, who, now }, v));
    }
    if (there) return err(409, 'It is awake already.', 'awake');
    const runner = care.helperFor(await laptopsOf(v, place.place), laptop, now);
    if (!runner) return err(409, 'No other laptop of this lab that is awake and plugged in is on its network.', 'no_helper_laptop');
    return careAnswer(...await reached({ place: place.place, runner, target: laptop, verb, who, now }, v));
  }
  const reached = async (what, v) => { const r = await care.reach(v, what); return [r, { id: r.id, state: 'waiting' }]; };
  async function askCare(ctx, laptop) {
    const verb = ctx.body.verb;
    if (C.REACH.includes(verb)) return askReach(ctx, laptop, verb);
    if (!C.VERBS.includes(verb)) return bad('That is not something a laptop can be asked to do.');
    if (verb !== 'update' && await live.holds(ctx.v, ctx.place.place, laptop.laptop)) return err(409, 'A session is running on this laptop.', 'session');
    const r = await care.ask(ctx.v, { place: ctx.place.place, laptop, verb, who: ctx.who, now: ctx.now });
    return careAnswer(r, { id: r.id, state: 'waiting' });
  }
  async function cancelCare(ctx, laptop, id) {
    const r = L.isId(id) ? await care.cancel(ctx.v, { laptop, id, who: ctx.who, now: ctx.now }) : null;
    return r ? careAnswer(r, { ok: true }) : notFound();
  }
  // One update for each laptop that is behind. Each is asked for on its own, so that one that cannot be does not stop the rest.
  async function updateAll({ v, place, who, now }) {
    const newest = await care.latest(now);
    if (!newest) return err(409, 'The newest version cannot be checked just now. Try again later.', 'no_version');
    const asked = [];
    for (const l of await laptopsOf(v, place.place)) {
      if (!C.behind(l.version, newest)) continue;
      const r = await care.ask(v, { place: place.place, laptop: l, verb: 'update', who, now });
      if (r.id) asked.push({ laptop: l.laptop, id: r.id });
    }
    return ok({ asked });
  }

  async function claim(ctx) {
    const { v, place, body, now, me, ip } = ctx;
    const person = 'u:' + me.userId, from = 'ip:' + ip;
    if (guard.blocked(person, now) || guard.blocked(from, now)) return slow();
    const code = typeof body.code === 'string' ? body.code.replace(/\s+/g, '') : '';
    if (!/^[0-9]{6}$/.test(code)) return bad('A code is six digits.');
    if (!codes.ready) return err(503, 'Laptops cannot join yet.', 'not_ready');
    const hash = codes.hash(code);
    return v.lock('code:' + hash, async () => {
      const row = (await v.lib.select('LabJoin', { code_hash: hash, state: 'waiting' })).find((j) => num(j.expires) > now);
      if (!row) {
        guard.miss(person, now); guard.miss(from, now);
        return err(404, 'No laptop is showing that code. Run the join command again.', 'not_found');
      }
      // Ten more minutes for the yes on the laptop.
      const expires = now + L.CODE_MS;
      await v.lib.update('LabJoin', row.id, { state: 'claimed', place: place.place, expires });
      const after = await v.one('LabJoin', { id: row.id });
      if (!after || after.place !== place.place) return notFound();   // another server gave it to another lab
      await v.record(place.place, ctx.who, 'laptop_claimed', { name: row.name });
      return ok({ state: 'claimed', join: joinId(row.fingerprint), name: row.name, kind: row.kind || '', os: row.os || '', expires });
    });
  }

  async function laptopOf({ v, place }, id) {
    const l = L.isId(id) ? await v.one('LabLaptop', { laptop: id, place: place.place }) : null;
    return l && l.state === 'linked' ? l : null;
  }
  // The name, or (LA15) whether it stays online when plugged in.
  async function renameLaptop(ctx, laptop) {
    if (ctx.body.name === undefined && typeof ctx.body.stayOnline === 'boolean') {
      try { await ctx.v.lib.update('LabLaptop', laptop.id, { stay_off: ctx.body.stayOnline ? 0 : 1 }); } catch (_) { return err(503, 'That cannot be saved yet.', 'not_ready'); }
      return ok({ laptop: laptop.laptop, stayOnline: ctx.body.stayOnline });
    }
    const name = L.clean(ctx.body.name, L.NAME_MAX);
    if (!name) return bad('Give the laptop a name.');
    await ctx.v.lib.update('LabLaptop', laptop.id, { name });
    await ctx.v.record(ctx.place.place, ctx.who, 'laptop_renamed', { laptop: laptop.laptop, name, from: laptop.name });
    return ok({ laptop: laptop.laptop, name });
  }
  async function removeLaptop(ctx, laptop) {
    return said({ ok: true }, await leaving.laptopLeaves(ctx.v, { ...laptop, place: ctx.place.place }, { what: 'laptop_removed', by: ctx.who, now: ctx.now, ...atOf(ctx) }));
  }
  // CR25. The booking running now ends now, and a live session hands the laptop back once its recording is saved (live.js). The person who
  // had it is told: the booker, and the session's host when that is somebody else.
  async function free(ctx, laptop) {
    const { v, place, now } = ctx;
    const running = (await v.heldOf(place.place)).find((b) => b.laptop === laptop.laptop && num(b.starts) <= now && num(b.ends) > now);
    // The session first, while the booking still stands: so it leaves as freed, not as run out.
    return leaving.leave(v, place.place, { session: { free: laptop.laptop, by: ctx.me.name || ctx.who }, take: async (session) => {
      if (running) await v.patchBooking(running, { state: 'ended', ends: now, decided_by: ctx.who });
      if (!running && !session) return err(409, 'Nobody has that laptop right now.', 'not_in_use');
      return async () => {
        const people = [...new Set([running && running.email, session && session.host].filter(Boolean))];
        await v.record(place.place, ctx.who, 'laptop_freed', { laptop: laptop.laptop, name: laptop.name, person: people[0] });
        return said({ ok: true }, await mail(ctx, people.filter((e) => e !== ctx.who), 'freed', { laptop: laptop.name }));
      };
    } });
  }

  // ---- people (LA9): the owner, the admins and who was asked to be one are member rows; the hosts are read off the bookings.
  const isReal = (place, m) => !!L.roleOf(place, m) || !!L.offeredOf(m);
  const personOut = (place, m) => ({
    email: m.email, name: m.name || '', role: L.roleOf(place, m), offered: L.offeredOf(m), laptops: [], until: 0, active: true, signedIn: !!m.user_id,
  });
  async function people({ v, place, now }) {
    const members = (await v.members(place.place)).filter((m) => isReal(place, m));
    const held = await v.heldOf(place.place), names = await namesByEmail(v, place.place);
    const admins = members.filter((m) => L.roleOf(place, m));
    const byEmail = new Map();
    for (const b of [...held].sort(bySoonest)) {
      if (admins.some((m) => bookingsOfPerson([m])(b))) continue;
      byEmail.set(b.email, [...(byEmail.get(b.email) || []), b]);
    }
    const hosts = [...byEmail].map(([email, rows]) => {
      const next = rows[0], asked = members.find((m) => !L.roleOf(place, m) && bookingsOfPerson([m])(next));
      return {
        email, name: (rows.find((b) => b.name) || {}).name || (asked && asked.name) || '', role: 'host', offered: asked ? L.offeredOf(asked) : '',
        laptops: [...new Set(rows.map((b) => b.laptop))], until: Math.max(...rows.map((b) => num(b.ends))), active: true, signedIn: rows.some((b) => !!b.user_id),
        next: { ...rowOut(next), request: next.request, state: 'held', running: num(next.starts) <= now, about: next.about || '', ...scheduled(next, names), ...wholeOf(held, next.request) },
      };
    });
    const rank = (m) => (L.roleOf(place, m) === 'owner' ? 0 : L.roleOf(place, m) ? 1 : 2);
    const listed = members.filter((m) => !hosts.some((h) => h.email === m.email)).sort((a, b) => rank(a) - rank(b) || a.email.localeCompare(b.email));
    return ok({ people: [...listed.map((m) => personOut(place, m)), ...hosts] });
  }
  // Every row that is this person: by address, and by the account any of those has.
  async function rowsOfPerson(v, placeId, email) {
    const all = await v.members(placeId);
    const ids = new Set(all.filter((m) => m.email === email && m.user_id).map((m) => String(m.user_id)));
    return all.filter((m) => m.email === email || (m.user_id && ids.has(String(m.user_id))));
  }
  const bookingsOfPerson = (rows) => (b) => rows.some((m) => b.email === m.email || (!!m.user_id && String(b.user_id) === String(m.user_id)));

  const offer = (ctx, email, role) => mail(ctx, [email], 'offered', { role });

  // Their bookings and requests that are not over, whoever they are to the lab.
  async function standing(v, placeId, rows, email) {
    const theirs = bookingsOfPerson([...rows, { email }]);
    const now = clock();
    return [...await v.bookings({ place: placeId, state: 'held' }), ...await v.bookings({ place: placeId, state: 'asked' })].filter((b) => num(b.ends) > now && theirs(b));
  }
  const held = async (v, placeId, email) => (await v.heldOf(placeId)).some((b) => b.email === email);

  async function add(ctx) {
    const { v, place, body, now } = ctx;
    if (body.role === 'host') return bad('Hosts are not added. Schedule a time for them, or they ask for one.');
    if (body.role !== 'admin') return bad('Add somebody as an admin.');
    if (ctx.role !== 'owner') return ownerOnly();
    const email = L.memberEmail(body.email, domains());
    if (!email) return bad('Use an email address of your company.');
    return v.lock('people:' + place.place, async () => {
      const have = await rowsOfPerson(v, place.place, email);
      if (have.some((m) => L.isOwnerRow(place, m))) return theOwner();
      if (have.some((m) => isReal(place, m))) return err(409, 'They are in the lab already.', 'already');
      for (const m of have) await v.lib.remove('LabMember', m.id);
      // `role` stays 'host' until they say yes: such a row gives nothing.
      const row = { place: place.place, email, user_id: '', name: L.clean(body.name, L.NAME_MAX), role: 'host', offered: 'admin', laptops: '[]', until: 0, added_by: ctx.who, updated: now };
      await v.lib.insert('LabMember', row);
      await v.record(place.place, ctx.who, 'role_offered', { person: email, name: row.name, role: 'admin' });
      const sent = await offer(ctx, email, 'admin');
      return said({ person: { ...personOut(place, row), role: await held(v, place.place, email) ? 'host' : '' } }, sent);
    });
  }

  async function change(ctx, email) {
    const { v, place, body, now } = ctx;
    return v.lock('people:' + place.place, () => leaving.leave(v, place.place, { take: async () => {
      const rows = (await rowsOfPerson(v, place.place, email)).filter((m) => isReal(place, m));
      if (!rows.length) return notFound();
      if (rows.some((m) => L.isOwnerRow(place, m))) return theOwner();
      if (ctx.role !== 'owner') return ownerOnly();
      const m = rows[0];
      const isAdminRow = !!L.roleOf(place, m);
      const role = body.role;
      if (role === undefined) return bad('Nothing to change.');
      if (!['host', 'admin', 'owner'].includes(role)) return bad('Choose host, admin or owner.');
      if (role === 'owner' && !isAdminRow) return err(409, 'Ownership can only be handed to an admin.', 'not_admin');
      const about = { person: m.email, name: m.name || '', role: 'host' };

      // Admin, or the offer of it, taken away. Their bookings are theirs still.
      if (role === 'host') {
        for (const r of rows) await v.lib.remove('LabMember', r.id);
        await v.record(place.place, ctx.who, 'person_changed', about);
        return ok({ person: { ...personOut(place, m), role: await held(v, place.place, m.email) ? 'host' : '', offered: '' } });
      }
      const patch = { updated: now };
      if (role === 'owner') patch.offered = 'owner';
      else patch.offered = isAdminRow ? 'none' : 'admin';
      // One offer of the ownership at a time.
      if (role === 'owner') for (const o of await v.members(place.place)) if (o.offered === 'owner') await v.lib.update('LabMember', o.id, { offered: 'none' });
      for (const r of rows) await v.lib.update('LabMember', r.id, patch);
      const next = { ...m, ...patch };
      let sent;
      if (patch.offered !== 'none') {
        await v.record(place.place, ctx.who, 'role_offered', { ...about, role: patch.offered });
        sent = await offer(ctx, m.email, patch.offered);
      } else await v.record(place.place, ctx.who, 'person_changed', { ...about, role: 'admin' });
      return said({ person: personOut(place, next) }, sent);
    } }));
  }

  // `rows`: their member rows. The session hears first, while what they hold still stands, so that it ends as taken away and not as run out.
  // -> the cancelled rows.
  async function dropPerson(ctx, rows, bookings, email) {
    const { v, place } = ctx;
    const people = [...new Set([email, ...rows.map((r) => L.lower(r.email)), ...bookings.map((b) => b.email)])];
    let gone = [];
    await leaving.leave(v, place.place, { session: { people }, take: async () => {
      for (const r of rows) await v.lib.remove('LabMember', r.id);
      gone = await v.cancel({ place: place.place }, bookingsOfPerson([...rows, { email }]), ctx.who);
    } });
    return gone;
  }
  async function removePerson(ctx, email) {
    const { v, place } = ctx;
    return v.lock('people:' + place.place, async () => {
      const rows = await rowsOfPerson(v, place.place, email);
      if (rows.some((m) => L.isOwnerRow(place, m))) return theOwner();
      const real = rows.filter((m) => isReal(place, m));
      const bookings = await standing(v, place.place, rows, email);
      if (!real.length && !bookings.length) return notFound();
      if (ctx.role !== 'owner' && real.length) return ownerOnly();
      const gone = await dropPerson(ctx, rows, bookings, email);
      const first = real[0] || bookings[0];
      await v.record(place.place, ctx.who, 'person_removed', { person: email, name: first.name || '', role: real.length ? 'admin' : 'host' });
      return said({ ok: true }, await leaving.cancelled(v, atOf(ctx), gone, 'removed'));
    });
  }

  // ---- the person's own: an offered role, and leaving
  async function own(ctx, what) {
    const { v, me, now } = ctx;
    return v.lock('people:' + ctx.place.place, async () => {
      // Read again: the owner may just have changed, or taken the offer back.
      const place = await v.place(ctx.place.place);
      if (!place) return notFound();
      const member = await v.memberOf(place.place, me);
      if (what === 'leave') {
        if (member && L.isOwnerRow(place, member)) return theOwner();
        await v.bookingsOf(me, { place: place.place, state: 'held' });   // those under my address only are mine
        const rows = await rowsOfPerson(v, place.place, member ? member.email : ctx.who);
        const bookings = await standing(v, place.place, rows, ctx.who);
        const real = !!member && isReal(place, member);
        if (!real && !bookings.length) return notFound();
        const gone = await dropPerson(ctx, rows, bookings, ctx.who);
        await v.record(place.place, ctx.who, 'person_left', { person: ctx.who, name: (member && member.name) || L.clean(me.name, L.NAME_MAX), role: real && L.roleOf(place, member) ? 'admin' : 'host' });
        return said({ ok: true }, await leaving.cancelled(v, atOf(ctx), gone, 'left'));
      }
      const offered = L.offeredOf(member);
      if (!offered) return notFound();
      const about = { person: member.email, name: member.name || '', role: offered };
      if (what === 'refuse') {
        if (L.roleOf(place, member)) await v.lib.update('LabMember', member.id, { offered: 'none', updated: now });
        else await v.lib.remove('LabMember', member.id);
        await v.record(place.place, ctx.who, 'role_refused', about);
        return ok();
      }
      await v.lib.update('LabMember', member.id, { role: offered, offered: 'none', laptops: '[]', until: 0, user_id: me.userId, updated: now });
      if (offered === 'owner') {
        const before = (await v.members(place.place)).filter((m) => m.id !== member.id && L.isOwnerRow(place, m));
        await v.lib.update('LabPlace', place.id, { owner_id: me.userId, owner_email: ctx.who });   // the one write that hands the lab over
        for (const m of before) await v.lib.update('LabMember', m.id, { role: 'admin', offered: 'none', laptops: '[]', until: 0, updated: now });
      }
      await v.record(place.place, ctx.who, 'role_accepted', about);
      return ok({ role: offered });
    });
  }

  async function history({ v, place, query }) {
    const before = Number(query.before);
    const page = await v.history(place.place, Number.isSafeInteger(before) && before > 0 ? before : 0);
    const items = page.rows.map((r) => {
      let about = {};
      try { about = JSON.parse(r.about || '{}'); } catch (_) { /* shown without its names */ }
      return { at: num(r.at), who: r.who_email || '', what: r.what, about };
    });
    return ok(page.next ? { items, next: page.next } : { items });
  }

  // ---- the routes
  async function route(ctx, parts) {
    const { method } = ctx;
    if (!parts.length) return method === 'GET' ? list(ctx) : method === 'POST' ? create(ctx) : wrongMethod();
    if (parts.length === 1 && parts[0] === 'link') return method === 'POST' ? checkLink(ctx) : wrongMethod();

    ctx.place = await ctx.v.place(parts[0]);
    if (!ctx.place) return notFound();
    ctx.member = await ctx.v.memberOf(ctx.place.place, ctx.me);
    ctx.role = L.roleOf(ctx.place, ctx.member);
    const admin = L.isAdmin(ctx.role);
    const [, what, id, then] = parts;
    const count = parts.length;

    if (count === 1) {
      if (!admin) return notFound();
      if (method !== 'PATCH' && method !== 'DELETE') return wrongMethod();
      if (ctx.role !== 'owner') return ownerOnly();
      return method === 'PATCH' ? rename(ctx) : remove(ctx);
    }
    // Anyone allowed, or their own (cancelling: an admin may too).
    if (what === 'requests' && count === 2 && method === 'POST') return ask(ctx);
    if (what === 'requests' && count === 3 && method === 'DELETE') return L.isId(id) ? cancelBooking(ctx, id) : notFound();
    if (what === 'mine' && count === 2) return method === 'GET' ? mine(ctx) : wrongMethod();
    if ((what === 'accept' || what === 'refuse' || what === 'leave') && count === 2) return method === 'POST' ? own(ctx, what) : wrongMethod();

    // The rest is for admins: to anyone else it is not there.
    if (!admin) return notFound();
    if (what === 'unsent' && count === 2) return method !== 'GET' ? wrongMethod() : ctx.role !== 'owner' ? ownerOnly() : unsentAnswer(ctx);
    if (what === 'requests') {
      if (count === 2) return method === 'GET' ? waiting(ctx) : wrongMethod();
      if (count === 4 && L.isId(id) && (then === 'approve' || then === 'decline')) return method !== 'POST' ? wrongMethod() : then === 'approve' ? approve(ctx, id) : decline(ctx, id);
      if (count === 4 && L.isId(id) && then === 'give') return method === 'POST' ? give(ctx, id) : wrongMethod();
      if (count === 4 && L.isId(id) && then === 'change') return method === 'POST' ? changeBooking(ctx, id) : wrongMethod();
      return notFound();
    }
    if (what === 'schedule' && count === 2) return method === 'POST' ? schedule(ctx) : wrongMethod();
    if (what === 'calendar' && count === 2) return method === 'GET' ? calendar(ctx) : wrongMethod();
    if (what === 'history' && count === 2) return method === 'GET' ? history(ctx) : wrongMethod();
    if (what === 'care' && count === 3 && id === 'update-all') return method === 'POST' ? updateAll(ctx) : wrongMethod();
    if (what === 'laptops') {
      if (count === 2) return method === 'GET' ? laptops(ctx) : wrongMethod();
      if (id === 'claim' && count === 3) return method === 'POST' ? claim(ctx) : wrongMethod();
      const laptop = await laptopOf(ctx, id);
      if (!laptop) return notFound();
      if (count === 3) return method === 'GET' ? laptopPage(ctx, laptop) : method === 'PATCH' ? renameLaptop(ctx, laptop) : method === 'DELETE' ? removeLaptop(ctx, laptop) : wrongMethod();
      if (then === 'care') {
        if (count === 4) return method === 'POST' ? askCare(ctx, laptop) : wrongMethod();
        if (count === 5) return method === 'DELETE' ? cancelCare(ctx, laptop, parts[4]) : wrongMethod();
      }
      if (count === 4 && then === 'unsent') return method === 'GET' ? unsentAnswer(ctx, laptop.laptop) : wrongMethod();
      if (count === 4 && then === 'free') return method === 'POST' ? free(ctx, laptop) : wrongMethod();
      return notFound();
    }
    if (what === 'people') {
      if (count === 2) return method === 'GET' ? people(ctx) : method === 'POST' ? add(ctx) : wrongMethod();
      if (count !== 3) return notFound();
      let email = '';
      try { email = L.lower(decodeURIComponent(id)); } catch (_) { return notFound(); }
      return method === 'PATCH' ? change(ctx, email) : method === 'DELETE' ? removePerson(ctx, email) : wrongMethod();
    }
    return notFound();
  }

  async function handle({ method, path, req, headers = (req && req.headers) || {}, query = {}, body = {}, ip = 'unknown', now = clock() }) {
    const m = /^\/api\/labs(?:\/(.*?))?\/?$/.exec(path || '');
    if (!m) return null;
    try {
      const me = await auth.userFor(req);
      if (!me) return err(401, 'Sign in first.', 'signed_out');
      if (!mayUseLabs(me.email, domains())) return err(403, 'Greenroom Lab is only for accounts of the company that runs it.', 'labs_domain', { domains: domains() });
      if (method !== 'GET') {
        if (!me.deviceId && !fromOurPage(headers)) return err(403, 'forbidden', 'forbidden');
        if (tooMany(me.userId, now)) return slow();
      }
      const b = body && typeof body === 'object' && !Array.isArray(body) ? body : {};
      const ctx = { method, req, me, who: L.lower(me.email), query, body: b, ip, now, v: store(req) };
      return await route(ctx, (m[1] || '').split('/').filter(Boolean));
    } catch (e) {
      // The class of the failure only: a store's message can quote a value.
      console.error('labs error', e && (e.code || e.name) ? e.code || e.name : 'unknown');
      return err(503, 'That did not work. Try again.', 'unavailable');
    }
  }

  return { handle, API };
}

module.exports = { makeLabs, API };
