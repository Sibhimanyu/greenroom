//
//  CrashReportRules.swift
//  Greenroom
//
//  The decisions behind "Greenroom closed unexpectedly last time": whether the
//  last run ended badly, whether and when to ask about it, and the text that
//  goes to Heresay. All pure: the files are read, and the sheet shown, by
//  CrashReportCenter, which hands plain values to these.
//
//  Spec: docs/specs/crash-reports.md (R2 detection, R3 summary, R5 prompt).
//
import Foundation

// MARK: - The run marker

/// Written at launch and kept fresh while the app runs, deleted by the quit
/// path. One still on disk at the next launch means the last run did not quit.
struct RunMarker: Codable, Equatable {
    var launchedAt: Date
    var lastAlive: Date
    var version: String
    var build: String
    var pid: Int32
    var os: String

    /// Names this run, for "once per crash".
    var id: String { String(Int(launchedAt.timeIntervalSince1970)) }
}

enum RunMarkerRules {
    /// How often the running app touches its marker.
    static let heartbeat: TimeInterval = 60

    /// The marker left by a run that did not quit, or nil. Not a crash when the
    /// marker is this very process's, or when its process is still running
    /// (two copies of the app share the file).
    static func unfinishedRun(previous: RunMarker?, thisPid: Int32, isAlive: (Int32) -> Bool) -> RunMarker? {
        guard let previous, previous.pid != thisPid, !isAlive(previous.pid) else { return nil }
        return previous
    }

    /// An unanswered crash is forgotten after this long: the logs it points at
    /// have rolled on and the person has moved on.
    static let expiry: TimeInterval = 14 * 86_400

    /// The crash to keep asking about. A new unfinished run replaces an older
    /// one; one already answered, or too old, is dropped.
    static func pending(existing: RunMarker?, found: RunMarker?, answeredID: String?, now: Date) -> RunMarker? {
        for candidate in [found, existing] {
            guard let candidate, candidate.id != answeredID,
                  now.timeIntervalSince(candidate.lastAlive) < expiry else { continue }
            return candidate
        }
        return nil
    }
}

// MARK: - When to ask

struct CrashPromptContext: Equatable {
    var hasPending: Bool
    var onboardingShowing: Bool
    var mainWindowUp: Bool
    var meetingLive: Bool
    var askedThisLaunch: Bool
}

enum CrashPromptRules {
    /// After the main window is up, never during onboarding, never while a
    /// meeting or take is live, and once per launch.
    static func shouldAsk(_ c: CrashPromptContext) -> Bool {
        c.hasPending && c.mainWindowUp && !c.onboardingShowing && !c.meetingLive && !c.askedThisLaunch
    }

    static let title = "Greenroom closed unexpectedly last time."
    static let question = "Send a report so it can be fixed?"

    /// What the sheet says is in the report, in the words a person reads before
    /// pressing Send. Kept next to the summary rule so the two stay true together.
    static let included: [String] = [
        "The version of Greenroom and of macOS, and when it happened and how long it had been running.",
        "Whether a meeting or a recording was live, and which take file (not its folder name).",
        "How it crashed, from the report macOS wrote: the error, and the top of the stack.",
        "The last lines of Greenroom\u{2019}s own logs before it closed.",
    ]
    static let removed =
        "Names, meeting titles, emails, join links, passcodes and tokens are taken out of the log lines first. "
        + "Nothing you typed or said is in it, and no recording."
    static let heresayAdds =
        "Heresay adds what every report carries: the app version, your Mac and macOS, and the screens you had open in the last minutes."
}

/// Where the sheet is in sending.
enum CrashSendPhase: Equatable {
    case idle
    case sending
    case sent
    case failed(String)
}

// MARK: - Log lines

enum LogStamp {
    private static let withFraction: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()
    private static let plain = ISO8601DateFormatter()

    /// The time a log line starts with, or nil for a line without one.
    static func parse(_ line: String) -> Date? {
        guard let space = line.firstIndex(of: " ") else { return nil }
        let token = String(line[..<space])
        guard token.count >= 20, token.contains("T") else { return nil }
        return withFraction.date(from: token) ?? plain.date(from: token)
    }
}

enum LogSlice {
    /// The lines of one run, cut at its end, last `count` of them, each
    /// redacted and shortened. A line without a time stays where it is.
    static func tail(_ lines: [String], from start: Date, to end: Date, count: Int, maxLine: Int = 240) -> [String] {
        var kept: [String] = []
        for line in lines {
            if let at = LogStamp.parse(line) {
                if at < start.addingTimeInterval(-1) { continue }
                if at > end.addingTimeInterval(2) { break }
            }
            let safe = LogRedaction.redact(line)
            kept.append(safe.count > maxLine ? String(safe.prefix(maxLine)) + "\u{2026}" : safe)
        }
        return Array(kept.suffix(count))
    }
}

/// What was live when the run ended, read off the session log's own words.
struct RunState: Equatable {
    var meetingLive = false
    var recordingLive = false

    static func read(sessionLines: [String], from start: Date, to end: Date) -> RunState {
        var state = RunState()
        for line in sessionLines {
            guard let at = LogStamp.parse(line), at >= start.addingTimeInterval(-1), at <= end.addingTimeInterval(2) else { continue }
            if line.contains("Meeting is live") || line.contains("Meeting status: InMeeting") {
                state.meetingLive = true
            } else if line.contains("Meeting over") || line.contains("Meeting status: Ended") {
                state.meetingLive = false
            }
            if line.contains("Recording\u{2026} (") {
                state.recordingLive = true
            } else if ["Recording stopped", "Recording saved", "Recording kept", "Recording cancelled", "Recording failed"]
                        .contains(where: { line.contains($0) }) {
                state.recordingLive = false
            }
        }
        return state
    }
}

