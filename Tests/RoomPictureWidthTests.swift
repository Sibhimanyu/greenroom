import XCTest

final class RoomPictureWidthTests: XCTestCase {
    func testABigPictureIsMadeAsSharpAsTheProgram() {
        // The room window on a laptop: 940 points across, two pixels a point.
        let drawn = RoomPictureWidth.drawn(in: CGSize(width: 1000, height: 530), scale: 2)
        XCTAssertEqual(drawn, 1884, accuracy: 1)
        XCTAssertEqual(RoomPictureWidth.made(drawn: drawn), 1920)
        XCTAssertEqual(RoomPictureWidth.made(drawn: 5000), 1920)
    }

    func testASmallPictureCostsLittle() {
        XCTAssertEqual(RoomPictureWidth.made(drawn: 400), 960)
        XCTAssertEqual(RoomPictureWidth.made(drawn: 0), 960)
    }

    func testItIsNeverMadeSmallerThanDrawnUpToTheProgram() {
        for pixels in stride(from: CGFloat(1), through: 1920, by: 7) {
            XCTAssertGreaterThanOrEqual(RoomPictureWidth.made(drawn: pixels), pixels)
        }
    }

    func testAScreenWithNoScaleYetCountsAsOne() {
        XCTAssertEqual(RoomPictureWidth.drawn(in: CGSize(width: 1600, height: 900), scale: 0), 1600)
    }
}
