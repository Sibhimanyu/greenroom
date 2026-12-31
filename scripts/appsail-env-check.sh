#!/bin/bash
# Lists the server's variables that the deploy's env file lacks. A deploy REPLACES what the console has, so a name set
# in the console and missing here is lost. Prints names only, never a value.
#   scripts/appsail-env-check.sh [env file]
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
ENV_FILE="${1:-${APPSAIL_DEV_ENV:-$ROOT/scripts/appsail-dev.env}}"
NEEDED="ZOHO_CLIENT_ID ZOHO_CLIENT_SECRET WORKDRIVE_TOKEN_KEY CONNECTIONS_KEY"
[ -f "$ENV_FILE" ] || { echo "No env file at $ENV_FILE." >&2; exit 2; }

# Every name the server's code reads, but the ones the platform and the deploy set.
read_by_code="$(grep -ohE 'env\.[A-Z][A-Z0-9_]*' "$ROOT"/server/questions/appsail/*.js | cut -c5- | grep -vE '^(X_ZOHO_|DEPLOY_ID$)' | sort -u)"
have="$(grep -E '^[[:space:]]*[A-Z][A-Z0-9_]*[[:space:]]*=[[:space:]]*[^[:space:]]' "$ENV_FILE" | sed -E 's/^[[:space:]]*([A-Z0-9_]+).*/\1/')"

missing=0
for name in $NEEDED; do
  grep -qx "$name" <<<"$have" || { echo "missing, and needed: $name"; missing=1; }
done
for name in $read_by_code; do
  case " $NEEDED " in *" $name "*) continue ;; esac
  grep -qx "$name" <<<"$have" || echo "not in the file (add it if the console has it): $name"
done
exit $missing
