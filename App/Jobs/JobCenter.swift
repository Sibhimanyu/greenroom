//
//  JobCenter.swift
//  Greenroom
//
//  The Activity centre (docs/specs/background-jobs.md): the one list every long job registers with (uploads and downloads
//  through WorkDrive, YouTube uploads, exports), what the menu bar section, the toolbar button and the notifications read.
//  It decides nothing itself: `JobQueueRules` says which queued job starts, `JobNotificationRules` who is told,
//  `JobTextRules` the words. A job keeps running when its window closes, because the job is owned by its engine and
//  this only watches and steers it through the closures it was registered with.
//
import AppKit
import Combine
import Foundation
import UserNotifications

@MainActor
final class JobCenter: ObservableObject {
    static let shared = JobCenter()

    /// What a job lets the centre do. Everything is optional: a job that cannot pause offers no `pause`.
    struct Controls {
        var pause: (() -> Void)?
        var resume: (() -> Void)?
        var cancel: (() -> Void)?
        var retry: (() -> Void)?
        /// Runs when the queue lets a queued job go. Nil: the job is already running when it is added.
        var start: (() -> Void)?
        /// Overrides the default Open (the session's page).
        var open: (() -> Void)?
    }

    @Published private(set) var items: [JobItem] = []
    private var controls: [String: Controls] = [:]
    private var rates: [String: JobRate] = [:]
    /// Self-retries so far, kept across the remove-and-add of a retry.
    private var retryCounts: [String: Int] = [:]
    private var bag = Set<AnyCancellable>()
    private let historyURL: URL

    private init() {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        historyURL = base.appendingPathComponent("Greenroom/Jobs/recent.json")
        if let d = try? Data(contentsOf: historyURL), let list = try? JSONDecoder().decode([JobHistoryEntry].self, from: d) {
            items = list.map(JobHistoryRules.item(from:))
        }
    }

    /// At launch: the notification actions, and the network coming back.
    func install() {
        JobNotifier.shared.install()
        guard bag.isEmpty else { return }
        NetworkPathWatch.shared.start()
        NetworkPathWatch.shared.$isOnline.removeDuplicates().sink { [weak self] online in
            DispatchQueue.main.async { if online { self?.networkCameBack() } }
        }.store(in: &bag)
    }

    // MARK: Reading

    var activity: [JobItem] { JobActivityRules.activity(items) }
    var recentlyFinished: [JobItem] { JobActivityRules.recentlyFinished(items) }
    var quitCount: Int { JobQuitRules.count(items) }
    var iconFraction: Double? { JobActivityRules.iconFraction(items) }

    func item(_ id: String) -> JobItem? { items.first { $0.id == id } }

    func isActive(_ id: String) -> Bool { item(id)?.isActive == true }

    // MARK: Registering

    /// Adds a job. A queued one starts when its lane is free (`controls.start`); a running one is just shown.
    func add(_ job: JobItem, controls c: Controls) {
        var job = job
        job.autoRetries = retryCounts[job.id] ?? 0
        job.canPause = c.pause != nil
        job.canCancel = c.cancel != nil
        job.canRetry = c.retry != nil
        items.removeAll { $0.id == job.id }
        items.insert(job, at: JobQueueRules.insertIndex(for: job.kind, in: items))
        controls[job.id] = c
        rates[job.id] = JobRate()
        schedule()
    }

    func update(_ id: String, progress: Double? = nil, bytesDone: Int64? = nil, bytesTotal: Int64? = nil,
                state: JobState? = nil, detail: String?? = nil) {
        guard let i = items.firstIndex(where: { $0.id == id }), items[i].isActive else { return }
        var j = items[i]
        if let state { j.state = state }
        if let detail { j.detail = detail }
        if let bytesDone { j.bytesDone = bytesDone }
        if let bytesTotal { j.bytesTotal = bytesTotal }
        if let progress {
            j.progress = min(max(progress, 0), 1)
            var rate = rates[id] ?? JobRate()
            rate.add(fraction: j.progress, at: Date())
            rates[id] = rate
            j.secondsLeft = j.state == .running ? rate.secondsLeft(fraction: j.progress, now: Date()) : nil
        }
        // Rows redraw on a visible change only: a chunk is not a reason to rebuild the lists.
        if j != items[i], abs(j.progress - items[i].progress) >= 0.002 || j.state != items[i].state || j.detail != items[i].detail
            || j.secondsLeft != items[i].secondsLeft { items[i] = j }
    }

