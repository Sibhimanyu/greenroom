import XCTest

/// Where a session is kept, which filter shows it, which buttons it offers, and the merged versions list (CloudRules).
final class CloudRulesTests: XCTestCase {
    private let ready = CloudContext(signedIn: true, connected: true)

    private func status(onMac: Bool = true, inCloud: Bool = false, uploading: Double? = nil, owner: Bool = true,
                        sharedWith: Int = 0, sharedWithMe: Bool = false, changed: Bool = false) -> CloudStatus {
        var s = CloudStatus()
        s.onThisMac = onMac; s.inCloud = inCloud; s.uploading = uploading; s.isOwner = owner
        s.sharedWith = sharedWith; s.sharedWithMe = sharedWithMe; s.changedSinceUpload = changed
        return s
    }

    private func names(_ s: CloudStatus, _ c: CloudContext) -> [CloudAction] { CloudRules.actions(for: s, context: c).map(\.action) }

    // MARK: symbols and words

    func testSymbolsFollowWhereItIsKept() {
        XCTAssertEqual(status().symbol, "laptopcomputer")
        XCTAssertEqual(status(uploading: 0.4).symbol, "icloud.and.arrow.up")
        XCTAssertEqual(status(inCloud: true).symbol, "icloud")
        XCTAssertEqual(status(onMac: false, inCloud: true).symbol, "icloud.and.arrow.down")
        XCTAssertEqual(status(uploading: 0.42).label, "Uploading to the cloud 42%")
        XCTAssertEqual(status(inCloud: true).presence, .cloudAndMac)
        XCTAssertEqual(status(onMac: false, inCloud: true).presence, .cloudOnly)
    }

    func testSharedWords() {
        XCTAssertEqual(status(sharedWith: 1).sharedLabel, "Shared with 1 person")
        XCTAssertEqual(status(sharedWith: 3).sharedLabel, "Shared with 3 people")
        XCTAssertEqual(status(owner: false, sharedWithMe: true).sharedLabel, "Shared with you")
        XCTAssertEqual(status().sharedLabel, "")
        var s = CloudStatus(); s.versions = 2
        XCTAssertEqual(s.versionsLabel, "2 versions")
        s.versions = 1; XCTAssertEqual(s.versionsLabel, "1 version")
        s.versions = 0; XCTAssertNil(s.versionsLabel)
    }

    // MARK: filters

    func testPlacesFilter() {
        let local = status(), both = status(inCloud: true), cloudOnly = status(onMac: false, inCloud: true)
        let shared = status(onMac: false, inCloud: true, owner: false, sharedWithMe: true)
        let going = status(uploading: 0.1)
        XCTAssertTrue([local, both, cloudOnly, shared].allSatisfy { CloudPlace.all.matches($0) })
        XCTAssertEqual([local, both, cloudOnly, shared, going].map { CloudPlace.onThisMac.matches($0) }, [true, true, false, false, true])
        XCTAssertEqual([local, both, cloudOnly, shared, going].map { CloudPlace.inTheCloud.matches($0) }, [false, true, true, false, false], "an upload that is not finished is not In the cloud")
        XCTAssertEqual([local, both, cloudOnly, shared, going].map { CloudPlace.sharedWithMe.matches($0) }, [false, false, false, true, false])
    }

    func testEmptyHintsExplainSignInAndConnect() {
        XCTAssertTrue(CloudPlace.inTheCloud.emptyHint(signedIn: false, connected: false).contains("Sign in"))
        XCTAssertTrue(CloudPlace.inTheCloud.emptyHint(signedIn: true, connected: false).contains("Connect WorkDrive"))
        XCTAssertTrue(CloudPlace.inTheCloud.emptyHint(signedIn: true, connected: true).contains("Save to cloud"))
        XCTAssertTrue(CloudPlace.sharedWithMe.emptyHint(signedIn: false, connected: false).contains("Sign in"))
    }

    // MARK: actions

    func testLocalSessionOffersSaveAndShare() {
        XCTAssertEqual(names(status(), ready), [.saveToCloud, .share])
    }

