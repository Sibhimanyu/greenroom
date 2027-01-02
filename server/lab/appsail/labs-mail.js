'use strict';
// The emails of labs, in the look every Greenroom email shares (mail-layout.js). Pure: -> {subject, text, html}.
const ML = require('./mail-layout');

// A time of day as Lab writes it everywhere (docs/specs/lab-same.md): Greenroom's words with "PM" in capitals kept on the same line, and a day's end as "midnight".
function timeText(ms, tz, end) {
  return ML.whenText(ms, tz).replace(/(\d{1,2}:\d\d) ([ap])m/, (_, t, half) => {
    const time = t + '\u00a0' + half.toUpperCase() + 'M';
    return (t === '11:59' && half === 'p') || (end && t === '12:00' && half === 'a') ? 'midnight' : time;
  });
}

// "Tue 23 Dec 2026, 3:00 PM IST to 5:00 PM IST", in the time zone of whoever's page asked for the mail.
function whenLines(rows, tz) {
  const slots = [...new Set(rows.map((r) => {
    const from = timeText(r.starts, tz), to = timeText(r.ends, tz, true);
    const day = from.slice(0, from.indexOf(',') + 1);
    return from + ' to ' + (to.startsWith(day) ? to.slice(day.length + 1) : to);
  }))];
  return slots.length > 4 ? slots.slice(0, 4).join('; ') + '; and ' + (slots.length - 4) + ' more' : slots.join('; ');
}

const WORDS = {
  asked: (o) => ({ subject: o.by + ' asked for laptops in ' + o.lab, heading: o.by + ' asked for laptops', intro: 'Approve or decline it in the lab’s Admin page.' }),
  approved: (o) => ({ subject: 'Your laptops in ' + o.lab + ' are booked', heading: 'Your request was approved', intro: 'These times are yours.' }),
  partly: (o) => ({ subject: 'Part of your request in ' + o.lab + ' was approved', heading: 'Part of your request was approved', intro: 'These times are yours. The rest is not decided yet.' }),
  declined: (o) => ({ subject: 'Your request in ' + o.lab + ' was declined', heading: 'Your request was declined', intro: 'You can ask again for other times.' }),
  cancelled: (o) => {
    const what = o.asked ? 'request' : 'booking';
    const intro = {
      self: 'You cancelled it.', admin: o.by + ' cancelled it. You can ask again for other times.', removed: o.by + ' removed you from the lab.',
      left: 'You left the lab.', laptop: 'The laptop is no longer in the lab. You can ask again for another.', lab: o.by + ' deleted the lab.',
    };
    return { subject: 'Your ' + what + ' in ' + o.lab + ' was cancelled', heading: 'Your ' + what + ' was cancelled', intro: intro[o.why] || intro.admin };
  },
  scheduled: (o) => ({ subject: o.by + ' booked laptops for you in ' + o.lab, heading: 'Laptops were booked for you', intro: o.by + ' scheduled this for you. Sign in with this email address to see it. You can cancel it.' }),
  given: (o) => ({ subject: 'Your booking in ' + o.lab + ' was given to somebody else', heading: 'Your booking was given to somebody else', intro: o.by + ' gave it to ' + o.to + '. These times are no longer yours.' }),
  changed: (o) => ({ subject: 'Your booking in ' + o.lab + ' was changed', heading: 'Your booking was changed', intro: o.by + ' changed it. These are your laptops and times now.' }),
  invited: (o) => ({ subject: o.by + ' invited you to a session in ' + o.lab, heading: 'You were invited to a session', intro: 'Sign in with this email address to join. You can leave at any time.' }),
  offered: (o) => ({ subject: o.by + ' asked you to be ' + (o.role === 'owner' ? 'the owner' : 'an admin') + ' of ' + o.lab, heading: o.role === 'owner' ? 'You are offered ownership of a lab' : 'You are asked to be an admin', intro: 'Sign in with this email address to accept or refuse.' }),
  freed: (o) => ({ subject: 'Your time on ' + o.laptop + ' was ended', heading: 'An admin freed up a laptop', intro: o.by + ' took the laptop back. A recording that was running is saved first.' }),
};

function mailFor(kind, { lab, by = '', role = '', laptop = '', laptops = [], rows = [], about = '', to = '', why = 'admin', asked = false, link, tz }) {
  const name = ML.oneLine(lab, 80), who = ML.oneLine(by, 80) || 'Someone';
  const w = WORDS[kind]({ lab: name, by: who, role, laptop: ML.oneLine(laptop, 80), to: ML.oneLine(to, 254), why, asked });
  const details = [];
  if (laptops.length) details.push([laptops.length > 1 ? 'Laptops' : 'Laptop', ML.oneLine(laptops.join(', '), 400)]);
  if (rows.length) details.push(['When', whenLines(rows, tz)]);
  if (about) details.push(['What will be tested', ML.oneLine(about, 300)]);
  const r = ML.layout({
    origin: ML.originOf(link), preheader: w.heading + '. ' + name, heading: w.heading, intro: w.intro, title: name, titleLabel: 'Lab', details,
    button: { text: 'Open the lab', link }, footer: 'Sent by Greenroom Lab on behalf of ' + who + '. If you were not expecting this, you can ignore it.',
  });
  return { subject: w.subject, text: r.text, html: r.html };
}

module.exports = { mailFor, whenLines };
