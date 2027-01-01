'use strict';
// The page Zoho's and Google's consent lands on, in the Rooms style (the sign-in page's: rooms/look.css), with ROOMS_FRONT=1.
// Without it workdrive.js sends its own page, byte for byte as before. Light only. workdrive.js and youtube.js pass the words and
// the escaping is theirs; this file only lays them out.
const CR = require('./connect-rules');

const isOn = (env = process.env) => env.ROOMS_FRONT === '1';
// The policy of these pages: the Rooms one also takes the logo, the mark and Mona Sans from our own address.
const csp = (policy, env) => (isOn(env) ? policy.replace("default-src 'none';", "default-src 'none'; img-src 'self'; font-src 'self';") : policy);

const RECORDINGS = '/rooms/#recordings';
const ACCOUNT = '/rooms/account/#connections';
const WORKDRIVE_DONE = 'Recordings you share are kept in your own WorkDrive.';
const MAIL_DONE = ' Invites are sent from your own address.';
const uploadsTo = (nameEscaped) => `Recordings can now be uploaded to ${nameEscaped}.`;

const escA = (s) => String(s).replace(/[&<>"']/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' })[c]);
const isAccount = (p) => /^\/(rooms|app)\/account\b/.test(p);
// The words of a button that returns to `next` (a path cleanNext has passed).
function backLabel(next) {
  const p = next.split(/[?#]/)[0];
  if (isAccount(p)) return 'Back to your account';
  if (p.startsWith('/rooms/recording') || /^\/app\/session(\/|$)/.test(p)) return 'Back to the recording';
  if (p.startsWith('/rooms/control') || p.startsWith('/rooms/helper')) return 'Back to the room';
  if (/^\/app\/(planned|scheduled)/.test(p) || (p === '/rooms/' && !next.includes('#recordings'))) return 'Back to your rooms';
  if (p === '/rooms/' || p === '/app/' || /^\/app\/(sessions|shared)/.test(p)) return 'Go to your recordings';
  return 'Back to Greenroom';
}

// workdrive.js tail(), in this page's words. opts.retry === false: trying again cannot work (the server is not set up).
function tail(ok, opts) {
  const o = opts || {}, next = CR.cleanNext(o.next);
  const press = (href, label, more = '') => `<a class="btn" href="${escA(href)}"${more}>${escA(label)}</a>`;
  const close = '<p class="hint">You can close this tab.</p>', script = '<script src="/shared/connect-done.js"></script>';
  const on = () => press(next || RECORDINGS, next ? backLabel(next) : 'Go to your recordings', o.tab && ok ? ' id="back"' : '');
  let head = '', body = '';
  if (ok) {
    if (o.tab) body = on() + close.replace('class="hint"', 'class="hint" id="doneHint"') + script;
    else if (next) { head = `<meta http-equiv="refresh" content="1;url=${escA(next)}">`; body = on() + '<p class="hint">Taking you back\u2026</p>'; }
    else body = on() + close;
  } else {
    // The plain line and the admin note are our own fixed words, written for the everyday app.
    const said = (s) => String(s).replace(/\bsession/g, 'recording');
    if (o.plain) body += `<p class="plain">${escA(said(o.plain))}</p>`;
    // The account page is where Connect is, so going there is trying again.
    body += o.retry !== false && (!next || isAccount(next)) ? press(next || ACCOUNT, 'Try again') : on();
    if (o.note) body += `<button class="btn ghost" type="button" data-copy="${escA(said(o.note))}">Copy a note for your IT admin</button>` + script;
    body += close;
  }
  return { head, body, attrs: ok && o.tab ? ` data-done="${escA(o.kind || 'workdrive')}"` : '' };
}

const TICK = '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="3.2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M5 12.5l4.5 4.5L19 7.5"/></svg>';
const BANG = '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="3.2" stroke-linecap="round" aria-hidden="true"><path d="M12 6v7"/><path d="M12 18h.01"/></svg>';
const ASK = '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="3" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M9 9a3 3 0 1 1 4.6 2.5c-1 .7-1.6 1.3-1.6 2.5"/><path d="M12 18h.01"/></svg>';
const isAsking = (t) => t.body.includes('data-confirm=');

// The card's insides; alone it is what the question page swaps in after Connect or Cancel.
function card(icon, title, message, ok, t) {
  const words = String(message).replace(/ You can close this tab\.$/, '');   // the card says it itself
  return '<div class="pair" aria-hidden="true"><div class="tile"><img src="/mark.svg" alt=""></div>' +
    `<span class="join">${ok ? TICK : isAsking(t) ? ASK : BANG}</span><div class="tile">${icon}</div></div>` +
    `<h1>${title}</h1><p>${words}</p>` + t.body;
}

const CSS = '@font-face{font-family:"Mona Sans";src:url("/rooms/mona-sans.woff2") format("woff2");font-weight:200 900;font-display:swap}' +
  ':root{--ink:#0E2417;--body:#0E2417;--deep:#00401C;--green:#2F6118;--sage:#DDE8D8;--sand:#F3F2EC;--faint:#68736A;--amber:#96600A;--amber-bg:#FBEFD8;color-scheme:light}' +
  '*{box-sizing:border-box}html{-webkit-text-size-adjust:100%}' +
  'body{margin:0;min-height:100vh;min-height:100dvh;display:flex;flex-direction:column;align-items:center;justify-content:center;gap:24px;padding:32px 12px;background:var(--sand);color:var(--ink);font:15px/1.45 "Mona Sans",-apple-system,BlinkMacSystemFont,"Segoe UI",sans-serif;-webkit-font-smoothing:antialiased}' +
  'header a{display:flex;align-items:center;min-height:44px}header img{display:block;height:26px}' +
  'main{width:min(400px,100%)}' +
  '.card{display:flex;flex-direction:column;align-items:center;padding:32px 24px 20px;border-radius:26px;background:#fff;text-align:center}' +
  '.pair{display:flex;align-items:center;margin-bottom:24px}' +
  '.tile{width:64px;height:64px;border-radius:20px;display:grid;place-items:center;background:var(--sand)}.tile img,.tile svg{width:32px;height:32px}' +
  '.join{position:relative;z-index:1;flex:none;width:28px;height:28px;margin:0 -6px;border:3px solid #fff;border-radius:50%;display:grid;place-items:center;box-sizing:content-box}.join svg{width:16px;height:16px}' +
  '.ok .join{background:var(--green);color:#fff}.no .join{background:var(--amber-bg);color:var(--amber)}.no.ask .join{background:var(--sage);color:var(--green)}' +
  'h1{margin:0;font-size:28px;font-weight:560;line-height:1.15;letter-spacing:-.025em;overflow-wrap:anywhere;text-wrap:balance}' +
  'p{margin:10px 0 0;max-width:32ch;font-size:16px;color:#4F5B51;overflow-wrap:anywhere;text-wrap:pretty}' +
  '.btn{display:inline-flex;align-items:center;justify-content:center;width:100%;min-height:48px;margin-top:24px;padding:0 22px;border:0;border-radius:99px;background:var(--deep);color:#fff;font-family:inherit;font-size:15px;font-weight:600;line-height:1.2;text-decoration:none;cursor:pointer}' +
  '.btn+.btn,.card [data-confirm] .btn+.btn{margin-top:10px}.card [data-confirm]{width:100%}' +
  '.btn.ghost{background:var(--sand);color:var(--ink)}.btn:disabled{opacity:.55;cursor:default}' +
  '.btn:focus-visible,header a:focus-visible{outline:3px solid #78A94F;outline-offset:2px}' +
  '.hint{margin-top:14px;font-size:14px;color:var(--faint)}.plain{font-size:14px}' +
  '@media (max-width:400px){h1{font-size:25px}}.ask h1{font-size:22px}' +
  '@media (prefers-reduced-motion:no-preference){.card{animation:in .36s cubic-bezier(.2,.8,.2,1) both}.join{animation:pop .32s .22s cubic-bezier(.2,.8,.2,1) both}@keyframes in{from{opacity:0;transform:translateY(8px)}}@keyframes pop{from{opacity:0;transform:scale(.6)}}}';

function shell(icon, title, message, ok, t, status) {
  return {
    status,
    html: `<!doctype html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">${t.head}<meta name="color-scheme" content="light"><meta name="theme-color" content="#F3F2EC"><title>${title} · Greenroom</title>` +
      `<link rel="icon" href="/favicon.svg"><style>${CSS}</style></head>` +
      `<body${t.attrs}><header><a href="/rooms/" aria-label="Greenroom home"><img src="/logo.svg" alt="Greenroom" width="108" height="26"></a></header>` +
      `<main><section class="card ${ok ? 'ok' : isAsking(t) ? 'no ask' : 'no'}" role="${ok ? 'status' : 'alert'}">` + card(icon, title, message, ok, t) +
      '</section></main></body></html>',
  };
}

module.exports = { isOn, csp, tail, card, shell, backLabel, uploadsTo, WORKDRIVE_DONE, MAIL_DONE };
