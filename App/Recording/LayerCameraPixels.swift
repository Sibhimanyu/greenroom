//
//  LayerCameraPixels.swift
//  Greenroom
//
//  Makes one camera-layer picture (docs/specs/recording-layers.md R5): the raw camera pixels copied into
//  our own buffer, the mask written into the alpha channel (straight alpha, so the colour under a
//  transparent pixel is kept), or the whole picture transparent, or fully opaque. A frame of another
//  size than the file is centred at its own size with alpha 0 around it (R5.3). Runs on the camera
//  layer's own queue, never the render queue.
//
//  Core Video, Accelerate and Foundation only, so the harness compiles it with the writers.
//

import Accelerate
import CoreVideo
import Foundation

enum LayerCameraPixels {
    /// Reusable memory for the mask scaled to the camera's size.
    struct Scratch {
        var plane: [UInt8] = []
    }

    /// Where a source of `source` size lands in a file of `file` size: centred, never scaled, cropped if larger.
    struct Placement: Equatable {
        var width: Int
        var height: Int
        var sourceX: Int
        var sourceY: Int
        var destX: Int
        var destY: Int
    }

    static func placement(source: (width: Int, height: Int), file: (width: Int, height: Int)) -> Placement {
        let w = min(source.width, file.width), h = min(source.height, file.height)
        return Placement(width: w, height: h,
                         sourceX: (source.width - w) / 2, sourceY: (source.height - h) / 2,
                         destX: (file.width - w) / 2, destY: (file.height - h) / 2)
    }

    /// Marks a buffer as straight alpha, which the encoder checks (`kVTCompressionPropertyKey_AlphaChannelMode`).
    static func markStraight(_ buffer: CVPixelBuffer) {
        CVBufferSetAttachment(buffer, kCVImageBufferAlphaChannelModeKey, kCVImageBufferAlphaChannelMode_StraightAlpha,
                              .shouldPropagate)
    }

    /// Everything zero: transparent, and no camera pixel anywhere (R6.1).
    static func clear(_ buffer: CVPixelBuffer) {
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        if let base = CVPixelBufferGetBaseAddress(buffer) {
            memset(base, 0, CVPixelBufferGetBytesPerRow(buffer) * CVPixelBufferGetHeight(buffer))
        }
        markStraight(buffer)
    }

    /// Copies `raw` into `dest` and sets the alpha channel: the mask (scaled to the camera's size), or 255.
    /// `useMask` false (or no mask) writes 255. One pass: each pixel is read and written once.
    static func fill(_ dest: CVPixelBuffer, from raw: CVPixelBuffer, mask: CVPixelBuffer?, scratch: inout Scratch) {
        let srcW = CVPixelBufferGetWidth(raw), srcH = CVPixelBufferGetHeight(raw)
        let dstW = CVPixelBufferGetWidth(dest), dstH = CVPixelBufferGetHeight(dest)
        let place = placement(source: (srcW, srcH), file: (dstW, dstH))
        let sameSize = srcW == dstW && srcH == dstH

        CVPixelBufferLockBaseAddress(raw, .readOnly)
        CVPixelBufferLockBaseAddress(dest, [])
        defer {
            CVPixelBufferUnlockBaseAddress(dest, [])
            CVPixelBufferUnlockBaseAddress(raw, .readOnly)
            markStraight(dest)
        }
        guard let src = CVPixelBufferGetBaseAddress(raw), let dst = CVPixelBufferGetBaseAddress(dest) else { return }
        let srcRow = CVPixelBufferGetBytesPerRow(raw), dstRow = CVPixelBufferGetBytesPerRow(dest)
        if !sameSize { memset(dst, 0, dstRow * dstH) }
        guard place.width > 0, place.height > 0 else { return }

        // The picture's part of `raw` and of `dest`, as vImage views.
        var source = vImage_Buffer(data: src + place.sourceY * srcRow + place.sourceX * 4,
                                   height: vImagePixelCount(place.height), width: vImagePixelCount(place.width),
                                   rowBytes: srcRow)
        var region = vImage_Buffer(data: dst + place.destY * dstRow + place.destX * 4,
                                   height: vImagePixelCount(place.height), width: vImagePixelCount(place.width),
                                   rowBytes: dstRow)
        if let mask, scaledMask(mask, toWidth: srcW, height: srcH, scratch: &scratch) {
            scratch.plane.withUnsafeMutableBytes { plane in
                var alpha = vImage_Buffer(data: plane.baseAddress! + place.sourceY * srcW + place.sourceX,
                                          height: vImagePixelCount(place.height), width: vImagePixelCount(place.width),
                                          rowBytes: srcW)
                // BGRA in memory: the alpha is the fourth channel, bit 0.
                _ = vImageOverwriteChannels_ARGB8888(&alpha, &source, &region, 0x1, vImage_Flags(kvImageNoFlags))
            }
        } else {
            _ = vImageOverwriteChannelsWithScalar_ARGB8888(255, &source, &region, 0x1, vImage_Flags(kvImageNoFlags))
        }
    }

