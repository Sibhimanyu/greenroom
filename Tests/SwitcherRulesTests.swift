import XCTest

// Spec: studio-recording R35, the Studio panel as a switcher: Next and Recording, cut, fade, back, Auto,
// the smart queue and what clears Next.
final class SwitcherRulesTests: XCTestCase {
    private typealias R = SwitcherRules
    private let ana = PanelPerson(id: 10, name: "Ana")
    private let ben = PanelPerson(id: 11, name: "Ben")
    private let share: Shot = .shareAndCamera(personID: 10, corner: .bottomRight, widthFraction: 0.25)

    private func state(next: Shot? = nil, back: [Shot] = [], auto: AutoMode = .off) -> SwitcherState {
        var s = SwitcherState()
        s.next = next; s.back = back; s.auto = auto
        return s
    }

    // MARK: Lining up

    // Spec: studio-recording R35.2
    func testClickingAShotLinesItUpAndClickingItAgainTakesItOut() {
        var s = R.lineUp(.onePerson(10), in: SwitcherState(), live: .myStage)
        XCTAssertEqual(s.next, .onePerson(10))
        s = R.lineUp(.onePerson(11), in: s, live: .myStage)
        XCTAssertEqual(s.next, .onePerson(11), "a second click replaces Next")
        s = R.lineUp(.onePerson(11), in: s, live: .myStage)
        XCTAssertNil(s.next, "the tile already in Next un-queues it")
    }

    // Spec: studio-recording R35.2
    func testTheShotOnAirIsNeverLinedUp() {
        let s = R.lineUp(.myStage, in: SwitcherState(), live: .myStage)
        XCTAssertNil(s.next)
        let kept = R.lineUp(.myStage, in: state(next: .everyone), live: .myStage)
        XCTAssertEqual(kept.next, .everyone, "clicking the live tile leaves what is lined up")
    }

    // Spec: studio-recording R35.2
    func testALinedUpShotRemembersWhoAndWhichCamerasWereOn() {
        let s = R.lineUp(.sideBySide(10, 11), in: SwitcherState(), live: .myStage, names: [10: "Ana", 11: "Ben"], camerasOn: [10, 99])
        XCTAssertEqual(s.nextCameras, [10], "only the people in the shot")
        XCTAssertEqual(s.nextNames[11], "Ben")
    }

    // MARK: Cut and fade

    // Spec: studio-recording R35.2
    func testReturnCutsNextOntoTheRecordingAndEmptiesNext() {
        let r = R.take(.cut, queued: .onePerson(10), in: state(next: .onePerson(10)), live: .myStage, now: 5)
        XCTAssertEqual(r.cut, SwitcherCut(shot: .onePerson(10), transition: .cut))
        XCTAssertNil(r.state.next)
        XCTAssertEqual(r.state.back, [.myStage])
    }

    // Spec: studio-recording R35.2
    func testCutWithNothingLinedUpDoesNothing() {
        let r = R.take(.cut, queued: nil, in: SwitcherState(), live: .myStage, now: 5)
        XCTAssertNil(r.cut)
        XCTAssertEqual(r.state, SwitcherState())
    }

    // Spec: studio-recording R35.4
    func testFadeIsTheSameWithTheCrossFade() {
        let r = R.take(.fade, queued: .everyone, in: state(next: .everyone), live: .myStage, now: 5)
        XCTAssertEqual(r.cut, SwitcherCut(shot: .everyone, transition: .fade))
    }

    // Spec: studio-recording R35.2
    func testNextThatIsAlreadyOnAirJustClears() {
        let r = R.take(.cut, queued: .myStage, in: state(next: .myStage), live: .myStage, now: 5)
        XCTAssertNil(r.cut)
        XCTAssertNil(r.state.next)
    }

