//
//  LabCloudWebTests.swift
//
//  The real web copies (`LabWebCopies`) through an upload to a WorkDrive in memory, and through the zip: what goes, and
//  that nothing hidden does, whenever it was hidden. Uses the made-up session of LabWebCopiesTests.
//
import AVFoundation
import XCTest

/// Runs the real step, then does `after` (a press made just as the copies are ready).
private struct LabThenWebCopies: LabWebCopying {
    var after: @Sendable () -> Void
    func prepare(session: URL, progress: @escaping @Sendable (Double) -> Void) async throws {
        try await LabWebCopies().prepare(session: session, progress: progress)
        after()
    }
}

@MainActor
private struct LabWebRig {
    let cloud: LabCloud
    let service = LabFakeService()
    let drive = LabFakeDrive()

    init(root: URL, webCopies: LabWebCopying, labOrigin: String = labTestOrigin) async throws {
        let suite = "lab-cloud-web-tests"
        UserDefaults().removePersistentDomain(forName: suite)
        let defaults = UserDefaults(suiteName: suite)!
        let account = LabAccountStore(origin: LabService.developmentOrigin, labOrigin: labOrigin, transport: service,
                                      tokens: LabMemoryTokens(String(repeating: "c", count: 64)), defaults: defaults,
                                      openURL: { _ in }, copy: { _ in }, deviceName: "Test", sleep: { _ in await Task.yield() })
        let carrier = CarrierClient(service: account.client)
        let connections = LabConnectionsStore(account: account, carrier: carrier, openURL: { _ in }, defaults: defaults, sleep: { _ in })
        let uploads = LabUploadStore(account: account, carrier: carrier, drive: drive, webCopies: webCopies,
                                     directory: root.appendingPathComponent("Sharing"), wake: LabFakeWake(), sleep: { _ in })
        cloud = LabCloud(account: account, connections: connections, uploads: uploads, labOrigin: labOrigin, open: { _ in })
        cloud.uploads.accountChanged()
        await cloud.account.refresh()
        await cloud.connections.refresh()
        try await until { cloud.account.userID != nil && cloud.connections.workdrive != nil }
    }

    func until(file: StaticString = #filePath, line: UInt = #line, _ done: @MainActor () -> Bool) async throws {
        for _ in 0..<4000 {
            if done() { return }
            try await Task.sleep(nanoseconds: 3_000_000)
        }
        XCTFail("Timed out", file: file, line: line)
        throw CancellationError()
    }
}

extension LabWebCopiesTests {
    /// One tester with a screen, a camera and a microphone, two seconds long, and what a recording leaves half done.
    private func recorded() async throws {
        try devices(["Mac"])
        try await layer("Mac", width: 640, height: 360, to: 2)
        try await layer("Mac", camera: true, width: 640, height: 360, to: 2)
        try await sound("Mac mic.m4a", seconds: 2, beep: 1)
        stop(seconds: 2)
        for (name, text) in [("session.json", "{}"), ("notes.jsonl", "{}\n"), ("Take 1.events.jsonl", "{}\n"),
                             ("take-in-progress.json", "{}"), ("Clip 1.mp4", "clip"), (".DS_Store", "x")] {
            try Data(text.utf8).write(to: path(name))
        }
    }

    private func hideCamera(_ hidden: Bool = true) {
        let store = LabSessionStore(root: root)
        var file = store.file(in: session.lastPathComponent)!
        file.setView(LabTakeView(hideCamera: hidden), take: "Take 1")
        XCTAssertTrue(store.save(file, in: session.lastPathComponent))
    }

    private var everything: [String] {
        ["Take 1 layers/Mac/\(LayerStore.cameraAlphaName)", "Take 1 layers/Mac/screen.mp4", "Take 1 voices/Mac mic.m4a", "Take 1.lab.json",
         "greenroom-share.json", "lab-session.json", "lab-web.json", "notes.jsonl", "session.json", "thumbnail.jpg",
         "web/Take 1 - Mac.mp4", "web/cameras/Take 1 - Mac.mp4"]
    }

    private var withoutCamera: [String] { everything.filter { !$0.contains(LayerStore.cameraAlphaName) && !$0.hasPrefix("web/cameras/") } }

    @MainActor private func inDrive(_ rig: LabWebRig) -> [String] {
        let folder = "Greenroom Lab/\(session.lastPathComponent)/"
        return rig.drive.paths.map { $0.hasPrefix(folder) ? String($0.dropFirst(folder.count)) : $0 }
    }

