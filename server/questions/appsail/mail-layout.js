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
// Built for the worst mail clients: tables, every style inline, 600px, a padded-anchor button with a VML twin for Outlook. Colours are DESIGN.md's tokens:
// ink #101828, body #475467, line #EAECF0, soft #F9FAFB, --brand-deep #00401C (header band), --brand-green #2F6118 (button fill, white text 7.4:1).
// Lime is never text. A dark-mode <style> block (prefers-color-scheme) swaps to the dark tokens where the client honours it; where a client inverts
// colours itself, every text colour sits on an explicit background, so it stays readable. The logo is the reversed mark (white and lime) on the deep band,
// so it never depends on the page behind it. No em dashes in copy.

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
const C = { ink: '#101828', body: '#475467', line: '#EAECF0', soft: '#F9FAFB', white: '#FFFFFF', deep: '#00401C', green: '#2F6118' };

const DARK_CSS = [
  '@media (prefers-color-scheme: dark) {',
  '  .gr-page { background-color: #0F1115 !important; }',
  '  .gr-shell { background-color: #171A20 !important; border-color: #2A2F38 !important; }',
  '  .gr-card { background-color: #1F232B !important; border-color: #3A404B !important; }',
  '  .gr-ink { color: #F2F4F7 !important; }',
  '  .gr-body { color: #C5CBD5 !important; }',
  '  .gr-rule { border-color: #2A2F38 !important; }',
  '  .gr-btn { background-color: #72B60C !important; border-color: #72B60C !important; }',
  '  .gr-btn a { color: #101828 !important; }',
  '  .gr-link { color: #8FD14F !important; }',
  '}',
].join('\n');

