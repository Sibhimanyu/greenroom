#if DEBUG
//
//  VideoProbeScript.swift
//  Greenroom (DEBUG only: never in a Release build)
//
//  The scripted scenarios of the live video probe (docs/specs/video-subscriptions.md,
//  Probe, P0 to P9). Pure values: what to make, ask and watch, with every gap written
//  down, so a test can check the whole run before the owner spends a meeting on it.
//
import CoreGraphics
import Foundation

/// One of the probe window's four places for a video element.
enum ProbeSlot: String, CaseIterable, Hashable, Comparable {
    case a, b, c, d
    static func < (l: ProbeSlot, r: ProbeSlot) -> Bool { l.rawValue < r.rawValue }
}

/// A resolution the probe asks for (`ZoomSDKVideoRenderResolution`).
enum ProbeTier: Int, Hashable {
    case p90 = 90, p180 = 180, p360 = 360, p720 = 720, p1080 = 1080
}

/// A slot's size in points.
struct ProbeSize: Equatable, Hashable {
    var width: CGFloat
    var height: CGFloat

    /// 16:9 at this height, rounded to whole points.
    static func wide(height: CGFloat) -> ProbeSize {
        ProbeSize(width: (height * 16 / 9).rounded(), height: height)
    }
}

/// One thing the probe does. Every SDK call is its own step, so its return code and
/// the callbacks after it can be told apart in the log.
enum ProbeStep: Equatable {
    /// createNormalVideoElement at this size, its view put in the slot (a visible window).
    case make(ProbeSlot, ProbeSize)
    /// `element.userid = the other person` (on macOS this subscribes).
    case setUser(ProbeSlot)
    case setResolution(ProbeSlot, ProbeTier)
    /// The slot and the element's view change size (`element.resize`).
    case resize(ProbeSlot, ProbeSize)
    /// An explicit `subscribeVideo(YES/NO)`.
    case subscribe(ProbeSlot, Bool)
    case show(ProbeSlot)
    /// subscribeVideo(NO), cleanVideoElement, view out of the window.
    case release(ProbeSlot)
    case wait(TimeInterval)
    /// Watch these slots for this long: a sample every second, then a verdict.
    case observe(Set<ProbeSlot>, TimeInterval)
    /// Pause until the owner presses Done; the text says what to ask the other person.
    case ask(String)
    /// Names the case that follows, for the log ("P2.h333").
    case note(String)
}

struct ProbeScenario: Equatable {
    var id: String
    var title: String
    var steps: [ProbeStep]
}

/// The probe window's video area and where each slot sits in it.
enum ProbeLayout {
    static let canvas = CGSize(width: 1220, height: 590)
    static let gap: CGFloat = 10

    /// Slots side by side in a, b, c, d order, top-aligned (y grows down), never overlapping.
    static func frames(_ sizes: [ProbeSlot: ProbeSize]) -> [ProbeSlot: CGRect] {
        var x: CGFloat = 0
        var out: [ProbeSlot: CGRect] = [:]
        for slot in ProbeSlot.allCases {
            guard let size = sizes[slot] else { continue }
            out[slot] = CGRect(x: x, y: 0, width: size.width, height: size.height)
            x += size.width + gap
        }
        return out
    }
}

enum VideoProbeScript {

    /// An ask is counted as this long when estimating the run.
    static let askSeconds: TimeInterval = 30

    static func estimatedSeconds(_ scenarios: [ProbeScenario]) -> TimeInterval {
        scenarios.flatMap(\.steps).reduce(0) { total, step in
            switch step {
            case .wait(let s), .observe(_, let s): return total + s
            case .ask: return total + askSeconds
            default: return total
            }
        } + Double(max(0, scenarios.count - 1)) * VideoProbeRunner.quietGap
    }

