#!/bin/bash
# Deploys the AppSail app (API plus pages) to the Catalyst DEVELOPMENT environment.
# The CLI only deploys to Development; production is a console step (promote the build there).
#
# Environment variables: for a linked app the CLI treats app-config.json as the ONLY source of truth, so every deploy
# REPLACES the variables set in the console (catalyst-appsail skill, appsail-deploy.md). The secrets must not be in git, so
# they are read from a gitignored file, merged into app-config.json for the deploy only, and the committed file is put back
# afterwards (also when the deploy fails). File: scripts/appsail-dev.env (gitignored), one NAME=value per line:
#   ZOHO_CLIENT_ID=...   ZOHO_CLIENT_SECRET=...   WORKDRIVE_TOKEN_KEY=...   CONNECTIONS_KEY=... (32 random bytes, base64:
#   `openssl rand -base64 32`; encrypts the own-app credentials vault, docs/specs/connections.md)   (optional: PUBLIC_ORIGIN=...)
# Without the file the deploy refuses, because it would wipe the variables the server needs.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
# Off main, the rooms server code is only ever put up by rooms-dev-swap.sh, which writes down what to put back.
if [ -f "$ROOT/server/questions/appsail/guests.js" ] && [ "${1:-}" != "--from-rooms-swap" ] \
   && [ "$(git -C "$ROOT" branch --show-current 2>/dev/null)" != "main" ]; then
  echo "error: this branch has the rooms server code and is not main, so it is not deployed from here: nothing would record what was up before." >&2
  echo "Use scripts/rooms-dev-swap.sh put, and back when you have tested (plans/rooms/ONE-LINK-DEPLOY.md)." >&2
  exit 1
fi
ENV_FILE="${APPSAIL_DEV_ENV:-$ROOT/scripts/appsail-dev.env}"
CONFIG="$ROOT/server/questions/appsail/app-config.json"
if [ ! -s "$ENV_FILE" ]; then
  echo "error: $ENV_FILE is missing. A deploy replaces the console's environment variables, so put ZOHO_CLIENT_ID," >&2
  echo "ZOHO_CLIENT_SECRET, WORKDRIVE_TOKEN_KEY and CONNECTIONS_KEY there (one NAME=value per line; the file is gitignored)." >&2
  exit 1
fi
"$ROOT/scripts/appsail-site.sh"
(cd "$ROOT/server/questions" && npm test)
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
  if (m && !line.trim().startsWith("#")) c.env_variables[m[1]] = m[2].replace(/^"(.*)"$/, "$1");
}
c.env_variables.DEPLOY_ID = String(Date.now());   // one value per deploy: instances of the same deploy share the feed epoch (changes.js ce:)
for (const k of ["ZOHO_CLIENT_ID", "ZOHO_CLIENT_SECRET"]) if (!c.env_variables[k]) { console.error("error: " + k + " is not in " + envFile); process.exit(1); }
fs.writeFileSync(cfg, JSON.stringify(c, null, 2) + "\n");
' "$CONFIG" "$ENV_FILE"
cd "$ROOT/server/questions"
catalyst deploy --only appsail:greenroom -ni
