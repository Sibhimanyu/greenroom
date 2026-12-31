#!/bin/bash
# Puts Greenroom's modules that Lab runs, and the web files both share, into appsail/. The sources stay in server/questions/appsail and
# server/short-link/site: the copies are not in git. Run before the tests (npm test does) and before every deploy.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
APP="$HERE/appsail"
SRC="$HERE/../questions/appsail"
SITE="$HERE/../short-link/site"

# The last copies go first, so a file that is no longer needed does not stay. Lab's own files are the ones appsail/.gitignore lets in.
find "$APP" -mindepth 1 -maxdepth 1 -name '*.js' | while read -r f; do
  grep -qxF "!$(basename "$f")" "$APP/.gitignore" || rm "$f"
done
rm -rf "$APP/public"

# Every module Lab's own files require, and what those require, and so on.
node - "$APP" "$SRC" <<'JS'
const fs = require('node:fs'), path = require('node:path');
const [app, src] = process.argv.slice(2);
const RENAMED = { 'greenroom-static-rules': 'static-rules' };   // Lab has its own static-rules.js over Greenroom's
const todo = fs.readdirSync(app).filter((f) => f.endsWith('.js'));
const seen = new Set(todo);
let copied = 0;
while (todo.length) {
  const code = fs.readFileSync(path.join(app, todo.pop()), 'utf8');
  for (const [, name] of code.matchAll(/require\(\s*'\.\/([\w-]+)(?:\.js)?'\s*\)/g)) {
    const file = name + '.js';
    if (seen.has(file)) continue;
    seen.add(file);
    fs.copyFileSync(path.join(src, (RENAMED[name] || name) + '.js'), path.join(app, file));
    todo.push(file);
    copied++;
  }
}
console.log('modules copied: ' + copied);
JS

# The pages: Lab's own (web/), over the shared tokens, styles, shell, sign-in and Share dialog.
PUB="$APP/public"
for f in app/app.css app/fonts app/rules.js app/shell.js app/share-dialog.js app/signin/signin.js app/img/signin.webp app/img/signin-wide.webp \
  shared/signin.js shared/photos.js shared/countdown.js shared/changes.js shared/people-field-rules.js shared/people-field.js shared/people-field.css \
  shared/invite-ui.js shared/invite-ui.css css/embeddediframe.css logo.svg logo-dark.svg mark.svg mark-dark.svg favicon.svg; do
  mkdir -p "$PUB/$(dirname "$f")"
  cp -R "$SITE/$f" "$PUB/$f"
done
rsync -a --exclude '.DS_Store' "$HERE/web/" "$PUB/"
echo "site copied to appsail/public ($(find "$PUB" -type f | wc -l | tr -d ' ') files)"
