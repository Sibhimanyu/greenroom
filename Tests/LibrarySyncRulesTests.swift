import XCTest

final class LibrarySyncRulesTests: XCTestCase {
    private typealias R = LibrarySyncRules

    private func row(_ id: String, rev: Int = 0, title: String = "T", mine: Bool = true, key: String = "") -> AccountRules.Row {
        var r = AccountRules.Row(id: id, title: title, started: Date(timeIntervalSince1970: 1000), ownerName: "", mine: mine, youtubeID: "")
        r.rev = rev; r.localKey = key
        return r
    }

    func testTheConfirmWordsDescribeRetainedCopies() {
        XCTAssertEqual(R.deleteMessage, "Delete this session from the cloud? It moves to Recently deleted for 30 days. Copies on your Macs stay there.")
        XCTAssertEqual(R.workDriveFull, "WorkDrive is full")
    }

    func testRevNewer() {
        XCTAssertTrue(R.isNewer(rowRev: 2, linkRev: 1))
        XCTAssertFalse(R.isNewer(rowRev: 1, linkRev: 1))
        XCTAssertTrue(R.isNewer(rowRev: 1, linkRev: nil))
        XCTAssertFalse(R.isNewer(rowRev: 0, linkRev: nil))
    }

    func testFolderUpdatesTakeNewerRowsOnlyAndNotWhileARenameWaits() {
        let folders = [R.FolderState(path: "/a", link: LibraryLink(id: "1", key: "k", rev: 1), title: "Old"),
                       R.FolderState(path: "/b", link: LibraryLink(id: "2", key: "k", rev: 3), title: "Same"),
                       R.FolderState(path: "/c", link: LibraryLink(id: "3", key: "k", rev: 0), title: "Mine"),
                       R.FolderState(path: "/d", link: nil, title: nil)]
        let rows = [row("1", rev: 2, title: "New"), row("2", rev: 3), row("3", rev: 5, title: "Server")]
        let waiting = [R.rename(cid: "c", id: "3", title: "Mine", baseRev: 0)]
        XCTAssertEqual(R.folderUpdates(rows: rows, folders: folders, outbox: waiting), [.init(path: "/a", title: "New", rev: 2)])
    }

    func testRenamesMergeAndKeepTheOlderBase() {
        var box = R.enqueue([], R.rename(cid: "1", id: "s", title: "A", baseRev: 4))
        box = R.enqueue(box, R.rename(cid: "2", id: "s", title: "B", baseRev: 4))
        XCTAssertEqual(box.count, 1)
        XCTAssertEqual(box[0].title, "B"); XCTAssertEqual(box[0].baseRev, 4)
    }

    func testTrashDropsRenamesAndCancelsAWaitingRestore() {
        var box = R.enqueue([], R.rename(cid: "1", id: "s", title: "A", baseRev: 0))
        box = R.enqueue(box, .init(cid: "2", op: .trash, id: "s"))
        XCTAssertEqual(box.map(\.op), [.trash])
        box = R.enqueue(box, .init(cid: "3", op: .restore, id: "s"))
        XCTAssertTrue(box.isEmpty)
        box = R.enqueue([.init(cid: "4", op: .restore, id: "s")], .init(cid: "5", op: .trash, id: "s"))
        XCTAssertTrue(box.isEmpty)
    }

