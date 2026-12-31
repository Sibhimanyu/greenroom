import XCTest

/// Accounts, stored data and background work on this Mac (account-safety.md AM2 to AM6): queued work stays with the account that
/// queued it, files from before stamps still decode, and nothing is lost by signing out and in again.
final class AccountSafetyTests: XCTestCase {
    private let R = AccountRules.self
    private let a = AccountRules.Owner(id: "A", email: "a@x.com")

    private func json(_ o: Any) -> Data { try! JSONSerialization.data(withJSONObject: o) }
    private func decode<T: Decodable>(_ text: String, _: T.Type) throws -> T { try JSONDecoder().decode(T.self, from: Data(text.utf8)) }
    private func row(_ id: String, mine: Bool = true) -> LibraryRowInfo {
        LibraryRowInfo(id: id, title: "t", started: Date(), ownerName: "", mine: mine, hasPackage: false, canEdit: false, cloud: nil, sharedCount: 0, isOpen: false, mode: nil)
    }

    func testTheAccountIDIsTheServersUserIdAndA503KeepsTheSignIn() {
        XCTAssertEqual(R.decodeMe(json(["signedIn": true, "userId": "42", "email": "a@x.com", "name": "A"]), status: 200),
                       .signedIn(AccountRules.Profile(name: "A", email: "a@x.com", userId: "42")))
        XCTAssertEqual(R.decodeMe(json(["signedIn": true, "email": "a@x.com"]), status: 200), .signedIn(AccountRules.Profile(name: "a@x.com", email: "a@x.com")))
        XCTAssertEqual(R.decodeMe(json(["error": "Try again.", "code": "unavailable"]), status: 503), .unknown)
    }

    func testWhoMayRunQueuedWork() {
        XCTAssertFalse(R.mayRun(owner: "A", current: nil), "nothing is sent while the account is not known")
        XCTAssertFalse(R.mayRun(owner: nil, current: nil, serverChecks: true, asked: true))
        XCTAssertTrue(R.mayRun(owner: "A", current: "A"))
        XCTAssertFalse(R.mayRun(owner: "A", current: "B", serverChecks: true, asked: true), "never to another account")
        XCTAssertFalse(R.mayRun(owner: nil, current: "B"), "an old record with no session is not taken silently")
        XCTAssertTrue(R.mayRun(owner: nil, current: "B", serverChecks: true))
        XCTAssertTrue(R.mayRun(owner: nil, current: "B", asked: true))
        XCTAssertTrue(R.waits(owner: "A", current: "B"))
        XCTAssertFalse(R.waits(owner: nil, current: "B"))
        XCTAssertTrue(R.visible(owner: "A", current: nil))
        XCTAssertFalse(R.visible(owner: "A", current: "B"))
        XCTAssertTrue(R.dropsOnRefusal(owner: "A", current: "A"))
        XCTAssertFalse(R.dropsOnRefusal(owner: nil, current: "A"))
        XCTAssertFalse(R.dropsOnRefusal(owner: "A", current: "B"))
        XCTAssertEqual(R.waitingLine("a@x.com"), "Waiting for a@x.com to sign in")
        XCTAssertEqual(R.waitingLine(""), "Waiting for its owner to sign in")
    }

