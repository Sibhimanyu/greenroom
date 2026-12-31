#!/bin/bash
# Deploys Lab's AppSail app (greenroom-lab) to the Catalyst DEVELOPMENT environment. Production is a console step.
# A deploy REPLACES the console's environment variables with app-config.json's, so they are read from server/lab/dev.env (gitignored, one
# NAME=value per line; README.md lists them), merged in for the deploy only, and the committed file is put back afterwards.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
ENV_FILE="${LAB_DEV_ENV:-$HERE/dev.env}"
CONFIG="$HERE/appsail/app-config.json"
[ -s "$ENV_FILE" ] || { echo "error: $ENV_FILE is missing (README.md lists what goes in it)" >&2; exit 1; }
[ -f "$HERE/.catalystrc" ] || { echo "error: run catalyst init in server/lab first (README.md)" >&2; exit 1; }
[ -d "$HERE/appsail/node_modules" ] && [ ! -L "$HERE/appsail/node_modules" ] || { echo "error: (cd server/lab/appsail && npm install --omit=dev) first; a linked node_modules is not uploaded" >&2; exit 1; }
(cd "$HERE" && npm test)   # builds appsail/ first
BACKUP="$(mktemp)"
cp "$CONFIG" "$BACKUP"
trap 'cp "$BACKUP" "$CONFIG"; rm -f "$BACKUP"' EXIT
node -e '
const fs = require("fs");
const [cfg, envFile] = process.argv.slice(1);
const c = JSON.parse(fs.readFileSync(cfg, "utf8"));
c.env_variables = Object.assign({}, c.env_variables);
for (const line of fs.readFileSync(envFile, "utf8").split("\n")) {
  const m = /^\s*([A-Z][A-Z0-9_]*)\s*=\s*(.*?)\s*$/.exec(line);
  if (m) c.env_variables[m[1]] = m[2].replace(/^"(.*)"$/, "$1");
}
for (const k of ["ZOHO_CLIENT_ID", "ZOHO_CLIENT_SECRET", "GREENROOM_ORIGIN"]) if (!c.env_variables[k]) { console.error("error: " + k + " is not in " + envFile); process.exit(1); }
fs.writeFileSync(cfg, JSON.stringify(c, null, 2) + "\n");
' "$CONFIG" "$ENV_FILE"
cd "$HERE"
catalyst deploy --only appsail:greenroom-lab -ni
