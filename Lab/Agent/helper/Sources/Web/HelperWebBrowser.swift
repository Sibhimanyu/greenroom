//
//  HelperWebBrowser.swift
//
//  The test Chrome (PROTOCOL.md 6.23): a separate Chrome process on a new, empty profile in the helper's own folder,
//  with a debugging port on 127.0.0.1. It ends only a process whose arguments name a profile the helper made, and
//  deletes only such a profile; the tester's own Chrome, running or not, is never touched. Rules in WebRules.
//
import AppKit
import Foundation

struct BrowserInstall: Equatable {
    var app: URL
    var executable: URL
    var version: String
}

struct WebLaunch: Equatable {
    var port: Int
    var pid: Int32
    var version: String
}

struct WebFailure: Error, Equatable {
    var reason: String
}

/// What the controller asks of the browser. `SyntheticWeb` starts nothing.
protocol WebBrowsing: AnyObject {
    var isAvailable: Bool { get }
    /// The running test Chrome, so its clicks are not logged as native ones.
    var pid: Int32? { get }
    /// `done` once, unless `quit` came first. `exited` only when that Chrome quits by itself. Both on any thread.
    func launch(testID: String, done: @escaping (Result<WebLaunch, WebFailure>) -> Void, exited: @escaping () -> Void)
    /// Ends the Chrome of `testID` (nil: whichever runs) and deletes its profile, in the order asked with `launch`.
    /// `wait`: return only when both are done.
    func quit(testID: String?, wait: Bool)
}

/// Starts the browser process. The helper uses LaunchServices; tests start the program directly, hidden.
protocol BrowserSpawning {
    func spawn(_ install: BrowserInstall, arguments: [String], completion: @escaping (Int32?) -> Void)
}

/// Through LaunchServices, so Chrome answers for itself to macOS's privacy rules: started as the helper's child it
/// would inherit the helper's Screen Recording and Accessibility permissions.
struct LaunchServicesSpawner: BrowserSpawning {
    func spawn(_ install: BrowserInstall, arguments: [String], completion: @escaping (Int32?) -> Void) {
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.arguments = arguments
        configuration.createsNewApplicationInstance = true     // beside the tester's Chrome, never into it
        configuration.activates = true
        configuration.addsToRecentItems = false
        NSWorkspace.shared.openApplication(at: install.app, configuration: configuration) { app, _ in
            completion(app?.processIdentifier)
        }
    }
}

enum ChromeFinder {
    static func installed() -> BrowserInstall? {
        for id in WebRules.bundleIDs {
            if let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id), let install = install(at: app) { return install }
        }
        return nil
    }

    static func install(at app: URL) -> BrowserInstall? {
        guard let bundle = Bundle(url: app), let executable = bundle.executableURL, FileManager.default.isExecutableFile(atPath: executable.path) else { return nil }
        let name = bundle.bundleIdentifier == "org.chromium.Chromium" ? "Chromium" : "Chrome"
        return BrowserInstall(app: app, executable: executable, version: "\(name) \(bundle.infoDictionary?["CFBundleShortVersionString"] as? String ?? "")")
    }
}

enum ProcessFacts {
    static func isAlive(_ pid: Int32) -> Bool { pid > 1 && (kill(pid, 0) == 0 || errno == EPERM) }

    /// A process's arguments (`KERN_PROCARGS2`: argc, the program's path, padding, then the arguments). Empty if unreadable.
    static func arguments(of pid: Int32) -> [String] {
        var name: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
        var size = 0
        guard sysctl(&name, 3, nil, &size, nil, 0) == 0, size > MemoryLayout<Int32>.size else { return [] }
        var bytes = [UInt8](repeating: 0, count: size)
        guard sysctl(&name, 3, &bytes, &size, nil, 0) == 0, size > MemoryLayout<Int32>.size else { return [] }
        let argc = bytes.withUnsafeBytes { $0.loadUnaligned(as: Int32.self) }
        var i = MemoryLayout<Int32>.size
        while i < size, bytes[i] != 0 { i += 1 }
        while i < size, bytes[i] == 0 { i += 1 }
        var out: [String] = []
        while i < size, out.count < Int(argc) {
            let start = i
            while i < size, bytes[i] != 0 { i += 1 }
            out.append(String(decoding: bytes[start..<i], as: UTF8.self))
            i += 1
        }
        return out
    }
}

