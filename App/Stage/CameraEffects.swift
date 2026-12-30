//
//  CameraEffects.swift
//  Greenroom
//
//  Ported from Recorditor (ZRecorditor @7210322, native/MacRecorder/Recording/CameraCapture.swift):
//  `CameraBackground` and `CameraEffects.apply`. Changes against upstream are listed
//  in docs/recorditor-integration/camera-port-log.md.
//
//  What this is: the camera behind you blurred, or swapped for a picture.
//  Where you are is `PersonMatte`'s to say (one per camera); this file only
//  turns its mask into a picture, live and when a take is drawn again.
//
import CoreImage
import CoreImage.CIFilterBuiltins
import CoreVideo
import Foundation
import ImageIO
import Vision

/// Loads the picture behind you, once per choice. Cheap to ask for again.
enum CameraBackgroundLibrary {

    /// Where the user's own picture is kept: a copy, so it still works after
    /// the original moves or is deleted.
    static var customFolder: URL {
        return AppIdentity.supportFolder.appendingPathComponent("CameraBackground", isDirectory: true)
    }

    static func isCustom(_ key: String) -> Bool { CameraBackgroundPreset.isCustomPicture(key) }

    /// The copied file, whatever its extension.
    static var customFileURL: URL? {
        let files = (try? FileManager.default.contentsOfDirectory(at: customFolder, includingPropertiesForKeys: nil)) ?? []
        return files.first { $0.deletingPathExtension().lastPathComponent == "custom" }
    }

    /// Greenroom Rooms only: a room's own picture by its key. Nil until a room sets it, so everyday finds as before.
    static var roomPicture: ((String) -> URL?)?

    static func url(for key: String) -> URL? {
        if let url = roomPicture?(key) { return url }
        if isCustom(key) { return customFileURL }
        return CameraBackgroundPreset(rawValue: CameraBackgroundPreset.shown(key))?.url
    }

    /// Copies a chosen picture in and returns the new key, or nil when it
    /// cannot be read as an image.
    static func importCustom(from source: URL) -> String? {
        guard CGImageSourceCreateWithURL(source as CFURL, nil) != nil else { return nil }
        let fm = FileManager.default
        try? fm.createDirectory(at: customFolder, withIntermediateDirectories: true)
        if let old = customFileURL { try? fm.removeItem(at: old) }
        let ext = source.pathExtension.isEmpty ? "img" : source.pathExtension.lowercased()
        let target = customFolder.appendingPathComponent("custom.\(ext)")
        do { try fm.copyItem(at: source, to: target) } catch { return nil }
        return "custom-\(Int(Date().timeIntervalSince1970))"
    }

    private static let lock = NSLock()
    private static var cache: (key: String, image: CIImage)?

    /// The picture as a Core Image picture, no wider than the stage. A
    /// 24-megapixel photo would otherwise be fitted to the camera frame on
    /// every frame.
    static func image(for key: String) -> CIImage? {
        lock.lock()
        if let cache, cache.key == key { lock.unlock(); return cache.image }
        lock.unlock()
        guard let url = url(for: key),
              let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 1920,
              ] as CFDictionary) else { return nil }
        let image = CIImage(cgImage: cg)
        lock.lock(); cache = (key, image); lock.unlock()
        return image
    }
}

/// The one effects pipeline: a camera frame plus its person mask in, the
/// picture the class sees out.
enum CameraEffects {

    /// Vision's segmentation model takes a second or two to load the first
    /// time. Doing that on the camera queue freezes the live picture, so the
    /// first time a background is asked for, load it on a utility queue.
    /// Upstream warms it on the first camera frame instead.
    static func warmUp() {
        guard PersonFindingTurn.shared.beginWarmUp() else { return }
        DispatchQueue.global(qos: .utility).async {
            PersonFindingTurn.shared.warmUp {
                var buffer: CVPixelBuffer?
                CVPixelBufferCreate(kCFAllocatorDefault, 256, 256, kCVPixelFormatType_32BGRA, nil, &buffer)
                guard let buffer else { return }
                let request = VNGeneratePersonSegmentationRequest()
                request.qualityLevel = .balanced
                request.outputPixelFormat = kCVPixelFormatType_OneComponent8
                try? VNImageRequestHandler(cvPixelBuffer: buffer, options: [:]).perform([request])
            }
        }
    }

