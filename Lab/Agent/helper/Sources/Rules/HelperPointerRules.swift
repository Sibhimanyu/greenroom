//
//  HelperPointerRules.swift
//
//  The observer's laser pointer (PROTOCOL.md 6.18): a soft dot with a short fading trail, and a ripple where they click.
//  It is only drawn: it never moves the tester's cursor and never clicks. One rule for the overlay on the tester's screen
//  (helper) and for the player's redraw of a take (host, compiled in place), so they fade alike. Times are seconds on any
//  monotonic clock; positions are 0 to 1 of the captured display. Foundation only.
//
import Foundation

struct PointerTrail: Equatable {
    /// The dot goes this long after the last position (cursor stopped or left the picture); the last part is the fade.
    static let idleSeconds = 1.0
    static let fadeSeconds = 0.3
    /// How long a position stays in the trail.
    static let trailSeconds = 0.35
    static let rippleSeconds = 0.6
    static let maxSamples = 64

    struct Sample: Equatable { var t: Double; var x: Double; var y: Double }

    private(set) var samples: [Sample] = []
    private(set) var ripples: [Sample] = []

    /// What to draw at a moment. `trail` is oldest first and ends at the dot.
    struct Frame: Equatable {
        struct Dot: Equatable { var x: Double; var y: Double; var alpha: Double }
        struct Ripple: Equatable { var x: Double; var y: Double; var progress: Double }
        var head: Dot?
        var trail: [Dot] = []
        var ripples: [Ripple] = []
        var isEmpty: Bool { head == nil && ripples.isEmpty }
    }

    mutating func move(x: Double, y: Double, at t: Double) {
        guard x.isFinite, y.isFinite else { return }
        // A jump after a pause starts a new trail: no line from where the pointer was a while ago.
        if let last = samples.last, t - last.t > Self.trailSeconds { samples = [] }
        samples.append(Sample(t: t, x: min(1, max(0, x)), y: min(1, max(0, y))))
        if samples.count > Self.maxSamples { samples.removeFirst(samples.count - Self.maxSamples) }
    }

    mutating func click(x: Double, y: Double, at t: Double) {
        guard x.isFinite, y.isFinite else { return }
        move(x: x, y: y, at: t)
        ripples.removeAll { t - $0.t >= Self.rippleSeconds }
        ripples.append(Sample(t: t, x: min(1, max(0, x)), y: min(1, max(0, y))))
    }

    /// The tool was turned off: gone at once.
    mutating func hide() { samples = []; ripples = [] }

    /// Full until the last `fadeSeconds` of `idleSeconds`, then straight down to nothing.
    static func opacity(age: Double) -> Double {
        if age < 0 { return 1 }
        return min(1, max(0, (idleSeconds - age) / fadeSeconds))
    }

    func frame(at now: Double) -> Frame {
        var f = Frame()
        f.ripples = ripples.compactMap { r in
            let p = (now - r.t) / Self.rippleSeconds
            return p >= 0 && p < 1 ? Frame.Ripple(x: r.x, y: r.y, progress: p) : nil
        }
        guard let last = samples.last else { return f }
        let alpha = Self.opacity(age: now - last.t)
        guard alpha > 0 else { return f }
        f.head = Frame.Dot(x: last.x, y: last.y, alpha: alpha)
        f.trail = samples.compactMap { s in
            let age = now - s.t
            guard age < Self.trailSeconds else { return nil }
            return Frame.Dot(x: s.x, y: s.y, alpha: alpha * min(1, max(0, 1 - age / Self.trailSeconds)))
        }
        return f
    }

    /// Whether anything is still on screen (the overlay stops its timer when not).
    func isVisible(at now: Double) -> Bool { !frame(at: now).isEmpty }
}
