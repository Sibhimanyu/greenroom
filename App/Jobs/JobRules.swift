//
//  JobRules.swift
//  Greenroom
//
//  The pure half of the Activity centre (docs/specs/background-jobs.md): what a job is, which queued job may start,
//  the words for its progress and time left, who gets told when it ends, what the menu bar section lists and what the
//  quit question says. Foundation only, so the test target compiles it as it is. `JobCenter` holds the live list and
//  `JobViews` draws it; neither decides anything that is here.
//
import Foundation

// MARK: - What a job is

enum JobKind: String, Codable, CaseIterable, Equatable {
    /// A session folder going up to the person's WorkDrive (Save to cloud, Share, Update).
    case cloudUpload
    /// A small saved version going to the service. Quick; never waits behind a big upload.
    case versionUpload
    /// A cloud or shared session coming down to this Mac.
    case download
    case youtube
    /// An export of the editor's picture to a video file.
    case render
    /// A finished export going to the session's `renders/` folder in the owner's WorkDrive (W169). Carries on after a restart.
    case renderUpload
    /// A section's own short copy (sections.md SC18), cut on this Mac and sent to the session's `sections/` folder for a person who may see only that part.
    case sectionClip
    /// The video of a saved edit, made by itself for the people a session is shared with (workdrive-sharing.md SV1 to SV12).
    case sharedVideo

    var symbol: String {
        switch self {
        case .cloudUpload: return "icloud.and.arrow.up"
        case .versionUpload: return "clock.arrow.circlepath"
        case .download: return "icloud.and.arrow.down"
        case .youtube: return "play.rectangle"
        case .render: return "film"
        case .renderUpload: return "film.stack"
        case .sectionClip: return "scissors"
        case .sharedVideo: return "film"
        }
    }

    /// The lane a job queues in: one big job at a time in each (JobQueueRules).
    var lane: JobLane {
        switch self {
        case .cloudUpload: return .cloudUp
        case .versionUpload: return .versions
        case .download: return .cloudDown
        case .youtube: return .youtube
        case .render, .sharedVideo: return .render
        case .renderUpload: return .cloudUp
        case .sectionClip: return .cloudUp
        }
    }

    /// The one word the toolbar button says while it runs ("Uploading 69%").
    var shortVerb: String {
        switch self {
        case .cloudUpload, .youtube, .renderUpload: return "Uploading"
        case .versionUpload: return "Saving"
        case .download: return "Downloading"
        case .render: return "Exporting"
        case .sectionClip: return "Preparing"
        case .sharedVideo: return "Updating"
        }
    }

    /// What the job is doing, as the row says it while it runs.
    var activeVerb: String {
        switch self {
        case .cloudUpload: return "Saving to the cloud"
        case .versionUpload: return "Saving a version"
        case .download: return "Downloading"
        case .youtube: return "Uploading to YouTube"
        case .render: return "Exporting video"
        case .renderUpload: return "Sending the render to the session"
        case .sectionClip: return "Preparing"
        case .sharedVideo: return "Updating the shared video"
        }
    }
}

/// A destination (or the one renderer). Each lane runs `JobQueueRules.limit` big jobs at once.
enum JobLane: String, Equatable {
    case cloudUp, cloudDown, versions, youtube, render
}

enum JobState: String, Codable, Equatable {
    case queued, running, paused, failed, done
}

/// One job as the lists draw it. Plain values; the live controls (pause, cancel, ...) stay in `JobCenter`.
struct JobItem: Identifiable, Equatable {
    var id: String
    var kind: JobKind
    /// The session's name (what the person calls it).
    var title: String
    var state: JobState = .queued
    /// 0...1.
    var progress: Double = 0
    var bytesDone: Int64?
    var bytesTotal: Int64?
    /// Seconds left, when the estimate is trustworthy (JobRate).
    var secondsLeft: Double?
    /// Why it waits or paused, or why it failed, in plain words.
    var detail: String?
    /// The session folder the Open action goes to; also what groups notifications.
    var sessionPath: String?
    /// A file the job made (an exported video): Show in Finder points at it.
    var outputPath: String?
    /// A line after "done" ("The link is on your clipboard.").
    var note: String?
    var createdAt = Date()
    var finishedAt: Date?
    var canPause = false
    var canCancel = true
    var canRetry = false
    /// The failure was the network: the centre tries again by itself when the Mac is back online.
    var failedForNetwork = false
    /// How many times the centre already retried by itself.
    var autoRetries = 0
    /// The job shows its own failure message (YouTube's sign-in buttons), so the centre adds no in-app toast for it.
    var ownsFailureToast = false
    /// Queued but not to start yet, with `detail` saying why (a recording is on). It takes no place in its lane.
    var held = false
    /// Nobody is told when it works (the shared video that follows a save); a failure still speaks.
    var quietSuccess = false
    /// Notified once, ever (JobNotificationRules).
    var notified = false