    /// `maskBuffer` is the person mask (see `PersonMatte`). With no
    /// mask (Vision failed on this frame) the whole frame counts as
    /// background: a frame is never passed through unblurred.
    static func apply(_ cam: CIImage, maskBuffer: CVPixelBuffer?,
                      mode: CameraBackground, background: CIImage?) -> CIImage {
        apply(cam, maskImage: maskBuffer.map { CIImage(cvPixelBuffer: $0) }, mode: mode, background: background)
    }

    /// The same with the mask as a picture (one grey channel, any size, origin at 0): the editor rebuilds a
    /// take from its camera layer's alpha (docs/specs/editor-layers.md R6.3).
    static func apply(_ cam: CIImage, maskImage: CIImage?,
                      mode: CameraBackground, background: CIImage?) -> CIImage {
        guard mode != .normal else { return cam }
        let extent = cam.extent

        let mask: CIImage
        if let maskImage {
            mask = softMask(maskImage, for: extent)
        } else {
            mask = CIImage(color: .black).cropped(to: extent)
        }

        let blend = CIFilter.blendWithMask()
        blend.inputImage = cam
        blend.maskImage = mask
        switch mode {
        case .normal:
            return cam
        case .blur:
            blend.backgroundImage = blurred(cam)
        case .image:
            guard let background else { blend.backgroundImage = blurred(cam); break }
            let fill = max(extent.width / background.extent.width,
                           extent.height / background.extent.height)
            var fitted = background.transformed(by: CGAffineTransform(scaleX: fill, y: fill))
            fitted = fitted.transformed(by: CGAffineTransform(
                translationX: extent.midX - fitted.extent.midX,
                y: extent.midY - fitted.extent.midY))
                .cropped(to: extent)
            blend.backgroundImage = fitted
        }
        return (blend.outputImage ?? cam).cropped(to: extent)
    }

    /// The person mask fitted to `extent`: scaled to the camera, then an S-curve so uncertain pixels go decisively to one
    /// side while a thin soft edge stays (Vision's mask is a soft confidence map: "maybe background" pixels would come
    /// through semi-transparent, ghosting what is behind the person). `feather` (camera pixels) softens the edge a little more.
    static func softMask(_ maskImage: CIImage, for extent: CGRect, feather: Double = 0) -> CIImage {
        var mask = maskImage.transformed(by: CGAffineTransform(
            scaleX: extent.width / maskImage.extent.width,
            y: extent.height / maskImage.extent.height))
        let curve = CIFilter.toneCurve()
        curve.inputImage = mask
        curve.point0 = CGPoint(x: 0, y: 0)
        curve.point1 = CGPoint(x: 0.35, y: 0.03)
        curve.point2 = CGPoint(x: 0.5, y: 0.5)
        curve.point3 = CGPoint(x: 0.65, y: 0.97)
        curve.point4 = CGPoint(x: 1, y: 1)
        let original = mask.extent
        mask = (curve.outputImage ?? mask).cropped(to: original)
        if feather > 0 {
            mask = mask.clampedToExtent().applyingGaussianBlur(sigma: feather).cropped(to: original)
        }
        return mask
    }

    /// R60.2: just the person: the camera picture where the mask says person, clear everywhere else (R60: the background
    /// the look gave is irrelevant, so this takes the raw picture). The extent stays the camera's.
    static func cutout(_ cam: CIImage, maskBuffer: CVPixelBuffer) -> CIImage {
        let extent = cam.extent
        let mask = softMask(CIImage(cvPixelBuffer: maskBuffer), for: extent, feather: max(1, extent.width / 640))
        let blend = CIFilter.blendWithMask()
        blend.inputImage = cam
        blend.backgroundImage = CIImage(color: .clear).cropped(to: extent)
        blend.maskImage = mask
        return (blend.outputImage ?? cam).cropped(to: extent)
    }

    /// Upstream blurs at full size with sigma = width / 50. That is a very
    /// wide kernel at 1080p, every frame. A blur this strong has no detail to
    /// lose, so it is done at a quarter of the size and scaled back up: the
    /// same look for about a sixteenth of the pixels.
    private static func blurred(_ cam: CIImage) -> CIImage {
        let extent = cam.extent
        let down: CGFloat = 0.25
        let small = cam.transformed(by: CGAffineTransform(scaleX: down, y: down))
        let smallExtent = small.extent
        return small.clampedToExtent()
            .applyingGaussianBlur(sigma: Double(extent.width) / 50 * Double(down))
            .cropped(to: smallExtent)
            .transformed(by: CGAffineTransform(scaleX: 1 / down, y: 1 / down))
            .cropped(to: extent)
    }
}
