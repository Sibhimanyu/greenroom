//
//  LogSeverityRules.swift
//  Greenroom
//
//  Which of Greenroom's own log lines are trouble. The session, video and menu
//  bar logs are files, not the unified log, so Heresay never saw them. Each
//  line is now also written to os.Logger (AppLog), and this rule decides the
//  level: trouble goes in at `.error`, which Heresay's black box collects,
//  everything else at `.info`, which only Console shows.
//
//  Pure: Foundation only, tested directly. Spec: docs/specs/crash-reports.md R1.
//
import Foundation

enum LogSeverity: Equatable {
    case problem
    case info
}

enum LogSeverityRules {
    /// Words that say something went wrong. Lowercase; the line is lowercased
    /// before it is looked at. Both apostrophes, because the app writes the
    /// curly one.
    static let markers: [String] = [
        "fail", "error", "refused", "couldn't", "couldn\u{2019}t", "could not",
        "can't", "can\u{2019}t", "cannot", "unable", "warning", "timed out",
        "timeout", "time out", "crash", "denied", "giving up", "not ended",
        "did not", "didn't", "didn\u{2019}t", "exception", "fatal", "abort"
    ]

    /// Phrases that contain a marker and mean the opposite. Taken out before
    /// the markers are looked for.
    static let benign: [String] = [
        "zoomsdkerror_success", "no error", "without error", "0 errors",
        "no frames were dropped"
    ]

    /// The status line prints "(error 101, end reason 0)" on every ordinary
    /// change. Only a different pair is news.
    private static let calmStatus = try! NSRegularExpression(
        pattern: #"\(error (?:0|101), end reason 0\)"#, options: [])

    static func severity(of line: String) -> LogSeverity {
        var text = line.lowercased()
        for phrase in benign { text = text.replacingOccurrences(of: phrase, with: " ") }
        text = calmStatus.stringByReplacingMatches(
            in: text, range: NSRange(text.startIndex..., in: text), withTemplate: " ")
        return markers.contains(where: { text.contains($0) }) ? .problem : .info
    }
}
