import XCTest

// Spec: studio-recording R36.3, the recording Studio in Record mode.
final class RecordModeRulesTests: XCTestCase {
    private let me = PanelPerson(id: SpeakerDwell.owner, name: "Me")

    private func design(_ id: String, _ roles: [ShotRole]) -> ShotDesign {
        ShotDesign(id: id, name: id, boxes: roles.map { ShotBox(role: $0, rect: UnitRect(x: 0, y: 0, w: 0.5, h: 0.5)) })
    }

    private func tiles(sharing: Bool, camera2: Bool = false, library: ShotLibrary = ShotLibrary(), live: Shot = .myStage) -> [ShotTile] {
        ShotTileRules.tiles(others: [], owner: me, share: sharing ? .init(sharerID: me.id) : nil, recentSpeakers: [], live: live,
                            corner: .bottomRight, widthFraction: 0.25, library: library, camera2: camera2, recordMode: true)
    }

    // Spec: studio-recording R36.3
    func testOnlyShotsAboutNoOneElseStartARecordTake() {
        XCTAssertEqual(RecordModeRules.startingShot(.myStage, recordMode: true), .myStage)
        XCTAssertEqual(RecordModeRules.startingShot(.shareAndCamera, recordMode: true), .shareAndCamera)
        XCTAssertEqual(RecordModeRules.startingShot(.activeSpeaker, recordMode: true), .myStage)
        XCTAssertEqual(RecordModeRules.startingShot(.everyone, recordMode: true), .myStage)
        XCTAssertEqual(RecordModeRules.startingShot(.everyone, recordMode: false), .everyone, "meetings are untouched")
        XCTAssertEqual(RecordModeRules.startingShots, [.myStage, .shareAndCamera])
    }

    // Spec: studio-recording R36.3
    func testOverlaysAreHiddenInARecordTakeOnly() {
        var saved = OverlaySettings()
        saved.chatStyle = .window
        saved.reactionsChosen = true
        XCTAssertTrue(RecordModeRules.overlays(saved, recordMode: true).isOff)
        XCTAssertEqual(RecordModeRules.overlays(saved, recordMode: false), saved)
        XCTAssertEqual(RecordModeRules.overlays(saved, recordMode: true).chatCorner, saved.chatCorner, "the saved choices are kept for meetings")
    }

    // Spec: studio-recording R36.3
    func testThePanelLeavesOutMeetingThingsInARecordTake() {
        XCTAssertFalse(RecordModeRules.showsOnTheRecording(recordMode: true))
        XCTAssertFalse(RecordModeRules.showsAuto(recordMode: true))
        XCTAssertFalse(RecordModeRules.showsGear(recordMode: true))
        XCTAssertTrue(RecordModeRules.showsOnTheRecording(recordMode: false))
        XCTAssertTrue(RecordModeRules.showsAuto(recordMode: false))
    }

    // Spec: studio-recording R36.3
    func testAloneWithNoScreenTheOnlyShotIsMyStage() {
        XCTAssertEqual(tiles(sharing: false).map(\.label), ["My stage"])
    }

    // Spec: studio-recording R36.3
    func testSharingAddsCamera1AndScreenPlusCamera1() {
        let t = tiles(sharing: true)
        XCTAssertEqual(t.map(\.label), ["My stage", "Main camera", "Screen + main camera"])
        XCTAssertEqual(t.first?.key, 3, "My stage keeps its key")
    }

    // Spec: studio-recording R36.3
    func testOnlyDesignsWithRolesThatExistWithoutAMeetingAreOffered() {
        let lib = ShotLibrary(saved: [design("custom-ok", [.myScreen, .camera1]), design("custom-people", [.camera1, .activeSpeaker]),
                                      design("custom-share", [.share])])
        let labels = tiles(sharing: true, camera2: true, library: lib).map(\.label)
        XCTAssertTrue(labels.contains("custom-ok"))
        XCTAssertFalse(labels.contains("custom-people"))
        XCTAssertFalse(labels.contains("custom-share"))
        XCTAssertTrue(labels.contains("Two cameras"))
        XCTAssertTrue(labels.contains("Second camera"))
        XCTAssertFalse(tiles(sharing: true, camera2: false, library: lib).map(\.label).contains("Second camera"), "one camera only: no Camera 2 shots")
    }

    // Spec: studio-recording R36.3
    func testMeetingTilesAreUnchanged() {
        let t = ShotTileRules.tiles(others: [], owner: me, share: .init(sharerID: me.id), recentSpeakers: [], live: .myStage,
                                    corner: .bottomRight, widthFraction: 0.25)
        XCTAssertEqual(t.map(\.label), ["My stage", "Me", "Share + Me"])
    }

    // Spec: studio-recording R36.3
    func testHomesStudioTileOpensThePanelOnceThePictureIsUp() {
        XCTAssertEqual(RecordModeRules.studioTile(pictureUp: true), .openPanel)
        XCTAssertEqual(RecordModeRules.studioTile(pictureUp: false), .startingShotPanel)
    }
}