    var isActive: Bool { state == .queued || state == .running || state == .paused }
}

// MARK: - Which queued job starts

enum JobQueueRules {
    /// Big jobs at once per lane. Version uploads are a few kilobytes, so they get a lane of their own: they run at once
    /// beside a big upload instead of waiting behind it.
    static func limit(_ lane: JobLane) -> Int {
        lane == .versions ? 4 : 1
    }

    /// The queued jobs that may start now, in the order they should. A lane's slots are taken by its running AND paused
    /// jobs (a paused upload keeps its place: the person asked for it to wait, not to let another one pass).
    static func toStart(_ items: [JobItem]) -> [String] {
        var used: [JobLane: Int] = [:]
        for item in items where item.state == .running || item.state == .paused { used[item.kind.lane, default: 0] += 1 }
        var out: [String] = []
        // First come, first served within a lane; version uploads ahead of everything else.
        let queued = items.filter { $0.state == .queued && !$0.held }
        let ordered = queued.filter { $0.kind == .versionUpload } + queued.filter { $0.kind != .versionUpload }
        for item in ordered {
            let lane = item.kind.lane
            if used[lane, default: 0] < limit(lane) {
                used[lane, default: 0] += 1
                out.append(item.id)
            }
        }
        return out
    }

    /// Where a new job waits: behind the jobs already queued in its lane, version uploads ahead of the big ones.
    static func insertIndex(for kind: JobKind, in items: [JobItem]) -> Int {
        guard kind == .versionUpload else { return items.count }
        return items.lastIndex { $0.kind == .versionUpload && $0.isActive }.map { $0 + 1 }
            ?? items.firstIndex { $0.state == .queued } ?? items.count
    }
}


// MARK: - Time left

/// A smoothed speed, so "time left" does not jump with every chunk. Feed it (time, fraction) samples.
struct JobRate: Equatable {
    private(set) var startedAt: Date?
    private var lastAt: Date?
    private var lastFraction = 0.0
    /// Fraction per second, smoothed.
    private(set) var perSecond = 0.0

    mutating func add(fraction: Double, at now: Date) {
        let f = min(max(fraction, 0), 1)
        if startedAt == nil { startedAt = now }
        if let lastAt, now.timeIntervalSince(lastAt) >= 0.5, f > lastFraction {
            let instant = (f - lastFraction) / now.timeIntervalSince(lastAt)
            perSecond = perSecond == 0 ? instant : perSecond * 0.7 + instant * 0.3
            self.lastAt = now
            lastFraction = f
        } else if lastAt == nil {
            lastAt = now
            lastFraction = f
        }
    }

    /// Nil until there is enough to say: at least 4 s of watching and a few percent done.
    func secondsLeft(fraction: Double, now: Date) -> Double? {
        guard let startedAt, perSecond > 0, fraction >= 0.03, fraction < 1,
              now.timeIntervalSince(startedAt) >= 4 else { return nil }
        return (1 - min(max(fraction, 0), 1)) / perSecond
    }
}

// MARK: - Words

enum JobTextRules {
    static func percent(_ fraction: Double) -> String { "\(Int((min(max(fraction, 0), 1) * 100).rounded(.down)))%" }

    /// "A few seconds left", "About 40 sec left", "About 3 min left", "About 1 hr 20 min left".
    static func timeLeft(_ seconds: Double) -> String {
        let s = max(0, seconds)
        if s < 10 { return "A few seconds left" }
        if s < 60 { return "About \(Int((s / 5).rounded()) * 5) sec left" }
        let minutes = Int((s / 60).rounded())
        if minutes < 60 { return "About \(max(1, minutes)) min left" }
        let h = minutes / 60, m = minutes % 60
        return m == 0 ? "About \(h) hr left" : "About \(h) hr \(m) min left"
    }