    private func isCamera(_ path: String) -> Bool { path.contains("/\(LayerStore.cameraAlphaName)") || path.contains("/web/cameras/") }

    @MainActor private func upload(_ rig: LabWebRig) async throws {
        rig.cloud.uploads.press(folder: session, title: "Checkout test")
        try await rig.until { rig.cloud.uploads.state(session.path) == .uploaded(changed: false) }
    }

    @MainActor func testTheRealCopiesUploadExactlyThesePaths() async throws {
        try await recorded()
        let rig = try await LabWebRig(root: root, webCopies: LabWebCopies())
        try await upload(rig)
        XCTAssertEqual(inDrive(rig), everything.sorted())
        XCTAssertEqual(rig.drive.sent.count, everything.count - 1, "each once; the manifest is sent as data")
    }

    @MainActor func testACameraHiddenBeforeTheUploadStaysOnThisMac() async throws {
        try await recorded()
        hideCamera()
        let rig = try await LabWebRig(root: root, webCopies: LabWebCopies())
        try await upload(rig)
        XCTAssertEqual(inDrive(rig), withoutCamera.sorted())
        XCTAssertFalse(rig.drive.sent.contains(where: isCamera))
    }

    @MainActor func testHidingAfterAnUploadShowsAsChangedAndTheNextOneRemovesIt() async throws {
        try await recorded()
        let rig = try await LabWebRig(root: root, webCopies: LabWebCopies())
        try await upload(rig)
        hideCamera()
        XCTAssertTrue(LabWebCopies.pathsNotToUpload(session: session).contains("web/cameras/Take 1 - Mac.mp4"), "the copy made before")
        rig.cloud.uploads.hiddenChanged(session.path)
        try await rig.until { rig.cloud.uploads.state(session.path) == .uploaded(changed: true) }
        try await upload(rig)
        XCTAssertEqual(inDrive(rig), withoutCamera.sorted())
    }

    /// Holds the first file, hides the camera, lets go.
    @MainActor private func hideDuringUpload(tellTheStore: Bool) async throws {
        try await recorded()
        let rig = try await LabWebRig(root: root, webCopies: LabWebCopies())
        rig.drive.hold = "notes.jsonl"
        rig.cloud.uploads.press(folder: session, title: "Checkout test")
        try await rig.until { rig.drive.holding }
        XCTAssertFalse(rig.drive.sent.contains(where: isCamera), "not sent yet")
        hideCamera()
        if tellTheStore { rig.cloud.uploads.hiddenChanged(session.path) }
        rig.drive.hold = nil
        try await rig.until { rig.cloud.uploads.state(session.path) == .uploaded(changed: false) }
        XCTAssertFalse(rig.drive.sent.contains(where: isCamera))
        XCTAssertEqual(inDrive(rig), withoutCamera.sorted())
    }

    @MainActor func testHidingDuringAnUploadStartsItOver() async throws { try await hideDuringUpload(tellTheStore: true) }

    @MainActor func testTheUploadNoticesByItselfThatSomethingWasHidden() async throws { try await hideDuringUpload(tellTheStore: false) }

    @MainActor func testHidingJustAfterTheCopiesAreMadeSendsNoOldCopy() async throws {
        try await recorded()
        let folder = session!, parent = root!
        let once = NSLock(), done = LabMemoryTokens()
        let rig = try await LabWebRig(root: root, webCopies: LabThenWebCopies {
            once.lock(); defer { once.unlock() }
            guard done.read() == nil else { return }
            _ = done.save("hidden")
            let store = LabSessionStore(root: parent)
            var file = store.file(in: folder.lastPathComponent)!
            file.setView(LabTakeView(hideCamera: true), take: "Take 1")
            _ = store.save(file, in: folder.lastPathComponent)
        })
        try await upload(rig)
        XCTAssertFalse(rig.drive.sent.contains(where: isCamera))
        XCTAssertEqual(inDrive(rig), withoutCamera.sorted())
    }

