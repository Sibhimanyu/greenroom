//
//  RoomWindowPinTests.swift
//  A room's window share is that window and no other, frame by frame, against made-up window lists.
//

import XCTest

final class RoomWindowPinTests: XCTestCase {
    private func window(_ id: CGWindowID, _ title: String, app: String = "slides") -> ShareTarget.Window {
        ShareTarget.Window(id: id, bundleID: app, appName: app, title: title)
    }

    private func chosen(_ pin: CGWindowID) -> ShareTarget {
        var target = ShareTarget()
        target.kind = .window
        target.appBundleID = "slides"
        target.windowTitle = "Lesson"
        return target.pinned(to: pin)
    }

    func testTheChosenNumberDecidesBetweenTwoOfOneTitle() {
        let list = [window(7, "Lesson"), window(9, "Lesson")]
        XCTAssertEqual(ShareTarget.exactWindow(9, bundleID: "slides", among: list)?.id, 9)
        XCTAssertNotEqual(chosen(7), chosen(9))
    }

    func testNothingStandsInOnceItHasGone() {
        let after = [window(7, "Lesson"), window(8, "Answers"), window(9, "Lesson", app: "other")]
        XCTAssertNil(ShareTarget.exactWindow(9, bundleID: "slides", among: after))
        XCTAssertNil(ShareTarget.exactWindow(0, bundleID: "slides", among: after))
        XCTAssertEqual(chosen(9).resolve(displayUUID: "none").kind, .nothing, "no title match, front window or display")
        XCTAssertEqual(chosen(0).resolve(displayUUID: "none").kind, .nothing)
    }

    func testFrameByFrameOnlyTheChosenWindowGetsThrough() {
        let target = chosen(9)
        // A wider capture still running, another window of the app, the chosen one, then a stand-in after it closed.
        let frames: [CGWindowID?] = [nil, 7, 9, 9, nil, 7, 8]
        XCTAssertEqual(frames.map { target.admitsFrame(fromWindow: $0) }, [false, false, true, true, false, false, false])
        XCTAssertFalse(chosen(0).admitsFrame(fromWindow: 7))
        XCTAssertFalse(chosen(0).admitsFrame(fromWindow: nil))
    }

    func testAPinnedShareFollowsNoSlideShowAndOutsideARoomNothingChanges() {
        XCTAssertFalse(chosen(9).followsSlideShow)
        var everyday = ShareTarget()
        everyday.kind = .window
        XCTAssertNil(everyday.onlyWindowID)
        XCTAssertTrue(everyday.followsSlideShow)
        XCTAssertTrue(everyday.admitsFrame(fromWindow: 7))
        XCTAssertNil(ShareTarget().pinned(to: 9).onlyWindowID, "a whole screen is not pinned")
    }
}
