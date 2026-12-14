//
//  StageConfiguration.swift
//  Greenroom
//
//  Everything the compositor is told, beside the layout (StageLayout.swift).
//
import CoreGraphics
import Foundation

/// Everything the compositor needs to know that can change mid-class.
struct StageConfiguration: Equatable {
    var layout = StageLayout()
    var share = ShareTarget()
    /// `screenCaptureDisplayUUID`. Empty means the main display.
    var displayUUID = ""
    /// Blur or a picture behind you.
    var cameraBackground: CameraBackground = .normal
    /// Which picture, for `.image`: a `CameraBackgroundPreset` raw value or
    /// `custom-<stamp>` (see CameraBackgroundLibrary).
    var cameraBackgroundImage = CameraBackgroundPreset.defaultChoice
    /// R60: the recording's camera shape is a Cutout, so the cameras also find the person (reusing the Blur/Image
    /// segmentation when one runs) and hand the mask on.
    var wantsPersonMask = false
    /// Camera uniqueIDs in cut order. Slot = index. All are opened at once.
    var cameraUIDs: [String] = []
    /// Also capture the sound of what is shared (the Mac's sound), for the
    /// recorder to mix in. Changing it restarts the screen capture.
    var captureSystemAudio = false
    /// The sound of what is shared, for the share's own audio (meeting-audio R11): the app's, or the Mac's
    /// without Greenroom and Zoom. Changing it restarts the screen capture, like `captureSystemAudio`.
    var captureShareSound = false

    /// The share target has the last word on content, and there is always
    /// something to show .
    var normalizedLayout: StageLayout {
        var l = layout
        if share.sharesNothing { l.showsContent = false }
        if !l.showsContent {
            l.showsCamera = true
            l.shape = l.cameraShape   // R18.7: the removal and background rules read the shape the picture really uses
        }
        return l
    }
}
