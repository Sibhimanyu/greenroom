#!/bin/bash
# Measures what saving layers costs (docs/specs/recording-layers.md R13), off screen: no app launch, no focus.
# Compiles the real writers (TakeLayers and the files it uses) with scripts/measure-layers/main.swift into a
# throwaway tool, feeds it a moving screen and a camera with a moving person mask at 30 fps, and reports:
#   - can a hardware HEVC-with-alpha session be made, and does straight alpha keep the colour under alpha 0
#   - append latency p50 and p95 per layer, drops, repeats
#   - process CPU, with and without the layers (the composite and the MP4 run in both)
#   - bytes a minute for each layer, and that the files start at the MP4's first frame
#
# Usage: scripts/measure-layers.sh [seconds=120] [outdir]
#   LAYERS_TAKE=1               write a test take instead (default 26 s, no baseline): the MP4 and its layers drawn from one
#                               scene per moment (circle, cutout at 5 s, Only me, Blur, rounded, Presenter, a pause), for
#                               scripts/rebuild-layers.sh (docs/specs/editor-layers.md R8.2).
#   LAYERS_SCREEN=busy|slides   busy (default): a new screen picture every tick, the worst case.
#                               slides: a new picture every 2 s, the usual case for a talk.
#   LAYERS_PEOPLE=8             a meeting take (studio-recording R148): that many other people, 640x360 and 1280x720,
#                               15 to 25 pictures a second, one changing size half way. LAYERS_SHARE=1 adds a shared screen.
#   LAYERS_BASELINE=20          seconds of the composite and MP4 alone first (0 skips it).
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TMP="${TMPDIR:-/tmp}"; TMP="${TMP%/}"
SECONDS_TO_RUN="${1:-$([ "${LAYERS_TAKE:-}" = 1 ] && echo 26 || echo 120)}"
OUT="${2:-$TMP/greenroom-measure-layers}"
STAGE="$TMP/greenroom-measure-layers-stage"
rm -rf "$STAGE"; mkdir -p "$STAGE" "$OUT"
cd "$ROOT"
cp scripts/measure-layers/main.swift "$STAGE/main.swift"
if ! swiftc -O -import-objc-header App/Recording/ObjCCatch.h -suppress-warnings -module-name MeasureLayers \
  App/AppIdentity.swift \
  App/Editor/MeetingPictures.swift \
  App/Stage/StageFrames.swift App/Stage/CameraPicture.swift \
  App/Stage/StageRenderer.swift \
  App/Stage/StageFrame.swift \
  App/Stage/StageLayout.swift \
  App/Stage/WebcamShape.swift \
  App/Stage/PresenceGeometry.swift \
  App/Stage/CameraBackgroundChoice.swift App/UI/Rooms/RoomsSurface.swift \
  App/Stage/CameraEffects.swift \
  App/Stage/MainPersonSelector.swift \
  App/Stage/PictureKit.swift \
  App/Stage/PictureLook.swift \
  App/Stage/ShotStandard.swift \
  App/Stage/ShotDesign.swift \
  App/Stage/DirectorRules.swift \
  App/Stage/PictureFitRules.swift \
  App/Stage/GreenScreenKey.swift \
  App/Stage/GreenScreenRules.swift \
  App/Stage/CameraPictureRules.swift \
  App/Stage/CameraModeRules.swift \
  App/Stage/CameraShapeRules.swift \
  App/Layout/UnitRect.swift \
  App/Stage/MeSceneRules.swift \
  App/Stage/PeopleFrame.swift \
  App/Stage/I420Conversion.swift \
  App/Recording/StageEncoder.swift \
  App/Recording/StageEncoderRules.swift \
  App/Recording/RecordingSafety.swift \
  App/Recording/PauseClock.swift \
  App/Recording/TakeFiles.swift \
  App/Recording/LayerRules.swift \
  App/Recording/LayerTimeline.swift \
  App/Recording/LayerCameraPixels.swift \
  App/Recording/LayerAlphaProbe.swift \
  App/Recording/TakeLayers.swift App/Recording/TakeLookCopy.swift \
  App/Recording/TakeLayerManifest.swift \
  App/Recording/PeopleLayerRules.swift \
  App/Recording/PictureLayerWriter.swift \
  App/Recording/MeetingTakeLayers.swift \
 App/Recording/RecorderError.swift \
 App/Stage/CameraSourceRules.swift App/Stage/PhoneCameraRules.swift \
 App/Stage/SessionMode.swift \
 App/Stage/ShotTileRules.swift \
 App/Stage/EveryoneSeats.swift App/Stage/Room.swift \
 App/Stage/OverlayRules.swift \
 App/Stage/Camera2Rules.swift \
 App/Stage/RecordModeRules.swift App/Stage/StudioPageRules.swift \
 App/Stage/RecordArrangementRules.swift App/WifiCam/WifiCamWire.swift \
 App/WifiCam/WifiDeviceRules.swift \
 App/WifiCam/PhoneLeavingRules.swift \
  "$STAGE/main.swift" -o "$STAGE/measure-layers" >"$STAGE/compile.log" 2>&1; then
  grep -E "error" "$STAGE/compile.log" | sort -u | head -30
  echo "measure-layers: compiling failed (full log: $STAGE/compile.log)" >&2
  exit 1
fi
"$STAGE/measure-layers" "$SECONDS_TO_RUN" "$OUT"
