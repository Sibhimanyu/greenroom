import XCTest

/// What is said when a recording meets trouble: the disk, the microphone, the file, sleep, a crash.
@MainActor final class RoomTroubleSaidTests: XCTestCase {

    /// The recorder stops under 200 MB (`SessionRecorder.minimumFreeBytes`); not knowing is never "full".
    private func stops(_ important: Int64?, _ plain: Int64?) -> Bool {
        RoomsFolderRules.freeAnswer(important: important, plain: plain).map { $0 < 200_000_000 } == true
    }

    func testADriveThatAnswersOnlyThePlainQuestionIsNotFull() {
        XCTAssertFalse(stops(0, 500_000_000_000))
        XCTAssertTrue(stops(0, 0))
        XCTAssertFalse(stops(nil, nil))
        XCTAssertEqual(RoomsFolderRules.freeAnswer(important: 7, plain: 9), 7)
    }

    func testLaterIsKeptUntilAboutThreeMinutesAndThenSaidOnce() {
        var dismissed = false, saidNearEnd = false
        func shows(_ minutes: Int) -> Bool {
            RoomsFolderRules.spaceShows(minutes: minutes, dismissed: &dismissed, saidNearEnd: &saidNearEnd)
        }
        XCTAssertTrue(shows(15))
        dismissed = true
        XCTAssertFalse(shows(9))
        XCTAssertTrue(shows(3))
        dismissed = true
        XCTAssertFalse(shows(2))
        XCTAssertFalse(shows(1))
    }

    func testASleepIsToldOfOnlyWhenOverTenSeconds() {
        XCTAssertNil(RoomTakeRules.sleptWords(10))
        XCTAssertEqual(RoomTakeRules.sleptWords(40), "Your Mac slept for 1 minute. That time is not in the recording.")
        XCTAssertEqual(RoomTakeRules.sleptWords(720), "Your Mac slept for 12 minutes. That time is not in the recording.")
    }

    private func line(_ edit: (inout RoomScreenFacts) -> Void) -> RoomProblem? {
        var f = RoomScreenFacts()
        f.isUp = true
        f.isRecording = true
        edit(&f)
        var battery = RoomBattery()
        return RoomModel.problemLine(SavedRoom(name: "Hall"), f, guests: .none, guestsWhy: nil, trouble: [], battery: &battery)
    }

    func testAMicrophoneThatWentAwayIsSaidWithTheOneHeardNow() {
        XCTAssertEqual(line { $0.micLost = "Lapel"; $0.micNow = "Built-in" }?.text,
                       "Lapel was disconnected. Recording with Built-in.")
        XCTAssertNil(line { $0.micLost = "Lapel"; $0.micNow = "Lapel" }, "it is back")
        XCTAssertNil(line { $0.micLost = "Lapel" }, "nothing is heard: the silent line speaks")
        var camera = (id: "", name: "")
        var facts = RoomScreenFacts()
        facts.isUp = true
        facts.isRecording = true
        facts.micLost = "Lapel"
        XCTAssertTrue(RoomModel.troubleFacts(SavedRoom(name: "Hall"), facts, camera: &camera).micSilent)
    }

    /// Helpers on the web hear only a line\u{2019}s `away` words.
    func testHelpersAreToldThatTheCallEndedOrDropped() {
        var battery = RoomBattery()
        let facts = RoomScreenFacts()
        let ended = RoomModel.problemLine(SavedRoom(name: "Hall"), facts, guests: .dropped, guestsWhy: nil, trouble: [], battery: &battery)
        XCTAssertEqual(ended?.away, "The call ended. The room is still open.")
        let failed = RoomModel.problemLine(SavedRoom(name: "Hall"), facts, guests: .notBack, guestsWhy: "Sign in again.", trouble: [],
                                           battery: &battery)
        XCTAssertEqual(failed?.text, "Couldn\u{2019}t restart the call. The room is still open. Sign in again.")
        XCTAssertEqual(failed?.away, "Couldn\u{2019}t restart the call. The room is still open.")
        var trouble = RoomTrouble(), lost = RoomTrouble.Facts()
        lost.up = true; lost.reconnecting = true
        XCTAssertEqual(trouble.problem(lost)?.away, "Participants lost the connection. Bringing them back.")
    }

