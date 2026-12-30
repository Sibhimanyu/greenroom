'use strict';
// Builds redirect-site/ (the pure-redirect replacement for Slate's site/). Run: node server/short-link/build-redirect-site.js
// Every path the live Slate site serves, and every file a year-cached bootstrap may still fetch, gets a small redirecting file.
const fs = require('fs');
const path = require('path');
const root = path.join(__dirname, 'redirect-site');
const ORIGIN = 'https://greenroom.catalystappsail.in';
const fn = require('./redirect-site/redirect.js').slateTarget.toString();
const roomFn = require('./redirect-site/redirect.js').roomName.toString();
const { RESERVED } = require('../questions/appsail/room-names.js');
// Where a room's link goes. Browsers keep Slate's pages for a year, so the address is in a small file that is asked for
// afresh each time (`rooms.json`), and this one is only used when that file can't be read.
const ROOMS = JSON.parse(fs.readFileSync(path.join(root, 'rooms.json'), 'utf8')).go;
const JS = fn + '\nlocation.replace(slateTarget(location.pathname, location.search, location.hash));\n';

const INDEX = (title, metaPath) => `<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<meta name="referrer" content="no-referrer">
<meta name="color-scheme" content="light dark">
<title>${title}</title>
<noscript><meta http-equiv="refresh" content="0; url=${ORIGIN}${metaPath}"></noscript>
<style>
html { background: #FAFAF7; color: #101828; font: 16px/1.6 -apple-system, BlinkMacSystemFont, "SF Pro Text", "Segoe UI", Roboto, Helvetica, Arial, sans-serif; }
@media (prefers-color-scheme: dark) { html { background: #0F1115; color: #F2F4F7; } a { color: #9BD66B; } }
body { margin: 0; }
#moved { padding: 32px; opacity: 0; animation: show 0s 1s forwards; }
@keyframes show { to { opacity: 1; } }
</style>
</head>
<body>
<p id="moved">Greenroom has moved to <a id="to" href="${ORIGIN}${metaPath}">greenroom.catalystappsail.in</a></p>
<script>
${fn}
var to = slateTarget(location.pathname, location.search, location.hash);
function go(u) { document.getElementById("to").href = u; location.replace(u); }
go(to);
</script>
</body>
</html>
`;
// The one page Slate answers with for every address that has no file: a room's name goes to /go/, the rest as before.
const FRONT = INDEX('Greenroom', '/')
  .replace('<p id="moved">Greenroom has moved to <a id="to" href="' + ORIGIN + '/">greenroom.catalystappsail.in</a></p>',
    '<p id="moved"><a id="to" href="' + ORIGIN + '/">Open Greenroom</a></p>')
  .replace('\ngo(to);\n', `
${roomFn}
var name = roomName(location.pathname, ${JSON.stringify([...RESERVED])});
if (!name) go(to);
else {
  var sent = false;
  var send = function (base) { if (!sent) { sent = true; go(base + name); } };
  setTimeout(function () { send(${JSON.stringify(ROOMS)}); }, 4000);
  fetch('/rooms.json?t=' + Date.now(), { cache: 'no-store' }).then(function (r) { return r.json(); })
    .then(function (j) { send(/^https:\\/\\/greenroom[a-z0-9.-]*\\.catalystappsail\\.in\\//.test(j.go) ? j.go : ${JSON.stringify(ROOMS)}); })
    .catch(function () { send(${JSON.stringify(ROOMS)}); });
}
`);
const SHELL = `<p style="padding:32px;font:16px/1.6 -apple-system,BlinkMacSystemFont,'Segoe UI',Roboto,sans-serif">Greenroom has moved to <a href="${ORIGIN}/">greenroom.catalystappsail.in</a></p>\n`;
const CSS = '/* Greenroom has moved to greenroom.catalystappsail.in. */\n';

const indexes = { '': 'Greenroom', ask: 'Ask a question', present: 'Present with Greenroom', cohost: 'Co-host with Greenroom' };
const shells = ['home', 'ask', 'present', 'cohost'];
const css = ['home/home.css', 'ask/ask.css', 'present/present.css', 'present/controls.css', 'cohost/cohost.css'];
const js = ['home/home.js', 'home/rules.js', 'shared/api.js', 'ask/qrparse.js', 'ask/page.js', 'ask/qrencode.js', 'ask/vendor/jsqr.js',
  'present/rules.js', 'present/unzip.js', 'present/present.js', 'present/overlay.js', 'present/pictures.js', 'present/controls.js',
  'cohost/rules.js', 'cohost/cohost.js', 'cohost/demo.js'];

const out = {};
for (const [d, title] of Object.entries(indexes)) out[(d ? d + '/' : '') + 'index.html'] = INDEX(title, '/' + (d ? d + '/' : ''));
out['home/index.html'] = INDEX('Greenroom', '/');
out['present/controls.html'] = INDEX('Greenroom controls', '/present/');
for (const d of shells) out[d + '/shell.html'] = SHELL;
for (const f of css) out[f] = CSS;
for (const f of js) out[f] = JS;
out['404.html'] = INDEX('Greenroom', '/');
out['index.html'] = FRONT;

for (const [f, body] of Object.entries(out)) {
  const p = path.join(root, f);
  fs.mkdirSync(path.dirname(p), { recursive: true });
  fs.writeFileSync(p, body);
}
console.log('redirect-site: wrote ' + Object.keys(out).length + ' files');
