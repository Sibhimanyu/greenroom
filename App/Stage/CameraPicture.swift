//
//  CameraPicture.swift
//  Greenroom
//
//  Your camera, as two types (plans/rooms/briefs/day-29-one-owner.md, A). `CameraRaw` is the untouched pixels: the room
//  behind you is in it, and it is not a picture to show. `CameraPicture` is what may be shown: it can only be made here,
//  where the look is applied, and with Blur or an Image chosen and not yet made there is none at all. Every reader takes
//  a `CameraPicture`, so "the plain camera while a background is chosen" cannot be written.
//

import CoreImage
import CoreVideo

/// The untouched pixels of one camera frame. Each way in says why it is wanted, and RoomsCameraPictureTests holds each
/// to the one file that may ask.
struct CameraRaw {
    private let pixels: CVPixelBuffer

    init(_ pixels: CVPixelBuffer) { self.pixels = pixels }

    /// Its size is not a picture of anything.
    var size: CGSize { CGSize(width: CVPixelBufferGetWidth(pixels), height: CVPixelBufferGetHeight(pixels)) }

    /// The green screen's key, for the camera shapes that key the screen away.
    func forGreenScreenKey() -> CIImage { CIImage(cvPixelBuffer: pixels) }
    /// The Cutout shape, which only shows the person.
    func forCutoutShape() -> CIImage { CIImage(cvPixelBuffer: pixels) }
    /// The camera director measures the angle of a head; nobody is shown it.
    func forDirectorMeasuring() -> CVPixelBuffer { pixels }
    /// The take's camera layer, kept untouched on purpose so the look can be changed later.
    func forEditorRawLayer() -> CVPixelBuffer { pixels }
    /// The second camera and the phone as second are shown as they are: no look is ever asked for them.
    func forSecondCamera() -> CVPixelBuffer { pixels }
    /// The frame as a picture, only when no look is wanted (a camera whose frame nobody worked on).
    func pictureWhenNoLookIsWanted(lookWanted: Bool) -> CameraPicture? {
        lookWanted ? nil : CameraPicture.finished(pixels, mask: nil, mode: .normal, background: nil)
    }
}

/// A picture of you that may be shown.
struct CameraPicture {
    /// The picture itself, not mirrored.
    let image: CIImage
    /// Blur or an Image is behind the person.
    let hasLook: Bool
    /// The buffer that already is this picture: only with no look. With one, the picture is still to be drawn.
    let asMade: CVPixelBuffer?

    private init(image: CIImage, hasLook: Bool, asMade: CVPixelBuffer?) {
        self.image = image
        self.hasLook = hasLook
        self.asMade = asMade
    }

    /// The one place a live camera's look is applied. `.normal`: the camera as it made it, which is what was asked for.
    static func finished(_ pixels: CVPixelBuffer, mask: CVPixelBuffer?, mode: CameraBackground,
                         background: CIImage?) -> CameraPicture {
        let plain = CIImage(cvPixelBuffer: pixels)
        guard mode != .normal else { return CameraPicture(image: plain, hasLook: false, asMade: pixels) }
        return CameraPicture(image: CameraEffects.apply(plain, maskBuffer: mask, mode: mode, background: background),
                             hasLook: true, asMade: nil)
    }

    /// The same for a take's saved camera layer, whose mask is a picture.
    static func finished(_ plain: CIImage, maskImage: CIImage?, mode: CameraBackground,
                         background: CIImage?) -> CameraPicture {
        CameraPicture(image: CameraEffects.apply(plain, maskImage: maskImage, mode: mode, background: background),
                      hasLook: mode != .normal, asMade: nil)
    }

    /// A finished picture cropped or moved stays finished.
    func changed(_ change: (CIImage) -> CIImage) -> CameraPicture {
        CameraPicture(image: change(image), hasLook: hasLook, asMade: nil)
    }
}
