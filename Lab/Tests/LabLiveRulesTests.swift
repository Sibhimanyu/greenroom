import XCTest

final class LabLiveRulesTests: XCTestCase {
    func testWhatAClickOnADeviceDoes() {
        func why(_ link: WifiLink, live: Bool = false, count: Int = 0, updating: Bool = false) -> String? {
            LabLiveRules.openBlockReason(name: "Mac", link: link, alreadyLive: live, liveCount: count, updating: updating)
        }
        XCTAssertNil(why(.connected))
        XCTAssertNil(why(.ready))
        XCTAssertTrue(why(.notConnected)!.contains("not on the network"))
        XCTAssertTrue(why(.ready, updating: true)!.contains("updating"))
        XCTAssertNil(why(.ready, count: 3))
        XCTAssertEqual(why(.ready, count: 4), LabLiveRules.fullReason)
        XCTAssertNil(why(.notConnected, live: true, count: 4), "one already live can always be shown")
    }

    func testTheNextTesterIsTheLowestFreeNumber() {
        XCTAssertEqual(LabLiveRules.nextTesterLabel(used: []), "Tester 1")
        XCTAssertEqual(LabLiveRules.nextTesterLabel(used: ["Tester 2"]), "Tester 1")
        XCTAssertEqual(LabLiveRules.nextTesterLabel(used: ["Tester 1", "Ana"]), "Tester 2")
    }

    func testATileInARunningTakeStays() {
        XCTAssertNil(LabLiveRules.removeBlockReason(state: .idle, recorded: true))
        XCTAssertNil(LabLiveRules.removeBlockReason(state: .recording, recorded: false))
        XCTAssertNotNil(LabLiveRules.removeBlockReason(state: .recording, recorded: true))
        XCTAssertNotNil(LabLiveRules.removeBlockReason(state: .saving, recorded: true))
    }

    func testFullScreenPictureKeepsTheTesterShape() {
        let wide = LabFullScreenRules.pictureRect(aspect: 16.0 / 10, in: CGSize(width: 1920, height: 1080))
        XCTAssertEqual(wide.height, 1080, accuracy: 0.5)
        XCTAssertEqual(wide.width, 1728, accuracy: 0.5)
        XCTAssertEqual(wide.minX, 96, accuracy: 0.5, "black bars left and right")
        // Input maps through that rect: its centre and corners are the tester's.
        let centre = LabControlInputRules.unit(CGPoint(x: 960, y: 540), in: wide)!
        XCTAssertEqual(centre.x, 0.5, accuracy: 0.001); XCTAssertEqual(centre.y, 0.5, accuracy: 0.001)
        let corner = LabControlInputRules.unit(CGPoint(x: wide.maxX, y: wide.maxY), in: wide)!
        XCTAssertEqual(corner.x, 1, accuracy: 0.001); XCTAssertEqual(corner.y, 1, accuracy: 0.001)
    }

    func testTheTopBarAppearsAtTheEdgeAndStaysWhileUnderThePointer() {
        XCTAssertFalse(LabFullScreenRules.showsBar(pointerFromTop: 20, barShown: false))
        XCTAssertTrue(LabFullScreenRules.showsBar(pointerFromTop: 0, barShown: false))
        XCTAssertTrue(LabFullScreenRules.showsBar(pointerFromTop: 30, barShown: true))
        XCTAssertFalse(LabFullScreenRules.showsBar(pointerFromTop: 80, barShown: true))
    }

    func testOnlyControlCommandFIsKeptInFullScreen() {
        XCTAssertTrue(LabControlInputRules.isFullScreenChord(keyCode: 3, modifiers: ["control", "command"]))
        XCTAssertFalse(LabControlInputRules.isFullScreenChord(keyCode: 3, modifiers: ["command"]))
        XCTAssertFalse(LabControlInputRules.releases(keyCode: 53, modifiers: [], fullScreen: true), "Esc goes to the tester")
        XCTAssertTrue(LabControlInputRules.releases(keyCode: 53, modifiers: []))
        for c in ["q", "w", "m", "h"] {
            XCTAssertTrue(LabControlInputRules.staysOnHost(character: c, modifiers: ["command"], fullScreen: false))
            XCTAssertFalse(LabControlInputRules.staysOnHost(character: c, modifiers: ["command"], fullScreen: true))
        }
    }
}
