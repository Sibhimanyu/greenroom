#!/bin/bash
# Your camera's shape in the recording (studio-recording R60): Share + camera with MY screen in the corner, in each shape
# (Rounded, Circle, Cutout), with one camera and with Two cameras; Me (camera only); a Cutout with no mask (falls back to
# Rounded). Off screen, SAMPLE data only: flat colour blocks and ellipse people, never a real frame. The drawing is the real
# ShotDrawing / CameraShapeDrawing / CameraEffects.
# Usage: scripts/render/camera-shape.sh [outdir]   (default $TMPDIR/greenroom-render/camera-shape; the owner's copy: .context/camera-shape-*.png)
NAME=camera-shape; source "$(dirname "$0")/lib.sh"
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
render camera-shape-render camera-shape-main.swift "$STAGE/Stubs.swift" \
  App/Stage/ShotDrawing.swift App/Stage/CameraPicture.swift App/Stage/OverlayDrawing.swift App/Stage/ChatPictures.swift App/Stage/OverlayRules.swift App/Stage/DirectorRules.swift App/Stage/ShotDesign.swift \
  App/Stage/ShotStandard.swift App/Layout/UnitRect.swift App/Stage/I420Conversion.swift App/Stage/MeSceneRules.swift \
  App/Stage/CameraShapeRules.swift App/Stage/CameraShapeDrawing.swift App/Stage/CameraEffects.swift App/Stage/MainPersonSelector.swift App/Stage/CameraBackgroundChoice.swift App/UI/Rooms/RoomsSurface.swift \
  App/Stage/PictureFitRules.swift \
  App/Stage/CameraPictureDrawing.swift App/Stage/CameraPictureRules.swift App/Stage/SessionMode.swift App/Stage/CameraModeRules.swift App/Stage/CameraDirectorSettings.swift App/Stage/CameraSourceRules.swift App/Stage/Camera2Rules.swift App/Stage/PhoneCameraRules.swift App/WifiCam/WifiCamWire.swift App/WifiCam/WifiDeviceRules.swift
finish
