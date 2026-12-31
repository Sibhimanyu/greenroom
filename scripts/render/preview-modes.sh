#!/bin/bash
# Home's live preview, Meeting tab (spec studio-recording R25, R62.1), off screen with SAMPLE pictures only (drawn
# gradients, never a real camera frame or screen): Meeting in the main states (the Recording tab is program-preview.sh), the header
# switch in light and dark and at a narrow width. Usage: scripts/render/preview-modes.sh [outdir]
NAME=preview-modes; source "$(dirname "$0")/lib.sh"
write_brand
render preview-modes-render preview-modes-main.swift "$STAGE/Brand.swift" App/Stage/StageFrame.swift App/Stage/RecordModeRules.swift App/Stage/PresenceGeometry.swift App/Stage/WebcamShape.swift \
  App/UI/PreviewModeViews.swift App/UI/PreviewModeRules.swift App/Stage/SessionMode.swift App/UI/Segmented.swift App/UI/SegmentedMath.swift \
  App/Stage/CameraPictureRules.swift App/Stage/CameraModeRules.swift App/Stage/PhoneCameraRules.swift App/Stage/CameraSourceRules.swift App/Stage/Camera2Rules.swift App/WifiCam/WifiCamWire.swift App/WifiCam/WifiDeviceRules.swift App/Stage/CameraDirectorSettings.swift App/Stage/DirectorRules.swift App/Stage/ShotDesign.swift App/Stage/ShotStandard.swift App/Layout/UnitRect.swift App/Stage/OverlayRules.swift App/Stage/OverlayDrawing.swift App/Stage/ChatPictures.swift App/Stage/OverlayDemoRules.swift App/Stage/StudioStartRules.swift App/Stage/StudioPageRules.swift App/Stage/MeSceneRules.swift App/Stage/PictureFitRules.swift App/Stage/CameraShapeRules.swift
finish
