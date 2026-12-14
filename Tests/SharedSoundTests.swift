import XCTest

// Spec: meeting-audio R10. Pure parts only: who is skipped, the gates, the names,
// the per-sharer clocks and where a share's track sits on the take. The feed,
// the mixer lane's wiring and the files need a live meeting.

final class SharedSoundRulesTests: XCTestCase {
    // Spec: meeting-audio R10.2
    func testOwnShareIsSkipped() {
        XCTAssertFalse(SharedSoundRules.accepts(userID: 7, localUserID: 7))
        XCTAssertTrue(SharedSoundRules.accepts(userID: 8, localUserID: 7))
        XCTAssertTrue(SharedSoundRules.accepts(userID: 8, localUserID: nil))
    }

    // Spec: meeting-audio R10.4
    func testMixNeedsMeetingAudioAndPermission() {
        XCTAssertTrue(SharedSoundRules.wantsMix(meetingAudioWanted: true, permissionAllowsFeeds: true))
        XCTAssertFalse(SharedSoundRules.wantsMix(meetingAudioWanted: false, permissionAllowsFeeds: true))
        XCTAssertFalse(SharedSoundRules.wantsMix(meetingAudioWanted: true, permissionAllowsFeeds: false))
    }

    // Spec: meeting-audio R10.5
    func testTrackNeedsVoicesAndPermission() {
        XCTAssertTrue(SharedSoundRules.wantsTrack(voicesWanted: true, permissionAllowsFeeds: true))
        XCTAssertFalse(SharedSoundRules.wantsTrack(voicesWanted: false, permissionAllowsFeeds: true))
        XCTAssertFalse(SharedSoundRules.wantsTrack(voicesWanted: true, permissionAllowsFeeds: false))
    }

    // Spec: meeting-audio R10.6
    func testNames() {
        XCTAssertEqual(SharedSoundRules.title(sharer: "Priya"), "Shared sound: Priya")
        XCTAssertEqual(SharedSoundRules.title(sharer: "  "), "Shared sound")
        XCTAssertEqual(SharedSoundRules.fileLabel(sharer: "Priya"), "Shared sound - Priya")
        XCTAssertEqual(SharedSoundRules.fileLabel(sharer: ""), "Shared sound")
        XCTAssertEqual(SharedSoundRules.fileLabel(sharer: "a/b"), "Shared sound - a-b")
    }

    // Spec: meeting-audio R10.6
    func testTitleFromRecoveredFileStem() {
        XCTAssertEqual(SharedSoundRules.title(fromStem: "Shared sound - Priya"), "Shared sound: Priya")
        XCTAssertEqual(SharedSoundRules.title(fromStem: "Shared sound - Priya (2)"), "Shared sound: Priya")
        XCTAssertEqual(SharedSoundRules.title(fromStem: "Shared sound"), "Shared sound")
        XCTAssertNil(SharedSoundRules.title(fromStem: "Priya"))
    }

    // Spec: meeting-audio R10.6
    func testSharedFilesAreUniqueLikeVoices() {
        var namer = VoiceNamer()
        XCTAssertEqual(namer.claim(displayName: SharedSoundRules.fileLabel(sharer: "Priya"), isOwner: false), "Shared sound - Priya.m4a")
        XCTAssertEqual(namer.claim(displayName: SharedSoundRules.fileLabel(sharer: "Priya"), isOwner: false), "Shared sound - Priya (2).m4a")
    }
}

final class SharedSoundClocksTests: XCTestCase {
    // Spec: meeting-audio R10.3
    func testEachSharerHasItsOwnClock() {
        var clocks = SharedSoundClocks()
        let a1 = clocks.stamp(userID: 1, arrival: 10.0, frames: 480)
        // Another sharer arriving later does not move sharer 1's expected end.
        _ = clocks.stamp(userID: 2, arrival: 50.0, frames: 480)
        let a2 = clocks.stamp(userID: 1, arrival: 10.02, frames: 480)
        XCTAssertEqual(a1.seconds, 10.0 - 0.01, accuracy: 1e-9)
        XCTAssertEqual(a2.seconds, a1.seconds + 0.01, accuracy: 1e-9)
    }

    // Spec: meeting-audio R10.3
    func testStallRestartsFromTheStamp() {
        var clocks = SharedSoundClocks()
        _ = clocks.stamp(userID: 1, arrival: 10.0, frames: 480)
        let later = clocks.stamp(userID: 1, arrival: 20.0, frames: 480)
        XCTAssertEqual(later.seconds, 20.0 - 0.01, accuracy: 1e-9)
    }

    // Spec: meeting-audio R10.1
    func testFirstBlockPerSharerIsFlaggedOnceAndResetForgets() {
        var clocks = SharedSoundClocks()
        XCTAssertTrue(clocks.stamp(userID: 1, arrival: 1, frames: 480).isFirst)
        XCTAssertFalse(clocks.stamp(userID: 1, arrival: 1.01, frames: 480).isFirst)
        XCTAssertTrue(clocks.stamp(userID: 2, arrival: 1.02, frames: 480).isFirst)
        clocks.reset()
        XCTAssertTrue(clocks.stamp(userID: 1, arrival: 5, frames: 480).isFirst)
    }
}

final class SharedSoundTrackTests: XCTestCase {
    private let second = 48_000

    // Spec: meeting-audio R10.7
    func testShareStartingMidTakeGetsSilenceBefore() {
        var track = VoiceTrack()
        let p = track.place(fileSeconds: 30, frames: 480)
        XCTAssertEqual(p.silence, 30 * second)
        XCTAssertEqual(p.keep, 480)
    }

    // Spec: meeting-audio R10.7
    func testSharerLeavingIsPaddedToTheTakesEnd() {
        var track = VoiceTrack()
        _ = track.place(fileSeconds: 30, frames: second)
        XCTAssertEqual(track.pad(toSeconds: 100), 69 * second)
        XCTAssertEqual(track.written, 100 * second)
    }

    // Spec: meeting-audio R10.8
    func testSameSharerSharingAgainFillsTheGapBetween() {
        var track = VoiceTrack()
        _ = track.place(fileSeconds: 10, frames: second)       // 10..11
        let p = track.place(fileSeconds: 20, frames: second)   // gap 11..20
        XCTAssertEqual(p.silence, 9 * second)
    }

    // Spec: meeting-audio R10.8
    func testTwoSharersOneAfterAnotherEachHaveTheirOwnTrack() {
        var first = VoiceTrack(), second2 = VoiceTrack()
        _ = first.place(fileSeconds: 5, frames: second)
        let p = second2.place(fileSeconds: 40, frames: second)
        XCTAssertEqual(p.silence, 40 * second)   // not 40 - 6: no shared position
        XCTAssertEqual(first.written, 6 * second)
    }

    // Spec: meeting-audio R10.8
    func testShareSoundThatWasSilentIsDetected() {
        var activity = VoiceActivity()
        activity.observe([Float](repeating: 0, count: 480), atFrame: 0)
        XCTAssertTrue(activity.wasSilent)
    }
}
