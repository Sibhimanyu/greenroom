'use strict';
// The email a person gets when a session is shared with them, and what the share answer says about it (the web Share dialog and the Mac's share sheet read it).
//   mailFor({ownerName, title, mode, link})   {subject, text, html}   mode 'view' | 'edit'
//   deliveryOf(email, r, { from })              {email, mail: 'sent' | 'sent_fallback' | 'not_set_up' | 'failed', via?}
//     r is plans.js deliver()'s answer: {mail: 'sent', mailFrom?}  (mailFrom = the sharer's own Zoho Mail address; none = Catalyst Mail from MAIL_FROM, `from`),
//     {mail: 'needs_mail'} (no Zoho Mail scopes and no fixed sender) or {mail: 'failed'}.
//   invitedAtOf(row)                            ms or 0
//   sessionLink(origin, id)                     the address the email carries (works only for people with access)
const ML = require('./mail-layout');
const oneLine = ML.oneLine;

// When the row was made (the Data Store's own CREATEDTIME, or a `created` number): ms, or 0 when unknown. The share answer is not stored on the row (no column for it).
const invitedAtOf = (row) => { const t = row && (row.created || (row.CREATEDTIME ? Date.parse(row.CREATEDTIME) : 0)); return Number.isFinite(Number(t)) && Number(t) > 0 ? Number(t) : 0; };

// `room` on the link: the sign-in page reads it and says who to sign in as.
const sessionLink = (origin, id, room, page = '/app/session/') => String(origin || '').replace(/\/+$/, '') + page + '?id=' + encodeURIComponent(String(id)) + (room ? '&room=1' : '');

function mailFor({ ownerName, title, mode, link, room, lab }) {
  const owner = oneLine(ownerName, 80) || 'Someone';
  const name = oneLine(title, 120) || 'a session';
  const edit = mode === 'edit';
  if (lab === true) {   // Greenroom Lab (lab.js)
    const r = ML.layout({
      origin: ML.originOf(link),
      preheader: name + '. Sign in with the address this was sent to.',
      heading: owner + ' shared a Lab recording with you',
      intro: 'Open it and sign in with this email address.',
      title: name,
      titleLabel: 'Lab recording',
      details: [['Your access', edit ? 'Can edit' : 'Can view', edit ? 'You can rename it, share it and see everything that was recorded.' : 'You can watch it.']],
      note: 'The link opens only for people the recording is shared with.',
      button: { text: 'Open the recording', link },
      footer: 'Sent by Greenroom on behalf of ' + owner + '. If you were not expecting this, you can ignore it.',
    });
    return { subject: owner + ' shared the Lab recording "' + name + '" with you', text: r.text, html: r.html };
  }
  if (room === true) {   // Greenroom Rooms: a recording, sent
    const r = ML.layout({
      origin: ML.originOf(link),
      preheader: name + '. Sign in with the address this was sent to.',
      heading: owner + ' sent you a recording',
      intro: 'Sign in with the address this was sent to, to watch it.',
      title: name,
      titleLabel: 'Recording',
      details: [['Your access', edit ? 'Can edit' : 'Can view', edit ? 'Change it in the Mac editor and send it on.' : 'You can watch it.']],
      note: 'The link opens only for people it was sent to.',
      button: { text: 'Watch the recording', link },
      footer: 'Sent by Greenroom on behalf of ' + owner + '. If you were not expecting this, you can ignore it.',
    });
    return { subject: owner + ' sent you a recording: ' + name, text: r.text, html: r.html };
  }
  const m = ML.layout({
    origin: ML.originOf(link),
    preheader: name + '. ' + (edit ? 'You can edit it.' : 'You can view it.'),
    heading: owner + ' shared a session with you',
    intro: 'Open it and sign in with this email address.',
    title: name,
    details: [['Your access', edit ? 'Can edit' : 'Can view', edit ? 'Save new versions from the Mac editor and share it onward.' : 'You can watch it and read the notes.']],
    note: 'The link opens only for people the session is shared with.',
    button: { text: 'Open the session', link },
    footer: 'Sent by Greenroom on behalf of ' + owner + '. If you were not expecting this, you can ignore it.',
  });
  return { subject: owner + ' shared "' + name + '" with you', text: m.text, html: m.html };
}

function deliveryOf(email, r, { from = '' } = {}) {
  const m = r && r.mail;
  if (m === 'sent') return r.mailFrom ? { email, mail: 'sent', via: r.mailFrom } : { email, mail: 'sent_fallback', ...(r.via || from ? { via: r.via || from } : {}) };
  if (m === 'failed') return { email, mail: 'failed' };
  return { email, mail: 'not_set_up' };
}

module.exports = { invitedAtOf, mailFor, deliveryOf, sessionLink };
