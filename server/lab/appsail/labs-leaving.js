'use strict';
// The one way somebody, or a laptop, leaves (docs/specs/lab-merge.md M1 to M3): freeing, cancelling or ending a booking, giving it to
// somebody else, an admin ending access, removing a laptop, deleting a lab. Every one goes through here, in this order:
//   1. the live session: control and talk stop at once, and a recording is stopped to be saved before the laptop leaves (live.js);
//   2. the permission is taken back: the booking, member and laptop rows;
//   3. the people are told: history and mail. Every cancellation is mailed to the person whose booking it was (LA4), here.
// M3 (say first how many recordings are still waiting on a laptop) is the `unsent` route, asked before a removal, not a step of it.
const M = require('./labs-mail');
const L = require('./labs-rules');

// `deliver`, `link(req)`: as labs.js has them.
function makeLeaving({ live, care, deliver = null, link = () => '' }) {
  // One mail to each person whose bookings these were, saying which and why. `at`: {req, me (who did it; {} for a laptop by itself), tz,
  // lab: {place, name}}. why: 'self' | 'admin' | 'removed' (out of the lab) | 'left' | 'laptop' | 'lab'. Never fails the action.
  // -> 'sent' when everyone got it, 'not_sent' otherwise, undefined when there was nobody to tell.
  async function cancelled(v, at, rows, why) {
    if (!rows.length) return undefined;
    const people = new Map();
    for (const b of rows) { const email = L.lower(b.email); if (!people.has(email)) people.set(email, []); people.get(email).push(b); }
    let all = true, names = new Map();
    try { names = new Map((await v.lib.select('LabLaptop', { place: at.lab.place })).map((l) => [l.laptop, l.name])); } catch (_) { /* said without their names */ }
    for (const [to, theirs] of people) {
      let sent = null;
      try {
        const content = M.mailFor('cancelled', {
          lab: at.lab.name, by: at.me.name || at.me.email || '', link: link(at.req), tz: at.tz, why, asked: theirs.every((b) => b.state === 'asked'),
          laptops: [...new Set(theirs.map((b) => names.get(b.laptop)).filter(Boolean))], rows: theirs.map((b) => ({ starts: L.num(b.starts), ends: L.num(b.ends) })).sort((a, b) => a.starts - b.starts),
        });
        sent = deliver ? await deliver({ req: at.req, me: at.me, to, what: 'lab', quiet: true, content }) : null;
      } catch (_) { sent = null; }
      if (!sent || sent.mail !== 'sent') all = false;
    }
    return all ? 'sent' : 'not_sent';
  }

  // A person's access ends, or may narrow. `session` names what is known to leave, so that it is taken while it still stands:
  // {free: laptopId, by} (an admin takes a laptop back) | {people: [email]} (they are out of the lab) | null. Whatever `take` takes
  // away besides that, a session notices afterwards, as when freed (M2). take(found) changes the rows; it returns the answer, or a
  // function that tells the people and makes the answer, which runs last.
  async function leave(v, place, { session = null, take }) {
    const narrowed = await live.watch(v, place);
    let said;
    try {
      const found = !session ? null : session.free ? await live.freeUp(v, place, session.free, session.by) : await live.personGone(v, place, session.people);
      said = await take(found);
    } finally { await narrowed(); }
    return typeof said === 'function' ? said() : said;
  }

  // A laptop leaves its lab. Its row first, so that nothing new starts on it; the session lets it go at once (a recording stays on the
  // laptop); then its bookings and its requests, and the history. `what`: 'laptop_removed' | 'laptop_left'. `by`: who, '' for itself.
  async function laptopLeaves(v, laptop, { what, by = '', now, req, me = {}, tz }) {
    await v.lib.update('LabLaptop', laptop.id, { state: 'removed' });
    await live.laptopGone(v, laptop.place, laptop.laptop);
    const gone = await v.cancel({ place: laptop.place, laptop: laptop.laptop }, () => true, by);
    await care.forget(v, laptop, now);
    await v.record(laptop.place, by, what, { laptop: laptop.laptop, name: laptop.name });
    const lab = gone.length ? await v.place(laptop.place) : null;
    return lab ? cancelled(v, { req, me, tz, lab: { place: lab.place, name: lab.name } }, gone, 'laptop') : undefined;
  }

  // A lab is deleted. Its own row first: from there everything answers not found.
  async function labLeaves(v, place, laptops, by, { req, me = {}, tz } = {}) {
    await v.lib.update('LabPlace', place.id, { state: 'deleted' });
    for (const l of laptops) await v.lib.update('LabLaptop', l.id, { state: 'removed' });
    await live.labGone(v, place.place);
    const gone = await v.cancel({ place: place.place }, () => true, by);
    await v.record(place.place, by, 'lab_deleted', { lab: place.name });
    return cancelled(v, { req, me, tz, lab: { place: place.place, name: place.name } }, gone, 'lab');
  }

  return { leave, laptopLeaves, labLeaves, cancelled };
}

module.exports = { makeLeaving };
