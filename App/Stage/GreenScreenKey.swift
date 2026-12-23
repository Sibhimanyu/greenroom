//
//  GreenScreenKey.swift
//  Greenroom
//
//  Studio-recording R67: the green screen key and the per-camera tracker that decides, by itself, whether a camera uses it.
//
//  `GreenScreenKey` is the tuned chroma key that used to live in StageRenderer (similarity 0.4, smoothness 0.08, spill pulled
//  to grey; tuned against a real green screen), now shared. `GreenScreenTracker` is one per camera:
//
//   - `observe`: about once a second, a ~64x36 copy of the picture is measured (GreenScreenRules.summarize) and fed to the
//     hysteresis (GreenScreenWatch). Never per frame, never on the render queue: the capture queue calls it.
//   - `personFindingDue`: while keying, person finding (Vision) is only a guard, about 5 a second.
//   - `keyed`: the key's alpha at ~480 px wide, united with the guard (GreenScreenRules.combine), tidied by a MaskRefiner,
//     plus the picture with the spill pulled off the person's pixels. Everything downstream reads that one mask.
//
//  Threads: a tracker is used from one queue only (its camera's capture queue or the phone's decoder queue).
//

import CoreImage
import CoreImage.CIFilterBuiltins
import CoreVideo
import Foundation

enum GreenScreenKey {

    /// The key as a colour cube (distance in CbCr from key green, smoothed; spill pulled towards grey). With `despillOnly`
    /// the alpha stays 1 and only the spill is pulled: the person's own pixels, edges cleaned.
    static func makeCube(despillOnly: Bool = false) -> CIFilter? {
        let n = 64
        let similarity: Float = 0.4, smoothness: Float = 0.08, spill: Float = 0.1
        func cbcr(_ r: Float, _ g: Float, _ b: Float) -> (Float, Float) {
            (-0.100644 * r - 0.338572 * g + 0.439216 * b + 0.501961,
             0.439216 * r - 0.398942 * g - 0.040274 * b + 0.501961)
        }
        let key = cbcr(0, 1, 0)
        var data = [Float](repeating: 0, count: n * n * n * 4)
        var i = 0
        for b in 0..<n { for g in 0..<n { for r in 0..<n {
            let rf = Float(r) / Float(n - 1), gf = Float(g) / Float(n - 1), bf = Float(b) / Float(n - 1)
            let c = cbcr(rf, gf, bf)
            let dist = ((c.0 - key.0) * (c.0 - key.0) + (c.1 - key.1) * (c.1 - key.1)).squareRoot()
            let base = dist - similarity
            let alpha = despillOnly ? 1 : powf(min(1, max(0, base / smoothness)), 1.5)
            let spillAmount = powf(min(1, max(0, base / spill)), 1.5)
            let grey = rf * 0.2126 + gf * 0.7152 + bf * 0.0722
            let nr = grey + (rf - grey) * spillAmount
            let ng = grey + (gf - grey) * spillAmount
            let nb = grey + (bf - grey) * spillAmount
            // CIColorCube wants premultiplied output.
            data[i] = nr * alpha; data[i + 1] = ng * alpha; data[i + 2] = nb * alpha; data[i + 3] = alpha
            i += 4
        } } }
        let filter = CIFilter(name: "CIColorCube")
        filter?.setValue(n, forKey: "inputCubeDimension")
        filter?.setValue(data.withUnsafeBufferPointer { Data(buffer: $0) }, forKey: "inputCubeData")
        return filter
    }

    /// One context for every camera, blending in sRGB like the Stage's (the cube was tuned there).
    static let context: CIContext = {
        let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!
        return CIContext(options: [.workingColorSpace: sRGB, .outputColorSpace: sRGB, .cacheIntermediates: false])
    }()
}

/// What `GreenScreenTracker.keyed` makes for one frame.
struct GreenScreenKeyed {
    /// The person mask: one component, 8 bits, ~480 px wide; the same kind of mask Vision gives.
    let mask: CVPixelBuffer
    /// The camera picture with the green spill pulled off the person's pixels (the background stays as the camera saw it).
    let picture: CVPixelBuffer
}

final class GreenScreenTracker {