    /// "1.2 GB", "340 MB", "12 KB".
    static func bytes(_ n: Int64) -> String {
        let v = Double(max(0, n))
        if v >= 1_000_000_000 { return String(format: "%.1f GB", v / 1_000_000_000) }
        if v >= 1_000_000 { return "\(Int((v / 1_000_000).rounded())) MB" }
        return "\(Int((v / 1_000).rounded())) KB"
    }

    /// The second line of a row: "42% \u{B7} About 3 min left", "Waiting for the other upload", the failure's reason.
    static func statusLine(_ item: JobItem) -> String {
        switch item.state {
        case .queued:
            return item.detail ?? "Waiting for its turn"
        case .running:
            var parts = [percent(item.progress)]
            if let left = item.secondsLeft { parts.append(timeLeft(left)) }
            return parts.joined(separator: " \u{B7} ")
        case .paused:
            return item.detail ?? "Paused \u{B7} \(percent(item.progress))"
        case .failed:
            return item.detail ?? "Did not finish"
        case .done:
            return item.note ?? "Done"
        }
    }

    /// A row's second line: the verb, then the status ("Saving to the cloud \u{B7} 42% \u{B7} About 3 min left"). A failure says
    /// what failed and then why, on two lines; a finished one says when.
    static func rowLine(_ item: JobItem, now: Date) -> String {
        switch item.state {
        case .failed: return failedVerb(item.kind) + "\n" + statusLine(item)
        case .done:
            return [doneVerb(item.kind), item.finishedAt.map { ago($0, now: now) }, item.note].compactMap { $0 }.joined(separator: " \u{B7} ")
        case .queued: return item.kind.activeVerb + " \u{B7} " + statusLine(item)
        default: return item.kind.activeVerb + " \u{B7} " + statusLine(item)
        }
    }

    /// The first line: what it is doing and to what ("Saving to the cloud \u{B7} Quarterly review").
    static func headline(_ item: JobItem) -> String {
        let verb: String
        switch item.state {
        case .done: verb = doneVerb(item.kind)
        case .failed: verb = failedVerb(item.kind)
        default: verb = item.kind.activeVerb
        }
        return item.title.isEmpty ? verb : "\(verb) \u{B7} \(item.title)"
    }

    static func doneVerb(_ kind: JobKind) -> String {
        switch kind {
        case .cloudUpload: return "Saved to the cloud"
        case .versionUpload: return "Version saved"
        case .download: return "Downloaded"
        case .youtube: return "Uploaded to YouTube"
        case .render: return "Export ready"
        case .renderUpload: return "Render sent to the session"
        case .sectionClip: return "Section ready"
        case .sharedVideo: return "Shared video updated"
        }
    }

    static func failedVerb(_ kind: JobKind) -> String {
        switch kind {
        case .cloudUpload: return "Could not save to the cloud"
        case .versionUpload: return "Could not save the version"
        case .download: return "Could not download"
        case .youtube: return "Could not upload to YouTube"
        case .render: return "Export failed"
        case .renderUpload: return "Could not send the render"
        case .sectionClip: return "Could not prepare the section"
        case .sharedVideo: return "Could not update the shared video"
        }
    }

    /// "5 min ago", for the finished list.
    static func ago(_ date: Date, now: Date) -> String {
        let s = max(0, now.timeIntervalSince(date))
        if s < 45 { return "Just now" }
        if s < 3600 { return "\(max(1, Int((s / 60).rounded()))) min ago" }
        if s < 86_400 { return "\(Int((s / 3600).rounded())) hr ago" }
        return "\(Int((s / 86_400).rounded())) d ago"
    }
}

// MARK: - What the menu and toolbar show

/// What the toolbar's Activity button draws: a picture, and words while there is something to say.
struct ActivityButtonLook: Equatable {
    var symbol: String
    var words: String?
    var failed = false
}

enum JobActivityRules {
    static let finishedLimit = 5
    /// Rows the menu popout draws before "and N more".
    static let menuRows = 4

    /// Running first, then paused, then waiting, then failed (until dismissed).
    static func activity(_ items: [JobItem]) -> [JobItem] {
        func rank(_ s: JobState) -> Int { s == .running ? 0 : s == .paused ? 1 : s == .queued ? 2 : 3 }
        return items.filter { $0.state != .done && $0.kind != .versionUpload }
            .enumerated().sorted { a, b in
                let ra = rank(a.element.state), rb = rank(b.element.state)
                return ra != rb ? ra < rb : a.offset < b.offset
            }.map(\.element)
    }