    // Spec: studio-recording R35.2
    func testAHotCutSkipsNextAndKeepsWhatIsLinedUp() {
        let r = R.hotCut(to: .everyone, in: state(next: .onePerson(10)), live: .myStage, now: 5)
        XCTAssertEqual(r.cut, SwitcherCut(shot: .everyone, transition: .cut))
        XCTAssertEqual(r.state.next, .onePerson(10))
        let same = R.hotCut(to: .onePerson(10), in: state(next: .onePerson(10)), live: .myStage, now: 5)
        XCTAssertNil(same.state.next, "cutting to the lined-up shot empties Next")
        XCTAssertNil(R.hotCut(to: .myStage, in: SwitcherState(), live: .myStage, now: 5).cut)
    }

    // MARK: Back

    // Spec: studio-recording R35.3
    func testBackReturnsToTheShotBeforeAsAHotCut() {
        let a = R.take(.cut, queued: .everyone, in: state(next: .everyone), live: .myStage, now: 1)
        let b = R.goBack(in: a.state, live: .everyone, available: { $0 }, now: 2)
        XCTAssertEqual(b.cut, SwitcherCut(shot: .myStage, transition: .cut))
        XCTAssertTrue(b.state.back.isEmpty)
    }

    // Spec: studio-recording R35.3
    func testBackWalksFurtherAndStopsWhenThereIsNothing() {
        var s = state(back: [.myStage, .everyone])
        let first = R.goBack(in: s, live: .onePerson(10), available: { $0 }, now: 1)
        XCTAssertEqual(first.cut?.shot, .everyone)
        s = first.state
        let second = R.goBack(in: s, live: .everyone, available: { $0 }, now: 2)
        XCTAssertEqual(second.cut?.shot, .myStage)
        let third = R.goBack(in: second.state, live: .myStage, available: { $0 }, now: 3)
        XCTAssertNil(third.cut)
    }

    // Spec: studio-recording R35.3
    func testBackSkipsShotsThatAreGoneAndTheOneOnAir() {
        let s = state(back: [.myStage, .onePerson(99), .everyone])
        let r = R.goBack(in: s, live: .everyone, available: { shot in shot == .onePerson(99) ? nil : shot }, now: 1)
        XCTAssertEqual(r.cut?.shot, .myStage, "Everyone is on air and 99 left")
    }

    // Spec: studio-recording R35.3
    func testBackKeepsAtMostEightCutsAndNoRepeats() {
        var s = SwitcherState()
        var live = Shot.onePerson(1)
        for i in 2...14 {
            let next = Shot.onePerson(UInt32(i))
            s = R.take(.cut, queued: next, in: R.lineUp(next, in: s, live: live), live: live, now: Double(i)).state
            live = next
        }
        XCTAssertEqual(s.back.count, R.historyLimit)
        XCTAssertEqual(s.back.last, .onePerson(13))
    }

    // MARK: Auto

    // Spec: studio-recording R35.5
    func testAutoStartsOffSoTheDefaultRecordingIsTodays() {
        XCTAssertEqual(SwitcherState().auto, .off)
    }

    // Spec: studio-recording R35.5
    func testTurningAutoOnCutsToActiveSpeakerWithAFade() {
        let r = R.toggleAuto(in: SwitcherState(), live: .myStage, now: 1)
        XCTAssertEqual(r.state.auto, .on)
        XCTAssertEqual(r.cut, SwitcherCut(shot: .activeSpeaker, transition: .fade))
        let already = R.toggleAuto(in: SwitcherState(), live: .activeSpeaker, now: 1)
        XCTAssertEqual(already.state.auto, .on)
        XCTAssertNil(already.cut)
        let off = R.toggleAuto(in: r.state, live: .activeSpeaker, now: 2)
        XCTAssertEqual(off.state.auto, .off)
        XCTAssertNil(off.cut)
    }

    // Spec: studio-recording R35.5
    func testAManualCutAwayFromActiveSpeakerPausesAuto() {
        let r = R.take(.cut, queued: .everyone, in: state(next: .everyone, auto: .on), live: .activeSpeaker, now: 1)
        XCTAssertEqual(r.state.auto, .paused)
        let hot = R.hotCut(to: .onePerson(10), in: state(auto: .on), live: .activeSpeaker, now: 1)
        XCTAssertEqual(hot.state.auto, .paused)
    }

