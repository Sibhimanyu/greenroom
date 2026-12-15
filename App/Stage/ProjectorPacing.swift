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

    /// The frame rate the Mac asks the presenter page for (the `fps` of `caps`).
    static func targetFPS(projectorOpen: Bool, verdict: ConnectionCheckRules.Verdict?) -> Int {
        guard projectorOpen else { return normalFPS }
        guard let verdict else { return fastFPS }   // not judged yet: the page's own ladder steps down if the link cannot take it
        return verdict == .great ? fastFPS : normalFPS
    }

    /// The rate of the owner's own screen capture. The program and the recording read it at their own 30.
    static func captureFPS(projectorOpen: Bool) -> Int { projectorOpen ? fastFPS : normalFPS }

    enum Decision: Equatable {
        /// Draw now.
        case now
        /// A picture is waiting but it is too soon: draw after this many seconds.
        case wait(TimeInterval)
        /// Nothing to do until the next arrival or the fallback.
        case idle
    }

    /// `arrived`: a new screen picture has come since the last draw. `lastDraw` and `now` are on one clock (seconds).
    static func decide(now: TimeInterval, lastDraw: TimeInterval?, arrived: Bool) -> Decision {
        guard let lastDraw else { return .now }
        let since = now - lastDraw
        if arrived { return since >= minInterval ? .now : .wait(minInterval - since) }
        return since >= fallbackInterval ? .now : .idle
    }
}
