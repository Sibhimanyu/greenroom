//
//  MatteGPU.swift
//  Greenroom
//
//  The pixel work of `PersonMatte`, in Metal (compiled once, on first use). One per camera, on that camera's frame queue.
//
//   1. `shrink`: a ~192x108 copy of the frame, for `ScreenModel` to read.
//   2. `matte`: Vision's coarse mask fitted to the picture's own edges (a colour guided filter at 480 wide, applied at
//      full size); steadied against flicker only where the picture did not move (person finding alone, never with a
//      screen); with a screen, the key against the screen's colour at each place, on this very frame, and the spill taken
//      out of the edge.
//
//  The mask it writes is read through `CameraEffects.softMask`, which pushes every value towards 0 or 1. So it is written
//  with that curve undone, and a soft edge of hair stays soft.
//

import CoreImage
import CoreVideo
import Foundation
import Metal
import MetalPerformanceShaders

final class MatteGPU {

    /// What a frame with a screen needs besides the picture.
    struct Screen {
        /// The screen's colour at each place, RGBA floats, `ScreenModel.gridWidth` x `gridHeight`.
        let colours: [Float]
        /// `ScreenModel.Flags`: r inside the screen's reach, g filled hole, b well inside the person.
        let flags: [UInt8]
        /// How far a pixel's chroma may sit from the screen's and still be screen.
        let tolerance: Float
        /// R67.9: 0 the key with the person, 1 the key alone over the whole frame; between, the fade from one to the other.
        var plain: Float = 0
    }

    private struct Shared {
        let device: MTLDevice
        let queue: MTLCommandQueue
        let pipelines: [String: MTLComputePipelineState]
        let curve: MTLBuffer
    }

    private static let shared: Shared? = makeShared()

    /// Compiles the kernels, so that the first frame does not wait for them.
    static func warmUp() { _ = shared }

    private let s: Shared
    private var cache: CVMetalTextureCache?
    private var size = (w: 0, h: 0)
    private var textures: [String: MTLTexture] = [:]
    private var maskPool: CVPixelBufferPool?, picturePool: CVPixelBufferPool?
    private var hasBefore = false

    init?() {
        guard let shared = Self.shared else { return nil }
        s = shared
        CVMetalTextureCacheCreate(nil, nil, s.device, nil, &cache)
        guard cache != nil else { return nil }
    }

    /// Forget the frame before (the camera restarted).
    func reset() { hasBefore = false }

    static let workWidth = 480
    /// The guided filter's window (in work pixels each way) and how strong an edge must be to be followed.
    static let guideRadius = 3, guideEpsilon: Float = 0.0001

    // MARK: The small copy

    /// The frame at `width` x `height`, BGRA, rows packed, the top row first.
    func shrink(_ frame: CVPixelBuffer, width: Int, height: Int) -> [UInt8]? {
        guard let source = texture(frame, .bgra8Unorm), let out = keep("shrink", .bgra8Unorm, width, height),
              let commands = s.queue.makeCommandBuffer() else { return nil }
        run("shrink", commands, [source, out], width: width, height: height)
        commands.commit()
        commands.waitUntilCompleted()
        guard commands.status == .completed else { return nil }
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        out.getBytes(&bytes, bytesPerRow: width * 4, from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0)
        return bytes
    }

    // MARK: The matte

