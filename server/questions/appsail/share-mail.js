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

const sessionLink = (origin, id) => String(origin || '').replace(/\/+$/, '') + '/app/session/?id=' + encodeURIComponent(String(id));

function mailFor({ ownerName, title, mode, link }) {
  const owner = oneLine(ownerName, 80) || 'Someone';
  const name = oneLine(title, 120) || 'a session';
  const edit = mode === 'edit';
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
