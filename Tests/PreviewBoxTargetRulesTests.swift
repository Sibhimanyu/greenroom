import XCTest

// Spec: studio-recording R82, which dock tile's pop-out a double-click on a preview box opens.
final class PreviewBoxTargetRulesTests: XCTestCase {
    private typealias R = PreviewBoxTargetRules

    // Spec: studio-recording R82
    func testEveryRecordPieceHasATile() {
        XCTAssertEqual(R.tile(piece: .camera1), .camera)
        XCTAssertEqual(R.tile(piece: .camera2), .camera)
        XCTAssertEqual(R.tile(piece: .screen), .share)
        for piece in RecordPiece.allCases { XCTAssertTrue(HomeDockRules.tiles.contains(R.tile(piece: piece))) }
    }

    // Spec: studio-recording R82
    func testYourOwnCamerasOpenCameraAndYourOwnScreenOpensShare() {
        for role in [ShotRole.myCamera, .mainCamera, .secondCamera] { XCTAssertEqual(R.tile(role: role), .camera, "\(role)") }
        for role in [ShotRole.share, .myScreen] { XCTAssertEqual(R.tile(role: role), .share, "\(role)") }
    }

    // Spec: studio-recording R82
    func testOthersPicturesAndOverlaysOpenNothing() {
        for role in [ShotRole.activeSpeaker, .secondSpeaker, .sharer, .everyoneGrid, .chat, .reactions] {
            XCTAssertNil(R.tile(role: role), "\(role)")
        }
    }

    // Spec: studio-recording R82
    func testEveryShotRoleIsDecidedAndOverlaysNeverOpenATile() {
        for role in ShotRole.allCases where role.isOverlay { XCTAssertNil(R.tile(role: role)) }
    }

    // Spec: studio-recording R82
    func testTheMeetingBoardsTilesMapByRole() {
        XCTAssertEqual(R.tile(boardRole: .camera), .camera)
        XCTAssertEqual(R.tile(boardRole: .screen), .share)
        XCTAssertNil(R.tile(boardRole: .stage))
        XCTAssertNil(R.tile(boardRole: .placeholder))
    }

    // Spec: studio-recording R82
    func testTheMeetingBoardOfEachInputMapsItsTiles() {
        let sharing = PreviewModeRules.meeting(.init(camera: .live, sharing: true, screenReady: true))
        XCTAssertEqual(Set(sharing.tiles.compactMap { R.tile(boardRole: $0.role) }), [.camera, .share])
        let alone = PreviewModeRules.meeting(.init(camera: .videoOff, sharing: false, screenReady: true))
        XCTAssertEqual(alone.tiles.compactMap { R.tile(boardRole: $0.role) }, [.camera])
    }

    // Spec: studio-recording R82.4: the box's picture decides: your camera in a "Sharer's camera" box opens Camera.
    func testWhatTheBoxShowsDecidesFirst() {
        XCTAssertEqual(PreviewBoxTargetRules.tile(role: .sharer, source: .ownerCamera), .camera)
        XCTAssertEqual(PreviewBoxTargetRules.tile(role: .activeSpeaker, source: .camera1), .camera)
        XCTAssertEqual(PreviewBoxTargetRules.tile(role: .share, source: .ownerScreen), .share)
        XCTAssertNil(PreviewBoxTargetRules.tile(role: .sharer, source: .person(7)), "someone else's camera: no tile")
        XCTAssertEqual(PreviewBoxTargetRules.tile(role: .share, source: nil), .share)
    }
}
