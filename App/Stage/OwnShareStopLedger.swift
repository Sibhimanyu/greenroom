//
//  OwnShareStopLedger.swift
//  Greenroom
//
//  Who ended the owner's Zoom share (studio-recording R90). Zoom reports "the share stopped" the same way
//  whoever caused it, so the one place that asks Zoom to stop writes the request here, and the report is
//  read against it: asked for -> expected, no warning; not asked for -> Zoom (or another sharer) did it.
//  Foundation only; the tests compile this file as it is.
//  Spec: studio-recording R90
//
import Foundation

struct OwnShareStopLedger: Equatable {
    /// How long a stop request waits for Zoom's "stopped" before it is forgotten (seconds).
    static let patience: TimeInterval = 10

    enum Ending: Equatable {
        /// The owner (any Greenroom control, the meeting ending) asked Zoom to stop it.
        case askedByOwner
        /// Zoom stopped it while someone else is sharing (their share started and ours had to give way).
        case takenByAnotherSharer
        /// Zoom stopped it on its own (the host, a lock, a failure).
        case endedByZoom

        var warns: Bool { self != .askedByOwner }

        /// The key `ChannelRules.refusalSentence(reason:)` reads; nil when nothing is said.
        var refusalKey: String? {
            switch self {
            case .askedByOwner: return nil
            case .takenByAnotherSharer: return "other-sharing"
            case .endedByZoom: return "ended"
            }
        }
    }

    private var requestedAt: TimeInterval?

    /// Greenroom is asking Zoom to stop the owner's share. Asking twice before the end is still one stop.
    mutating func stopRequested(now: TimeInterval) {
        if requestedAt == nil { requestedAt = now }
    }

    /// A share began: a request left over from before is not about it.
    mutating func shareStarted() { requestedAt = nil }

    /// Zoom reported the share stopped. Consumes the request.
    mutating func ended(now: TimeInterval, someoneElseSharing: Bool) -> Ending {
        defer { requestedAt = nil }
        if let at = requestedAt, now - at <= Self.patience { return .askedByOwner }
        return someoneElseSharing ? .takenByAnotherSharer : .endedByZoom
    }
}
