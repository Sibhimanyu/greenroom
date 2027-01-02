#!/bin/bash
# Lists what changed in Greenroom's App/ since its files were copied to Lab/Shared, so that a fix is not missed. Only a list: bring a fix
# over by hand, then move the line in Lab/Shared/COPIED_AT on to the commit you looked at.
# Usage: Lab/scripts/shared-drift.sh [branch, default origin/main]
set -euo pipefail
cd "$(dirname "$0")/../.."
TO="${1:-origin/main}"
FROM="$(head -1 Lab/Shared/COPIED_AT | cut -d' ' -f1)"
git rev-parse -q --verify "$FROM^{commit}" >/dev/null || { echo "unknown commit in Lab/Shared/COPIED_AT: $FROM" >&2; exit 2; }
git rev-parse -q --verify "$TO^{commit}" >/dev/null || { echo "unknown branch: $TO" >&2; exit 2; }
n=0
while read -r f; do
  p="App/${f#Lab/Shared/}"
  log="$(git log --format='    %h %ad %s' --date=short "$FROM..$TO" -- "$p")"
  [ -n "$log" ] || continue
  n=$((n + 1)); printf '%s\n%s\n' "$p" "$log"
done < <(git ls-files 'Lab/Shared/*.swift')
echo "$n copied files changed in Greenroom since $FROM"