    /// The last few that finished, newest first. A version saved quietly is not worth a row.
    static func recentlyFinished(_ items: [JobItem]) -> [JobItem] {
        Array(items.filter { $0.state == .done && $0.kind != .versionUpload }
            .sorted { ($0.finishedAt ?? .distantPast) > ($1.finishedAt ?? .distantPast) }
            .prefix(finishedLimit))
    }

    /// Whether anything is worth showing (the menu's section, the toolbar button).
    static func hasActivity(_ items: [JobItem]) -> Bool { !activity(items).isEmpty }

    /// The menu bar icon's progress: nil with nothing running, else 0...1 over the running and paused jobs (by bytes when
    /// they are known, else by their fractions).
    static func iconFraction(_ items: [JobItem]) -> Double? {
        let live = items.filter { ($0.state == .running || $0.state == .paused) && $0.kind != .versionUpload }
        guard !live.isEmpty else { return nil }
        let known = live.compactMap { j -> (Double, Double)? in
            guard let t = j.bytesTotal, t > 0 else { return nil }
            return (Double(j.bytesDone ?? 0), Double(t))
        }
        if known.count == live.count {
            let total = known.reduce(0) { $0 + $1.1 }
            return min(1, known.reduce(0) { $0 + $1.0 } / total)
        }
        return min(1, live.reduce(0) { $0 + $1.progress } / Double(live.count))
    }

    /// The toolbar button (J6): it says what is happening in words, because an icon alone was not understood. Two kinds of
    /// job at once say how many. A failure keeps its triangle until dismissed. nil: nothing to show.
    static func buttonLook(_ items: [JobItem]) -> ActivityButtonLook? {
        let list = activity(items)
        let failed = list.contains { $0.state == .failed }
        let live = list.filter { $0.state == .running || $0.state == .paused }
        let warning = "exclamationmark.triangle"
        if let first = live.first {
            let percent = JobTextRules.percent(iconFraction(items) ?? 0)
            let same = Set(live.map(\.kind.shortVerb)).count == 1
            let verb = live.allSatisfy { $0.state == .paused } ? "Paused" : same ? first.kind.shortVerb : "\(live.count) running"
            return ActivityButtonLook(symbol: failed ? warning : first.kind.symbol,
                                      words: same || verb == "Paused" ? "\(verb) \(percent)" : "\(verb) \u{B7} \(percent)", failed: failed)
        }
        if failed { return ActivityButtonLook(symbol: warning, words: "Didn\u{2019}t finish", failed: true) }
        if let next = list.first { return ActivityButtonLook(symbol: next.kind.symbol, words: "Waiting") }
        return recentlyFinished(items).isEmpty ? nil : ActivityButtonLook(symbol: "checkmark.circle", words: nil)
    }

    /// The icon's spoken state.
    static func iconDescription(_ items: [JobItem]) -> String {
        let n = items.filter { $0.isActive && $0.kind != .versionUpload }.count
        return n == 0 ? "Greenroom" : n == 1 ? "Greenroom, 1 job running" : "Greenroom, \(n) jobs running"
    }

    /// "and 2 more" under the rows when the list is longer than the menu draws; nil otherwise.
    static func moreLine(total: Int) -> String? {
        total > menuRows ? "and \(total - menuRows) more" : nil
    }
}

// MARK: - Who is told

enum JobOutcome: Equatable {
    case done
    case failed
}

enum JobNoteDecision: Equatable {
    /// A system notification.
    case banner
    /// The app's own toast, because the person is looking at that session's page.
    case toast
    case none
}

enum JobNotificationRules {
    /// One per job, ever. A version saved quietly never speaks (a failed one is retried by itself). While Greenroom is in
    /// front on the page of that very session the person sees it happen, so a toast does the job; anywhere else a banner,
    /// which the system holds back during a Focus.
    static func decide(kind: JobKind, outcome: JobOutcome, alreadyNotified: Bool,
                       appActive: Bool, viewingSession: Bool, quietSuccess: Bool = false) -> JobNoteDecision {
        if alreadyNotified || kind == .versionUpload || (quietSuccess && outcome == .done) { return .none }
        if appActive && viewingSession { return .toast }
        return .banner
    }

