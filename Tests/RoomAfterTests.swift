import XCTest

/// Recordings that were not made here: shared with you, waiting to be added to the account, and old reports.
final class RoomAfterTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("room-after-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() { try? FileManager.default.removeItem(at: folder) }

    private func row(_ id: String, mine: Bool = false, package: Bool = true, owner: String = "Ravi") -> AccountRules.Row {
        var row = AccountRules.Row(id: id, title: "Hall talk", started: Date(timeIntervalSince1970: 1_800_000_000),
                                   ownerName: owner, mine: mine, youtubeID: "")
        row.hasPackage = package
        return row
    }

    private func file(_ path: String, id: String? = nil, date: TimeInterval = 0) -> RoomRecordingFile {
        RoomRecordingFile(file: URL(fileURLWithPath: path), date: Date(timeIntervalSince1970: date), bytes: 1, libraryID: id)
    }

    // MARK: Shared with you

    func testOnlyWhatCanBeDownloadedAndIsNotHereIsListed() {
        let rows = [row("1"), row("2", package: false), row("3", mine: true), row("4"), row("5")]
        let shared = RoomSessions.sharedOnly(rows, localFolders: ["/r/Shared/Four"],
                                             downloaded: ["4": "/r/Shared/Four"], hidden: ["5"])
        XCTAssertEqual(shared.map(\.id), ["1"])
    }

    func testADownloadThatWasDeletedIsOfferedAgain() {
        let shared = RoomSessions.sharedOnly([row("4")], localFolders: [], downloaded: ["4": "/r/Shared/Four"], hidden: [])
        XCTAssertEqual(shared.map(\.id), ["4"])
    }

    func testItsRowSaysWhoSharedItAndOnlyWatches() {
        let made = RoomSessions.cloudRow(row("1"), rooms: [])
        XCTAssertEqual(made.id, "cloud:1")
        XCTAssertEqual(made.place, "Shared by Ravi")
        XCTAssertTrue(made.cloudOnly && made.watchable)
        XCTAssertEqual(RoomSessions.cloudRow(row("1", owner: ""), rooms: []).place, "Shared with you")
    }

    func testTheWebsLinkFindsTheRecordingHereFirst() {
        let here = [file("/r/Shared/One/a.mp4", date: 1), file("/r/Shared/One/b.mp4", date: 2)]
        XCTAssertEqual(RoomSessions.linked("1", rows: [row("1")], local: here, shares: [:],
                                           downloaded: ["1": "/r/Shared/One"], away: []), "/r/Shared/One/b.mp4")
        XCTAssertEqual(RoomSessions.linked("7", rows: [], local: [file("/r/A/a.mp4", id: "7")], shares: [:],
                                           downloaded: [:], away: []), "/r/A/a.mp4")
        XCTAssertEqual(RoomSessions.linked("8", rows: [], local: [file("/r/B/a.mp4")], shares: ["/r/B": "8"],
                                           downloaded: [:], away: []), "/r/B/a.mp4")
        XCTAssertEqual(RoomSessions.linked("9", rows: [row("9")], local: here, shares: [:], downloaded: [:],
                                           away: [row("9")]), "cloud:9")
        XCTAssertNil(RoomSessions.linked("9", rows: [row("9")], local: here, shares: [:], downloaded: [:], away: []))
    }

    // MARK: Before signing in

    func testTheQuestionListsNewestFirstAndSaysNothingWithNothing() {
        XCTAssertNil(RoomSessions.adoption([]))
        func waiting(_ path: String, _ at: TimeInterval) -> SessionLibraryRules.Pending {
            .init(path: path, key: path, title: path, started: Date(timeIntervalSince1970: at), ended: nil, mode: "record")
        }
        let asked = RoomSessions.adoption([waiting("/a", 1), waiting("/b", 2)])
        XCTAssertEqual(asked?.items.map(\.id), ["/b", "/a"])
        XCTAssertEqual(RoomAdoption.yes(2), "Add 2")
    }

    // MARK: Old reports

    func testAReportFileFromTheScreenroomDaysOpens() throws {
        try "# Maya\n\nTuesday\n\n## What went well\n\n- Clear opening\n\n| | Score | |\n|---|---|---|\n| **Pace** | 4/5 | steady |\n\n---\n\n_Typed live._\n"
            .write(to: ScreenroomReport.url(in: folder), atomically: true, encoding: .utf8)
        XCTAssertTrue(RoomReports.has(folder))
        let report = try XCTUnwrap(RoomReports.read(folder, recording: nil, name: "Maya"))
        XCTAssertEqual(report.lines.map(\.kind), [.title, .text, .heading, .point, .pair, .note])
        XCTAssertEqual(report.lines[4].words, "Pace")
        XCTAssertEqual(report.lines[4].value, "4/5")
        XCTAssertEqual(report.lines[4].detail, "steady")
    }

    func testASavedAnalysisIsReadAndNothingIsWritten() throws {
        ScreenroomAnalysis(engine: "Counted", summary: "You spoke clearly.", strengths: ["Good pace"],
                           headline: "A steady talk").save(in: folder)
        let before = try FileManager.default.contentsOfDirectory(atPath: folder.path)
        let report = try XCTUnwrap(RoomReports.read(folder, recording: nil, name: "Maya"))
        XCTAssertTrue(report.lines.contains { $0.words == "A steady talk" })
        XCTAssertTrue(report.lines.contains { $0.kind == .point && $0.words == "Good pace" })
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), before)
    }

    func testAFolderWithNoReportOffersNone() {
        XCTAssertFalse(RoomReports.has(folder))
        XCTAssertNil(RoomReports.read(folder, recording: nil, name: "x"))
    }

    func testOpenReportIsOfferedOnlyWithOne() {
        func offers(_ problem: RoomWatchProblem?, _ report: Bool) -> [RoomShownRules.RecordingOffer] {
            RoomShownRules.recordingOffers(problem, canEdit: false, hasLink: false, canDelete: true, hasReport: report)
        }
        XCTAssertTrue(offers(nil, true).contains(.report))
        XCTAssertTrue(offers(.damaged, true).contains(.report))
        XCTAssertFalse(offers(nil, false).contains(.report))
        XCTAssertFalse(offers(.saving, true).contains(.report))
        XCTAssertEqual(RoomShownRules.heldMenu(canDelete: false, hasReport: true), [.report, .finder])
    }
}

