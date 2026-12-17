#!/bin/bash
# Deploys the AppSail app (API plus pages) to the Catalyst DEVELOPMENT environment.
# The CLI only deploys to Development; production is a console step (promote the build there).
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
"$ROOT/scripts/appsail-site.sh"
(cd "$ROOT/server/questions" && npm test)
cd "$ROOT/server/questions"
catalyst deploy --only appsail:greenroom -ni
