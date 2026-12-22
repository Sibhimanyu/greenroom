//
//  SessionFeedbackRules.swift
//
//  The session page's Feedback tab (owner, 2026-12-19): ONE section that holds both halves of "how did it go":
//  the written feedback (what Greenroom's analysis writes about the recording: Get feedback, its status, its
//  summary, the report, its settings) and the crew's feedback (timed notes from the host, operators and
//  moderators, formerly called Notes). Plain values and words only, so the tests and
//  scripts/render/session-feedback.sh can compile it without the coordinator.
//
import Foundation

/// Where the written feedback stands for the session on screen. A value copy of `SessionInspectorModel.Analyse`.
enum FeedbackWriting: Equatable {
    /// Why it cannot run here at all.
    case unavailable(String)
    /// `engine` names who does the work: "On this Mac", or the agent.
    case ready(engine: String)
    case running(step: String)
    /// Another session is being written about; one run at a time.
    case busy
    case analysed(engine: String, when: Date)
}

enum SessionFeedbackRules {
    static let writtenHeading = "Written feedback"
    static let crewHeading = "From the crew"
    static let busyLine = "Feedback is being written for another session."
    static let getButton = "Get feedback"
    static let againButton = "Get feedback again"
    static let reportButton = "Open the report"
    static let settingsButton = "Feedback settings\u{2026}"
    static let progressButton = "Show the steps"

    /// The line under "Written feedback" before a summary: who writes it, or why nobody can.
    static func statusLine(_ writing: FeedbackWriting) -> String {
        switch writing {
        case .unavailable(let why): return why
        case .ready(let engine): return "Not written yet. \(engine) writes it, from the recording and the crew\u{2019}s feedback."
        case .running(let step): return step
        case .busy: return busyLine
        case .analysed(let engine, _): return "Written by \(engine)"
        }
    }

    /// "None yet", "1 piece of feedback", "5 pieces of feedback".
    static func crewCount(_ n: Int) -> String {
        n == 0 ? "None yet" : n == 1 ? "1 piece of feedback" : "\(n) pieces of feedback"
    }
}