function layout({ origin = '', preheader = '', heading, intro = '', title = '', details = [], note = '', button, after, footer }) {
  const logo = origin ? origin.replace(/\/+$/, '') + '/mail/greenroom-mark.png' : '';
  const href = safeHref(button && button.link);
  const btnText = button ? button.text : '';
  const T = (size, color, extra) => 'font-family:' + FONT + ';font-size:' + size + 'px;color:' + color + ';' + (extra || '');

  const header =
    '<tr><td bgcolor="' + C.deep + '" style="background-color:' + C.deep + ';padding:20px 28px;border-radius:13px 13px 0 0;">' +
      '<table role="presentation" cellpadding="0" cellspacing="0" border="0"><tr>' +
        (logo ? '<td valign="middle" style="padding-right:10px;"><img src="' + esc(logo) + '" width="40" height="40" alt="Greenroom" style="display:block;border:0;outline:none;text-decoration:none;width:40px;height:40px;"></td>' : '') +
        '<td valign="middle" style="' + T(20, '#FFFFFF', 'font-weight:700;letter-spacing:-0.2px;line-height:24px;') + '">Greenroom</td>' +
      '</tr></table>' +
    '</td></tr>';

  const detailRows = details.map(([label, value, sub], i) =>
    '<tr><td class="gr-rule" style="padding:' + (i ? '12px' : '0') + ' 0 0 0;' + (i ? 'border-top:1px solid ' + C.line + ';' : '') + '">' +
      '<div class="gr-body" style="' + T(12, C.body, 'line-height:16px;letter-spacing:0.4px;text-transform:uppercase;') + '">' + esc(label) + '</div>' +
      '<div class="gr-ink" style="' + T(15, C.ink, 'font-weight:600;line-height:22px;padding-top:2px;') + '">' + esc(value) + '</div>' +
      (sub ? '<div class="gr-body" style="' + T(14, C.body, 'line-height:21px;padding-top:2px;') + '">' + esc(sub) + '</div>' : '') +
    '</td></tr>' + (i < details.length - 1 ? '<tr><td style="height:12px;line-height:12px;font-size:12px;">&nbsp;</td></tr>' : '')).join('');

  const card =
    '<table role="presentation" width="100%" cellpadding="0" cellspacing="0" border="0" class="gr-card" bgcolor="' + C.soft + '" style="background-color:' + C.soft + ';border:1px solid ' + C.line + ';border-radius:12px;"><tr><td style="padding:20px 22px;">' +
      (title ? '<div class="gr-ink" style="' + T(18, C.ink, 'font-weight:700;line-height:25px;word-break:break-word;') + '">' + esc(title) + '</div>' + (details.length ? '<div style="height:14px;line-height:14px;font-size:14px;">&nbsp;</div>' : '') : '') +
      (details.length ? '<table role="presentation" width="100%" cellpadding="0" cellspacing="0" border="0">' + detailRows + '</table>' : '') +
    '</td></tr></table>';

  const button_ = href ?
    '<table role="presentation" cellpadding="0" cellspacing="0" border="0" style="margin:0 auto 0 0;"><tr><td class="gr-btn" align="center" bgcolor="' + C.green + '" style="background-color:' + C.green + ';border-radius:10px;mso-padding-alt:0;">' +
      '<!--[if mso]><v:roundrect xmlns:v="urn:schemas-microsoft-com:vml" xmlns:w="urn:schemas-microsoft-com:office:word" href="' + esc(href) + '" style="height:50px;v-text-anchor:middle;width:240px;" arcsize="20%" strokecolor="' + C.green + '" fillcolor="' + C.green + '"><w:anchorlock/><center style="color:#FFFFFF;font-family:Arial,sans-serif;font-size:16px;font-weight:bold;">' + esc(btnText) + '</center></v:roundrect><![endif]-->' +
      '<!--[if !mso]><!--><a href="' + esc(href) + '" target="_blank" style="' + T(16, '#FFFFFF', 'font-weight:700;line-height:20px;text-decoration:none;display:inline-block;padding:15px 32px;border-radius:10px;') + '">' + esc(btnText) + '</a><!--<![endif]-->' +
    '</td></tr></table>' : '';

  const fallback = href ?
    '<p class="gr-body" style="' + T(13, C.body, 'line-height:20px;margin:0 0 4px 0;') + '">Or paste this link into your browser:</p>' +
    '<p style="' + T(13, C.green, 'line-height:20px;margin:0;word-break:break-all;') + '"><a class="gr-link" href="' + esc(href) + '" style="color:' + C.green + ';text-decoration:underline;">' + esc(href) + '</a></p>' : '';

  const afterHref = after ? safeHref(after.link) : '';
  const afterRow = afterHref ?
    '<tr><td style="padding:20px 28px 0 28px;"><p class="gr-body" style="' + T(14, C.body, 'line-height:21px;margin:0;') + '">' + esc(after.text) + ' <a class="gr-link" href="' + esc(afterHref) + '" style="color:' + C.green + ';font-weight:600;text-decoration:underline;">' + esc(after.linkText) + '</a></p></td></tr>' : '';

  const html =
    '<!DOCTYPE html>\n<html lang="en" xmlns="http://www.w3.org/1999/xhtml" xmlns:v="urn:schemas-microsoft-com:vml" xmlns:o="urn:schemas-microsoft-com:office:office">\n<head>\n' +
    '<meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1">' +
    '<meta name="color-scheme" content="light dark"><meta name="supported-color-schemes" content="light dark">' +
    '<meta http-equiv="X-UA-Compatible" content="IE=edge">' +
    '<!--[if mso]><xml><o:OfficeDocumentSettings><o:PixelsPerInch>96</o:PixelsPerInch></o:OfficeDocumentSettings></xml><![endif]-->' +
    '<title>' + esc(heading) + '</title>\n<style>:root { color-scheme: light dark; supported-color-schemes: light dark; }\n' + DARK_CSS + '</style>\n</head>\n' +
    '<body class="gr-page" style="margin:0;padding:0;background-color:' + C.soft + ';" bgcolor="' + C.soft + '">' +
    '<div style="display:none;max-height:0;overflow:hidden;opacity:0;mso-hide:all;font-size:1px;line-height:1px;color:' + C.soft + ';">' + esc(preheader || heading) + '&#8199;&#847;&#8199;&#847;&#8199;&#847;</div>' +
    '<table role="presentation" class="gr-page" width="100%" cellpadding="0" cellspacing="0" border="0" bgcolor="' + C.soft + '" style="background-color:' + C.soft + ';"><tr><td align="center" style="padding:24px 12px;">' +
      '<table role="presentation" class="gr-shell" width="600" cellpadding="0" cellspacing="0" border="0" bgcolor="' + C.white + '" style="width:100%;max-width:600px;background-color:' + C.white + ';border:1px solid ' + C.line + ';border-radius:14px;">' +
        header +
        '<tr><td style="padding:28px 28px 8px 28px;">' +
          '<h1 class="gr-ink" style="' + T(22, C.ink, 'font-weight:700;line-height:30px;margin:0;letter-spacing:-0.3px;') + '">' + esc(heading) + '</h1>' +
          (intro ? '<p class="gr-body" style="' + T(15, C.body, 'line-height:23px;margin:10px 0 0 0;') + '">' + esc(intro) + '</p>' : '') +
        '</td></tr>' +
        ((title || details.length) ? '<tr><td style="padding:16px 28px 4px 28px;">' + card + '</td></tr>' : '') +
        (note ? '<tr><td style="padding:12px 28px 0 28px;"><p class="gr-body" style="' + T(14, C.body, 'line-height:21px;margin:0;') + '">' + esc(note) + '</p></td></tr>' : '') +
        (href ? '<tr><td style="padding:22px 28px 0 28px;">' + button_ + '</td></tr><tr><td style="padding:20px 28px 0 28px;">' + fallback + '</td></tr>' : '') + afterRow +
        '<tr><td style="padding:28px 28px 0 28px;"><table role="presentation" width="100%" cellpadding="0" cellspacing="0" border="0"><tr><td class="gr-rule" style="border-top:1px solid ' + C.line + ';font-size:1px;line-height:1px;">&nbsp;</td></tr></table></td></tr>' +
        '<tr><td style="padding:14px 28px 26px 28px;"><p class="gr-body" style="' + T(12, C.body, 'line-height:18px;margin:0;') + '">' + esc(footer) + '</p></td></tr>' +
      '</table>' +
    '</td></tr></table></body></html>';

  const text = [heading, '', intro, intro ? '' : null, title ? 'Session: ' + title : null, ...details.map(([l, v, s]) => l + ': ' + v + (s ? '\n' + s : '')), (title || details.length) ? '' : null,
    note, note ? '' : null, button && button.link ? btnText + ':' : null, button && button.link ? oneLine(button.link, 2000) : null, button && button.link ? '' : null, afterHref ? after.text + ' ' + after.linkText + ': ' + afterHref : null, afterHref ? '' : null, footer].filter((x) => x !== null).join('\n');
  return { html, text };
}

module.exports = { layout, whenText, cleanZone, oneLine, esc, originOf, FONT, C };
