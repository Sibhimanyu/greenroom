'use strict';
// Bookings (LA3, LA4, LA8): asking, approving and declining, booking for somebody, changing a booking and giving it on, and the calendar.
// labs.js's routes call these; `ctx` is its view of one request. Never log an email, a name or what is being tested.
const L = require('./labs-rules');
const { mayUseLabs } = require('./lab-who');
const { err, ok, bad, notFound, isAnAdmin, takenAnswer, slot, bySoonest, rowOut, scheduled, daysOf, wholeOf, laptopsOf, namesOf, namesByEmail, rowsOfPerson } = require('./labs-answers');

const { num } = L;
const MAX_WAITING = 10;            // waiting requests one person may have in a lab

function makeBookings({ domains, mail, said, atOf, leaving }) {
  // ---- asking, booking, approving
  const bookingRow = (ctx, request, laptop, day, about) => ({
    booking: L.newId(), request, place: ctx.place.place, laptop, email: L.lower(ctx.me.email), user_id: ctx.me.userId, name: L.clean(ctx.me.name, L.NAME_MAX),
    starts: day.starts, ends: day.ends, state: 'asked', about, decided_by: '', updated: ctx.now,
  });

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
  // Who is in the way of these times, laptop by laptop.
  async function inTheWay(v, placeId, laptops, days, replaced = new Set()) {
    const held = (await v.heldOf(placeId)).filter((b) => !replaced.has(b.booking));
    return laptops.flatMap((laptop) => days.flatMap((d) => held.filter((b) => b.laptop === laptop && L.overlaps(b, d)).sort(bySoonest)
      .map((b) => ({ laptop, ...slot(d), held: { name: b.name || '', email: b.email, ...slot(b) } }))));
  }

  // Every one of these laptops is held for every one of these times, or none is. Then `check(held)` may still refuse, and all go again.
  // -> {held} | {answer}
  async function holdAll(v, placeId, wanted, days, row, { replaced = new Set(), check = null } = {}) {
    const held = [];
    const undo = async () => { for (const b of held) await v.lib.remove('LabBooking', b.id); };
    // Always in the same order, so that of two asking for the same laptops at once, on two servers, one can get them.
    const laptops = [...wanted].sort();
    try {
      for (const laptop of laptops) {
        const r = await v.hold(laptop, days.map((d) => row(laptop, d)), replaced);
        if (!r.held) {
          await undo();
          const taken = await inTheWay(v, placeId, laptops, days, replaced);
          return { answer: takenAnswer(taken.length ? taken : r.taken.map((t) => ({ laptop, ...t }))) };
        }
        held.push(...r.held);
      }
      const refused = check && await check(held);
      if (refused) { await undo(); return { answer: refused }; }
    } catch (e) {
      try { await undo(); } catch (_) { /* a laptop wrongly busy, never wrongly shared */ }
      throw e;
    }
    return { held };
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
      const { held, answer } = await holdAll(v, place.place, wanted.value, days.value, (laptop, d) => ({
        booking: L.newId(), request, place: place.place, laptop, email, user_id: person.user_id, name: person.name, starts: d.starts, ends: d.ends,
        state: 'asked', about, decided_by: ctx.who, updated: now, ...(by ? { scheduled_by: by } : {}),
      }));
      if (answer) return answer;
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
      const { held, answer } = await holdAll(v, place.place, wanted.value, days.value, (laptop, d) => ({
        booking: L.newId(), request, place: place.place, laptop, email: person.email, user_id: person.user_id, name: person.name, starts: d.starts, ends: d.ends,
        state: 'asked', about, decided_by: ctx.who, updated: now, ...(first.scheduled_by ? { scheduled_by: first.scheduled_by } : {}),
      }), {
        replaced: old,
        // Another server may have changed, given or cancelled it in the same moment.
        check: async (ours) => {
          const mineNow = new Set(ours.map((b) => b.booking));
          const latest = (await v.bookings({ place: place.place, request, state: 'held' })).filter((b) => num(b.ends) > now && !mineNow.has(b.booking));
          if (latest.length === old.size && latest.every((b) => old.has(b.booking) && b.email === person.email)) return null;
          return err(409, 'Somebody else changed this booking. Look again.', 'changed');
        },
      });
      if (answer) return answer;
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

  async function calendar({ v, place, query, now }) {
    const from = Number(query.from);
    if (!Number.isSafeInteger(from) || from <= 0) return bad('Which week?');
    const week = { starts: from, ends: from + 7 * L.DAY };
    const bookings = [], people = await namesByEmail(v, place.place);
    const held = await v.heldOf(place.place);
    // All of a held booking, also what falls outside this week: giving it on moves all of it.
    const whole = (request) => wholeOf(held, request);
    const rows = [];
    for (const state of ['held', 'asked']) for (const b of await v.bookings({ place: place.place, state })) rows.push([state, b]);
    // A booking made for somebody who had not signed in has no name; a member row or another booking of theirs may.
    for (const [, b] of rows) if (b.name && !people.has(b.email)) people.set(b.email, b.name);
    for (const [state, b] of rows) {
      if (!L.overlaps(b, week) || (state === 'asked' && num(b.ends) <= now)) continue;
      bookings.push({ ...rowOut(b), request: b.request, state, name: b.name || people.get(b.email) || '', email: b.email, about: b.about || '', ...scheduled(b, people), ...(state === 'held' ? whole(b.request) : {}) });
    }
    bookings.sort(bySoonest);
    return ok({ from: week.starts, to: week.ends, bookings });
  }

  return { ask, cancelBooking, mine, waiting, approve, decline, schedule, changeBooking, give, calendar };
}

module.exports = { makeBookings };