    func testSaveToCloudExplainsWhyItIsOff() {
        let signedOut = CloudRules.actions(for: status(), context: CloudContext(signedIn: false, connected: false))
        XCTAssertEqual(CloudRules.state(.saveToCloud, in: signedOut)?.enabled, false)
        XCTAssertEqual(CloudRules.state(.saveToCloud, in: signedOut)?.reason, CloudRules.signInReason)
        let notConnected = CloudRules.actions(for: status(), context: CloudContext(signedIn: true, connected: false))
        XCTAssertEqual(CloudRules.state(.saveToCloud, in: notConnected)?.reason, CloudRules.connectReason)
        let busy = CloudRules.actions(for: status(), context: CloudContext(signedIn: true, connected: true, busy: true))
        XCTAssertEqual(CloudRules.state(.saveToCloud, in: busy)?.reason, CloudRules.busyReason)
        let notSetUp = CloudRules.actions(for: status(), context: CloudContext(signedIn: true, connected: false, notSetUp: true))
        XCTAssertEqual(CloudRules.state(.saveToCloud, in: notSetUp)?.reason, CloudRules.notSetUpReason)
        XCTAssertEqual(CloudRules.state(.saveToCloud, in: CloudRules.actions(for: status(), context: ready))?.enabled, true)
    }

    func testCloudCopyOnThisMacOffersRemoveAndDelete() {
        XCTAssertEqual(names(status(inCloud: true), ready), [.share, .removeFromMac, .deleteEverywhere])
    }

    func testRemoveFromMacWaitsForUnsentChanges() {
        let list = CloudRules.actions(for: status(inCloud: true, changed: true), context: ready)
        XCTAssertEqual(names(status(inCloud: true, changed: true), ready), [.updateCloud, .share, .removeFromMac, .deleteEverywhere])
        XCTAssertEqual(CloudRules.state(.removeFromMac, in: list)?.enabled, false)
        XCTAssertEqual(CloudRules.state(.removeFromMac, in: list)?.reason, CloudRules.changedReason)
    }

    func testNoRemoveFromMacWhileUploading() {
        let n = names(status(uploading: 0.5), ready)
        XCTAssertFalse(n.contains(.removeFromMac))
        XCTAssertFalse(n.contains(.saveToCloud))
        XCTAssertTrue(n.contains(.deleteEverywhere))
    }

    func testCloudOnlyOffersDownloadAndDelete() {
        XCTAssertEqual(names(status(onMac: false, inCloud: true), ready), [.download, .deleteEverywhere])
    }

    func testSharedWithMeIsNeverDeletedEverywhere() {
        let s = status(onMac: false, inCloud: true, owner: false, sharedWithMe: true)
        XCTAssertEqual(names(s, ready), [.download])
        let onMac = status(onMac: true, inCloud: true, owner: false, sharedWithMe: true)
        XCTAssertEqual(names(onMac, ready), [.removeFromMac])
    }

    func testSignedOutCannotDownload() {
        let list = CloudRules.actions(for: status(onMac: false, inCloud: true), context: CloudContext(signedIn: false, connected: false))
        XCTAssertEqual(CloudRules.state(.download, in: list)?.reason, CloudRules.signInReason)
    }

    func testDeleteEverywhereWords() {
        XCTAssertEqual(CloudRules.deleteEverywhereTitle("T"), "Delete “T” from the cloud?")
        XCTAssertEqual(CloudAction.deleteEverywhere.rawValue, "Delete from cloud")
        XCTAssertEqual(CloudRules.deleteEverywhereMessage(onThisMac: true, sharedWith: 0), LibrarySyncRules.deleteMessage)
        XCTAssertEqual(CloudRules.deleteEverywhereMessage(onThisMac: false, sharedWith: 0), LibrarySyncRules.deleteMessage)
        XCTAssertTrue(CloudRules.deleteEverywhereMessage(onThisMac: true, sharedWith: 2).contains("2 people lose access"))
        XCTAssertTrue(CloudRules.deleteEverywhereMessage(onThisMac: true, sharedWith: 1).contains("1 person loses access"))
    }

    func testNoRecordingHasNothingToUploadOrShare() {
        func menu(_ s: CloudStatus, _ recorded: Bool) -> [CloudAction] { CloudRules.menuActions(for: s, context: ready, hasRecording: recorded).map(\.action) }
        XCTAssertEqual(menu(status(), true), [.saveToCloud, .share])
        XCTAssertEqual(menu(status(), false), [])
        var listed = status(); listed.inLibrary = true
        XCTAssertEqual(menu(listed, false), [.deleteEverywhere], "it can still be taken off the web")
        var editor = status(owner: false, sharedWithMe: true); editor.canEdit = true
        XCTAssertTrue(menu(editor, false).contains(.share), "someone else's session is invited onward, nothing is uploaded")
    }

    func testShowOnTheWebIsOnlyForASessionWithNoRecording() {
        func offers(signedIn: Bool = true, loaded: Bool = true, recorded: Bool = false, listed: Bool = false) -> Bool {
            CloudRules.offersShowOnWeb(signedIn: signedIn, listLoaded: loaded, hasRecording: recorded, inAccount: listed)
        }
        XCTAssertTrue(offers())
        XCTAssertFalse(offers(recorded: true), "Save to cloud lists it too")
        XCTAssertFalse(offers(listed: true)); XCTAssertFalse(offers(signedIn: false)); XCTAssertFalse(offers(loaded: false))
    }