// MARK: - The summary

struct CrashSummaryInput {
    var run: RunMarker
    /// When this launch began: the logs are cut before it when there is no crash time.
    var nextLaunch: Date
    var digest: CrashDigest?
    var sessionLog: [String]
    var videoLog: [String]
    /// The newest take file written during the run (its file name only), if any.
    var takeFile: String?
}

enum CrashSummary {
    /// What the take recovery writes to the session log at launch
    /// (`CrashRecoveryRules.recoveredNote`; a test keeps the two equal).
    static let recoveredPhrase = "Recovered after the app stopped unexpectedly"

    static let sessionLines = 150
    static let videoLines = 80
    /// One report's text. Heresay's own sheet holds 2,000, so this goes through
    /// `Heresay.send`, which has no limit of its own; the server's is not known,
    /// so `compactCharacters` is the retry when it refuses this one.
    static let fullCharacters = 20_000
    static let compactCharacters = 4_000

    private static func utc(_ date: Date) -> String {
        let f = ISO8601DateFormatter()
        return f.string(from: date)
    }

    static func duration(_ seconds: TimeInterval) -> String {
        let s = max(0, Int(seconds.rounded()))
        if s < 60 { return "\(s) s" }
        if s < 3600 { return "\(s / 60) min \(s % 60) s" }
        return "\(s / 3600) h \((s % 3600) / 60) min"
    }

    static func build(_ input: CrashSummaryInput, maxCharacters: Int = fullCharacters) -> String {
        var sessionCount = sessionLines
        var videoCount = videoLines
        while true {
            let text = render(input, sessionCount: sessionCount, videoCount: videoCount)
            if text.count <= maxCharacters || (sessionCount <= 5 && videoCount <= 3) {
                return text.count <= maxCharacters ? text : String(text.prefix(maxCharacters))
            }
            sessionCount = max(5, sessionCount * 3 / 4)
            videoCount = max(3, videoCount * 3 / 4)
        }
    }

    private static func render(_ i: CrashSummaryInput, sessionCount: Int, videoCount: Int) -> String {
        let d = i.digest
        let end = d?.capturedAt ?? i.nextLaunch
        let state = RunState.read(sessionLines: i.sessionLog, from: i.run.launchedAt, to: end)
        var out: [String] = []
        out.append("Greenroom closed unexpectedly (sent from the crash prompt; names and links removed)")
        out.append("")
        let version = d?.appVersion ?? i.run.version
        let build = d?.build ?? i.run.build
        out.append("Version: \(version) (build \(build)), \(i.run.os)")
        out.append("Run started: \(utc(i.run.launchedAt))")
        if let at = d?.capturedAt {
            out.append("Crashed: \(utc(at)), \(duration(at.timeIntervalSince(i.run.launchedAt))) into the run")
        } else {
            out.append("No crash report from macOS was found (a force quit or a kill leaves none).")
            out.append("Last seen running: \(utc(i.run.lastAlive)), \(duration(i.run.lastAlive.timeIntervalSince(i.run.launchedAt))) into the run")
        }
        out.append("A meeting was live: \(state.meetingLive ? "yes" : "no")")
        if state.recordingLive {
            if let take = i.takeFile {
                out.append("A recording was in progress: yes. Take file \(take) (its folder name is left out). "
                           + "The recording is written in short pieces, so what was written plays; it was left as it is.")
            } else {
                out.append("A recording was in progress: yes. The take file could not be found. It is written in short pieces, so what was written plays; it was left as it is.")
            }
        } else {
            out.append("A recording was in progress: no")
        }
        // The launch-time take recovery says what it kept, a moment after this launch began.
        for line in i.sessionLog where line.contains(Self.recoveredPhrase) {
            guard let at = LogStamp.parse(line), at >= i.nextLaunch.addingTimeInterval(-1) else { continue }
            out.append("Take recovery at this launch: " + LogRedaction.redact(line.drop(while: { $0 != " " }).dropFirst().description))
        }

        if let d {
            out.append("")
            out.append("How it crashed:")
            let kind = [d.exceptionType, d.signal.map { "(\($0))" }].compactMap { $0 }.joined(separator: " ")
            if !kind.isEmpty { out.append("Exception: \(kind)") }
            if let t = d.termination { out.append("Termination: \(LogRedaction.redactMessage(t))") }
            for message in d.abortMessages { out.append("Message: \(LogRedaction.redactMessage(message))") }
            if let id = d.appImageUUID { out.append("Greenroom build id: \(id)") }
            if !d.frames.isEmpty {
                out.append("Crashed thread (\(d.crashedThread ?? "?")), top \(d.frames.count) frames:")
                // Symbols are code, not people; redacting them would eat long C++ names.
                out += d.frames.map { "  " + $0 }
            }
            if !d.exceptionFrames.isEmpty {
                out.append("Where the exception was thrown, top \(d.exceptionFrames.count) frames:")
                out += d.exceptionFrames.map { "  " + $0 }
            }
        }

        let session = LogSlice.tail(i.sessionLog, from: i.run.launchedAt, to: end, count: sessionCount)
        out.append("")
        out.append("Session log, last \(session.count) lines before the end of the run:")
        out += session.isEmpty ? ["  (none)"] : session
        let video = LogSlice.tail(i.videoLog, from: i.run.launchedAt, to: end, count: videoCount)
        out.append("")
        out.append("Video log, last \(video.count) lines before the end of the run:")
        out += video.isEmpty ? ["  (none)"] : video
        return out.joined(separator: "\n")
    }
}
