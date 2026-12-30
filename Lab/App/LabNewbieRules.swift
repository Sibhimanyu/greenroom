//
//  LabNewbieRules.swift
//
//  The pure parts of Newbie's screens (docs/specs/lab.md R53): the words, why it cannot start, what the set-up sheet
//  holds, where the thinking card goes so it never covers the point about to be clicked, and where the ring's label sits.
//  Tested in Lab/Tests/LabNewbieRulesTests.swift.
//
import CoreGraphics
import Foundation

/// What the set-up sheet holds. Kept while Lab runs, so Cancel loses nothing. Never the key.
struct LabNewbieDraft: Equatable {
    static let personas = ["New to this, not good with computers",
                           "In a hurry, knows similar apps",
                           "Reads everything carefully"]
    static let stepChoices = [10, 20, 40, 80]
    static let minuteChoices = [5, 10, 20, 30]
    static let maxTasks = 10
    static let maxTaskLength = 200

    /// An index into `personas`; nil: `ownWords`.
    var preset: Int? = 0
    var ownWords = ""
    var tasks = [""]
    var model = LabNewbieModel.haiku
    var maxSteps = 40
    var maxMinutes = 10
    /// The app picked for This Mac; none until the person picks one.
    var app: LabNewbieApp?

    var persona: String {
        if let preset, Self.personas.indices.contains(preset) { return Self.personas[preset] }
        return ownWords.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var plan: LabNewbiePlan {
        LabNewbiePlan(persona: persona, tasks: tasks.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) },
                       model: model, maxSteps: maxSteps, maxMinutes: maxMinutes, app: app)
    }
}

enum LabNewbieRules {
    /// Why the set-up cannot be opened for a machine, nil when it can.
    static func openBlockReason(name: String, connected: Bool, controlledBy: String?, running: Bool) -> String? {
        if !connected { return "\(name) is not connected." }
        if let host = controlledBy, !host.isEmpty { return "Controlled by \(host). You can watch." }
        if running { return "Newbie is already running on \(name)." }
        return nil
    }

    /// Why Start cannot run, nil when it can. `ready`: an engine is connected. `machine`: `openBlockReason`.
    /// `apps`: on This Mac the apps open now, of which one has to be picked; nil on every other machine.
    static func startBlockReason(_ draft: LabNewbieDraft, ready: Bool, machine: String?, keySaved: Bool, newKey: String,
                                 ollama: [String], apps: [LabNewbieApp]? = nil) -> String? {
        if !ready { return "Newbie is not ready in this version of Lab." }
        if let machine { return machine }
        if let apps {
            guard let app = draft.app else { return "Pick the app it may use." }
            if !apps.contains(app) { return "\(app.name) is not open now. Pick an app." }
        }
        if draft.persona.isEmpty { return "Say who the tester is." }
        let plan = draft.plan
        if plan.tasks.isEmpty { return "Add a task." }
        for (index, task) in plan.tasks.enumerated() {
            if task.isEmpty { return plan.tasks.count == 1 ? "Write what it should do." : "Write task \(index + 1), or remove it." }
            if task.count > LabNewbieDraft.maxTaskLength { return "Make task \(index + 1) one short sentence." }
        }
        switch draft.model {
        case .haiku:
            if !keySaved && newKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return "Paste your Anthropic key, or pick a model on this Mac."
            }
        case .ollama(let name):
            if !ollama.contains(name) { return "\(name) is not on this Mac now. Pick another model." }
        }
        return nil
    }

    /// The task being worked on, counted from 0 (`LabNewbieStep.task`).
    static func currentTask(steps: [LabNewbieStep], results: [LabNewbieTaskResult], count: Int) -> Int {
        let next = (results.map(\.task).max().map { $0 + 1 }) ?? 0
        return max(0, min(count - 1, max(steps.last?.task ?? 0, next)))
    }

    /// The newest step of `task`.
    static func currentStep(_ steps: [LabNewbieStep], task: Int) -> LabNewbieStep? { steps.last { $0.task == task } }

    static func steps(_ steps: [LabNewbieStep], task: Int) -> [LabNewbieStep] { steps.filter { $0.task == task } }
}

