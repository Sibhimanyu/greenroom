//
//  LabThisMacHost.swift
//
//  Runs This Mac's two bundled programs (spec R54): `grlab` as a child with an open stdin, so it ends when Lab does, then
//  the helper through NSWorkspace, so macOS asks for the screen, camera and microphone in the helper's own name. Nothing
//  runs until it is needed; both stop a moment after nothing uses them.
//
import AppKit
import Foundation

/// The helper as far as the launcher cares: whether it runs, and how to end it.
struct LabHelperHandle {
    var isRunning: @MainActor () -> Bool
    var stop: @MainActor () -> Void
}

@MainActor
final class LabThisMacHost: ObservableObject {
    struct Programs {
        let agent: URL
        let helper: URL

        /// Both of them in the app, or nil.
        static func bundled(in app: URL = Bundle.main.bundleURL) -> Programs? {
            let folder = app.appendingPathComponent("Contents/Helpers")
            let programs = Programs(agent: folder.appendingPathComponent("grlab"),
                                    helper: folder.appendingPathComponent("GreenroomLabHelper.app"))
            let files = FileManager.default
            return files.isExecutableFile(atPath: programs.agent.path) && files.fileExists(atPath: programs.helper.path) ? programs : nil
        }
    }

    /// The agent's one line on stdout when it is up.
    struct Ready: Equatable {
        let port: UInt16
        let deviceID: String
        let fingerprint: String
        let helperSocket: String

