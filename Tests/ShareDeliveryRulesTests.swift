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

    // Spec: studio-recording R69.6
    func testNothingSharedTheProgramShowsTheCameraSceneOnTheSameChannel() {
        XCTAssertEqual(Rules.channelPicture(state(.inMyVideo, sharing: false), programHasFrame: true), .program)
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
        XCTAssertNil(Rules.previewLabel(s))
    }

    // Spec: studio-recording R69.2
    func testRecordModeIgnoresTheChoice() {
        let s = state(.inMyVideo, record: true, inMeeting: false)
        XCTAssertEqual(Rules.effective(s), .asShare)
        XCTAssertEqual(Rules.channelPicture(s, programHasFrame: true), .plainCamera)
        XCTAssertFalse(Rules.wantsProgram(s))
        XCTAssertNil(Rules.previewLabel(s))
    }

    // Spec: studio-recording R69.4
    func testTheProgramIsWantedOnlyWhileAMeetingIsUp() {
        XCTAssertFalse(Rules.wantsProgram(state(.inMyVideo, inMeeting: false)))
    }

    // Spec: studio-recording R69.5
    func testSharedSoundGoesToTheShareChannelAsAShare() {
        XCTAssertEqual(Rules.soundDestination(state(.asShare), shareChannelRunning: true), .shareChannel)
        XCTAssertEqual(Rules.soundDestination(state(.asShare), shareChannelRunning: false), .none)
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
    func testTheRowShowsOnlyWhileSharingInMeetingMode() {
        XCTAssertTrue(Rules.showsRow(sharesNothing: false, session: .meeting))
        XCTAssertFalse(Rules.showsRow(sharesNothing: true, session: .meeting))
        XCTAssertFalse(Rules.showsRow(sharesNothing: false, session: .record))
    }

    // Spec: studio-recording R69.2
    func testTheTilesUseTheSpecsWords() {
        XCTAssertEqual(Rules.rowTitle, "How everyone sees it")
        XCTAssertEqual(ShareDelivery.asShare.title, "As a share")
        XCTAssertEqual(ShareDelivery.asShare.detail, "Sharp, full size. Zoom shows it as a share.")
        XCTAssertEqual(ShareDelivery.inMyVideo.title, "In my video")
        XCTAssertEqual(ShareDelivery.inMyVideo.detail, "Your screen and you in one picture, as you lay it out. Softer text.")
    }

    // Spec: studio-recording R69.3
    func testThePreviewLabelReplacesTheSwitchOnlyInMyVideo() {
        XCTAssertEqual(Rules.previewLabel(state(.inMyVideo)), "Everyone and the recording see this")
        XCTAssertEqual(Rules.previewLabel(state(.inMyVideo, sharing: false)), "Everyone and the recording see this")
        XCTAssertNil(Rules.previewLabel(state(.asShare)))
    }

    // Spec: studio-recording R69.3
    func testTheShareChipSaysInMyVideoOnlyWhileSharingThatWay() {
        XCTAssertEqual(Rules.shareChipValue(state(.inMyVideo), usual: "Whole screen"), "In my video")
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
        XCTAssertEqual(Rules.sizeLine(width: 1920, height: 1080), "In my video: the meeting gets 1920x1080 (1080p).")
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
