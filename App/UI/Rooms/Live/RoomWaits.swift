//
//  RoomWaits.swift
//  Greenroom Rooms
//
//  What a person sits through, timed for the session log: one line when a wait starts, one when what they waited
//  for is there. Names and milliseconds only. A wait that never ends leaves its first line.
//

import Foundation

final class RoomWaits {
    enum Wait: String {
        case open = "open room to usable"
        case presenterCode = "Add presenter to code"
        case helperCode = "helpers page to code"
        case share = "Share to the bar"
        case record = "Record to recording"
        case listed = "Stop to saved"
        case close = "End the room to Home"
        case watch = "open recording to ready to play"
        case wake = "service woken"
    }

    /// Set by the store; nothing is said without it (tests of other things).
    var log: (String) -> Void = { _ in }
    var now: () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }
    /// Hears each wait that starts: the stall watcher names what was being done.
    var started: (Wait) -> Void = { _ in }

    private var began: [Wait: TimeInterval] = [:]
    private var launched = false

    /// Starts again if it is running, unless `onlyIfIdle`: then the first press is the one that counts.
    func begin(_ wait: Wait, onlyIfIdle: Bool = false, note: String = "") {
        if onlyIfIdle && began[wait] != nil { return }
        began[wait] = now()
        started(wait)
        log("Wait: \(wait.rawValue) started\(note.isEmpty ? "" : " (\(note))").")
    }

    /// Nothing when it was not started.
    func end(_ wait: Wait, _ outcome: String = "") {
        guard let from = began.removeValue(forKey: wait) else { return }
        log(Self.line(wait.rawValue + (outcome.isEmpty ? "" : ", \(outcome)"), now() - from))
    }

    func drop(_ wait: Wait) { began[wait] = nil }

    /// The room went: what was waited for in it will not come.
    func leftRoom() { [.open, .presenterCode, .helperCode, .share, .record, .listed].forEach(drop) }

    /// One that was timed elsewhere.
    func say(_ wait: Wait, seconds: TimeInterval, _ outcome: String = "") {
        log(Self.line(wait.rawValue + (outcome.isEmpty ? "" : ", \(outcome)"), seconds))
    }

    /// The app to its first page, once a run.
    func home(launchedAt: Date?, at: Date = Date()) {
        guard !launched, let launchedAt else { return }
        launched = true
        if let steps = StartSteps.shared.line(since: launchedAt, home: at) { log(steps) }
        log(Self.line("app start to Home", at.timeIntervalSince(launchedAt)))
    }

    private static func line(_ what: String, _ seconds: TimeInterval) -> String {
        "Wait: \(what), \(Int((seconds * 1000).rounded())) ms."
    }
}

/// What waits until Home is on the screen.
enum RoomStartOrder {
    /// Past the opening\u{2019}s 2.8 seconds: the call client holds the main thread for about a third of a second as it
    /// comes up, which stopped the picture while it was still moving.
    static let callClient: Duration = .milliseconds(3200)
}
