import XCTest

// Spec: stage-mode S8: `.presentation` is never saved; the earlier choice is, so an older build keeps it.
final class ShareTargetPresentationTests: XCTestCase {
    private func roundTrip(_ t: ShareTarget) throws -> ShareTarget {
        try JSONDecoder().decode(ShareTarget.self, from: JSONEncoder().encode(t))
    }

    func testPresentationIsSavedAsTheKindBeforeIt() throws {
        var t = ShareTarget(); t.kind = .window; t.appBundleID = "com.apple.Keynote"; t.windowTitle = "Deck"
        let applied = try XCTUnwrap(SharePopoutRules.applying(.presentation, to: t))
        XCTAssertEqual(applied.kind, .presentation, "in memory it is the Presentation")
        let saved = try roundTrip(applied)
        XCTAssertEqual(saved.kind, .window, "on disk it is what the person had before")
        XCTAssertEqual(saved.appBundleID, "com.apple.Keynote")
        XCTAssertEqual(saved.windowTitle, "Deck")
        let raw = String(decoding: try JSONEncoder().encode(applied), as: UTF8.self)
        XCTAssertFalse(raw.contains("presentation"), raw)
    }

    func testWithNothingBeforeItIsSavedAsTheWholeScreen() throws {
        var t = ShareTarget(); t.kind = .presentation
        XCTAssertEqual(try roundTrip(t).kind, .display)
    }

    func testShareOffRememberingPresentationIsNotSavedEither() throws {
        var t = ShareTarget(); t.kind = .whiteboard
        t = try XCTUnwrap(SharePopoutRules.applying(.presentation, to: t))
        t = SharePopoutRules.settingShared(false, in: t)
        XCTAssertEqual(t.kindBeforeOff, .presentation)
        let saved = try roundTrip(t)
        XCTAssertEqual(saved.kind, .nothing)
        XCTAssertEqual(saved.kindBeforeOff, .whiteboard)
    }

    func testOtherKindsRoundTripUnchanged() throws {
        var t = ShareTarget(); t.kind = .whiteboard; t.followsSlideShow = false
        let back = try roundTrip(t)
        XCTAssertEqual(back.kind, .whiteboard)
        XCTAssertFalse(back.followsSlideShow)
    }
}
