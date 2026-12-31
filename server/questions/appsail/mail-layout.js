'use strict';
// The one look every Greenroom email shares (invites, host request, share). Pure: strings in, strings out.
//   layout({ origin, preheader, heading, intro, title, details, note, button: {text, link}, after: {text, linkText, link}, footer })  {html, text}
//     details: [[label, value, sub?]]   (value is bold; sub is a plain sentence under it)
//   whenText(ms, tz)   "Tue 23 Dec 2026, 3:00 pm IST", in the inviter's own time zone (cleanZone: bad or missing zone = UTC)
//   cleanZone(tz)      a valid IANA zone name, else 'UTC'
//   oneLine(s, n)      one trimmed line of at most n characters (no newlines)
//   esc(s)             HTML-escape text and attribute values
//   originOf(link)     the origin of a link, '' when it is not an http(s) address (the logo is served from the same origin the links use)
//
// Built for the worst mail clients: tables, every style inline, 600px, a padded-anchor button with a VML twin for Outlook. The look is the web app's: a white
// sheet on warm cream (#F7F2EA), ink #101828, body #475467, a pill button in --brand-deep #00401C (white text), links in --brand-green #2F6118. Lime is never text.
// Always light (owner, 2026-12-22): there is no dark-mode block, because a mail app in dark mode often keeps a white window around the mail. The page asks for
// light only; a client that inverts colours itself still finds every text on its own background, and the logo file carries its own white. No em dashes in copy.

