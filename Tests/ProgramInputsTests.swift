import XCTest

// Spec: studio-recording R123 (program inputs and Room). The director is given ONE snapshot and compares it with the last one
// itself; these tests say what each difference means, through `update(_:now:)` and `handle(_:)` only.
final class ProgramInputsTests: XCTestCase {
    private let ana = PanelPerson(id: 10, name: "Ana")
    private let ben = PanelPerson(id: 11, name: "Ben")
    private let corner = DirectorRules.defaultCorner

    private func started(_ edit: (inout ProgramInputs) -> Void = { _ in }) -> ProgramDirector {
        var d = ProgramDirector()
        d.set(edit)
        _ = d.handle(.programStarted)
        return d
    }

    private func roomSharing(by id: UInt32 = 10, others: [PanelPerson]? = nil) -> Room {
        var r = Room()
        r.others = others ?? [ana, ben]
        r.share = .init(sharerID: id)
        return r
    }

    private let shareScene: Shot = .shareAndCamera(personID: nil, corner: DirectorRules.defaultCorner, widthFraction: 0.25)

    // MARK: A share ended is read from the Room

    // Spec: studio-recording R30.8, R123
    func testTheRoomsShareGoingFromSomeoneToNobodyCutsAwayFromAShareScene() {
        var d = started { $0.meetingLive = true }
        d.tick(roomSharing(), now: 1)
        _ = d.handle(.cutRequested(.refine(shareScene), now: 1))
        var empty = Room(); empty.others = [ana, ben]
        let cut = d.tick(empty, now: 2)
        XCTAssertEqual(cut?.shot, .activeSpeaker)
        XCTAssertEqual(cut?.reason, ShareEndRules.timelineReason)
    }

    // Spec: studio-recording R30.8, R123: the guards stay as they were.
    func testShareEndedIsGuardedByModeProgramShotAndMyOwnScreen() {
        var empty = Room(); empty.others = [ana]

        // A shot with no share on air: nothing to cut.
        var plain = started()
        plain.tick(roomSharing(), now: 1)
        XCTAssertNil(plain.tick(empty, now: 2))

        // No program up.
        var down = ProgramDirector()
        down.tick(roomSharing(), now: 1)
        XCTAssertNil(down.tick(empty, now: 2))

        // Record mode.
        var record = started { $0.mode = .record }
        record.tick(roomSharing(), now: 1)
        XCTAssertNil(record.tick(empty, now: 2))

        // My own screen is still on air.
        var mine = started { $0.meetingLive = true }
        mine.ownerShare(true)
        mine.tick(roomSharing(), now: 1)
        _ = mine.handle(.cutRequested(.refine(shareScene), now: 1))
        XCTAssertNil(mine.tick(empty, now: 2), "R80: my screen is still on air")
    }

    // Spec: studio-recording R123: a Room that never had a share ends none.
    func testNoShareInTheRoomIsNotAShareEnding() {
        var d = started { $0.meetingLive = true }
        _ = d.handle(.cutRequested(.refine(shareScene), now: 1))
        var empty = Room(); empty.others = [ana]
        XCTAssertNil(d.tick(empty, now: 2))
        XCTAssertNil(d.tick(empty, now: 3))
    }

    // MARK: Each edge acts on a change, once

    // Spec: studio-recording R123: the same snapshot again changes nothing.
    func testTheSameSnapshotAgainDoesNothing() {
        var d = started { $0.scenesOn = true; $0.startingSceneID = ShotBuiltIns.activeSpeakerID }
        let again = d.state.inputs
        XCTAssertNil(d.update(again, now: 1))
        XCTAssertNil(d.update(again, now: 2))
    }

    // Spec: studio-recording R65.2, R123: mode, starting scene and Scenes restart only on a change, and only before a meeting is live.
    func testModeStartingSceneAndScenesRestartOnlyOnChange() {
        var d = started()
        XCTAssertEqual(d.set { $0.startingSceneID = ShotBuiltIns.activeSpeakerID }?.shot, .activeSpeaker)
        XCTAssertNil(d.set { $0.startingSceneID = ShotBuiltIns.activeSpeakerID })
        XCTAssertEqual(d.set { $0.mode = .record }?.shot, d.state.shot)
        XCTAssertNil(d.set { $0.mode = .record })
        var live = started { $0.meetingLive = true }
        XCTAssertNil(live.set { $0.startingSceneID = ShotBuiltIns.everyoneID }, "during a meeting it only changes the next")
    }

    // Spec: studio-recording R65.2, R123: a settings change reaches the program at once, no tick needed.
    func testASettingChangeIsDecidedAtOnceWithoutATick() {
        var d = started()
        let decision = d.set(now: 5) { $0.scenesOn = false }
        XCTAssertEqual(decision?.shot.design.id, ShotBuiltIns.shareCameraID)
        XCTAssertEqual(decision?.reason, "scenes off")
    }