/// "Can edit" on somebody else's recording: what the Send card says, and what a press does.
@MainActor final class RoomSendBackTests: XCTestCase {
    private func card(_ back: RoomSendBack?, edited: Bool = true,
                      connection: RoomSendConnection = .connected, sent: Bool = false) -> RoomSend {
        var facts = RoomSendFacts(name: "Hall talk", received: true)
        facts.back = back
        facts.edited = { edited }
        facts.connection = connection
        facts.sentBack = sent
        return facts.card
    }

    func testViewOnlyStaysAsItWas() {
        XCTAssertEqual(card(nil).stage, .blocked("Someone sent you this. Only they can send it on."))
        XCTAssertFalse(card(nil).offersEdit)
    }

    func testWithCanEditTheEditCanGoBack() {
        let back = RoomSendBack(owner: "Ravi", why: nil)
        XCTAssertTrue(card(back).offersEdit)
        XCTAssertFalse(card(back, edited: false).offersEdit)
        XCTAssertEqual(card(back, connection: .notConnected).stage, .connect(waiting: false))
        XCTAssertFalse(card(back, sent: true).offersEdit)
        XCTAssertEqual(card(RoomSendBack(owner: "Ravi", why: "Not ready.")).stage, .blocked("Not ready."))
    }

    func testAPressMakesTheEditAndHandsItOver() async throws {
        let engine = RoomSendStandIn()
        engine.back = RoomSendBack(owner: "Ravi", why: nil)
        engine.edited = true
        let sender = RoomSender { engine }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("room-back-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let file = root.appendingPathComponent("a.mp4")
        try Data("video".utf8).write(to: file)
        sender.open(.init(file: file, name: "a", length: 3, others: 0, received: true))
        sender.remake()
        XCTAssertEqual(sender.shown?.offersEdit, true, "\(String(describing: sender.shown?.stage))")
        sender.sendEdit()
        for _ in 0..<200 where engine.sentBack.isEmpty { try await Task.sleep(nanoseconds: 10_000_000) }
        XCTAssertEqual(engine.sentBack, [file])
        XCTAssertTrue(engine.shared.isEmpty)
        sender.remake()
        XCTAssertEqual(sender.shown?.offersEdit, false)
    }
}
