#!/bin/bash
# The rebuild check (docs/specs/editor-layers.md R8.1; recording-layers.md R14): rebuilds a take's picture from its layers
# with the editor's real composition code and compares every frame with the MP4 by PSNR. Off screen, no app launch.
# A developer tool: it is compiled on its own, never part of the app.
#
# Usage: scripts/rebuild-layers.sh [take.mp4] [outdir]
#   With no take it writes a test take first (LAYERS_TAKE=1 scripts/measure-layers.sh) and checks that.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TMP="${TMPDIR:-/tmp}"; TMP="${TMP%/}"
STAGE="$TMP/greenroom-rebuild-layers-stage"
cd "$ROOT"
TAKE="${1:-}"
if [ -z "$TAKE" ]; then
  LAYERS_TAKE=1 scripts/measure-layers.sh 26 "$TMP/greenroom-test-take" >/dev/null
  TAKE="$TMP/greenroom-test-take/take.mp4"
fi
OUT="${2:-$TMP/greenroom-rebuild}"
rm -rf "$STAGE"; mkdir -p "$STAGE"
cp scripts/rebuild-layers/main.swift "$STAGE/main.swift"
if ! swiftc -O -suppress-warnings -module-name RebuildLayers \
  App/Editor/EditComposition.swift App/Editor/EditSequence.swift App/Editor/VoiceTracksRules.swift \
  App/Editor/LayerRecomposeRules.swift App/Editor/LayerEdits.swift App/Editor/LayerFrameRebuilder.swift App/Editor/LayerCompositor.swift \
  App/Recording/VoiceRules.swift App/Recording/TakeFiles.swift App/Recording/LayerRules.swift App/Recording/LayerTimeline.swift \
  App/Recording/StageEncoderRules.swift \
  App/Stage/StageRenderer.swift App/Stage/StageFrame.swift App/Stage/StageLayout.swift App/Stage/WebcamShape.swift \
  App/Stage/PresenceGeometry.swift App/Stage/AudioOnlyCard.swift App/Stage/CameraBackgroundChoice.swift \
  App/Stage/CameraEffects.swift App/Stage/MainPersonSelector.swift \
  "$STAGE/main.swift" -o "$STAGE/rebuild-layers" >"$STAGE/compile.log" 2>&1; then
  grep -E "error" "$STAGE/compile.log" | sort -u | head -30
  echo "rebuild-layers: compiling failed (full log: $STAGE/compile.log)" >&2
  exit 1
fi
"$STAGE/rebuild-layers" "$TAKE" "$OUT"