    // Spec: studio-recording R65.2, R123: a library change re-casts the shot on air.
    func testALibraryChangeRecastsTheShotOnAir() {
        let a = ShotDesign(id: "custom-a", name: "A", boxes: [ShotBox(role: .myCamera, rect: UnitRect(x: 0, y: 0, w: 0.5, h: 0.5))])
        var lib = ShotLibrary(saved: [a])
        var d = started { $0.library = lib; $0.meetingLive = true; $0.startingSceneID = "custom-a" }
        XCTAssertEqual(d.state.shot.design.id, "custom-a")
        lib = ShotLibrary()
        XCTAssertEqual(d.set { $0.library = lib }?.reason, "deleted")
        XCTAssertNil(d.set { $0.library = lib })
    }

    // Spec: studio-recording R80, R110, R123: my screen changing clears a pick held while sharing, and follows.
    func testMyScreenChangingClearsThePickAndFollows() {
        var d = started { $0.room.ownScreenChosen = true; $0.room.share = .init(sharerID: SpeakerDwell.owner) }
        XCTAssertTrue(d.state.ownerSharing)
        _ = d.handle(.startingScenePicked(ShotBuiltIns.myStageID))
        XCTAssertTrue(d.state.startPickedWhileSharing)
        XCTAssertNil(d.set { $0.meetingLive = true }, "an unrelated change leaves the pick")
        XCTAssertTrue(d.state.startPickedWhileSharing)
        d.ownerShare(false)
        XCTAssertFalse(d.state.startPickedWhileSharing)
        XCTAssertEqual(d.ownerShare(true)?.shot.design.id, ShotBuiltIns.shareCameraID, "a new share follows (R80.3)")
    }

    // Spec: studio-recording R120, R123: In my video acts only when it comes on.
    func testInMyVideoActsOnlyWhenItComesOn() {
        var d = started { $0.room.ownScreenChosen = true; $0.room.share = .init(sharerID: SpeakerDwell.owner) }
        _ = d.handle(.startingScenePicked(ShotBuiltIns.myStageID))
        XCTAssertEqual(d.state.shot, .myStage)
        XCTAssertEqual(d.set { $0.screenInMyVideo = true }?.reason, "your screen is in your video")
        XCTAssertNil(d.set { $0.screenInMyVideo = true })
        XCTAssertNil(d.set { $0.screenInMyVideo = false }, "off changes nothing on air")
    }

    // Spec: studio-recording R123: a Record-mode input changes the take's arrangement shot at once.
    func testRecordInputsSettleTheTakeAtOnce() {
        var d = started { $0.mode = .record }
        let screen = d.set { $0.combo = RecordCombo(twoCameras: false, screen: true) }
        XCTAssertNotNil(screen)
        XCTAssertEqual(d.set { $0.ownSlide = .alone }?.shot, .design(RecordArrangementRules.screenOnlyDesign()))
    }

    // Spec: studio-recording R123: Room reads the same way whoever builds it; the tick uses the Room of the snapshot.
    func testTheTickReadsTheRoomOfTheLastSnapshot() {
        var d = started()
        d.set { $0.room = self.roomSharing() }
        XCTAssertNil(d.state.switcher.next, "no tick yet: Auto has not looked")
        _ = d.handle(.tick(now: 1))
        XCTAssertNotNil(d.state.switcher.next, "the tick lines the new share up from that Room")
    }

    // Spec: studio-recording R30.8, R80: someone else's share ending under Share + camera cuts away.
    func testAnotherPersonsShareEndingUnderShareCameraCuts() {
        var d = started { $0.meetingLive = true }
        d.tick(roomSharing(), now: 1)
        _ = d.handle(.cutRequested(.refine(shareScene), now: 1))
        var empty = Room(); empty.others = [ana, ben]
        XCTAssertEqual(d.tick(empty, now: 2)?.reason, ShareEndRules.timelineReason)
    }

    // Spec: studio-recording R80: my own share ending under a followed share scene goes back to the scene before, not R30.8's cut.
    func testMyShareEndingUnderAFollowedSceneReturnsToTheSceneBefore() {
        var d = started { $0.meetingLive = true; $0.startingSceneID = ShotBuiltIns.activeSpeakerID }
        XCTAssertEqual(d.ownerShare(true)?.shot.design.id, ShotBuiltIns.shareCameraID)
        let back = d.ownerShare(false)
        XCTAssertEqual(back?.shot, .activeSpeaker)
        XCTAssertEqual(back?.reason, "you stopped sharing")
    }
}
