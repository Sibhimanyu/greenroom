import XCTest
@testable import GreenroomTests

final class VideoSizeMemoryTests: XCTestCase {
    typealias S = VideoSizeMemory.Size
    let hd = VideoSizeMemory.Offer(sizes: [S(width: 1920, height: 1080, fps: 25)], suggested: S(width: 1920, height: 1080, fps: 25))
    let low = VideoSizeMemory.Offer(sizes: [S(width: 320, height: 180, fps: 25), S(width: 640, height: 480, fps: 25)],
                                    suggested: S(width: 640, height: 480, fps: 25))

    // Spec: meeting-video-size R1
    func testTheFirstMeetingTakesZoomsSetupOffer() {
        let r = VideoSizeMemory.startingOffer(setup: hd, remembered: nil)
        XCTAssertEqual(r.offer, hd)
        XCTAssertFalse(r.fromMemory)
    }

    // Spec: meeting-video-size R1
    func testALowerLimitFromAnEarlierMeetingStandsAtSetup() {
        let r = VideoSizeMemory.startingOffer(setup: hd, remembered: low)
        XCTAssertEqual(r.offer, low)
        XCTAssertTrue(r.fromMemory)
    }

    // Spec: meeting-video-size R1
    func testASmallerSetupOfferIsKept() {
        let r = VideoSizeMemory.startingOffer(setup: low, remembered: hd)
        XCTAssertEqual(r.offer, low)
        XCTAssertFalse(r.fromMemory)
    }
}