    func finish(_ id: String, note: String? = nil, outputPath: String? = nil) {
        guard let i = items.firstIndex(where: { $0.id == id }), items[i].isActive else { return }
        items[i].state = .done
        items[i].progress = 1
        items[i].secondsLeft = nil
        items[i].detail = nil
        items[i].finishedAt = Date()
        items[i].canPause = false; items[i].canCancel = false; items[i].canRetry = false
        if let note { items[i].note = note }
        if let outputPath { items[i].outputPath = outputPath }
        controls[id] = nil; rates[id] = nil; retryCounts[id] = nil
        announce(id, outcome: .done)
        trimAndSave()
        schedule()
    }

    func fail(_ id: String, reason: String, network: Bool = false) {
        guard let i = items.firstIndex(where: { $0.id == id }), items[i].isActive else { return }
        items[i].state = .failed
        items[i].detail = reason
        items[i].secondsLeft = nil
        items[i].failedForNetwork = network
        items[i].finishedAt = Date()
        items[i].canPause = false
        // The retry closure stays: "Try again" needs it.
        items[i].canRetry = controls[id]?.retry != nil
        rates[id] = nil
        // A network failure the centre will retry by itself is not worth a banner yet.
        if !(network && !NetworkPathWatch.shared.isOnline && items[i].autoRetries < JobRetryRules.maxAutoRetries) {
            announce(id, outcome: .failed)
        }
        schedule()
    }

    /// The job ended some other way (cancelled): it leaves the lists.
    func remove(_ id: String) {
        items.removeAll { $0.id == id }
        controls[id] = nil; rates[id] = nil
        schedule()
    }

    // MARK: Steering (the buttons)

    func pause(_ id: String) {
        guard let c = controls[id], let pause = c.pause, item(id)?.state == .running else { return }
        pause()
        update(id, state: .paused, detail: .some("Pausing after this file"))
    }

    func resume(_ id: String) {
        guard let c = controls[id], let resume = c.resume, item(id)?.state == .paused else { return }
        resume()
        update(id, state: .running, detail: .some(nil))
    }

    func cancel(_ id: String) {
        guard let c = controls[id] else { remove(id); return }
        c.cancel?()
        // A running job answers by ending itself (remove); a queued one has not started, so it goes now.
        if item(id)?.state == .queued || item(id)?.state == .failed { remove(id) }
    }

    func retry(_ id: String) {
        guard let retry = controls[id]?.retry, let j = item(id), j.state == .failed else { return }
        retryCounts[id] = j.autoRetries
        remove(id)
        retry()
    }

    func dismiss(_ id: String) {
        guard item(id)?.state == .failed else { return }
        remove(id)
    }

    func open(_ id: String) {
        if let c = controls[id], let open = c.open { open(); return }
        guard let j = item(id) else { return }
        JobOpener.open(sessionPath: j.sessionPath)
    }

    func reveal(_ id: String) {
        guard let j = item(id) else { return }
        JobOpener.reveal(outputPath: j.outputPath, sessionPath: j.sessionPath)
    }

    // MARK: Queue

    private func schedule() {
        for id in JobQueueRules.toStart(items) {
            guard let i = items.firstIndex(where: { $0.id == id }) else { continue }
            items[i].state = .running
            items[i].detail = nil
            let start = controls[id]?.start
            controls[id]?.start = nil
            start?()
        }
        // A job still waiting says why.
        for i in items.indices where items[i].state == .queued && !items[i].held && items[i].detail == nil {
            items[i].detail = "Waiting for the other job"
        }
    }

    // MARK: Network

    private func networkCameBack() {
        for j in items where JobRetryRules.shouldAutoRetry(j, online: true) {
            guard let i = items.firstIndex(where: { $0.id == j.id }) else { continue }
            items[i].autoRetries += 1
            retry(j.id)
            retryCounts[j.id] = j.autoRetries + 1
        }
    }

    // MARK: Telling people

    private func announce(_ id: String, outcome: JobOutcome) {
        guard let i = items.firstIndex(where: { $0.id == id }) else { return }
        let job = items[i]
        let decision = JobNotificationRules.decide(kind: job.kind, outcome: outcome, alreadyNotified: job.notified,
                                                   appActive: NSApp.isActive, viewingSession: Self.viewing(job.sessionPath),
                                                   quietSuccess: job.quietSuccess)
        guard decision != .none else { return }
        items[i].notified = true
        switch decision {
        case .banner:
            JobNotifier.shared.post(job, outcome: outcome)
        case .toast:
            if outcome == .failed && job.ownsFailureToast { return }
            ToastController.show(JobNotificationRules.toastLine(job, outcome: outcome),
                                 detail: outcome == .failed ? job.detail : job.note,
                                 kind: outcome == .done ? .success : .failure)
        case .none:
            break
        }
    }

    /// The main window is up on that session's page (its page, its editor or its report).
    static func viewing(_ sessionPath: String?) -> Bool {
        guard let sessionPath, let c = CoordinatorController.shared, NSApp.isActive else { return false }
        switch c.mainPage {
        case .detail(let p), .editor(let p), .report(let p): return p == sessionPath
        default: return false
        }
    }

