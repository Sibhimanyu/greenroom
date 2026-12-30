//
//  LabSkydiveCard.swift
//
//  What Skydive is thinking, shown in Lab only (never on the machine): the card beside or over the live picture, its
//  collapsed rail, the finished results, and the ring where it is about to click. `LabSkydiveFrame` places them round the
//  picture (`LabSkydiveLayout`). Values and closures only.
//
import SwiftUI

/// The picture with the thinking card beside it (or over it when the window is narrow).
struct LabSkydiveFrame<Picture: View>: View {
    let state: LabSkydiveViewState
    let aspect: CGFloat
    var actualPixels = false
    let actions: LabSkydiveActions
    @Binding var collapsed: Bool
    @ViewBuilder let picture: () -> Picture

    @State private var side = LabSkydiveLayout.Side.right

    var body: some View {
        GeometryReader { geo in
            let shown = state.isShown
            let docked = shown && (collapsed || LabSkydiveLayout.docked(width: geo.size.width, actualPixels: actualPixels))
            let beside = !docked ? 0 : collapsed ? LabSkydiveLayout.rail : LabSkydiveLayout.column
            let area = CGSize(width: max(0, geo.size.width - beside), height: geo.size.height)
            let point = state.isRunning ? state.aim.map { LabSkydiveLayout.point($0, aspect: aspect, in: area) } : nil
            HStack(spacing: 0) {
                picture()
                    .frame(width: area.width, height: area.height)
                    .overlay(alignment: .topLeading) {
                        if shown && !docked {
                            let rect = LabSkydiveLayout.floating(side: LabSkydiveLayout.side(previous: side, point: point, in: area), in: area)
                            card
                                .frame(width: rect.width, height: rect.height)
                                .clipShape(RoundedRectangle(cornerRadius: LabRadius.card, style: .continuous))
                                .labFloating(corner: LabRadius.card)
                                .offset(x: rect.minX, y: rect.minY)
                        }
                    }
                if docked {
                    Group {
                        if collapsed { LabSkydiveRail(state: state, actions: actions) { collapsed = false } }
                        else { card }
                    }
                    .frame(width: beside, height: geo.size.height)
                    .background(LabColor.surface)
                    .overlay(alignment: .leading) { Rectangle().fill(LabColor.line).frame(width: 1) }
                }
            }
            .onChange(of: point, initial: true) { _, point in side = LabSkydiveLayout.side(previous: side, point: point, in: area) }
        }
        .onChange(of: announcement) { _, words in if let words { LabAnnounce.post(words, polite: true) } }
    }

    private var card: some View { LabSkydiveCard(state: state, actions: actions) { collapsed = true } }

    private var announcement: String? {
        guard let plan = state.plan else { return nil }
        let task = LabSkydiveRules.currentTask(steps: state.steps, results: state.results, count: plan.tasks.count)
        return LabSkydiveWords.announcement(phase: state.phase, step: LabSkydiveRules.currentStep(state.steps, task: task))
    }
}

struct LabSkydiveCard: View {
    let state: LabSkydiveViewState
    let actions: LabSkydiveActions
    let collapse: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var askingClose = false
    /// Tasks whose steps are unfolded in the results.
    @State private var unfolded: Set<Int> = []

    private var tasks: [String] { state.plan?.tasks ?? [] }
    private var task: Int { LabSkydiveRules.currentTask(steps: state.steps, results: state.results, count: tasks.count) }
    private var step: LabSkydiveStep? { LabSkydiveRules.currentStep(state.steps, task: task) }
    private var finished: Bool { state.phase == .finished }

    var body: some View {
        VStack(spacing: 0) {
            header
            Rectangle().fill(LabColor.line).frame(height: 1)
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if finished { results } else { now }
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            Rectangle().fill(LabColor.line).frame(height: 1)
            footer
        }
        .background(LabColor.surface)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(finished ? "Skydive results" : "What the AI tester is thinking")
    }

