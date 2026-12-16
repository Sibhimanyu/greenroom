import XCTest

final class LayoutPieceModeRulesTests: XCTestCase {
    private let meetingPieces: [LayoutPiece.Kind] = [
        .meeting(fillsDisplay: false, startsHidden: false), .meeting(fillsDisplay: true, startsHidden: false), .chat,
        .view(.gallery, startsHidden: false), .view(.activeSpeaker, startsHidden: false), .view(.people, startsHidden: false),
        .view(.handsUp, startsHidden: false), .roomScreen]

    func testMeetingPlacesEveryPiece() {
        for kind in meetingPieces + [.recordingPanel, .app(AppPiece(bundleID: "com.apple.Safari")), .view(.selfView, startsHidden: false)] {
            XCTAssertTrue(LayoutPieceModeRules.isActive(kind: kind, inRecord: false), "\(kind)")
        }
    }

    func testRecordSkipsZoomOnlyPieces() {
        for kind in meetingPieces {
            XCTAssertFalse(LayoutPieceModeRules.isActive(kind: kind, inRecord: true), "\(kind)")
            XCTAssertTrue(LayoutPieceModeRules.isMeetingsOnly(kind))
        }
    }

    func testRecordKeepsAppsPanelAndSelfView() {
        for kind: LayoutPiece.Kind in [.recordingPanel, .app(AppPiece(bundleID: "com.apple.Safari")), .view(.selfView, startsHidden: true)] {
            XCTAssertTrue(LayoutPieceModeRules.isActive(kind: kind, inRecord: true), "\(kind)")
            XCTAssertFalse(LayoutPieceModeRules.isMeetingsOnly(kind))
        }
    }

    func testToolsFollowTheSessionOnlyInsideOne() {
        XCTAssertTrue(LayoutPieceModeRules.toolsAvailable(inSession: false, sessionArranges: false))
        XCTAssertTrue(LayoutPieceModeRules.toolsAvailable(inSession: false, sessionArranges: true))
        XCTAssertTrue(LayoutPieceModeRules.toolsAvailable(inSession: true, sessionArranges: true))
        XCTAssertFalse(LayoutPieceModeRules.toolsAvailable(inSession: true, sessionArranges: false))
    }

    func testOnlyRecordArranges() {
        XCTAssertTrue(LayoutPieceModeRules.recordArranges(isRecordMode: true, workspaceMovesWindows: true))
        XCTAssertFalse(LayoutPieceModeRules.recordArranges(isRecordMode: true, workspaceMovesWindows: false))
        XCTAssertFalse(LayoutPieceModeRules.recordArranges(isRecordMode: false, workspaceMovesWindows: true))
    }
}