    // MARK: Keeping

    private func trimAndSave() {
        // Only the last few finished stay; older ones leave the list.
        let keep = Set(JobActivityRules.recentlyFinished(items).map(\.id))
        items.removeAll { $0.state == .done && !keep.contains($0.id) }
        let entries = JobHistoryRules.entries(from: items)
        try? FileManager.default.createDirectory(at: historyURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let d = try? JSONEncoder().encode(entries) { try? d.write(to: historyURL, options: .atomic) }
    }

    // MARK: Quit

    /// Asks before quitting with jobs running. True: go on.
    func confirmQuit(systemEnding: Bool) -> Bool {
        let n = quitCount
        guard n > 0, !systemEnding else { return true }
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = JobQuitRules.title(running: n)
        alert.informativeText = JobQuitRules.message(items)
        alert.alertStyle = .warning
        alert.addButton(withTitle: "Quit Anyway")
        alert.addButton(withTitle: "Keep Running")
        return alert.runModal() == .alertFirstButtonReturn
    }
}

// MARK: - Opening

@MainActor
enum JobOpener {
    static func open(sessionPath: String?) {
        guard let c = CoordinatorController.shared else { return }
        NSApp.activate(ignoringOtherApps: true)
        if let sessionPath { c.mainPage = .detail(sessionPath) } else { c.mainPage = .sessions }
        c.mainWindowOpenedOnPurpose()
        SwiftUIActions.openWindow?(id: "main")
        c.showMainWindow()
    }

    static func reveal(outputPath: String?, sessionPath: String?) {
        if let outputPath { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: outputPath)]) }
        else if let sessionPath { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: sessionPath)]) }
    }
}

// MARK: - Notifications

/// System banners for a job's end, with their buttons. Asks for permission on the first one (next to the work that needs it).
@MainActor
final class JobNotifier: NSObject, UNUserNotificationCenterDelegate {
    static let shared = JobNotifier()
    private static let doneCategory = "greenroom.job.done"
    private static let failedCategory = "greenroom.job.failed"

    func install() {
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        func action(_ a: JobNotificationRules.Action, _ title: String) -> UNNotificationAction {
            UNNotificationAction(identifier: a.rawValue, title: title, options: a == .retry ? [] : [.foreground])
        }
        center.setNotificationCategories([
            UNNotificationCategory(identifier: Self.doneCategory,
                                   actions: [action(.open, "Open"), action(.reveal, "Show in Finder")],
                                   intentIdentifiers: []),
            UNNotificationCategory(identifier: Self.failedCategory, actions: [action(.retry, "Try again")], intentIdentifiers: []),
            PlanNotice.categoryDefinition,   // crew invites: "<title> starts in 10 minutes" with Start
        ])
    }

    func post(_ job: JobItem, outcome: JobOutcome) {
        let content = UNMutableNotificationContent()
        content.title = JobNotificationRules.title(job, outcome: outcome)
        content.body = JobNotificationRules.body(job, outcome: outcome)
        content.threadIdentifier = JobNotificationRules.thread(job)
        content.categoryIdentifier = outcome == .done ? Self.doneCategory : Self.failedCategory
        // Active, not time-sensitive: a Focus holds it back like any other banner.
        content.interruptionLevel = .active
        content.userInfo = ["job": job.id, "session": job.sessionPath ?? "", "output": job.outputPath ?? ""]
        let request = UNNotificationRequest(identifier: JobNotificationRules.requestID(job, outcome: outcome), content: content, trigger: nil)
        let center = UNUserNotificationCenter.current()
        center.getNotificationSettings { settings in
            switch settings.authorizationStatus {
            case .notDetermined:
                center.requestAuthorization(options: [.alert]) { granted, _ in if granted { center.add(request) } }
            case .authorized, .provisional:
                center.add(request)
            default:
                break
            }
        }
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .list]
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        let info = response.notification.request.content.userInfo
        if let plan = info["plan"] as? String {
            let action = response.actionIdentifier
            await MainActor.run { PlanNotice.received(plan: plan, action: action) }
            return
        }
        let id = info["job"] as? String ?? ""
        let session = (info["session"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        let output = (info["output"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        let action = response.actionIdentifier
        await MainActor.run {
            switch action {
            case JobNotificationRules.Action.retry.rawValue: JobCenter.shared.retry(id)
            case JobNotificationRules.Action.reveal.rawValue: JobOpener.reveal(outputPath: output, sessionPath: session)
            default: JobOpener.open(sessionPath: session)   // Open, or a click on the banner itself
            }
        }
    }
}
