import XCTest

// Spec: recording-voices-and-chat. Pure parts only: names, alignment, the
// voices list, chat lines and their files, the settings fold rule. The
// writers and Zoom's callbacks need a live meeting.

final class VoiceNamingTests: XCTestCase {
    // Spec: recording-voices-and-chat R4.2
    func testSafeNameReplacesPathCharactersAndTrims() {
        XCTAssertEqual(VoiceRules.safeName("Priya"), "Priya")
        XCTAssertEqual(VoiceRules.safeName("a/b:c\\d"), "a-b-c-d")
        XCTAssertEqual(VoiceRules.safeName("  Priya   K  "), "Priya K")
        XCTAssertEqual(VoiceRules.safeName("..hidden.."), "hidden")
        XCTAssertEqual(VoiceRules.safeName("line\none"), "line-one")
    }

    // Spec: recording-voices-and-chat R4.2
    func testSafeNameLimitsLengthAndFallsBack() {
        XCTAssertEqual(VoiceRules.safeName(String(repeating: "x", count: 100)).count, 40)
        XCTAssertEqual(VoiceRules.safeName(""), "Guest")
        XCTAssertEqual(VoiceRules.safeName(" . / "), "-")
        XCTAssertEqual(VoiceRules.safeName("...", fallback: "Me"), "Me")
    }

    // Spec: recording-voices-and-chat R4.3
    func testNamesAreUniqueIgnoringCase() {
        var namer = VoiceNamer()
        XCTAssertEqual(namer.claim(displayName: "Priya", isOwner: false), "Priya.m4a")
        XCTAssertEqual(namer.claim(displayName: "priya", isOwner: false), "priya (2).m4a")
        XCTAssertEqual(namer.claim(displayName: "Priya", isOwner: false), "Priya (3).m4a")
    }

    // Spec: recording-voices-and-chat R4.1, R4.3
    func testOwnerGetsYouAndFallbacks() {
        var namer = VoiceNamer()
        XCTAssertEqual(namer.claim(displayName: "Sam", isOwner: true), "Sam (you).m4a")
        XCTAssertEqual(namer.claim(displayName: "Sam", isOwner: false), "Sam.m4a")
        XCTAssertEqual(namer.claim(displayName: "", isOwner: false), "Guest.m4a")
        XCTAssertEqual(namer.claim(displayName: "", isOwner: false), "Guest (2).m4a")
        var other = VoiceNamer()
        XCTAssertEqual(other.claim(displayName: "", isOwner: true), "Me (you).m4a")
    }

    // Spec: recording-voices-and-chat R4.3
    func testAPersonNamedLikeTheOwnersSuffix() {
        var namer = VoiceNamer()
        XCTAssertEqual(namer.claim(displayName: "Sam (you)", isOwner: false), "Sam (you).m4a")
        XCTAssertEqual(namer.claim(displayName: "Sam", isOwner: true), "Sam (you) (2).m4a")
    }
}

final class VoiceAlignmentTests: XCTestCase {
    private let hop = 480   // 10 ms at 48 kHz

    // Spec: recording-voices-and-chat R5.3
    func testSilenceFillsBeforeTheFirstAudio() {
        var track = VoiceTrack()
        let p = track.place(fileSeconds: 2.0, frames: hop)
        XCTAssertEqual(p, .init(silence: 96_000, skip: 0, keep: hop))
        XCTAssertEqual(track.written, 96_000 + hop)
    }

    // Spec: recording-voices-and-chat R5.3
    func testBackToBackBlocksAddNothing() {
        var track = VoiceTrack()
        _ = track.place(fileSeconds: 0, frames: hop)
        let p = track.place(fileSeconds: 0.01, frames: hop)
        XCTAssertEqual(p, .init(silence: 0, skip: 0, keep: hop))
        XCTAssertEqual(track.written, 2 * hop)
    }