final class HelperWebBrowser: WebBrowsing {
    private final class Test {
        let id: String
        let profile: URL
        var pid: Int32?
        var launch: WebLaunch?
        var cancelled = false
        var watch: DispatchSourceProcess?
        init(id: String, profile: URL) { self.id = id; self.profile = profile }
    }

    private let root: URL
    private let find: () -> BrowserInstall?
    private let spawner: BrowserSpawning
    private let extraArguments: [String]
    private let launchSeconds: Double
    private let quitSeconds: Double
    /// Owns `current`; waits (for a quit) happen on it, so a new launch starts only after the old one is gone.
    private let q = DispatchQueue(label: "greenroom.lab.helper.web")
    private var current: Test?
    /// Profiles whose Chrome is still being started: not left overs.
    private var starting: Set<String> = []
    private let pidLock = NSLock()
    private var publishedPID: Int32?
    /// Profiles that would not go and are waiting to be tried again.
    private var retrying: Set<String> = []
    private let log: (String) -> Void

    static var defaultRoot: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Greenroom Lab Helper/web", isDirectory: true)
    }

    init(root: URL = HelperWebBrowser.defaultRoot, find: @escaping () -> BrowserInstall? = ChromeFinder.installed, spawner: BrowserSpawning = LaunchServicesSpawner(),
         extraArguments: [String] = [], launchSeconds: Double = WebRules.launchSeconds, quitSeconds: Double = WebRules.quitSeconds,
         log: @escaping (String) -> Void = { FileHandle.standardError.write(Data(($0 + "\n").utf8)) }) {
        self.log = log
        // Resolved, so the path in Chrome's arguments is the path that is compared later.
        self.root = root.resolvingSymlinksInPath()
        self.find = find
        self.spawner = spawner
        self.extraArguments = extraArguments
        self.launchSeconds = launchSeconds
        self.quitSeconds = quitSeconds
    }

    var isAvailable: Bool { find() != nil }

    var pid: Int32? { pidLock.lock(); defer { pidLock.unlock() }; return publishedPID }
    private func publish(_ pid: Int32?) { pidLock.lock(); publishedPID = pid; pidLock.unlock() }

    func launch(testID: String, done: @escaping (Result<WebLaunch, WebFailure>) -> Void, exited: @escaping () -> Void) {
        q.async { self.start(testID, done: done, exited: exited) }
    }

    func quit(testID: String?, wait: Bool) {
        let work = { [self] in
            guard let test = current, testID == nil || testID == test.id else { return }
            end(test)
        }
        if wait { q.sync(execute: work) } else { q.async(execute: work) }
    }

    /// Profiles (and their Chrome) left behind when an earlier helper died.
    func sweep() { q.async { self.removeLeftOvers() } }

    /// A test's wait for everything queued so far.
    func settle() { q.sync {} }

    // MARK: On the queue

    private func start(_ testID: String, done: @escaping (Result<WebLaunch, WebFailure>) -> Void, exited: @escaping () -> Void) {
        if let test = current {
            if test.id == testID { if let launch = test.launch { done(.success(launch)) }; return }
            end(test)     // one test at a time
        }
        removeLeftOvers()
        guard let install = find() else { done(.failure(WebFailure(reason: WebRules.noChrome))); return }
        guard let profile = makeProfile() else { done(.failure(WebFailure(reason: WebRules.noProfile))); return }
        let test = Test(id: testID, profile: profile)
        current = test
        starting.insert(profile.path)
        spawner.spawn(install, arguments: WebRules.arguments(profile: profile.path, extra: extraArguments)) { [weak self] pid in
            guard let self else { return }
            self.q.async { self.spawned(test, pid: pid, version: install.version, done: done, exited: exited) }
        }
    }

    private func spawned(_ test: Test, pid: Int32?, version: String, done: @escaping (Result<WebLaunch, WebFailure>) -> Void, exited: @escaping () -> Void) {
        starting.remove(test.profile.path)
        guard current === test, !test.cancelled else {
            // Quit before it was up: end what just started.
            if let pid { stop(pid, profile: test.profile) }
            delete(test.profile)
            return
        }
        guard let pid else { fail(test, WebRules.didNotStart, done); return }
        test.pid = pid
        publish(pid)
        let watch = DispatchSource.makeProcessSource(identifier: pid, eventMask: .exit, queue: q)
        watch.setEventHandler { [weak self, weak test] in
            guard let self, let test, self.current === test else { return }
            let wasUp = test.launch != nil
            self.forget(test)
            self.delete(test.profile)
            if wasUp { exited() } else { done(.failure(WebFailure(reason: WebRules.didNotStart))) }
        }
        test.watch = watch
        watch.resume()
        waitForPort(test, version: version, until: ProcessInfo.processInfo.systemUptime + launchSeconds, done: done)
    }

    private func waitForPort(_ test: Test, version: String, until: Double, done: @escaping (Result<WebLaunch, WebFailure>) -> Void) {
        guard current === test, let pid = test.pid else { return }
        if let text = try? String(contentsOf: test.profile.appendingPathComponent("DevToolsActivePort"), encoding: .utf8), let port = WebRules.port(from: text) {
            // The port is in our profile; the process must be the one on it (never another Chrome).
            guard WebRules.runs(arguments: ProcessFacts.arguments(of: pid), profile: test.profile.path) else { fail(test, WebRules.didNotStart, done); return }
            let launch = WebLaunch(port: port, pid: pid, version: version)
            test.launch = launch
            done(.success(launch))
            return
        }
        guard ProcessInfo.processInfo.systemUptime < until else { fail(test, WebRules.noPort, done); return }
        q.asyncAfter(deadline: .now() + 0.05) { [weak self] in self?.waitForPort(test, version: version, until: until, done: done) }
    }

    private func fail(_ test: Test, _ reason: String, _ done: (Result<WebLaunch, WebFailure>) -> Void) {
        end(test)
        done(.failure(WebFailure(reason: reason)))
    }

    private func forget(_ test: Test) {
        test.watch?.cancel(); test.watch = nil
        if current === test { current = nil; publish(nil) }
    }

    private func end(_ test: Test) {
        test.cancelled = true
        let pid = test.pid
        forget(test)
        if let pid { stop(pid, profile: test.profile) }
        // Not yet started: `spawned` ends it and deletes then.
        if pid != nil { delete(test.profile) }
    }

    /// Asks, then forces. Only a process on this profile.
    private func stop(_ pid: Int32, profile: URL) {
        func ours() -> Bool { ProcessFacts.isAlive(pid) && WebRules.runs(arguments: ProcessFacts.arguments(of: pid), profile: profile.path) }
        guard ours() else { return }
        kill(pid, SIGTERM)
        let until = ProcessInfo.processInfo.systemUptime + quitSeconds
        while ProcessInfo.processInfo.systemUptime < until, ours() { Thread.sleep(forTimeInterval: 0.05) }
        if ours() { kill(pid, SIGKILL); Thread.sleep(forTimeInterval: 0.1) }
    }

    // MARK: Profiles

    private func makeProfile() -> URL? {
        let fm = FileManager.default
        let profile = root.appendingPathComponent(WebRules.profilePrefix + UUID().uuidString, isDirectory: true)
        let mode: [FileAttributeKey: Any] = [.posixPermissions: 0o700]
        do {
            try fm.createDirectory(at: root, withIntermediateDirectories: true, attributes: mode)
            try fm.setAttributes(mode, ofItemAtPath: root.path)
            try fm.createDirectory(at: profile, withIntermediateDirectories: false, attributes: mode)
            try WebRules.marker(owner: getpid()).write(to: profile.appendingPathComponent(WebRules.markerName), atomically: true, encoding: .utf8)
            let defaults = profile.appendingPathComponent("Default", isDirectory: true)
            try fm.createDirectory(at: defaults, withIntermediateDirectories: false, attributes: mode)
            try WebRules.preferences.write(to: defaults.appendingPathComponent("Preferences"), atomically: true, encoding: .utf8)
        } catch {
            delete(profile)
            return nil
        }
        return profile
    }

    /// Only a folder `WebRules.leftOver` calls ours. Chrome's children may still be writing as it goes, so it is tried
    /// until it is gone: at once for a moment, then ever less often, and again at the next start (`sweep`).
    private func delete(_ profile: URL) {
        guard state(of: profile) == .delete else { return }
        for _ in 0..<20 {
            if remove(profile) { return }
            Thread.sleep(forTimeInterval: 0.1)
        }
        // The path stays out of the log: it holds the person's name.
        log("web: a test profile could not be removed yet; trying again")
        retry(profile, after: 1)
    }

    private func retry(_ profile: URL, after seconds: Double) {
        guard retrying.insert(profile.path).inserted else { return }
        q.asyncAfter(deadline: .now() + seconds) { [weak self] in
            guard let self else { return }
            self.retrying.remove(profile.path)
            guard self.state(of: profile) == .delete else { return }
            if self.remove(profile) { self.log("web: the test profile is removed now") } else { self.retry(profile, after: min(seconds * 2, 60)) }
        }
    }

    /// One pass; true when nothing is left. The marker goes last, so what a pass leaves behind is still known to be ours.
    private func remove(_ profile: URL) -> Bool {
        let fm = FileManager.default
        var emptied = true
        for name in (try? fm.contentsOfDirectory(atPath: profile.path)) ?? [] where name != WebRules.markerName {
            if (try? fm.removeItem(at: profile.appendingPathComponent(name))) == nil { emptied = false }
        }
        if emptied {
            let marker = profile.appendingPathComponent(WebRules.markerName)
            let text = try? String(contentsOf: marker, encoding: .utf8)
            try? fm.removeItem(at: marker)
            // Something was written meanwhile: it is marked again, and the next pass takes it.
            if rmdir(profile.path) != 0, let text { try? text.write(to: marker, atomically: true, encoding: .utf8) }
        }
        return !fm.fileExists(atPath: profile.path)
    }

    private func state(of folder: URL) -> WebRules.LeftOver {
        let fm = FileManager.default
        // `attributesOfItem` does not follow a link, so a link to somewhere else is not a directory here.
        guard folder.deletingLastPathComponent().path == root.path, let attributes = try? fm.attributesOfItem(atPath: folder.path) else { return .notOurs }
        return WebRules.leftOver(name: folder.lastPathComponent,
                                 isDirectory: attributes[.type] as? FileAttributeType == .typeDirectory,
                                 ownedByUser: (attributes[.ownerAccountID] as? NSNumber)?.uint32Value == getuid(),
                                 marker: try? String(contentsOf: folder.appendingPathComponent(WebRules.markerName), encoding: .utf8),
                                 isEmpty: (try? fm.contentsOfDirectory(atPath: folder.path))?.isEmpty == true,
                                 ownPID: getpid(), ownerAlive: ProcessFacts.isAlive)
    }

    private func removeLeftOvers() {
        let fm = FileManager.default
        for name in (try? fm.contentsOfDirectory(atPath: root.path)) ?? [] {
            let folder = root.appendingPathComponent(name, isDirectory: true)
            guard folder.path != current?.profile.path, !starting.contains(folder.path), state(of: folder) == .delete else { continue }
            if let target = try? fm.destinationOfSymbolicLink(atPath: folder.appendingPathComponent("SingletonLock").path), let pid = WebRules.lockPID(target) {
                stop(pid, profile: folder)
            }
            delete(folder)
        }
    }
}
