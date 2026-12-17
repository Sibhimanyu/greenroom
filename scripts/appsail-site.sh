#!/bin/bash
# Copies the web pages (server/short-link/site/) into the AppSail app folder, where static.js serves them.
# The copy (server/questions/appsail/public/) is not in git: run this before every AppSail deploy.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SRC="$ROOT/server/short-link/site/"
DST="$ROOT/server/questions/appsail/public/"
mkdir -p "$DST"
rsync -a --delete --exclude '.DS_Store' "$SRC" "$DST"
echo "site copied to ${DST#$ROOT/} ($(find "$DST" -type f | wc -l | tr -d ' ') files)"