    // Spec: recording-voices-and-chat R5.3
    func testSilenceFillsWhileAwayBetweenBlocks() {
        var track = VoiceTrack()
        _ = track.place(fileSeconds: 0, frames: hop)
        let p = track.place(fileSeconds: 5.0, frames: hop)
        XCTAssertEqual(p.silence, 5 * 48_000 - hop)
        XCTAssertEqual(track.written, 5 * 48_000 + hop)
    }

    // Spec: recording-voices-and-chat R5.4
    func testRoundingUnderOneMillisecondIsIgnored() {
        var track = VoiceTrack()
        _ = track.place(fileSeconds: 0, frames: hop)
        // 0.5 ms early and 0.5 ms late: same instant.
        XCTAssertEqual(track.place(fileSeconds: 0.01 - 0.0005, frames: hop), .init(silence: 0, skip: 0, keep: hop))
        XCTAssertEqual(track.place(fileSeconds: 0.02 + 0.0005, frames: hop), .init(silence: 0, skip: 0, keep: hop))
    }

    // Spec: recording-voices-and-chat R5.4
    func testOverlapCutsTheStartOfTheBlock() {
        var track = VoiceTrack()
        _ = track.place(fileSeconds: 0, frames: hop)          // ends at 480
        let p = track.place(fileSeconds: 0.005, frames: hop)  // starts at 240: 240 overlap
        XCTAssertEqual(p, .init(silence: 0, skip: 240, keep: 240))
        XCTAssertEqual(track.written, 720)
    }

    // Spec: recording-voices-and-chat R5.4
    func testABlockEntirelyInThePastIsDropped() {
        var track = VoiceTrack()
        _ = track.place(fileSeconds: 1.0, frames: hop)
        let before = track.written
        let p = track.place(fileSeconds: 0.5, frames: hop)
        XCTAssertEqual(p, .init(silence: 0, skip: hop, keep: 0))
        XCTAssertEqual(track.written, before)
    }

    // Spec: recording-voices-and-chat R5.5
    func testAudioBeforeTheFirstFrameIsCut() {
        var track = VoiceTrack()
        let p = track.place(fileSeconds: -0.005, frames: hop)
        XCTAssertEqual(p, .init(silence: 0, skip: 240, keep: 240))
        XCTAssertEqual(track.written, 240)
        // A block wholly before the take is dropped.
        var other = VoiceTrack()
        XCTAssertEqual(other.place(fileSeconds: -1, frames: hop).keep, 0)
        XCTAssertEqual(other.written, 0)
    }

    // Spec: recording-voices-and-chat R5.7
    func testPaddingBringsTheFileToTheTakesLength() {
        var track = VoiceTrack()
        _ = track.place(fileSeconds: 0, frames: hop)
        XCTAssertEqual(track.pad(toSeconds: 10), 10 * 48_000 - hop)
        XCTAssertEqual(track.written, 480_000)
        XCTAssertEqual(track.pad(toSeconds: 10), 0)
        XCTAssertEqual(track.pad(toSeconds: 5), 0)   // never shortens
    }

    // Spec: recording-voices-and-chat R5.2, R5.6
    func testAPauseLeavesNoGapAndNoPausedAudio() {
        // Take's first frame at host 100 s. Pause from 110 s to 115 s.
        let clock = PauseClock()
        clock.pause(at: 110)
        clock.resume(at: 115)
        var track = VoiceTrack()
        var blocks: [Double] = []
        for t in stride(from: 109.97, through: 115.03, by: 0.01) { blocks.append((t * 100).rounded() / 100) }
        for t in blocks {
            guard let moved = clock.offset(at: t) else { continue }   // inside the pause: dropped
            _ = track.place(fileSeconds: t - moved - 100, frames: hop)
        }
        // Three blocks before the pause and four after, all contiguous: the only
        // silence is the 9.97 s before the first of them, none for the 5 s pause.
        XCTAssertEqual(track.written, VoiceRules.frame(at: 9.97) + 7 * hop)
    }

    // Spec: recording-voices-and-chat R5.2
    func testFileSecondsMatchTheVideoAfterAPause() {
        let clock = PauseClock()
        clock.pause(at: 110); clock.resume(at: 115)
        // A sample at host 120 s with the first frame at 100 s: 20 s wall, 5 s paused.
        XCTAssertEqual(clock.fileTime(of: 120, firstFrame: 100) ?? -1, 15, accuracy: 1e-9)
    }
}

