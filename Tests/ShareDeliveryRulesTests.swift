import XCTest

// Spec: studio-recording R69, your screen inside your video, as an option.
final class ShareDeliveryRulesTests: XCTestCase {
    private typealias Rules = ShareDeliveryRules

    private func state(_ delivery: ShareDelivery, sharing: Bool = true, cameraOff: Bool = false, record: Bool = false,
                       inMeeting: Bool = true) -> Rules.State {
        Rules.State(delivery: delivery, session: record ? .record : .meeting, sharesNothing: !sharing, cameraOff: cameraOff, inMeeting: inMeeting)
    }

    // Spec: studio-recording R69.1
    func testAsAShareIsTheDefaultAndSavedAsAString() {
        XCTAssertEqual(SavedSettings.shareDelivery.defaultValue, .asShare)
        let d = UserDefaults(suiteName: "ShareDeliveryRulesTests")!
        d.removePersistentDomain(forName: "ShareDeliveryRulesTests")
        XCTAssertEqual(SavedSettings.shareDelivery.load(from: d), .asShare)
        SavedSettings.shareDelivery.save(.inMyVideo, to: d)
        XCTAssertEqual(SavedSettings.shareDelivery.load(from: d), .inMyVideo)
        XCTAssertEqual(d.string(forKey: "shareDelivery"), "inMyVideo")
        d.set("nonsense", forKey: "shareDelivery")
        XCTAssertEqual(SavedSettings.shareDelivery.load(from: d), .asShare)
    }

    // Spec: studio-recording R69.1
    func testTheChoiceTravelsInSettingsFiles() {
        XCTAssertTrue(SettingsCatalog.entries.contains { $0.key == "shareDelivery" })
    }

    // Spec: studio-recording R69.4
    func testAsAShareSendsThePlainCameraAndStartsAZoomShare() {
        let s = state(.asShare)
        XCTAssertEqual(Rules.channelPicture(s, programHasFrame: true), .plainCamera)
        XCTAssertTrue(Rules.startsZoomShare(s))
        XCTAssertFalse(Rules.wantsProgram(s))
    }

    // Spec: studio-recording R69.4
    func testInMyVideoSendsTheProgramAndStartsNoZoomShare() {
        let s = state(.inMyVideo)
        XCTAssertEqual(Rules.channelPicture(s, programHasFrame: true), .program)
        XCTAssertFalse(Rules.startsZoomShare(s))
        XCTAssertTrue(Rules.wantsProgram(s))
    }

    // Spec: studio-recording R69.6
    func testNothingSharedAsAShareStartsNoZoomShareEither() {
        XCTAssertFalse(Rules.startsZoomShare(state(.asShare, sharing: false)))
    }

    // Spec: studio-recording R69.6
    func testThePlainCameraStaysUntilTheFirstProgramFrame() {
        let s = state(.inMyVideo)
        XCTAssertEqual(Rules.channelPicture(s, programHasFrame: false), .plainCamera)
        XCTAssertEqual(Rules.channelPicture(s, programHasFrame: true), .program)
    }

    // Spec: studio-recording R138 (owner, 2026-12-22): with sharing off, the meeting and the recording are different pictures.
    func testNothingSharedTheMeetingGetsThePlainCameraWhateverTheChoice() {
        let s = state(.inMyVideo, sharing: false)
        XCTAssertEqual(Rules.meetingVideo(s), .plainCamera)
        XCTAssertEqual(Rules.channelPicture(s, programHasFrame: true), .plainCamera)
        XCTAssertFalse(Rules.wantsProgram(s))
        XCTAssertTrue(Rules.zoomVideoShouldBeOn(s))
        XCTAssertNil(Rules.onAirLabel(s), "the recording's cuts are not live for everyone")
        XCTAssertEqual(PreviewModeRules.picture(.meeting, meetingSeesProgram: Rules.meetingSeesProgram(s)), .board)
    }

    // Spec: studio-recording R69.6
    func testCameraOffWithAScreenKeepsTheScreenOnAir() {
        XCTAssertEqual(Rules.channelPicture(state(.inMyVideo, cameraOff: true), programHasFrame: true), .program)
    }