    func testAnswers() {
        XCTAssertEqual(R.answer(status: 200, body: Data(#"{"rev":3}"#.utf8), op: .rename), .done(rev: 3))
        XCTAssertEqual(R.answer(status: 409, body: Data(#"{"error":"conflict","title":"Web","rev":7}"#.utf8), op: .rename), .conflict(title: "Web", rev: 7))
        XCTAssertEqual(R.answer(status: 409, body: nil, op: .trash), .drop)
        XCTAssertEqual(R.answer(status: 429, body: nil, op: .rename), .keep)
        XCTAssertEqual(R.answer(status: 503, body: nil, op: .rename), .keep)
        XCTAssertEqual(R.answer(status: nil, body: nil, op: .trash), .keep)
        XCTAssertEqual(R.answer(status: 404, body: nil, op: .trash), .drop)
        XCTAssertEqual(R.answer(status: 403, body: nil, op: .rename), .drop)
    }

    func testRebaseAfterADoneWrite() {
        let box = [R.rename(cid: "1", id: "s", title: "A", baseRev: 1), R.rename(cid: "2", id: "o", title: "B", baseRev: 1)]
        XCTAssertEqual(R.rebased(box, id: "s", rev: 5).map { $0.baseRev }, [5, 1])
    }

    func testRequestsAndBodies() {
        XCTAssertEqual(R.request(for: R.rename(cid: "c", id: "s", title: "T", baseRev: 2)).method, "PATCH")
        XCTAssertEqual(R.request(for: .init(cid: "c", op: .trash, id: "s")).path, "/api/library/sessions/s/trash")
        XCTAssertEqual(R.request(for: .init(cid: "c", op: .restore, id: "s")).path, "/api/library/sessions/s/restore")
        let o = try? JSONSerialization.jsonObject(with: R.body(for: R.rename(cid: "c", id: "s", title: "T", baseRev: 2))!) as? [String: Any]
        XCTAssertEqual(o?["baseRev"] as? Int, 2); XCTAssertEqual(o?["title"] as? String, "T"); XCTAssertEqual(o?["cid"] as? String, "c")
    }

    func testOutboxFileRoundTripsAndSkipsHalfLines() {
        let box = [R.rename(cid: "1", id: "s", title: "A", baseRev: 1), .init(cid: "2", op: .trash, id: "s")]
        XCTAssertEqual(R.decode(R.encode(box)), box)
        XCTAssertEqual(R.decode(R.encode(box) + "{\"cid\":\"3\",\"op\":\"tr").count, 2)
    }

    func testOnlyRowsSeenTrashedUnlinkFolders() {
        let folders = [R.FolderRef(path: "/seen", linkID: "t"), R.FolderRef(path: "/missing", linkID: "gone"), R.FolderRef(path: "/none", linkID: nil),
                       R.FolderRef(path: "/restored", linkID: "r"), R.FolderRef(path: "/busy", linkID: "t2")]
        let go = R.foldersToUnlink(seenTrashed: ["t", "r", "t2"], live: ["r"], folders: folders, busy: ["/busy"], signedIn: true)
        XCTAssertEqual(go.map(\.path), ["/seen"])
        XCTAssertTrue(R.foldersToUnlink(seenTrashed: ["t"], live: [], folders: folders, busy: [], signedIn: false).isEmpty)
        XCTAssertTrue(R.foldersToUnlink(seenTrashed: [], live: [], folders: folders, busy: [], signedIn: true).isEmpty)
    }

    func testDeletedShareRecordCannotRelinkTheFolder() {
        XCTAssertTrue(R.ignoresDeletedShare(deletedLinkID: "old", recordID: "old"))
        XCTAssertFalse(R.ignoresDeletedShare(deletedLinkID: "old", recordID: "new"))
        XCTAssertFalse(R.ignoresDeletedShare(deletedLinkID: nil, recordID: "old"))
        XCTAssertFalse(R.ignoresDeletedShare(deletedLinkID: "old", recordID: nil))
    }

    func testCloudDeleteRequiresARow() {
        XCTAssertTrue(R.canDeleteFromCloud(id: "s"))
        XCTAssertFalse(R.canDeleteFromCloud(id: ""))
        XCTAssertFalse(R.canDeleteFromCloud(id: "  "))
    }

    func testRestoredFolderRelinksOnlyAfterLiveRowAndPendingTrash() {
        let link = LibraryLink(id: "s", key: "k", rev: 3)
        XCTAssertNil(R.restoredLink(link, live: [], outbox: []))
        XCTAssertNil(R.restoredLink(link, live: ["s"], outbox: [.init(cid: "c", op: .trash, id: "s")]))
        XCTAssertEqual(R.restoredLink(link, live: ["s"], outbox: []), link)
        XCTAssertNil(R.restoredLink(nil, live: ["s"], outbox: []))
    }

    func testHiddenCardAndPutBack() {
        XCTAssertTrue(R.hidesCard(linkID: "t", seenTrashed: ["t"], live: []))
        XCTAssertFalse(R.hidesCard(linkID: "t", seenTrashed: ["t"], live: ["t"]))
        XCTAssertFalse(R.hidesCard(linkID: nil, seenTrashed: ["t"], live: []))
        XCTAssertEqual(R.putBack(trashedAt: "/T/x", originalPath: "/S/x", exists: { $0 == "/T/x" })?.to, "/S/x")
        XCTAssertNil(R.putBack(trashedAt: "/T/x", originalPath: "/S/x", exists: { _ in true }))
        XCTAssertNil(R.putBack(trashedAt: nil, originalPath: "/S/x", exists: { _ in false }))
        XCTAssertNil(R.putBack(trashedAt: "/T/x", originalPath: "/S/x", exists: { _ in false }))
    }

    private func input(_ edit: (inout R.AutoUploadInput) -> Void = { _ in }) -> R.AutoUploadInput {
        var i = R.AutoUploadInput(setting: true, signedIn: true, connected: true, isOwnSession: true, alreadyInCloud: false, recording: false,
                                  onPower: true, onWiFi: true, freeBytes: 10_000_000_000, neededBytes: 300_000_000)
        edit(&i); return i
    }

    func testAutoUploadDecisions() {
        XCTAssertEqual(R.autoUpload(input()), .start)
        XCTAssertEqual(R.autoUpload(input { $0.setting = false }), .never)
        XCTAssertEqual(R.autoUpload(input { $0.connected = false }), .never)
        XCTAssertEqual(R.autoUpload(input { $0.alreadyInCloud = true }), .never)
        XCTAssertEqual(R.autoUpload(input { $0.hasRecording = false }), .never)
        XCTAssertEqual(R.autoUpload(input { $0.hasRecording = false; $0.onPower = false }), .never)
        XCTAssertEqual(R.autoUpload(input { $0.recording = true; $0.onPower = false }), .wait("Waiting for the recording to stop"))
        // On battery: above 20% it goes (owner, 2026-12-22).
        XCTAssertEqual(R.autoUpload(input { $0.onPower = false; $0.batteryPercent = 21 }), .start)
        XCTAssertEqual(R.autoUpload(input { $0.onPower = false; $0.batteryPercent = 20 }), .wait(R.waitingForPower))
        XCTAssertEqual(R.autoUpload(input { $0.onPower = false }), .wait(R.waitingForPower), "a charge that cannot be read waits")
        XCTAssertEqual(R.autoUpload(input { $0.batteryPercent = 5 }), .start, "plugged in: any charge")
        XCTAssertEqual(R.autoUpload(input { $0.onWiFi = false }), .wait("Waiting for Wi-Fi"))
        XCTAssertEqual(R.autoUpload(input { $0.freeBytes = 100 }), .stop("WorkDrive is full"))
        XCTAssertEqual(R.autoUpload(input { $0.freeBytes = nil }), .start)
        XCTAssertTrue(R.autoUploadOn(stored: nil)); XCTAssertFalse(R.autoUploadOn(stored: false))
        XCTAssertGreaterThan(R.neededBytes(fileSizes: [1000, 2000]), 3000)
    }

    func testMigrationIDOrder() {
        let rows = [row("share"), row("keyed", key: "folder"), row("cover"), row("theirs", mine: false)]
        XCTAssertEqual(R.migrationID(shareSessionID: "share", folderKey: "folder", coveringID: "cover", rows: rows), "share")
        XCTAssertEqual(R.migrationID(shareSessionID: "nope", folderKey: "folder", coveringID: "cover", rows: rows), "keyed")
        XCTAssertEqual(R.migrationID(shareSessionID: nil, folderKey: "x", coveringID: "cover", rows: rows), "cover")
        XCTAssertNil(R.migrationID(shareSessionID: "theirs", folderKey: "x", coveringID: nil, rows: rows))
        XCTAssertTrue(R.shouldMigrate(done: false, signedIn: true, listLoaded: true))
        XCTAssertFalse(R.shouldMigrate(done: true, signedIn: true, listLoaded: true))
        XCTAssertFalse(R.shouldMigrate(done: false, signedIn: false, listLoaded: true))
    }

    func testRecentlyDeletedItemAndLines() {
        XCTAssertTrue(R.showsRecentlyDeleted(signedIn: true, count: 1))
        XCTAssertFalse(R.showsRecentlyDeleted(signedIn: true, count: 0))
        XCTAssertFalse(R.showsRecentlyDeleted(signedIn: false, count: 3))
        XCTAssertTrue(R.deletesLine(Date(timeIntervalSince1970: 1_700_000_000)).hasPrefix("Deletes on "))
        XCTAssertEqual(R.renamedElsewhere("X"), "Renamed elsewhere to \u{201C}X\u{201D}")
    }

    func testRowDecodesRevAndTrashDates() {
        let json = #"{"sessions":[{"id":"a","title":"T","rev":4,"trashed":"2026-12-01T10:00:00.000Z","purgeAt":"2026-12-31T10:00:00Z"}]}"#
        let r = AccountRules.decodeList(Data(json.utf8))?.first
        XCTAssertEqual(r?.rev, 4)
        XCTAssertNotNil(r?.trashed); XCTAssertNotNil(r?.purgeAt)
        let back = SessionLibraryRules.restore(SessionLibraryRules.cache(r.map { [$0] } ?? [])!).first
        XCTAssertEqual(back?.rev, 4); XCTAssertEqual(back?.purgeAt, r?.purgeAt)
    }

    // An upload still waiting when Greenroom quits is waiting when it opens again (owner, 2026-12-22).
    func testTheWaitingListKeepsOneEntryPerSessionAndSurvivesAQuit() throws {
        var q = R.AutoUploadQueue()
        q.put(.init(folder: "/a", ownerID: nil, ownerEmail: nil))
        q.put(.init(folder: "/b", ownerID: "2", ownerEmail: "b"))
        q.put(.init(folder: "/a", ownerID: "1", ownerEmail: "a"))
        XCTAssertEqual(q.items.map(\.folder), ["/a", "/b"])
        XCTAssertEqual(q.items[0].ownerID, "1")
        XCTAssertEqual(try JSONDecoder().decode(R.AutoUploadQueue.self, from: JSONEncoder().encode(q)), q)
        q.remove("/a")
        XCTAssertEqual(q.items.map(\.folder), ["/b"])
    }

    func testOnlyASignInOrConnectionProblemKeepsASessionWaiting() {
        XCTAssertTrue(R.neverForNow(input { $0.connected = false }))
        XCTAssertTrue(R.neverForNow(input { $0.signedIn = false }))
        XCTAssertFalse(R.neverForNow(input { $0.setting = false; $0.connected = false }))
        XCTAssertFalse(R.neverForNow(input { $0.alreadyInCloud = true; $0.connected = false }))
        XCTAssertFalse(R.neverForNow(input { $0.hasRecording = false; $0.connected = false }))
    }
}
