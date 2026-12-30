import CoreVideo
import XCTest

// Spec: studio-recording R95 (a narrower screen is letterboxed, never read past its rows)
final class I420ConverterLetterboxTests: XCTestCase {
    /// White BGRA source, `w` x `h`, with padded rows like a real capture buffer.
    private func white(_ w: Int, _ h: Int, rowBytes: Int) -> UnsafeMutableRawPointer {
        let p = UnsafeMutableRawPointer.allocate(byteCount: rowBytes * h, alignment: 64)
        memset(p, 0, rowBytes * h)
        for row in 0..<h { memset(p + row * rowBytes, 255, w * 4) }
        return p
    }

    func testANarrowerScreenAtFullHeightGetsBlackBarsBothSides() {
        // The owner's case: a 1662x1080 screen into a 1920x1080 share; the picture fits at its own size.
        let (sw, sh, w, h) = (1662, 1080, 1920, 1080)
        let c = I420Converter(sourceWidth: sw, sourceHeight: sh, width: w, height: h)
        XCTAssertTrue(c.isLetterboxed)
        XCTAssertFalse(c.needsScale)
        let rowBytes = 6720   // padded wider than 1662 * 4, as capture buffers are
        let src = white(sw, sh, rowBytes: rowBytes)
        defer { src.deallocate() }
        guard let out = c.convert(src, rowBytes: rowBytes)?.assumingMemoryBound(to: UInt8.self) else { return XCTFail("no frame") }
        for row in [0, 540, 1079] {
            let line = out + row * w
            XCTAssertEqual(Int(line[0]), 16, accuracy: 2, "left bar is black (row \(row))")
            XCTAssertEqual(Int(line[w - 1]), 16, accuracy: 2, "right bar is black, not the next row's start (row \(row))")
            XCTAssertEqual(Int(line[w / 2]), 235, accuracy: 2, "the picture is in the middle (row \(row))")
        }
    }

    /// A still picture is converted once: the same number gives the same bytes, the next number the new picture.
    func testANumberedFrameIsConvertedOnce() {
        func picture(_ value: Int32) -> CVPixelBuffer {
            var made: CVPixelBuffer?
            CVPixelBufferCreate(nil, 128, 72, kCVPixelFormatType_32BGRA, nil, &made)
            CVPixelBufferLockBaseAddress(made!, [])
            memset(CVPixelBufferGetBaseAddress(made!)!, value, CVPixelBufferGetDataSize(made!))
            CVPixelBufferUnlockBaseAddress(made!, [])
            return made!
        }
        func bytes(_ c: I420Converter, _ p: UnsafeMutableRawPointer?) -> Data { Data(bytes: p!, count: c.byteCount) }
        let c = I420Converter(sourceWidth: 128, sourceHeight: 72, width: 64, height: 48)
        let fresh = I420Converter(sourceWidth: 128, sourceHeight: 72, width: 64, height: 48)
        let light = picture(200), dark = picture(30)
        let first = bytes(c, c.convert(light, sequence: 1))
        XCTAssertEqual(first, bytes(fresh, fresh.convert(light, sequence: 1)))
        XCTAssertEqual(first, bytes(c, c.convert(dark, sequence: 1)), "the number it holds: nothing is converted")
        XCTAssertEqual(bytes(c, c.convert(dark, sequence: 2)), bytes(fresh, fresh.convert(dark, sequence: 2)))
    }

    func testASameSizeScreenIsCopiedAsIs() {
        let c = I420Converter(sourceWidth: 64, sourceHeight: 36, width: 64, height: 36)
        XCTAssertFalse(c.isLetterboxed)
        let src = white(64, 36, rowBytes: 64 * 4)
        defer { src.deallocate() }
        let out = c.convert(src, rowBytes: 64 * 4)!.assumingMemoryBound(to: UInt8.self)
        XCTAssertEqual(Int(out[0]), 235, accuracy: 2)
        XCTAssertEqual(Int(out[63]), 235, accuracy: 2)
    }
}
