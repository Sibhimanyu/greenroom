//
//  RecordPermissionRules.swift
//  Greenroom
//
//  Recording as a participant (docs/specs/studio-recording.md, R16). Zoom hands raw
//  audio and video to the host, a co-host and anyone the host lets "record local
//  files". Anyone else asks with requestLocalRecordingPrivilege and the host answers.
//  This is the small state machine behind that: what is known, whether to send the
//  ask, whether the feeds may run, and the one sentence to show. Foundation only (the
//  tests compile this file as it is); the Zoom side and the coordinator feed it
//  events and act on what it says.
//

import Foundation

struct RecordPermissionRules: Equatable {

    enum State: Equatable {
        /// Nothing needs Zoom's raw data right now.
        case notNeeded
        /// Raw data may flow: host, co-host, or the host said yes.
        case allowed
        /// The ask is out; waiting for the host.
        case asking
        /// The host said no, or took it away. Asking again is up to the person.
        case refused
        /// Zoom does not let this account ask.
        case unsupported
    }

    enum Role: Equatable { case host, cohost, participant }

    enum Event: Equatable {
        case needChanged(Bool)
        case roleChanged(Role)
        /// What `canStartRawRecording` says.
        case canStart(Bool)
        /// What `isSupportRequestLocalRecordingPrivilege` says.
        case supportAsk(Bool)
        case privilegeGranted
        case privilegeDenied
        case privilegeRevoked
        case askAgainTapped(Date)
    }

    /// What the caller has to do after an event.
    struct Outcome: Equatable {
        /// Call `requestLocalRecordingPrivilege` now.
        var requestPrivilege = false
    }

    // MARK: Words (R16.2, R16.4, R16.5)

    static let waitingSentence = "Waiting for the host to allow recording."
    static let refusedSentence = "The host did not allow recording, so only your own picture and sound are recorded."
    static let revokedSentence = "The host took recording permission away, so only your own picture and sound are recorded."
    /// R16.4: no more than one ask a minute.
    static let askAgainInterval: TimeInterval = 60

    // MARK: What is known

    private var needed = false
    private var role: Role?
    private var canStart: Bool?
    private var supportAsk: Bool?
    private var granted = false
    private var denied = false
    private var revoked = false
    private var requested = false
    private var lastAsk: Date?

    // MARK: Reading it

    var state: State {
        guard needed else { return .notNeeded }
        if role == .host || role == .cohost { return .allowed }
        if canStart == true || granted { return .allowed }
        if revoked || denied { return .refused }
        if supportAsk == false && canStart == false { return .unsupported }
        return .asking
    }

    /// The audio feed, the people feed and the voices may run.
    var feedsMayRun: Bool { state == .allowed }

    /// The one sentence for the panel and the island; nil when there is nothing to say.
    var sentence: String? {
        switch state {
        case .asking: return Self.waitingSentence
        case .refused: return revoked ? Self.revokedSentence : Self.refusedSentence
        case .unsupported: return Self.refusedSentence
        case .notNeeded, .allowed: return nil
        }
    }

    /// The panel shows an Ask again button (greyed inside the minute).
    var offersAskAgain: Bool { state == .refused && supportAsk != false }

    /// The panel's Ask again button can be pressed: refused, Zoom lets us ask, and a minute since the last ask.
    func canAskAgain(now: Date) -> Bool {
        guard state == .refused, supportAsk != false else { return false }
        guard let lastAsk else { return true }
        return now.timeIntervalSince(lastAsk) >= Self.askAgainInterval
    }

    /// The first ask went out at this time (the Ask again minute runs from it).
    mutating func noteAsked(at time: Date) { lastAsk = time }

    // MARK: Events

    @discardableResult
    mutating func apply(_ event: Event) -> Outcome {
        var out = Outcome()
        switch event {
        case .needChanged(let on):
            if !on { granted = false; denied = false; revoked = false; requested = false }
            needed = on
        case .roleChanged(let next):
            if next == .participant && (role == .host || role == .cohost) { requested = false }
            role = next
        case .canStart(let ok): canStart = ok
        case .supportAsk(let ok): supportAsk = ok
        case .privilegeGranted:
            granted = true; denied = false; revoked = false
        case .privilegeDenied:
            if state == .asking { denied = true }
        case .privilegeRevoked:
            if state == .allowed && role != .host && role != .cohost {
                granted = false; canStart = false; revoked = true
            }
        case .askAgainTapped(let now):
            if canAskAgain(now: now) {
                denied = false; revoked = false; requested = true; lastAsk = now
                out.requestPrivilege = true
            }
        }
        // The first ask: a participant who needs raw data, may not have it, and may ask.
        if state == .asking, canStart == false, supportAsk == true, !requested {
            requested = true
            out.requestPrivilege = true
        }
        return out
    }
}
