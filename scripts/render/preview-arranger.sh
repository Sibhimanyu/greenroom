#!/bin/bash
# The arranger over the live preview (studio-recording R61.5) off screen, SAMPLE pictures only (a flat drawn 16:9
# picture, never a real frame): idle (nothing shown), hover on the camera box, mid-drag with snap guides; light and
# dark. Outputs <repo>/.context/preview-arranger-*.png unless an output folder is given.
# Usage: scripts/render/preview-arranger.sh [outdir]
NAME=preview-arranger
set -- "${1:-$(cd "$(dirname "$0")/../.." && pwd)/.context}"
source "$(dirname "$0")/lib.sh"
write_brand
render preview-arranger-render preview-arranger-main.swift "$STAGE/Brand.swift" \
  App/UI/PreviewArranger.swift App/UI/PreviewArrangerRules.swift App/UI/Glass.swift App/Layout/UnitRect.swift \
  App/Stage/ShotDesign.swift App/Stage/ShotStandard.swift App/Stage/ShotEditorRules.swift App/Stage/DirectorRules.swift \
  App/Stage/MeSceneRules.swift App/Stage/CameraShapeRules.swift App/Stage/CameraModeRules.swift App/Stage/SessionMode.swift App/Stage/CameraDirectorSettings.swift \
  App/Stage/StudioPageRules.swift App/WifiCam/WifiCamWire.swift App/WifiCam/WifiDeviceRules.swift App/Stage/PhoneCameraRules.swift \
  App/Stage/WebcamShape.swift App/Stage/CameraEffects.swift App/Stage/CameraBackgroundChoice.swift App/Stage/MainPersonSelector.swift \
  App/UI/RecordingPanel/RecordingPanelRules.swift App/Stage/ShotTileRules.swift App/Stage/SwitcherRules.swift App/Stage/RecordingPhase.swift \
  App/Stage/RecordModeRules.swift App/Stage/Camera2Rules.swift App/Stage/OverlayRules.swift App/Stage/ChatModerationRules.swift \
  App/Stage/StudioStartRules.swift App/Stage/CameraSourceRules.swift App/Stage/CameraPictureRules.swift
finish
