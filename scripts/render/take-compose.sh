#!/bin/bash
# "One drawer" off screen (studio-recording R64.3): builds a small SYNTHETIC layered take (colour blocks and an ellipse person, never a
# real frame) in a temp folder: flat MP4, screen.mp4, camera.mp4 + mask.mp4 (Camera 1), camera2.mp4 (Camera 2), layers.json and the
# layout timeline. Then the real TakeComposeRules, EditComposition.build, TakeComposer and LayerVideoCompositor compose it: as
# recorded (Blur look), look changed to Normal, Camera 1 moved and resized, and a flat fallback line. Prints the plan and the
# composer's frames a second (real-time check, at 1920 x 1080).
# Usage: scripts/render/take-compose.sh [outdir]   (default $TMPDIR/greenroom-render/take-compose)
NAME=take-compose; source "$(dirname "$0")/lib.sh"
cat > "$STAGE/Stubs.swift" <<'SWIFT'
import CoreMedia
import CoreVideo
struct PeopleFrame { var userID: UInt32; var isShare: Bool; var pixelBuffer: CVPixelBuffer; var hostTime: CMTime; var width: Int; var height: Int }
SWIFT
render take-compose-render take-compose-main.swift "$STAGE/Stubs.swift" \
  App/Editor/TakeComposer.swift App/Recording/TakeLookCopy.swift App/Stage/ShotBoxRules.swift App/Editor/TakeComposeSource.swift App/Editor/TakeComposeRules.swift App/Editor/EditComposition.swift App/Editor/EditSequence.swift \
  App/Editor/TakeEditRules.swift App/Editor/ScreenEdits.swift App/Recording/TakeFolderRules.swift App/Recording/TakeEditDocument.swift App/Stage/PictureFitRules.swift App/Editor/LayerCompositor.swift App/Editor/LayerRecomposeRules.swift App/Editor/LayerEdits.swift App/Editor/SceneBox.swift App/Editor/SceneBoxEdits.swift App/Editor/SceneBoxWords.swift App/Editor/LayerEditUIRules.swift \
  App/Editor/ViewerDirectRules.swift App/Editor/TimelineLaneRules.swift App/Editor/VoiceTracksRules.swift App/Recording/ExtraMicRules.swift \
  App/Recording/LayerRules.swift App/Recording/LayerTimeline.swift App/Recording/TakeLayerManifest.swift App/Editor/MeetingPictures.swift App/Recording/ProgramLayoutTimeline.swift App/UI/Rooms/Store/RoomShownReactions.swift \
  App/Recording/OverlayBurnIn.swift App/Recording/SessionTimelineRules.swift App/Recording/StageEncoderRules.swift App/Recording/VoiceRules.swift App/Recording/ChatLogRules.swift \
  App/Stage/GreenScreenKey.swift App/Stage/GreenScreenRules.swift App/Stage/StageFrames.swift App/Stage/CameraPicture.swift App/Stage/StageFrame.swift App/Stage/StageLayout.swift App/Stage/StageRenderer.swift App/Stage/AudioOnlyCard.swift \
  App/Stage/ShotDrawing.swift App/Stage/OverlayDrawing.swift App/Stage/ChatPictures.swift App/Stage/OverlayRules.swift App/Stage/DirectorRules.swift App/Stage/ShotDesign.swift \
  App/Stage/ShotStandard.swift App/Layout/UnitRect.swift App/Stage/I420Conversion.swift App/Stage/MeSceneRules.swift \
  App/Stage/CameraShapeRules.swift App/Stage/CameraShapeDrawing.swift App/Stage/CameraEffects.swift App/Stage/MainPersonSelector.swift App/Stage/CameraBackgroundChoice.swift App/UI/Rooms/RoomsSurface.swift \
  App/Stage/PictureFitRules.swift App/Stage/StudioStartRules.swift App/Stage/StudioPageRules.swift App/Stage/PresenceGeometry.swift App/Stage/WebcamShape.swift \
  App/Stage/CameraPictureDrawing.swift App/Stage/CameraPictureRules.swift App/Stage/SessionMode.swift App/Stage/CameraModeRules.swift App/Stage/CameraDirectorSettings.swift App/Stage/CameraSourceRules.swift App/Stage/Camera2Rules.swift App/Stage/PhoneCameraRules.swift App/WifiCam/WifiCamWire.swift App/WifiCam/WifiDeviceRules.swift
finish