    /// "Camera 1" / "Camera 2", for the log.
    let label: String
    private let log: (String) -> Void
    private var watch = GreenScreenWatch()
    private var measureGate = IntervalGate()
    private var guardGate = IntervalGate()
    private var costMeter = SegmentationCostMeter()
    private let keyFilter = GreenScreenKey.makeCube()
    private let despillFilter = GreenScreenKey.makeCube(despillOnly: true)
    /// R67.9: the screen fills the picture, so the key works alone.
    private var coverage = ScreenCoverage()
    private var wasPlain = false
    /// The green clothes, from the frame the guard was last found on (GreenScreenRules.greenClothes).
    private var clothes: GreenScreenRules.Plane?
    /// Cleans the guard (Vision's mask) down to the main person, with its own memory; the key's mask has another.
    private let guardRefiner = MaskRefiner()
    private let keyRefiner = MaskRefiner()
    private var pool: (size: CGSize, pool: CVPixelBufferPool)?

    /// The key mask is this wide; the height follows the picture.
    static let maskWidth = 480
    /// How far inside the mask's edge the spill is pulled, in mask pixels.
    static let edgeBand = 5.0

    init(label: String, log: @escaping (String) -> Void) {
        self.label = label
        self.log = log
    }

    /// A green screen is in use for this camera now.
    var isKeying: Bool { watch.isFound }
    /// R67.9: plain green screen removal: no person finding, and no guard in the mask.
    var isPlain: Bool { watch.isFound && coverage.fills }

    /// Nothing asked for a mask any more, or the camera restarted: forget it, so the next ask starts from "no screen".
    func reset() {
        let was = watch.isFound
        watch.reset(); coverage.reset(); wasPlain = false; measureGate.reset(); guardGate.reset(); costMeter.reset()
        guardRefiner.reset(); keyRefiner.reset(); clothes = nil
        if was { log("\(label): green screen forgotten (nothing uses the mask now).") }
    }

    /// Nothing uses the mask for now (a scene without a cutout). The screen is remembered, so the next cutout is keyed from
    /// its first frame instead of after ~3 s of person finding; if the screen has gone, `observe` finds out as usual.
    func pause() {
        watch.pause(); measureGate.reset(); guardGate.reset(); costMeter.reset()
        guardRefiner.reset(); keyRefiner.reset(); clothes = nil
    }

    // MARK: Person finding as a guard (R67.3)

    /// Whether person finding should run on this frame: every frame without a screen, about 5 a second with one that leaves
    /// some of the room showing, never with one that fills the picture (R67.9).
    func personFindingDue(now: TimeInterval = CFAbsoluteTimeGetCurrent()) -> Bool {
        guard !isPlain else { return false }
        return guardGate.due(now: now, interval: GreenScreenRules.personFindingInterval(keying: isKeying))
    }

    /// Vision's mask cleaned down to the main person (in place). Used as the guard while keying.
    func cleanedGuard(_ found: CVPixelBuffer?) -> CVPixelBuffer? { guardRefiner.keepMainPerson(found) }

    // MARK: Looking (R67.1)