enum LabNewbieWords {
    static let notAPerson = "This was an AI, not a person. Do not count it as a tester."
    static let warning = "It really clicks and types on this machine. Use a test account and test data."
    static let thisMacWarning = "It uses your real mouse and keyboard, and the accounts signed in on this Mac. "
        + "Use a test account and test data. Moving the mouse or clicking pauses it."
    static let onlyThisApp = "It can only click and type in this app."
    static let about = "An AI tries your tasks like a new tester. It only sees the screen, who it is and the task."

    static func modelName(_ model: LabNewbieModel) -> String {
        switch model {
        case .haiku: return "Claude Haiku 5.5"
        case .ollama(let name): return name
        }
    }

    static func modelLine(_ model: LabNewbieModel) -> String {
        model == .haiku ? "Pictures of the screen go to Anthropic." : "Stays on this Mac."
    }

    static func quoted(_ text: String, limit: Int = 40) -> String {
        let flat = text.replacingOccurrences(of: "\n", with: " ")
        let cut = flat.count > limit ? String(flat.prefix(limit - 1)) + "\u{2026}" : flat
        return "\u{201C}\(cut)\u{201D}"
    }

    private static func direction(dx: Double, dy: Double) -> String {
        if abs(dx) > abs(dy) { return dx > 0 ? "right" : "left" }
        return dy < 0 ? "up" : "down"   // PROTOCOL.md: positive dy scrolls down
    }

    /// What a step did, in the past tense.
    static func did(_ action: LabNewbieAction?) -> String {
        switch action {
        case nil: return "Did nothing"
        case let .click(_, _, right, count):
            if right { return "Right-clicked" }
            return count == 2 ? "Double-clicked" : count > 2 ? "Clicked \(count) times" : "Clicked"
        case let .type(text): return "Typed \(quoted(text))"
        case let .key(key): return "Pressed \(key)"
        case let .scroll(_, _, dx, dy): return "Scrolled \(direction(dx: dx, dy: dy))"
        case let .wait(seconds):
            let n = Int(seconds.rounded())
            return "Waited \(n) second\(n == 1 ? "" : "s")"
        case .done: return "Said it is done"
        case .giveUp: return "Gave up"
        }
    }

    /// The phase, in a word or two.
    static func phase(_ phase: LabNewbiePhase, action: LabNewbieAction?) -> String {
        switch phase {
        case .idle: return "Not running"
        case .looking: return "Looking"
        case .thinking: return "Thinking"
        case .paused: return "Paused"
        case .finished: return "Finished"
        case .acting:
            switch action {
            case .click: return "Clicking"
            case .type: return "Typing"
            case .key: return "Pressing a key"
            case .scroll: return "Scrolling"
            case .wait: return "Waiting"
            case .done: return "Finishing"
            case .giveUp: return "Giving up"
            case nil: return "Acting"
            }
        }
    }

    static func symbol(_ phase: LabNewbiePhase) -> String {
        switch phase {
        case .idle: return "circle"
        case .looking: return "eye"
        case .thinking: return "ellipsis.bubble"
        case .acting: return "cursorarrow"
        case .paused: return "pause.fill"
        case .finished: return "checkmark"
        }
    }

    /// The short word beside the ring.
    static func aimLabel(_ action: LabNewbieAction?) -> String {
        switch action {
        case let .click(_, _, right, count): return right ? "Right-clicking here" : count == 2 ? "Double-clicking here" : "Clicking here"
        case .type: return "Typing here"
        case .scroll: return "Scrolling here"
        default: return "Here"
        }
    }

    static func changed(_ screenChanged: Bool?) -> String? {
        screenChanged.map { $0 ? "The screen changed" : "Nothing changed" }
    }

    static func taskCount(_ index: Int, of count: Int) -> String { "Task \(index + 1) of \(count)" }

    static func stepCount(_ done: Int, of max: Int) -> String { "Step \(done) of \(max) for this task" }

    /// `used`: the steps the task took. Under its limit, a `limit` result was the time running out.
    static func outcome(_ outcome: LabNewbieOutcome?, used: Int, maxSteps: Int) -> String {
        switch outcome {
        case .done: return "Done"
        case .gaveUp: return "Gave up"
        case .limit: return used >= maxSteps ? "Ran out of steps" : "Ran out of time"
        case .stopped: return "Stopped"
        case .failed: return "Did not work"
        case nil: return "Not tried"
        }
    }

