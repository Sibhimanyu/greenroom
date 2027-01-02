//
//  HelperWebTests.swift
//
//  The test Chrome: its rules, and the launcher against the installed Chrome, headless (hidden) on temporary profiles
//  with a mock keychain, so nothing appears on screen and nothing of the person's is opened or asked for.
//
import XCTest

final class HelperWebRulesTests: XCTestCase {
    func testChromeGetsANewProfileAPortAndNothingThatWeakensIt() {
        let args = WebRules.arguments(profile: "/tmp/p")
        XCTAssertEqual(args.first, "--user-data-dir=/tmp/p")
        XCTAssertTrue(args.contains("--remote-debugging-port=0"))
        XCTAssertTrue(args.contains("--no-first-run"))
        XCTAssertTrue(args.contains("--no-default-browser-check"))
        XCTAssertEqual(args.last, "about:blank")
        for bad in ["--no-sandbox", "--disable-web-security", "--enable-automation", "--headless=new", "--use-mock-keychain", "--remote-allow-origins=*"] {
            XCTAssertFalse(args.contains(bad), bad)
        }
        XCTAssertEqual(WebRules.arguments(profile: "/tmp/p", extra: ["--headless=new"]).suffix(2), ["--headless=new", "about:blank"])
    }

    func testPreferencesAreJSON() throws {
        let o = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(WebRules.preferences.utf8)) as? [String: Any])
        XCTAssertEqual(o["credentials_enable_service"] as? Bool, false)
    }

    func testThePortNeedsBothLines() {
        XCTAssertEqual(WebRules.port(from: "52144\n/devtools/browser/abc"), 52144)
        XCTAssertNil(WebRules.port(from: "521"))
        XCTAssertNil(WebRules.port(from: "52144\n"))
        XCTAssertNil(WebRules.port(from: "0\n/devtools/browser/abc"))
        XCTAssertNil(WebRules.port(from: "x\n/devtools/browser/abc"))
    }

    func testMarkerAndLock() {
        XCTAssertEqual(WebRules.markerOwner(WebRules.marker(owner: 77)), 77)
        XCTAssertNil(WebRules.markerOwner("something else\n77\n"))
        XCTAssertEqual(WebRules.lockPID("Lab-04.local-4321"), 4321)
        XCTAssertNil(WebRules.lockPID("nothing"))
        XCTAssertNil(WebRules.lockPID("host-1"))
    }

    func testOnlyOurOwnProcessAndFoldersAreTouched() {
        XCTAssertTrue(WebRules.runs(arguments: ["chrome", "--user-data-dir=/a/b c"], profile: "/a/b c"))
        XCTAssertFalse(WebRules.runs(arguments: ["chrome"], profile: "/a/b c"))
        XCTAssertFalse(WebRules.runs(arguments: ["chrome", "--user-data-dir=/a/b c2"], profile: "/a/b c"))

        func verdict(_ name: String = "profile-1", directory: Bool = true, mine: Bool = true, marker: String? = WebRules.marker(owner: 5),
                     empty: Bool = false, ownerAlive: Bool = false) -> WebRules.LeftOver {
            WebRules.leftOver(name: name, isDirectory: directory, ownedByUser: mine, marker: marker, isEmpty: empty, ownPID: 9, ownerAlive: { _ in ownerAlive })
        }
        XCTAssertEqual(verdict(), .delete)
        XCTAssertEqual(verdict(ownerAlive: true), .inUse)                             // another helper's, running
        XCTAssertEqual(verdict(marker: WebRules.marker(owner: 9), ownerAlive: true), .delete)   // this helper's earlier one
        XCTAssertEqual(verdict("Default"), .notOurs)
        XCTAssertEqual(verdict(directory: false), .notOurs)
        XCTAssertEqual(verdict(mine: false), .notOurs)
        XCTAssertEqual(verdict(marker: nil), .notOurs)
        XCTAssertEqual(verdict(marker: nil, empty: true), .delete)
        XCTAssertEqual(verdict(marker: "junk"), .notOurs)
    }
}

