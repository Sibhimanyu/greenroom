//
//  LayerAlphaProbe.swift
//  Greenroom
//
//  Decides the camera layer's format once (docs/specs/recording-layers.md R5.2): can a hardware
//  HEVC-with-alpha session be made, and does a file written the way the camera layer writes it keep the
//  colour under a transparent pixel (straight alpha)? The second part writes a short test file through the
//  same `StageEncoder` and reads a frame back, so it proves the real path, not a property list.
//
//  Blocking: run it on a background queue. About a third of a second.
//

import AVFoundation
import CoreMedia
import CoreVideo
import Foundation
import VideoToolbox

enum LayerAlphaProbe {
    struct Result: Equatable {
        var hardware: Bool
        var straightKept: Bool
        var detail: String

        var format: LayerCameraFormat { LayerEncoderRules.cameraFormat(hardwareAlpha: hardware, straightAlphaKept: straightKept) }
    }

    private static let lock = NSLock()
    private static var cached: Result?

    /// The answer for this Mac, worked out the first time and kept (the hardware does not change under a take).
    static func result() -> Result {
        lock.lock()
        if let cached { lock.unlock(); return cached }
        lock.unlock()
        let made = run()
        lock.lock(); cached = made; lock.unlock()
        return made
    }

    static func run() -> Result {
        let hardware = canMakeHardwareSession()
        guard hardware else { return Result(hardware: false, straightKept: false, detail: "no hardware HEVC-with-alpha session") }
        let kept = straightAlphaIsKept()
        return Result(hardware: true, straightKept: kept,
                      detail: kept ? "hardware session, straight alpha kept" : "hardware session, but the colour under alpha 0 was lost")
    }

    /// A compression session that requires hardware, for HEVC with alpha.
    static func canMakeHardwareSession(width: Int32 = 1920, height: Int32 = 1080) -> Bool {
        var session: VTCompressionSession?
        let spec: [String: Any] = [kVTVideoEncoderSpecification_RequireHardwareAcceleratedVideoEncoder as String: true]
        let status = VTCompressionSessionCreate(allocator: nil, width: width, height: height,
                                                codecType: kCMVideoCodecType_HEVCWithAlpha,
                                                encoderSpecification: spec as CFDictionary, imageBufferAttributes: nil,
                                                compressedDataAllocator: nil, outputCallback: nil, refcon: nil,
                                                compressionSessionOut: &session)
        guard status == noErr, let session else { return false }
        defer { VTCompressionSessionInvalidate(session) }
        var value: CFTypeRef?
        let read = VTSessionCopyProperty(session, key: kVTCompressionPropertyKey_UsingHardwareAcceleratedVideoEncoder,
                                         allocator: nil, valueOut: &value)
        // Not readable before the first frame on some systems: creating it with "require" is the proof.
        return read != noErr || (value as? Bool) != false
    }

    /// Writes a few frames whose left half is a known colour at alpha 0, reads one back, and looks at that colour.
    static func straightAlphaIsKept() -> Bool {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("greenroom-alpha-probe-\(UUID().uuidString).mov")
        defer { try? FileManager.default.removeItem(at: url) }
        let size = CGSize(width: 1280, height: 720)
        guard let pool = StageBufferPool(size: size, minimumBuffers: 2),
              let encoder = try? StageEncoder(output: .file(url), size: size, frameRate: 30, withAudio: false,
                                              layer: LayerEncoderRules.camera) else { return false }
        for i in 0..<6 {
            guard let buffer = pool.make() else { return false }
            fillProbePicture(buffer)
            encoder.appendVideo(buffer, at: CMTime(value: Int64(i), timescale: 30))
        }
        let done = DispatchSemaphore(value: 0)
        Task.detached { await encoder.finish(timeout: 10); done.signal() }
        guard done.wait(timeout: .now() + 15) == .success, encoder.failure == nil else { return false }
        return decodedColourUnderAlphaZero(url) != nil
    }

    /// Left half: (R 200, G 100, B 50) at alpha 0. Right half: the same colour, opaque.
    private static func fillProbePicture(_ buffer: CVPixelBuffer) {
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        guard let base = CVPixelBufferGetBaseAddress(buffer) else { return }
        let w = CVPixelBufferGetWidth(buffer), h = CVPixelBufferGetHeight(buffer)
        let stride = CVPixelBufferGetBytesPerRow(buffer)
        for y in 0..<h {
            let row = (base + y * stride).assumingMemoryBound(to: UInt8.self)
            for x in 0..<w {
                row[x * 4] = 50; row[x * 4 + 1] = 100; row[x * 4 + 2] = 200
                row[x * 4 + 3] = x < w / 2 ? 0 : 255
            }
        }
        LayerCameraPixels.markStraight(buffer)
    }

    /// The (B, G, R, A) of a pixel in the alpha-0 half of a decoded frame, when its colour survived (within 12 of the
    /// original). Nil when it did not. Reads a frame with `AVAssetReader` as BGRA.
    static func decodedColourUnderAlphaZero(_ url: URL) -> (b: UInt8, g: UInt8, r: UInt8, a: UInt8)? {
        let asset = AVURLAsset(url: url)
        guard let track = asset.tracks(withMediaType: .video).first,
              let reader = try? AVAssetReader(asset: asset) else { return nil }
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
        reader.add(output)
        guard reader.startReading(), let sample = output.copyNextSampleBuffer(),
              let image = CMSampleBufferGetImageBuffer(sample) else { return nil }
        CVPixelBufferLockBaseAddress(image, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(image, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(image) else { return nil }
        let stride = CVPixelBufferGetBytesPerRow(image)
        let p = (base + (CVPixelBufferGetHeight(image) / 2) * stride + (CVPixelBufferGetWidth(image) / 4) * 4)
            .assumingMemoryBound(to: UInt8.self)
        let got = (b: p[0], g: p[1], r: p[2], a: p[3])
        func near(_ a: UInt8, _ b: UInt8) -> Bool { abs(Int(a) - Int(b)) <= 12 }
        return near(got.b, 50) && near(got.g, 100) && near(got.r, 200) ? got : nil
    }
}
