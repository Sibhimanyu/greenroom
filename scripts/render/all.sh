#!/bin/bash
# Runs every scripts/render/*.sh (except lib.sh and itself) and reports pass/fail per script,
# so a render that stops compiling is visible. Output of each goes to $TMPDIR/greenroom-render/<name>.
# A script that exits 77 (needs staged media that is not here) is SKIP, not FAIL.
# Usage: scripts/render/all.sh [name ...]   (exit 1 if any script failed)
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TMP="${TMPDIR:-/tmp}"; TMP="${TMP%/}"; LOGS="$TMP/greenroom-render-logs"; mkdir -p "$LOGS"
if [ $# -gt 0 ]; then names=("$@"); else names=(); for f in "$DIR"/*.sh; do n=$(basename "$f" .sh); case "$n" in lib|all) ;; *) names+=("$n");; esac; done; fi
pass=(); fail=(); skip=()
for n in "${names[@]}"; do
  "$DIR/$n.sh" >"$LOGS/$n.log" 2>&1; rc=$?
  if [ $rc -eq 0 ]; then pass+=("$n"); echo "PASS  $n"
  elif [ $rc -eq 77 ]; then skip+=("$n"); echo "SKIP  $n   ($(grep -m1 SKIP "$LOGS/$n.log"))"
  else fail+=("$n"); echo "FAIL  $n   (log: $LOGS/$n.log)"; fi
done
echo; echo "${#pass[@]} passed, ${#skip[@]} skipped, ${#fail[@]} failed"
[ ${#fail[@]} -eq 0 ] || { echo "failed: ${fail[*]}"; exit 1; }