/// Starts the program directly (LaunchServices would show it in the Dock).
private final class ProcessSpawner: BrowserSpawning {
    private(set) var processes: [Process] = []
    func spawn(_ install: BrowserInstall, arguments: [String], completion: @escaping (Int32?) -> Void) {
        let p = Process()
        p.executableURL = install.executable
        p.arguments = arguments
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        do { try p.run(); processes.append(p); completion(p.processIdentifier) } catch { completion(nil) }
    }
}

final class HelperWebBrowserTests: XCTestCase {
    private var root: URL!
    private var spawner: ProcessSpawner!
    private static let hidden = ["--headless=new", "--use-mock-keychain", "--disable-gpu"]

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("grlab web \(UUID().uuidString)", isDirectory: true).resolvingSymlinksInPath()
        spawner = ProcessSpawner()
    }

    override func tearDownWithError() throws {
        for p in spawner.processes where p.isRunning { kill(p.processIdentifier, SIGKILL); p.waitUntilExit() }
        try? FileManager.default.removeItem(at: root)
    }

    private func browser(find: (() -> BrowserInstall?)? = nil, extra: [String] = hidden, seconds: Double = 30) -> HelperWebBrowser {
        HelperWebBrowser(root: root, find: find ?? ChromeFinder.installed, spawner: spawner, extraArguments: extra, launchSeconds: seconds)
    }

    private func needChrome() throws { try XCTSkipIf(ChromeFinder.installed() == nil, "Google Chrome is not installed") }

    private func launch(_ b: HelperWebBrowser, _ id: String, exited: @escaping () -> Void = {}) -> Result<WebLaunch, WebFailure>? {
        let done = expectation(description: "launched \(id)")
        var out: Result<WebLaunch, WebFailure>?
        b.launch(testID: id, done: { out = $0; done.fulfill() }, exited: exited)
        wait(for: [done], timeout: 40)
        return out
    }

    private func profiles() -> [String] { ((try? FileManager.default.contentsOfDirectory(atPath: root.path)) ?? []).sorted() }

    private func waitUntil(_ what: String, _ test: () -> Bool) {
        let until = Date().addingTimeInterval(15)
        while !test(), Date() < until { Thread.sleep(forTimeInterval: 0.05) }
        XCTAssertTrue(test(), what)
    }

    func testLaunchGivesThePortOfANewPrivateProfileAndQuitRemovesBoth() throws {
        try needChrome()
        let b = browser()
        let l = try XCTUnwrap(launch(b, "w1")).get()
        XCTAssertGreaterThan(l.port, 0)
        XCTAssertEqual(l.pid, spawner.processes.first?.processIdentifier)
        XCTAssertEqual(b.pid, l.pid)
        XCTAssertTrue(l.version.hasPrefix("Chrome "), l.version)
        XCTAssertEqual(profiles().count, 1)
        let profile = root.appendingPathComponent(profiles()[0])
        for folder in [root!, profile] {
            let mode = try FileManager.default.attributesOfItem(atPath: folder.path)[.posixPermissions] as? Int
            XCTAssertEqual(mode, 0o700)
        }
        // The same test again is the same Chrome.
        XCTAssertEqual(try XCTUnwrap(launch(b, "w1")).get(), l)
        XCTAssertEqual(spawner.processes.count, 1)

        b.quit(testID: "other", wait: true)
        XCTAssertTrue(ProcessFacts.isAlive(l.pid))
        b.quit(testID: "w1", wait: true)
        XCTAssertNil(b.pid)
        waitUntil("Chrome ended") { !spawner.processes[0].isRunning }
        XCTAssertEqual(profiles(), [])
    }

    func testASecondTestEndsTheFirst() throws {
        try needChrome()
        let b = browser()
        let first = try XCTUnwrap(launch(b, "w1")).get()
        let folder = profiles()
        let second = try XCTUnwrap(launch(b, "w2")).get()
        XCTAssertNotEqual(first.pid, second.pid)
        waitUntil("first Chrome ended") { !spawner.processes[0].isRunning }
        // The old profile goes after its Chrome: on a busy Mac that can take more than one try.
        waitUntil("the first profile removed") { self.profiles().count == 1 }
        XCTAssertNotEqual(profiles(), folder)
        b.quit(testID: nil, wait: true)
        waitUntil("the second profile removed") { self.profiles().isEmpty }
    }

    /// A profile that will not go whole stays marked as ours, is tried again until it is gone, and the log says so
    /// without naming it. (A folder nobody may write to stands in for a Chrome that is still writing.)
    func testAProfileThatCannotBeRemovedStaysOursAndGoesLater() throws {
        let fm = FileManager.default
        let profile = root.appendingPathComponent(WebRules.profilePrefix + "stuck", isDirectory: true)
        let locked = profile.appendingPathComponent("Default", isDirectory: true)
        try fm.createDirectory(at: locked, withIntermediateDirectories: true)
        try WebRules.marker(owner: getpid()).write(to: profile.appendingPathComponent(WebRules.markerName), atomically: true, encoding: .utf8)
        try Data("x".utf8).write(to: locked.appendingPathComponent("history"))
        try fm.setAttributes([.posixPermissions: 0o500], ofItemAtPath: locked.path)
        defer { try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: locked.path) }

        let lock = NSLock()
        var said: [String] = []
        let b = HelperWebBrowser(root: root, find: { nil }, spawner: spawner, log: { line in lock.lock(); said.append(line); lock.unlock() })
        b.sweep()
        b.settle()
        XCTAssertTrue(fm.fileExists(atPath: profile.appendingPathComponent(WebRules.markerName).path), "still ours at the next start")
        lock.lock(); let first = said; lock.unlock()
        XCTAssertEqual(first.count, 1)
        XCTAssertFalse(first[0].contains("stuck") || first[0].contains(root.path), first[0])

        try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: locked.path)
        waitUntil("removed by a later try") { self.profiles().isEmpty }
    }

    func testAKilledChromeIsReportedAndItsProfileRemoved() throws {
        try needChrome()
        let b = browser()
        let gone = expectation(description: "exited")
        let l = try XCTUnwrap(launch(b, "w1", exited: { gone.fulfill() })).get()
        kill(l.pid, SIGKILL)
        wait(for: [gone], timeout: 20)
        b.settle()
        XCTAssertNil(b.pid)
        XCTAssertEqual(profiles(), [])
    }

    func testNoChromeIsSaidAndNothingIsMade() {
        let b = browser(find: { nil })
        XCTAssertFalse(b.isAvailable)
        XCTAssertEqual(launch(b, "w1"), .failure(WebFailure(reason: WebRules.noChrome)))
        XCTAssertEqual(profiles(), [])
    }

    func testAProgramThatNeverOpensAPortIsEndedAndCleanedUp() {
        // `yes` takes any arguments and runs until told to stop.
        let yes = URL(fileURLWithPath: "/usr/bin/yes")
        let b = browser(find: { BrowserInstall(app: yes, executable: yes, version: "0") }, extra: [], seconds: 0.5)
        XCTAssertEqual(launch(b, "w1"), .failure(WebFailure(reason: WebRules.noPort)))
        b.settle()
        // It is not on our profile by its arguments only if they are there; they are, so it was ours to end.
        waitUntil("ended") { !spawner.processes[0].isRunning }
        XCTAssertEqual(profiles(), [])
    }

    func testTheNextHelperEndsAndRemovesWhatWasLeftBehindAndNothingElse() throws {
        try needChrome()
        let fm = FileManager.default
        let dead = browser()
        _ = try XCTUnwrap(launch(dead, "w1")).get()
        let left = root.appendingPathComponent(profiles()[0])
        // Make it look like it belongs to a helper that is gone.
        try WebRules.marker(owner: 999_999).write(to: left.appendingPathComponent(WebRules.markerName), atomically: true, encoding: .utf8)
        // Things that are not ours.
        let other = root.appendingPathComponent("profile-someone-else", isDirectory: true)
        try fm.createDirectory(at: other, withIntermediateDirectories: false)
        try Data("x".utf8).write(to: other.appendingPathComponent("keep"))
        let link = root.appendingPathComponent("profile-link")
        try fm.createSymbolicLink(at: link, withDestinationURL: other)

        let next = browser()
        next.sweep()
        next.settle()
        waitUntil("left-over Chrome ended") { !spawner.processes[0].isRunning }
        XCTAssertEqual(profiles(), ["profile-link", "profile-someone-else"])
        XCTAssertTrue(fm.fileExists(atPath: other.appendingPathComponent("keep").path))
    }
}