    // Spec: studio-recording R35.5
    func testAutoOffStaysOffAndACutToActiveSpeakerKeepsItOn() {
        XCTAssertEqual(R.hotCut(to: .everyone, in: state(auto: .off), live: .activeSpeaker, now: 1).state.auto, .off)
        XCTAssertEqual(R.hotCut(to: .activeSpeaker, in: state(auto: .on), live: .everyone, now: 1).state.auto, .on)
        XCTAssertEqual(R.hotCut(to: .activeSpeaker, in: state(auto: .paused), live: .everyone, now: 1).state.auto, .on,
                       "a manual cut to what Auto shows resumes it")
    }

    // Spec: studio-recording R35.5
    func testResumeCutsBackToActiveSpeakerNeverByItself() {
        let paused = state(auto: .paused)
        let r = R.resume(in: paused, live: .everyone, now: 12)
        XCTAssertEqual(r.state.auto, .on)
        XCTAssertEqual(r.cut?.shot, .activeSpeaker)
        // Time alone never resumes: the pill waits for the press (no automatic surprises).
        XCTAssertEqual(R.expire(paused, now: 1_000).auto, .paused)
    }

    // Spec: studio-recording R35.5
    func testAShotThatFollowsTheSpeakerIsWhatAutoShows() {
        XCTAssertEqual(R.programChanged(to: .everyone, in: state(auto: .on)).auto, .paused)
        XCTAssertEqual(R.programChanged(to: .activeSpeaker, in: state(auto: .paused)).auto, .on)
        XCTAssertEqual(R.programChanged(to: .everyone, in: state(auto: .off)).auto, .off)
    }

    // MARK: Someone starts sharing

    // Spec: studio-recording R35.6
    func testASharerLinesTheirShotUpWithABannerAndNeverCuts() {
        let s = R.observeShare(sharer: 10, name: "Ana", shot: share, in: SwitcherState(), live: .myStage, now: 100)
        XCTAssertEqual(s.next, share)
        XCTAssertEqual(s.notice?.kind, .sharing)
        XCTAssertEqual(s.notice?.text, "Ana started sharing \u{00B7} \u{23CE} to cut")
        XCTAssertEqual(s.notice?.until, 108, "the banner fades after 8 seconds")
        XCTAssertEqual(s.knownSharer, 10)
    }

    // Spec: studio-recording R35.6
    func testTheBannerComesOnceNotEveryLook() {
        var s = R.observeShare(sharer: 10, name: "Ana", shot: share, in: SwitcherState(), live: .myStage, now: 100)
        s = R.expire(s, now: 109)
        XCTAssertNil(s.notice)
        s = R.observeShare(sharer: 10, name: "Ana", shot: share, in: s, live: .myStage, now: 110)
        XCTAssertNil(s.notice, "the same share is not news again")
    }

    // Spec: studio-recording R35.6
    func testSomethingAlreadyLinedUpIsNotTakenOver() {
        let s = R.observeShare(sharer: 10, name: "Ana", shot: share, in: state(next: .everyone), live: .myStage, now: 100)
        XCTAssertEqual(s.next, .everyone)
        XCTAssertEqual(s.notice?.text, "Ana started sharing \u{00B7} S to line it up")
    }

    // Spec: studio-recording R35.6
    func testNoBannerWhenTheRecordingIsAlreadyOnAShare() {
        let s = R.observeShare(sharer: 10, name: "Ana", shot: share, in: SwitcherState(), live: share, now: 100)
        XCTAssertNil(s.next)
        XCTAssertNil(s.notice)
        XCTAssertEqual(s.knownSharer, 10)
    }

    // Spec: studio-recording R35.6
    func testTheShareEndingClearsItsBanner() {
        var s = R.observeShare(sharer: 10, name: "Ana", shot: share, in: SwitcherState(), live: .myStage, now: 100)
        s = R.observeShare(sharer: nil, name: nil, shot: nil, in: s, live: .myStage, now: 103)
        XCTAssertNil(s.notice)
        XCTAssertNil(s.knownSharer)
        XCTAssertEqual(s.sharerName, "Ana", "kept to say who stopped")
    }

