import XCTest

// Spec: studio-recording R65, One Program director and one session mode. Everything goes through
// `ProgramDirector.handle(_:)`: events in, one Decision out.
final class ProgramDirectorTests: XCTestCase {
    private let ana = PanelPerson(id: 10, name: "Ana")
    private let ben = PanelPerson(id: 11, name: "Ben")
    private let corner = DirectorRules.defaultCorner

    private func custom(_ id: String, _ roles: [ShotRole]) -> ShotDesign {
        ShotDesign(id: id, name: id, boxes: roles.map { ShotBox(role: $0, rect: UnitRect(x: 0, y: 0, w: 0.5, h: 0.5)) })
    }

    private func room(others: [PanelPerson] = [], share: UInt32? = nil) -> DirectorRoom {
        var r = DirectorRoom()
        r.others = others
        r.share = share.map { .init(sharerID: $0) }
        return r
    }

    /// A director with a program up, in `mode`, with the given library.
    private func started(_ mode: SessionMode = .meeting, library: ShotLibrary = ShotLibrary(), scenes: Bool = true,
                         scene: String = ShotBuiltIns.myStageID, meetingLive: Bool = false)
        -> (director: ProgramDirector, first: ProgramDirector.Decision?) {
        var d = ProgramDirector()
        _ = d.handle(.modeChanged(mode))
        _ = d.handle(.scenesSwitched(scenes))
        _ = d.handle(.startingSceneChanged(scene))
        _ = d.handle(.libraryChanged(library))
        let first = d.handle(.programStarted)
        if meetingLive { _ = d.handle(.sessionChanged(meetingLive: true)) }
        return (d, first)
    }

    private func recordShot(_ d: ProgramDirector) -> Shot {
        .design(RecordArrangementRules.design(combo: d.state.combo, arrangement: d.state.arrangement))
    }

    // MARK: The starting look (R38.3)

    // Spec: studio-recording R38.3, R65.2
    func testTheProgramStartsOnTheStartingLook() {
        let lib = ShotLibrary(saved: [custom("custom-a", [.myCamera, .activeSpeaker])])
        let a = lib.design("custom-a")!   // R48: normalized on the way in
        XCTAssertEqual(started(library: lib, scene: "custom-a").first?.shot, .design(a))
        XCTAssertEqual(started(library: lib, scene: ShotBuiltIns.everyoneID).first?.shot, .everyone)
        XCTAssertEqual(started(library: lib, scene: "custom-gone").first?.shot, .myStage, "a deleted starting look falls back")
        XCTAssertEqual(started(library: lib).first?.transition, .cut, "the first is a hard cut (R62.3)")
    }

    // Spec: studio-recording R38.3, R65.3
    func testARecordTakeStartsOnTheArrangementWhateverTheLookIs() {
        let lib = ShotLibrary(saved: [custom("custom-p", [.activeSpeaker]), custom("custom-c", [.myCamera])])
        for look in ["custom-p", "custom-c", ShotBuiltIns.activeSpeakerID] {
            let s = started(.record, library: lib, scene: look)
            XCTAssertEqual(s.first?.shot, recordShot(s.director), look)
        }
    }

    // Spec: studio-recording R38.3
    func testTheStartingLookFollowsTheSettingBeforeAMeetingButNotDuringOne() {
        let lib = ShotLibrary(saved: [custom("custom-a", [.myCamera])])
        var before = started(library: lib).director
        XCTAssertEqual(before.handle(.startingSceneChanged("custom-a"))?.shot, .design(lib.design("custom-a")!))
        var live = started(library: lib, meetingLive: true).director
        XCTAssertNil(live.handle(.startingSceneChanged("custom-a")), "it only changes the next meeting")
    }

    // MARK: Scenes (R41.2, R60.8)