        static func parse(_ line: Data) -> Ready? {
            guard let o = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any],
                  o["event"] as? String == "ready",
                  let port = (o["port"] as? Int).flatMap(UInt16.init(exactly:)), port > 0,
                  let device = o["device_id"] as? String, !device.isEmpty,
                  let fingerprint = o["fingerprint"] as? String, LabFingerprint.isValid(fingerprint),
                  let socket = o["helper_socket"] as? String, !socket.isEmpty else { return nil }
            return Ready(port: port, deviceID: device, fingerprint: fingerprint, helperSocket: socket)
        }
    }

    typealias State = LabThisMacState

    struct Failure: Error { let words: String }

    typealias LaunchHelper = @MainActor (URL, [String]) async throws -> LabHelperHandle

    struct Timing {
        var ready: TimeInterval = 20
        var pause: TimeInterval = 2
        /// How long it stays up after the last use, so closing a window and opening another does not restart it.
        var idle: TimeInterval = 5
        var poll: TimeInterval = 1
        /// How long the helper may be away: it opens itself again after a permission is allowed, and so does macOS's
        /// "Quit & Reopen". Only then is it taken for a crash.
        var helperAway: TimeInterval = 10
        /// A run this long was a good one: the restarts are counted from zero again.
        var stable: TimeInterval = 60
        var restarts = 3
    }

    @Published private(set) var state: State
    /// The agent is up: connect to it. And it is gone again: forget it.
    var onReady: ((Ready) -> Void)?
    var onDown: (() -> Void)?

    private let programs: Programs?
    private let directory: URL
    private let identity: () throws -> LabHostIdentity
    private let hostName: String
    private let launchHelper: LaunchHelper
    private let timing: Timing

    private var quitting: (any NSObjectProtocol)?
    private var needed = false
    private var run: Task<Void, Never>?
    private var idle: Task<Void, Never>?
    private var agent: Process?
    private var input: Pipe?
    private var helper: LabHelperHandle?
    private var restarts = 0
    /// Each start has its own number: what an older one says later is ignored.
    private var generation = 0

    init(programs: Programs?,
         directory: URL = LabIdentity.supportDirectory().appendingPathComponent("this-mac"),
         identity: @escaping () throws -> LabHostIdentity = { try LabHostIdentity.loadShared() },
         hostName: String = LabHostIdentity.hostName,
         timing: Timing = Timing(),
         launchHelper: @escaping LaunchHelper = LabThisMacHost.openHelper) {
        self.programs = programs
        self.directory = directory
        self.identity = identity
        self.hostName = hostName
        self.timing = timing
        self.launchHelper = launchHelper
        state = programs == nil ? .notIncluded : .off
        quitting = NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.stop() }
        }
    }

    deinit { if let quitting { NotificationCenter.default.removeObserver(quitting) } }

    static func bundled() -> LabThisMacHost { LabThisMacHost(programs: .bundled()) }

    var trustFile: URL { directory.appendingPathComponent("trust-host.json") }

    /// Whether anything uses This Mac. Only a change acts: a failed start waits for `retry` or for a new use.
    func setNeeded(_ now: Bool) {
        guard now != needed else { return }
        needed = now
        idle?.cancel(); idle = nil
        if now {
            switch state {
            case .off, .failed: restarts = 0; start()
            default: break
            }
        } else {
            switch state {
            case .starting, .running:
                idle = Task { [weak self, wait = timing.idle] in
                    try? await Task.sleep(nanoseconds: UInt64(wait * 1e9))
                    if !Task.isCancelled { self?.stop() }
                }
            case .failed: state = .off
            default: break
            }
        }
    }

    func retry() {
        guard case .failed = state, needed else { return }
        restarts = 0
        start()
    }

    /// Both programs again, for a link that will not come up.
    func restart() {
        guard state == .running, needed else { return }
        restarts = 0
        generation += 1
        end()
        start()
    }

    /// Ends both programs now (also when Lab quits).
    func stop() {
        generation += 1
        run?.cancel(); run = nil
        idle?.cancel(); idle = nil
        needed = false
        end()
        if state != .notIncluded { state = .off }
    }

    private func start() {
        generation += 1
        let mine = generation
        run?.cancel()
        state = .starting
        run = Task { [weak self] in await self?.launch(mine) }
    }

    /// Closing the agent's stdin ends it; the helper ends with the agent's socket, and is told to as well.
    private func end() {
        let ready = agent != nil
        helper?.stop(); helper = nil
        try? input?.fileHandleForWriting.close(); input = nil
        if let process = agent {
            agent = nil
            process.terminationHandler = nil
            if process.isRunning { process.terminate() }
        }
        if ready { onDown?() }
    }

    private func launch(_ mine: Int) async {
        guard let programs else { return }
        do {
            let ready = try await startAgent(programs.agent)
            guard mine == generation else { return }
            let handle: LabHelperHandle
            do {
                handle = try await launchHelper(programs.helper, ["--socket", ready.helperSocket, "--this-mac",
                                                                  "--leave-out-pid", String(ProcessInfo.processInfo.processIdentifier)])
            } catch {
                LabLog.log("this mac: the helper did not open: \(error.localizedDescription)")
                throw Failure(words: "This Mac\u{2019}s helper could not be opened.")
            }
            guard mine == generation else { handle.stop(); return }
            helper = handle
            state = .running
            LabLog.log("this mac: running on port \(ready.port)")
            onReady?(ready)
            await watch(mine)
        } catch {
            guard mine == generation else { return }
            end()
            let words = (error as? Failure)?.words ?? "This Mac did not start."
            await again(mine, or: words)
        }
    }

    /// Returns when one of the two has gone.
    private func watch(_ mine: Int) async {
        let started = Date()
        var seen = Date()
        while mine == generation, agent?.isRunning == true {
            if helper?.isRunning() == true { seen = Date() } else if Date().timeIntervalSince(seen) >= timing.helperAway { break }
            try? await Task.sleep(nanoseconds: UInt64(timing.poll * 1e9))
            if Task.isCancelled { return }
        }
        guard mine == generation else { return }
        if Date().timeIntervalSince(started) >= timing.stable { restarts = 0 }
        LabLog.log("this mac: \(agent?.isRunning == true ? "the helper" : "the agent") stopped")
        end()
        await again(mine, or: "This Mac stopped.")
    }

    private func again(_ mine: Int, or words: String) async {
        guard needed, restarts < timing.restarts else {
            state = needed ? .failed(words) : .off
            return
        }
        restarts += 1
        state = .starting
        try? await Task.sleep(nanoseconds: UInt64(timing.pause * 1e9))
        guard mine == generation, !Task.isCancelled else { return }
        await launch(mine)
    }

    // MARK: The agent

    /// Writes who it may trust, starts it and waits for its `ready` line.
    private func startAgent(_ program: URL) async throws -> Ready {
        let load = identity
        guard let host = try? await Task.detached(priority: .userInitiated, operation: { try load() }).value else {
            throw Failure(words: "Lab could not read its own identity for This Mac.")
        }
        try Task.checkCancellation()
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)
            let trust = ["fingerprint": host.fingerprint, "id": host.hostID, "name": hostName]
            try LabPrivateFile.write(try JSONSerialization.data(withJSONObject: trust, options: .sortedKeys), to: trustFile)
        } catch {
            LabLog.log("this mac: could not prepare its folder: \(error.localizedDescription)")
            throw Failure(words: "Lab could not make its folder for This Mac.")
        }

        let process = Process(), input = Pipe(), output = Pipe(), errors = Pipe()
        process.executableURL = program
        process.arguments = ["--state-dir", directory.path, "run", "--this-mac", "--port", "0", "--name", LabThisMac.name,
                             "--trust-host", trustFile.path]
        process.standardInput = input
        process.standardOutput = output
        process.standardError = errors
        let answer = LabReadyLine()
        output.fileHandleForReading.readabilityHandler = { handle in
            let data = handle.availableData
            if data.isEmpty { handle.readabilityHandler = nil; answer.finish(nil) } else { answer.add(data) }
        }
        errors.fileHandleForReading.readabilityHandler = { handle in
            let data = handle.availableData
            guard !data.isEmpty else { handle.readabilityHandler = nil; return }
            for line in String(decoding: data, as: UTF8.self).split(separator: "\n") { LabLog.log("this mac agent: \(line)") }
        }
        do { try process.run() } catch {
            LabLog.log("this mac: the agent did not start: \(error.localizedDescription)")
            throw Failure(words: "This Mac did not start.")
        }
        agent = process
        self.input = input
        let limit = timing.ready
        DispatchQueue.global().asyncAfter(deadline: .now() + limit) { answer.finish(nil) }
        guard let ready = await answer.value() else { throw Failure(words: "This Mac did not start.") }
        try Task.checkCancellation()
        return ready
    }

    // MARK: The helper

    /// NSWorkspace, not a child process: macOS then holds the helper itself, not Lab, to what it records.
    static func openHelper(_ app: URL, arguments: [String]) async throws -> LabHelperHandle {
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.arguments = arguments
        configuration.createsNewApplicationInstance = true
        configuration.activates = false
        configuration.addsToRecentItems = false
        let running = try await NSWorkspace.shared.openApplication(at: app, configuration: configuration)
        // Not this one process: the helper starts itself again under another pid.
        let instances: @MainActor () -> [NSRunningApplication] = {
            guard let id = running.bundleIdentifier ?? Bundle(url: app)?.bundleIdentifier else { return running.isTerminated ? [] : [running] }
            let here = app.resolvingSymlinksInPath().standardizedFileURL
            return NSRunningApplication.runningApplications(withBundleIdentifier: id)
                .filter { !$0.isTerminated && $0.bundleURL?.resolvingSymlinksInPath().standardizedFileURL == here }
        }
        return LabHelperHandle(isRunning: { !instances().isEmpty }, stop: { instances().forEach { $0.terminate() } })
    }
}

