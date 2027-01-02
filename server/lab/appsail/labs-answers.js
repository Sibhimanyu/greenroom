'use strict';
// What the labs routes (labs.js) and the bookings (labs-bookings.js) both say and read.
const L = require('./labs-rules');

const { num } = L;

const out = (status, body) => ({ status, body });
const err = (status, error, code, extra = {}) => out(status, { error, code, ...extra });
const ok = (body = { ok: true }) => out(200, body);
const notFound = () => err(404, 'not found', 'not_found');
const bad = (error) => err(400, error, 'bad_request');
// LA13: the owner and admins have no bookings.
const isAnAdmin = (name) => err(409, `${name} is an admin and can use any free laptop.`, 'is_admin');
const takenAnswer = (taken) => err(409, 'Some of those times are taken.', 'taken', { taken });

const slot = (b) => ({ starts: num(b.starts), ends: num(b.ends) });
const bySoonest = (a, b) => num(a.starts) - num(b.starts);
const rowOut = (b) => ({ booking: b.booking, laptop: b.laptop, ...slot(b) });
// LA8: who made a booking for somebody. Rows a person made themself, and rows from before this, say nothing.
const scheduled = (b, people) => (b.scheduled_by ? { scheduledBy: b.scheduled_by, scheduledByName: people.get(b.scheduled_by) || '' } : {});
const daysOf = (rows) => [...new Map(rows.map((b) => [num(b.starts) + ':' + num(b.ends), slot(b)])).values()].sort((a, b) => a.starts - b.starts);
const wholeOf = (held, request) => {
  const rows = held.filter((b) => b.request === request);
  return rows.length ? { whole: { laptops: [...new Set(rows.map((b) => b.laptop))], days: daysOf(rows) } } : {};
};

const laptopsOf = (v, placeId) => v.lib.select('LabLaptop', { place: placeId, state: 'linked' });
const namesOf = (laptops) => { const m = new Map(laptops.map((l) => [l.laptop, l.name])); return (id) => m.get(id) || ''; };
const namesByEmail = async (v, placeId) => new Map((await v.members(placeId)).filter((m) => m.name).map((m) => [m.email, m.name]));
// The member rows that are this address, also those under an account the address has in the lab.
async function rowsOfPerson(v, placeId, email) {
  const all = await v.members(placeId);
  const ids = new Set(all.filter((m) => m.email === email && m.user_id).map((m) => String(m.user_id)));
  return all.filter((m) => m.email === email || (m.user_id && ids.has(String(m.user_id))));
}

module.exports = { out, err, ok, notFound, bad, isAnAdmin, takenAnswer, slot, bySoonest, rowOut, scheduled, daysOf, wholeOf, laptopsOf, namesOf, namesByEmail, rowsOfPerson };