    // Spec: studio-recording R60.8, R41.2
    func testScenesOffFollowsSharing() {
        var d = started(meetingLive: true).director
        guard let off = d.handle(.scenesSwitched(false))?.shot else { return XCTFail("off cuts to the built-in Share + camera") }
        XCTAssertEqual(off.design.id, ShotBuiltIns.shareCameraID, "Share + camera is Me when nobody shares")
        XCTAssertEqual(d.state.tiles, [], "nothing to switch with Scenes off")
        guard let again = started(scenes: false).first?.shot else { return XCTFail("a program starts on it too") }
        XCTAssertEqual(again.design.id, ShotBuiltIns.shareCameraID)
        // Whatever is asked for stays on it.
        XCTAssertEqual(d.handle(.cutRequested(.refine(.everyone), now: 1))?.shot, off)
    }

    // Spec: studio-recording R41.2
    func testScenesOnLeavesTheLivePictureAloneInAMeeting() {
        var d = started(scenes: false, meetingLive: true).director
        XCTAssertNil(d.handle(.scenesSwitched(true)), "nothing jumps")
        var idle = started(scenes: false).director
        XCTAssertEqual(idle.handle(.scenesSwitched(true))?.shot, .myStage, "before a meeting it goes back to the starting scene")
    }

    // MARK: The library (R33.5, R41.5)

    // Spec: studio-recording R41.5
    func testTheSceneOnAirFollowsItsSavedVersionOrCutsToMyStage() {
        let a = custom("custom-a", [.myCamera])
        var d = started(library: ShotLibrary(saved: [a]), scene: "custom-a").director
        var edited = a; edited.name = "Edited"
        let saved = ShotLibrary(saved: [edited])
        let decision = d.handle(.libraryChanged(saved))
        XCTAssertEqual(decision?.shot, .design(saved.design("custom-a")!))
        XCTAssertEqual(decision?.reason, "edited")
        let gone = d.handle(.libraryChanged(ShotLibrary()))
        XCTAssertEqual(gone?.shot, .myStage)
        XCTAssertEqual(gone?.reason, "deleted")
        var other = started().director
        XCTAssertNil(other.handle(.libraryChanged(ShotLibrary())), "a built-in shot on air is not touched")
    }

    // Spec: studio-recording R41.5, R61
    func testARecordTakesArrangementIsNotInTheLibrary() {
        var d = started(.record).director
        XCTAssertNil(d.handle(.libraryChanged(ShotLibrary())))
    }

    // MARK: Share ended (R30.8)

    // Spec: studio-recording R30.8
    func testASharedShotCutsAwayWhenTheShareEnds() {
        let share: Shot = .shareAndCamera(personID: nil, corner: corner, widthFraction: 0.25)
        var d = started(meetingLive: true).director
        _ = d.handle(.cutRequested(.refine(share), now: 1))
        let cut = d.handle(.shareEnded(otherPeople: 2, now: 2))
        XCTAssertEqual(cut?.shot, .activeSpeaker)
        XCTAssertEqual(cut?.reason, ShareEndRules.timelineReason)
        XCTAssertEqual(d.state.switcher.notice?.kind, .info, "the panel says so in one line")

        var alone = started(meetingLive: true).director
        _ = alone.handle(.cutRequested(.refine(share), now: 1))
        XCTAssertEqual(alone.handle(.shareEnded(otherPeople: 0, now: 2))?.shot, .myStage, "alone there is nobody to be the active speaker")

        for other in [Shot.activeSpeaker, .everyone, .myStage, .onePerson(4), .sideBySide(4, 5)] {
            var d2 = started(meetingLive: true).director
            _ = d2.handle(.cutRequested(.refine(other), now: 1))
            XCTAssertNil(d2.handle(.shareEnded(otherPeople: 2, now: 2)), "\(other)")
        }
    }

    // MARK: Record mode ignores scenes (R61, R65.3)