const esc = (s) => String(s == null ? '' : s).replace(/[&<>"']/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' })[c]);
const oneLine = (s, n) => String(s == null ? '' : s).replace(/[\r\n\u2028\u2029]+/g, ' ').trim().slice(0, n);

const originOf = (link) => {
  try { const u = new URL(String(link)); return u.protocol === 'https:' || u.protocol === 'http:' ? u.origin : ''; } catch (_) { return ''; }
};
const safeHref = (link) => (originOf(link) ? String(link) : '');

// ---- time ----
function cleanZone(tz) {
  const z = typeof tz === 'string' ? tz.trim() : '';
  if (!/^[A-Za-z][A-Za-z0-9_+\-]*(\/[A-Za-z0-9_+\-]+){0,2}$/.test(z) || z.length > 64) return 'UTC';
  try { new Intl.DateTimeFormat('en-US', { timeZone: z }); return z; } catch (_) { return 'UTC'; }
}
// A short zone name people know: IST, BST, CET, PST. en-US only knows US ones (it says GMT+5:30 for India), so a few English locales are tried in turn.
const ZONE_LOCALES = ['en-US', 'en-GB', 'en-IN', 'en-AU', 'en-CA', 'en-NZ', 'en-ZA'];
function zoneName(ms, zone) {
  if (zone === 'UTC') return 'UTC';
  let fallback = '';
  for (const loc of ZONE_LOCALES) {
    const p = new Intl.DateTimeFormat(loc, { timeZone: zone, timeZoneName: 'short' }).formatToParts(ms).find((x) => x.type === 'timeZoneName');
    const n = p ? p.value : '';
    if (!n) continue;
    if (!fallback) fallback = n;
    if (!/^(GMT|UTC)[+\-\u2212]/.test(n)) return n;
  }
  return (fallback || zone).replace('\u2212', '-');
}
function whenText(ms, tz) {
  const t = Number(ms) || 0;
  const zone = cleanZone(tz);
  const parts = {};
  for (const p of new Intl.DateTimeFormat('en-US', { timeZone: zone, weekday: 'short', day: 'numeric', month: 'short', year: 'numeric', hour: 'numeric', minute: '2-digit', hour12: true }).formatToParts(t)) parts[p.type] = p.value;
  return parts.weekday + ' ' + parts.day + ' ' + parts.month + ' ' + parts.year + ', ' + parts.hour + ':' + parts.minute + ' ' + String(parts.dayPeriod || '').toLowerCase() + ' ' + zoneName(t, zone);
}

// ---- layout ----
const FONT = "-apple-system, BlinkMacSystemFont, 'SF Pro Text', 'Segoe UI', Roboto, Helvetica, Arial, sans-serif";
const C = { ink: '#101828', body: '#475467', line: '#EBE4D8', page: '#F7F2EA', soft: '#FBF9F5', white: '#FFFFFF', deep: '#00401C', green: '#2F6118' };

function layout({ origin = '', preheader = '', heading, intro = '', title = '', details = [], note = '', button, after, footer, titleLabel = 'Session' }) {
  const logo = origin ? origin.replace(/\/+$/, '') + '/mail/greenroom-mark-light.png' : '';
  const href = safeHref(button && button.link);
  const btnText = button ? button.text : '';
  const T = (size, color, extra) => 'font-family:' + FONT + ';font-size:' + size + 'px;color:' + color + ';' + (extra || '');

  const header =
    '<tr><td bgcolor="' + C.white + '" style="background-color:' + C.white + ';padding:28px 32px 0 32px;border-radius:23px 23px 0 0;">' +
      '<table role="presentation" cellpadding="0" cellspacing="0" border="0"><tr>' +
        (logo ? '<td valign="middle" style="padding-right:10px;"><img src="' + esc(logo) + '" width="32" height="32" alt="Greenroom" style="display:block;border:0;outline:none;text-decoration:none;width:32px;height:32px;"></td>' : '') +
        '<td valign="middle" style="' + T(17, C.deep, 'font-weight:700;letter-spacing:-0.2px;line-height:22px;') + '">Greenroom</td>' +
      '</tr></table>' +
    '</td></tr>';

  const detailRows = details.map(([label, value, sub], i) =>
    '<tr><td style="padding:' + '0;">' +
      '<div style="' + T(13, C.body, 'line-height:18px;') + '">' + esc(label) + '</div>' +
      '<div style="' + T(15, C.ink, 'font-weight:600;line-height:22px;padding-top:2px;') + '">' + esc(value) + '</div>' +
      (sub ? '<div style="' + T(14, C.body, 'line-height:21px;padding-top:2px;') + '">' + esc(sub) + '</div>' : '') +
    '</td></tr>' + (i < details.length - 1 ? '<tr><td style="height:12px;line-height:12px;font-size:12px;">&nbsp;</td></tr>' : '')).join('');

  const card =
    '<table role="presentation" width="100%" cellpadding="0" cellspacing="0" border="0" bgcolor="' + C.soft + '" style="background-color:' + C.soft + ';border:1px solid ' + C.line + ';border-radius:16px;"><tr><td style="padding:20px 22px;">' +
      (title ? '<div style="' + T(18, C.ink, 'font-weight:700;line-height:25px;word-break:break-word;') + '">' + esc(title) + '</div>' + (details.length ? '<div style="height:14px;line-height:14px;font-size:14px;">&nbsp;</div>' : '') : '') +
      (details.length ? '<table role="presentation" width="100%" cellpadding="0" cellspacing="0" border="0">' + detailRows + '</table>' : '') +
    '</td></tr></table>';

  const button_ = href ?
    '<table role="presentation" cellpadding="0" cellspacing="0" border="0" style="margin:0 auto 0 0;"><tr><td align="center" bgcolor="' + C.deep + '" style="background-color:' + C.deep + ';border-radius:999px;mso-padding-alt:0;">' +
      '<!--[if mso]><v:roundrect xmlns:v="urn:schemas-microsoft-com:vml" xmlns:w="urn:schemas-microsoft-com:office:word" href="' + esc(href) + '" style="height:50px;v-text-anchor:middle;width:240px;" arcsize="50%" strokecolor="' + C.deep + '" fillcolor="' + C.deep + '"><w:anchorlock/><center style="color:#FFFFFF;font-family:Arial,sans-serif;font-size:16px;font-weight:bold;">' + esc(btnText) + '</center></v:roundrect><![endif]-->' +
      '<!--[if !mso]><!--><a href="' + esc(href) + '" target="_blank" style="' + T(15, '#FFFFFF', 'font-weight:700;line-height:20px;text-decoration:none;display:inline-block;padding:14px 28px;border-radius:999px;') + '">' + esc(btnText) + '</a><!--<![endif]-->' +
    '</td></tr></table>' : '';

  const fallback = href ?
    '<p style="' + T(13, C.body, 'line-height:20px;margin:0 0 4px 0;') + '">Or paste this link into your browser:</p>' +
    '<p style="' + T(13, C.green, 'line-height:20px;margin:0;word-break:break-all;') + '"><a href="' + esc(href) + '" style="color:' + C.green + ';text-decoration:underline;">' + esc(href) + '</a></p>' : '';

  const afterHref = after ? safeHref(after.link) : '';
  const afterRow = afterHref ?
    '<tr><td style="padding:20px 32px 0 32px;"><p style="' + T(14, C.body, 'line-height:21px;margin:0;') + '">' + esc(after.text) + ' <a href="' + esc(afterHref) + '" style="color:' + C.green + ';font-weight:600;text-decoration:underline;">' + esc(after.linkText) + '</a></p></td></tr>' : '';

  const html =
    '<!DOCTYPE html>\n<html lang="en" xmlns="http://www.w3.org/1999/xhtml" xmlns:v="urn:schemas-microsoft-com:vml" xmlns:o="urn:schemas-microsoft-com:office:office">\n<head>\n' +
    '<meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1">' +
    '<meta name="color-scheme" content="light only"><meta name="supported-color-schemes" content="light only">' +
    '<meta http-equiv="X-UA-Compatible" content="IE=edge">' +
    '<!--[if mso]><xml><o:OfficeDocumentSettings><o:PixelsPerInch>96</o:PixelsPerInch></o:OfficeDocumentSettings></xml><![endif]-->' +
    '<title>' + esc(heading) + '</title>\n<style>:root { color-scheme: light only; supported-color-schemes: light; }</style>\n</head>\n' +
    '<body style="margin:0;padding:0;background-color:' + C.page + ';" bgcolor="' + C.page + '">' +
    '<div style="display:none;max-height:0;overflow:hidden;opacity:0;mso-hide:all;font-size:1px;line-height:1px;color:' + C.page + ';">' + esc(preheader || heading) + '&#8199;&#847;&#8199;&#847;&#8199;&#847;</div>' +
    '<table role="presentation" width="100%" cellpadding="0" cellspacing="0" border="0" bgcolor="' + C.page + '" style="background-color:' + C.page + ';"><tr><td align="center" style="padding:24px 12px;">' +
      '<table role="presentation" width="600" cellpadding="0" cellspacing="0" border="0" bgcolor="' + C.white + '" style="width:100%;max-width:600px;background-color:' + C.white + ';border:1px solid ' + C.line + ';border-radius:24px;">' +
        header +
        '<tr><td style="padding:24px 32px 8px 32px;">' +
          '<h1 style="' + T(22, C.ink, 'font-weight:700;line-height:30px;margin:0;letter-spacing:-0.3px;') + '">' + esc(heading) + '</h1>' +
          (intro ? '<p style="' + T(15, C.body, 'line-height:23px;margin:10px 0 0 0;') + '">' + esc(intro) + '</p>' : '') +
        '</td></tr>' +
        ((title || details.length) ? '<tr><td style="padding:16px 32px 4px 32px;">' + card + '</td></tr>' : '') +
        (note ? '<tr><td style="padding:12px 32px 0 32px;"><p style="' + T(14, C.body, 'line-height:21px;margin:0;') + '">' + esc(note) + '</p></td></tr>' : '') +
        (href ? '<tr><td style="padding:22px 32px 0 32px;">' + button_ + '</td></tr><tr><td style="padding:20px 32px 0 32px;">' + fallback + '</td></tr>' : '') + afterRow +
        '<tr><td style="padding:28px 32px 0 32px;"><table role="presentation" width="100%" cellpadding="0" cellspacing="0" border="0"><tr><td style="border-top:1px solid ' + C.line + ';font-size:1px;line-height:1px;">&nbsp;</td></tr></table></td></tr>' +
        '<tr><td style="padding:14px 32px 28px 32px;"><p style="' + T(12, C.body, 'line-height:18px;margin:0;') + '">' + esc(footer) + '</p></td></tr>' +
      '</table>' +
    '</td></tr></table></body></html>';

  const text = [heading, '', intro, intro ? '' : null, title ? titleLabel + ': ' + title : null, ...details.map(([l, v, s]) => l + ': ' + v + (s ? '\n' + s : '')), (title || details.length) ? '' : null,
    note, note ? '' : null, button && button.link ? btnText + ':' : null, button && button.link ? oneLine(button.link, 2000) : null, button && button.link ? '' : null, afterHref ? after.text + ' ' + after.linkText + ': ' + afterHref : null, afterHref ? '' : null, footer].filter((x) => x !== null).join('\n');
  return { html, text };
}

module.exports = { layout, whenText, cleanZone, oneLine, esc, originOf, FONT, C };
