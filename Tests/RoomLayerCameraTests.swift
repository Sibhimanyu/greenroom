import Accelerate
import CoreVideo
import XCTest

/// Night 3: the camera layer's pixels are copied in one pass and are the same, byte for byte. Made-up pictures.
final class RoomLayerCameraTests: XCTestCase {
    private static func buffer(_ width: Int, _ height: Int, seed: Int = 0, alpha: UInt32 = 255,
                               format: OSType = kCVPixelFormatType_32BGRA) -> CVPixelBuffer {
        var made: CVPixelBuffer?
        CVPixelBufferCreate(nil, width, height, format,
                            [kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary] as CFDictionary, &made)
        let buffer = made!
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        let base = CVPixelBufferGetBaseAddress(buffer)!, row = CVPixelBufferGetBytesPerRow(buffer)
        for y in 0..<height {
            let line = base.advanced(by: y * row).assumingMemoryBound(to: UInt32.self)
            for x in 0..<width {
                line[x] = alpha << 24 | UInt32((x + seed * 40) / 3 & 0xFF) << 16 | UInt32(y / 2 & 0xFF) << 8
                    | UInt32(seed * 30 & 0xFF)
            }
        }
        return buffer
    }

    private static func mask(_ width: Int, _ height: Int) -> CVPixelBuffer {
        var made: CVPixelBuffer?
        CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_OneComponent8, nil, &made)
        let mask = made!
        CVPixelBufferLockBaseAddress(mask, [])
        defer { CVPixelBufferUnlockBaseAddress(mask, []) }
        let base = CVPixelBufferGetBaseAddress(mask)!.assumingMemoryBound(to: UInt8.self)
        for y in 0..<height {
            for x in 0..<width { base[y * CVPixelBufferGetBytesPerRow(mask) + x] = x < width / 2 ? 255 : 0 }
        }
        return mask
    }

    private static func bytes(_ buffer: CVPixelBuffer) -> [UInt8] {
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        let base = CVPixelBufferGetBaseAddress(buffer)!.assumingMemoryBound(to: UInt8.self)
        let row = CVPixelBufferGetBytesPerRow(buffer), width = CVPixelBufferGetWidth(buffer) * 4
        return (0..<CVPixelBufferGetHeight(buffer)).flatMap { Array(UnsafeBufferPointer(start: base + $0 * row, count: width)) }
    }

    /// What `fill` did before: the rows copied, then the alpha written over the copy.
    private func twoPasses(_ dest: CVPixelBuffer, from raw: CVPixelBuffer, mask: CVPixelBuffer?) {
        let srcW = CVPixelBufferGetWidth(raw), srcH = CVPixelBufferGetHeight(raw)
        let dstW = CVPixelBufferGetWidth(dest), dstH = CVPixelBufferGetHeight(dest)
        let place = LayerCameraPixels.placement(source: (srcW, srcH), file: (dstW, dstH))
        var scratch = LayerCameraPixels.Scratch()
        CVPixelBufferLockBaseAddress(raw, .readOnly)
        CVPixelBufferLockBaseAddress(dest, [])
        defer { CVPixelBufferUnlockBaseAddress(dest, []); CVPixelBufferUnlockBaseAddress(raw, .readOnly) }
        let src = CVPixelBufferGetBaseAddress(raw)!, dst = CVPixelBufferGetBaseAddress(dest)!
        let srcRow = CVPixelBufferGetBytesPerRow(raw), dstRow = CVPixelBufferGetBytesPerRow(dest)
        if srcW != dstW || srcH != dstH { memset(dst, 0, dstRow * dstH) }
        for y in 0..<place.height {
            memcpy(dst + (place.destY + y) * dstRow + place.destX * 4,
                   src + (place.sourceY + y) * srcRow + place.sourceX * 4, place.width * 4)
        }
        var region = vImage_Buffer(data: dst + place.destY * dstRow + place.destX * 4,
                                   height: vImagePixelCount(place.height), width: vImagePixelCount(place.width), rowBytes: dstRow)
        if let mask, LayerCameraPixels.scaledMask(mask, toWidth: srcW, height: srcH, scratch: &scratch) {
            scratch.plane.withUnsafeMutableBytes { plane in
                var alpha = vImage_Buffer(data: plane.baseAddress! + place.sourceY * srcW + place.sourceX,
                                          height: vImagePixelCount(place.height), width: vImagePixelCount(place.width), rowBytes: srcW)
                _ = vImageOverwriteChannels_ARGB8888(&alpha, &region, &region, 0x1, vImage_Flags(kvImageNoFlags))
            }
        } else {
            _ = vImageOverwriteChannelsWithScalar_ARGB8888(255, &region, &region, 0x1, vImage_Flags(kvImageNoFlags))
        }
    }

    func testTheCopyIsByteForByteWhatItWas() {
        var scratch = LayerCameraPixels.Scratch()
        for (w, h) in [(322, 182), (200, 100), (400, 300)] {
            for mask in [nil, Self.mask(64, 36)] as [CVPixelBuffer?] {
                let raw = Self.buffer(w, h, seed: 2, alpha: 40)
                let old = Self.buffer(322, 182, seed: 5), new = Self.buffer(322, 182, seed: 7)
                twoPasses(old, from: raw, mask: mask)
                LayerCameraPixels.fill(new, from: raw, mask: mask, scratch: &scratch)
                XCTAssertEqual(Self.bytes(new), Self.bytes(old), "\(w)x\(h) mask \(mask != nil)")
            }
        }
    }
}