final class VoiceActivityTests: XCTestCase {
    // Spec: recording-voices-and-chat R3.4
    func testSilenceIsDetected() {
        var a = VoiceActivity()
        a.observe([Float](repeating: 0, count: 480), atFrame: 0)
        a.observe([Float](repeating: 0.0005, count: 480), atFrame: 480)
        XCTAssertTrue(a.wasSilent)
        XCTAssertEqual(a.secondsHeard, 0)
    }

    // Spec: recording-voices-and-chat R7.1
    func testFirstHeardAndSecondsHeard() {
        var a = VoiceActivity()
        a.observe([Float](repeating: 0, count: 480), atFrame: 0)
        a.observe([Float](repeating: 0.1, count: 480), atFrame: 96_000)
        a.observe([Float](repeating: 0.1, count: 480), atFrame: 96_480)
        XCTAssertFalse(a.wasSilent)
        XCTAssertEqual(a.firstHeardMs, 2000)
        XCTAssertEqual(a.secondsHeard, 0.02, accuracy: 1e-9)
    }
}

final class VoiceListTests: XCTestCase {
    private func temp() -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("voices-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    // Spec: recording-voices-and-chat R7.2
    func testListRoundTrips() throws {
        let entries = [VoiceEntry(name: "Priya", userID: 16_778_240, file: "Priya.m4a", firstHeardMs: 4_200, secondsHeard: 61.5),
                       VoiceEntry(name: "Sam", userID: 0, file: "Sam (you).m4a", firstHeardMs: 0, secondsHeard: 300)]
        let data = try XCTUnwrap(VoiceStore.encode(entries))
        XCTAssertEqual(VoiceStore.decode(data), entries)
    }

    // Spec: recording-voices-and-chat R9.1
    func testLoadFindsTheVoicesBesideATakeAndSkipsMissingFiles() throws {
        let dir = temp(); defer { try? FileManager.default.removeItem(at: dir) }
        let take = dir.appendingPathComponent("2026-11-29 10-00-00.mp4")
        let folder = VoiceStore.folder(for: take)
        XCTAssertEqual(folder.lastPathComponent, "2026-11-29 10-00-00 voices")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data([1]).write(to: folder.appendingPathComponent("Priya.m4a"))
        let entries = [VoiceEntry(name: "Priya", userID: 1, file: "Priya.m4a", firstHeardMs: 0, secondsHeard: 1),
                       VoiceEntry(name: "Gone", userID: 2, file: "Gone.m4a", firstHeardMs: 0, secondsHeard: 1)]
        XCTAssertTrue(VoiceStore.save(entries, in: folder))
        XCTAssertEqual(VoiceStore.load(for: take).map(\.file), ["Priya.m4a"])
        XCTAssertEqual(VoiceStore.load(for: dir.appendingPathComponent("other.mp4")), [])
    }
}

final class VoiceSettingsRuleTests: XCTestCase {
    // Spec: recording-voices-and-chat R1.4
    func testVoicesToggleFoldsWhenMeetingAudioIsOff() {
        XCTAssertTrue(VoiceRules.showsVoiceToggle(includeMeetingAudio: true))
        XCTAssertFalse(VoiceRules.showsVoiceToggle(includeMeetingAudio: false))
    }

    // Spec: recording-voices-and-chat R2.1
    func testVoicesNeedBothSettings() {
        XCTAssertTrue(VoiceRules.wantsVoices(meetingAudioWanted: true, saveEachVoice: true))
        XCTAssertFalse(VoiceRules.wantsVoices(meetingAudioWanted: true, saveEachVoice: false))
        XCTAssertFalse(VoiceRules.wantsVoices(meetingAudioWanted: false, saveEachVoice: true))
    }