    /// What VoiceOver is told: the newest thought, a pause, the end. nil: nothing new.
    static func announcement(phase: LabNewbiePhase, step: LabNewbieStep?) -> String? {
        switch phase {
        case .idle: return nil
        case .paused(let why): return why.isEmpty ? "Newbie paused" : "Newbie paused. \(why)"
        case .finished: return "Newbie finished. This was an AI, not a person."
        case .looking, .thinking, .acting:
            return step.flatMap { $0.thought.isEmpty ? nil : "Newbie thinks: \($0.thought)" }
        }
    }
}

/// Where the thinking card goes. Beside the picture while there is room (it covers nothing); else over the picture, on
/// the side away from the point about to be clicked. Collapsed, a narrow rail beside the picture.
enum LabNewbieLayout {
    static let column: CGFloat = 320
    static let rail: CGFloat = 60
    /// The narrowest picture the card may leave beside itself.
    static let minPicture: CGFloat = 520
    static let margin: CGFloat = 12
    /// Kept clear round the point, for the ring.
    static let clearance: CGFloat = 34
    /// Kept clear under a floating card, for the picture's own controls.
    static let foot: CGFloat = 66
    static let floatingWidth: CGFloat = 300

    enum Side: Equatable { case left, right }
    /// Tried in this order.
    enum Corner: CaseIterable { case topRight, topLeft, bottomRight, bottomLeft }
    /// Wider than `clearance`: the ring's label counts too.
    static let stripClearance: CGFloat = 70

    /// At actual pixels the picture scrolls, so where the point is on screen is not known: the card goes beside.
    static func docked(width: CGFloat, actualPixels: Bool) -> Bool { actualPixels || width - column >= minPicture }

    /// The point (0...1 of the picture) in an area showing the picture fitted, as the machine window shows it.
    static func point(_ aim: CGPoint, aspect: CGFloat, in area: CGSize) -> CGPoint {
        let picture = LabGeometryRules.fit(aspect: aspect, in: area)
        return CGPoint(x: picture.minX + aim.x * picture.width, y: picture.minY + aim.y * picture.height)
    }

    static func floating(side: Side, in area: CGSize) -> CGRect {
        // Under half, less the ring's room, so one side or the other is always clear of the point.
        let width = max(0, min(floatingWidth, area.width / 2 - margin - clearance - 1))
        let height = max(0, area.height - margin - foot)
        return CGRect(x: side == .left ? margin : area.width - margin - width, y: margin, width: width, height: height)
    }

    /// Stays where it was until it would cover the point.
    static func side(previous: Side, point: CGPoint?, in area: CGSize) -> Side {
        guard let point else { return previous }
        let covers = floating(side: previous, in: area).insetBy(dx: -clearance, dy: -clearance).contains(point)
        return covers ? (previous == .left ? .right : .left) : previous
    }

    /// The full-screen strip's place: a corner under the top bar (`top`) that is clear of the point and its label.
    /// Stays where it was while clear.
    static func stripCorner(previous: Corner, point: CGPoint?, strip: CGSize, in area: CGSize, top: CGFloat) -> Corner {
        guard let point else { return previous }
        func clear(_ corner: Corner) -> Bool {
            !stripRect(corner, strip: strip, in: area, top: top).insetBy(dx: -stripClearance, dy: -stripClearance).contains(point)
        }
        return ([previous] + Corner.allCases).first(where: clear) ?? previous
    }

    static func stripRect(_ corner: Corner, strip: CGSize, in area: CGSize, top: CGFloat) -> CGRect {
        let right = corner == .topRight || corner == .bottomRight
        let high = corner == .topRight || corner == .topLeft
        return CGRect(x: right ? area.width - margin - strip.width : margin,
                      y: high ? top : area.height - margin - strip.height, width: strip.width, height: strip.height)
    }

    /// The centre of the ring's label: under the ring, over it near the foot, kept inside the picture.
    static func labelCentre(point: CGPoint, label: CGSize, in picture: CGSize) -> CGPoint {
        let gap: CGFloat = 26
        var y = point.y + gap + label.height / 2
        if y + label.height / 2 > picture.height { y = point.y - gap - label.height / 2 }
        let half = label.width / 2
        let x = min(max(point.x, half), max(half, picture.width - half))
        return CGPoint(x: x, y: y)
    }
}
