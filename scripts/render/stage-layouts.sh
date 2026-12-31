#!/bin/bash
# Every Stage layout preset of each source set (screen / cameras), drawn by the REAL ShotDrawing from the REAL
# StageLayoutRules.design (the very value the program draws), with SYNTHETIC stand-ins only: generated people (ellipses on a
# gradient room) for the cameras and a made-up slide for the screen, never a real frame. Writes <set>__<id>.png and an index.html
# contact sheet. Off screen, nothing launched, no window.
# Usage: scripts/render/stage-layouts.sh [outdir]   (default $TMPDIR/greenroom-render/stage-layouts)
NAME=stage-layouts; source "$(dirname "$0")/lib.sh"
cat > "$STAGE/Stubs.swift" <<'SWIFT'
import CoreImage
import CoreMedia
import CoreVideo
struct PeopleFrame { var userID: UInt32; var isShare: Bool; var pixelBuffer: CVPixelBuffer; var hostTime: CMTime; var width: Int; var height: Int }
struct StageLayerFrame {
    var camera: CameraRaw?; var screen: CIImage?; var marks: CIImage?; var picture: CameraPicture?; var personMask: CVPixelBuffer?
    init(camera: CVPixelBuffer?, screen: CIImage?, marks: CIImage? = nil, personMask: CVPixelBuffer? = nil) {
        self.camera = camera.map(CameraRaw.init)
        picture = camera.map { CameraPicture.finished($0, mask: nil, mode: .normal, background: nil) }
        self.screen = screen; self.marks = marks; self.personMask = personMask
    }
}
enum StageFrame { static let ink = (red: 16.0 / 255, green: 24.0 / 255, blue: 40.0 / 255) }
SWIFT
render stage-layouts-render stage-layouts-main.swift "$STAGE/Stubs.swift" \
  App/Stage/StageLayoutRules.swift App/Stage/RecordLayoutRules.swift App/Stage/RecordArrangementRules.swift App/Stage/RecordCameraRules.swift \
  App/Stage/ShotDrawing.swift App/Stage/CameraPicture.swift App/Stage/OverlayDrawing.swift App/Stage/ChatPictures.swift App/Stage/OverlayRules.swift App/Stage/DirectorRules.swift App/Stage/ShotDesign.swift \
  App/Stage/ShotStandard.swift App/Layout/UnitRect.swift App/Stage/I420Conversion.swift App/Stage/MeSceneRules.swift \
  App/Stage/CameraShapeRules.swift App/Stage/CameraShapeDrawing.swift App/Stage/CameraEffects.swift App/Stage/MainPersonSelector.swift App/Stage/CameraBackgroundChoice.swift App/UI/Rooms/RoomsSurface.swift \
  App/Stage/PictureFitRules.swift App/Stage/PictureKit.swift \
  App/Stage/CameraPictureDrawing.swift App/Stage/CameraPictureRules.swift App/Stage/SessionMode.swift App/Stage/CameraModeRules.swift App/Stage/CameraDirectorSettings.swift App/Stage/CameraSourceRules.swift App/Stage/Camera2Rules.swift App/Stage/PhoneCameraRules.swift App/WifiCam/WifiCamWire.swift App/WifiCam/WifiDeviceRules.swift
finish