    /// The mask (and, with a screen, the picture with the spill taken out; else `frame` itself). `found` is Vision's mask
    /// of this frame, nil when it has none: then nobody is found outside a screen.
    func matte(_ frame: CVPixelBuffer, found: CVPixelBuffer?, screen: Screen?) -> (mask: CVPixelBuffer, picture: CVPixelBuffer)? {
        let w = CVPixelBufferGetWidth(frame), h = CVPixelBufferGetHeight(frame)
        if size != (w, h) { size = (w, h); textures = [:]; maskPool = nil; picturePool = nil; hasBefore = false }
        let mw = Self.workWidth, mh = max(2, mw * h / max(1, w))
        guard let source = texture(frame, .bgra8Unorm),
              let mask = buffer(&maskPool, kCVPixelFormatType_OneComponent8, w, h), let maskOut = texture(mask, .r8Unorm),
              let commands = s.queue.makeCommandBuffer() else { return nil }

        // The key alone (R67.9) reads no person, so there is nothing to fit.
        let alone = (screen?.plain ?? 0) >= 1
        let fitted: MTLTexture
        var keepForNext: (rough: MTLTexture, before: MTLTexture, last: MTLTexture)?
        if alone {
            guard let none = empty() else { return nil }
            fitted = none
        } else {
            guard let coarse = found.flatMap({ texture($0, .r8Unorm) }) ?? empty(),
                  let guide = keep("guide", .rgba16Float, mw, mh), let rough = keep("rough", .rgba16Float, mw, mh),
                  let before = keep("before", .rgba16Float, mw, mh),
                  let m1 = keep("m1", .rgba32Float, mw, mh), let m2 = keep("m2", .rgba32Float, mw, mh), let m3 = keep("m3", .rgba32Float, mw, mh),
                  let b1 = keep("b1", .rgba32Float, mw, mh), let b2 = keep("b2", .rgba32Float, mw, mh), let b3 = keep("b3", .rgba32Float, mw, mh),
                  let ab = keep("ab", .rgba32Float, mw, mh), let abMean = keep("abMean", .rgba32Float, mw, mh),
                  let full = keep("fitted", .r8Unorm, w, h), let last = keep("last", .r8Unorm, w, h)
            else { return nil }
            fitted = full

            // Steadying mixes with the frame before only where nothing moved; with a screen there is none at all.
            var steady: Float = screen == nil && hasBefore ? 0.75 : 0
            run("prepare", commands, [source, coarse, before, guide, rough], width: mw, height: mh, bytes: &steady)
            run("moments", commands, [guide, rough, m1, m2, m3], width: mw, height: mh)
            let box = MPSImageBox(device: s.device, kernelWidth: Self.guideRadius * 2 + 1, kernelHeight: Self.guideRadius * 2 + 1)
            box.edgeMode = .clamp
            for (from, to) in [(m1, b1), (m2, b2), (m3, b3)] { box.encode(commandBuffer: commands, sourceTexture: from, destinationTexture: to) }
            var epsilon = Self.guideEpsilon
            run("solve", commands, [b1, b2, b3, ab], width: mw, height: mh, bytes: &epsilon)
            box.encode(commandBuffer: commands, sourceTexture: ab, destinationTexture: abMean)
            run("fit", commands, [source, abMean, rough, full, guide, last], width: w, height: h)
            keepForNext = (rough, before, last)
        }

        var picture = frame
        var keying = SIMD2<Float>(screen?.tolerance ?? 0, screen?.plain ?? 0)
        if let screen {
            guard let colours = keep("colours", .rgba32Float, ScreenModel.gridWidth, ScreenModel.gridHeight),
                  let flags = keep("flags", .rgba8Unorm, ScreenModel.width, ScreenModel.height(for: w, h)),
                  let alpha = keep("alpha", .r8Unorm, w, h),
                  let cleaned = buffer(&picturePool, kCVPixelFormatType_32BGRA, w, h), let cleanedOut = texture(cleaned, .bgra8Unorm)
            else { return nil }
            screen.colours.withUnsafeBytes {
                colours.replace(region: MTLRegionMake2D(0, 0, colours.width, colours.height), mipmapLevel: 0, withBytes: $0.baseAddress!, bytesPerRow: colours.width * 16)
            }
            screen.flags.withUnsafeBytes {
                flags.replace(region: MTLRegionMake2D(0, 0, flags.width, flags.height), mipmapLevel: 0, withBytes: $0.baseAddress!, bytesPerRow: flags.width * 4)
            }
            run("key", commands, [source, colours, flags, fitted, alpha], width: w, height: h, bytes: &keying)
            run("finish", commands, [source, colours, alpha, cleanedOut, maskOut], width: w, height: h, curve: true)
            CVBufferPropagateAttachments(frame, cleaned)
            picture = cleaned
        } else {
            run("write", commands, [fitted, maskOut], width: w, height: h, curve: true)
        }
        // This frame's rough mask and brightness, for the next one's steadying.
        if let next = keepForNext, let blit = commands.makeBlitCommandEncoder() {
            blit.copy(from: next.rough, to: next.before); blit.copy(from: fitted, to: next.last); blit.endEncoding()
        }
        commands.commit()
        commands.waitUntilCompleted()
        guard commands.status == .completed else { return nil }
        hasBefore = keepForNext != nil
        return (mask, picture)
    }

    // MARK: Plumbing

    private func run<T: BitwiseCopyable>(_ name: String, _ commands: MTLCommandBuffer, _ used: [MTLTexture], width: Int, height: Int, bytes: inout T) {
        encode(name, commands, used, width: width, height: height) { $0.setBytes(&bytes, length: MemoryLayout<T>.stride, index: 0) }
    }

    private func run(_ name: String, _ commands: MTLCommandBuffer, _ used: [MTLTexture], width: Int, height: Int, curve: Bool = false) {
        encode(name, commands, used, width: width, height: height) { if curve { $0.setBuffer(s.curve, offset: 0, index: 0) } }
    }

