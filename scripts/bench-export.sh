#!/bin/bash
# Save-speed bench: a SYNTHETIC composed Stage take (screen + 2 cameras, generated pictures, never a recording) goes through the REAL
# export path (EditComposition.build -> LayerVideoCompositor/TakeComposer -> FastExportEngine). The fixture is cached.
# Usage: scripts/bench-export.sh [seconds=180] [timelineMinutes=46] [mode...]   (default modes: base nooverlay follow follow+overlay)
#   modes: base nooverlay follow follow+overlay normal compose compose-bare decode encode
#   env: CAM=alpha|split  SPEED_PROBE=1 (compositor step timers)  BENCH_DIR (fixture + output folder)  NO_BUILD=1 (reuse the last build)
# Sources are listed by hand (scripts/render's auto-add is too slow with -O); a new missing type shows up as a compile error.
set -euo pipefail
SECS="${1:-180}"; MINUTES="${2:-46}"; shift 2 2>/dev/null || shift $# || true
ROOT="$(cd "$(dirname "$0")/.." && pwd)"; cd "$ROOT"
TMP="${TMPDIR:-/tmp}"; TMP="${TMP%/}"
STAGE="$TMP/greenroom-render-stage/export-speed"; mkdir -p "$STAGE"
TOOL="$STAGE/export-speed"
if [ -z "${NO_BUILD:-}" ] || [ ! -x "$TOOL" ]; then
  cat > "$STAGE/Stubs.swift" <<'SWIFT'
import CoreMedia
import CoreVideo
struct PeopleFrame { var userID: UInt32; var isShare: Bool; var pixelBuffer: CVPixelBuffer; var hostTime: CMTime; var width: Int; var height: Int }
SWIFT
  cp scripts/render/swift/export-speed-main.swift "$STAGE/main.swift"
  swiftc -O -suppress-warnings -module-name Render "$STAGE/Stubs.swift" \
  App/Editor/TakeComposer.swift App/Recording/TakeLookCopy.swift App/Stage/ShotBoxRules.swift \
  App/Editor/TakeComposeSource.swift \
  App/Editor/TakeComposeRules.swift \
  App/Editor/EditComposition.swift \
  App/Editor/EditSequence.swift \
  App/Editor/TakeEditRules.swift \
  App/Editor/ScreenEdits.swift \
  App/Recording/TakeFolderRules.swift \
  App/Recording/TakeEditDocument.swift \
  App/Stage/PictureFitRules.swift \
  App/Editor/LayerCompositor.swift \
  App/Editor/LayerRecomposeRules.swift \
  App/Editor/LayerEdits.swift App/Editor/SceneBox.swift App/Editor/SceneBoxEdits.swift App/Editor/SceneBoxWords.swift \
  App/Editor/LayerEditUIRules.swift \
  App/Editor/ViewerDirectRules.swift \
  App/Editor/TimelineLaneRules.swift \
  App/Editor/VoiceTracksRules.swift App/Recording/ExtraMicRules.swift \
  App/Recording/LayerRules.swift \
  App/Recording/LayerTimeline.swift \
  App/Recording/TakeLayerManifest.swift App/Editor/MeetingPictures.swift \
  App/Recording/ProgramLayoutTimeline.swift App/UI/Rooms/Store/RoomShownReactions.swift \
  App/Recording/OverlayBurnIn.swift \
  App/Recording/SessionTimelineRules.swift \
  App/Recording/StageEncoderRules.swift \
  App/Recording/VoiceRules.swift \
  App/Recording/ChatLogRules.swift \
  App/Stage/GreenScreenKey.swift \
  App/Stage/GreenScreenRules.swift \
  App/Stage/StageFrames.swift App/Stage/CameraPicture.swift \
  App/Stage/StageFrame.swift \
  App/Stage/StageLayout.swift \
  App/Stage/StageRenderer.swift \
  App/Stage/ShotDrawing.swift \
  App/Stage/OverlayDrawing.swift App/Stage/ChatPictures.swift \
  App/Stage/OverlayRules.swift \
  App/Stage/DirectorRules.swift \
  App/Stage/ShotDesign.swift \
  App/Stage/ShotStandard.swift \
  App/Layout/UnitRect.swift \
  App/Stage/I420Conversion.swift \
  App/Stage/MeSceneRules.swift \
  App/Stage/CameraShapeRules.swift \
  App/Stage/CameraShapeDrawing.swift \
  App/Stage/CameraEffects.swift \
  App/Stage/MainPersonSelector.swift \
  App/Stage/CameraBackgroundChoice.swift App/UI/Rooms/RoomsSurface.swift \
  App/Stage/StudioStartRules.swift \
  App/Stage/StudioPageRules.swift \
  App/Stage/PresenceGeometry.swift \
  App/Stage/WebcamShape.swift \
  App/Stage/CameraPictureDrawing.swift \
  App/Stage/CameraPictureRules.swift \
  App/Stage/SessionMode.swift \
  App/Stage/CameraModeRules.swift \
  App/Stage/CameraDirectorSettings.swift \
  App/Stage/CameraSourceRules.swift \
  App/Stage/Camera2Rules.swift \
  App/Stage/PhoneCameraRules.swift \
  App/WifiCam/WifiCamWire.swift \
  App/WifiCam/WifiDeviceRules.swift \
  App/WifiCam/PhoneLeavingRules.swift \
  App/Editor/FastExportEngine.swift \
  App/Editor/ExportScaler.swift \
  App/Editor/SaveSheetRules.swift \
  App/Editor/ExportProbe.swift \
  App/Editor/FollowCropDrawing.swift \
  App/Editor/FollowRules.swift \
  App/Recording/RecordingSafety.swift \
  App/Stage/PictureKit.swift \
  App/Recording/TakeFiles.swift \
  App/Recording/QuestionLog.swift \
  App/Recording/TakeFolder.swift \
  App/Recording/QuestionTrack.swift \
  App/Recording/SoundGuards.swift \
  App/Stage/ShotTileRules.swift \
  App/Stage/RecordArrangementRules.swift \
  App/Stage/PictureLook.swift \
  App/Stage/StageLayoutRules.swift \
  App/Editor/LayerEditRules.swift \
  App/Stage/ShotOutlineRules.swift \
  App/Stage/Room.swift \
  App/Editor/LegacyLayerAdapter.swift \
  App/Stage/RecordModeRules.swift \
  App/Stage/RecordCameraRules.swift \
  App/Stage/RecordLayoutRules.swift \
  App/Stage/RecordTileRules.swift \
  "$STAGE/main.swift" -o "$TOOL"
fi
DIR="${BENCH_DIR:-$TMP/greenroom-export-bench}"; mkdir -p "$DIR"
if [ $# -eq 0 ]; then set -- base nooverlay follow follow+overlay; fi
"$TOOL" "$DIR" "$SECS" "$MINUTES" "$@"