    // Spec: studio-recording R65.3
    func testRecordModeIgnoresSceneCuts() {
        var d = started(.record).director
        let on = d.state.shot
        XCTAssertNil(d.handle(.cutRequested(.refine(.everyone), now: 1)))
        XCTAssertNil(d.handle(.cutRequested(.hotCut(tileID: "myStage"), now: 1)))
        XCTAssertNil(d.handle(.scenesSwitched(false)), "the Scenes switch changes nothing in a take")
        XCTAssertEqual(d.state.shot, on)
        XCTAssertEqual(d.state.switcher.back, [], "and remembers no cuts")
    }

    // Spec: studio-recording R65.3
    func testRecordModeFollowsTheCombinationAndTheArrangement() {
        var d = started(.record).director
        let one = d.state.shot
        let withScreen = d.handle(.comboChanged(RecordCombo(twoCameras: false, screen: true)))
        XCTAssertNotNil(withScreen)
        XCTAssertNotEqual(withScreen?.shot, one)
        XCTAssertNil(d.handle(.comboChanged(RecordCombo(twoCameras: false, screen: true))), "nothing changed")
        let design = d.state.shot.design
        XCTAssertEqual(design.boxes.count, 2, "the Screen piece and Camera 1")
    }

    // Spec: studio-recording R65.3
    func testRecordModeKeepsItsShotWhileScenesAreSwitched() {
        var d = started(.record, scenes: true).director
        let shot = d.state.shot
        XCTAssertNil(d.handle(.scenesSwitched(false)))
        XCTAssertEqual(d.state.shot, shot)
    }

    // MARK: One session mode (R65.1)

    // Spec: studio-recording R65.1, R65.3
    func testARecordTakeStartedFromAPreviewMadeProgramBeginsOnTheArrangement() {
        // Home made the program while the mode was Meeting (the old flow: the phase was not Record yet).
        var d = started(.meeting).director
        XCTAssertNotEqual(d.state.shot, recordShot(d), "the preview began on the meeting's starting scene")
        // Home's switch goes to Record; then Start and the take begin.
        let switched = d.handle(.modeChanged(.record))
        XCTAssertEqual(switched?.shot, recordShot(d), "mode change mid-preview re-decides at once")
        XCTAssertNil(d.handle(.takeStarted), "and the take finds it already there")
        XCTAssertEqual(d.state.shot, recordShot(d))
    }

    // Spec: studio-recording R65.1
    func testAProgramMadeByHomesPreviewInRecordModeStartsOnTheArrangement() {
        let s = started(.record)
        XCTAssertEqual(s.first?.shot, recordShot(s.director))
    }

    // Spec: studio-recording R65.1
    func testAModeChangeBeforeAMeetingGoesBackToTheStartingScene() {
        var d = started(.record).director
        XCTAssertEqual(d.handle(.modeChanged(.meeting))?.shot, .myStage)
        XCTAssertNil(d.handle(.modeChanged(.meeting)), "no change")
    }

    // Spec: studio-recording R65.1
    func testTheModeIsHeldWhileAMeetingIsLive() {
        var d = started(.meeting, meetingLive: true).director
        XCTAssertNil(d.handle(.modeChanged(.record)), "a live meeting is not recut by a mode change")
    }

    // Spec: studio-recording R61.5, R65.3
    func testDraggingAPieceOnHomesPreviewWithNoTakeRedrawsTheProgram() {
        var d = started(.record).director
        _ = d.handle(.comboChanged(RecordCombo(twoCameras: false, screen: true)))   // R119: one camera alone has nothing to drag
        let moved = RecordArrangement().setting(.camera1, UnitRect(x: 0.1, y: 0.2, w: 0.3, h: 0.3), d.state.combo)
        let decision = d.handle(.arrangementChanged(moved))
        guard let design = decision?.shot.design else { return XCTFail("the preview shows the new arrangement") }
        XCTAssertEqual(design.boxes.first { $0.role == .mainCamera }?.rect, UnitRect(x: 0.1, y: 0.2, w: 0.3, h: 0.3))
        XCTAssertEqual(d.state.shot, decision?.shot)
        // In a meeting the arrangement is not a scene: nothing changes.
        var meeting = started(.meeting).director
        XCTAssertNil(meeting.handle(.arrangementChanged(moved)))
    }