/// Reads the agent's stdout until its `ready` line, the end of the stream or the time limit, whichever comes first.
private final class LabReadyLine: @unchecked Sendable {
    private let lock = NSLock()
    private var buffer = Data()
    private var result: LabThisMacHost.Ready??
    private var waiter: CheckedContinuation<LabThisMacHost.Ready?, Never>?

    func add(_ data: Data) {
        lock.lock()
        buffer.append(data)
        var found: LabThisMacHost.Ready?
        while found == nil, let end = buffer.firstIndex(of: 0x0A) {
            found = LabThisMacHost.Ready.parse(Data(buffer[buffer.startIndex..<end]))
            buffer = Data(buffer[buffer.index(after: end)...])
        }
        if buffer.count > 65_536 { buffer = Data() }
        lock.unlock()
        if let found { finish(found) }
    }

    func finish(_ ready: LabThisMacHost.Ready?) {
        lock.lock()
        guard result == nil else { lock.unlock(); return }
        result = .some(ready)
        let waiting = waiter
        waiter = nil
        lock.unlock()
        waiting?.resume(returning: ready)
    }

    func value() async -> LabThisMacHost.Ready? {
        await withCheckedContinuation { continuation in
            lock.lock()
            if let result { lock.unlock(); continuation.resume(returning: result); return }
            waiter = continuation
            lock.unlock()
        }
    }
}
