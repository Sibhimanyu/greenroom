import XCTest

/// The Share modal, one-click Save to cloud and the chooser cards (ShareModalRules.swift).
final class ShareModalRulesTests: XCTestCase {
    func testReadiness() {
        XCTAssertEqual(ShareModalRules.readiness(signedIn: false, connection: .connected), .signedOut)
        XCTAssertEqual(ShareModalRules.readiness(signedIn: true, connection: .unknown), .checking)
        XCTAssertEqual(ShareModalRules.readiness(signedIn: true, connection: .notConnected), .needsWorkDrive)
        XCTAssertEqual(ShareModalRules.readiness(signedIn: true, connection: .connecting), .connecting)
        XCTAssertEqual(ShareModalRules.readiness(signedIn: true, connection: .notSetUp), .notSetUp)
        XCTAssertEqual(ShareModalRules.readiness(signedIn: true, connection: .connected), .ready)
    }

    func testCloudStartUploadsOnlyWhenReadyAndOtherwiseAsks() {
        XCTAssertEqual(ShareModalRules.cloudStart(.ready), .upload)
        XCTAssertEqual(ShareModalRules.cloudStart(.signedOut), .askToSignIn)
        XCTAssertEqual(ShareModalRules.cloudStart(.needsWorkDrive), .askToConnect)
        XCTAssertEqual(ShareModalRules.cloudStart(.notSetUp), .notSetUp)
    }

    func testEnterAddsValidKeepsInvalidAndRefusesSelfAndRepeats() {
        let r = ShareModalRules.enter("a@x.com, bad, me@x.com, A@X.com", existing: ["a@x.com"], ownEmail: "me@x.com")
        XCTAssertTrue(r.added.isEmpty)
        XCTAssertEqual(r.leftover, "bad")
        XCTAssertNotNil(r.message)
        let ok = ShareModalRules.enter("kim@x.com meera@y.org", existing: [], ownEmail: nil)
        XCTAssertEqual(ok.added, ["kim@x.com", "meera@y.org"])
        XCTAssertEqual(ok.leftover, "")
        XCTAssertNil(ok.message)
    }

    func testRowsListHostThenExistingThenDraftWithoutRepeats() {
        let rows = ShareModalRules.rows(host: "me@x.com", existing: [("a@x.com", .editor)], draft: [("A@x.com", .viewer), ("b@x.com", .viewer)])
        XCTAssertEqual(rows.map(\.email), ["me@x.com", "a@x.com", "b@x.com"])
        XCTAssertTrue(rows[0].isHost); XCTAssertTrue(rows[2].isPending)
        XCTAssertEqual(ShareModalRules.subline(rows[1]), "Has access")
    }

    func testInitials() {
        XCTAssertEqual(ShareModalRules.initials("meera.iyer@x.com"), "MI")
        XCTAssertEqual(ShareModalRules.initials("ravi@x.com"), "RA")
    }

    func testShareReasons() {
        func r(_ rd: ShareReadiness, pending: Int = 1, typed: String = "", other: Bool = false, own: Bool = false) -> String? {
            ShareModalRules.shareReason(readiness: rd, pending: pending, typed: typed, anotherJob: other, ownJobRunning: own)
        }
        XCTAssertNil(r(.ready))
        XCTAssertNil(r(.signedOut), "the button signs in"); XCTAssertNil(r(.needsWorkDrive), "the button connects")
        XCTAssertNotNil(r(.notSetUp)); XCTAssertNotNil(r(.checking))
        XCTAssertEqual(r(.signedOut, pending: 0), "Add at least one email address.")
        XCTAssertEqual(r(.ready, pending: 0), "Add at least one email address.")
        XCTAssertNil(r(.ready, pending: 0, typed: "kim@x.com"))
        XCTAssertTrue(r(.ready, pending: 0, typed: "kim")!.contains("not an email"))
        XCTAssertEqual(r(.ready, other: true), CloudRules.busyReason)
        XCTAssertNotNil(r(.ready, own: true))
    }

