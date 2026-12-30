import AVFoundation
import XCTest

/// A clip has the moment its key was pressed in it.
final class ClipRingMomentTests: XCTestCase {
    private func ring(_ pieces: Int) -> ClipRing {
        let ring = ClipRing(window: 300, segmentInterval: 1)
        add(ring, .initialization)
        (0..<pieces).forEach { _ in add(ring, .separable) }
        return ring
    }
    private func add(_ ring: ClipRing, _ kind: AVAssetSegmentType) {
        let writer = AVAssetWriter(contentType: .mpeg4Movie)
        ring.assetWriter(writer, didOutputSegmentData: Data([1]), segmentType: kind, segmentReport: nil)
    }

    func testItWaitsForThePieceBeingWrittenAndNoLonger() async {
        let ring = ring(10)
        Task { [ring] in for _ in 0..<2 { try? await Task.sleep(for: .milliseconds(150)); self.add(ring, .separable) } }
        let began = Date()
        let held = await ring.newestWithThisMoment(60)
        XCTAssertEqual(held.seconds, 12)
        XCTAssertLessThan(Date().timeIntervalSince(began), 1)
    }

    func testNothingMoreComing() async {
        let held = await ring(10).newestWithThisMoment(5, patience: 0.2)
        XCTAssertEqual(held.seconds, 5)
    }

    func testTheRoomEndingMeanwhileDoesNotTakeTheClip() async {
        let ring = ring(10)
        Task { try? await Task.sleep(for: .milliseconds(60)); ring.reset() }
        let held = await ring.newestWithThisMoment(5, patience: 0.3)
        XCTAssertEqual(held.seconds, 5)
        XCTAssertNotNil(held.head)
    }
}
