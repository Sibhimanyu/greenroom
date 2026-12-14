//
//  FrameBlackness.swift
//  Greenroom
//
//  R83.1: is a camera frame all black? A Continuity Camera (or any camera) that is open but not sending can hand over
//  pure black frames that are fresh by the clock. Reads a sparse grid of a BGRA frame (about 150 samples, no copy) and
//  asks `CameraPictureRules.looksBlack`. A format it cannot read counts as a picture.
//

import CoreVideo
import Foundation

enum FrameBlackness {
    static let columns = 16, rows = 9

    /// The brightest channel at each grid point of a 32BGRA frame; nil for another format.
    static func samples(_ buffer: CVPixelBuffer) -> [UInt8]? {
        guard CVPixelBufferGetPixelFormatType(buffer) == kCVPixelFormatType_32BGRA else { return nil }
        let width = CVPixelBufferGetWidth(buffer), height = CVPixelBufferGetHeight(buffer)
        guard width > 0, height > 0 else { return [] }
        guard CVPixelBufferLockBaseAddress(buffer, .readOnly) == kCVReturnSuccess else { return nil }
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(buffer) else { return nil }
        let stride = CVPixelBufferGetBytesPerRow(buffer)
        var out: [UInt8] = []
        out.reserveCapacity(columns * rows)
        for r in 0..<rows {
            let y = min(height - 1, (r * 2 + 1) * height / (rows * 2))
            let line = base.advanced(by: y * stride).assumingMemoryBound(to: UInt8.self)
            for c in 0..<columns {
                let x = min(width - 1, (c * 2 + 1) * width / (columns * 2))
                let p = line + x * 4
                out.append(max(p[0], p[1], p[2]))
            }
        }
        return out
    }

    /// True only for a readable frame whose samples are all black.
    static func isBlack(_ buffer: CVPixelBuffer) -> Bool {
        guard let samples = samples(buffer) else { return false }
        return CameraPictureRules.looksBlack(samples: samples)
    }
}