    // Spec: studio-recording R69.6
    func testCameraOffAndNothingSharedIsVideoOffAsToday() {
        let s = state(.inMyVideo, sharing: false, cameraOff: true)
        XCTAssertEqual(Rules.channelPicture(s, programHasFrame: true), .plainCamera)
        XCTAssertFalse(Rules.wantsProgram(s))
        XCTAssertFalse(Rules.meetingSeesProgram(s))
    }

    // Spec: studio-recording R69.2
    func testRecordModeIgnoresTheChoice() {
        let s = state(.inMyVideo, record: true, inMeeting: false)
        XCTAssertEqual(Rules.effective(s), .asShare)
        XCTAssertEqual(Rules.channelPicture(s, programHasFrame: true), .plainCamera)
        XCTAssertFalse(Rules.wantsProgram(s))
        XCTAssertFalse(Rules.meetingSeesProgram(s))
    }

    // Spec: studio-recording R69.4
    func testTheProgramIsWantedOnlyWhileAMeetingIsUp() {
        XCTAssertFalse(Rules.wantsProgram(state(.inMyVideo, inMeeting: false)))
    }

    // Spec: studio-recording R69.5
    func testSharedSoundGoesToTheShareChannelAsAShare() {
        XCTAssertEqual(Rules.soundDestination(state(.asShare), shareChannelRunning: true), .shareChannel)
        XCTAssertEqual(Rules.soundDestination(state(.asShare), shareChannelRunning: false), .none)
        // Greenroom Rooms: a share's sound is never sent beside its picture.
        var rooms = state(.asShare); rooms.soundInMicrophone = true
        XCTAssertEqual(Rules.soundDestination(rooms, shareChannelRunning: true), .microphone)
        XCTAssertEqual(Rules.soundDestination(rooms, shareChannelRunning: false), .none)
    }

    // Spec: studio-recording R69.5
    func testSharedSoundGoesIntoTheMicrophoneInMyVideoAndNeverTheShare() {
        XCTAssertEqual(Rules.soundDestination(state(.inMyVideo), shareChannelRunning: false), .microphone)
        // A share channel still up for a moment (the switch is mid-way) must not also get it.
        XCTAssertEqual(Rules.soundDestination(state(.inMyVideo), shareChannelRunning: true), .microphone)
    }

    // Spec: studio-recording R69.5
    func testNoSharedSoundGoesToZoomWithNothingSharedOrNoMeeting() {
        XCTAssertEqual(Rules.soundDestination(state(.inMyVideo, sharing: false), shareChannelRunning: false), .none)
        XCTAssertEqual(Rules.soundDestination(state(.inMyVideo, inMeeting: false), shareChannelRunning: false), .none)
    }

    // Spec: studio-recording R69.2
    func testTheRowShowsWhileSharingInMeetingMode() {
        XCTAssertTrue(Rules.showsRow(state(.asShare)))
        XCTAssertFalse(Rules.showsRow(state(.asShare, sharing: false)))
        XCTAssertFalse(Rules.showsRow(state(.asShare, record: true)))
    }

    // Spec: studio-recording R138
    func testTheRowGoesWithTheShare() {
        XCTAssertTrue(Rules.showsRow(state(.inMyVideo)))
        XCTAssertFalse(Rules.showsRow(state(.inMyVideo, sharing: false)))
        XCTAssertFalse(Rules.showsRow(state(.inMyVideo, sharing: false, record: true)))
    }

    // Spec: studio-recording R147 (owner, 2026-12-22)
    func testAShareStartedInAMeetingIsASeparateShareUnlessChosenBefore() {
        XCTAssertEqual(Rules.forNewMeeting(sharesNothing: true), .asShare, "an old choice does not decide a share started now")
        XCTAssertNil(Rules.forNewMeeting(sharesNothing: false), "already sharing at Start: what was chosen stands")
    }

    // Spec: studio-recording R147
    func testTheMenuOffersTheChoiceAllThroughAMeeting() {
        XCTAssertTrue(Rules.menuOffers(state(.asShare, sharing: false)), "before sharing too")
        XCTAssertTrue(Rules.menuOffers(state(.inMyVideo)))
        XCTAssertFalse(Rules.menuOffers(state(.asShare, sharing: false, inMeeting: false)))
        XCTAssertFalse(Rules.menuOffers(state(.asShare, sharing: false, record: true)))
    }

    // MARK: R114.4 one meeting video