    /// About once a second: measure the background of `frame` (outside `personMask`, else the border band) and let the
    /// hysteresis decide. Logs a line each way. Returns true when the answer changed.
    @discardableResult
    func observe(_ frame: CVPixelBuffer, personMask: CVPixelBuffer?, now: TimeInterval = CFAbsoluteTimeGetCurrent()) -> Bool {
        guard measureGate.due(now: now, interval: GreenScreenRules.measureInterval) else { return false }
        let w = GreenScreenRules.measureWidth, h = GreenScreenRules.measureHeight
        let source = CIImage(cvPixelBuffer: frame)
        let scale = CGFloat(h) / source.extent.height
        let small = source.applyingFilter("CILanczosScaleTransform", parameters: [
            kCIInputScaleKey: scale,
            kCIInputAspectRatioKey: (CGFloat(w) / source.extent.width) / scale,
        ]).cropped(to: CGRect(x: 0, y: 0, width: w, height: h))
        var bytes = [UInt8](repeating: 0, count: w * h * 4)
        GreenScreenKey.context.render(small, toBitmap: &bytes, rowBytes: w * 4,
                                      bounds: CGRect(x: 0, y: 0, width: w, height: h), format: .BGRA8,
                                      colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
        let person = personMask.flatMap(Self.plane(from:))
        let summary = GreenScreenRules.summarize(bgra: bytes, width: w, height: h, personMask: person)
        if watch.isFound {
            // Going plain takes a look round the person; staying plain only a look at the edges.
            let full = coverage.fills ? GreenScreenRules.fillsEdges(bgra: bytes, width: w, height: h)
                : person.map { GreenScreenRules.fillsAround(bgra: bytes, width: w, height: h, personMask: $0) } ?? false
            if coverage.ingest(full) {
                guardGate.reset()
                clothes = nil
                log(full ? "\(label): the green screen fills the picture; person finding is off."
                         : "\(label): the green screen no longer fills the picture; person finding helps again.")
            }
        }
        switch watch.ingest(summary, now: now) {
        case .found?:
            log("\(label): green screen found; cutting out with it.")
            guardGate.reset()
            return true
        case .lost?:
            log("\(label): green screen gone; finding the person instead.")
            keyRefiner.reset(); clothes = nil; coverage.reset(); wasPlain = false
            return true
        case nil:
            return false
        }
    }

    // MARK: Keying (R67.2)

    /// The key's mask united with the guard, tidied, and the picture with the spill pulled off the person. Nil when it cannot
    /// be made (the caller falls back to person finding for that frame). The cost is logged like R60.6.
    /// `guardIsNew`: `personGuard` was found on this very frame, not on an earlier one.
    func keyed(frame: CVPixelBuffer, personGuard: CVPixelBuffer?, guardIsNew: Bool) -> GreenScreenKeyed? {
        let began = CFAbsoluteTimeGetCurrent()
        defer {
            if let average = costMeter.add(CFAbsoluteTimeGetCurrent() - began) {
                log("\(label): the green screen key costs \(String(format: "%.1f", average)) ms a frame (average of \(SegmentationCostMeter.window)).")
            }
        }
        guard let keyFilter, let despillFilter else { return nil }
        let image = CIImage(cvPixelBuffer: frame)
        let extent = image.extent
        guard extent.width > 1, extent.height > 1 else { return nil }
        let mw = Self.maskWidth, mh = max(2, Int((CGFloat(mw) * extent.height / extent.width).rounded()))
        let rect = CGRect(x: 0, y: 0, width: mw, height: mh)

        // 1. The key's alpha at mask size.
        let scale = CGFloat(mh) / extent.height
        let small = image.applyingFilter("CILanczosScaleTransform", parameters: [
            kCIInputScaleKey: scale,
            kCIInputAspectRatioKey: (CGFloat(mw) / extent.width) / scale,
        ]).cropped(to: rect)
        keyFilter.setValue(small, forKey: kCIInputImageKey)
        guard let keyed = keyFilter.outputImage else { return nil }
        let alpha = keyed.applyingFilter("CIColorMatrix", parameters: [
            "inputRVector": CIVector(x: 0, y: 0, z: 0, w: 1), "inputGVector": CIVector(x: 0, y: 0, z: 0, w: 1),
            "inputBVector": CIVector(x: 0, y: 0, z: 0, w: 1), "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 0),
            "inputBiasVector": CIVector(x: 0, y: 0, z: 0, w: 1),
        ])
        var alphaBytes = [UInt8](repeating: 0, count: mw * mh)
        GreenScreenKey.context.render(alpha, toBitmap: &alphaBytes, rowBytes: mw, bounds: rect, format: .R8, colorSpace: nil)

        // 2. United with the guard. Bitmaps and mask buffers both store the top row first.
        // R67.9: a screen that fills the picture is keyed as it is. The frame after it stops waits for a guard the same way.
        let plain = isPlain || (wasPlain && personGuard == nil)
        wasPlain = plain
        let guardPlane = plain ? nil : personGuard.flatMap(Self.plane(from:))
        let keyPlane = GreenScreenRules.Plane(width: mw, height: mh, bytes: alphaBytes)
        if guardIsNew { clothes = guardPlane.map { GreenScreenRules.greenClothes(key: keyPlane, personGuard: $0) } }
        let combined = plain ? keyPlane : GreenScreenRules.combine(key: keyPlane, personGuard: guardPlane,
                                                clothes: clothes ?? GreenScreenRules.Plane(width: mw, height: mh))
        // No smoothing over time: the key is exact on every frame, and a blend with earlier masks trails behind a moving hand.
        guard let buffer = Self.buffer(from: combined),
              let mask = keyRefiner.keepMainPerson(buffer) else { return nil }

        // 3. The spill pulled off the person's edge: only a band just inside the mask (where the screen's light lands on hair,
        //    shoulders and ears), so green clothes keep their colour Outside the mask the picture is as the camera saw it.
        despillFilter.setValue(image, forKey: kCIInputImageKey)
        guard let despilled = despillFilter.outputImage else { return nil }
        let maskImage = CIImage(cvPixelBuffer: mask)
        let interior = maskImage.clampedToExtent()
            .applyingFilter("CIMorphologyMinimum", parameters: [kCIInputRadiusKey: Self.edgeBand])
            .cropped(to: maskImage.extent)
        // ...and only where the key itself saw the person, never where only the guard held green clothes.
        let seen = CIImage(bitmapData: Data(alphaBytes), bytesPerRow: mw, size: CGSize(width: mw, height: mh), format: .R8, colorSpace: nil)
        let band = maskImage.applyingFilter("CIDifferenceBlendMode", parameters: [kCIInputBackgroundImageKey: interior])
            .applyingFilter("CIMultiplyBlendMode", parameters: [kCIInputBackgroundImageKey: seen])
        let soft = band.transformed(by: CGAffineTransform(scaleX: extent.width / maskImage.extent.width,
                                                          y: extent.height / maskImage.extent.height))
        let blend = CIFilter.blendWithMask()
        blend.inputImage = despilled
        blend.backgroundImage = image
        blend.maskImage = soft
        guard let picture = blend.outputImage?.cropped(to: extent),
              let out = poolBuffer(size: extent.size) else { return nil }
        GreenScreenKey.context.render(picture, to: out)
        return GreenScreenKeyed(mask: mask, picture: out)
    }

    private func poolBuffer(size: CGSize) -> CVPixelBuffer? {
        if pool?.size != size {
            let attrs: [CFString: Any] = [
                kCVPixelBufferPixelFormatTypeKey: kCVPixelFormatType_32BGRA,
                kCVPixelBufferWidthKey: Int(size.width), kCVPixelBufferHeightKey: Int(size.height),
                kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary, kCVPixelBufferMetalCompatibilityKey: true,
            ]
            var made: CVPixelBufferPool?
            CVPixelBufferPoolCreate(nil, [kCVPixelBufferPoolMinimumBufferCountKey: 4] as CFDictionary, attrs as CFDictionary, &made)
            pool = made.map { (size, $0) }
        }
        guard let pool else { return nil }
        var buffer: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(nil, pool.pool, &buffer)
        return buffer
    }

    // MARK: Pixel helpers

    /// A one-component mask buffer as a plane, rows as stored (top first for Vision).
    static func plane(from buffer: CVPixelBuffer) -> GreenScreenRules.Plane? {
        guard CVPixelBufferGetPixelFormatType(buffer) == kCVPixelFormatType_OneComponent8 else { return nil }
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(buffer)?.assumingMemoryBound(to: UInt8.self) else { return nil }
        let w = CVPixelBufferGetWidth(buffer), h = CVPixelBufferGetHeight(buffer), row = CVPixelBufferGetBytesPerRow(buffer)
        var plane = GreenScreenRules.Plane(width: w, height: h)
        for y in 0..<h { for x in 0..<w { plane.bytes[y * w + x] = base[y * row + x] } }
        return plane
    }

    private static func buffer(from plane: GreenScreenRules.Plane) -> CVPixelBuffer? {
        var made: CVPixelBuffer?
        CVPixelBufferCreate(nil, plane.width, plane.height, kCVPixelFormatType_OneComponent8,
                            [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &made)
        guard let made else { return nil }
        CVPixelBufferLockBaseAddress(made, [])
        defer { CVPixelBufferUnlockBaseAddress(made, []) }
        guard let base = CVPixelBufferGetBaseAddress(made)?.assumingMemoryBound(to: UInt8.self) else { return nil }
        let row = CVPixelBufferGetBytesPerRow(made)
        for y in 0..<plane.height {
            plane.bytes.withUnsafeBufferPointer { src in
                (base + y * row).update(from: src.baseAddress! + y * plane.width, count: plane.width)
            }
        }
        return made
    }
}
