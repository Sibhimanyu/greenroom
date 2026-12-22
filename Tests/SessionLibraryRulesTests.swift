import XCTest

final class SessionLibraryRulesTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_700_000_000)

    func testModesAndLabels() {
        XCTAssertEqual(SessionLibraryRules.Mode.of(mode: "stage", kind: nil), .stage)
        XCTAssertEqual(SessionLibraryRules.Mode.of(mode: nil, kind: "recording"), .record)
        XCTAssertEqual(SessionLibraryRules.Mode.of(mode: nil, kind: nil), .meeting)
        XCTAssertEqual([SessionLibraryRules.Mode.meeting, .stage, .record].map(\.label), ["Meeting", "Stage", "Recording"])
        XCTAssertEqual(SessionKind.presentation.modeLabel, "Stage")
        XCTAssertEqual(SessionKind.of(libraryMode: .record), .recording)
    }

    func testStartAndEndBodies() throws {
        let start = try XCTUnwrap(JSONSerialization.jsonObject(with: try XCTUnwrap(SessionLibraryRules.startBody(key: "k1", title: "T", started: t0, mode: .meeting))) as? [String: Any])
        XCTAssertEqual(start["key"] as? String, "k1"); XCTAssertEqual(start["mode"] as? String, "meeting"); XCTAssertNil(start["ended"]); XCTAssertNil(start["code"])
        let end = try XCTUnwrap(JSONSerialization.jsonObject(with: try XCTUnwrap(SessionLibraryRules.endBody(key: "k1", title: "T", started: t0, ended: t0.addingTimeInterval(60), mode: .record))) as? [String: Any])
        XCTAssertEqual(end["ended"] as? Int, 1_700_000_060_000)
        XCTAssertEqual(SessionLibraryRules.decodeSaved(Data(#"{"id":"42","open":true}"#.utf8))?.id, "42")
        XCTAssertNil(SessionLibraryRules.decodeSaved(Data(#"{"open":true}"#.utf8)))
    }

    func testAScheduledOrZoomStartNamesItAndAnUnscheduledOneNamesNeither() throws {
        func o(_ d: Data?) throws -> [String: Any] { try XCTUnwrap(JSONSerialization.jsonObject(with: try XCTUnwrap(d)) as? [String: Any]) }
        let plain = try o(SessionLibraryRules.startBody(key: "k", title: "T", started: t0, mode: .meeting))
        XCTAssertNil(plain["session"]); XCTAssertNil(plain["zoomMeetingId"])
        let named = try o(SessionLibraryRules.startBody(key: "k", title: "T", started: t0, mode: .meeting, session: "s1", zoomMeetingId: "42"))
        XCTAssertEqual(named["session"] as? String, "s1"); XCTAssertEqual(named["zoomMeetingId"] as? String, "42")
        let end = try o(SessionLibraryRules.endBody(key: "k", title: "T", started: t0, ended: t0.addingTimeInterval(9), mode: .meeting, session: "s1"))
        XCTAssertEqual(end["session"] as? String, "s1"); XCTAssertNil(end["zoomMeetingId"])
        let room = try o(AccountRules.startBody(code: "123456", title: "T", started: t0, session: "s2"))
        XCTAssertEqual(room["session"] as? String, "s2")
        XCTAssertNil(try o(AccountRules.startBody(code: "123456", title: "T", started: t0))["session"])
        XCTAssertEqual(try o(AccountRules.saveBody(code: "123456", title: "T", started: t0, ended: t0, youtubeID: nil, crew: [], session: "s2"))["session"] as? String, "s2")
    }

    func testPrivateChatIsNeverAnItem() {
        XCTAssertNil(SessionLibraryRules.chatItem(cid: "a", from: "Sam", text: "psst", at: t0, take: nil, isPrivate: true))
        XCTAssertNil(SessionLibraryRules.chatItem(cid: "a", from: "Sam", text: "   ", at: t0, take: nil, isPrivate: false))
        XCTAssertNil(SessionLibraryRules.outsideChatLine(from: "Sam", text: "psst", at: t0, isPrivate: true))
        let item = SessionLibraryRules.chatItem(cid: "a", from: "Sam", text: "hello", at: t0, take: (2, 4200), isPrivate: false)
        XCTAssertEqual(item?.takeNo, 2); XCTAssertEqual(item?.takeMs, 4200); XCTAssertEqual(item?.at, 1_700_000_000_000)
    }

    func testEventBodyCarriesAtAndTake() throws {
        let item = try XCTUnwrap(SessionLibraryRules.clipItem(cid: "c", clipID: "id-1", markedAt: t0, takeNo: 1, startMs: 1000, endMs: 4000))
        let o = try XCTUnwrap(JSONSerialization.jsonObject(with: try XCTUnwrap(SessionLibraryRules.eventBody(item))) as? [String: Any])
        XCTAssertEqual(o["kind"] as? String, "clip"); XCTAssertEqual(o["take_no"] as? Int, 1); XCTAssertEqual(o["take_ms"] as? Int, 1000); XCTAssertEqual(o["end_ms"] as? Int, 4000)
        XCTAssertEqual((o["data"] as? [String: Any])?["id"] as? String, "id-1")
        XCTAssertNil(SessionLibraryRules.clipItem(cid: "c", clipID: "x", markedAt: t0, takeNo: 1, startMs: 5, endMs: 5))
        let outside = SessionLibraryRules.chatItem(cid: "a", from: "S", text: "x", at: t0, take: nil, isPrivate: false)!
        let b = try XCTUnwrap(JSONSerialization.jsonObject(with: try XCTUnwrap(SessionLibraryRules.eventBody(outside))) as? [String: Any])
        XCTAssertNil(b["take_no"]); XCTAssertNotNil(b["at"])
    }

    func testZoomReactionsAreCountedPerSecondPerEmoji() throws {
        var c = SessionLibraryRules.ReactionCounter()
        func n(_ item: SessionLibraryRules.Item?) -> Int? { item.flatMap { $0.dataJSON.data(using: .utf8) }.flatMap { (try? JSONSerialization.jsonObject(with: $0)) as? [String: Any] }?["n"] as? Int }
        XCTAssertEqual(n(c.add(emoji: "\u{1F44D}", at: t0, take: nil, cid: "1")), 1)
        XCTAssertEqual(n(c.add(emoji: "\u{1F44D}", at: t0.addingTimeInterval(0.4), take: nil, cid: "2")), 2)
        XCTAssertEqual(n(c.add(emoji: "\u{2764}\u{FE0F}", at: t0, take: nil, cid: "3")), 1)
        XCTAssertEqual(n(c.add(emoji: "\u{1F44D}", at: t0.addingTimeInterval(1.2), take: (1, 900), cid: "4")), 1, "a new second starts again")
        XCTAssertNil(c.add(emoji: " ", at: t0, take: nil, cid: "5"))
    }

    func testOutboxRoundTripAndSettling() {
        let a = SessionLibraryRules.chatItem(cid: "a", from: "S", text: "x", at: t0, take: nil, isPrivate: false)!
        let b = SessionLibraryRules.clipItem(cid: "b", clipID: "i", markedAt: t0, takeNo: 1, startMs: 0, endMs: 10)!
        XCTAssertEqual(SessionLibraryRules.decodeOutbox(SessionLibraryRules.encodeOutbox([a, b])), [a, b])
        XCTAssertEqual(SessionLibraryRules.decodeOutbox(SessionLibraryRules.encodeOutbox([a]) + "{half"), [a])
        XCTAssertTrue(SessionLibraryRules.settles(status: 201)); XCTAssertTrue(SessionLibraryRules.settles(status: 400))
        XCTAssertFalse(SessionLibraryRules.settles(status: 503)); XCTAssertFalse(SessionLibraryRules.settles(status: 409))
        XCTAssertEqual(SessionLibraryRules.appended(Array(repeating: a, count: 2000), [b]).count, 2000)
    }

    func testQueueAndTheAdoptionSheet() {
        func p(_ path: String) -> SessionLibraryRules.Pending { .init(path: path, key: path, title: path, started: t0, ended: nil, mode: "meeting") }
        var q = SessionLibraryRules.queueAdding([], p("a"))
        q = SessionLibraryRules.queueAdding(q, p("b")); q = SessionLibraryRules.queueAdding(q, p("a"))
        XCTAssertEqual(q.map(\.path), ["b", "a"], "adding again moves it, never doubles it")
        XCTAssertEqual(SessionLibraryRules.sheetTitle(count: 12), "Add 12 sessions from this Mac to your account")
        XCTAssertEqual(SessionLibraryRules.sheetTitle(count: 1), "Add 1 session from this Mac to your account")
        let parts = SessionLibraryRules.partition(q, ticked: ["a"])
        XCTAssertEqual(parts.add.map(\.path), ["a"]); XCTAssertEqual(parts.localOnly.map(\.path), ["b"])
        XCTAssertFalse(SessionLibraryRules.offersSheet(signedIn: false, queue: q))
        XCTAssertFalse(SessionLibraryRules.offersSheet(signedIn: true, queue: []))
        XCTAssertTrue(SessionLibraryRules.offersSheet(signedIn: true, queue: q))
        XCTAssertEqual(SessionLibraryRules.queueRemoving(q, paths: ["a"]).map(\.path), ["b"])
    }

    func testFoldersJoinRowsByTheStoredIdAndTheCacheRoundTrips() throws {
        var row = AccountRules.Row(id: "7", title: "Standup", started: t0, ownerName: "Ada", mine: true, youtubeID: "")
        row.mode = .meeting
        XCTAssertEqual(SessionLibraryRules.row(for: LibraryLink(id: "7", key: "k", rev: nil), in: [row])?.title, "Standup")
        XCTAssertNil(SessionLibraryRules.row(for: LibraryLink(id: "8", key: "k", rev: nil), in: [row]))
        XCTAssertNil(SessionLibraryRules.row(for: nil, in: [row]))
        let back = SessionLibraryRules.restore(try XCTUnwrap(SessionLibraryRules.cache([row])))
        XCTAssertEqual(back.first?.id, "7"); XCTAssertEqual(back.first?.mode, .meeting); XCTAssertEqual(back.first?.started, t0)
    }

    func testListDecodesTheMode() throws {
        let rows = AccountRules.decodeList(Data(#"{"sessions":[{"id":"1","title":"A","started":1,"mine":true,"mode":"stage"},{"id":"2","title":"B","started":1,"mine":true}]}"#.utf8))
        XCTAssertEqual(rows?.map(\.mode), [.stage, nil])
    }

    func testAnEmptyFolderWithOnlyBookkeepingIsStillEmpty() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("lib-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        try Data(#"{"mode":"meeting","library":{"id":"7","key":"k"}}"#.utf8).write(to: dir.appendingPathComponent("session.json"))
        XCTAssertTrue(SessionFolderRules.isEffectivelyEmpty(dir))
        try Data("{\"at\":1}\n".utf8).write(to: dir.appendingPathComponent("chat.jsonl"))
        XCTAssertFalse(SessionFolderRules.isEffectivelyEmpty(dir), "a chat line outside any recording keeps the session")
    }

    func testOrphansAreMyOpenRowsWithAFolderWhileNothingRuns() {
        func row(_ id: String, mine: Bool = true, open: Bool = false, notEnded: Bool = false, ended: Date? = nil, unexpected: Bool = false) -> AccountRules.Row {
            var r = AccountRules.Row(id: id, title: id, started: t0, ownerName: "", mine: mine, youtubeID: "")
            r.isOpen = open; r.notEnded = notEnded; r.ended = ended; r.endedUnexpectedly = unexpected
            return r
        }
        let end = t0.addingTimeInterval(600)
        let folders = ["a", "b", "c", "d", "e"].map { SessionLibraryRules.FolderFacts(path: "/f/\($0)", linkID: $0, lastTakeEnd: $0 == "a" ? end : nil) }
        let rows = [row("a", open: true), row("b", notEnded: true), row("c", mine: false, open: true), row("d", ended: end), row("e", unexpected: true), row("z", open: true)]
        let got = SessionLibraryRules.orphans(rows: rows, folders: folders, runningPaths: [], sessionRunning: false)
        XCTAssertEqual(got, [.init(id: "a", ended: end), .init(id: "b", ended: nil)], "mine, open, with a folder; z has no folder here")
        XCTAssertEqual(SessionLibraryRules.orphans(rows: rows, folders: folders, runningPaths: ["/f/a"], sessionRunning: false).map(\.id), ["b"])
        XCTAssertTrue(SessionLibraryRules.orphans(rows: rows, folders: folders, runningPaths: [], sessionRunning: true).isEmpty)
        XCTAssertEqual(SessionLibraryRules.orphans(rows: [row("a", open: true)], folders: [.init(path: "/f/a", linkID: "a", lastTakeEnd: t0.addingTimeInterval(-5))], runningPaths: [], sessionRunning: false).first?.ended, t0, "never before the start")
    }
}
