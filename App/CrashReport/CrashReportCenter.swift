//
//  CrashReportCenter.swift
//  Greenroom
//
//  Carries out what CrashReportRules decides. At launch it finds out whether
//  the last run ended without quitting (a marker file the quit path deletes),
//  keeps that as the pending crash, and starts a new marker. Once the main
//  window is up and nothing is live it reads the logs and macOS's crash report
//  off the main thread, builds the summary and shows the sheet. Send goes to
//  Heresay as a "Broken" report; nothing is sent before the person presses it.
//
//  Spec: docs/specs/crash-reports.md R2, R4, R5.
//
import AppKit
import Foundation
import Heresay

/// What the sheet is showing, and what it was built from.
struct CrashOffer: Identifiable, Equatable {
    let id: String
    let summary: String
    let compact: String
}

/// Where the marker and the pending crash live.
enum RunMarkerStore {
    static var folder: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Greenroom", isDirectory: true)
    }
    static var markerURL: URL { folder.appendingPathComponent("run-marker.json") }
    static var pendingURL: URL { folder.appendingPathComponent("pending-crash.json") }
    private static let answeredKey = "crashReport.answeredRun"

    static func read(_ url: URL) -> RunMarker? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        return try? decoder.decode(RunMarker.self, from: data)
    }

    static func write(_ marker: RunMarker, to url: URL) {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        if let data = try? encoder.encode(marker) { try? data.write(to: url, options: .atomic) }
    }

    /// The quit path: this run ended cleanly.
    static func clearMarker() { try? FileManager.default.removeItem(at: markerURL) }
    static func clearPending() { try? FileManager.default.removeItem(at: pendingURL) }

    static var answeredID: String? {
        get { UserDefaults.standard.string(forKey: answeredKey) }
        set { UserDefaults.standard.set(newValue, forKey: answeredKey) }
    }
}

@MainActor
final class CrashReportCenter: ObservableObject {
    static let shared = CrashReportCenter()

    @Published var offer: CrashOffer?
    @Published private(set) var phase: CrashSendPhase = .idle

    private var pending: RunMarker?
    private var thisLaunch = Date()
    private var marker: RunMarker?
    private var heartbeat: Timer?
    private var poll: Timer?
    private var askedThisLaunch = false
    private var building = false
    private weak var coordinator: CoordinatorController?

    private static var osName: String {
        let v = ProcessInfo.processInfo.operatingSystemVersion
        return "macOS \(v.majorVersion).\(v.minorVersion).\(v.patchVersion)"
    }

    // MARK: Launch

    /// First thing at launch: look at the last run's marker, then write this run's.
    func launch() {
        thisLaunch = Date()
        let pid = ProcessInfo.processInfo.processIdentifier
        let previous = RunMarkerStore.read(RunMarkerStore.markerURL)
        let found = RunMarkerRules.unfinishedRun(previous: previous, thisPid: pid, isAlive: { kill($0, 0) == 0 })
        let existing = RunMarkerStore.read(RunMarkerStore.pendingURL)
        pending = RunMarkerRules.pending(existing: existing, found: found, answeredID: RunMarkerStore.answeredID, now: thisLaunch)
        if let pending { RunMarkerStore.write(pending, to: RunMarkerStore.pendingURL) } else { RunMarkerStore.clearPending() }

        let info = Bundle.main.infoDictionary
        let fresh = RunMarker(launchedAt: thisLaunch, lastAlive: thisLaunch,
                              version: info?["CFBundleShortVersionString"] as? String ?? "?",
                              build: info?["CFBundleVersion"] as? String ?? "?",
                              pid: pid, os: Self.osName)
        marker = fresh
        // Only the newest live copy owns the marker; one that is still running
        // keeps its own (see RunMarkerRules.unfinishedRun).
        RunMarkerStore.write(fresh, to: RunMarkerStore.markerURL)
        heartbeat = Timer.scheduledTimer(withTimeInterval: RunMarkerRules.heartbeat, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard var m = self?.marker else { return }
                m.lastAlive = Date()
                self?.marker = m
                RunMarkerStore.write(m, to: RunMarkerStore.markerURL)
            }
        }
    }

    // MARK: Asking

    /// Called when the main window appears. Idempotent.
    func start(coordinator: CoordinatorController) {
        self.coordinator = coordinator
        guard pending != nil, poll == nil, !askedThisLaunch else { return }
        // The launch splash plays first.
        poll = Timer.scheduledTimer(withTimeInterval: 20, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.check() }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self] in
            MainActor.assumeIsolated { self?.check() }
        }
    }

    private func check() {
        guard !building, let coordinator, let run = pending else { return }
        let window = NSApp.windows.contains { $0.isVisible && $0.canBecomeMain && !($0 is NSPanel) }
        let context = CrashPromptContext(
            hasPending: true,
            onboardingShowing: coordinator.showOnboarding,
            mainWindowUp: window,
            meetingLive: coordinator.hasLiveSession || coordinator.isRunning || coordinator.isRecording,
            askedThisLaunch: askedThisLaunch)
        guard CrashPromptRules.shouldAsk(context) else { return }
        building = true
        let launch = thisLaunch
        Task.detached(priority: .utility) {
            let input = CrashReportFiles.input(for: run, nextLaunch: launch)
            let offer = CrashOffer(id: run.id,
                                   summary: CrashSummary.build(input),
                                   compact: CrashSummary.build(input, maxCharacters: CrashSummary.compactCharacters))
            await MainActor.run { CrashReportCenter.shared.show(offer) }
        }
    }

    private func show(_ offer: CrashOffer) {
        building = false
        guard !askedThisLaunch, pending?.id == offer.id else { return }
        askedThisLaunch = true
        poll?.invalidate(); poll = nil
        phase = .idle
        self.offer = offer
    }

    // MARK: Answering

    func notNow() {
        answer()
    }

    func done() {
        answer()
    }

    private func answer() {
        if let id = offer?.id { RunMarkerStore.answeredID = id }
        pending = nil
        RunMarkerStore.clearPending()
        offer = nil
        phase = .idle
    }

    /// Send, and say how it went. The full text first; if the server turns it
    /// down (not a network failure), the compact one.
    func send() {
        guard let offer, phase != .sending else { return }
        phase = .sending
        Task { @MainActor in
            do {
                do {
                    _ = try await Heresay.send(.broken, text: offer.summary)
                } catch where !(error is URLError) && offer.compact != offer.summary {
                    _ = try await Heresay.send(.broken, text: offer.compact)
                }
                // Answered the moment it is sent, so a quit before "Done" does not ask again.
                RunMarkerStore.answeredID = offer.id
                phase = .sent
            } catch {
                phase = .failed(error.localizedDescription)
            }
        }
    }
}

