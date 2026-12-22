#!/usr/bin/env node
'use strict';
// Renders every Greenroom email to HTML with made-up data, so the look can be checked without sending anything.
//   node scripts/mail-preview.js [outDir]   (default: <repo>/.context/mail-preview)
// Writes <name>.html (light), <name>-dark.html (the dark-mode block forced on, as Apple Mail shows it), <name>.txt (the plain part), index.html (all side by side:
// light, dark, and a client-inverted simulation) and, when Google Chrome is installed, <name>.png / <name>-dark.png screenshots.
const fs = require('node:fs');
const path = require('node:path');
const { execFileSync } = require('node:child_process');
const R = require('../server/questions/appsail/plans-rules');
const SM = require('../server/questions/appsail/share-mail');
const CR = require('../server/questions/appsail/connect-rules');

const out = path.resolve(process.argv[2] || path.join(__dirname, '..', '.context', 'mail-preview'));
fs.mkdirSync(out, { recursive: true });
const ORIGIN = 'https://greenroom.example.test';
const MARK = path.resolve(__dirname, '..', 'server/short-link/site/mail/greenroom-mark.png');
const at = Date.UTC(2026, 11, 23, 9, 30);   // Wed 23 Dec 2026, 3:00 pm IST

const mails = {
  'invite-operator': R.mailFor({ ownerName: 'Priya Raman', title: 'Product Review', plannedAt: at, role: 'operator', link: ORIGIN + '/join/#i=3f9a0c5d7e21b84c6a90d1e2f3a4b5c6d7e8f90a1b2c3d4e5f60718293a4b5c6', tz: 'Asia/Kolkata' }),
  'invite-moderator': R.mailFor({ ownerName: 'Priya Raman', title: 'Product Review', plannedAt: at, role: 'moderator', link: ORIGIN + '/join/#i=3f9a0c5d7e21b84c6a90d1e2f3a4b5c6d7e8f90a1b2c3d4e5f60718293a4b5c6', tz: 'Asia/Kolkata' }),
  'invite-presenter': R.mailFor({ ownerName: 'Priya Raman', title: 'Quarterly planning: roadmap, risks and what we are not building this time', plannedAt: at, role: 'presenter', link: ORIGIN + '/join/#i=3f9a0c5d7e21b84c6a90d1e2f3a4b5c6d7e8f90a1b2c3d4e5f60718293a4b5c6', tz: 'America/Los_Angeles' }),
  'host-request': R.hostMailFor({ plannerName: 'Priya Raman', title: 'Product Review', plannedAt: at, link: ORIGIN + '/app/scheduled/', tz: 'Europe/London' }),
  'share-view': SM.mailFor({ ownerName: 'Tomas Okafor', title: 'Onboarding walkthrough, take 2', mode: 'view', link: ORIGIN + '/app/session/?id=481516' }),
  'share-edit': SM.mailFor({ ownerName: 'Tomas Okafor', title: 'Onboarding walkthrough, take 2', mode: 'edit', link: ORIGIN + '/app/session/?id=481516' }),
  'reconnect-workdrive': CR.nudgeMail({ ownerName: 'Priya', requesterName: 'Tomas Okafor', title: 'Product Review', link: ORIGIN + '/app/account/#connections' }),
};

const local = (html) => html.split(ORIGIN + '/mail/greenroom-mark.png').join('file://' + MARK);
const dark = (html) => html.replace('@media (prefers-color-scheme: dark) {', '@media all {');
const names = Object.keys(mails);
for (const n of names) {
  fs.writeFileSync(path.join(out, n + '.html'), local(mails[n].html));
  fs.writeFileSync(path.join(out, n + '-dark.html'), local(dark(mails[n].html)));
  fs.writeFileSync(path.join(out, n + '.txt'), 'Subject: ' + mails[n].subject + '\n\n' + mails[n].text + '\n');
}
const cell = (n, kind, label) => '<div class="cell"><div class="lab">' + label + '</div><iframe class="' + kind + '" src="' + n + (kind === 'dark' ? '-dark' : '') + '.html" width="640" height="900" loading="lazy"></iframe></div>';
fs.writeFileSync(path.join(out, 'index.html'), '<!doctype html><meta charset="utf-8"><title>Greenroom emails</title><style>' +
  'body{margin:0;padding:24px;background:#E4E7EC;font:14px -apple-system,Helvetica,Arial,sans-serif;color:#101828}h2{margin:32px 0 4px}p.s{margin:0 0 10px;color:#475467}' +
  '.row{display:flex;gap:16px;align-items:flex-start}.cell{flex:none}.lab{font-weight:600;margin-bottom:6px}iframe{border:1px solid #98A2B3;background:#fff;border-radius:8px}' +
  'iframe.inv{filter:invert(1) hue-rotate(180deg)}</style><h1>Greenroom emails</h1><p class="s">Light, dark mode honoured (Apple Mail style), and a client that inverts colours itself.</p>' +
  names.map((n) => '<h2>' + n + '</h2><p class="s">Subject: ' + mails[n].subject.replace(/&/g, '&amp;').replace(/</g, '&lt;') + '</p><div class="row">' + cell(n, 'light', 'Light') + cell(n, 'dark', 'Dark') + cell(n, 'inv', 'Inverted by the client').replace('.html"', '.html"') + '</div>').join('') + '</html>');

const CHROME = '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome';
if (fs.existsSync(CHROME) && !process.env.NO_SHOTS) {
  const shot = (file, png, w = 700, h = 1100) => { try { execFileSync(CHROME, ['--headless=new', '--disable-gpu', '--hide-scrollbars',  '--screenshot=' + path.join(out, png), '--window-size=' + w + ',' + h, 'file://' + path.join(out, file)], { stdio: 'ignore', timeout: 60000 }); } catch (e) { console.error('screenshot failed:', file); } };
  // Headless Chrome follows the Mac's own dark setting, so the light shot is taken from a copy with the dark block switched off.
  for (const n of names) { fs.writeFileSync(path.join(out, '.' + n + '-lightshot.html'), fs.readFileSync(path.join(out, n + '.html'), 'utf8').replace('@media (prefers-color-scheme: dark) {', '@media not all {')); shot('.' + n + '-lightshot.html', n + '.png'); fs.unlinkSync(path.join(out, '.' + n + '-lightshot.html')); shot(n + '-dark.html', n + '-dark.png'); }
}
console.log('mail preview: ' + names.length + ' emails in ' + out);
