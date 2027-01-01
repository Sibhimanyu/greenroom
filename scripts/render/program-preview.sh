#!/bin/bash
# Home's Recording preview from the PROGRAM (studio-recording R62): the real ProgramCompositor, given one ProgramConfiguration through
# `apply`, drawing sample pictures (flat colour blocks and ellipse people, never a real frame), a preview sink at 640 px, and the
# real preview view. Cases: Cutout, Circle, Rounded, two cameras, the Me scene, and sample chat before a meeting (R62.4).
# Usage: scripts/render/program-preview.sh [outdir]   (default $TMPDIR/greenroom-render/program-preview)
NAME=program-preview; source "$(dirname "$0")/lib.sh"
write_brand
cat > "$STAGE/Stubs.swift" <<'SWIFT'
import CoreMedia
import CoreVideo
struct PeopleFrame { var userID: UInt32; var isShare: Bool; var pixelBuffer: CVPixelBuffer; var hostTime: CMTime; var width: Int; var height: Int }
struct LayerScene {}
SWIFT
render program-preview-render program-preview-main.swift "$STAGE/Stubs.swift" "$STAGE/Brand.swift" \
  App/Stage/ProgramCompositor.swift App/Stage/RoomAudienceStill.swift App/Stage/ProgramConfiguration.swift App/Stage/StageFrames.swift App/Stage/CameraPicture.swift App/Stage/StageFrame.swift App/Stage/StagePreviewSink.swift \
  App/UI/PreviewFrameRules.swift App/UI/ProgramPreviewView.swift App/UI/Rooms/Kit/RoomsLiveSurface.swift App/UI/PreviewModeViews.swift App/UI/PreviewModeRules.swift App/Stage/SessionMode.swift App/UI/Segmented.swift App/UI/SegmentedMath.swift \
  App/Stage/ShotDrawing.swift App/Stage/OverlayDrawing.swift App/Stage/ChatPictures.swift App/Stage/OverlayRules.swift App/Stage/OverlayDemoRules.swift App/Stage/RecordModeRules.swift App/Stage/DirectorRules.swift App/Stage/ShotDesign.swift \
  App/Stage/ShotStandard.swift App/Layout/UnitRect.swift App/Stage/I420Conversion.swift App/Stage/MeSceneRules.swift \
  App/Stage/CameraShapeRules.swift App/Stage/CameraShapeDrawing.swift App/Stage/CameraEffects.swift App/Stage/MainPersonSelector.swift App/Stage/CameraBackgroundChoice.swift App/UI/Rooms/RoomsSurface.swift \
  App/Stage/PictureFitRules.swift App/Stage/StudioStartRules.swift App/Stage/StudioPageRules.swift App/Stage/PresenceGeometry.swift App/Stage/WebcamShape.swift \
  App/Stage/CameraPictureDrawing.swift App/Stage/CameraPictureRules.swift App/Stage/CameraModeRules.swift App/Stage/CameraDirectorSettings.swift App/Stage/CameraSourceRules.swift App/Stage/Camera2Rules.swift App/Stage/PhoneCameraRules.swift App/WifiCam/WifiCamWire.swift App/WifiCam/WifiDeviceRules.swift
finish