    // Spec: studio-recording R114.4
    func testTheMeetingVideoIsOneAnswerForEveryDeliveryCameraAndShare() {
        for delivery in ShareDelivery.allCases { for sharing in [true, false] { for cameraOff in [true, false] {
            let s = state(delivery, sharing: sharing, cameraOff: cameraOff)
            let expected: Rules.MeetingVideo
            if delivery == .inMyVideo, sharing { expected = .yourScene }
            else { expected = cameraOff ? .off : .plainCamera }
            XCTAssertEqual(Rules.meetingVideo(s), expected, "\(delivery) sharing=\(sharing) cameraOff=\(cameraOff)")
        } } }
    }

    // Spec: studio-recording R114.4: every formula derives from it, so they cannot disagree.
    func testEverySurfaceAgreesWithTheMeetingVideo() {
        for delivery in ShareDelivery.allCases { for sharing in [true, false] { for cameraOff in [true, false] { for inMeeting in [true, false] {
            let s = state(delivery, sharing: sharing, cameraOff: cameraOff, inMeeting: inMeeting)
            let video = Rules.meetingVideo(s)
            let name = "\(delivery) sharing=\(sharing) cameraOff=\(cameraOff) inMeeting=\(inMeeting)"
            XCTAssertEqual(Rules.meetingSeesProgram(s), video == .yourScene, name)
            XCTAssertEqual(Rules.wantsProgram(s), video == .yourScene && inMeeting, name)
            XCTAssertEqual(Rules.channelPicture(s, programHasFrame: true) == .program, video == .yourScene, name)
            XCTAssertEqual(Rules.zoomVideoShouldBeOn(s), video != .off, name)
            XCTAssertEqual(Rules.onAirLabel(s) != nil, inMeeting && video == .yourScene, name)
            XCTAssertEqual(Rules.shareChipValue(s, usual: "x") == Rules.chipValue, sharing && video == .yourScene, name)
            XCTAssertEqual(Rules.cameraCaption(s, usual: "x") == Rules.cameraCaption, sharing && !cameraOff && video == .yourScene, name)
        } } } }
    }

    // Spec: studio-recording R114.4: "On air to everyone" while the meeting gets no video was the old bug.
    func testOnAirIsNeverSaidWhileTheMeetingGetsNoVideo() {
        XCTAssertNil(Rules.onAirLabel(state(.inMyVideo, sharing: false, cameraOff: true)), "camera off, nothing shared")
        XCTAssertNil(Rules.onAirLabel(state(.inMyVideo), videoStopped: true), "Zoom's video is stopped")
        XCTAssertEqual(Rules.onAirLabel(state(.inMyVideo, cameraOff: true)), Rules.onAirLabel, "camera off but the screen is on air")
    }

    // Spec: studio-recording R114.2: the one rule for "Zoom's video should be on".
    func testZoomVideoStaysOnWhenCameraOffButTheScreenIsOnAirInTheVideo() {
        XCTAssertTrue(Rules.zoomVideoShouldBeOn(state(.inMyVideo, sharing: true, cameraOff: true)), "R69.6: the screen stays on air")
        XCTAssertFalse(Rules.zoomVideoShouldBeOn(state(.inMyVideo, sharing: false, cameraOff: true)))
        XCTAssertFalse(Rules.zoomVideoShouldBeOn(state(.asShare, sharing: true, cameraOff: true)), "as a share the screen is its own Zoom share")
        XCTAssertTrue(Rules.zoomVideoShouldBeOn(state(.asShare, sharing: false, cameraOff: false)))
    }

    // Spec: studio-recording R69.2
    func testTheTilesUseTheSpecsWords() {
        XCTAssertEqual(Rules.rowTitle, "How everyone sees it")
        XCTAssertEqual(ShareDelivery.asShare.title, "As a share")
        XCTAssertEqual(ShareDelivery.asShare.detail, "Sharp, full size. Zoom shows it as a share.")
        XCTAssertEqual(ShareDelivery.inMyVideo.title, "My scene")
        XCTAssertEqual(ShareDelivery.inMyVideo.detail, "Everyone gets the same picture as the recording. Softer text.")
    }

    // Spec: studio-recording R106.1
    func testTheMeetingSeesTheProgramOnlyInMyVideo() {
        XCTAssertTrue(Rules.meetingSeesProgram(state(.inMyVideo)))
        XCTAssertFalse(Rules.meetingSeesProgram(state(.inMyVideo, sharing: false)))
        XCTAssertFalse(Rules.meetingSeesProgram(state(.asShare)))
    }

