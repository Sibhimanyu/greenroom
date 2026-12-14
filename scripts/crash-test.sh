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
if ! swiftc -O -suppress-warnings -module-name CrashTest \
  App/Recording/StageEncoder.swift App/Recording/StageEncoderRules.swift App/Recording/TakeFiles.swift \
  App/Recording/LayerRules.swift App/Recording/LayerTimeline.swift App/Recording/VoiceRules.swift \
  App/Recording/SharedSoundRules.swift App/Zoom/MeetingAudioRules.swift App/Recording/OwnSharedSoundRules.swift \
  App/Recording/TakeVoices.swift App/Recording/ChatLogRules.swift App/Recording/CrashRecoveryRules.swift \
  App/Recording/CrashRecovery.swift App/Recording/ProgramLayoutTimeline.swift App/Stage/OverlayRules.swift \
  App/Recording/OverlayBurnIn.swift App/Recording/TakeFolder.swift App/Stage/OverlayDrawing.swift \
  App/Stage/DirectorRules.swift App/Editor/EditSequence.swift App/Editor/LayerRecomposeRules.swift \
  App/Recording/SessionTimelineRules.swift App/Recording/SessionMetadata.swift App/Recording/SessionClips.swift \
  App/Recording/SessionClipExporter.swift App/Recording/SessionFolders.swift App/Recording/SessionFolderRules.swift \
  App/UI/TakesAndClipsRules.swift App/Stage/StageRenderer.swift App/Stage/StageFrame.swift App/Stage/StageLayout.swift \
  App/Stage/WebcamShape.swift App/Stage/PresenceGeometry.swift App/Stage/AudioOnlyCard.swift \
  App/Stage/CameraBackgroundChoice.swift App/Stage/CameraEffects.swift App/Stage/MainPersonSelector.swift \
  App/Editor/TakeComposeRules.swift App/Recording/TakeFolderRules.swift App/Recording/TakeEditDocument.swift App/Editor/TakeComposeSource.swift \
  App/Recording/TakeLayerManifest.swift App/Stage/MeSceneRules.swift App/Stage/ShotDesign.swift App/Layout/UnitRect.swift \
  App/Stage/GreenScreenKey.swift App/Stage/CameraShapeRules.swift App/Stage/ShotStandard.swift \
  App/Stage/GreenScreenRules.swift \
  "$STAGE/main.swift" -o "$STAGE/crash-harness" >"$STAGE/compile.log" 2>&1; then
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
    sleep "$wall"
    kill -9 "$pid" 2>/dev/null
    wait "$pid" 2>/dev/null
  else
    "$H" write "$d" 30 "$media" >"$OUT/$name.log" 2>&1
  fi
  "$H" check "$d" || fail=1
done
if [ "$fail" = 0 ]; then echo "CRASH TEST OK"; else echo "CRASH TEST FAILED"; exit 1; fi