    // Sizes. 333 pt tall is the Active speaker view that was refused 2026-11-26;
    // 473 pt the one that drew 2026-11-25 (spec E3.3).
    static let small = ProbeSize.wide(height: 333)
    static let big = ProbeSize(width: 600, height: 473)
    static let largest = ProbeSize.wide(height: 560)
    static let tall = ProbeSize(width: 290, height: 480)

    /// Make, subscribe by userid, show: what every surface does today.
    private static func open(_ slot: ProbeSlot, _ size: ProbeSize) -> [ProbeStep] {
        [.make(slot, size), .setUser(slot), .show(slot)]
    }

    /// Open, wait 1.5 s, ask for `tier`, watch, release, rest.
    private static func ask(_ tier: ProbeTier, on size: ProbeSize, watch: TimeInterval = 6) -> [ProbeStep] {
        open(.a, size) + [.wait(1.5), .setResolution(.a, tier), .observe([.a], watch), .release(.a), .wait(4)]
    }

    static let scenarios: [ProbeScenario] = [
        ProbeScenario(id: "P0", title: "Get ready", steps: [
            .ask("Close every meeting view window and shrink the meeting to the Bar, so nothing else in Greenroom shows video. The other person keeps their camera on and their phone still. Press Done."),
            .note("baseline"),
            .wait(2),
        ]),

        // Rapid open and close of one element, slowest gap first. No setResolution.
        ProbeScenario(id: "P1", title: "Open and close quickly", steps:
            [8, 4, 2, 1, 0.5].flatMap { (gap: TimeInterval) -> [ProbeStep] in
                [.note("gap\(gap == 0.5 ? "0.5" : String(Int(gap)))")] + (0..<3).flatMap { _ in
                    open(.a, small) + [.observe([.a], 3), .release(.a), .wait(gap)]
                }
            } + [.wait(6)]
        ),

        // 720p asked 1.5 s after userid, on views of growing height (the E3.3 question),
        // then 360p on the refused size as the control.
        ProbeScenario(id: "P2", title: "720p on small and large views", steps:
            [180, 270, 333, 405, 473, 560].flatMap { (h: CGFloat) -> [ProbeStep] in
                [.note("h\(Int(h))")] + ask(.p720, on: .wide(height: h))
            } + [.note("h333-360p")] + ask(.p360, on: small)
        ),

        // Every tier on the small view, a change of tier on a live element, a resize.
        ProbeScenario(id: "P3", title: "Tiers, changes and resizes", steps:
            [.note("small-180p")] + ask(.p180, on: small)
            + [.note("small-1080p")] + ask(.p1080, on: small)
            + [.note("live-change")] + open(.a, largest) + [
                .observe([.a], 6),
                .setResolution(.a, .p360), .observe([.a], 6),
                .setResolution(.a, .p720), .observe([.a], 6),
                .setResolution(.a, .p180), .observe([.a], 6),
                .wait(0.5), .setResolution(.a, .p720), .observe([.a], 6),
                .release(.a), .wait(4),
            ]
            + [.note("resize")] + open(.a, small) + [
                .observe([.a], 4),
                .resize(.a, largest), .observe([.a], 6),
                .resize(.a, ProbeSize.wide(height: 270)), .observe([.a], 6),
                .release(.a), .wait(4),
            ]
        ),

        // The same person in two elements: one after the other, then both at once.
        ProbeScenario(id: "P4", title: "One person in two places", steps:
            [.note("second-later")] + open(.a, big) + [.observe([.a], 6)]
            + open(.b, small) + [.observe([.a, .b], 8), .release(.b), .observe([.a], 4), .release(.a), .wait(4)]
            + [.note("both-at-once"), .make(.a, big), .make(.b, small), .setUser(.a), .setUser(.b), .show(.a), .show(.b),
               .observe([.a, .b], 8), .release(.a), .release(.b), .wait(4)]
            + [.note("two-tiers")] + open(.a, big) + open(.b, small) + [
                .wait(1.5), .setResolution(.a, .p720), .wait(1), .setResolution(.b, .p360),
                .observe([.a, .b], 8), .release(.a), .release(.b), .wait(4),
            ]
        ),

        // N elements at 720p at once (one other person, so N elements of the same person),
        // then four at 360p.
        ProbeScenario(id: "P5", title: "Four elements at 720p", steps:
            [.note("720p-x4")]
            + ProbeSlot.allCases.flatMap { open($0, tall) + [.wait(1.5), .setResolution($0, .p720), .wait(0.5)] }
            + [.observe(Set(ProbeSlot.allCases), 8)] + ProbeSlot.allCases.map { .release($0) } + [.wait(5)]
            + [.note("360p-x4")]
            + ProbeSlot.allCases.flatMap { open($0, tall) + [.wait(1.5), .setResolution($0, .p360), .wait(0.5)] }
            + [.observe(Set(ProbeSlot.allCases), 8)] + ProbeSlot.allCases.map { .release($0) } + [.wait(5)]
        ),

        // The resolution set BEFORE userid, so the one subscribe is made at that tier.
        ProbeScenario(id: "P6", title: "Resolution before the user", steps:
            [ (ProbeTier.p720, small, "small-720p-first"), (.p360, small, "small-360p-first"), (.p360, largest, "large-360p-first") ]
            .flatMap { (tier, size, name) -> [ProbeStep] in
                [.note(name), .make(.a, size), .setResolution(.a, tier), .setUser(.a), .show(.a),
                 .observe([.a], 8), .release(.a), .wait(4)]
            }
        ),

        // Subscribe while the camera is off, then on (the 2026-11-25 20:18Z case).
        ProbeScenario(id: "P7", title: "Camera off, then on", steps: [
            .ask("Ask the other person to turn their camera OFF. Press Done when their camera is off."),
            .wait(3),
            .note("made-at-avatar"), .make(.a, big), .setUser(.a), .show(.a),
            .wait(1.5), .setResolution(.a, .p720), .observe([.a], 6),
            .ask("Ask them to turn their camera ON now. Press Done the moment they say it is on."),
            .observe([.a], 12),
            .note("fresh-while-flowing"), .make(.b, small), .setUser(.b), .show(.b), .observe([.a, .b], 8),
            .ask("Ask them to turn the camera OFF, wait five seconds, then turn it ON again. Press Done when it is back on."),
            .note("after-toggle"), .observe([.a, .b], 10),
            .release(.a), .release(.b), .wait(4),
        ]),

        // A refusal provoked the way E3.3 saw it, then asked again after a wait.
        ProbeScenario(id: "P8", title: "Asking again after a refusal", steps:
            [1, 4, 8, 16].flatMap { (w: TimeInterval) -> [ProbeStep] in
                [.note("wait\(Int(w))")] + open(.a, small) + [
                    .wait(1.5), .setResolution(.a, .p720), .wait(w), .setResolution(.a, .p720),
                    .observe([.a], 6), .release(.a), .wait(4),
                ]
            }
            + [.note("then-360p")] + open(.a, small) + [
                .wait(1.5), .setResolution(.a, .p720), .wait(4), .setResolution(.a, .p360),
                .observe([.a], 6), .release(.a), .wait(4),
            ]
            + [.note("fresh-element")] + open(.a, small) + [
                .wait(1.5), .setResolution(.a, .p720), .wait(2), .release(.a), .wait(1.5),
            ] + open(.a, small) + [.observe([.a], 6), .release(.a), .wait(4)]
        ),

        // The 2026-11-23 rule: an explicit subscribe on an element userid already subscribed.
        ProbeScenario(id: "P9", title: "A second subscribe on a live element", steps:
            [.note("explicit-on-live")] + open(.a, big) + [
                .observe([.a], 4),
                .subscribe(.a, true), .observe([.a], 6),
                .subscribe(.a, false), .observe([.a], 3),
                .subscribe(.a, true), .observe([.a], 6),
                .release(.a), .wait(2),
            ]
        ),
    ]
}
#endif