    func testWords() {
        XCTAssertEqual(ShareModalRules.shareTitle(pending: 0), "Share")
        XCTAssertEqual(ShareModalRules.shareTitle(pending: 1), "Share with 1 person")
        XCTAssertEqual(ShareModalRules.shareTitle(pending: 3), "Share with 3 people")
        XCTAssertEqual(ShareModalRules.lengthWords(48 * 60), "48 min")
        XCTAssertEqual(ShareModalRules.lengthWords(65 * 60), "1 h 5 min")
        XCTAssertNil(ShareModalRules.lengthWords(nil))
        XCTAssertEqual(ShareModalRules.uploadLine(fraction: 0.32, done: 0, total: 0, paused: false), "Getting ready\u{2026}")
        XCTAssertTrue(ShareModalRules.uploadLine(fraction: 0.32, done: 1, total: 3, paused: true).hasPrefix("Paused"))
        XCTAssertEqual(ShareModalRules.pageLink(origin: "https://h", sessionID: "12"), "https://h/app/session/?id=12")
        XCTAssertNil(ShareModalRules.pageLink(origin: "https://h", sessionID: nil))
        XCTAssertFalse(ShareModalRules.storedLine.lowercased().contains("leaves"))
    }

    func testPhase() {
        XCTAssertEqual(ShareModalRules.phase(uploading: nil, published: true, people: 2, problem: nil), .shared(people: 2))
        XCTAssertEqual(ShareModalRules.phase(uploading: nil, published: false, people: 0, problem: nil), .form)
        XCTAssertEqual(ShareModalRules.phase(uploading: nil, published: false, people: 0, problem: "No"), .failed("No"))
        if case .uploading = ShareModalRules.phase(uploading: (0.5, 1, 2, false), published: true, people: 1, problem: nil) {} else { XCTFail() }
    }

    func testChooserChoices() {
        var s = CloudStatus()
        var c = ShareOptionRules.choices(youtube: .available, cloud: s, busy: false, sharedWith: 0)
        XCTAssertEqual(c.map(\.kind), [.youtube, .cloud, .share])
        XCTAssertTrue(c.allSatisfy { $0.state == .available })
        s.uploading = 0.4
        c = ShareOptionRules.choices(youtube: .available, cloud: s, busy: false, sharedWith: 0)
        XCTAssertEqual(c[1].state, .busy("Saving to your cloud 40%", fraction: 0.4))
        s = CloudStatus(); s.inCloud = true
        c = ShareOptionRules.choices(youtube: .noVideo, cloud: s, busy: false, sharedWith: 2)
        XCTAssertEqual(c[0].state, .unavailable("This session has no recording."))
        XCTAssertEqual(c[1].state, .unavailable(ShareModalRules.noRecordingLine))   // nothing recorded: no cloud copy, even if a stale one is listed
        XCTAssertEqual(c[2].state, .unavailable(ShareModalRules.noRecordingLine))
        c = ShareOptionRules.choices(youtube: .available, cloud: CloudStatus(), busy: true, sharedWith: 0)
        XCTAssertEqual(c[1].state, .unavailable(CloudRules.busyReason))
        for ch in c { XCTAssertFalse((ch.title + ch.blurb).lowercased().contains("leaves")) }
    }

    func testConfirmations() {
        let s = ShareConfirmRules.stopSharing(title: "Maths")
        XCTAssertEqual(s.choices.map(\.id), ["keep", "delete"])
        XCTAssertEqual(s.choices.map(\.destructive), [false, true])
        XCTAssertTrue(ShareConfirmRules.deleteEverywhere(title: "T", onThisMac: true, sharedWith: 2).message.contains("2 people"))
    }

    func testPerPersonRoleFallsBackToTheRecordsRole() {
        var r = ShareRecord(folderPath: "/s", title: "T", recipients: ["a@x.com", "b@x.com"], role: .viewer, note: "", options: ShareOptions())
        r.personRoles = ["b@x.com": .editor]
        XCTAssertEqual(ShareStatusRules.role(for: "a@x.com", in: r), .viewer)
        XCTAssertEqual(ShareStatusRules.role(for: "B@x.com", in: r), .editor)
    }
}
