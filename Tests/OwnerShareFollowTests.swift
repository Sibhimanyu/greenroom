import XCTest

// Spec: studio-recording R80. While my own screen is on, a scene with no screen gives way to Share + camera; it goes
// back when the share stops; a screen scene stays; a cut by hand wins; Record mode and Scenes off are untouched.
final class OwnerShareFollowTests: XCTestCase {
    private func custom(_ id: String, _ roles: [ShotRole]) -> ShotDesign {
        ShotDesign(id: id, name: id, boxes: roles.map { ShotBox(role: $0, rect: UnitRect(x: 0, y: 0, w: 0.5, h: 0.5)) })
    }

    private func started(_ mode: SessionMode = .meeting, library: ShotLibrary = ShotLibrary(), scenes: Bool = true,
                         scene: String = ShotBuiltIns.myStageID, sharing: Bool = false)
        -> (director: ProgramDirector, first: ProgramDirector.Decision?) {
        var d = ProgramDirector()
        _ = d.set { $0.mode = mode }
        _ = d.set { $0.scenesOn = scenes }
        _ = d.set { $0.startingSceneID = scene }
        _ = d.set { $0.library = library }
        if sharing { _ = d.ownerShare(true) }
        let first = d.handle(.programStarted)
        return (d, first)
    }

    private func shareScene(_ lib: ShotLibrary = ShotLibrary()) -> Shot { .design(lib.design(ShotBuiltIns.shareCameraID)!) }

    // Spec: studio-recording R80.1
    func testWhichScenesShowTheScreen() {
        XCTAssertFalse(OwnerShareFollowRules.showsScreen(.myStage))
        XCTAssertFalse(OwnerShareFollowRules.showsScreen(.activeSpeaker))
        XCTAssertFalse(OwnerShareFollowRules.showsScreen(.everyone))
        XCTAssertTrue(OwnerShareFollowRules.showsScreen(.shareAndCamera(personID: nil, corner: DirectorRules.defaultCorner, widthFraction: 0.2)))
        XCTAssertTrue(OwnerShareFollowRules.showsScreen(shareScene()))
        XCTAssertFalse(OwnerShareFollowRules.showsScreen(.design(ShotLibrary().design(ShotBuiltIns.myStageID)!)), "Me never shows the screen (R60.8)")
        XCTAssertTrue(OwnerShareFollowRules.showsScreen(.design(custom("c", [.myCamera, .share]))))
        XCTAssertFalse(OwnerShareFollowRules.showsScreen(.design(custom("c", [.myCamera, .sharer]))))
    }

    // Spec: studio-recording R80.2
    func testMeGivesWayWhenIShareAndComesBackWhenIStop() {
        var s = started()
        XCTAssertEqual(s.first?.shot, .myStage)
        let on = s.director.ownerShare(true)
        XCTAssertEqual(on?.shot, shareScene())
        XCTAssertEqual(s.director.state.shot, shareScene())
        XCTAssertNil(s.director.ownerShare(true), "a repeat does nothing")
        let off = s.director.ownerShare(false)
        XCTAssertEqual(off?.shot, .myStage, "back to the starting scene")
    }

    // Spec: studio-recording R80.2
    func testStartingWhileSharingBeginsOnShareAndCamera() {
        var s = started(sharing: true)
        XCTAssertEqual(s.first?.shot, shareScene(), "before a meeting: the preview shows the screen")
        XCTAssertEqual(s.director.ownerShare(false)?.shot, .myStage)
    }

    // Spec: studio-recording R80.2
    func testASceneThatShowsTheScreenStays() {
        var s = started(scene: ShotBuiltIns.shareCameraID)
        XCTAssertNil(s.director.ownerShare(true))
        XCTAssertEqual(s.director.ownerShare(false)?.reason, ShareEndRules.timelineReason,
                       "nothing to give back; the share ending under a share scene is R30.8's cut, not R80's return")
        let lib = ShotLibrary(saved: [custom("custom-s", [.myCamera, .share])])
        var t = started(library: lib, scene: "custom-s", sharing: true)
        XCTAssertEqual(t.first?.shot, .design(lib.design("custom-s")!))
        XCTAssertNil(t.director.ownerShare(false), "a scene of the owner's that shows the screen is not a share scene: nothing cuts")
    }

    // Spec: studio-recording R80.2
    func testActiveSpeakerGivesWayToo() {
        var s = started(scene: ShotBuiltIns.activeSpeakerID)
        XCTAssertEqual(s.director.ownerShare(true)?.shot, shareScene())
        XCTAssertEqual(s.director.ownerShare(false)?.shot, .activeSpeaker)
    }

    // Spec: studio-recording R80.3
    func testACutByHandWinsUntilTheShareChanges() {
        var s = started()
        _ = s.director.ownerShare(true)
        var room = Room()
        room.others = [PanelPerson(id: 10, name: "Ana", cameraOn: true)]
        _ = s.director.tick(room, now: 1)
        let cut = s.director.handle(.cutRequested(.hotCut(tileID: "one-10"), now: 2))
        XCTAssertEqual(cut?.shot, .onePerson(10), "the owner chose Ana while sharing")
        XCTAssertNil(s.director.ownerShare(false), "stopping the share leaves their cut alone")
        XCTAssertEqual(s.director.state.shot, .onePerson(10))
        // and a new share follows again from where they are
        XCTAssertEqual(s.director.ownerShare(true)?.shot, shareScene())
    }

