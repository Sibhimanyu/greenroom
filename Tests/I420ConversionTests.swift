import XCTest
import CoreVideo

final class I420ConversionTests: XCTestCase {
    private func planar(width: Int, height: Int, y: UInt8, cb: UInt8, cr: UInt8) -> CVPixelBuffer {
        var made: CVPixelBuffer?
        CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_420YpCbCr8Planar, nil, &made)
        let buffer = made!
        CVPixelBufferLockBaseAddress(buffer, [])
        for (i, value) in [y, cb, cr].enumerated() {
            let base = CVPixelBufferGetBaseAddressOfPlane(buffer, i)!
            memset(base, Int32(value), CVPixelBufferGetBytesPerRowOfPlane(buffer, i) * CVPixelBufferGetHeightOfPlane(buffer, i))
        }
        CVPixelBufferUnlockBaseAddress(buffer, [])
        return buffer
    }

    private func pixel(_ buffer: CVPixelBuffer) -> [UInt8] {
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        let p = CVPixelBufferGetBaseAddress(buffer)!.assumingMemoryBound(to: UInt8.self)
        return [p[0], p[1], p[2], p[3]]
    }

    func testNeutralGreyConvertsToOpaqueBGRA() {
        // Spec: studio-recording R12.1 (Zoom frames are planar I420; Core Image cannot read them)
        let out = I420Conversion.bgra(from: planar(width: 64, height: 36, y: 126, cb: 128, cr: 128))
        XCTAssertNotNil(out)
        XCTAssertEqual(CVPixelBufferGetPixelFormatType(out!), kCVPixelFormatType_32BGRA)
        let px = pixel(out!)
        // Video range: (126 - 16) * 255 / 219 is about 128.
        for channel in px[0...2] { XCTAssertEqual(Int(channel), 128, accuracy: 3) }
        XCTAssertEqual(px[3], 255)
    }

    func testOddSizeConverts() {
        let out = I420Conversion.bgra(from: planar(width: 33, height: 19, y: 16, cb: 128, cr: 128))
        XCTAssertNotNil(out)
        XCTAssertEqual(CVPixelBufferGetWidth(out!), 33)
        XCTAssertEqual(Int(pixel(out!)[0]), 0, accuracy: 2)
    }

    func testOtherFormatsAreRefused() {
        var made: CVPixelBuffer?
        CVPixelBufferCreate(nil, 16, 16, kCVPixelFormatType_32BGRA, nil, &made)
        XCTAssertNil(I420Conversion.bgra(from: made!))
    }
}