    // Spec: studio-recording R69.3
    func testTheShareChipSaysInMyVideoOnlyWhileSharingThatWay() {
        XCTAssertEqual(Rules.shareChipValue(state(.inMyVideo), usual: "Whole screen"), "My scene")
        XCTAssertEqual(Rules.shareChipValue(state(.inMyVideo, sharing: false), usual: "Off"), "Off")
        XCTAssertEqual(Rules.shareChipValue(state(.asShare), usual: "Whole screen"), "Whole screen")
        XCTAssertEqual(Rules.shareChipValue(state(.inMyVideo, record: true), usual: "Whole screen"), "Whole screen")
    }

    // Spec: studio-recording R69.3
    func testTheCameraCaptionNamesTheScreenOnlyWhenItIsInThePicture() {
        XCTAssertEqual(Rules.cameraCaption(state(.inMyVideo), usual: "x"), "The meeting sees your scene, with your screen in it.")
        XCTAssertEqual(Rules.cameraCaption(state(.inMyVideo, sharing: false), usual: "x"), "x")
        XCTAssertEqual(Rules.cameraCaption(state(.asShare), usual: "x"), "x")
        XCTAssertEqual(Rules.cameraCaption(state(.inMyVideo, cameraOff: true), usual: "x"), "x")
    }

    // Spec: studio-recording R69.4
    func testTheRecordingPanelSaysOnAirToEveryoneInAMeetingInMyVideo() {
        XCTAssertEqual(Rules.onAirLabel(state(.inMyVideo)), "On air to everyone")
        XCTAssertNil(Rules.onAirLabel(state(.asShare)))
        XCTAssertNil(Rules.onAirLabel(state(.inMyVideo, inMeeting: false)))
        XCTAssertNil(Rules.onAirLabel(state(.inMyVideo, record: true)))
    }

    // Spec: studio-recording R69.4
    func testTheSizeLineSaysWhichSizeZoomTakes() {
        XCTAssertEqual(Rules.sizeLine(width: 1920, height: 1080), "My scene: the meeting gets 1920x1080 (1080p).")
        XCTAssertTrue(Rules.sizeLine(width: 1280, height: 720).contains("720p"))
        XCTAssertTrue(Rules.sizeLine(width: 1280, height: 720).contains("did not offer 1080p"))
        XCTAssertTrue(Rules.sizeLine(width: 640, height: 360).contains("soft"))
    }

    // Spec: studio-recording R69.5
    func testMixingAddsTheSharedSoundOnceAndClips() {
        XCTAssertEqual(Rules.mix(mic: [0.25, -0.25, 0.9, 0], share: [0.25, 0.25, 0.5, -1]), [0.5, 0, 1, -1])
    }

    // Spec: studio-recording R69.5
    func testMixingToleratesAShorterOrLongerShare() {
        XCTAssertEqual(Rules.mix(mic: [0.5, 0.5, 0.5, 0.5], share: [0.25, 0.25]), [0.75, 0.75, 0.5, 0.5])
        XCTAssertEqual(Rules.mix(mic: [0.5, 0.5], share: [0.25, 0.25, 0.9, 0.9]), [0.75, 0.75])
        XCTAssertEqual(Rules.mix(mic: [0.5, 0.5], share: []), [0.5, 0.5])
    }

    // Spec: studio-recording R69.5
    func testTheRingHandsBackWhatWasPushedInOrderAndRunsDry() {
        var ring = ShareSoundRing()
        ring.push([1, 2, 3])
        ring.push([4, 5])
        XCTAssertEqual(ring.pop(2), [1, 2])
        XCTAssertEqual(ring.pop(10), [3, 4, 5])
        XCTAssertEqual(ring.pop(2), [])
        XCTAssertEqual(ring.count, 0)
    }

    // Spec: studio-recording R69.5
    func testTheRingKeepsTheNewestThreeTenthsOfASecond() {
        var ring = ShareSoundRing()
        ring.push([Float](repeating: 0.1, count: ShareSoundRing.limit))
        ring.push([0.9, 0.9])
        XCTAssertEqual(ring.count, ShareSoundRing.limit)
        XCTAssertEqual(ring.pop(ShareSoundRing.limit).suffix(2), [0.9, 0.9])
    }
}
