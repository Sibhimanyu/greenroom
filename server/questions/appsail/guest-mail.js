'use strict';
// POST /api/rooms/guest-mail {email, link, title, role?} -> {mail: 'sent' | 'failed' | 'needs_mail', from?}
// A signed-in host emails one guest their room's link (plans/rooms/briefs/day-21-guest-email.md). `role` is 'participant' (the
// default: a meeting link) or 'presenter' (this service's own /present/#CODE; day-23-roles.md). Neither needs an account. Sent as crew invites are
// (sessions.deliver: the host's own mailbox first, then the service's sender) in the same mail layout.
// Nothing is stored: no table, no list, and no address in any log. The limits live in this process's memory, so each instance
// counts its own and a restart forgets; the address waiting to be sent again is held only as a hash.

const crypto = require('node:crypto');
const ML = require('./mail-layout');
const R = require('./session-rules');
const { fromOurPage } = require('./auth');
const { cleanMeetingURL } = require('./guest-rules');

const HOUR = 60 * 60 * 1000;
const PER_HOUR = 60;                 // emails an account may try to send
const MAX_ACCOUNTS = 5000;           // memory guard
// The service's own addresses (the Mac's QuestionsRules), with PUBLIC_ORIGIN when set. Fixed, never read from the request: a
// forged Host header must not make this service mail somebody a link to another site.
const OWN_ORIGINS = ['https://greenroom.catalystappsail.in', 'https://greenroom-50047860247.development.catalystappsail.in'];
const PRESENT_CODE = /^\/present\/#[0-9]{6}$/;

const out = (status, body) => ({ status, body });
const err = (status, error, extra = {}) => out(status, { error, ...extra });

// The link when it is exactly one of `origins` + /present/#CODE, else ''.
function cleanPresentURL(v, origins) {
  if (typeof v !== 'string') return '';
  const o = origins.find((x) => x.startsWith('https://') && v.startsWith(x + '/'));
  return o && PRESENT_CODE.test(v.slice(o.length)) ? v : '';
}

function mailFor({ name, title, link, origin, presenter = false }) {
  const who = ML.oneLine(name, 80) || 'Someone';
  const room = ML.oneLine(title, 120) || 'a room';
  const subject = who + (presenter ? ' invited you to present in ' : ' invited you to ') + room;
  const m = ML.layout({
    origin: ML.originOf(origin),     // the logo is ours; the link is the meeting service's
    heading: subject,
    intro: presenter ? 'Type your name and share your screen. No account needed. Works until this room is closed.' : 'The host lets you in when you arrive.',
    button: { text: presenter ? 'Open' : 'Join', link },
    footer: 'Sent by Greenroom on behalf of ' + who + '. If you were not expecting this, you can ignore it.',
  });
  return { subject, text: m.text, html: m.html };
}

function makeGuestMail({ auth, deliver, origin, publicOrigin = () => process.env.PUBLIC_ORIGIN || '', clock = Date.now }) {
  const own = () => [String(publicOrigin()).replace(/\/+$/, ''), ...OWN_ORIGINS].filter(Boolean);
  const accounts = new Map();        // userId -> { tries: [ms], last: Map(address hash -> ms) }

  function account(id, now) {
    const a = accounts.get(id) || { tries: [], last: new Map() };
    a.tries = a.tries.filter((t) => now - t < HOUR);
    for (const [k, t] of a.last) if (now - t >= R.RESEND_COOLDOWN_MS) a.last.delete(k);
    if (!accounts.has(id)) {
      if (accounts.size >= MAX_ACCOUNTS) for (const [k, v] of accounts) if (!v.tries.some((t) => now - t < HOUR)) accounts.delete(k);
      if (accounts.size >= MAX_ACCOUNTS) accounts.clear();
      accounts.set(id, a);
    }
    return a;
  }

  async function handle({ method, req, body = {} }) {
    if (method !== 'POST') return err(405, 'method not allowed');
    const me = await auth.userFor(req);
    if (!me) return err(401, 'Sign in first.');
    if (!(me.deviceId || fromOurPage(req.headers))) return err(403, 'forbidden');
    const b = body && typeof body === 'object' ? body : {};
    const email = R.normEmail(b.email);
    if (!email) return err(400, 'That does not look like an email address.');
    const role = b.role === undefined ? 'participant' : b.role;
    if (role !== 'participant' && role !== 'presenter') return err(400, 'That role cannot be invited here.');
    const presenter = role === 'presenter';
    const link = presenter ? cleanPresentURL(b.link, own()) : cleanMeetingURL(b.link);
    if (!link) return err(400, 'That link cannot be sent.');

    const now = clock();
    const a = account(String(me.userId), now);
    const to = crypto.createHash('sha256').update(email).digest('hex');
    const wait = R.resendWait({ sent_at: a.last.get(to) }, now);
    if (wait > 0) return err(429, 'Sent a moment ago. You can send it again in ' + (wait === 1 ? '1 second.' : wait + ' seconds.'), { retryAfter: wait });
    if (a.tries.length >= PER_HOUR) return err(429, 'That is a lot of invites. Try again later.', { retryAfter: Math.max(1, Math.ceil((a.tries[0] + HOUR - now) / 1000)) });
    // Taken before the mail goes, so two presses at once send one.
    a.tries.push(now);
    a.last.set(to, now);

    const content = mailFor({ name: me.name || me.email, title: typeof b.title === 'string' ? b.title : '', link, origin: presenter ? link : origin(req), presenter });
    let sent = { mail: 'failed' };
    try { sent = await deliver({ req, me, to: email, what: 'guest', content, quiet: true }); } catch (_) { console.error('guest mail not sent'); }
    if (sent.mail !== 'sent') a.last.delete(to);   // only a mail that left starts the wait, as for crew invites
    const from = sent.mailFrom || sent.via;
    return out(200, { mail: sent.mail, ...(from ? { from } : {}) });
  }

  return { handle };
}

module.exports = { makeGuestMail, mailFor, PER_HOUR };
