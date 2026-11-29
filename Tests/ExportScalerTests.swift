import CoreMedia
import CoreVideo
import XCTest

/// Scaling a save to the size the Save sheet's "For" asked for (docs/specs/editor-redesign.md R53).
final class ExportScalerTests: XCTestCase {
    private func frame(width: Int, height: Int, format: OSType = kCVPixelFormatType_32BGRA) -> CVPixelBuffer {
        var buffer: CVPixelBuffer?
        CVPixelBufferCreate(nil, width, height, format,
                            [kCVPixelBufferIOSurfacePropertiesKey: [String: Any]()] as CFDictionary, &buffer)
        let pixels = buffer!
        CVPixelBufferLockBaseAddress(pixels, [])
        let base = CVPixelBufferGetBaseAddress(pixels)!.assumingMemoryBound(to: UInt8.self)
        let stride = CVPixelBufferGetBytesPerRow(pixels)
        for y in 0..<height {
            for x in 0..<width {
                let p = base + y * stride + x * 4
                p[0] = 0; p[1] = 0; p[2] = 255; p[3] = 255   // BGRA: solid red
            }
        }
        CVPixelBufferUnlockBaseAddress(pixels, [])
        return pixels
    }

    // Spec: editor-redesign R53
    func testAFrameComesOutAtTheAskedSizeWithItsColour() throws {
        let scaler = try XCTUnwrap(FrameScaler(width: 160, height: 90))
        let out = try XCTUnwrap(scaler.scaled(frame(width: 320, height: 180)))
        XCTAssertEqual(CVPixelBufferGetWidth(out), 160)
        XCTAssertEqual(CVPixelBufferGetHeight(out), 90)
        CVPixelBufferLockBaseAddress(out, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(out, .readOnly) }
        let base = CVPixelBufferGetBaseAddress(out)!.assumingMemoryBound(to: UInt8.self)
        let p = base + 45 * CVPixelBufferGetBytesPerRow(out) + 80 * 4
        XCTAssertGreaterThan(Int(p[2]), 240, "still red")
        XCTAssertLessThan(Int(p[0]), 20)
    }

    // Spec: editor-redesign R53
    func testASampleKeepsItsTime() throws {
        let scaler = try XCTUnwrap(FrameScaler(width: 160, height: 90))
        let image = frame(width: 320, height: 180)
        var description: CMVideoFormatDescription?
        CMVideoFormatDescriptionCreateForImageBuffer(allocator: nil, imageBuffer: image, formatDescriptionOut: &description)
        var timing = CMSampleTimingInfo(duration: CMTime(value: 1, timescale: 30),
                                        presentationTimeStamp: CMTime(value: 90, timescale: 30),
                                        decodeTimeStamp: .invalid)
        var sample: CMSampleBuffer?
        CMSampleBufferCreateReadyWithImageBuffer(allocator: nil, imageBuffer: image, formatDescription: description!,
                                                 sampleTiming: &timing, sampleBufferOut: &sample)
        let out = try XCTUnwrap(scaler.scaled(try XCTUnwrap(sample)))
        XCTAssertEqual(CMSampleBufferGetPresentationTimeStamp(out), CMTime(value: 90, timescale: 30))
        XCTAssertEqual(CVPixelBufferGetWidth(try XCTUnwrap(CMSampleBufferGetImageBuffer(out))), 160)
    }

    // Spec: editor-redesign R53
    func testNothingToScaleToIsRefused() {
        XCTAssertNil(FrameScaler(width: 0, height: 90))
    }
}
