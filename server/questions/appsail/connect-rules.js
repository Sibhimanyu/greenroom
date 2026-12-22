'use strict';
// Connect when needed (docs/specs/connect-when-needed.md). Pure rules, no network, no tables.
//   cleanNext(v)            -> a same-origin relative path or '' (CW1: nothing else is ever redirected to)
//   packCtx({next, tab, who}) -> '' | a short url-safe string carried inside the signed OAuth state / connect ticket. who = {name, email} of the
//                              account that asked, set only by the server (ctxFromRequest never does), for the question page (AS2)
//   splitState(s)           -> {id, next, tab, who?}: s is '<id>^<ctx>' (the ctx part is optional; an id never holds '^')
//   withCtx(id, ctx)        -> '<id>^<ctx>' or '<id>'
//   backLabel(next)         -> 'Back to the session' ... the button words for a path
//   ctxFromRequest(query, body) -> {next, tab} from a connect call's query string and JSON body
//   OWNER_NUDGE_MS, nudgeDue(lastAt, now)   -> the once-per-24-hours rule for telling an owner to reconnect WorkDrive
//   nudgeMail({ownerName, requesterName, title, link})  -> {subject, text, html}
//   adminNote({app, clientId, scopes, what})            -> the short request an IT admin can act on
const ML = require('./mail-layout');
const MAX_NEXT = 300;
const OWNER_NUDGE_MS = 24 * 60 * 60 * 1000;

// A path that stays on this site: one leading "/", then anything that is not "//", a backslash, a control character or a scheme. Rejected
// outright (not repaired): "//evil.example", "/\\evil", "https://x", "javascript:x", "/a//b", "/api/..." (JSON, never a page), over 300 characters.
function cleanNext(v) {
  if (typeof v !== 'string') return '';
  const s = v.trim();
  if (!s || s.length > MAX_NEXT) return '';
  if (s[0] !== '/' || s[1] === '/' || s[1] === '\\') return '';
  if (/[\u0000-\u001f\u007f\\]/.test(s)) return '';
  if (s.includes('//')) return '';
  if (/^\/+[a-z][a-z0-9+.\-]*:/i.test(s)) return '';
  if (/%(2f|5c|0a|0d|00)/i.test(s.split('?')[0]) && /%(5c|0a|0d|00)/i.test(s.split('?')[0])) return '';
  if (/^\/api(\/|$)/i.test(s)) return '';
  return s;
}

const b64 = (s) => Buffer.from(s, 'utf8').toString('base64url');
const whoOf = (w) => {
  const name = String((w && w.name) || '').slice(0, 60), email = String((w && w.email) || '').slice(0, 254);
  return name || email ? { name, email } : null;
};
function packCtx({ next = '', tab = false, who = null } = {}) {
  const n = cleanNext(next), w = whoOf(who);
  if (!n && !tab && !w) return '';
  return b64(JSON.stringify({ n, t: tab ? 1 : 0, ...(w ? { w: [w.name, w.email] } : {}) }));
}
function unpackCtx(s) {
  if (typeof s !== 'string' || !s || s.length > 1200 || !/^[A-Za-z0-9_\-]+$/.test(s)) return { next: '', tab: false };
  try {
    const o = JSON.parse(Buffer.from(s, 'base64url').toString('utf8'));
    const who = o && Array.isArray(o.w) ? whoOf({ name: o.w[0], email: o.w[1] }) : null;
    return { next: cleanNext(o && o.n), tab: !!(o && o.t === 1), ...(who ? { who } : {}) };   // checked again on the way out: a state is only as good as what signed it
  } catch (_) { return { next: '', tab: false }; }
}
const withCtx = (id, ctx) => { const c = packCtx(ctx); return c ? String(id) + '^' + c : String(id); };
function splitState(s) {
  const str = String(s || ''), i = str.indexOf('^');
  if (i < 0) return { id: str, next: '', tab: false };
  return { id: str.slice(0, i), ...unpackCtx(str.slice(i + 1)) };
}
function ctxFromRequest(query, body) {
  const q = query || {}, b = body && typeof body === 'object' ? body : {};
  const next = cleanNext(typeof b.next === 'string' ? b.next : q.next);
  const tab = b.tab !== undefined ? b.tab === true || b.tab === 1 || b.tab === '1' : q.tab === '1';
  return { next, tab };
}

// "Back to the session": the words for the button that returns to a path.
function backLabel(next) {
  const p = String(cleanNext(next) || '').split('?')[0];
  if (!p) return 'Go to your sessions';
  if (p.startsWith('/app/session')) return 'Back to the session';
  if (p.startsWith('/app/account')) return 'Back to your account';
  if (p.startsWith('/app/planned') || p.startsWith('/app/scheduled')) return 'Back to Sessions';
  if (p.startsWith('/app/sessions') || p === '/app/' || p === '/app') return 'Back to your sessions';
  if (p.startsWith('/app/shared')) return 'Back to Shared with me';
  return 'Back to Greenroom';
}

// ---- telling an owner (CW5): at most once per session and owner in 24 hours
const nudgeDue = (lastAt, now) => !(Number(lastAt) > 0) || Number(now) - Number(lastAt) >= OWNER_NUDGE_MS;
const oneLine = (s, n) => String(s || '').replace(/[\r\n]+/g, ' ').trim().slice(0, n);
function nudgeMail({ ownerName, requesterName, title, link }) {
  const o = oneLine(ownerName, 80) || 'there', r = oneLine(requesterName, 80) || 'Someone', t = oneLine(title, 120) || 'a session';
  const m = ML.layout({
    origin: ML.originOf(link),
    preheader: r + ' tried to open "' + t + '". Reconnect WorkDrive to fix it.',
    heading: 'Your WorkDrive connection needs setting up again',
    intro: 'Hi ' + o + ', ' + r + ' tried to use "' + t + '" on Greenroom, but it could not open. Reconnecting takes a few seconds.',
    details: [['What stops working until then', 'Playing and uploading', 'People you shared the session with cannot play or upload it.']],
    note: 'You will not get another reminder about this session for a day.',
    button: { text: 'Reconnect WorkDrive', link },
    footer: 'Sent by Greenroom. If you were not expecting this, you can ignore it.',
  });
  return { subject: 'Reconnect WorkDrive for Greenroom', text: m.text, html: m.html };
}

// The note a person pastes to their Zoho admin. `what` = 'workdrive' | 'mail'.
function adminNote({ app = 'Greenroom', clientId = '', scopes = [], what = 'workdrive' } = {}) {
  const list = (scopes || []).filter(Boolean);
  return [
    'Hello,',
    '',
    'I would like to use ' + app + ' (greenroom, a tool for recording and sharing sessions) with my Zoho account. Zoho blocks it for our organisation, so it cannot connect to ' + (what === 'mail' ? 'my Zoho Mail' : 'my WorkDrive') + '.',
    '',
    'Please allow the third-party app "' + app + '"' + (clientId ? ' (client ID ' + clientId + ')' : '') + ' in the Zoho admin console (API access / connected apps).',
    list.length ? 'The scopes it asks for: ' + list.join(', ') + '.' : '',
    '',
    'It only works with the files and mail I ask it to, and I can disconnect it any time.',
    '',
    'Thank you.',
  ].filter((l, i, a) => !(l === '' && a[i - 1] === '')).join('\n');
}

module.exports = { cleanNext, packCtx, unpackCtx, withCtx, splitState, ctxFromRequest, backLabel, nudgeDue, nudgeMail, adminNote, OWNER_NUDGE_MS, MAX_NEXT };
