//
//  StartSteps.swift
//  Greenroom Rooms
//
//  Where a start’s time goes, for the session log. Beside the log file, as it is the app’s and not a room’s:
//  the app and the engine say they were reached before any room store is made.
//

import Foundation

/// The steps of a start, each when it was first reached: one line with Home, to say where the time went. Fixed
/// words and milliseconds only.
final class StartSteps: @unchecked Sendable {   // lock-guarded
    static let shared = StartSteps()

    private let lock = NSLock()
    private var reached: [(name: String, at: Date)] = []

    func reach(_ name: StaticString, at: Date = Date()) {
        lock.lock(); defer { lock.unlock() }
        let name = "\(name)"
        if !reached.contains(where: { $0.name == name }) { reached.append((name, at)) }
    }

    /// "Wait: app start steps, app 310, engine 900, Home 2700 ms." Nil when nothing was reached.
    func line(since launch: Date, home: Date) -> String? {
        lock.lock(); defer { lock.unlock() }
        guard !reached.isEmpty else { return nil }
        let steps = (reached + [("Home", home)]).map { "\($0.name) \(Int(($0.at.timeIntervalSince(launch) * 1000).rounded()))" }
        return "Wait: app start steps, \(steps.joined(separator: ", ")) ms."
    }
}