    func testTheZipLeavesOutHiddenFootageAndEveryWebCopy() async throws {
        try await recorded()
        try await prepare()
        XCTAssertTrue(fm.fileExists(atPath: path("web/cameras/Take 1 - Mac.mp4").path))
        hideCamera()
        // A device may be called "web": its recording is not a web copy.
        try fm.createDirectory(at: path("Take 1 layers/web"), withIntermediateDirectories: true)
        try Data("screen".utf8).write(to: path("Take 1 layers/web/screen.mp4"))

        let zip = root.appendingPathComponent("out.zip")
        let hidden = try XCTUnwrap(LabSessionStore(root: root).file(in: session.lastPathComponent)).hiddenFilePatterns
        XCTAssertNil(LabSessionZip.export(session, hidden: hidden, to: zip))

        let p = Process(), out = Pipe()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/zipinfo")
        p.arguments = ["-1", zip.path]
        p.standardOutput = out
        try p.run()
        let listing = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        p.waitUntilExit()
        let files = listing.split(separator: "\n").map(String.init).filter { !$0.hasSuffix("/") }
            .map { String($0.drop { $0 != "/" }.dropFirst()) }
        XCTAssertFalse(files.contains { $0.contains("camera") }, "\(files)")
        XCTAssertFalse(files.contains { $0.hasPrefix("web/") || $0 == "lab-web.json" || $0 == "thumbnail.jpg" }, "\(files)")
        XCTAssertTrue(files.contains("Take 1 layers/Mac/screen.mp4"), "\(files)")
        XCTAssertTrue(files.contains("Take 1 layers/web/screen.mp4"), "\(files)")
    }

    // MARK: The two addresses

    @MainActor func testTheTokenGoesToTheAccountAndLabHostsAndNoOther() async throws {
        try await recorded()
        let rig = try await LabWebRig(root: root, webCopies: LabFakeWebCopies())
        try await upload(rig)
        await rig.cloud.uploads.reconcile()
        let account = URL(string: LabService.developmentOrigin)!.host!
        XCTAssertFalse(rig.service.calls.isEmpty)
        for call in rig.service.calls {
            let greenroom = call.path.hasPrefix("/api/workdrive/") || call.path == "/api/account/connections"
            XCTAssertEqual(call.host, greenroom ? account : "lab.example.test", call.path)
            XCTAssertEqual(call.headers["Authorization"], "Bearer " + String(repeating: "c", count: 64), call.path)
        }
        XCTAssertTrue(rig.service.calls.contains { $0.host == "lab.example.test" })

        let count = rig.service.calls.count
        for path in ["/api/other", "//evil.example/api/lab/x", "@evil.example/api/account/me", ".evil.example"] {
            _ = await rig.cloud.account.client.call(path)
        }
        XCTAssertEqual(rig.service.calls.count, count, "a route of neither is not sent")
    }

    func testARedirectIsNotFollowed() throws {
        let session = URLSession(configuration: .ephemeral)
        defer { session.invalidateAndCancel() }
        let from = URL(string: "https://lab.example.test/api/lab/packages")!
        var next: URLRequest? = URLRequest(url: from)
        ServiceNoRedirects().urlSession(session, task: session.dataTask(with: from),
                                        willPerformHTTPRedirection: HTTPURLResponse(url: from, statusCode: 302, httpVersion: nil, headerFields: nil)!,
                                        newRequest: URLRequest(url: URL(string: "https://evil.example/")!)) { next = $0 }
        XCTAssertNil(next)
    }

    @MainActor func testWithNoLabAddressUploadAndShareAreNotAvailableAndNothingIsAsked() async throws {
        XCTAssertFalse(LabService.hasLabServer(LabService.placeholderLabOrigin))
        XCTAssertTrue(LabService.hasLabServer(LabService.labOrigin), "Debug talks to Development")
        XCTAssertNil(LabService.sessionLink("s1", origin: LabService.placeholderLabOrigin))
        try await recorded()
        let rig = try await LabWebRig(root: root, webCopies: LabWebCopies(), labOrigin: LabService.placeholderLabOrigin)
        XCTAssertFalse(rig.cloud.available)
        let items = LabCloudRules.actions(.none, hasCopy: false, recording: false, hasTakes: true, available: rig.cloud.available)
        XCTAssertEqual(items.map(\.action), [.upload, .share])
        XCTAssertEqual(items.map(\.reason), ["Not available yet", "Not available yet"])
        rig.cloud.perform(.upload, folder: session, title: "Checkout test")
        rig.cloud.uploads.press(folder: session, title: "Checkout test")
        await rig.cloud.uploads.reconcile()
        await rig.cloud.becameActive()
        XCTAssertNil(rig.cloud.uploadRequest)
        XCTAssertNil(rig.cloud.uploads.active)
        XCTAssertTrue(rig.drive.sent.isEmpty)
        XCTAssertFalse(rig.service.calls.contains { $0.path.hasPrefix("/api/lab/") || $0.host.hasSuffix(".invalid") })
        XCTAssertFalse(fm.fileExists(atPath: path("web").path), "no copies are made either")
    }
}