    func testFilesFromEarlierBuildsStillDecode() throws {
        let share = try decode(#"{"folderPath":"/s","title":"T","recipients":["p@x.com"],"role":"viewer","note":"","options":{},"remoteFolders":{},"uploaded":[],"remoteFileIDs":{},"sharedWith":[],"created":"","jobOpen":true,"stopped":false}"#.replacingOccurrences(of: "\"options\":{}", with: "\"options\":" + String(decoding: try JSONEncoder().encode(ShareOptions()), as: UTF8.self)), ShareRecord.self)
        XCTAssertNil(share.ownerID)
        XCTAssertTrue(share.jobOpen)
        XCTAssertNil(try decode(#"{"sessionID":"s","folder":"/s","path":"t.versions/1.version.json"}"#, DirectVersionJob.self).ownerID)
        XCTAssertNil(try decode(#"{"sessionID":"s","folder":"/s","file":"/f.mp4","title":"T","remoteName":"r.mp4","size":1,"stage":"start"}"#, RenderUploadJob.self).ownerID)
        XCTAssertNil(try decode(#"{"items":[{"folder":"/s","take":"/s/t.mp4","versionID":"1","readyAt":0}]}"#, SharedVideoRules.Queue.self).items[0].ownerID)
        XCTAssertNil(LibrarySyncRules.decode(#"{"cid":"c","id":"r","op":"trash"}"#)[0].owner)
        XCTAssertNil(SessionLibraryRules.decodeOutbox(#"{"at":1,"cid":"c","dataJSON":"{}","kind":"chat"}"#)[0].owner)
        XCTAssertNil(try decode(#"{"path":"/s","key":"k","title":"T","started":0,"mode":"meeting"}"#, SessionLibraryRules.Pending.self).owner)
    }

    /// Queue as A, sign in as B, relaunch (the file is read again), sign in as A.
    func testTheLibraryOutboxWaitsForItsAccountAcrossASwitchAndARelaunch() {
        var box = LibrarySyncRules.enqueue([], LibrarySyncRules.OutboxItem(cid: "1", op: .rename, id: "r", title: "new", baseRev: 1, owner: "A"))
        XCTAssertNil(LibrarySyncRules.next(box, account: nil))
        XCTAssertNil(LibrarySyncRules.next(box, account: "B"))
        box = LibrarySyncRules.enqueue(box, LibrarySyncRules.OutboxItem(cid: "2", op: .trash, id: "r", owner: "B"))
        XCTAssertEqual(box.map(\.cid), ["1", "2"], "B's trash does not remove A's waiting rename")
        box = LibrarySyncRules.stamped(LibrarySyncRules.decode(LibrarySyncRules.encode(box)), owner: "B")
        XCTAssertEqual(LibrarySyncRules.next(box, account: "B")?.cid, "2")
        XCTAssertEqual(LibrarySyncRules.next(box, account: "A")?.cid, "1")
    }

    func testAnOldOutboxGoesToTheFirstKnownAccount() {
        let old = LibrarySyncRules.decode(#"{"cid":"c","id":"r","op":"trash"}"#)
        XCTAssertNil(LibrarySyncRules.next(old, account: "A"), "not sent before it is stamped")
        XCTAssertEqual(LibrarySyncRules.next(LibrarySyncRules.stamped(old, owner: "A"), account: "A")?.cid, "c")
    }

    func testSessionEventsAndWaitingSessionsStayWithTheirAccount() {
        var item = SessionLibraryRules.Item(cid: "c", kind: "chat", at: 1, dataJSON: "{}")
        item.owner = "A"
        let back = SessionLibraryRules.decodeOutbox(SessionLibraryRules.encodeOutbox([item]))
        XCTAssertNil(SessionLibraryRules.next(SessionLibraryRules.stamped(back, owner: "B"), account: "B"))
        XCTAssertEqual(SessionLibraryRules.next(back, account: "A")?.cid, "c")
        func p(_ path: String, _ owner: String?) -> SessionLibraryRules.Pending {
            SessionLibraryRules.Pending(path: path, key: path, title: path, started: Date(), mode: "meeting", owner: owner)
        }
        let queue = [p("a", "A"), p("out", nil), p("b", "B")]
        XCTAssertEqual(SessionLibraryRules.offered(queue, account: "B").map(\.path), ["out", "b"])
        XCTAssertEqual(SessionLibraryRules.offered(queue, account: nil), [])
    }

    func testCloudRecordsOfAnotherAccountAreNotCorrectedByThisOnesRows() {
        var mine = ShareRecord(folderPath: "/m", title: "m", recipients: [], role: .viewer, note: "", options: ShareOptions())
        mine.sessionID = "r1"
        var theirs = mine; theirs.folderPath = "/t"; theirs.sessionID = "r2"; theirs.ownerID = "A"
        var queued = mine; queued.folderPath = "/q"; queued.sessionID = "r3"; queued.jobOpen = true
        XCTAssertTrue(ShareReconcileRules.leaves(theirs, rows: [], account: "B"))
        XCTAssertTrue(ShareReconcileRules.leaves(queued, rows: [], account: "B"), "a queued upload from before stamps keeps its session")
        XCTAssertFalse(ShareReconcileRules.leaves(mine, rows: [], account: "B"))
        XCTAssertFalse(ShareReconcileRules.leaves(theirs, rows: [], account: "A"))
        let adopted = ShareReconcileRules.adopted([mine, theirs, queued], rows: [row("r1"), row("r2"), row("r3", mine: false)], account: AccountRules.Owner(id: "B", email: "b@x.com"))
        XCTAssertEqual(adopted.map(\.ownerID), ["B", "A", nil])
    }

    func testARecordKeepsItsOwnerThroughTheStore() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("shares-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        var r = ShareRecord(folderPath: "/s", title: "s", recipients: [], role: .viewer, note: "", options: ShareOptions())
        r.ownerID = a.id; r.ownerEmail = a.email; r.jobOpen = true
        FileShareStore(url: url).save(r)
        let again = try XCTUnwrap(FileShareStore(url: url).load().first)
        XCTAssertFalse(R.mayRun(owner: again.ownerID, current: "B", serverChecks: again.sessionID != nil))
        XCTAssertTrue(R.mayRun(owner: again.ownerID, current: "A"))
        XCTAssertEqual(again.ownerEmail, "a@x.com")
    }

    func testASwitchStopIsNotAPersonsCancel() {
        let c = TransferControl()
        c.cancel()
        XCTAssertFalse(c.isSuspended)
        let s = TransferControl()
        s.suspend()
        XCTAssertTrue(s.isCancelled && s.isSuspended)
    }

    func testAnOwedSharedVideoRemembersWhoSaved() throws {
        var q = SharedVideoRules.Queue()
        q.saved(folder: "/s", take: "/s/t.mp4", versionID: "1", now: Date(), owner: a)
        let back = try JSONDecoder().decode(SharedVideoRules.Queue.self, from: JSONEncoder().encode(q))
        XCTAssertEqual(back.items.first?.ownerID, "A")
        XCTAssertEqual(back.items.first?.ownerEmail, "a@x.com")
    }

    func testOwnAppChoicesAreEachAccountsOwn() {
        let name = "account-safety-\(UUID().uuidString)"
        let d = UserDefaults(suiteName: name)!
        defer { d.removePersistentDomain(forName: name) }
        let old = ConnectionsRules.keySharingKey(.zoom, account: nil)
        XCTAssertEqual(old, "connections.keySharing.zoom", "the earlier builds' key")
        d.set("account", forKey: old)
        d.set(5.0, forKey: ConnectionsRules.editedAtKey(.zoom, account: nil))
        ConnectionsRules.assignOwnAppValues(d, to: "A")
        XCTAssertEqual(d.string(forKey: ConnectionsRules.keySharingKey(.zoom, account: "A")), "account")
        XCTAssertEqual(d.double(forKey: ConnectionsRules.editedAtKey(.zoom, account: "A")), 5)
        XCTAssertNil(d.object(forKey: old))
        XCTAssertNil(d.string(forKey: ConnectionsRules.keySharingKey(.zoom, account: "B")), "B is asked")
        ConnectionsRules.assignOwnAppValues(d, to: "B")
        XCTAssertNil(d.string(forKey: ConnectionsRules.keySharingKey(.zoom, account: "B")))
        d.set("account", forKey: old)
        ConnectionsRules.assignOwnAppValues(d, to: nil)
        XCTAssertNil(d.object(forKey: old), "nobody signed in at first launch: forgotten")
    }

    func testAKeychainThatRefusesLeavesNothingLinked() async {
        var revoked: [String] = []
        let ok = await R.keepToken("t", save: { _ in true }, revoke: { revoked.append($0) })
        XCTAssertTrue(ok)
        XCTAssertEqual(revoked, [])
        let failed = await R.keepToken("t", save: { _ in false }, revoke: { revoked.append($0) })
        XCTAssertFalse(failed)
        XCTAssertEqual(revoked, ["t"])
    }

    func testARowClosedAsLostGetsThisMacsLaterEnd() {
        let start = Date(timeIntervalSince1970: 1000)
        var lost = AccountRules.Row(id: "r", title: "t", started: start, ownerName: "", mine: true, youtubeID: "")
        lost.endedUnexpectedly = true
        lost.ended = start.addingTimeInterval(60)
        func orphans(_ end: TimeInterval?, running: Bool = false) -> [SessionLibraryRules.Orphan] {
            SessionLibraryRules.orphans(rows: [lost], folders: [.init(path: "/s", linkID: "r", lastTakeEnd: end.map { start.addingTimeInterval($0) })],
                                        runningPaths: [], sessionRunning: running)
        }
        XCTAssertEqual(orphans(3600), [.init(id: "r", ended: start.addingTimeInterval(3600))])
        XCTAssertEqual(orphans(60), [], "already there")
        XCTAssertEqual(orphans(30), [], "never earlier")
        XCTAssertEqual(orphans(nil), [])
        XCTAssertEqual(orphans(3 * 86400), [], "a video made in the folder days later is not the session")
        XCTAssertEqual(orphans(3600, running: true), [])
    }
}
