import CoreMedia
import CoreVideo
import XCTest

@MainActor final class RoomFrameConverterTests: XCTestCase {
    private func frame(_ id: UInt32, at: Int64) -> PeopleFrame {
        var buffer: CVPixelBuffer?
        CVPixelBufferCreate(nil, 16, 16, kCVPixelFormatType_420YpCbCr8Planar,
                            [kCVPixelBufferIOSurfacePropertiesKey: [:] as [CFString: Any]] as CFDictionary, &buffer)
        return PeopleFrame(userID: id, isShare: false, pixelBuffer: buffer!,
                           hostTime: CMTime(value: at, timescale: 1000), width: 16, height: 16)
    }

    func testOnlyTheShownAndTheNewAndNothingQueued() async {
        let converter = RoomFrameConverter<Int> { CVPixelBufferGetWidth($0) }
        let frames: [UInt32: PeopleFrame] = [1: frame(1, at: 1), 2: frame(2, at: 1)]
        let first = expectation(description: "made")
        var got: [UInt32: Int] = [:]
        XCTAssertTrue(converter.offer(frames, wanted: [1]) { got = $0; first.fulfill() })
        XCTAssertFalse(converter.offer([1: frame(1, at: 2)], wanted: [1]) { _ in XCTFail("queued") })
        await fulfillment(of: [first], timeout: 5)
        XCTAssertEqual(got, [1: 16])
        XCTAssertFalse(converter.offer(frames, wanted: [1]) { _ in }, "the same frame again")
        XCTAssertTrue(converter.offer([1: frame(1, at: 2)], wanted: [1]) { _ in })
    }

    func testAResetDropsWhatWasBeingMade() async {
        let converter = RoomFrameConverter<Int> { CVPixelBufferGetWidth($0) }
        converter.offer([1: frame(1, at: 1)], wanted: [1]) { _ in XCTFail("delivered after reset") }
        converter.reset()
        try? await Task.sleep(nanoseconds: 300_000_000)
    }
}
