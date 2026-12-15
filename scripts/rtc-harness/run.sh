#!/bin/bash
# Build the command-line Mac host and drive the real presenter page against it (see README.md).
set -euo pipefail
cd "$(dirname "$0")"
SCRATCH="${HARNESS_SCRATCH:-${TMPDIR:-/tmp}/greenroom-rtc-harness}"
swift build --scratch-path "$SCRATCH/build" >&2
BIN="$(swift build --scratch-path "$SCRATCH/build" --show-bin-path)/rtc-harness"
exec node drive.mjs "$BIN" "$SCRATCH/run"
