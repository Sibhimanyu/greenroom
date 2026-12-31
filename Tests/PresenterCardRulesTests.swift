import XCTest

// Spec: docs/specs/stage-mode.md S10.27 (the Presenter card's facts).
final class PresenterCardRulesTests: XCTestCase {
    private func quality(path: PresenterVideoPath?, warning: String? = nil) -> StageConsoleRules.VideoQuality {
        StageConsoleRules.VideoQuality(subtitle: "x", warning: warning, width: 640, height: 412, fps: 18.6, kbps: 300, path: path)
    }

    func testThePicturesWordsComeFromTheNumbers() {
        let f = PresenterCardRules.facts(quality(path: .data), verdict: .great, sharp: false, connectionLine: "Connection: great")
        XCTAssertEqual(f.picture, "640 \u{00D7} 412")
        XCTAssertEqual(f.speed, "19 fps")
        XCTAssertEqual(f.connection, .steady)
        XCTAssertFalse(f.sharp)
        XCTAssertTrue(f.connectionHelp.contains("300 kbps"), "the technical detail is in the tooltip")
    }

    func testConnectionIsSteadyAdaptingOrWeak() {
        XCTAssertEqual(PresenterCardRules.connection(path: .data, verdict: .great), .steady)
        XCTAssertEqual(PresenterCardRules.connection(path: .data, verdict: .ok), .steady)
        XCTAssertEqual(PresenterCardRules.connection(path: .data, verdict: nil), .steady)
        XCTAssertEqual(PresenterCardRules.connection(path: .track, verdict: .great), .adapting)
        XCTAssertEqual(PresenterCardRules.connection(path: .data, verdict: .weak), .weak)
        XCTAssertEqual(PresenterCardRules.connection(path: .track, verdict: .weak), .weak, "weak wins over the road")
        XCTAssertEqual(PresenterCardRules.Word.steady.rawValue, "Steady")
    }

    func testSharpIsAFlagNotAFourthFact() {
        let f = PresenterCardRules.facts(quality(path: .data), verdict: nil, sharp: true, connectionLine: nil)
        XCTAssertTrue(f.sharp)
        XCTAssertEqual(PresenterCardRules.line(f), "Picture 640 \u{00D7} 412 \u{00B7} Speed 19 fps \u{00B7} Connection Steady")
    }

    func testOnlyAStreamingPictureHasFacts() {
        XCTAssertTrue(PresenterCardRules.showsFacts(.streaming))
        for phase in [PresentationRules.Phase.waiting, .connected, .reconnecting, .stopped, .disconnected, .slides(current: 2, count: 5)] {
            XCTAssertFalse(PresenterCardRules.showsFacts(phase), "\(phase)")
        }
    }

    func testTheRoomLineSaysWhenTheBigScreenLostTheSlides() {
        XCTAssertEqual(PresenterCardRules.roomStatus(lost: false), "Showing on the presenter\u{2019}s laptop")
        XCTAssertEqual(PresenterCardRules.roomStatus(lost: true), "The audience screen lost the slides")
    }
}