    // Spec: recording-voices-and-chat R1.1, R1.2
    func testSettingsDefaultOn() {
        let d = UserDefaults(suiteName: "voices-\(UUID().uuidString)")!
        XCTAssertEqual(SavedSettings.saveEachVoice.load(from: d), true)
        XCTAssertEqual(SavedSettings.saveChatWithRecording.load(from: d), true)
    }
}

final class ChatLogTests: XCTestCase {
    private func entry(_ sender: String = "Priya", fromMe: Bool = false, isPrivate: Bool = false,
                       recipient: String? = nil, text: String = "hi", files: [String] = [],
                       ms: Int = 0, id: String = "1") -> ChatLogEntry {
        ChatLogEntry(id: id, sender: sender, fromMe: fromMe, isPrivate: isPrivate, recipient: recipient,
                     text: text, files: files, time: Date(timeIntervalSince1970: 1_700_000_000), positionMs: ms)
    }

    // Spec: recording-voices-and-chat R8.5
    func testClock() {
        XCTAssertEqual(ChatLogRules.clock(ms: 0), "0:00")
        XCTAssertEqual(ChatLogRules.clock(ms: 754_900), "12:34")
        XCTAssertEqual(ChatLogRules.clock(ms: 3_600_000), "1:00:00")
        XCTAssertEqual(ChatLogRules.clock(ms: -5), "0:00")
    }

    // Spec: recording-voices-and-chat R8.5
    func testLines() {
        XCTAssertEqual(ChatLogRules.line(entry(text: "can you share the slides?", ms: 754_000)),
                       "12:34  Priya: can you share the slides?")
        XCTAssertEqual(ChatLogRules.line(entry(isPrivate: true, text: "psst", ms: 61_000)),
                       "1:01  Priya (to you, privately): psst")
        XCTAssertEqual(ChatLogRules.line(entry("You", fromMe: true, text: "yes", ms: 5_000)),
                       "0:05  You: yes")
        XCTAssertEqual(ChatLogRules.line(entry("You", fromMe: true, isPrivate: true, recipient: "Priya", text: "ok", ms: 5_000)),
                       "0:05  You (privately to Priya): ok")
    }

    // Spec: recording-voices-and-chat R8.5
    func testFileLines() {
        XCTAssertEqual(ChatLogRules.line(entry(text: "", files: ["slides.pdf"], ms: 754_000)),
                       "12:34  Priya sent a file: slides.pdf")
        XCTAssertEqual(ChatLogRules.line(entry(text: "Here you go", files: ["slides.pdf"], ms: 754_000)),
                       "12:34  Priya sent a file: slides.pdf. Here you go")
        XCTAssertEqual(ChatLogRules.line(entry(text: "", files: ["a.png", "b.png"], ms: 0)),
                       "0:00  Priya sent 2 files: a.png, b.png")
    }

    // Spec: recording-voices-and-chat R8.5
    func testContinuationLinesAreIndented() {
        XCTAssertEqual(ChatLogRules.line(entry(text: "one\ntwo", ms: 754_000)),
                       "12:34  Priya: one\n       two")
    }

    // Spec: recording-voices-and-chat R8.5
    func testTextIsInPositionOrderWithTiesInArrivalOrder() {
        let all = [entry(text: "b", ms: 2000, id: "2"), entry(text: "a", ms: 1000, id: "1"), entry(text: "c", ms: 2000, id: "3")]
        XCTAssertEqual(ChatLogRules.text(all), "0:01  Priya: a\n0:02  Priya: b\n0:02  Priya: c\n")
        XCTAssertEqual(ChatLogRules.text([]), "")
    }

    // Spec: recording-voices-and-chat R8.2
    func testPositionHoldsThePauseStartAndSkipsPausedTime() {
        let clock = PauseClock()
        // First frame at host 100.
        XCTAssertEqual(clock.position(at: 130, firstFrame: 100), 30, accuracy: 1e-9)
        clock.pause(at: 140)
        // During the pause: the moment it began (40 s), however long it lasts.
        XCTAssertEqual(clock.position(at: 150, firstFrame: 100), 40, accuracy: 1e-9)
        XCTAssertEqual(clock.position(at: 200, firstFrame: 100), 40, accuracy: 1e-9)
        clock.resume(at: 160)
        // After: wall 170 - 20 paused - 100 = 50.
        XCTAssertEqual(clock.position(at: 170, firstFrame: 100), 50, accuracy: 1e-9)
        // Before the first frame: 0.
        XCTAssertEqual(PauseClock().position(at: 90, firstFrame: 100), 0)
    }

