//
//  RawDataRules.swift
//  Greenroom
//
//  The pure decisions behind Zoom's raw data for the people feed (docs/specs/studio-recording.md,
//  R28). Foundation only, so the test target compiles this file as it is.
//
//  - `RawRecordingLedger`: who needs Zoom's raw recording (the meeting audio feed, the people video
//    feed) and when it is really started and stopped. One owner, so one feed stopping never kills the other.
//  - `SubscribeRetry`: a refused subscribe is retried quickly a few times, then slowly, and never
//    given up for good; a trigger (raw recording came on, the camera came on) starts it over.
//  - `ShareReconcile`: the shares Zoom lists now against the ones we know of, so a share whose
//    event never came is still found.
//
import Foundation

// Spec: studio-recording R28.1
enum RawRecordingHolder: Hashable { case audio, video }

struct RawRecordingLedger: Equatable {
    enum Step: Equatable { case start, stop, none }

    private(set) var holders: Set<RawRecordingHolder> = []
    private(set) var running = false

    func holds(_ holder: RawRecordingHolder) -> Bool { holders.contains(holder) }

    /// `.start` when nothing runs yet: the caller asks Zoom, then says `started()` or `startFailed`.
    mutating func acquire(_ holder: RawRecordingHolder) -> Step {
        holders.insert(holder)
        return running ? .none : .start
    }

    mutating func started() { running = true }

    /// Zoom would not start it: nobody holds what is not running.
    mutating func startFailed(_ holder: RawRecordingHolder) { holders.remove(holder) }

    /// `.stop` only when this was the last holder of a running raw recording.
    mutating func release(_ holder: RawRecordingHolder) -> Step {
        guard holders.remove(holder) != nil else { return .none }
        return holders.isEmpty && running ? .stop : .none
    }

    mutating func stopped() { running = false }

    /// The meeting ended: Zoom ends the raw recording with it.
    mutating func reset() { holders = []; running = false }
}

// Spec: studio-recording R28.2
struct SubscribeRetry: Equatable {
    /// Quick retries (8 s apart) before the slow schedule, as R6.3 had it.
    static let quickRetries = 3
    static let quickWait: Double = 8
    static let slowWaitCap: Double = 60

    private(set) var failures = 0
    private(set) var lastWhy: String?
    private var reported = false

    struct Verdict: Equatable {
        /// Seconds to wait before asking again.
        var wait: Double
        /// Say it in the log: the reason changed, or the schedule just went slow.
        var logIt: Bool
        /// Tell the owner of the feed, once, until a subscribe succeeds.
        var reportRefusal: Bool
    }

    mutating func failed(why: String) -> Verdict {
        failures += 1
        let wait: Double
        if failures <= Self.quickRetries {
            wait = Self.quickWait
        } else {
            let doublings = min(failures - Self.quickRetries, 10)
            wait = min(Self.slowWaitCap, Self.quickWait * Double(1 << doublings))
        }
        let log = why != lastWhy || failures == Self.quickRetries + 1
        lastWhy = why
        let report = failures == Self.quickRetries + 1 && !reported
        if report { reported = true }
        return Verdict(wait: wait, logIt: log, reportRefusal: report)
    }

    /// True when this was refused before (so a "got it" line is worth writing).
    mutating func succeeded() -> Bool {
        let was = failures > 0
        failures = 0; lastWhy = nil; reported = false
        return was
    }

    /// Something changed that may let it through (raw recording on, the camera on): start the quick
    /// schedule over. True only when something was being retried.
    mutating func trigger() -> Bool {
        guard failures > 0 else { return false }
        failures = 0
        return true
    }
}

// Spec: studio-recording R28.3
enum ShareReconcile {
    struct Live: Equatable {
        var source: UInt32
        var user: UInt32
    }

    /// What began and what ended between the sources we know and the ones Zoom lists now. Our own
    /// shares are left out (`myself`): they are not someone else's.
    static func diff(known: Set<UInt32>, live: [Live], myself: UInt32?) -> (began: [Live], ended: [UInt32]) {
        let others = live.filter { $0.user != myself }
        let liveSources = Set(others.map(\.source))
        let began = others.filter { !known.contains($0.source) }
        let ended = known.subtracting(liveSources).sorted()
        return (began, ended)
    }
}
