#if DEBUG
//
//  VideoProbeRunner.swift
//  Greenroom (DEBUG only: never in a Release build)
//
//  The live video probe's sequencing, as pure values (docs/specs/video-subscriptions.md,
//  Probe). The runner walks VideoProbeScript and says what to do and when; VideoProbe
//  (the SDK side) performs it and logs what Zoom answered. Also the drawing judge, which
//  reads pixel samples of our own window.
//
import Foundation

/// What the runner asks the SDK side to do.
enum ProbeCommand: Equatable {
    case begin(scenario: String, title: String)
    case perform(ProbeStep, label: String)
    /// Read the drawing signal of these slots now (pixels, data type, layers, video size).
    case sample(Set<ProbeSlot>, label: String)
    /// The observe window is over: log one verdict line per slot.
    case verdict(Set<ProbeSlot>, label: String)
    /// Clean every element the probe holds.
    case releaseAll(reason: String)
    case finished, stopped
}

enum ProbeStatus: Equatable {
    case ready, running, waitingForOwner(String), finished, stopped
}

struct VideoProbeRunner {
    /// After a skip, nothing is asked for this long, so the next scenario starts quiet.
    static let quietGap: TimeInterval = 5
    /// How often an observe samples the drawing signal.
    static let sampleEvery: TimeInterval = 1

    private let scenarios: [ProbeScenario]
    private(set) var status: ProbeStatus = .ready
    private var scenarioIndex = 0
    private var stepIndex = 0
    private var caseName: String?
    /// A wait (or an observe, or the quiet gap) holds until this time.
    private var resumeAt: Date?
    /// The observe in progress: its slots, its end, and the next sample.
    private var observing: (slots: Set<ProbeSlot>, endsAt: Date, nextSampleAt: Date)?
    /// The scenario has not been begun yet (after a skip's quiet gap).
    private var pendingBegin = false

    init(scenarios: [ProbeScenario]) { self.scenarios = scenarios }

    /// Scenario number (1-based) and how many there are, for the panel.
    var progress: (scenario: Int, of: Int) { (min(scenarioIndex + 1, scenarios.count), scenarios.count) }

    var currentTitle: String? { scenarioIndex < scenarios.count ? scenarios[scenarioIndex].title : nil }

    private var label: String {
        let id = scenarioIndex < scenarios.count ? scenarios[scenarioIndex].id : "end"
        return caseName.map { "\(id).\($0)" } ?? id
    }

    mutating func start(at now: Date) -> [ProbeCommand] {
        guard status == .ready else { return [] }
        status = .running
        guard !scenarios.isEmpty else { status = .finished; return [.finished] }
        var out: [ProbeCommand] = [beginScenario()]
        out += advance(at: now)
        return out
    }

    mutating func tick(at now: Date) -> [ProbeCommand] {
        guard status == .running else { return [] }
        return advance(at: now)
    }

    mutating func ownerDone(at now: Date) -> [ProbeCommand] {
        guard case .waitingForOwner = status else { return [] }
        status = .running
        stepIndex += 1
        return advance(at: now)
    }

    mutating func skip(at now: Date) -> [ProbeCommand] {
        guard status == .running || isWaitingForOwner else { return [] }
        var out: [ProbeCommand] = [.releaseAll(reason: "skipped \(scenarios[scenarioIndex].id)")]
        status = .running
        observing = nil
        if scenarioIndex + 1 >= scenarios.count {
            scenarioIndex = scenarios.count
            status = .finished
            out.append(.finished)
            return out
        }
        scenarioIndex += 1
        stepIndex = 0
        caseName = nil
        pendingBegin = true
        resumeAt = now.addingTimeInterval(Self.quietGap)
        return out
    }

    mutating func stop(at now: Date) -> [ProbeCommand] {
        guard status == .running || isWaitingForOwner || status == .ready else { return [] }
        status = .stopped
        observing = nil
        resumeAt = nil
        return [.releaseAll(reason: "stopped"), .stopped]
    }

    private var isWaitingForOwner: Bool {
        if case .waitingForOwner = status { return true }
        return false
    }

    private mutating func beginScenario() -> ProbeCommand {
        caseName = nil
        let s = scenarios[scenarioIndex]
        return .begin(scenario: s.id, title: s.title)
    }

    /// Runs steps until one blocks (a wait, an observe, an ask) or the script ends.
    private mutating func advance(at now: Date) -> [ProbeCommand] {
        var out: [ProbeCommand] = []
        // An observe in progress: samples on the second, the verdict at its end.
        if let o = observing {
            if now < o.endsAt {
                if now >= o.nextSampleAt {
                    out.append(.sample(o.slots, label: label))
                    observing?.nextSampleAt = o.nextSampleAt.addingTimeInterval(Self.sampleEvery)
                }
                return out
            }
            out.append(.verdict(o.slots, label: label))
            observing = nil
            stepIndex += 1
        }
        if let until = resumeAt {
            guard now >= until else { return out }
            resumeAt = nil
            if pendingBegin {
                pendingBegin = false
                out.append(beginScenario())
            } else {
                stepIndex += 1
            }
        }
        while status == .running {
            let steps = scenarios[scenarioIndex].steps
            if stepIndex >= steps.count {
                scenarioIndex += 1
                stepIndex = 0
                if scenarioIndex >= scenarios.count {
                    status = .finished
                    out.append(.finished)
                    return out
                }
                out.append(beginScenario())
                continue
            }
            let step = steps[stepIndex]
            switch step {
            case .note(let name):
                caseName = name
                stepIndex += 1
            case .wait(let seconds):
                // Measured from now, the moment the wait began, not from the tick.
                resumeAt = now.addingTimeInterval(seconds)
                return out
            case .observe(let slots, let seconds):
                out.append(.sample(slots, label: label))
                observing = (slots, now.addingTimeInterval(seconds), now.addingTimeInterval(Self.sampleEvery))
                return out
            case .ask(let prompt):
                status = .waitingForOwner(prompt)
                return out
            default:
                out.append(.perform(step, label: label))
                stepIndex += 1
            }
        }
        return out
    }
}

// MARK: - The drawing signal

// The judge now lives in VideoDrawing.swift (the live owner uses it too, R6.2);
// the probe keeps its own names for it.
typealias ProbePixels = VideoPixels
typealias ProbeDrawJudgement = VideoDrawJudgement
typealias ProbeDrawJudge = VideoDrawJudge
#endif