    // Spec: recording-voices-and-chat R8.6
    func testListAndLinesRoundTrip() throws {
        let all = [entry(text: "héllo \"quoted\"\nnext", files: ["a b.pdf"], ms: 1500, id: "1"),
                   entry("You", fromMe: true, isPrivate: true, recipient: "Priya", text: "x", ms: 2500, id: "2")]
        XCTAssertEqual(ChatLogStore.decodeList(try XCTUnwrap(ChatLogStore.encodeList(all))), all)
        var lines = Data()
        for e in all { lines.append(try XCTUnwrap(ChatLogStore.jsonLine(e))); lines.append(UInt8(ascii: "\n")) }
        lines.append(contentsOf: Array("not json\n".utf8))
        XCTAssertEqual(ChatLogStore.parseLines(lines), all)
    }

    // Spec: recording-voices-and-chat R8.4
    func testFilesAreAppendedThenFinished() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("chat-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let take = dir.appendingPathComponent("Take.mp4")
        let a = entry(text: "first", ms: 1000, id: "1"), b = entry(text: "second", ms: 2000, id: "2")
        XCTAssertTrue(ChatLogStore.append(a, for: take))
        XCTAssertTrue(ChatLogStore.append(b, for: take))
        // A crash now: the .jsonl is enough.
        XCTAssertEqual(ChatLogStore.load(for: take), [a, b])
        ChatLogStore.finish([a, b], for: take)
        XCTAssertFalse(FileManager.default.fileExists(atPath: ChatLogStore.linesURL(for: take).path))
        XCTAssertEqual(ChatLogStore.load(for: take), [a, b])
        XCTAssertEqual(try String(contentsOf: ChatLogStore.textURL(for: take)), "0:01  Priya: first\n0:02  Priya: second\n")
    }

    // Spec: recording-voices-and-chat R8.4
    func testATakeWithNoMessagesLeavesNoFiles() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("chat-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let take = dir.appendingPathComponent("Take.mp4")
        ChatLogStore.finish([], for: take)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: dir.path), [])
        XCTAssertEqual(ChatLogStore.load(for: take), [])
    }
}

final class SessionTabsForVoicesAndChatTests: XCTestCase {
    // Spec: recording-voices-and-chat R9.1
    func testChatAndVoicesTabsShowOnlyWhenTheTakeHasThem() {
        let none = SessionDetailRules.sideTabs(takeCount: 1, clipCount: 0, showsLinks: false, hasChat: false, hasVoices: false)
        XCTAssertEqual(none.map(\.rawValue), ["Notes", "Transcript"])
        let both = SessionDetailRules.sideTabs(takeCount: 1, clipCount: 0, showsLinks: false, hasChat: true, hasVoices: true)
        XCTAssertEqual(both.map(\.rawValue), ["Notes", "Transcript", "Chat", "Voices"])
        let chat = SessionDetailRules.sideTabs(takeCount: 2, clipCount: 1, showsLinks: true, hasChat: true, hasVoices: false)
        XCTAssertEqual(chat.map(\.rawValue), ["Notes", "Transcript", "Takes and clips", "Chat", "Links"])
    }

    // Spec: recording-voices-and-chat R9.2
    func testCurrentMessageIsTheLastOneAtOrBeforeThePlayhead() {
        let starts: [Double] = [1, 5, 5, 9]
        XCTAssertNil(SessionDetailRules.currentMessage(starts: starts, at: 0.5))
        XCTAssertEqual(SessionDetailRules.currentMessage(starts: starts, at: 5), 2)
        XCTAssertEqual(SessionDetailRules.currentMessage(starts: starts, at: 100), 3)
        XCTAssertNil(SessionDetailRules.currentMessage(starts: [], at: 3))
    }
}
