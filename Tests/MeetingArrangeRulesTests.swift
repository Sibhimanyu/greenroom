import XCTest

// Spec: studio-recording R61.8
final class MeetingArrangeRulesTests: XCTestCase {
    private let lib = ShotLibrary()

    private func scene(session: SessionMode = .meeting, scenesOn: Bool = true, live: Shot? = nil,
                       start: String = ShotBuiltIns.myStageID, library: ShotLibrary? = nil) -> ShotDesign? {
        let l = library ?? lib
        // R115.2: the scene it starts on is the one answer (`RecordingStartRules`), which already knows Scenes off.
        let startsOn = RecordingStartRules.start(session: session, scenesOn: scenesOn, startingSceneID: start,
                                                 followsMyShare: false, library: l).id
        return MeetingArrangeRules.editedScene(session: session, liveShot: live, startsOnID: startsOn, library: l)
    }

    func testRecordModeEditsNoScene() { XCTAssertNil(scene(session: .record)) }

    func testScenesOffEditsShareAndCamera() {
        XCTAssertEqual(scene(scenesOn: false, live: nil)?.id, ShotBuiltIns.shareCameraID)
        // R84: with a program up, the shot on air is what is edited, whatever the switch says.
        XCTAssertEqual(scene(scenesOn: false, live: .everyone)?.id, ShotBuiltIns.everyoneID)
    }

    func testOnAirSceneWins() {
        XCTAssertEqual(scene(live: .everyone, start: ShotBuiltIns.myStageID)?.id, ShotBuiltIns.everyoneID)
        let custom = ShotDesign(id: "custom-a", name: "A", boxes: [ShotBox(role: .myCamera, rect: UnitRect(x: 0, y: 0, w: 1, h: 1))])
        var l = lib; l.save(custom)
        XCTAssertEqual(scene(live: .design(custom), library: l)?.id, "custom-a")
    }

    func testNoProgramUsesStartingScene() {
        XCTAssertEqual(scene(live: nil, start: ShotBuiltIns.everyoneID)?.id, ShotBuiltIns.everyoneID)
        XCTAssertEqual(scene(live: nil)?.id, ShotBuiltIns.myStageID)
    }

    func testOverlayBoxesAreNotArranged() {
        let d = ShotDesign(name: "X", boxes: [ShotBox(role: .share, rect: UnitRect(x: 0, y: 0, w: 1, h: 1)),
                                              ShotBox(role: .chat, rect: UnitRect(x: 0, y: 0, w: 0.2, h: 0.2))])
        XCTAssertEqual(MeetingArrangeRules.boxes(of: d).map(\.role), [.share])
    }

    func testEditSavesBuiltInAsCopyAndKeepsOthers() {
        let r = UnitRect(x: 0.5, y: 0.5, w: 0.3, h: 0.3)
        let out = MeetingArrangeRules.library(lib, afterMoving: "shareCamera-2", to: r, in: lib.design(ShotBuiltIns.shareCameraID)!)
        XCTAssertTrue(out.isEdited(ShotBuiltIns.shareCameraID))
        XCTAssertEqual(out.design(ShotBuiltIns.shareCameraID)?.boxes[1].rect, r)
        XCTAssertEqual(out.design(ShotBuiltIns.shareCameraID)?.boxes[0].rect, UnitRect(x: 0, y: 0, w: 1, h: 1))
        XCTAssertFalse(out.isEdited(ShotBuiltIns.everyoneID))
    }

    func testEditIsClampedAndUnknownBoxIgnored() {
        let share = lib.design(ShotBuiltIns.shareCameraID)!
        let out = MeetingArrangeRules.library(lib, afterMoving: "shareCamera-2", to: UnitRect(x: 0.9, y: 0.9, w: 0.5, h: 0.001), in: share)
        let b = out.design(ShotBuiltIns.shareCameraID)!.boxes[1].rect
        XCTAssertLessThanOrEqual(b.x + b.w, 1.0000001)
        XCTAssertGreaterThanOrEqual(b.h, ShotBox.minimum)
        XCTAssertEqual(MeetingArrangeRules.library(lib, afterMoving: "nope", to: b, in: share), lib)
    }

    func testUnchangedRectChangesNothing() {
        let same = UnitRect(x: 0, y: 0, w: 1, h: 1)
        XCTAssertEqual(MeetingArrangeRules.library(lib, afterMoving: "myStage-1", to: same, in: lib.design(ShotBuiltIns.myStageID)!), lib)
    }

    // Spec: studio-recording R61.10: a Reset link only for an edited built-in.
    func testResetLinkOnlyForAnEditedBuiltIn() {
        var lib = ShotLibrary()
        let me = lib.design(ShotBuiltIns.myStageID)!
        XCTAssertNil(MeetingArrangeRules.resetTitle(scene: me, library: lib))
        var small = me
        small.boxes[0].rect = UnitRect(x: 0.3, y: 0.2, w: 0.4, h: 0.6)
        lib.save(small)
        XCTAssertEqual(MeetingArrangeRules.resetTitle(scene: lib.design(ShotBuiltIns.myStageID), library: lib), "Reset \(me.name)")
        XCTAssertNil(MeetingArrangeRules.resetTitle(scene: nil, library: lib))
        let mine = ShotDesign(id: "custom-x", name: "Mine", boxes: [])
        lib.save(mine)
        XCTAssertNil(MeetingArrangeRules.resetTitle(scene: mine, library: lib))
    }
}
