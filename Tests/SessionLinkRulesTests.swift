import XCTest

/// `greenroom-rooms://session?id=` and who may share onward (workdrive-sharing.md W150, W155).
final class SessionLinkRulesTests: XCTestCase {
    func testTheIdInALink() {
        XCTAssertEqual(SessionLinkRules.sessionID(from: URL(string: "greenroom-rooms://session?id=123")!), "123")
        XCTAssertEqual(SessionLinkRules.sessionID(from: URL(string: "greenroom-rooms://SESSION?id=m42")!), "m42")
        XCTAssertNil(SessionLinkRules.sessionID(from: URL(string: "greenroom-rooms://session?id=../x")!))
        XCTAssertNil(SessionLinkRules.sessionID(from: URL(string: "greenroom-rooms://session")!))
        XCTAssertNil(SessionLinkRules.sessionID(from: URL(string: "greenroom-rooms://oauth/zoho?id=1")!))
        XCTAssertNil(SessionLinkRules.sessionID(from: URL(string: "greenroom://session?id=123")!), "the everyday app\u{2019}s address")
        XCTAssertNil(SessionLinkRules.sessionID(from: URL(string: "https://x.org/session?id=1")!))
    }

    func testWhatALinkDoes() {
        // Signed out (cold launch or not): keep the link and ask for the sign-in, whatever the library says.
        XCTAssertEqual(SessionLinkRules.step(signedIn: false, listLoaded: false, listProblem: nil, hasRow: false), .signIn)
        XCTAssertEqual(SessionLinkRules.step(signedIn: true, listLoaded: true, listProblem: nil, hasRow: true), .open)
        // The right account: the row is there even while the list is refreshing a second time.
        XCTAssertEqual(SessionLinkRules.step(signedIn: true, listLoaded: false, listProblem: nil, hasRow: true), .open)
        // Another account: the list answered and the session is not in it.
        XCTAssertEqual(SessionLinkRules.step(signedIn: true, listLoaded: true, listProblem: nil, hasRow: false), .notShared)
        // Offline is not a verdict.
        XCTAssertEqual(SessionLinkRules.step(signedIn: true, listLoaded: true, listProblem: "Couldn\u{2019}t reach Greenroom.", hasRow: false), .unreachable)
        XCTAssertEqual(SessionLinkRules.step(signedIn: true, listLoaded: false, listProblem: nil, hasRow: false), .unreachable)
    }

    func testTheBannerNamesTheAccount() {
        let n = SessionLinkRules.notice(for: .notShared, sessionID: "7", email: "ada@x.org")
        XCTAssertEqual(n?.title, "This session is not shared with ada@x.org")
        XCTAssertEqual(n?.button, .switchAccount)
        XCTAssertEqual(SessionLinkRules.notice(for: .notShared, sessionID: "7", email: "")?.title, "This session is not shared with this account")
        XCTAssertEqual(SessionLinkRules.notice(for: .signIn, sessionID: "7", email: "")?.button, .signIn)
        XCTAssertEqual(SessionLinkRules.notice(for: .unreachable, sessionID: "7", email: "a@x.org")?.button, .tryAgain)
        XCTAssertEqual(SessionLinkRules.step(signedIn: true, listLoaded: true, listProblem: nil, hasRow: true, needsWorkDrive: true), .connectWorkDrive, "Can edit without WorkDrive connects first")
        XCTAssertEqual(SessionLinkRules.step(signedIn: true, listLoaded: true, listProblem: nil, hasRow: false, needsWorkDrive: true), .notShared)
        XCTAssertEqual(SessionLinkRules.notice(for: .connectWorkDrive, sessionID: "7", email: "")?.button, .connectWorkDrive)
        XCTAssertNil(SessionLinkRules.notice(for: .open, sessionID: "7", email: "a@x.org"))
    }

    func testOnwardAddresses() {
        let r = SessionLinkRules.parseEmails("Bo@X.org, bo@x.org; nope  cy@x.org\nada@x.org", existing: ["Ada@x.org"])
        XCTAssertEqual(r.valid, ["bo@x.org", "cy@x.org"])
        XCTAssertEqual(r.invalid, ["nope"])
    }

    func testShareRoutePerRole() {
        var owner = CloudStatus(); owner.isOwner = true
        XCTAssertEqual(CloudRules.shareRoute(owner), .ownFolder)
        var editor = CloudStatus(); editor.isOwner = false; editor.sharedWithMe = true; editor.canEdit = true
        XCTAssertEqual(CloudRules.shareRoute(editor), .onward, "Can edit invites onward")
        var viewer = editor; viewer.canEdit = false
        XCTAssertEqual(CloudRules.shareRoute(viewer), .none, "Can view has no Share")
        let ctx = CloudContext(signedIn: true, connected: false)
        XCTAssertNotNil(CloudRules.state(.share, in: CloudRules.actions(for: editor, context: ctx)), "an editor's actions include Share, without WorkDrive")
        XCTAssertNil(CloudRules.state(.share, in: CloudRules.actions(for: viewer, context: ctx)))
        // The chooser: an editor gets Share but never Save to cloud; a viewer gets neither.
        let kinds = { (s: CloudStatus) in ShareOptionRules.choices(youtube: .available, cloud: s, busy: false, sharedWith: 0).map(\.kind) }
        XCTAssertEqual(kinds(editor), [.youtube, .share])
        XCTAssertEqual(kinds(viewer), [.youtube])
        XCTAssertEqual(kinds(owner), [.youtube, .cloud, .share])
    }

    func testTheMergeCarriesCanEdit() {
        let row = LibraryRowInfo(id: "7", title: "T", started: Date(), ownerName: "Ada", mine: false, hasPackage: true, canEdit: true, cloud: nil, sharedCount: 0)
        XCTAssertTrue(CloudMerge.status(row: row, uploading: nil, problem: nil, changedSinceUpload: false, localVersions: 0, published: false, shared: true).canEdit)
        var view = row; view.canEdit = false
        XCTAssertFalse(CloudMerge.status(row: view, uploading: nil, problem: nil, changedSinceUpload: false, localVersions: 0, published: false, shared: true).canEdit)
        // Offline: the received record's own flag.
        XCTAssertTrue(CloudMerge.status(row: nil, uploading: nil, problem: nil, changedSinceUpload: false, localVersions: 0, published: false, shared: true, sharedCanEdit: true).canEdit)
        XCTAssertFalse(CloudMerge.status(row: nil, uploading: nil, problem: nil, changedSinceUpload: false, localVersions: 0, published: false, shared: true).canEdit)
        let remote = CloudMerge.remote(rows: [row], matched: [], hidden: [], uploading: [:])
        XCTAssertEqual(CloudRules.shareRoute(remote[0].status), .onward)
    }
}
