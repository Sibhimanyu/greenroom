'use strict';
// Builds redirect-site/ (the pure-redirect replacement for Slate's site/). Run: node server/short-link/build-redirect-site.js
// Every path the live Slate site serves, and every file a year-cached bootstrap may still fetch, gets a small redirecting file.
const fs = require('fs');
const path = require('path');
const root = path.join(__dirname, 'redirect-site');
const ORIGIN = 'https://greenroom.catalystappsail.in';
const fn = require('./redirect-site/redirect.js').slateTarget.toString();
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
document.getElementById("to").href = to;
location.replace(to);
</script>
</body>
</html>
`;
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

for (const [f, body] of Object.entries(out)) {
  const p = path.join(root, f);
  fs.mkdirSync(path.dirname(p), { recursive: true });
  fs.writeFileSync(p, body);
}
console.log('redirect-site: wrote ' + Object.keys(out).length + ' files');
