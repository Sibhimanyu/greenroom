'use strict';
// LA4: every cancellation is mailed to the person whose booking it was, with 12-hour times. Only the stub sends.
const test = require('node:test');
const assert = require('node:assert/strict');
const { world, lab, joined, slot, must, emailOf } = require('./helpers-labs');

async function held() {
  const w = await world();
  const place = await lab(w), a = await joined(w, place, 'Lab-01'), b = await joined(w, place, 'Lab-02');
  const base = '/api/labs/' + place;
  const book = async (who = 'sam', laptops = [a.id]) => {
    const asked = must(await w.call(who, 'POST', base + '/requests', { laptops, days: [slot(w, 24)] }));
    must(await w.call('ada', 'POST', `${base}/requests/${asked.request}/approve`, {}));
    return asked.request;
  };
  // What `fn` mailed: who, what about, and the words.
  const mailed = async (fn) => {
    const from = w.mails.length;
    const r = must(await fn());
    return { r, mails: w.mails.slice(from).map((m) => ({ to: m.to, subject: m.subject, text: m.text })) };
  };
  return { w, place, base, a, b, book, mailed };
}
const one = ({ mails, r }, to, subject, ...words) => {
  assert.deepEqual(mails.map((m) => [m.to, m.subject]), [[emailOf(to), subject]]);
  for (const word of words) assert.match(mails[0].text, word);
  assert.match(mails[0].text, /\d{1,2}:\d\d\u00a0(AM|PM)/, '12-hour times');
  assert.doesNotMatch(mails[0].text, /\b(1[3-9]|2[0-3]):\d\d/);
  assert.equal(r.mail, 'sent');
};
const CANCELLED = 'Your booking in Design lab was cancelled';

test('cancelled by the person, and by an admin', async () => {
  const h = await held();
  const { w, base, book, mailed } = h;
  try {
    const own = await book();
    one(await mailed(() => w.call('sam', 'DELETE', `${base}/requests/${own}`, { tz: 'Asia/Kolkata' })), 'sam', CANCELLED, /You cancelled it\./, /IST/, /Lab-01/);
    const asked = must(await w.call('sam', 'POST', base + '/requests', { laptops: [h.a.id], days: [slot(w, 48)] }));
    one(await mailed(() => w.call('sam', 'DELETE', `${base}/requests/${asked.request}`)), 'sam', 'Your request in Design lab was cancelled', /You cancelled it\./);
    const other = await book();
    const booking = must(await w.call('sam', 'GET', base + '/mine')).requests.find((r) => r.request === other).rows[0].booking;
    one(await mailed(() => w.call('ada', 'DELETE', `${base}/requests/${other}`, { booking })), 'sam', CANCELLED, /Ada cancelled it\./);
  } finally { await w.close(); }
});

test('cancelled because the person left, was removed, the laptop went, or the lab was deleted', async () => {
  const h = await held();
  const { w, place, base, a, b, book, mailed } = h;
  try {
    await book();
    one(await mailed(() => w.call('sam', 'POST', base + '/leave', {})), 'sam', CANCELLED, /You left the lab\./);
    await book();
    one(await mailed(() => w.call('ada', 'DELETE', `${base}/people/${encodeURIComponent(emailOf('sam'))}`)), 'sam', CANCELLED, /Ada removed you from the lab\./);
    await book('sam', [a.id]);
    one(await mailed(() => w.call('ada', 'DELETE', `${base}/laptops/${a.id}`)), 'sam', CANCELLED, /no longer in the lab/, /Lab-01/);
    await book('lin', [b.id]);
    const left = await mailed(() => b.call('leave', { laptop: b.id }));
    assert.deepEqual(left.mails.map((m) => [m.to, m.subject]), [[emailOf('lin'), CANCELLED]]);
    const c = await joined(w, place, 'Lab-03');
    await book('sam', [c.id]);
    await book('lin', [(await joined(w, place, 'Lab-04')).id]);
    const gone = await mailed(() => w.call('ada', 'DELETE', base, { name: 'Design lab' }));
    assert.deepEqual(gone.mails.map((m) => m.to).sort(), [emailOf('lin'), emailOf('sam')]);
    assert.match(gone.mails[0].text, /Ada deleted the lab\./);
  } finally { await w.close(); }
});

test('a mail that fails does not stop the cancellation, and the answer says so', async () => {
  const h = await held();
  const { w, base, book } = h;
  try {
    const own = await book();
    w.mails.down = true;
    assert.equal(must(await w.call('sam', 'DELETE', `${base}/requests/${own}`)).mail, 'not_sent');
    assert.equal(w.data('LabBooking')[0].state, 'cancelled');
  } finally { await w.close(); }
});
