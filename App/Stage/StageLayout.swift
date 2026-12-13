//
//  StageLayout.swift
//  Greenroom
//
//  What the compositor is told to draw. The live Stage no longer has a camera bubble to place (R54): the
//  placement and shape below are the one standard corner look (`ShotStandard.cornerCamera`, rounded), kept as
//  data because the Editor recomposes old recordings' layers through the same renderer (their own shape and
//  placement come from the recording's layer timeline).
//
import CoreGraphics
import Foundation

struct StageLayout: Equatable {
    var widthFraction: Double = 0.25
    var rightInset: Double = 0.025
    var bottomInset: Double = 0.044
    var cutoutHeightFraction: Double = 0.5
    var cutoutRightInset: Double = 0.02
    var shape: WebcamShape = .roundedRectangle
    /// Shared content on, camera on. Both on is shared content with you in it. Content off is a talking head; camera off is the shared content alone.
    var showsContent = true
    var showsCamera = true
    /// Only me: the camera is open but is not drawn into the picture
    /// (`Visibility.cameraMirrorOnly`). Never set with `showsCamera`.
    var mirrorsCamera = false

    /// With nothing shared the camera IS the picture, so bubble shapes give
    /// way to the full frame (`StageFrame.cameraShape`, R18.7).
    var cameraShape: WebcamShape { StageFrame.cameraShape(shape, showsContent: showsContent) }

    /// The camera must be open: drawn for everyone, or mirrored for the owner.
    var opensCamera: Bool { showsCamera || mirrorsCamera }
}

extension StageLayout {
    var presenceBox: PresenceBox {
        PresenceBox(widthFraction: widthFraction, rightInset: rightInset, bottomInset: bottomInset,
                    cutoutHeightFraction: cutoutHeightFraction, cutoutRightInset: cutoutRightInset,
                    isCutout: cameraShape == .cutout)
    }
}
