import XCTest

/// Spec: docs/specs/multiple-mics.md (several microphones at once: Main plus extra tracks, and the editor's Main switch).
final class ExtraMicRulesTests: XCTestCase {
    private let devices: [ExtraMicRules.Device] = [
        .init(uid: "built-in", name: "MacBook Pro Microphone"),
        .init(uid: "iphone", name: "Sam's iPhone"),
        .init(uid: "usb", name: "Blue Yeti"),
    ]

    // R1: names read well on a lane.
    func testVoiceName() {
        XCTAssertEqual(ExtraMicRules.voiceName(deviceName: "Blue Yeti"), "Blue Yeti mic")
        XCTAssertEqual(ExtraMicRules.voiceName(deviceName: "MacBook Pro Microphone"), "MacBook Pro Microphone")
        XCTAssertEqual(ExtraMicRules.voiceName(deviceName: "Desk mic"), "Desk mic")
        XCTAssertEqual(ExtraMicRules.voiceName(deviceName: "  "), "Microphone")
    }

    // R2: the extras are the enabled devices that are connected and are not Main.
    func testPicksLeaveOutMainAndMissing() {
        let picks = ExtraMicRules.picks(enabled: ["usb", "built-in", "gone", "usb"], main: "built-in",
                                        systemDefaultUID: "built-in", available: devices)
        XCTAssertEqual(picks.map(\.uid), ["usb"])
        XCTAssertEqual(picks.first?.name, "Blue Yeti mic")
    }

    // R2.2: "System default" as Main is whatever the system's input is, so that device is not recorded twice.
    func testSystemDefaultMainIsNotAnExtra() {
        let picks = ExtraMicRules.picks(enabled: ["built-in", "iphone"], main: "", systemDefaultUID: "built-in", available: devices)
        XCTAssertEqual(picks.map(\.uid), ["iphone"])
    }

    func testPicksKeepTheOrderTheyWereTurnedOnAndAreCapped() {
        let many = (0..<10).map { ExtraMicRules.Device(uid: "d\($0)", name: "D\($0)") }
        let picks = ExtraMicRules.picks(enabled: many.reversed().map(\.uid), main: "x", systemDefaultUID: nil, available: many)
        XCTAssertEqual(picks.count, ExtraMicRules.maxExtra)
        XCTAssertEqual(picks.first?.uid, "d9")
    }

    func testNothingEnabledIsNothing() {
        XCTAssertTrue(ExtraMicRules.picks(enabled: [], main: "", systemDefaultUID: nil, available: devices).isEmpty)
        XCTAssertNil(ExtraMicRules.startLine([]))
    }

    func testToggled() {
        var list = ExtraMicRules.toggled([], uid: "usb", on: true)
        list = ExtraMicRules.toggled(list, uid: "iphone", on: true)
        list = ExtraMicRules.toggled(list, uid: "usb", on: true)   // no repeats; moves to the end
        XCTAssertEqual(list, ["iphone", "usb"])
        XCTAssertEqual(ExtraMicRules.toggled(list, uid: "iphone", on: false), ["usb"])
        XCTAssertEqual(ExtraMicRules.toggled([], uid: "", on: true), [])
    }

    func testIsMain() {
        XCTAssertTrue(ExtraMicRules.isMain("usb", main: "usb", systemDefaultUID: nil))
        XCTAssertTrue(ExtraMicRules.isMain("built-in", main: "", systemDefaultUID: "built-in"))
        XCTAssertFalse(ExtraMicRules.isMain("usb", main: "", systemDefaultUID: "built-in"))
        XCTAssertFalse(ExtraMicRules.isMain("usb", main: "", systemDefaultUID: nil))
    }

    // R3: making a device Main takes it out of the extras and puts the old Main in.
    func testMakingMainSwapsWithTheOldMain() {
        XCTAssertEqual(ExtraMicRules.makingMain("usb", oldMain: "built-in", systemDefaultUID: nil, enabled: ["usb", "iphone"]),
                       ["iphone", "built-in"])
        XCTAssertEqual(ExtraMicRules.makingMain("usb", oldMain: "", systemDefaultUID: "built-in", enabled: []), ["built-in"])
        XCTAssertEqual(ExtraMicRules.makingMain("usb", oldMain: "", systemDefaultUID: nil, enabled: ["iphone"]), ["iphone"])
    }

    func testLogLines() {
        let line = ExtraMicRules.startLine([.init(uid: "a", name: "A mic"), .init(uid: "b", name: "B mic")])
        XCTAssertEqual(line, "Recording 2 more microphones on their own tracks: A mic, B mic.")
        XCTAssertTrue(ExtraMicRules.lostLine(name: "A mic").contains("recording goes on"))
        XCTAssertTrue(ExtraMicRules.lostLine(name: "A mic").contains("until it is back"))
        XCTAssertTrue(ExtraMicRules.failedLine(name: "A mic", why: "busy").contains("keeps trying"))
    }

    // MARK: The editor's Main switch

    private func entry(_ name: String, _ file: String, beside: Bool? = nil) -> VoiceEntry {
        VoiceEntry(name: name, userID: 0, file: file, firstHeardMs: 0, secondsHeard: 5, beside: beside)
    }