    private var header: some View {
        HStack(spacing: 8) {
            Text(finished ? "Skydive finished" : "Skydive").font(.lab(.heading, .semibold)).lineLimit(1)
                .accessibilityAddTraits(.isHeader)
            ExperimentalTag()
            Spacer(minLength: 0)
            Button(action: collapse) { Image(systemName: "sidebar.right").labIcon(13) }
                .buttonStyle(.labPill(.plain, .small, round: true))
                .help("Make this card small").accessibilityLabel("Make the Skydive card small")
        }
        .padding(.leading, 16).padding(.trailing, 8).padding(.vertical, 8)
    }

    // MARK: While it runs

    @ViewBuilder private var now: some View {
        if !tasks.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                Text("AI tester \u{00B7} \(LabSkydiveWords.taskCount(task, of: tasks.count))")
                    .font(.lab(.caption, .semibold)).foregroundStyle(LabColor.muted)
                Text(tasks[task]).font(.lab(.small, .semibold)).fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .combine)
        }
        phaseChip
        if case .paused(let why) = state.phase, !why.isEmpty {
            Text(why).font(.lab(.small, .semibold)).foregroundStyle(LabColor.amber).fixedSize(horizontal: false, vertical: true)
        }
        thought
        earlier
    }

    private var phaseChip: some View {
        let paused: Bool = { if case .paused = state.phase { return true }; return false }()
        return HStack(spacing: 6) {
            Image(systemName: LabSkydiveWords.symbol(state.phase)).labIcon(12, .semibold).accessibilityHidden(true)
            Text(LabSkydiveWords.phase(state.phase, action: step?.action)).font(.lab(.small, .semibold))
        }
        .foregroundStyle(paused ? LabColor.amber : LabColor.liveText)
        .padding(.horizontal, 11).padding(.vertical, 5)
        .background(paused ? LabColor.amberSoft : LabColor.liveSoft, in: Capsule())
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.updatesFrequently)
    }

    private var thought: some View {
        let key = "\(task)-\(step?.id ?? -1)"
        return ZStack(alignment: .topLeading) {
            VStack(alignment: .leading, spacing: 8) {
                Text(step?.thought.isEmpty == false ? step!.thought : "Looking at the screen for the first time.")
                    .font(.lab(.section, .medium)).fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                if let expect = step?.expect, !expect.isEmpty {
                    Text("Expects: \(expect)").font(.lab(.small)).foregroundStyle(LabColor.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let step, step.screenChanged != nil {
                    Text("\(LabSkydiveWords.did(step.action)). \(LabSkydiveWords.changed(step.screenChanged) ?? "").")
                        .font(.lab(.small)).foregroundStyle(LabColor.muted).fixedSize(horizontal: false, vertical: true)
                }
                if let problem = step?.problem { problemLine(problem) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .id(key)
            .transition(.opacity)
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.25), value: key)
    }

    private func problemLine(_ text: String) -> some View {
        Text(text).font(.lab(.small)).foregroundStyle(LabColor.amber).fixedSize(horizontal: false, vertical: true)
    }

    /// Everything before the step on show, newest first.
    @ViewBuilder private var earlier: some View {
        let before = state.steps.filter { $0.id != step?.id }
        if !before.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                Rectangle().fill(LabColor.line).frame(height: 1)
                Text("Earlier").font(.lab(.caption, .semibold)).foregroundStyle(LabColor.muted)
                    .accessibilityAddTraits(.isHeader)
                let newest = Array(before.reversed())
                ForEach(Array(newest.enumerated()), id: \.element.id) { index, one in
                    // Numbers start again with each task, so an older task is named above its steps.
                    if one.task != (index == 0 ? task : newest[index - 1].task) {
                        Text("Task \(one.task + 1)").font(.lab(.caption, .semibold)).foregroundStyle(LabColor.muted)
                            .accessibilityAddTraits(.isHeader)
                    }
                    row(one)
                }
            }
        }
    }

    private func row(_ step: LabSkydiveStep) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text("\(number(step))").font(.lab(.caption, .semibold)).monospacedDigit().foregroundStyle(LabColor.muted)
                .frame(width: 22, alignment: .trailing)
            VStack(alignment: .leading, spacing: 2) {
                Text([LabSkydiveWords.did(step.action), LabSkydiveWords.changed(step.screenChanged)]
                    .compactMap { $0 }.joined(separator: " \u{00B7} "))
                    .font(.lab(.caption, .semibold)).foregroundStyle(LabColor.ink2)
                if !step.thought.isEmpty {
                    Text(step.thought).font(.lab(.caption)).foregroundStyle(LabColor.muted)
                        .lineLimit(finished ? nil : 2)
                }
                if let problem = step.problem { Text(problem).font(.lab(.caption)).foregroundStyle(LabColor.amber) }
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
    }

    /// The step's place within its task, from 1.
    private func number(_ step: LabSkydiveStep) -> Int {
        (LabSkydiveRules.steps(state.steps, task: step.task).firstIndex { $0.id == step.id } ?? 0) + 1
    }

    // MARK: Finished

    @ViewBuilder private var results: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "cpu").labIcon(14).accessibilityHidden(true)
            Text(LabSkydiveWords.notAPerson).font(.lab(.small, .semibold)).fixedSize(horizontal: false, vertical: true)
        }
        .foregroundStyle(LabColor.amber)
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(LabColor.amberSoft, in: RoundedRectangle(cornerRadius: LabRadius.note, style: .continuous))
        .accessibilityElement(children: .combine)
        if let plan = state.plan {
            Text("\(plan.persona) \u{00B7} \(LabSkydiveWords.modelName(plan.model))")
                .font(.lab(.caption)).foregroundStyle(LabColor.muted).fixedSize(horizontal: false, vertical: true)
        }
        ForEach(tasks.indices, id: \.self) { result($0) }
    }

    private func result(_ index: Int) -> some View {
        let result = state.results.first { $0.task == index }
        let steps = LabSkydiveRules.steps(state.steps, task: index)
        let open = tasks.count == 1 || unfolded.contains(index)
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text(LabSkydiveWords.taskCount(index, of: tasks.count)).font(.lab(.caption, .semibold)).foregroundStyle(LabColor.muted)
                Spacer(minLength: 4)
                outcomeChip(result?.outcome, used: steps.count)
            }
            Text(tasks[index]).font(.lab(.small, .semibold)).fixedSize(horizontal: false, vertical: true)
            if let reason = result?.reason, !reason.isEmpty {
                Text(reason).font(.lab(.small)).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            }
            if result?.outcome == .done {
                Text("\u{201C}Done\u{201D} is the AI\u{2019}s own word. Check it yourself.")
                    .font(.lab(.caption)).foregroundStyle(LabColor.muted).fixedSize(horizontal: false, vertical: true)
            }
            if !steps.isEmpty && tasks.count > 1 {
                Button {
                    if open { unfolded.remove(index) } else { unfolded.insert(index) }
                } label: {
                    LabIconLabel(title: "\(steps.count) step\(steps.count == 1 ? "" : "s")",
                                 symbol: open ? "chevron.down" : "chevron.right", iconSize: 10)
                }
                .buttonStyle(.labPill(.white, .mini))
                .accessibilityLabel("\(open ? "Hide" : "Show") the \(steps.count) steps of task \(index + 1)")
            }
            if open { ForEach(steps) { row($0) } }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .labCard(corner: LabRadius.note)
    }

    private func outcomeChip(_ outcome: LabSkydiveOutcome?, used: Int) -> some View {
        let words = LabSkydiveWords.outcome(outcome, used: used, maxSteps: state.plan?.maxSteps ?? 0)
        let colours: (Color, Color) = {
            switch outcome {
            case .done: return (LabColor.liveText, LabColor.liveSoft)
            case .gaveUp, .limit: return (LabColor.amber, LabColor.amberSoft)
            case .failed: return (LabColor.red, LabColor.redSoft)
            case .stopped, nil: return (LabColor.ink, LabColor.surface)
            }
        }()
        return LabTagChip(text: words, fill: colours.1, ink: colours.0)
    }

    // MARK: Foot

    @ViewBuilder private var footer: some View {
        VStack(alignment: .leading, spacing: 8) {
            if finished {
                if askingClose {
                    Text("Close the results? They are kept only if a recording was running.")
                        .font(.lab(.small)).fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 8) {
                        Button("Keep them") { askingClose = false }.buttonStyle(.labPill(.quiet, .small))
                        Button("Close", action: actions.close).buttonStyle(.labPill(.stop, .small))
                            .accessibilityLabel("Close the results")
                    }
                } else {
                    HStack(spacing: 8) {
                        Button("Close") { askingClose = true }.buttonStyle(.labPill(.quiet, .small))
                            .accessibilityLabel("Close the results")
                        Button("Run again\u{2026}", action: actions.again).buttonStyle(.labPill(.main, .small))
                    }
                }
            } else {
                Text(LabSkydiveWords.stepCount(LabSkydiveRules.steps(state.steps, task: task).count, of: state.plan?.maxSteps ?? 0))
                    .font(.lab(.caption)).monospacedDigit().foregroundStyle(LabColor.muted)
                HStack(spacing: 8) {
                    if case .paused = state.phase {
                        Button(action: actions.resume) { LabIconLabel(title: "Resume", symbol: "play.fill", iconSize: 11) }
                            .buttonStyle(.labPill(.main, .small))
                    } else {
                        Button(action: actions.pause) { LabIconLabel(title: "Pause", symbol: "pause.fill", iconSize: 11) }
                            .buttonStyle(.labPill(.quiet, .small))
                    }
                    Button(action: actions.stop) { LabIconLabel(title: "Stop", symbol: "stop.fill", iconSize: 11) }
                        .buttonStyle(.labPill(.stop, .small))
                        .accessibilityLabel("Stop Skydive")
                }
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// The card made small: the phase, and Pause and Stop still at hand.
struct LabSkydiveRail: View {
    let state: LabSkydiveViewState
    let actions: LabSkydiveActions
    let expand: () -> Void

    var body: some View {
        VStack(spacing: 10) {
            Button(action: expand) { Image(systemName: "sidebar.right").labIcon(14) }
                .buttonStyle(.labPill(.quiet, .medium, round: true))
                .help("Show what the AI tester is thinking").accessibilityLabel("Show the Skydive card")
            let word = LabSkydiveWords.phase(state.phase, action: nil)
            Image(systemName: LabSkydiveWords.symbol(state.phase)).labIcon(15).foregroundStyle(LabColor.liveText)
                .frame(height: 22).help("Skydive: \(word)").accessibilityLabel("Skydive: \(word)")
            Text("AI").font(.lab(.caption, .semibold)).foregroundStyle(LabColor.muted)
            Spacer()
            if state.isRunning {
                if case .paused = state.phase {
                    Button(action: actions.resume) { Image(systemName: "play.fill").labIcon(12) }
                        .buttonStyle(.labPill(.main, .medium, round: true))
                        .help("Resume").accessibilityLabel("Resume Skydive")
                } else {
                    Button(action: actions.pause) { Image(systemName: "pause.fill").labIcon(12) }
                        .buttonStyle(.labPill(.quiet, .medium, round: true))
                        .help("Pause").accessibilityLabel("Pause Skydive")
                }
                Button(action: actions.stop) { Image(systemName: "stop.fill").labIcon(12) }
                    .buttonStyle(.labPill(.stop, .medium, round: true))
                    .help("Stop").accessibilityLabel("Stop Skydive")
            }
        }
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// In full screen, where there is no card: the thought in two lines, Pause and Stop. A run can always be seen and
/// stopped there.
struct LabSkydiveStrip: View {
    let state: LabSkydiveViewState
    let actions: LabSkydiveActions
    static let width: CGFloat = 340

    var body: some View {
        let tasks = state.plan?.tasks.count ?? 0
        let task = LabSkydiveRules.currentTask(steps: state.steps, results: state.results, count: tasks)
        let step = LabSkydiveRules.currentStep(state.steps, task: task)
        let paused: Bool = { if case .paused = state.phase { return true }; return false }()
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 7) {
                Image(systemName: LabSkydiveWords.symbol(state.phase)).labIcon(12, .semibold)
                    .foregroundStyle(paused ? LabColor.amber : LabColor.liveText).accessibilityHidden(true)
                Text(state.isRunning ? "AI tester \u{00B7} \(LabSkydiveWords.phase(state.phase, action: step?.action))" : "Skydive finished")
                    .font(.lab(.small, .semibold))
                Spacer(minLength: 4)
                ExperimentalTag()
            }
            .accessibilityElement(children: .combine)
            Text(words(step)).font(.lab(.body)).lineLimit(2).fixedSize(horizontal: false, vertical: true)
            if state.isRunning {
                HStack(spacing: 8) {
                    if paused {
                        Button(action: actions.resume) { LabIconLabel(title: "Resume", symbol: "play.fill", iconSize: 11) }
                            .buttonStyle(.labPill(.main, .small))
                    } else {
                        Button(action: actions.pause) { LabIconLabel(title: "Pause", symbol: "pause.fill", iconSize: 11) }
                            .buttonStyle(.labPill(.quiet, .small))
                    }
                    Button(action: actions.stop) { LabIconLabel(title: "Stop", symbol: "stop.fill", iconSize: 11) }
                        .buttonStyle(.labPill(.stop, .small))
                        .accessibilityLabel("Stop Skydive")
                }
            }
        }
        .padding(14)
        .frame(width: Self.width, alignment: .leading)
        // Not `labFloating`: its shadow would fall under every button in here too.
        .background(RoundedRectangle(cornerRadius: LabRadius.card, style: .continuous).fill(LabColor.surface)
            .shadow(color: LabColor.shadow.opacity(0.6), radius: 14, y: 7))
        .labArrowCursor()
    }

    private func words(_ step: LabSkydiveStep?) -> String {
        if !state.isRunning { return "It was an AI, not a person. Leave full screen to see the results." }
        if case .paused(let why) = state.phase, !why.isEmpty { return why }
        return step?.thought.isEmpty == false ? step!.thought : "Looking at the screen for the first time."
    }
}

/// The ring on the live picture where it is about to click, drawn in Lab only. `size` is the picture's, the same
/// letterboxed rect the pointer and the pens use.
struct LabSkydiveAimLayer: View {
    let aim: LabSkydiveAim
    let size: CGSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var settled = false
    @State private var label = CGSize(width: 90, height: 26)

    var body: some View {
        let point = CGPoint(x: min(max(aim.point.x, 0), 1) * size.width, y: min(max(aim.point.y, 0), 1) * size.height)
        ZStack {
            ZStack {
                // White under deep green: it shows on a light screen and a dark one.
                Circle().strokeBorder(LabColor.onAct, lineWidth: 7)
                Circle().strokeBorder(LabColor.act, lineWidth: 3).padding(2)
                Circle().fill(LabColor.act).frame(width: 5, height: 5)
                    .overlay(Circle().strokeBorder(LabColor.onAct, lineWidth: 1))
            }
            .frame(width: 42, height: 42)
            .scaleEffect(settled || reduceMotion ? 1 : 1.7)
            .opacity(settled || reduceMotion ? 1 : 0)
            .position(point)
            Text(aim.label)
                .font(.lab(.caption, .semibold)).foregroundStyle(LabColor.onAct).fixedSize()
                .padding(.horizontal, 10).padding(.vertical, 5)
                .background(LabColor.night, in: Capsule(style: .circular))   // continuous grows ears on a short capsule
                .overlay(Capsule(style: .circular).strokeBorder(LabColor.onAct.opacity(0.7), lineWidth: 1))
                .onGeometryChange(for: CGSize.self, of: \.size) { label = $0 }
                .position(LabSkydiveLayout.labelCentre(point: point, label: label, in: size))
        }
        .frame(width: size.width, height: size.height)
        .allowsHitTesting(false)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("The AI tester: \(aim.label)")
        .onAppear { withAnimation(.easeOut(duration: 0.25)) { settled = true } }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.25), value: aim)
    }
}
