import XCTest

final class LabClockTests: XCTestCase {
    func testNothingBeforeTheTakeBegins() {
        let c = LabTakeClock()
        XCTAssertNil(c.mapped(5)); XCTAssertNil(c.seconds(at: 5)); XCTAssertEqual(c.position(at: 5), 0)
    }

    func testTimeRunsFromTheStart() {
        let c = LabTakeClock(); c.begin(at: 100)
        XCTAssertNil(c.mapped(99))
        XCTAssertEqual(c.seconds(at: 103)!, 3, accuracy: 0.0001)
        XCTAssertEqual(c.ms(at: 101.5), 1500)
    }

    func testAPauseIsCutOutOfEveryTrack() {
        let c = LabTakeClock(); c.begin(at: 100)
        XCTAssertTrue(c.pause(at: 110))
        XCTAssertNil(c.mapped(115), "no frame is kept inside a pause")
        XCTAssertEqual(c.ms(at: 115), 10_000, "an event in a pause lands where it began")
        XCTAssertTrue(c.resume(at: 120))
        XCTAssertEqual(c.seconds(at: 125)!, 15, accuracy: 0.0001)
        XCTAssertEqual(c.mapped(125)!, 115, accuracy: 0.0001)
    }

    func testEndForgetsTheStart() {
        let c = LabTakeClock(); c.begin(at: 1); c.end()
        XCTAssertNil(c.start)
    }
}
