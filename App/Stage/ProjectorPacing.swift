//
//  ProjectorPacing.swift
//  Greenroom
//
//  The pure decisions behind "the Projector shows the screen at up to 60 fps; the recording stays at 30"
//  (docs/specs/stage-webrtc.md S18, studio-recording.md R54.8). Foundation only, so the test target takes it.
//
//   - `targetFPS`: what the presenter page is asked to send. 60 only while the Projector is open, and only on a
//     connection that is great (or not yet judged); the check's "ok" and "weak" stay at 30. Mirrors the page's
//     `Rules.targetFps`.
//   - `decide`: when the Projector draws. It draws on arrival of a new screen picture, at most 60 times a second,
//     plus a slow fallback so a card or placeholder still refreshes. A still picture draws nothing in between.
//   - `captureFPS`: the owner's own screen is captured at up to 60 only while the Projector is open.
//
import Foundation

enum ProjectorPacing {
    static let fastFPS = 60
    static let normalFPS = 30
    /// The fastest the Projector redraws (a hair under 1/60 s so a 60 Hz source is never held back a whole frame).
    static let minInterval: TimeInterval = 1.0 / 60 - 0.001
    /// With no new picture at all, the Projector still redraws this often (cards, placeholders, a stale-share check).
    static let fallbackInterval: TimeInterval = 0.5
    /// Greenroom Rooms: a room's audience screen draws this often while something on it moves (a fade, the share
    /// gliding, a camera on the page). Never used without a room.
    static let movingInterval: TimeInterval = 1.0 / 30 - 0.001

    /// The frame rate the Mac asks the presenter page for (the `fps` of `caps`).
    /// `room`: Greenroom Rooms draws its audience screen 30 times a second at most, so more is never asked for.
    static func targetFPS(projectorOpen: Bool, verdict: ConnectionCheckRules.Verdict?, room: Bool = false) -> Int {
        guard projectorOpen, !room else { return normalFPS }
        guard let verdict else { return fastFPS }   // not judged yet: the page's own ladder steps down if the link cannot take it
        return verdict == .great ? fastFPS : normalFPS
    }

    /// The rate of the owner's own screen capture. The program and the recording read it at their own 30.
    static func captureFPS(projectorOpen: Bool, room: Bool = false) -> Int { projectorOpen && !room ? fastFPS : normalFPS }

    enum Decision: Equatable {
        /// Draw now.
        case now
        /// A picture is waiting but it is too soon: draw after this many seconds.
        case wait(TimeInterval)
        /// Nothing to do until the next arrival or the fallback.
        case idle
    }

    /// `arrived`: a new screen picture has come since the last draw. `lastDraw` and `now` are on one clock (seconds).
    /// `room`: a room's audience screen is drawn 30 times a second at most, whatever arrives.
    static func decide(now: TimeInterval, lastDraw: TimeInterval?, arrived: Bool, moving: Bool = false,
                       room: Bool = false) -> Decision {
        guard let lastDraw else { return .now }
        let since = now - lastDraw
        let soonest = room ? movingInterval : minInterval
        if arrived { return since >= soonest ? .now : .wait(soonest - since) }
        if moving { return since >= movingInterval ? .now : .wait(movingInterval - since) }
        return since >= fallbackInterval ? .now : .idle
    }
}

/// Greenroom Rooms: what the log says of the audience screen while it is on. Numbers only.
struct AudienceScreenMeter {
    static let first: TimeInterval = 2
    static let every: TimeInterval = 60
    private var since: TimeInterval?
    private var due: TimeInterval = 0
    private var frames = 0
    private var ages: [TimeInterval] = []

    /// One picture drawn. `age` is how long ago its shared screen came in, when it was drawn for a new one.
    mutating func drew(at now: TimeInterval, age: TimeInterval?) -> String? {
        guard let from = since else { since = now; due = now + Self.first; return nil }
        frames += 1
        if let age { ages.append(age) }
        guard now >= due else { return nil }
        let rate = Double(frames) / max(now - from, 0.001)
        let picture = ages.isEmpty ? "no new shared picture" :
            "shared picture \(Int((ages.reduce(0, +) / Double(ages.count) * 1000).rounded())) ms old (most \(Int((ages.max()! * 1000).rounded())) ms)"
        since = now; due = now + Self.every; frames = 0; ages = []
        return "Audience screen: \(Int(rate.rounded())) frames a second, \(picture)."
    }
}
