import AppKit
import XCTest

/// The words of the tester's menu bar item (CR35), where a click counts as being on it, and its pictures.
final class HelperIndicatorTests: XCTestCase {
    private func line(_ recording: Bool, _ streams: [String], unrecorded: [String] = []) -> String {
        IndicatorRules.line(TesterIndicator(recording: recording, streams: streams, unrecorded: unrecorded))
    }

    func testTheWords() {
        XCTAssertEqual(IndicatorRules.title(TesterIndicator(recording: true)), "Recording")
        XCTAssertEqual(IndicatorRules.title(TesterIndicator(recording: false)), "Watched")
        XCTAssertEqual(line(true, ["screen", "camera", "mic"]), "Your screen, camera and microphone are being recorded")
        XCTAssertEqual(line(true, ["screen"]), "Your screen is being recorded")
        XCTAssertEqual(line(false, ["screen", "camera", "mic", "sound"]), "Someone running this test can see your screen, camera, microphone and computer sound")
        XCTAssertEqual(line(true, ["screen", "camera", "mic"], unrecorded: ["camera"]), "Your screen and microphone are being recorded, and someone running this test can see your camera")
        XCTAssertEqual(line(true, ["camera"], unrecorded: ["camera"]), "Someone running this test can see your camera")
        XCTAssertEqual(line(true, []), "A test session is on")
        XCTAssertEqual(line(false, []), "A test session is on")
        XCTAssertEqual(IndicatorRules.accessibilityLabel(TesterIndicator(recording: false)), "Watched. A test session is on")
        XCTAssertNil(IndicatorRules.indicator(.none, streams: ["screen"], unrecorded: []))
    }

    func testAClickOnTheItemOnEitherDisplay() {
        let screens = [CGRect(x: 0, y: 0, width: 1440, height: 900), CGRect(x: 1440, y: 0, width: 1920, height: 1080)]
        let item = CGRect(x: 1200, y: 0, width: 90, height: 24)
        func on(_ x: Double, _ y: Double) -> Bool { IndicatorRules.isOnItem(CGPoint(x: x, y: y), item: item, screens: screens) }
        XCTAssertTrue(on(1210, 12))
        XCTAssertTrue(on(1440 + 1920 - 230, 12), "the same place from the right on the other menu bar")
        XCTAssertFalse(on(1210, 40))
        XCTAssertFalse(on(1100, 12))
        XCTAssertFalse(on(1440 + 1200, 12))
    }

    func testTheMessageIsReadWithAndWithoutItsLists() throws {
        XCTAssertEqual(try HelperJSON.decode(ToHelper.self, from: #"{"type":"indicator","state":"none"}"#), .indicator(state: .none, streams: [], unrecorded: []))
        XCTAssertEqual(try HelperJSON.decode(ToHelper.self, from: #"{"type":"indicator","state":"recording","streams":["screen"]}"#),
                       .indicator(state: .recording, streams: ["screen"], unrecorded: []))
    }

    @MainActor
    func testThePicturesDraw() throws {
        _ = NSApplication.shared
        for shot in IndicatorRender.shots {
            for dark in [false, true] { XCTAssertNotNil(IndicatorRender.png(shot.indicator, dark: dark), shot.name) }
        }
    }
}