    // Spec: studio-recording R65.2
    func testNothingIsDecidedWithoutAProgram() {
        var d = ProgramDirector()
        _ = d.handle(.modeChanged(.record))
        XCTAssertNil(d.handle(.arrangementChanged(RecordArrangement().setting(.camera1, UnitRect(x: 0, y: 0, w: 0.2, h: 0.2), d.state.combo))))
        XCTAssertNil(d.handle(.comboChanged(RecordCombo(twoCameras: false, screen: true))))
        XCTAssertNotNil(d.handle(.programStarted), "the first decision uses everything sent before")
    }

    // Spec: studio-recording R65.2
    func testStoppingTheProgramForgetsTheMeeting() {
        var d = started(meetingLive: true).director
        _ = d.handle(.cutRequested(.refine(.everyone), now: 1))
        _ = d.handle(.autoTick(room(others: [ana], share: 10), now: 2))
        _ = d.handle(.programStopped)
        XCTAssertEqual(d.state.shot, .myStage)
        XCTAssertEqual(d.state.switcher, SwitcherState())
        XCTAssertEqual(d.state.room, DirectorRoom())
    }

    // MARK: The switcher, with no panel (R35, R65.5)

    // Spec: studio-recording R35.2, R65.5
    func testAClickLinesUpAndReturnCuts() {
        var d = started(meetingLive: true).director
        _ = d.handle(.autoTick(room(others: [ana, ben]), now: 1))
        XCTAssertNil(d.handle(.cutRequested(.lineUp(tileID: "one-10"), now: 1)))
        XCTAssertEqual(d.state.switcher.next, .onePerson(10))
        XCTAssertTrue(d.state.tiles.first { $0.id == "one-10" }?.isQueued == true)
        let cut = d.handle(.cutRequested(.take(.cut), now: 2))
        XCTAssertEqual(cut, .init(shot: .onePerson(10), transition: .cut, reason: nil))
        let fadeBack = d.handle(.cutRequested(.back, now: 3))
        XCTAssertEqual(fadeBack?.shot, .myStage)
        XCTAssertNil(d.handle(.cutRequested(.take(.fade), now: 4)), "nothing lined up")
    }

    // Spec: studio-recording R35.6, R65.5
    func testASharerIsLinedUpByTheClockWithNoPanelAndNeverCut() {
        var d = started(meetingLive: true).director
        XCTAssertNil(d.handle(.autoTick(room(others: [ana, ben], share: 10), now: 1)))
        XCTAssertEqual(d.state.switcher.next, .shareAndCamera(personID: 10, corner: corner, widthFraction: DirectorRules.defaultWidthFraction))
        XCTAssertEqual(d.state.switcher.notice?.kind, .sharing)
        XCTAssertEqual(d.state.sharerID, 10)
        XCTAssertEqual(d.state.shot, .myStage, "never cut")
        // The same look again changes nothing.
        let before = d.state
        _ = d.handle(.autoTick(room(others: [ana, ben], share: 10), now: 1))
        XCTAssertEqual(d.state, before)
    }

    // Spec: studio-recording R35.6
    func testShareStartedEventLinesUpTheSharer() {
        var d = started(meetingLive: true).director
        _ = d.handle(.autoTick(room(others: [ana, ben]), now: 1))
        XCTAssertNil(d.handle(.shareStarted(sharer: 10, name: "Ana", now: 2)))
        XCTAssertEqual(d.state.switcher.notice?.text, "Ana started sharing \u{00B7} \u{23CE} to cut")
    }