    // Spec: studio-recording R35.6
    func testSLinesTheSharerUpAndTwiceCuts() {
        let first = R.sharerKey(sharerShot: share, in: SwitcherState(), live: .myStage, now: 1)
        XCTAssertEqual(first.state.next, share)
        XCTAssertNil(first.cut)
        let second = R.sharerKey(sharerShot: share, in: first.state, live: .myStage, now: 2)
        XCTAssertEqual(second.cut, SwitcherCut(shot: share, transition: .cut))
        XCTAssertNil(second.state.next)
        XCTAssertNil(R.sharerKey(sharerShot: nil, in: SwitcherState(), live: .myStage, now: 1).cut, "no share: the key does nothing")
    }

    // Spec: studio-recording R35.7
    func testWhenALiveShareEndsTheLineSaysSo() {
        var s = R.observeShare(sharer: 10, name: "Ana", shot: share, in: SwitcherState(), live: .myStage, now: 100)
        s = R.observeShare(sharer: nil, name: nil, shot: nil, in: s, live: share, now: 150)
        s = R.shareEnded(backTo: .activeSpeaker, in: s, now: 150)
        XCTAssertEqual(s.notice?.text, "Ana stopped sharing \u{00B7} back to Active speaker")
        XCTAssertEqual(s.notice?.kind, .info)
        let unnamed = R.shareEnded(backTo: .myStage, in: SwitcherState(), now: 1)
        XCTAssertEqual(unnamed.notice?.text, "The share ended \u{00B7} back to My stage")
    }

    // Spec: studio-recording R35.7
    func testTheCutBackResumesAutoThatTheShareHadPaused() {
        let s = R.shareEnded(backTo: .activeSpeaker, in: state(auto: .paused), now: 1)
        XCTAssertEqual(s.auto, .on)
    }

    // MARK: Clearing Next

    // Spec: studio-recording R35.9
    func testNextClearsWhenItsPersonLeavesAndSaysWho() {
        let queued = R.lineUp(.onePerson(11), in: SwitcherState(), live: .myStage, names: [11: "Ben"], camerasOn: [11])
        let r = R.reconcile(queued, queuedIsOffered: false, queuedIsLive: false, others: [ana], shareExists: false, now: 10)
        XCTAssertNil(r.next)
        XCTAssertEqual(r.notice?.text, "Ben left \u{00B7} Next cleared")
        XCTAssertEqual(r.notice?.until, 18)
    }

    // Spec: studio-recording R35.9
    func testNextClearsWhenACameraGoesOffAfterBeingLinedUp() {
        let queued = R.lineUp(.onePerson(10), in: SwitcherState(), live: .myStage, names: [10: "Ana"], camerasOn: [10])
        var off = ana; off.cameraOn = false
        let r = R.reconcile(queued, queuedIsOffered: true, queuedIsLive: false, others: [off, ben], shareExists: false, now: 10)
        XCTAssertNil(r.next)
        XCTAssertEqual(r.notice?.text, "Ana's camera went off \u{00B7} Next cleared")
    }

    // Spec: studio-recording R35.9
    func testALinedUpCameraOffTileStaysWhenItWasOffAlready() {
        var off = ana; off.cameraOn = false
        let queued = R.lineUp(.onePerson(10), in: SwitcherState(), live: .myStage, names: [10: "Ana"], camerasOn: [])
        let r = R.reconcile(queued, queuedIsOffered: true, queuedIsLive: false, others: [off], shareExists: false, now: 10)
        XCTAssertEqual(r.next, .onePerson(10), "a name card was lined up on purpose")
    }