    func testOKOnTheMicrophoneLinePutsThatLineAway() {
        let line = RoomProblem(kind: .recordFailed, text: "Lapel was disconnected. Recording with Built-in.", button: "OK")
        XCTAssertEqual(RoomLines.dismissal(of: line, stopped: nil, folder: nil, wake: nil, micLost: "Lapel"), .micLost)
    }

    func testARecoveredRecordingsRowSaysItEndedEarly() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("early-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("a".utf8).write(to: folder.appendingPathComponent("cut.mp4"))
        try Data("b".utf8).write(to: folder.appendingPathComponent("whole.mp4"))
        var metadata = SessionMetadata()
        metadata.recovered = ["cut.mp4": Date()]
        metadata.save(in: folder)
        let rows = RoomSessions.rows(RoomSessions.read(folder) { $0.pathExtension == "mp4" }, rooms: [],
                                     facts: RoomRecordingFacts())
        XCTAssertEqual(rows.first { $0.id.hasSuffix("cut.mp4") }?.note, RoomShownRules.endedEarlyLine)
        XCTAssertNil(rows.first { $0.id.hasSuffix("whole.mp4") }?.note)
    }

    func testAListAlreadyReadShowsTheMarkOnceRecoveryEnds() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("recovery-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = root.appendingPathComponent("Hall take")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("a".utf8).write(to: folder.appendingPathComponent("cut.mp4"))
        let center = NotificationCenter()
        let list = RoomRecordingList(roots: { [root] }, isRecording: { $0.pathExtension == "mp4" })
        list.followRecovery(center)
        var redraws: [Bool] = []
        list.arrived = { redraws.append($0) }
        func read(_ count: Int) async throws {
            for _ in 0..<500 where redraws.count < count { try await Task.sleep(nanoseconds: 10_000_000) }
            XCTAssertEqual(redraws.count, count)
        }
        list.need()
        try await read(1)
        XCTAssertEqual(list.recordings.map(\.endedEarly), [false])
        var metadata = SessionMetadata()
        metadata.recovered = ["cut.mp4": Date()]
        metadata.save(in: folder)
        center.post(name: .roomRecoveryEnded, object: nil)
        try await read(2)
        XCTAssertEqual(redraws, [true, true])
        XCTAssertEqual(list.recordings.map(\.endedEarly), [true])
    }

    func testAFileThatPlaysNothingIsNeverSaidAsSaved() {
        let good = RoomTakeRules.savedNotice(seconds: 12, title: "Recording saved", body: "a.mp4")
        XCTAssertEqual([good.title, good.body], ["Recording saved", "a.mp4"])
        let bad = RoomTakeRules.savedNotice(seconds: 0, title: "Recording saved", body: "a.mp4")
        XCTAssertEqual(bad.body, "This recording could not be saved.")
        XCTAssertNotEqual(bad.title, "Recording saved")
    }

    func testOneFoundBrokenAfterItsRoomClosedIsSaidOnRooms() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("unsaved-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: home) }
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        let visit = RoomVisit(engine: FakeRoom(), library: RoomLibrary(folder: home, firstName: "Hall"))
        XCTAssertTrue(visit.open(visit.library.rooms[0].id))
        let file = home.appendingPathComponent("Hall take/take.mp4")
        visit.keep(file.deletingLastPathComponent())
        visit.leave()
        XCTAssertEqual(visit.took(file, seconds: 0), .onRooms)
        XCTAssertEqual(visit.listSaved?.words, "Hall: This recording could not be saved.")
        XCTAssertEqual(visit.listSaved?.take.failed, true)
    }
}
