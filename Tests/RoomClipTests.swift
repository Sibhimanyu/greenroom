import XCTest

/// Day 28: a clip saved in a room is marked, cut after the recording, listed under it, and goes with it. Every file here
/// is made by the test in a folder of its own.
final class RoomClipTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("clips-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: folder) }

    private func clip(_ start: Int, _ end: Int, at second: TimeInterval = 0) -> SessionClip {
        SessionClip(startMs: start * 1000, endMs: end * 1000, markedAt: Date(timeIntervalSince1970: 1_798_400_000 + second))
    }

    /// A recording with marks as they were written before this change: the sidecar alone, no video.
    private func recording(_ clips: [SessionClip], seconds: Double = 6) async throws -> URL {
        let take = folder.appendingPathComponent("take.mp4")
        try await RoomEditFixtures.clip(take, seconds: seconds, on: [0...1])
        XCTAssertTrue(SessionClipStore.save(clips, for: take))
        return take
    }

    private var names: [String] { ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).sorted() }

    // MARK: Words

    func testWhatThePressSays() {
        XCTAssertEqual(RoomClipRules.title, "Save a clip")
        XCTAssertEqual(RoomClipRules.lengths.map(RoomClipRules.choice),
                       ["Last minute", "Last 2 minutes", "Last 3 minutes", "Last 4 minutes", "Last 5 minutes"])
        XCTAssertEqual(ClipRules.lengths, [1, 2, 5], "the everyday app's own stay")
        XCTAssertEqual(RoomClipRules.saved(seconds: 120),
                       "The last 2 minutes are saved. You\u{2019}ll find the clip under this recording.")
        XCTAssertEqual(RoomClipRules.saved(seconds: 35),
                       "The last 35 seconds are saved. You\u{2019}ll find the clip under this recording.")
        XCTAssertTrue(RoomClipRules.saved(seconds: 60).hasPrefix("The last minute is saved."))
        XCTAssertTrue(RoomClipRules.saved(seconds: 95).hasPrefix("The last 1 minute 35 seconds are saved."))
    }

    func testTheSecondsAreReadOffTheAppsOwnLabel() {
        for seconds in [1, 35, 59, 60, 95, 120, 300] {
            XCTAssertEqual(RoomClipRules.seconds(label: clip(0, seconds).durationLabel), seconds, "\(seconds)")
        }
    }

    func testEachChoiceAsksForItsOwnLength() {
        var asked: [Int] = []
        var actions = RoomActions()
        actions.saveClip = { asked.append($0) }
        let rows = RoomBarMenus.clipChoices(actions)
        XCTAssertEqual(rows.map(\.title),
                       ["Last minute", "Last 2 minutes", "Last 3 minutes", "Last 4 minutes", "Last 5 minutes"])
        rows.forEach { $0.action() }
        XCTAssertEqual(asked, [1, 2, 3, 4, 5])
    }

    // MARK: Cutting

    @MainActor func testClipsThatOverlapStayTwoClips() async throws {
        // Two presses a second apart, and a shorter one asked for in the same second as the first.
        let take = try await recording([clip(0, 4), clip(1, 5, at: 1), clip(2, 4)])
        XCTAssertEqual(RoomClipFiles.rows(of: take).count, 3)
        let maker = RoomClipMaker()
        maker.want([take])
        await maker.settled()
        XCTAssertEqual(RoomClipFiles.rows(of: take).map(\.state), [.ready, .ready, .ready])
        XCTAssertEqual(Set(RoomClipFiles.rows(of: take).compactMap(\.file)).count, 3)
    }

    @MainActor func testMarksFromBeforeAreMadeIntoVideosBesideTheRecording() async throws {
        let first = clip(0, 2), second = clip(3, 5, at: 60)
        let take = try await recording([first, second])
        XCTAssertEqual(RoomClipFiles.rows(of: take).map(\.state), [.making, .making])
        XCTAssertEqual(RoomClipFiles.rows(of: take).map(\.at), ["0:02", "0:05"])
        let maker = RoomClipMaker()
        var told = 0
        maker.changed = { told += 1 }
        maker.want([take])
        await maker.settled()
        let rows = RoomClipFiles.rows(of: take)
        XCTAssertEqual(rows.map(\.state), [.ready, .ready])
        XCTAssertEqual(rows.map(\.length), ["2 seconds", "2 seconds"])
        XCTAssertEqual(told, 2)
        XCTAssertEqual(names, [first, second].map(SessionClipExporter.clipFileName).sorted() + ["take.clips.json", "take.mp4"])
    }

    @MainActor func testNothingIsCutWhileARecordingRunsAndHalfAClipIsNeverInTheFolder() async throws {
        let take = try await recording([clip(0, 2)])
        let maker = RoomClipMaker()
        var recording = true
        maker.busy = { recording }
        let home = folder.path
        maker.cut = { clip, take, output in
            // Written somewhere else, then moved in whole.
            XCTAssertNotEqual(output.deletingLastPathComponent().path, home)
            try await SessionClipExporter.export(clip, from: take, to: output)
        }
        maker.want([take])
        await maker.settled()
        XCTAssertEqual(names, ["take.clips.json", "take.mp4"])
        recording = false
        maker.want([take])
        await maker.settled()
        XCTAssertEqual(names.count, 3)
    }

    @MainActor func testAFailureIsLoggedAndTriedAgain() async throws {
        let take = try await recording([clip(0, 2)])
        struct No: Error {}
        let maker = RoomClipMaker()
        var logged: [String] = []
        maker.log = { logged.append($0) }
        maker.cut = { _, _, _ in throw No() }
        maker.want([take])
        await maker.settled()
        maker.want([take])
        await maker.settled()
        XCTAssertEqual(logged.count, 1, "not tried again until Recordings opens")
        XCTAssertEqual(RoomClipFiles.rows(of: take, failed: maker.failed).map(\.state), [.failed])
        maker.forgetFailures()
        maker.cut = { clip, take, output in _ = try await SessionClipExporter.export(clip, from: take, to: output) }
        maker.want([take])
        await maker.settled()
        XCTAssertEqual(RoomClipFiles.rows(of: take).map(\.state), [.ready])
    }

    @MainActor func testAClipDeletedWhileItIsCutDoesNotArrive() async throws {
        let mark = clip(0, 2)
        let take = try await recording([mark])
        let maker = RoomClipMaker()
        maker.cut = { clip, take, output in
            try await SessionClipExporter.export(clip, from: take, to: output)
            try RoomClipFiles.delete(clip.id.uuidString, of: take) { try FileManager.default.removeItem(at: $0) }
        }
        maker.want([take])
        await maker.settled()
        XCTAssertEqual(names, ["take.clips.json", "take.mp4"])
        XCTAssertEqual(RoomClipFiles.rows(of: take), [])
    }

    // MARK: Delete

    func testDeleteTakesTheVideoThenTheMark() async throws {
        let going = clip(0, 2), staying = clip(3, 5, at: 60)
        let take = try await recording([going, staying])
        for mark in [going, staying] { try await SessionClipExporter.export(mark, from: take) }
        struct Stuck: Error {}
        XCTAssertThrowsError(try RoomClipFiles.delete(going.id.uuidString, of: take) { _ in throw Stuck() })
        XCTAssertEqual(RoomClipFiles.marks(of: take).count, 2, "a video that would not go keeps its mark")
        var trashed: [String] = []
        try RoomClipFiles.delete(going.id.uuidString, of: take) {
            trashed.append($0.lastPathComponent)
            try FileManager.default.removeItem(at: $0)
        }
        XCTAssertEqual(trashed, [SessionClipExporter.clipFileName(for: going)])
        XCTAssertEqual(RoomClipFiles.marks(of: take).map(\.id), [staying.id])
    }

    func testDeletingARecordingTakesItsClips() async throws {
        let mark = clip(0, 2)
        let take = try await recording([mark])
        try await SessionClipExporter.export(mark, from: take)
        let other = folder.appendingPathComponent("other.mp4")
        try Data("x".utf8).write(to: other)
        let removal = RoomSessions.removal(of: take, others: [other]) { take in
            RoomClipFiles.marks(of: take).map { RoomClipFiles.file($0, of: take) }
        }
        guard case .files(let going) = removal else { return XCTFail("one of two goes by its files") }
        XCTAssertEqual(Set(going.map(\.lastPathComponent)),
                       ["take.mp4", "take.clips.json", SessionClipExporter.clipFileName(for: mark)])
    }

    // MARK: Privacy

    func testNoClipIsEverPartOfACloudCopy() {
        let name = SessionClipExporter.clipFileName(for: clip(0, 120))
        XCTAssertEqual(ShareIncludeRules.decide(name, options: ShareOptions()), .skip("exported clip"))
        XCTAssertFalse(RoomShareEditedOnly.isRecording(folder.appendingPathComponent(name)))
    }
}