    // MARK: settings

    func testAutoSaveRules() {
        XCTAssertTrue(CloudRules.shouldAutoSave(setting: true, context: ready, alreadyInCloud: false, isOwnSession: true))
        XCTAssertFalse(CloudRules.shouldAutoSave(setting: false, context: ready, alreadyInCloud: false, isOwnSession: true))
        XCTAssertFalse(CloudRules.shouldAutoSave(setting: true, context: ready, alreadyInCloud: true, isOwnSession: true))
        XCTAssertFalse(CloudRules.shouldAutoSave(setting: true, context: ready, alreadyInCloud: false, isOwnSession: false))
        XCTAssertFalse(CloudRules.shouldAutoSave(setting: true, context: CloudContext(signedIn: true, connected: false), alreadyInCloud: false, isOwnSession: true))
        XCTAssertFalse(CloudRules.shouldAutoSave(setting: true, context: CloudContext(signedIn: false, connected: false), alreadyInCloud: false, isOwnSession: true))
    }

    func testVersionsGoUpOnlyForCloudSessions() {
        XCTAssertTrue(CloudRules.shouldSendVersion(inCloud: true, uploading: false))
        XCTAssertTrue(CloudRules.shouldSendVersion(inCloud: false, uploading: true))
        XCTAssertFalse(CloudRules.shouldSendVersion(inCloud: false, uploading: false))
    }

    // MARK: versions

    private let id1 = "20261218T101500Z-a1b2c3d4"
    private let id2 = "20261218T113000Z-0000beef"
    private func at(_ h: Int, _ m: Int) -> Date { Date(timeIntervalSince1970: 1_797_000_000 + Double(h * 3600 + m * 60)) }

    func testVersionsTheServiceDoesNotListAreSentOldestFirst() {
        let a = "20261218T090000Z-aaaaaaaa", b = "20261218T100000Z-bbbbbbbb", c = "20261218T110000Z-cccccccc", d = "20261218T120000Z-dddddddd"
        let files = ["\(d).version.json", "\(b).version.json", "\(a).version.json", "\(c).version.json", "\(c).deleted", "notes.txt", "bad.version.json"]
        XCTAssertEqual(VersionRows.unsent(files: files, cloudNames: ["20261218T100500Z-Meera-\(b).version.json"]), ["\(a).version.json", "\(d).version.json"])
        XCTAssertEqual(VersionRows.unsent(files: files, cloudNames: [a, b, d]), [])
    }

    func testFindsTheLocalIDInsideTheServicesName() {
        XCTAssertEqual(VersionRows.localID(inCloudName: "20261218T101530Z-Meera-\(id1).version.json"), id1)
        XCTAssertNil(VersionRows.localID(inCloudName: "notes.txt"))
    }

    func testMergeCountsEachVersionOnceAndMarksLatestAndOpen() {
        let local = [LocalVersionInfo(id: id1, author: "Meera", created: at(1, 0), name: "First cut"),
                     LocalVersionInfo(id: id2, author: "Meera", created: at(3, 0), name: nil)]
        let cloud = [CloudVersionInfo(id: "7", name: "20261218T101530Z-Meera-\(id1).version.json", by: "Meera", at: at(1, 0)),
                     CloudVersionInfo(id: "9", name: "20261218T130000Z-Ravi-20261218T125900Z-ffffffff.version.json", by: "Ravi", at: at(5, 0))]
        let rows = VersionRows.merge(local: local, cloud: cloud, openID: id1)
        XCTAssertEqual(rows.count, 3)
        XCTAssertEqual(rows.map(\.place), [.cloud, .thisMac, .both])
        XCTAssertEqual(rows.map(\.isLatest), [true, false, false])
        XCTAssertEqual(rows.map(\.isOpen), [false, false, true])
        XCTAssertTrue(rows[0].needsFetch)
        XCTAssertEqual(rows[2].cloudID, "7")
        XCTAssertEqual(rows[2].name, "First cut")
    }

    func testMergeOfNothingIsEmpty() {
        XCTAssertTrue(VersionRows.merge(local: [], cloud: [], openID: nil).isEmpty)
    }

    // MARK: library against this Mac

