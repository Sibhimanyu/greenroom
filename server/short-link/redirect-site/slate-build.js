// Slate answers index.html for an address with no file only for an app of the type react-vite (measured 2026-12-27; a
// _redirects file and the static type both gave 404), so this site is one: its "build" copies the files.
const fs = require('fs');
const not = ['node_modules', 'dist', 'package.json', 'package-lock.json', 'slate-build.js', '.catalyst'];
fs.rmSync('dist', { recursive: true, force: true });
fs.mkdirSync('dist');
for (const f of fs.readdirSync('.')) if (!not.includes(f)) fs.cpSync(f, 'dist/' + f, { recursive: true });