    // Spec: studio-recording R35.9
    func testNextClearsWhenTheShareEnds() {
        let queued = R.lineUp(share, in: SwitcherState(), live: .myStage, names: [10: "Ana"])
        let r = R.reconcile(queued, queuedIsOffered: true, queuedIsLive: false, others: [ana], shareExists: false, now: 10)
        XCTAssertNil(r.next)
        XCTAssertEqual(r.notice?.text, "The share ended \u{00B7} Next cleared")
    }

    // Spec: studio-recording R35.9, R32.2
    func testAShotHiddenBecauseAnotherTileLooksTheSameStaysLinedUp() {
        let queued = R.lineUp(.sideBySide(10, 11), in: SwitcherState(), live: .myStage, names: [10: "Ana", 11: "Ben"])
        let r = R.reconcile(queued, queuedIsOffered: true, queuedIsLive: false, others: [ana, ben], shareExists: false, now: 10)
        XCTAssertEqual(r.next, .sideBySide(10, 11), "R32.2 dropped its tile, but its twin stands for it")
        XCTAssertNil(r.notice)
    }

    // Spec: studio-recording R35.9
    func testNextClearsQuietlyWhenItIsOnAirAndWithAReasonWhenNoTileIsLeft() {
        let queued = state(next: .everyone)
        XCTAssertNil(R.reconcile(queued, queuedIsOffered: true, queuedIsLive: true, others: [ana], shareExists: false, now: 1).next)
        XCTAssertNil(R.reconcile(queued, queuedIsOffered: true, queuedIsLive: true, others: [ana], shareExists: false, now: 1).notice)
        let gone = R.reconcile(queued, queuedIsOffered: false, queuedIsLive: false, others: [ana], shareExists: false, now: 1)
        XCTAssertNil(gone.next)
        XCTAssertEqual(gone.notice?.text, "That scene is no longer available \u{00B7} Next cleared")
    }

    // Spec: studio-recording R35.9
    func testTheShotListChangingUnderNextLeavesItAlone() {
        let queued = R.lineUp(.onePerson(10), in: SwitcherState(), live: .myStage, names: [10: "Ana"], camerasOn: [10])
        let r = R.reconcile(queued, queuedIsOffered: true, queuedIsLive: false, others: [ana, ben, PanelPerson(id: 12, name: "Cy")],
                            shareExists: false, now: 10)
        XCTAssertEqual(r, queued)
    }

    // Spec: studio-recording R35.10
    func testALinedUpShotNeverCarriesToTheNextMeeting() {
        XCTAssertEqual(R.fresh, SwitcherState())
    }

    // MARK: Tiles know which one is queued

    // Spec: studio-recording R35.2, R32.2
    func testTheQueuedTileIsMarkedAndTheTwinStandsInForAHiddenShot() {
        let tiles = ShotTileRules.tiles(others: [ana, ben], owner: PanelPerson(id: SpeakerDwell.owner, name: "Me"), share: nil,
                                        recentSpeakers: [10, 11], live: .myStage, queued: .onePerson(11),
                                        corner: .bottomRight, widthFraction: 0.25)
        XCTAssertEqual(tiles.filter(\.isQueued).map(\.shot), [.onePerson(11)])
        // Side by side Ana + Ben is the same picture as Everyone with two people: the queued one lights Everyone.
        let twin = ShotTileRules.tiles(others: [ana, ben], owner: PanelPerson(id: SpeakerDwell.owner, name: "Me"), share: nil,
                                       recentSpeakers: [10, 11], live: .myStage, queued: .sideBySide(10, 11),
                                       corner: .bottomRight, widthFraction: 0.25)
        XCTAssertEqual(twin.filter(\.isQueued).count, 1)
    }

    // MARK: Words

    // Spec: studio-recording R35.11
    func testTheRecordingMonitorsLabelsAndTags() {
        XCTAssertEqual(R.monitorLabel(recording: true, paused: false, saving: false), .recording)
        XCTAssertEqual(R.monitorLabel(recording: true, paused: true, saving: false), .paused)
        XCTAssertEqual(R.monitorLabel(recording: false, paused: false, saving: false), .startsOn)
        XCTAssertEqual(R.monitorLabel(recording: true, paused: false, saving: true), .saving)
        XCTAssertEqual(R.liveTag(.recording), "REC")
        XCTAssertEqual(R.liveTag(.startsOn), "Starts here")
        XCTAssertEqual(R.liveTag(.paused), "Paused")
    }