    private func encode(_ name: String, _ commands: MTLCommandBuffer, _ used: [MTLTexture], width: Int, height: Int,
                        _ set: (MTLComputeCommandEncoder) -> Void) {
        guard let pipeline = s.pipelines[name], let encoder = commands.makeComputeCommandEncoder() else { return }
        encoder.setComputePipelineState(pipeline)
        for (i, t) in used.enumerated() { encoder.setTexture(t, index: i) }
        set(encoder)
        let group = MTLSize(width: pipeline.threadExecutionWidth,
                            height: max(1, pipeline.maxTotalThreadsPerThreadgroup / pipeline.threadExecutionWidth), depth: 1)
        encoder.dispatchThreads(MTLSize(width: width, height: height, depth: 1), threadsPerThreadgroup: group)
        encoder.endEncoding()
    }

    private func keep(_ name: String, _ format: MTLPixelFormat, _ w: Int, _ h: Int) -> MTLTexture? {
        if let t = textures[name], t.width == w, t.height == h { return t }
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: format, width: w, height: h, mipmapped: false)
        d.usage = [.shaderRead, .shaderWrite]
        d.storageMode = .shared
        textures[name] = s.device.makeTexture(descriptor: d)
        return textures[name]
    }

    /// A black mask of one pixel: nobody found.
    private func empty() -> MTLTexture? {
        guard let t = keep("empty", .r8Unorm, 1, 1) else { return nil }
        var zero: UInt8 = 0
        t.replace(region: MTLRegionMake2D(0, 0, 1, 1), mipmapLevel: 0, withBytes: &zero, bytesPerRow: 1)
        return t
    }

    private func texture(_ buffer: CVPixelBuffer, _ format: MTLPixelFormat) -> MTLTexture? {
        guard let cache, CVPixelBufferGetIOSurface(buffer) != nil else { return upload(buffer, format) }
        var made: CVMetalTexture?
        CVMetalTextureCacheCreateTextureFromImage(nil, cache, buffer, nil, format,
                                                  CVPixelBufferGetWidth(buffer), CVPixelBufferGetHeight(buffer), 0, &made)
        return made.flatMap(CVMetalTextureGetTexture)
    }

    /// For a buffer Metal cannot share: a copy of its bytes.
    private func upload(_ buffer: CVPixelBuffer, _ format: MTLPixelFormat) -> MTLTexture? {
        let w = CVPixelBufferGetWidth(buffer), h = CVPixelBufferGetHeight(buffer)
        guard let t = keep("upload-\(format.rawValue)", format, w, h) else { return nil }
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(buffer) else { return nil }
        t.replace(region: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0, withBytes: base, bytesPerRow: CVPixelBufferGetBytesPerRow(buffer))
        return t
    }

    private func buffer(_ pool: inout CVPixelBufferPool?, _ format: OSType, _ w: Int, _ h: Int) -> CVPixelBuffer? {
        if pool == nil {
            let attrs: [CFString: Any] = [
                kCVPixelBufferPixelFormatTypeKey: format, kCVPixelBufferWidthKey: w, kCVPixelBufferHeightKey: h,
                kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary, kCVPixelBufferMetalCompatibilityKey: true,
            ]
            CVPixelBufferPoolCreate(nil, [kCVPixelBufferPoolMinimumBufferCountKey: 4] as CFDictionary, attrs as CFDictionary, &pool)
        }
        guard let pool else { return nil }
        var made: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(nil, pool, &made)
        return made
    }

    private static func makeShared() -> Shared? {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue() else { return nil }
        do {
            let library = try device.makeLibrary(source: MatteKernels.source, options: nil)
            var pipelines: [String: MTLComputePipelineState] = [:]
            for name in library.functionNames {
                guard let function = library.makeFunction(name: name) else { continue }
                pipelines[name] = try device.makeComputePipelineState(function: function)
            }
            var table = curveUndone()
            guard let curve = device.makeBuffer(bytes: &table, length: table.count * 4, options: .storageModeShared) else { return nil }
            return Shared(device: device, queue: queue, pipelines: pipelines, curve: curve)
        } catch {
            NSLog("Greenroom: the camera's Metal kernels did not compile: \(error)")
            return nil
        }
    }

    /// For each alpha (256 steps), the mask value `CameraEffects.softMask` turns into it. Read from the curve itself.
    private static func curveUndone() -> [Float] {
        let n = 1024
        let ramp = Data((0..<n).map { UInt8((Double($0) / Double(n - 1) * 255).rounded()) })
        let rect = CGRect(x: 0, y: 0, width: n, height: 1)
        let image = CIImage(bitmapData: ramp, bytesPerRow: n, size: rect.size, format: .R8, colorSpace: nil)
        var out = [UInt8](repeating: 0, count: n)
        CIContext().render(CameraEffects.softMask(image, for: rect), toBitmap: &out, rowBytes: n, bounds: rect, format: .R8, colorSpace: nil)
        var table = [Float](repeating: 0, count: 256)
        var at = 0
        for a in 1..<256 {
            while at < n - 1, Int(out[at]) < a { at += 1 }
            table[a] = Float(at) / Float(n - 1)
        }
        table[255] = 1
        return table
    }
}