    enum Action: String, Equatable { case open, reveal, retry }

    /// "Open" and "Show in Finder" after a success, "Try again" after a failure.
    static func actions(for item: JobItem, outcome: JobOutcome) -> [Action] {
        switch outcome {
        case .failed:
            return item.canRetry ? [.retry] : []
        case .done:
            var out: [Action] = []
            if item.sessionPath != nil { out.append(.open) }
            if item.outputPath != nil || item.sessionPath != nil { out.append(.reveal) }
            return out
        }
    }

    static func title(_ item: JobItem, outcome: JobOutcome) -> String {
        outcome == .done ? JobTextRules.doneVerb(item.kind) : JobTextRules.failedVerb(item.kind)
    }

    static func body(_ item: JobItem, outcome: JobOutcome) -> String {
        switch outcome {
        case .done: return [item.title, item.note].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " \u{2014} ")
        case .failed: return item.title.isEmpty ? (item.detail ?? "") : "\(item.title): \(item.detail ?? "it did not finish.")"
        }
    }

    /// The one-line in-app toast: "Saved to the cloud \u{B7} Quarterly review".
    static func toastLine(_ item: JobItem, outcome: JobOutcome) -> String {
        let t = title(item, outcome: outcome)
        return item.title.isEmpty ? t : "\(t) \u{B7} \(item.title)"
    }

    /// Notifications of one session stack together.
    static func thread(_ item: JobItem) -> String { item.sessionPath ?? item.id }

    /// One request id per job and outcome, so a second post replaces the first instead of adding to it.
    static func requestID(_ item: JobItem, outcome: JobOutcome) -> String { "job-\(item.id)-\(outcome == .done ? "done" : "failed")" }
}

// MARK: - Retry and quit

enum JobRetryRules {
    static let maxAutoRetries = 3

    /// A job that failed for the network tries again by itself when the Mac is back online, a few times.
    static func shouldAutoRetry(_ item: JobItem, online: Bool) -> Bool {
        online && item.state == .failed && item.failedForNetwork && item.canRetry && item.autoRetries < maxAutoRetries
    }
}

enum JobQuitRules {
    /// Jobs that make quitting a question: everything still going except quick version uploads.
    static func count(_ items: [JobItem]) -> Int {
        items.filter { $0.isActive && $0.kind != .versionUpload }.count
    }

    static func title(running n: Int) -> String {
        n == 1 ? "1 job is still running. Quit anyway?" : "\(n) jobs still running. Quit anyway?"
    }

    /// What quitting does to them: uploads to WorkDrive carry on from the last finished file next time.
    static func message(_ items: [JobItem]) -> String {
        func resumable(_ k: JobKind) -> Bool { k == .cloudUpload || k == .renderUpload || k == .sharedVideo }
        let resumes = items.contains { $0.isActive && resumable($0.kind) }
        let stops = items.contains { $0.isActive && !resumable($0.kind) && $0.kind != .versionUpload }
        switch (resumes, stops) {
        case (true, true): return "Uploads to the cloud carry on next time you open Greenroom. The rest stop and start again from the beginning."
        case (true, false): return "They carry on next time you open Greenroom."
        default: return "They stop, and you start them again from the beginning."
        }
    }
}

// MARK: - What is kept between launches

/// The finished list survives a restart; a running job is not kept here (a cloud upload resumes from its share record).
struct JobHistoryEntry: Codable, Equatable {
    var id: String
    var kind: JobKind
    var title: String
    var sessionPath: String?
    var outputPath: String?
    var note: String?
    var finishedAt: Date
}

enum JobHistoryRules {
    static func entries(from items: [JobItem]) -> [JobHistoryEntry] {
        JobActivityRules.recentlyFinished(items).map {
            JobHistoryEntry(id: $0.id, kind: $0.kind, title: $0.title, sessionPath: $0.sessionPath, outputPath: $0.outputPath,
                            note: $0.note, finishedAt: $0.finishedAt ?? Date())
        }
    }

    static func item(from e: JobHistoryEntry) -> JobItem {
        var i = JobItem(id: e.id, kind: e.kind, title: e.title, state: .done, progress: 1)
        i.sessionPath = e.sessionPath; i.outputPath = e.outputPath; i.note = e.note
        i.finishedAt = e.finishedAt; i.canCancel = false; i.notified = true
        return i
    }
}