    // Spec: studio-recording R35.12
    func testVoiceOverSpeaksShotsAndTheCutButton() {
        XCTAssertEqual(R.tileSpoken(label: "Ana's screen + Ana", key: 4, isLive: true, isQueued: false, monitor: .recording),
                       "Scene 4, Ana's screen plus Ana, recording now")
        XCTAssertEqual(R.tileSpoken(label: "Everyone", key: 2, isLive: false, isQueued: true, monitor: .recording),
                       "Scene 2, Everyone, lined up next")
        XCTAssertEqual(R.tileSpoken(label: "Everyone", key: nil, isLive: false, isQueued: false, monitor: .recording), "Scene, Everyone")
        XCTAssertEqual(R.cutHint(nextLabel: "Active speaker"), "Cut to Active speaker")
        XCTAssertEqual(R.cutHint(nextLabel: nil), "Line up a scene to cut")
    }

    // Spec: studio-recording R35.1
    func testTheTimer() {
        XCTAssertEqual(R.timer(seconds: 724), "12:04")
        XCTAssertEqual(R.timer(seconds: 5), "0:05")
        XCTAssertEqual(R.timer(seconds: 3729), "1:02:09")
        XCTAssertEqual(R.timer(seconds: -3), "0:00")
    }

    // MARK: Keys

    // Spec: studio-recording R35.2
    func testTheKeys() {
        typealias P = RecordingPanelRules
        func key(_ c: String?, _ code: UInt16, shift: Bool = false, chord: Bool = false) -> P.PanelKey? {
            P.panelKey(characters: c, keyCode: code, holdsChordModifier: chord, shift: shift)
        }
        XCTAssertEqual(key("3", 20), .queue(3))
        XCTAssertEqual(key("!", 18, shift: true), .hotCut(1), "Shift + 1 types an exclamation mark; the key code decides")
        XCTAssertEqual(key("(", 25, shift: true), .hotCut(9))
        XCTAssertEqual(key("\r", 36), .cut)
        XCTAssertEqual(key("\u{3}", 76), .cut, "the keypad's Enter")
        XCTAssertEqual(key("f", 3), .fade)
        XCTAssertEqual(key("F", 3, shift: true), .fade)
        XCTAssertEqual(key("a", 0), .toggleAuto)
        XCTAssertEqual(key("s", 1), .queueSharer)
        XCTAssertEqual(key("b", 11), .back)
        XCTAssertEqual(key("\u{7F}", 51), .back)
        XCTAssertEqual(key("?", 44, shift: true), .keyMap)
        XCTAssertNil(key("f", 3, chord: true), "Command-F is someone else's")
        XCTAssertNil(key("1", 18, shift: true, chord: true))
        XCTAssertNil(key("x", 7))
        XCTAssertNil(key("0", 29))
    }

    // Spec: studio-recording R35.13
    func testTheKeyMapNamesEveryKey() {
        XCTAssertEqual(RecordingPanelRules.keyMap.count, 8)
        XCTAssertTrue(RecordingPanelRules.keyMap.allSatisfy { !$0.keys.isEmpty && !$0.does.isEmpty })
    }

    // MARK: Layout

    // Spec: studio-recording R35.13
    func testResponsiveLayout() {
        XCTAssertTrue(R.monitorsStack(width: 360))
        XCTAssertTrue(R.monitorsStack(width: 379))
        XCTAssertFalse(R.monitorsStack(width: 380))
        XCTAssertEqual(R.gridColumns(width: 360), 2)
        XCTAssertEqual(R.gridColumns(width: 560), 2)
        XCTAssertEqual(R.gridColumns(width: 700), 3)
        XCTAssertFalse(R.sectionBeside(width: 900))
        XCTAssertTrue(R.sectionBeside(width: 901))
    }
}