    // Spec: studio-recording R80.2
    func testChangingTheStartingSceneBeforeTheMeetingWhileSharing() {
        var s = started(sharing: true)
        XCTAssertNil(s.director.set { $0.startingSceneID = ShotBuiltIns.myStageID })
        let d = s.director.set { $0.startingSceneID = ShotBuiltIns.activeSpeakerID }
        XCTAssertEqual(d?.shot, shareScene(), "still Share + camera: the picture does not change")
        XCTAssertEqual(s.director.ownerShare(false)?.shot, .activeSpeaker)
    }

    // Spec: studio-recording R80.4
    func testRecordModeAndScenesOffAreUntouched() {
        var r = started(.record)
        let before = r.director.state.shot
        XCTAssertNil(r.director.ownerShare(true))
        XCTAssertEqual(r.director.state.shot, before)
        var off = started(scenes: false)
        XCTAssertNil(off.director.ownerShare(true), "Scenes off already follows sharing")
        XCTAssertEqual(off.director.ownerShare(false)?.shot.design.id, ShotBuiltIns.shareCameraID, "it stays on Share + camera")
    }

    // Spec: studio-recording R80.2
    func testSomeoneElsesShareEndingKeepsMyScreenOnAir() {
        var s = started()
        _ = s.director.ownerShare(true)
        _ = s.director.shareStarted(by: 10, now: 1)
        XCTAssertNil(s.director.shareEnded(otherPeople: 1, now: 2))
        XCTAssertEqual(s.director.state.shot, shareScene())
    }

    // Spec: studio-recording R80.2
    func testTheLibrarysCopyOfShareCameraIsUsed() {
        var edited = ShotLibrary().design(ShotBuiltIns.shareCameraID)!
        edited.boxes[1].rect = UnitRect(x: 0.1, y: 0.1, w: 0.2, h: 0.2)
        var lib = ShotLibrary()
        lib.save(edited)
        var s = started(library: lib)
        XCTAssertEqual(s.director.ownerShare(true)?.shot, .design(lib.design(ShotBuiltIns.shareCameraID)!))
    }

    // Spec: studio-recording R110. Owner: "I selected Me here, but the recording did not change."
    func testPickingMeByHandWhileSharingPutsMeOnAndTheAnswerSaysSo() {
        var s = started(sharing: true)
        XCTAssertEqual(s.first?.shot, shareScene())
        XCTAssertTrue(s.director.startFollowsMyShare, "before the pick, the panel says Share + camera")
        let d = s.director.handle(.startingScenePicked(ShotBuiltIns.myStageID))   // the saved scene, picked again
        XCTAssertEqual(d?.shot, .myStage, "the pick wins over following my screen")
        XCTAssertFalse(s.director.startFollowsMyShare)
        XCTAssertEqual(s.director.startsOn, .myStage)
    }

    // Spec: studio-recording R110
    func testThePickHoldsAcrossANewProgramUntilTheShareChanges() {
        var s = started(sharing: true)
        _ = s.director.handle(.startingScenePicked(ShotBuiltIns.myStageID))
        _ = s.director.handle(.programStopped)
        XCTAssertEqual(s.director.handle(.programStarted)?.shot, .myStage, "the meeting starts on what was picked")
        _ = s.director.ownerShare(false)
        XCTAssertEqual(s.director.ownerShare(true)?.shot, shareScene(), "a new share follows again (R80.3)")
    }

    // Spec: studio-recording R110
    func testAPickWithoutSharingIsAPlainChange() {
        var s = started()
        XCTAssertEqual(s.director.handle(.startingScenePicked(ShotBuiltIns.activeSpeakerID))?.shot, .activeSpeaker)
        XCTAssertEqual(s.director.ownerShare(true)?.shot, shareScene(), "sharing later still follows")
    }

    // Spec: studio-recording R120. Owner (via Neel): Whole screen + In my video, the Meeting preview showed only the camera.
    func testInMyVideoAPickedSceneWithNoScreenGivesWay() {
        var s = started(sharing: true)
        _ = s.director.handle(.startingScenePicked(ShotBuiltIns.myStageID))
        XCTAssertEqual(s.director.state.shot, .myStage, "as a Zoom share the pick wins (R110)")
        let d = s.director.set { $0.screenInMyVideo = true }
        XCTAssertEqual(d?.shot, shareScene(), "In my video: the meeting sees the screen only in the scene")
        XCTAssertEqual(s.director.startsOn, shareScene())
        XCTAssertEqual(s.director.ownerShare(false)?.shot, .myStage, "stopping the share goes back")
    }

    // Spec: studio-recording R120
    func testInMyVideoANewProgramStartsWithTheScreenEvenAfterAPick() {
        var s = started(sharing: true)
        _ = s.director.handle(.startingScenePicked(ShotBuiltIns.myStageID))
        _ = s.director.handle(.programStopped)
        _ = s.director.set { $0.screenInMyVideo = true }
        XCTAssertEqual(s.director.handle(.programStarted)?.shot, shareScene())
    }

    // Spec: studio-recording R120
    func testInMyVideoPickingMeWhileSharingKeepsTheScreen() {
        var s = started(sharing: true)
        _ = s.director.set { $0.screenInMyVideo = true }
        _ = s.director.handle(.startingScenePicked(ShotBuiltIns.myStageID))
        XCTAssertEqual(s.director.state.shot, shareScene(), "the pick does not take the screen out of the meeting's video")
        XCTAssertNil(s.director.set { $0.screenInMyVideo = false }, "turning it off changes nothing on air")
    }
}