    // Spec: studio-recording R35.9, R65.5
    func testALinedUpShotThatLosesItsSourceClearsWithAReasonAndFadesAway() {
        var d = started(meetingLive: true).director
        _ = d.handle(.autoTick(room(others: [ana, ben]), now: 1))
        _ = d.handle(.cutRequested(.lineUp(tileID: "one-11"), now: 1))
        _ = d.handle(.autoTick(room(others: [ana]), now: 2))
        XCTAssertNil(d.state.switcher.next)
        XCTAssertEqual(d.state.switcher.notice?.text, "Ben left \u{00B7} Next cleared")
        _ = d.handle(.autoTick(room(others: [ana]), now: 2 + SwitcherRules.noticeSeconds + 1))
        XCTAssertNil(d.state.switcher.notice)
    }

    // Spec: studio-recording R35.5
    func testAutoPausesOnAManualCutAndResumeGoesBackToTheSpeaker() {
        var d = started(meetingLive: true).director
        _ = d.handle(.autoTick(room(others: [ana, ben]), now: 1))
        let on = d.handle(.cutRequested(.toggleAuto, now: 1))
        XCTAssertEqual(on, .init(shot: .activeSpeaker, transition: .fade, reason: nil))
        XCTAssertEqual(d.state.switcher.auto, .on)
        _ = d.handle(.cutRequested(.hotCut(tileID: "one-10"), now: 2))
        XCTAssertEqual(d.state.switcher.auto, .paused)
        XCTAssertEqual(d.handle(.cutRequested(.resumeAuto, now: 3))?.shot, .activeSpeaker)
        XCTAssertEqual(d.state.switcher.auto, .on)
    }

    // Spec: studio-recording R35.6
    func testSKeyLinesUpTheSharerThenCuts() {
        var d = started(meetingLive: true).director
        _ = d.handle(.autoTick(room(others: [ana, ben], share: 10), now: 1))
        _ = d.handle(.cutRequested(.take(.cut), now: 2))   // Next holds the sharer: Return cuts to it
        XCTAssertTrue(d.state.shot.isShareScene, "on the share")
        XCTAssertEqual(d.state.shot.cast.sharer, 10)
    }

    // Spec: studio-recording R20.3
    func testACornerChangeRefinesTheSceneOnAirWithoutHistory() {
        var d = started(meetingLive: true).director
        let a: Shot = .shareAndCamera(personID: nil, corner: .bottomRight, widthFraction: 0.25)
        let b: Shot = .shareAndCamera(personID: nil, corner: .topLeft, widthFraction: 0.25)
        _ = d.handle(.cutRequested(.refine(a), now: 1))
        XCTAssertEqual(d.handle(.cutRequested(.refine(b), now: 2))?.shot, b)
        XCTAssertEqual(d.state.switcher.back, [])
    }

    // MARK: Stage S15: the host's own slide, alone

    func testOwnSlideAloneIsTheScreenOnlyShotAndBackAgain() {
        var d = started(.record).director
        _ = d.handle(.comboChanged(RecordCombo(twoCameras: false, screen: true)))
        let before = d.state.shot
        let alone = d.handle(.ownSlideLookChanged(.alone))
        XCTAssertEqual(alone?.shot, .design(RecordArrangementRules.screenOnlyDesign()))
        XCTAssertEqual(alone?.shot.design.boxes.map(\.role), [.share])
        XCTAssertNil(d.handle(.ownSlideLookChanged(.alone)))   // nothing changes twice
        let back = d.handle(.ownSlideLookChanged(.off))
        XCTAssertEqual(back?.shot, before)
    }

    func testOwnSlideWithCameraIsAlwaysTheCornerLookWhateverWasPickedBefore() {
        var d = started(.record).director
        _ = d.handle(.comboChanged(RecordCombo(twoCameras: false, screen: false)))   // the layouts show the camera alone
        let with = d.handle(.ownSlideLookChanged(.withCamera))
        XCTAssertEqual(with?.shot, .design(RecordArrangementRules.screenWithCameraDesign()))
        XCTAssertEqual(Set(with?.shot.design.boxes.map(\.role) ?? []), [.share, .mainCamera])
    }
}
