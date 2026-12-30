#!/bin/bash
# The crash test (docs/specs/crash-safe-recording.md R12). Writes a synthetic take in real time with the REAL
# StageEncoder (the MP4 and two layer files) and the REAL TakeVoices (two voices), kills the writer with
# `kill -9` part-way, then opens every file with AVFoundation (and ffprobe when present), decodes the last
# second, runs the real recovery pass and checks that no media byte moved. Off screen, no app launch.
# A developer tool: compiled on its own, never part of the app.
#
# Usage: scripts/crash-test.sh [outdir]
# Kill points (each a fresh take): wall-clock kill -9 from here at 3 s and 7 s, and the writer killing itself
# on the media clock at 4.0 s and 6.0 s (a fragment boundary: the 2 s fragments end at 2, 4, 6 ...), at
# 4.07 s (just after one), and at 10 s.
set -uo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TMP="${TMPDIR:-/tmp}"; TMP="${TMP%/}"
STAGE="$TMP/greenroom-crash-test-stage"
OUT="${1:-$TMP/greenroom-crash-test}"
cd "$ROOT"
rm -rf "$STAGE"; mkdir -p "$STAGE"
cp scripts/crash-test/main.swift "$STAGE/main.swift"
# The file list starts from the saved list (scripts/crash-test/files.txt, one App path per line; paths that
# no longer exist are skipped). The resolver covers whatever it misses: type-check, and for every "cannot find
# 'X' in scope" / "cannot find type 'X'" error grep App/ for the file that declares X and add it; repeat until
# it type-checks (cap: 80 rounds). Files that import Zoom or Sparkle are refused (AppKit and SwiftUI are
# fine): trim the dependency in main.swift or the seed instead. The final list is written to
# "$STAGE/files.txt", to refresh the saved one.
FILES=(App/Recording/StageEncoder.swift App/Recording/TakeVoices.swift App/Recording/CrashRecovery.swift)
has() { local f; for f in "${FILES[@]}"; do [ "$f" = "$1" ] && return 0; done; return 1; }
if [ -f scripts/crash-test/files.txt ]; then
  while IFS= read -r f || [ -n "$f" ]; do
    [ -n "$f" ] && [ -f "$f" ] && ! has "$f" && FILES+=("$f")
  done < scripts/crash-test/files.txt
fi
ok=0
for round in $(seq 1 80); do
  if swiftc -typecheck -import-objc-header App/Recording/ObjCCatch.h -suppress-warnings -module-name CrashTest "${FILES[@]}" "$STAGE/main.swift" >"$STAGE/compile.log" 2>&1; then ok=1; break; fi
  syms=$(grep -oE "cannot find (type )?'[A-Za-z_0-9]+' in scope" "$STAGE/compile.log" | sed -E "s/.*'([^']+)'.*/\1/" | sort -u)
  added=0
  for sym in $syms; do
    decl="((public|internal|private|fileprivate|final|indirect|@[A-Za-z]+)[[:space:]]+)*((class|struct|enum|protocol|actor|typealias|func|let|var)[[:space:]]+$sym\b)"
    # A top-level declaration first: a nested type of the same name (LiveTruthRules.Room) is not the one meant.
    hit=$(grep -rlE "^$decl" App --include=*.swift | grep -v -e '^App/main.swift' | sort | head -1)
    [ -n "$hit" ] || hit=$(grep -rlE "^[[:space:]]*$decl" App --include=*.swift | grep -v -e '^App/main.swift' | sort | head -1)
    if [ -z "$hit" ]; then echo "crash-test: no declaration of '$sym' found under App/" >&2; continue; fi
    if has "$hit"; then continue; fi
    if grep -qE "^import (ZoomSDK|Sparkle)" "$hit"; then
      echo "crash-test: '$sym' lives in $hit which needs UI/SDK frameworks; trim the dependency in scripts/crash-test/main.swift" >&2; continue
    fi
    FILES+=("$hit"); added=1
  done
  [ "$added" = 0 ] && break
done
if [ "$ok" != 1 ]; then
  grep -E "error" "$STAGE/compile.log" | sort -u | head -30
  echo "crash-test: could not resolve the file list (full log: $STAGE/compile.log)" >&2
  exit 1
fi
echo "crash-test: resolved ${#FILES[@]} App files"
printf '%s\n' "${FILES[@]}" > "$STAGE/files.txt"
if ! swiftc -O -import-objc-header App/Recording/ObjCCatch.h -suppress-warnings -module-name CrashTest "${FILES[@]}" "$STAGE/main.swift" -o "$STAGE/crash-harness" >"$STAGE/compile.log" 2>&1; then
  grep -E "error" "$STAGE/compile.log" | sort -u | head -30
  echo "crash-test: compiling failed (full log: $STAGE/compile.log)" >&2
  exit 1
fi
H="$STAGE/crash-harness"
rm -rf "$OUT"; mkdir -p "$OUT"
fail=0
# name  external-kill-after-seconds(0 = none)  self-kill-at-media-seconds(0 = none)
for point in "wall-3s:3:0" "wall-7s:7:0" "boundary-4.00s:0:4.0" "boundary-6.00s:0:6.0" "after-boundary-4.07s:0:4.07" "end-10s:0:10"; do
  IFS=: read -r name wall media <<<"$point"
  d="$OUT/$name"
  echo "=== kill point $name"
  if [ "$wall" != "0" ]; then
    "$H" write "$d" 30 0 >"$OUT/$name.log" 2>&1 &
    pid=$!
    # A freshly built binary is slow to launch the first time: count the seconds from its first frame.
    started=0
    for _ in $(seq 1 600); do
      grep -q "writing; first frame" "$OUT/$name.log" 2>/dev/null && { started=1; break; }
      sleep 0.1
    done
    if [ "$started" = 0 ]; then echo "crash-test: $name wrote no first frame within 60 s" >&2; fail=1; fi
    sleep "$wall"
    kill -9 "$pid" 2>/dev/null
    wait "$pid" 2>/dev/null
  else
    "$H" write "$d" 30 "$media" >"$OUT/$name.log" 2>&1
  fi
  "$H" check "$d" || fail=1
done
if [ "$fail" = 0 ]; then echo "CRASH TEST OK"; else echo "CRASH TEST FAILED"; exit 1; fi