/// The reading: logs, crash reports, the take. Off the main thread.
enum CrashReportFiles {
    private static var logs: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs", isDirectory: true)
    }

    /// The last `maxBytes` of a text file as lines; a file that is not there is no lines.
    static func tailLines(_ url: URL, maxBytes: Int = 1_000_000) -> [String] {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return [] }
        defer { try? handle.close() }
        let size = (try? handle.seekToEnd()) ?? 0
        let start = size > UInt64(maxBytes) ? size - UInt64(maxBytes) : 0
        try? handle.seek(toOffset: start)
        guard let data = try? handle.readToEnd() else { return [] }
        var lines = String(decoding: data, as: UTF8.self).split(separator: "\n", omittingEmptySubsequences: true).map(String.init)
        if start > 0, !lines.isEmpty { lines.removeFirst() }
        return lines
    }

    static func reports(since: Date) -> [(name: String, text: String)] {
        let dir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/DiagnosticReports")
        let names = (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []
        return names.filter { $0.hasPrefix("Greenroom-") && $0.hasSuffix(".ips") }.compactMap { name in
            let url = dir.appendingPathComponent(name)
            let modified = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
            guard let modified, modified >= since.addingTimeInterval(-60),
                  let text = try? String(contentsOf: url, encoding: .utf8) else { return nil }
            return (name, text)
        }
    }

    /// The newest take file written during the run: its file name, never its folder.
    static func newestTake(from start: Date) -> String? {
        let root = SessionFolders.recordingsDirectory
        guard let walker = FileManager.default.enumerator(
            at: root, includingPropertiesForKeys: [.contentModificationDateKey], options: [.skipsHiddenFiles]) else { return nil }
        var best: (Date, String)?
        for case let url as URL in walker {
            if walker.level > 3 { walker.skipDescendants(); continue }
            guard url.pathExtension.lowercased() == "mp4",
                  let at = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate,
                  at >= start else { continue }
            if best == nil || at > best!.0 { best = (at, url.lastPathComponent) }
        }
        return best?.1
    }

    static func input(for run: RunMarker, nextLaunch: Date) -> CrashSummaryInput {
        let digest = CrashIPS.pick(reports(since: run.launchedAt), run: run, before: nextLaunch)
        return CrashSummaryInput(
            run: run, nextLaunch: nextLaunch, digest: digest,
            sessionLog: tailLines(logs.appendingPathComponent("Greenroom-session.log")),
            videoLog: tailLines(logs.appendingPathComponent("Greenroom-video.log")),
            takeFile: newestTake(from: run.launchedAt))
    }
}
