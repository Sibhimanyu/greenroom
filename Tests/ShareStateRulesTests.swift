import XCTest

final class ShareStateRulesTests: XCTestCase {
    private func entry(_ updated: String = "2026-12-18T10:00:00Z") -> SharedEntry {
        SharedEntry(remoteFolderID: "f1", title: "Maths", fromName: "Sam", sharedAt: nil, updated: updated, lengthSeconds: 60, sizeBytes: 5)
    }

    private func record(_ done: String?, hidden: Bool = false) -> SharedRecord {
        SharedRecord(remoteFolderID: "f1", title: "Maths", fromName: "Sam", localFolder: "/x", downloadedUpdated: done, hidden: hidden)
    }

    func testSharedStates() {
        XCTAssertEqual(SharedListRules.state(entry: entry(), record: nil, progress: nil, failure: nil), .inWorkDrive)
        XCTAssertEqual(SharedListRules.state(entry: entry(), record: record(nil), progress: nil, failure: nil), .inWorkDrive)
        XCTAssertEqual(SharedListRules.state(entry: entry(), record: record(nil), progress: 0.4, failure: nil), .downloading(fraction: 0.4))
        XCTAssertEqual(SharedListRules.state(entry: entry(), record: record("2026-12-18T10:00:00Z"), progress: nil, failure: nil), .ready)
        XCTAssertEqual(SharedListRules.state(entry: entry("2026-12-18T12:00:00Z"), record: record("2026-12-18T10:00:00Z"), progress: nil, failure: nil), .updated)
        XCTAssertEqual(SharedListRules.state(entry: entry(), record: nil, progress: nil, failure: "No internet"), .failed("No internet"))
        // An older manifest than the one downloaded is not an update.
        XCTAssertEqual(SharedListRules.state(entry: entry("2026-12-17T10:00:00Z"), record: record("2026-12-18T10:00:00Z"), progress: nil, failure: nil), .ready)
        XCTAssertEqual(SharedState.downloading(fraction: 0.4).label, "Downloading 40%")
        XCTAssertEqual(SharedState.inWorkDrive.label, "In WorkDrive")
    }

    func testRowsHideRemovedAndKeepDownloadsWhoseShareWentAway() {
        let other = SharedEntry(remoteFolderID: "f2", title: "Art", fromName: "Kim", sharedAt: Date(timeIntervalSince1970: 50), updated: "x", lengthSeconds: nil, sizeBytes: 1)
        let rows = SharedListRules.rows(entries: [entry(), other],
                                        records: [record("2026-12-18T10:00:00Z", hidden: true),
                                                  SharedRecord(remoteFolderID: "gone", title: "Old", fromName: "Lee", localFolder: "/y", downloadedUpdated: "u")],
                                        progress: [:], failures: [:])
        XCTAssertEqual(rows.map(\.entry.remoteFolderID).sorted(), ["f2", "gone"])
        XCTAssertTrue(rows.first { $0.id == "gone" }!.gone)
        XCTAssertEqual(rows.first { $0.id == "gone" }?.state, .ready)
        XCTAssertEqual(rows.first { $0.id == "f2" }?.state, .inWorkDrive)
    }

    func testRefreshTimingOnOpenAndEveryFewMinutes() {
        let now = Date(timeIntervalSince1970: 10_000)
        XCTAssertTrue(SharedListRules.needsRefresh(last: nil, now: now))
        XCTAssertFalse(SharedListRules.needsRefresh(last: now.addingTimeInterval(-60), now: now))
        XCTAssertTrue(SharedListRules.needsRefresh(last: now.addingTimeInterval(-301), now: now))
    }

    func testFolderNamesUnderShared() {
        XCTAssertEqual(ShareDownloadRules.folderName(title: "Maths 2", from: "Sam", taken: []), "Maths 2 (from Sam)")
        XCTAssertEqual(ShareDownloadRules.folderName(title: "Maths 2", from: "Sam", taken: ["Maths 2 (from Sam)"]), "Maths 2 (from Sam) (2)")
        XCTAssertEqual(ShareDownloadRules.folderName(title: "A/B", from: "", taken: []), "A-B")
        XCTAssertEqual(ShareDownloadRules.folderName(title: "", from: "Sam", taken: []), "Session (from Sam)")
    }

    func testDownloadPlanKeepsWhatMatches() {
        var m = ShareManifest()
        m.files = [ShareFile(path: "a", size: 1, hash: "h1"), ShareFile(path: "b.edit.json", size: 5, hash: "h2"), ShareFile(path: "c.mp4", size: 900, hash: "h3")]
        let plan = ShareDownloadRules.plan(manifest: m) { ["a": "h1", "b.edit.json": "old"][$0] }
        XCTAssertEqual(plan.keep.map(\.path), ["a"])
        XCTAssertEqual(plan.download.map(\.path), ["b.edit.json", "c.mp4"])
        XCTAssertEqual(plan.bytes, 905)
    }

    func testPathsFromAManifestMustStayInside() {
        XCTAssertTrue(ShareDownloadRules.isSafe("T layers/screen.mp4"))
        XCTAssertFalse(ShareDownloadRules.isSafe("/etc/passwd"))
        XCTAssertFalse(ShareDownloadRules.isSafe("../x"))
        XCTAssertFalse(ShareDownloadRules.isSafe("a/../../x"))
        XCTAssertFalse(ShareDownloadRules.isSafe(""))
        XCTAssertTrue(ShareDownloadRules.needsLocalizing("T.edit.json"))
        XCTAssertFalse(ShareDownloadRules.needsLocalizing("T.versions/a.version.json"))
    }

    func testStatusLineAndPill() {
        let now = Date(timeIntervalSince1970: 100_000)
        var r = ShareRecord(folderPath: "/s", title: "Maths", recipients: ["a@x.com", "b@x.com"], role: .editor, note: "", options: ShareOptions())
        XCTAssertEqual(ShareStatusRules.line(r, now: now), "Shared with 2 people")
        r.lastUpdated = now.addingTimeInterval(-180)
        XCTAssertEqual(ShareStatusRules.line(r, now: now), "Shared with 2 people \u{B7} Updated 3 min ago")
        XCTAssertEqual(ShareProgressRules.pillText(name: "Maths", fraction: 0.5, paused: false, updating: false), "Sharing Maths \u{B7} 50%")
        XCTAssertEqual(ShareProgressRules.pillText(name: "Maths", fraction: 0.5, paused: true, updating: true), "Updating share of Maths paused \u{B7} 50%")
        XCTAssertEqual(ShareProgressRules.fraction(done: 5, total: 0), 0)
        XCTAssertTrue(ShareProgressRules.shouldPause(recordingActive: true))
        XCTAssertEqual(ShareRole.viewer.title, "Can view")
        XCTAssertEqual(ShareRole.editor.title, "Can edit")
    }

    func testRecordSurvivesEncoding() throws {
        var r = ShareRecord(folderPath: "/s", title: "T", recipients: ["a@x.com"], role: .viewer, note: "hi", options: ShareOptions(includeChat: false, includeQuestions: true))
        r.uploaded = [ShareFile(path: "a", size: 1, hash: "h")]
        r.remoteFolders = ["T layers": "id9"]
        r.jobOpen = true
        let back = try JSONDecoder().decode(ShareRecord.self, from: JSONEncoder().encode(r))
        XCTAssertEqual(back, r)
    }
}