    private func row(_ id: String, mine: Bool = true, key: String? = nil, ready: Bool = true, shared: Int = 0, versions: Int = 0) -> LibraryRowInfo {
        LibraryRowInfo(id: id, title: "T\(id)", started: at(0, 0), ownerName: "Me", mine: mine, hasPackage: ready, canEdit: mine,
                       cloud: key.map { CloudInfo(key: $0, folderID: "f", ready: ready, size: 10, lengthSeconds: 60, updated: nil, versions: versions) },
                       sharedCount: shared)
    }

    func testRowForFolderPrefersTheRecordThenTheKey() {
        let rows = [row("1", key: "Class-1"), row("2", key: "Other")]
        XCTAssertEqual(CloudMerge.row(forFolder: "Class 1", recordSessionID: "2", receivedSessionID: nil, in: rows)?.id, "2")
        XCTAssertEqual(CloudMerge.row(forFolder: "Class 1", recordSessionID: nil, receivedSessionID: nil, in: rows)?.id, "1")
        XCTAssertNil(CloudMerge.row(forFolder: "Nope", recordSessionID: nil, receivedSessionID: nil, in: rows))
        XCTAssertEqual(CloudMerge.row(forFolder: "x", recordSessionID: nil, receivedSessionID: "1", in: rows)?.id, "1")
    }

    func testStatusFromARow() {
        let s = CloudMerge.status(row: row("1", key: "k", shared: 2, versions: 3), uploading: nil, problem: nil, changedSinceUpload: false,
                                  localVersions: 1, published: true, shared: false)
        XCTAssertTrue(s.inCloud); XCTAssertEqual(s.sharedWith, 2); XCTAssertEqual(s.versions, 3); XCTAssertTrue(s.isOwner)
        let local = CloudMerge.status(row: nil, uploading: 0.3, problem: nil, changedSinceUpload: false, localVersions: 2, published: false, shared: false)
        XCTAssertFalse(local.inCloud); XCTAssertEqual(local.presence, .uploading); XCTAssertEqual(local.versions, 2)
        let received = CloudMerge.status(row: row("5", mine: false), uploading: nil, problem: nil, changedSinceUpload: false, localVersions: 0, published: false, shared: true)
        XCTAssertTrue(received.sharedWithMe); XCTAssertFalse(received.isOwner)
    }

    func testARecordOfAFinishedUploadStandsInWhenTheLibraryIsOffline() {
        let s = CloudMerge.status(row: nil, uploading: nil, problem: nil, changedSinceUpload: false, localVersions: 0, published: true, shared: false)
        XCTAssertTrue(s.inCloud)
    }

    func testALibraryThatAnsweredWithoutTheRowWinsOverTheLocalRecord() {
        // Deleted everywhere on the web: the row is gone, so "In the cloud" must go with it (one-truth M9).
        let gone = CloudMerge.status(row: nil, uploading: nil, problem: nil, changedSinceUpload: false, localVersions: 0, published: true, shared: false, libraryAnswered: true)
        XCTAssertFalse(gone.inCloud)
        let waiting = CloudMerge.status(row: nil, uploading: nil, problem: nil, changedSinceUpload: false, localVersions: 0, published: true, shared: false, libraryAnswered: false)
        XCTAssertTrue(waiting.inCloud)
    }

    func testRemoteSessionsAreTheRowsNoFolderStandsFor() {
        let rows = [row("1", key: "A"), row("2", key: "B"), row("3", mine: false), row("4", mine: true, key: nil), row("5", key: "C", ready: false)]
        let out = CloudMerge.remote(rows: rows, matched: ["1"], hidden: [], uploading: [:])
        XCTAssertEqual(out.map(\.id), ["cloud:2", "shared:3", "cloud:4"])
        // My session with no package at all (started and ended without recording) is listed, as the web lists it.
        XCTAssertTrue(out[2].status.noRecording); XCTAssertFalse(out[2].status.inCloud)
        XCTAssertFalse(CloudPlace.inTheCloud.matches(out[2].status)); XCTAssertTrue(CloudPlace.all.matches(out[2].status))
        XCTAssertTrue(out.allSatisfy { !$0.status.onThisMac })
        XCTAssertTrue(RemoteSession.isRemote("cloud:2"))
        XCTAssertFalse(RemoteSession.isRemote("/Users/x/Greenroom/Class"))
        let hidden = CloudMerge.remote(rows: rows, matched: [], hidden: ["3"], uploading: [:])
        XCTAssertEqual(hidden.map(\.rowID), ["1", "2", "4"])
        let going = CloudMerge.remote(rows: rows, matched: [], hidden: [], uploading: ["5": 0.2])
        XCTAssertTrue(going.contains { $0.rowID == "5" && $0.status.presence == .uploading })
    }
}
