'use strict';
// The email a person gets when a session is shared with them, and what the share answer says about it (the web Share dialog and the Mac's share sheet read it).
//   mailFor({ownerName, title, mode, link})   {subject, text, html}   mode 'view' | 'edit'
//   deliveryOf(email, r, { from })              {email, mail: 'sent' | 'sent_fallback' | 'not_set_up' | 'failed', via?}
//     r is plans.js deliver()'s answer: {mail: 'sent', mailFrom?}  (mailFrom = the sharer's own Zoho Mail address; none = Catalyst Mail from MAIL_FROM, `from`),
//     {mail: 'needs_mail'} (no Zoho Mail scopes and no fixed sender) or {mail: 'failed'}.
//   invitedAtOf(row)                            ms or 0
//   sessionLink(origin, id)                     the address the email carries (works only for people with access)
const esc = (s) => String(s).replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;').replace(/"/g, '&quot;');
const oneLine = (s, n) => String(s || '').replace(/[\r\n]+/g, ' ').trim().slice(0, n);

// When the row was made (the Data Store's own CREATEDTIME, or a `created` number): ms, or 0 when unknown. The share answer is not stored on the row (no column for it).
const invitedAtOf = (row) => { const t = row && (row.created || (row.CREATEDTIME ? Date.parse(row.CREATEDTIME) : 0)); return Number.isFinite(Number(t)) && Number(t) > 0 ? Number(t) : 0; };

const sessionLink = (origin, id) => String(origin || '').replace(/\/+$/, '') + '/app/session/?id=' + encodeURIComponent(String(id));

function mailFor({ ownerName, title, mode, link }) {
  const owner = oneLine(ownerName, 80) || 'Someone';
  const name = oneLine(title, 120) || 'a session';
  const access = mode === 'edit' ? 'You can edit it: save new versions from the Mac editor and share it onward.' : 'You can view it.';
  const lines = [
    owner + ' shared a session with you on Greenroom.',
    '',
    'Session: ' + name,
    'Your access: ' + (mode === 'edit' ? 'Can edit' : 'Can view'),
    access,
    '',
    'Open it here and sign in with this email address:',
    link,
    '',
    'The link opens only for people the session is shared with. If you were not expecting this, you can ignore it.',
  ];
  const html = '<p>' + esc(lines[0]) + '</p><p><b>Session:</b> ' + esc(name) + '<br><b>Your access:</b> ' + (mode === 'edit' ? 'Can edit' : 'Can view') + '<br>' + esc(access) + '</p>' +
    '<p>Open it here and sign in with this email address:</p><p><a href="' + esc(link) + '">' + esc(link) + '</a></p>' +
    '<p>The link opens only for people the session is shared with. If you were not expecting this, you can ignore it.</p>';
  return { subject: owner + ' shared "' + name + '" with you', text: lines.join('\n'), html };
}

function deliveryOf(email, r, { from = '' } = {}) {
  const m = r && r.mail;
  if (m === 'sent') return r.mailFrom ? { email, mail: 'sent', via: r.mailFrom } : { email, mail: 'sent_fallback', ...(r.via || from ? { via: r.via || from } : {}) };
  if (m === 'failed') return { email, mail: 'failed' };
  return { email, mail: 'not_set_up' };
}

module.exports = { invitedAtOf, mailFor, deliveryOf, sessionLink };