    /// A Record take: only microphones beside the recording's own sound.
    private var recordTake: [VoiceEntry] { [entry("Blue Yeti mic", "yeti.m4a", beside: true), entry("iPhone mic", "phone.m4a", beside: true)] }
    /// A meeting take: the owner's voice, a guest, and an extra microphone.
    private var meetingTake: [VoiceEntry] {
        [entry("Sam (you)", "sam.m4a"), entry("Guest", "guest.m4a"), entry("Blue Yeti mic", "yeti.m4a", beside: true)]
    }

    func testNoExtraMicMeansNoChoices() {
        XCTAssertTrue(MainMicRules.choices([entry("Sam (you)", "sam.m4a"), entry("Guest", "g.m4a")]).isEmpty)
    }

    func testChoicesInARecordTake() {
        let c = MainMicRules.choices(recordTake)
        XCTAssertEqual(c.map(\.file), [nil, "yeti.m4a", "phone.m4a"])
        XCTAssertEqual(c.first?.name, "Recorded mix")
        XCTAssertNil(MainMicRules.current(VoiceMixSettings(), entries: recordTake))
    }

    func testChoicesInAMeetingTakeStartWithTheOwner() {
        let c = MainMicRules.choices(meetingTake)
        XCTAssertEqual(c.map(\.file), ["sam.m4a", "yeti.m4a"])
        XCTAssertEqual(MainMicRules.current(VoiceMixSettings(), entries: meetingTake), "sam.m4a")
    }

    // E3, E4: the chosen track is turned on; the recording's own sound goes quiet in a Record take.
    func testChoosingAnExtraInARecordTake() {
        var start = VoiceMixSettings()
        start.setMute(true, for: "yeti.m4a")
        start.setVolume(1.5, for: "yeti.m4a")
        let next = MainMicRules.choosing("yeti.m4a", in: start, entries: recordTake)
        XCTAssertEqual(next.mainFile, "yeti.m4a")
        XCTAssertFalse(next.lane("yeti.m4a").mute)
        XCTAssertEqual(next.lane("yeti.m4a").volume, 1.5, accuracy: 0.001)
        XCTAssertEqual(MainMicRules.recordingVolume(next, entries: recordTake), 0)
        XCTAssertEqual(MainMicRules.recordingVolume(start, entries: recordTake), 1)
    }

    func testSwitchingBetweenExtrasAndBackToTheMix() {
        var s = MainMicRules.choosing("yeti.m4a", in: VoiceMixSettings(), entries: recordTake)
        s = MainMicRules.choosing("phone.m4a", in: s, entries: recordTake)
        XCTAssertEqual(s.mainFile, "phone.m4a")
        XCTAssertTrue(s.lane("yeti.m4a").mute, "the old Main extra is turned off")
        XCTAssertFalse(s.lane("phone.m4a").mute)
        s = MainMicRules.choosing(nil, in: s, entries: recordTake)
        XCTAssertNil(s.mainFile)
        XCTAssertEqual(MainMicRules.recordingVolume(s, entries: recordTake), 1)
        XCTAssertTrue(s.lane("phone.m4a").mute)
    }

    // In a meeting take the owner's file is the Main voice: choosing an extra mutes it.
    func testChoosingAnExtraInAMeetingTakeMutesTheOwner() {
        let s = MainMicRules.choosing("yeti.m4a", in: VoiceMixSettings(), entries: meetingTake)
        XCTAssertEqual(s.mainFile, "yeti.m4a")
        XCTAssertTrue(s.lane("sam.m4a").mute)
        XCTAssertFalse(s.lane("yeti.m4a").mute)
        XCTAssertFalse(s.lane("guest.m4a").mute, "other people are not touched")
        XCTAssertEqual(MainMicRules.recordingVolume(s, entries: meetingTake), 1)
        let back = MainMicRules.choosing("sam.m4a", in: s, entries: meetingTake)
        XCTAssertNil(back.mainFile)
        XCTAssertFalse(back.lane("sam.m4a").mute)
        XCTAssertTrue(back.lane("yeti.m4a").mute)
    }

    func testChoosingTheSameOrAnUnknownTrackChangesNothing() {
        let s = VoiceMixSettings()
        XCTAssertEqual(MainMicRules.choosing(nil, in: s, entries: recordTake), s)
        XCTAssertEqual(MainMicRules.choosing("nope.m4a", in: s, entries: recordTake), s)
    }

    // A solo on another lane silences the recording's own sound, as it silences every lane that is not soloed.
    func testSoloSilencesTheRecordingSound() {
        var s = VoiceMixSettings()
        s.setSolo(true, for: "yeti.m4a")
        XCTAssertEqual(MainMicRules.recordingVolume(s, entries: recordTake), 0)
    }

    // E6: the Main choice is saved with the mix, and an old file without it still reads.
    func testMainFileRoundTripsAndOldFilesStillDecode() throws {
        var s = VoiceMixSettings()
        s.mainFile = "yeti.m4a"
        let data = try XCTUnwrap(VoiceMixStore.encode(s))
        XCTAssertEqual(VoiceMixStore.decode(data)?.mainFile, "yeti.m4a")
        let old = Data(#"{"useSeparate":true,"lanes":{}}"#.utf8)
        XCTAssertNil(VoiceMixStore.decode(old)?.mainFile)
    }

    func testPruneForgetsAMainThatIsGone() {
        var s = VoiceMixSettings()
        s.mainFile = "yeti.m4a"
        s.prune(to: ["phone.m4a"])
        XCTAssertNil(s.mainFile)
    }
}
