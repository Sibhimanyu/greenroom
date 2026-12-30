#!/bin/bash
# The chat and reactions overlays (studio recording, R21) off screen, fake names and messages, flat colour
# pictures (R44): the program at 1920x1080 with the chat alone, the comment column mid-animation and at rest, reactions
# alone, and a 320x180 preview tile (the real ShotDrawing.applyOverlays), then the Studio panel's gear popover
# (via recording-panel.sh, copied up as gear-popover-*.png).
# Usage: scripts/render/overlays.sh [outdir]   (default $TMPDIR/greenroom-render/overlays)
NAME=overlays; source "$(dirname "$0")/lib.sh"
# What ShotDrawing reads from the Zoom feed and the Stage's layer feed, stood in for with the same fields.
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
render overlays-render overlays-main.swift "$STAGE/Stubs.swift" \
  App/Stage/ShotDrawing.swift App/Stage/CameraPicture.swift App/Stage/PictureKit.swift App/Stage/PictureLook.swift App/Stage/CameraShapeDrawing.swift App/Stage/CameraEffects.swift App/Stage/MainPersonSelector.swift App/Stage/CameraBackgroundChoice.swift App/UI/Rooms/RoomsSurface.swift App/Stage/PictureFitRules.swift App/Stage/CameraPictureDrawing.swift App/Stage/CameraPictureRules.swift App/Stage/SessionMode.swift App/Stage/CameraModeRules.swift App/Stage/PhoneCameraRules.swift App/Stage/CameraSourceRules.swift App/Stage/Camera2Rules.swift App/WifiCam/WifiCamWire.swift App/WifiCam/WifiDeviceRules.swift App/Stage/CameraDirectorSettings.swift App/Stage/PictureFitRules.swift App/Stage/OverlayDrawing.swift App/Stage/ChatPictures.swift App/Stage/OverlayRules.swift App/Stage/DirectorRules.swift App/Stage/MeSceneRules.swift App/Stage/CameraShapeRules.swift App/Stage/ShotDesign.swift App/Stage/ShotStandard.swift App/Layout/UnitRect.swift App/Stage/I420Conversion.swift
"$RENDER_DIR/recording-panel.sh" "$OUT/panel" >/dev/null
for f in "$OUT"/panel/gear-popover-*.png; do cp "$f" "$OUT/"; done
finish
