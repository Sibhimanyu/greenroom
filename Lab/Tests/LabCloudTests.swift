//
//  LabCloudTests.swift
//
//  Sign-in, upload and sharing (docs/specs/lab-web.md LW2, LW3, LW6): the rules, and whole uploads against a service and a
//  WorkDrive in memory.
//
import XCTest

@MainActor
final class LabCloudTests: XCTestCase {
    private var root: URL!
    private var session: URL!
    private var service: LabFakeService!
    private var drive: LabFakeDrive!
    private var tokens: LabMemoryTokens!
    private var defaults: UserDefaults!
    private var wake: LabFakeWake!
    private var suite = ""
    private var opened: [URL] = []

    override func setUp() async throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("lab-cloud-" + UUID().uuidString)
        session = root.appendingPathComponent("Session 2026-12-31 10-00")
        service = LabFakeService()
        drive = LabFakeDrive()
        wake = LabFakeWake()
        tokens = LabMemoryTokens(String(repeating: "c", count: 64))
        suite = "lab-cloud-tests"
        UserDefaults().removePersistentDomain(forName: suite)
        defaults = UserDefaults(suiteName: suite)
        opened = []
        try write("session.json", "{}")
        try write("notes.jsonl", "{}")
        try write("Take 1 events.json", "[]")
        try write("Take layers/screen.mp4", "screen-bytes")
    }

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: root)
    }

    private func write(_ path: String, _ text: String) throws {
        let url = session.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
    }

    private func makeCloud(webCopies: LabWebCopying = LabFakeWebCopies()) -> LabCloud {
        let account = LabAccountStore(origin: LabService.developmentOrigin, labOrigin: labTestOrigin, transport: service, tokens: tokens, defaults: defaults,
                                      openURL: { [unowned self] in opened.append($0) }, copy: { _ in }, deviceName: "Test",
                                      sleep: { _ in await Task.yield() })
        let carrier = CarrierClient(service: account.client)
        let connections = LabConnectionsStore(account: account, carrier: carrier, openURL: { [unowned self] in opened.append($0) },
                                              defaults: defaults, sleep: { _ in try? await Task.sleep(nanoseconds: 5_000_000) })
        let uploads = LabUploadStore(account: account, carrier: carrier, drive: drive, webCopies: webCopies,
                                     directory: root.appendingPathComponent("Sharing"), wake: wake, sleep: { _ in })
        return LabCloud(account: account, connections: connections, uploads: uploads, labOrigin: labTestOrigin,
                        open: { [unowned self] in opened.append($0) })
    }

    /// Signed in and known, as after launch.
    private func signedIn(_ cloud: LabCloud) async throws {
        cloud.uploads.accountChanged()
        await cloud.account.refresh()
        await cloud.connections.refresh()
        try await until { cloud.account.userID != nil && cloud.connections.workdrive != nil }
    }

    private func until(_ what: String = "", file: StaticString = #filePath, line: UInt = #line, _ done: @MainActor () -> Bool) async throws {
        for _ in 0..<2000 {
            if done() { return }
            try await Task.sleep(nanoseconds: 3_000_000)
        }
        XCTFail("Timed out " + what, file: file, line: line)
        throw CancellationError()
    }

    private var path: String { session.path }
    private func press(_ cloud: LabCloud) { cloud.uploads.press(folder: session, title: "Checkout test") }
    private func untilUploaded(_ cloud: LabCloud) async throws {
        try await until("for the upload: \(cloud.uploads.state(path))") { cloud.uploads.state(path) == .uploaded(changed: false) }
    }

    // MARK: What goes

    func testIncludeRules() {
        for path in ["session.json", "notes.jsonl", "Take 1 events.json", "Take 1 pointer.json", "Take 1 transcript.json",
                     "Take layers/Mac/screen.mp4", "voices/mic.m4a", "web/Take 1 - Mac.mp4", "web/cameras/Take 1 - Mac.mp4",
                     "lab-web.json", "thumbnail.jpg", "heatmap.png"] {
            XCTAssertEqual(ShareIncludeRules.decide(path), .include, path)
        }
        for path in ["Take 1 events.jsonl", "Take layers/pointer.jsonl", ".DS_Store", "web/.hidden.mp4", "greenroom-share.json",
                     "Clip 1.mp4", "take-in-progress.json", "pending-clips.json", "web/Take 1.mp4.partial", "web/a.part",
                     "a.tmp", "Take layers/screen.mp4.sb-1234-abcd"] {
            XCTAssertNotEqual(ShareIncludeRules.decide(path), .include, path)
        }
    }

    func testWebCopiesAreNotAChangeButNewNotesAre() throws {
        let uploaded = ShareScanner.scan(folder: session).files
        try write("web/Take 1 - Mac.mp4", "made later")
        try write("lab-web.json", "{}")
        try write("thumbnail.jpg", "x")
        XCTAssertFalse(ShareScanner.changed(folder: session, since: uploaded))
        try write("notes.jsonl", "{\"a\":1}")
        XCTAssertTrue(ShareScanner.changed(folder: session, since: uploaded))
    }

    func testMainVideoIsTheBiggestScreenInWeb() {
        let files = [ShareFile(path: "web/a.mp4", size: 5, hash: ""), ShareFile(path: "web/b.mp4", size: 9, hash: ""),
                     ShareFile(path: "web/cameras/c.mp4", size: 100, hash: ""), ShareFile(path: "Take layers/screen.mp4", size: 100, hash: "")]
        XCTAssertEqual(CloudCommitRules.mainVideo(in: files)?.path, "web/b.mp4")
    }

    // MARK: A whole upload

    func testUploadGoesToLabsFolderAndCommitsOnLabRoutes() async throws {
        let cloud = makeCloud()
        try await signedIn(cloud)
        press(cloud)
        try await untilUploaded(cloud)

        let folder = "Greenroom Lab/Session 2026-12-31 10-00/"
        XCTAssertEqual(drive.paths, ["Take 1 events.json", "Take layers/screen.mp4", "greenroom-share.json", "lab-web.json", "notes.jsonl",
                                     "session.json", "thumbnail.jpg", "web/Take 1 - Mac.mp4", "web/cameras/Take 1 - Mac.mp4"].map { folder + $0 }.sorted())
        XCTAssertEqual(drive.uploaded.last, "greenroom-share.json", "the manifest goes last")
        let routes = service.calls.map(\.path).filter { $0.hasPrefix("/api/lab/") }
        XCTAssertEqual(routes.first, "/api/lab/packages")
        XCTAssertEqual(routes.last { !$0.hasSuffix("progress") && $0 != "/api/lab/packages" }, "/api/lab/sessions/s1/package/commit")
        XCTAssertFalse(service.calls.contains { $0.path.hasPrefix("/api/library/") })
        let commit = try XCTUnwrap(service.calls("/api/lab/sessions/s1/package/commit").first).body
        let files = try XCTUnwrap(commit["files"] as? [[String: Any]])
        XCTAssertEqual(files.map { $0["path"] as? String }, ["greenroom-share.json", "web/Take 1 - Mac.mp4", "thumbnail.jpg"])
        XCTAssertEqual(files.map { $0["poster"] as? Bool ?? false }, [false, false, true])
        XCTAssertEqual((commit["lengthSeconds"] as? NSNumber)?.intValue, 12)
        XCTAssertEqual(cloud.uploads.record(path)?.title, "Checkout test")
        XCTAssertTrue(cloud.uploads.hasCopy(path))
        // The service is told which protocol and which Lab this is, or it turns a 0.x app away.
        XCTAssertEqual(service.calls.first?.headers["X-Greenroom-Lab"], LabService.appVersion)
        XCTAssertFalse(service.calls.contains { $0.headers["X-Greenroom-Version"] != nil })
    }

    func testUploadAgainSendsOnlyWhatChanged() async throws {
        let cloud = makeCloud()
        try await signedIn(cloud)
        press(cloud)
        try await untilUploaded(cloud)
        let before = drive.uploaded.count
        try write("notes.jsonl", "{\"later\":true}")
        await cloud.uploads.checkChanged(path)
        XCTAssertEqual(cloud.uploads.state(path), .uploaded(changed: true))
        press(cloud)
        try await untilUploaded(cloud)
        XCTAssertEqual(Array(drive.uploaded.dropFirst(before)), ["notes.jsonl", "greenroom-share.json"])
    }

    func testResumesAfterQuitWithoutSendingDoneFilesAgain() async throws {
        drive.hold = "screen.mp4"
        let first = makeCloud()
        try await signedIn(first)
        press(first)
        try await until("to reach the big file") { drive.holding }
        let done = drive.uploaded
        XCTAssertFalse(done.isEmpty)
        first.uploads.setRecording(true)        // stops the task, as quitting does: nothing is told to the service
        try await until { first.uploads.active == nil }
        XCTAssertTrue(service.calls("/api/lab/sessions/s1/package/cancel").isEmpty)

        drive.hold = nil
        let second = makeCloud()                // the next launch: same records, nothing pressed
        try await signedIn(second)
        try await untilUploaded(second)
        for name in done { XCTAssertEqual(drive.uploaded.filter { $0 == name }.count, name == "Take 1 - Mac.mp4" ? 2 : 1, name) }
    }

    func testNothingUploadsDuringARecording() async throws {
        let cloud = makeCloud()
        try await signedIn(cloud)
        cloud.uploads.setRecording(true)
        press(cloud)
        XCTAssertEqual(cloud.uploads.state(path), .waitingRecording)
        try await Task.sleep(nanoseconds: 30_000_000)
        XCTAssertTrue(drive.uploaded.isEmpty)
        cloud.uploads.setRecording(false)
        try await untilUploaded(cloud)
    }

    func testPauseStaysPausedAcrossLaunchesAndResumes() async throws {
        drive.hold = "screen.mp4"
        let cloud = makeCloud()
        try await signedIn(cloud)
        press(cloud)
        try await until { drive.holding }
        cloud.uploads.pause(path)
        try await until { cloud.uploads.active == nil }
        XCTAssertEqual(cloud.uploads.state(path), .paused)
        drive.hold = nil
        let next = makeCloud()
        try await signedIn(next)
        try await Task.sleep(nanoseconds: 30_000_000)
        XCTAssertEqual(next.uploads.state(path), .paused)
        next.uploads.resume(path)
        try await untilUploaded(next)
    }

    func testCancelOfAFirstUploadTellsTheServiceAndForgets() async throws {
        drive.hold = "screen.mp4"
        let cloud = makeCloud()
        try await signedIn(cloud)
        press(cloud)
        try await until { drive.holding }
        cloud.uploads.cancel(path)
        try await until { cloud.uploads.active == nil && cloud.uploads.record(path) == nil }
        XCTAssertEqual(service.calls("/api/lab/sessions/s1/package/cancel").count, 1)
        XCTAssertEqual(cloud.uploads.state(path), .none)
    }

    func testSignOutMidUploadKeepsItForItsAccount() async throws {
        drive.hold = "screen.mp4"
        let cloud = makeCloud()
        try await signedIn(cloud)
        press(cloud)
        try await until { drive.holding }
        cloud.account.signOut()
        try await until { cloud.uploads.active == nil }
        XCTAssertNil(tokens.read())
        XCTAssertEqual(cloud.uploads.state(path), .waitingAccount(email: "me@example.com"))
        XCTAssertFalse(cloud.uploads.hasCopy(path))
        XCTAssertTrue(service.calls("/api/lab/sessions/s1/package/cancel").isEmpty)
        drive.hold = nil

        service.user = "somebody-else"
        cloud.account.signIn()
        try await until { cloud.account.userID == "somebody-else" }
        try await Task.sleep(nanoseconds: 30_000_000)
        XCTAssertEqual(cloud.uploads.state(path), .none, "another account does not see or carry on the upload")
        XCTAssertFalse(drive.uploaded.contains("screen.mp4"))

        cloud.account.signOut()
        service.user = "u1"
        cloud.account.signIn()
        try await untilUploaded(cloud)
    }

    func testA401SignsOutAndTheUploadWaits() async throws {
        service.refuse["/api/lab/sessions/s1/package/begin"] = (401, "{}")
        let cloud = makeCloud()
        try await signedIn(cloud)
        press(cloud)
        try await until { !cloud.account.signedIn && cloud.uploads.active == nil }
        XCTAssertNil(tokens.read())
        XCTAssertEqual(cloud.account.problem, "You were signed out. Sign in again.")
        XCTAssertEqual(cloud.uploads.state(path), .waitingAccount(email: "me@example.com"))
        XCTAssertNil(cloud.uploads.record(path)?.lastProblem)
        service.refuse = [:]
        cloud.account.signIn()
        try await untilUploaded(cloud)
    }

    func testWorkDriveNotConnectedSaysSoAndGoesOnOnceConnected() async throws {
        service.connected = false
        drive.failure = .notConnected
        let cloud = makeCloud()
        try await signedIn(cloud)
        XCTAssertEqual(cloud.uploadStep, .connect)
        press(cloud)
        try await until { cloud.uploads.active == nil && cloud.uploads.record(path)?.lastProblem != nil }
        XCTAssertEqual(cloud.uploads.state(path), .failed(message: "Connect WorkDrive first.", needsConnect: true))
        XCTAssertEqual(LabCloudRules.actions(cloud.uploads.state(path), hasCopy: false, recording: false, hasTakes: true).first?.action, .connect)

        drive.failure = nil
        cloud.connections.connect()
        try await until { opened.contains { $0.host == "accounts.zoho.in" } }
        service.connected = true
        try await untilUploaded(cloud)
        XCTAssertFalse(cloud.connections.connecting)
    }

    func testACopyRemovedOnTheWebIsForgotten() async throws {
        let cloud = makeCloud()
        try await signedIn(cloud)
        press(cloud)
        try await untilUploaded(cloud)
        service.refuse["/api/lab/packages"] = (500, "{}")
        await cloud.uploads.reconcile()
        XCTAssertTrue(cloud.uploads.hasCopy(path), "no answer changes nothing")
        service.refuse = [:]
        service.mine = []
        await cloud.uploads.reconcile()
        XCTAssertEqual(cloud.uploads.state(path), .none)
    }

    // MARK: Sign in

    func testSignInByTheDeviceLink() async throws {
        tokens.remove()
        let cloud = makeCloud()
        cloud.account.signIn()
        try await until { cloud.account.userID == "u1" }
        XCTAssertEqual(tokens.read(), service.token)
        XCTAssertEqual(cloud.account.profile?.initials, "AR")
        XCTAssertEqual(opened.first?.path, "/app/link")
        XCTAssertEqual(opened.first?.host, "lab.example.test", "sign-in is at Lab's own server")
        XCTAssertEqual(service.calls("/api/account/link").first?.host, "lab.example.test")
        XCTAssertNil(cloud.account.linking)
        XCTAssertNil(service.calls("/api/account/link").first?.headers["Authorization"])
    }

    func testWhileLabHasNoAddressSignInStaysWithGreenroom() {
        let account = LabService.developmentOrigin, none = LabService.placeholderLabOrigin
        for path in ["/api/account/link", "/api/account/me", "/api/account/devices/current/revoke", "/api/account/connections", "/api/workdrive/status"] {
            XCTAssertEqual(LabService.origin(for: path, account: account, lab: none), account, path)
        }
        XCTAssertNil(LabService.origin(for: "/api/labs/mac", account: account, lab: none))
        XCTAssertEqual(LabService.origin(for: "/api/account/me", account: account, lab: labTestOrigin), labTestOrigin)
        XCTAssertEqual(LabService.origin(for: "/api/account/connections", account: account, lab: labTestOrigin), account)
        XCTAssertEqual(LabService.origin(for: "/api/account/link/abc", account: account, lab: labTestOrigin), labTestOrigin)
        XCTAssertNil(LabService.origin(for: "/api/account/other", account: account, lab: labTestOrigin), "not a route either server is asked for")
        XCTAssertEqual(LabService.origin(for: "/api/workdrive/connect", account: account, lab: labTestOrigin), account)
    }

    /// The token and the profile are kept under Greenroom's origin, so moving sign-in to Lab's server signs nobody out.
    func testSomeoneSignedInStaysSignedIn() {
        defaults.set(["name": "Asha Rao", "email": "me@example.com", "userId": "u1"], forKey: AccountRules.key("labAccountProfile", origin: LabService.developmentOrigin))
        let cloud = makeCloud()
        XCTAssertTrue(cloud.account.signedIn)
        XCTAssertEqual(cloud.account.userID, "u1")
    }

    func testLabKeepsItsOwnToken() {
        XCTAssertEqual(SecretStore.service, "com.sibhimanyu.greenroom.lab.secrets")
        XCTAssertEqual(AccountRules.tokenKey(origin: LabService.productionOrigin), "greenroomLabDeviceToken")
        XCTAssertEqual(AccountRules.tokenKey(origin: LabService.developmentOrigin), "greenroomLabDeviceToken.development")
        XCTAssertEqual(AccountRules.deviceName("Asha\u{2019}s Mac"), "Asha\u{2019}s Mac \u{B7} Greenroom Lab")
    }

    func testSigningInFromNothingKeepsAConnectAlive() async throws {
        tokens.remove()
        service.connected = false
        let cloud = makeCloud()
        cloud.account.signIn()
        try await until { cloud.account.userID == "u1" && cloud.connections.workdrive != nil }
        cloud.connections.connect()
        try await Task.sleep(nanoseconds: 30_000_000)
        XCTAssertTrue(cloud.connections.connecting)
        service.connected = true
        try await until { cloud.uploadStep == .ready }
    }

    // MARK: Staying awake

    func testTheMacIsHeldAwakeOnlyWhileAJobRuns() async throws {
        let cloud = makeCloud()
        try await signedIn(cloud)
        XCTAssertFalse(wake.held)

        press(cloud)
        XCTAssertTrue(wake.held)
        try await untilUploaded(cloud)
        try await until("released when done") { !wake.held && cloud.uploads.active == nil }

        drive.hold = "screen.mp4"
        func start() async throws {
            try write("Take layers/screen.mp4", UUID().uuidString)
            press(cloud)
            try await until { drive.holding }
            XCTAssertTrue(wake.held)
        }
        try await start()
        cloud.uploads.pause(path)
        XCTAssertFalse(wake.held, "pause")
        try await until { cloud.uploads.active == nil }

        try await start()
        cloud.uploads.setRecording(true)
        XCTAssertFalse(wake.held, "recording")
        try await until { cloud.uploads.active == nil }
        drive.hold = nil
        cloud.uploads.setRecording(false)
        try await untilUploaded(cloud)

        drive.hold = "screen.mp4"
        try await start()
        cloud.uploads.cancel(path)
        XCTAssertFalse(wake.held, "cancel")
        try await until { cloud.uploads.active == nil }

        try await start()
        cloud.account.signOut()
        XCTAssertFalse(wake.held, "sign out")
        try await until { cloud.uploads.active == nil }
        XCTAssertFalse(wake.held)
    }

    func testAFailedUploadLetsTheMacSleep() async throws {
        service.refuse["/api/lab/sessions/s1/package/commit"] = (400, "{}")
        let cloud = makeCloud()
        try await signedIn(cloud)
        press(cloud)
        try await until { cloud.uploads.record(path)?.lastProblem != nil && cloud.uploads.active == nil }
        XCTAssertEqual(wake.holds, 1)
        XCTAssertFalse(wake.held)
    }

    // MARK: No network

    func testOfflineShowsTheLastKnownStateAndLooksAgain() async throws {
        let cloud = makeCloud()
        try await signedIn(cloud)
        try await until { cloud.connections.listing != nil }

        service.offline = true
        let relaunched = makeCloud()
        await relaunched.connections.refresh()
        XCTAssertEqual(relaunched.connections.workdrive?.connected, true)
        XCTAssertEqual(relaunched.connections.listing?.row(.youtube)?.connected, false)
        XCTAssertTrue(relaunched.connections.unreachable)

        await relaunched.networkChanged(reachable: false)
        service.offline = false
        await relaunched.networkChanged(reachable: true)
        XCTAssertFalse(relaunched.connections.unreachable)
    }

    func testOfflineWithNothingKnownSaysItCannotCheck() async throws {
        service.offline = true
        let cloud = makeCloud()
        cloud.uploads.accountChanged()
        await cloud.connections.refresh()
        XCTAssertNil(cloud.connections.workdrive)
        XCTAssertTrue(cloud.connections.unreachable)
        XCTAssertEqual(ConnectionsRules.stateLine(.zoom, row: nil, unreachable: true), "Can\u{2019}t check right now")
    }

    func testOnlyWorkDriveIsListed() async throws {
        XCTAssertEqual(ConnectionsRules.shown, [.workdrive])
        let cloud = makeCloud()
        await cloud.connections.refresh()
        XCTAssertNotNil(cloud.connections.listing?.row(.youtube), "still read, to bring back")
    }

    func testAServerThatDoesNotKnowLabSaysSo() async throws {
        tokens.remove()
        service.refuse["/api/account/link"] = (426, #"{"error":"update_required"}"#)
        let cloud = makeCloud()
        cloud.account.signIn()
        try await until { cloud.account.problem != nil }
        XCTAssertEqual(cloud.account.problem, "The server needs an update before Lab can sign in.")
        XCTAssertEqual(CarrierRules.problem(status: 426, body: Data()).message, "The server needs an update before Lab can sign in.")
    }

    // MARK: Sharing

    func testShareAnswers() async throws {
        let cloud = makeCloud()
        try await signedIn(cloud)
        let model = LabShareModel(sessionID: "s1", carrier: cloud.connections.carrier)
        await model.load()
        XCTAssertEqual(model.people, [], "the owner is not listed")

        let bad = await model.add("not-an-email", role: .viewer)
        XCTAssertFalse(bad)
        XCTAssertNotNil(model.problem)

        let sent = await model.add("a@example.com, b@example.com", role: .viewer)
        XCTAssertTrue(sent)
        XCTAssertEqual(model.people?.map(\.role), [.viewer, .viewer])
        XCTAssertEqual(model.deliveries["a@example.com"].map { ShareConnectRules.deliveryLine($0).text }, "Invitation sent")
        XCTAssertEqual(service.calls("/api/lab/sessions/s1/share").first?.body["role"] as? String, "view")

        await model.setRole(try XCTUnwrap(model.people?.first), .editor)
        XCTAssertEqual(model.people?.first { $0.email == "a@example.com" }?.role, .editor)
        XCTAssertEqual(service.calls("/api/lab/sessions/s1/share").last?.body["role"] as? String, "edit")

        await model.remove(try XCTUnwrap(model.people?.first { $0.email == "a@example.com" }))
        XCTAssertEqual(model.people?.map(\.email), ["b@example.com"])

        service.mail = "failed"
        await model.add("c@example.com", role: .editor)
        XCTAssertEqual(model.deliveries["c@example.com"].map { ShareConnectRules.deliveryLine($0).tone }, .bad)

        await model.stopSharing()
        XCTAssertEqual(model.people, [])
    }

    func testShareOfAGoneSessionSaysSo() async throws {
        let cloud = makeCloud()
        try await signedIn(cloud)
        service.refuse["/api/lab/sessions/s1"] = (404, "{}")
        let model = LabShareModel(sessionID: "s1", carrier: cloud.connections.carrier)
        var gone = false
        model.gone = { gone = true }
        await model.load()
        XCTAssertTrue(gone)
    }

    func testRestrictedNoteAndLink() {
        XCTAssertEqual(LabCloudRules.restrictedNote, "Only you and people who can edit see what testers clicked and typed.")
        XCTAssertEqual(LabService.sessionLink("s 1", origin: labTestOrigin)?.absoluteString,
                       "https://lab.example.test/session/?id=s%201")
    }

    // MARK: Rules

    func testGate() {
        let on = CarrierStatus(configured: true, connected: true), off = CarrierStatus(configured: true, connected: false)
        XCTAssertEqual(LabUploadGate.step(signedIn: false, linking: false, accountKnown: false, workdrive: nil, connecting: false), .signIn)
        XCTAssertEqual(LabUploadGate.step(signedIn: false, linking: true, accountKnown: false, workdrive: nil, connecting: false), .waitingBrowser)
        XCTAssertEqual(LabUploadGate.step(signedIn: true, linking: false, accountKnown: true, workdrive: nil, connecting: false), .checking)
        XCTAssertEqual(LabUploadGate.step(signedIn: true, linking: false, accountKnown: true, workdrive: off, connecting: false), .connect)
        XCTAssertEqual(LabUploadGate.step(signedIn: true, linking: false, accountKnown: true, workdrive: off, connecting: true), .connecting)
        XCTAssertEqual(LabUploadGate.step(signedIn: true, linking: false, accountKnown: true, workdrive: on, connecting: false), .ready)
    }

    func testActions() {
        func actions(_ s: LabUploadState, copy: Bool = false, recording: Bool = false, takes: Bool = true) -> [LabCloudMenuItem] {
            LabCloudRules.actions(s, hasCopy: copy, recording: recording, hasTakes: takes)
        }
        XCTAssertEqual(actions(.none).map(\.action), [.upload])
        XCTAssertNil(actions(.none).first?.reason)
        XCTAssertEqual(actions(.none, recording: true).first?.reason, LabCloudRules.recordingReason)
        XCTAssertEqual(actions(.none, takes: false).first?.reason, LabCloudRules.emptyReason)
        XCTAssertEqual(actions(.uploading(done: 1, total: 2)).map(\.action), [.pause, .cancel])
        XCTAssertEqual(actions(.paused).map(\.action), [.resume, .cancel])
        XCTAssertEqual(actions(.uploaded(changed: false), copy: true).map(\.action), [.share, .openWeb])
        XCTAssertEqual(actions(.uploaded(changed: true), copy: true).map(\.action), [.uploadAgain, .share, .openWeb])
        XCTAssertEqual(actions(.failed(message: "No internet connection.", needsConnect: false)).map(\.action), [.tryAgain, .cancel])
        XCTAssertEqual(actions(.waitingAccount(email: "a@b.co")), [])
        XCTAssertEqual(LabCloudRules.line(.none, onCard: true), "")
        XCTAssertEqual(LabCloudRules.line(.uploaded(changed: false)), "In your WorkDrive")
    }
}
