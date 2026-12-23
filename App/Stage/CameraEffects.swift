//
//  CameraEffects.swift
//  Greenroom
//
//  Ported from Recorditor (ZRecorditor @7210322, native/MacRecorder/Recording/CameraCapture.swift):
//  `CameraBackground`, `CameraEffects.apply`, `keepDominantRegion`,
//  `smoothedMask` and `ComponentScratch`. Changes against upstream are listed
//  in docs/recorditor-integration/camera-port-log.md.
//
//  What this is: the camera behind you blurred, or swapped for a picture.
//  CutoutPublisher already asks Vision where the person is, once per frame,
//  for Cutout and Presenter. The same answer drives these two, so there is
//  still exactly one segmentation pipeline in the app. This file only turns
//  that answer into a picture.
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
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return support.appendingPathComponent("Greenroom/CameraBackground", isDirectory: true)
    }

    static func isCustom(_ key: String) -> Bool { CameraBackgroundPreset.isCustomPicture(key) }

    /// The copied file, whatever its extension.
    static var customFileURL: URL? {
        let files = (try? FileManager.default.contentsOfDirectory(at: customFolder, includingPropertiesForKeys: nil)) ?? []
        return files.first { $0.deletingPathExtension().lastPathComponent == "custom" }
    }

    static func url(for key: String) -> URL? {
        if isCustom(key) { return customFileURL }
        return CameraBackgroundPreset(rawValue: key)?.url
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
        warmLock.lock()
        let already = warmed
        warmed = true
        warmLock.unlock()
        guard !already else { return }
        DispatchQueue.global(qos: .utility).async {
            var buffer: CVPixelBuffer?
            CVPixelBufferCreate(kCFAllocatorDefault, 256, 256, kCVPixelFormatType_32BGRA, nil, &buffer)
            guard let buffer else { return }
            let request = VNGeneratePersonSegmentationRequest()
            request.qualityLevel = .balanced
            request.outputPixelFormat = kCVPixelFormatType_OneComponent8
            try? VNImageRequestHandler(cvPixelBuffer: buffer, options: [:]).perform([request])
        }
    }
    private static var warmed = false
    private static let warmLock = NSLock()

    /// `maskBuffer` is the refined person mask (see `MaskRefiner`). With no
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

// MARK: - The mask, tidied

/// Keeps only the largest person region of Vision's mask, then smooths it over
/// time. One per camera; used from that camera's capture queue only.
///
/// Vision marks EVERY person (and whatever clings to them): someone walking
/// behind the subject would survive as a floating fragment. The largest
/// connected region of the mask is the main subject. Blending each frame's mask
/// with the previous one stops the edge flickering.
final class MaskRefiner {

    private let selector = MainPersonSelector()
    private var smoothedMaskBuffer: CVPixelBuffer?
    private var maskPool: CVPixelBufferPool?

    /// One context for every camera: building one per frame is the classic
    /// way to make a cheap thing expensive.
    private static let context = CIContext(options: [.workingColorSpace: NSNull(), .outputColorSpace: NSNull()])

    /// Nil in, nil out. Modifies `raw` in place (it is Vision's own result,
    /// not used for anything else).
    func refine(_ raw: CVPixelBuffer?) -> CVPixelBuffer? {
        smoothedMask(from: keepMainPerson(raw))
    }

    /// Forget the previous frame (the effect was turned off).
    func reset() {
        smoothedMaskBuffer = nil
        selector.reset()
    }

    /// Keeps only the main person in the low-res mask, in place (see
    /// `MainPersonSelector`). Also used by the Cutout path.
    func keepMainPerson(_ buffer: CVPixelBuffer?) -> CVPixelBuffer? {
        guard let buffer else { return nil }
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        guard let base = CVPixelBufferGetBaseAddress(buffer) else { return buffer }
        selector.select(base.assumingMemoryBound(to: UInt8.self),
                        width: CVPixelBufferGetWidth(buffer),
                        height: CVPixelBufferGetHeight(buffer),
                        bytesPerRow: CVPixelBufferGetBytesPerRow(buffer))
        return buffer
    }

    /// A moving average over masks that follows movement at once: a pixel takes 35% of the
    /// new mask where it barely changed (a calm edge) and all of it where it changed a lot (somebody moved), so the mask
    /// never trails behind a moving hand. Share = 0.35 + 2.6 x (change - 0.2), kept within 0.35...1. Rendered into a pooled buffer so the CI graph never grows.
    private func smoothedMask(from raw: CVPixelBuffer?) -> CVPixelBuffer? {
        guard let raw else {
            smoothedMaskBuffer = nil
            return nil
        }
        let width = CVPixelBufferGetWidth(raw)
        let height = CVPixelBufferGetHeight(raw)
        let plain: [CIImageOption: Any] = [.colorSpace: NSNull()]
        let rawImage = CIImage(cvPixelBuffer: raw, options: plain)

        var blended = rawImage
        if let previous = smoothedMaskBuffer,
           CVPixelBufferGetWidth(previous) == width,
           CVPixelBufferGetHeight(previous) == height {
            let before = CIImage(cvPixelBuffer: previous, options: plain)
            // The share of the new mask, per pixel.
            let share = rawImage.applyingFilter("CIDifferenceBlendMode", parameters: [kCIInputBackgroundImageKey: before])
                .applyingFilter("CIColorMatrix", parameters: [
                    "inputRVector": CIVector(x: 2.6, y: 0, z: 0, w: 0), "inputGVector": CIVector(x: 2.6, y: 0, z: 0, w: 0),
                    "inputBVector": CIVector(x: 2.6, y: 0, z: 0, w: 0),
                    "inputBiasVector": CIVector(x: -0.17, y: -0.17, z: -0.17, w: 0),
                ])
                .applyingFilter("CIColorClamp", parameters: [
                    "inputMinComponents": CIVector(x: 0.35, y: 0.35, z: 0.35, w: 1),
                    "inputMaxComponents": CIVector(x: 1, y: 1, z: 1, w: 1),
                ])
            let mix = CIFilter.blendWithRedMask()
            mix.inputImage = rawImage
            mix.backgroundImage = before
            mix.maskImage = share
            blended = (mix.outputImage ?? rawImage).cropped(to: rawImage.extent)
        }

        if maskPool == nil || smoothedMaskBuffer.map({ CVPixelBufferGetWidth($0) != width }) == true {
            let attrs: [String: Any] = [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_OneComponent8,
                kCVPixelBufferWidthKey as String: width,
                kCVPixelBufferHeightKey as String: height,
                kCVPixelBufferIOSurfacePropertiesKey as String: [:],
            ]
            var pool: CVPixelBufferPool?
            CVPixelBufferPoolCreate(kCFAllocatorDefault, nil, attrs as CFDictionary, &pool)
            maskPool = pool
        }
        guard let maskPool else { return raw }
        var rendered: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, maskPool, &rendered)
        guard let rendered else { return raw }
        Self.context.render(blended, to: rendered, bounds: rawImage.extent, colorSpace: nil)
        smoothedMaskBuffer = rendered
        return rendered
    }
}