    /// The mask (one component, 8 bits) scaled to `width` x `height` into `scratch.plane`. False when it cannot be read.
    static func scaledMask(_ mask: CVPixelBuffer, toWidth width: Int, height: Int, scratch: inout Scratch) -> Bool {
        guard CVPixelBufferGetPixelFormatType(mask) == kCVPixelFormatType_OneComponent8 else { return false }
        if scratch.plane.count != width * height { scratch.plane = [UInt8](repeating: 0, count: width * height) }
        CVPixelBufferLockBaseAddress(mask, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(mask, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(mask) else { return false }
        var source = vImage_Buffer(data: UnsafeMutableRawPointer(mutating: base),
                                   height: vImagePixelCount(CVPixelBufferGetHeight(mask)),
                                   width: vImagePixelCount(CVPixelBufferGetWidth(mask)),
                                   rowBytes: CVPixelBufferGetBytesPerRow(mask))
        var ok = false
        scratch.plane.withUnsafeMutableBytes { plane in
            var target = vImage_Buffer(data: plane.baseAddress!, height: vImagePixelCount(height),
                                       width: vImagePixelCount(width), rowBytes: width)
            ok = vImageScale_Planar8(&source, &target, nil, vImage_Flags(kvImageNoFlags)) == kvImageNoError
        }
        return ok
    }

    /// The fallback's mask picture (R5.2): the mask in the luma, as grey BGRA. `nil` mask with `opaque` is white,
    /// anything else without a mask is black.
    static func fillMaskPicture(_ dest: CVPixelBuffer, sourceSize: (width: Int, height: Int), mask: CVPixelBuffer?,
                                opaque: Bool, scratch: inout Scratch) {
        let dstW = CVPixelBufferGetWidth(dest), dstH = CVPixelBufferGetHeight(dest)
        let place = placement(source: sourceSize, file: (dstW, dstH))
        CVPixelBufferLockBaseAddress(dest, [])
        defer { CVPixelBufferUnlockBaseAddress(dest, []) }
        guard let dst = CVPixelBufferGetBaseAddress(dest) else { return }
        let dstRow = CVPixelBufferGetBytesPerRow(dest)
        memset(dst, 0, dstRow * dstH)
        for y in 0..<dstH {
            let row = (dst + y * dstRow).assumingMemoryBound(to: UInt32.self)
            for x in 0..<dstW { row[x] = 0xFF00_0000 }
        }
        guard place.width > 0, place.height > 0 else { return }
        let haveMask = mask != nil && scaledMask(mask!, toWidth: sourceSize.width, height: sourceSize.height, scratch: &scratch)
        for y in 0..<place.height {
            let row = (dst + (place.destY + y) * dstRow).assumingMemoryBound(to: UInt32.self)
            for x in 0..<place.width {
                let v: UInt32
                if haveMask { v = UInt32(scratch.plane[(place.sourceY + y) * sourceSize.width + place.sourceX + x]) }
                else { v = opaque ? 255 : 0 }
                row[place.destX + x] = 0xFF00_0000 | v << 16 | v << 8 | v
            }
        }
    }
}
