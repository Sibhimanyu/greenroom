//
//  LabNewbieSheet.swift
//
//  "Newbie on <machine>": who the tester is, its tasks, the model, the limits, and Start (docs/specs/lab.md R53).
//  `LabNewbieSetupSheet` takes values and closures only; `LabNewbieSheetContainer` hands it `LabNewbie.shared`'s.
//
import SwiftUI

struct LabNewbieSheetContainer: View {
    let machineID: String
    let machine: String
    /// Why it cannot run on this machine now (`LabNewbie.openBlockReason`).
    let machineWhy: String?
    let done: () -> Void
    var started: () -> Void = {}
    @ObservedObject private var newbie = LabNewbie.shared

    var body: some View {
        LabNewbieSetupSheet(machine: machine, ready: newbie.isReady, machineWhy: machineWhy, ollama: newbie.ollamaModels,
                             keySaved: newbie.hasHaikuKey, draft: newbie.draft,
                             keep: { newbie.draft = $0 },
                             saveKey: { newbie.engine?.saveHaikuKey($0) },
                             start: { plan in
                                 newbie.engine?.start(plan, on: machineID)
                                 done()
                                 started()
                             },
                             cancel: done,
                             apps: machineID == LabThisMac.id ? { LabNewbieRealDesktop().apps() } : nil)
            .onAppear { newbie.engine?.refreshModels() }
    }
}

struct LabNewbieSetupSheet: View {
    let machine: String
    let ready: Bool
    let machineWhy: String?
    let ollama: [String]
    let keySaved: Bool
    let keep: (LabNewbieDraft) -> Void
    let saveKey: (String) -> Void
    let start: (LabNewbiePlan) -> Void
    let cancel: () -> Void
    /// This Mac only: the apps open now, to pick the one it stays inside.
    let apps: (() -> [LabNewbieApp])?

    @State private var draft: LabNewbieDraft
    @State private var key = ""
    /// The last removed task and where it was, for Undo.
    @State private var removed: (index: Int, text: String)?
    /// The scrolling part's height; the heading and buttons stay put.
    var bodyHeight: CGFloat = 380

    init(machine: String, ready: Bool, machineWhy: String?, ollama: [String], keySaved: Bool, draft: LabNewbieDraft,
         keep: @escaping (LabNewbieDraft) -> Void = { _ in }, saveKey: @escaping (String) -> Void = { _ in },
         start: @escaping (LabNewbiePlan) -> Void, cancel: @escaping () -> Void, bodyHeight: CGFloat = 380,
         apps: (() -> [LabNewbieApp])? = nil) {
        self.machine = machine; self.ready = ready; self.machineWhy = machineWhy; self.ollama = ollama
        self.keySaved = keySaved; self.keep = keep; self.saveKey = saveKey; self.start = start; self.cancel = cancel
        self.bodyHeight = bodyHeight
        self.apps = apps
        _draft = State(initialValue: draft)
    }

    private var why: String? {
        LabNewbieRules.startBlockReason(draft, ready: ready, machine: machineWhy, keySaved: keySaved, newKey: key, ollama: ollama, apps: apps?())
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text("Newbie on \(machine)").labHeading(.sheet).fixedSize(horizontal: false, vertical: true)
                        .accessibilityAddTraits(.isHeader)
                    ExperimentalTag(word: "Beta")
                }
                Text(LabNewbieWords.about).font(.lab(.small)).foregroundStyle(LabColor.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    warning
                    if let apps { appChoice(apps) }
                    who
                    tasks
                    models
                    limits
                }
                .padding(.trailing, 12)
                .padding(.bottom, 4)
            }
            .frame(height: bodyHeight)
            if let why {
                Text(why).font(.lab(.small)).foregroundStyle(LabColor.muted).fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 10) {
                Spacer()
                Button("Cancel", action: cancel).buttonStyle(.labPill()).keyboardShortcut(.cancelAction)
                // No Return shortcut: it really clicks, so starting is a press of its own.
                Button("Start", action: press).buttonStyle(.labPill(.main)).unavailable(because: why)
            }
        }
        .padding(28)
        .frame(width: 540, alignment: .leading)
        .labPopover()
        .onDisappear { keep(draft) }
    }

    private func press() {
        keep(draft)
        if draft.model == .haiku && !keySaved { saveKey(key.trimmingCharacters(in: .whitespacesAndNewlines)) }
        var plan = draft.plan
        if apps == nil { plan.app = nil }
        start(plan)
    }

    private var warning: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill").labIcon(15).accessibilityHidden(true)
            Text(apps == nil ? LabNewbieWords.warning : LabNewbieWords.thisMacWarning).font(.lab(.small, .semibold)).fixedSize(horizontal: false, vertical: true)
        }
        .foregroundStyle(LabColor.amber)
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(LabColor.amberSoft, in: RoundedRectangle(cornerRadius: LabRadius.note, style: .continuous))
        .accessibilityElement(children: .combine)
    }

    private func heading(_ text: String) -> some View {
        Text(text).font(.lab(.heading, .semibold)).accessibilityAddTraits(.isHeader)
    }

    private func appChoice(_ apps: @escaping () -> [LabNewbieApp]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            heading("Which app may it use?")
            LabMenuButton(name: "App", rows: {
                let open = apps()
                if open.isEmpty { return [.note("Open the app first.", id: "no-apps")] }
                return open.map { app in .choice(app.name, id: "\(app.pid)", chosen: draft.app == app) { draft.app = app } }
            }) {
                LabMenuLabel(title: draft.app?.name ?? "Pick an app")
            }
            .buttonStyle(.labPill(.quiet, .small))
            .fixedSize()
            .accessibilityLabel("The app it may use: \(draft.app?.name ?? "none picked")")
            Text(LabNewbieWords.onlyThisApp).font(.lab(.caption)).foregroundStyle(LabColor.muted)
        }
    }

    private var who: some View {
        VStack(alignment: .leading, spacing: 6) {
            heading("Who is the tester?")
            ForEach(Array(LabNewbieDraft.personas.enumerated()), id: \.offset) { index, words in
                choice(words, chosen: draft.preset == index) { draft.preset = index }
            }
            choice("In my own words", chosen: draft.preset == nil) { draft.preset = nil }
            if draft.preset == nil {
                TextField("Who the tester is", text: $draft.ownWords,
                          prompt: Text("A parent who has never used this site"), axis: .vertical)
                    .textFieldStyle(.lab).lineLimit(1...4)
                    .accessibilityLabel("Who the tester is, in your own words")
            }
        }
    }

    private func choice(_ title: String, detail: String? = nil, symbol: String? = nil, tint: Color = LabColor.muted,
                        chosen: Bool, pick: @escaping () -> Void) -> some View {
        Button(action: pick) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Image(systemName: chosen ? "largecircle.fill.circle" : "circle").labIcon(15)
                    .foregroundStyle(chosen ? LabColor.act : LabColor.controlLine).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.lab(.small, .semibold)).multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                    if let detail {
                        HStack(spacing: 5) {
                            if let symbol { Image(systemName: symbol).labIcon(11).accessibilityHidden(true) }
                            Text(detail).font(.lab(.caption)).fixedSize(horizontal: false, vertical: true)
                        }
                        .foregroundStyle(tint)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12).padding(.vertical, 9)
        }
        .labCardButton(chosen: chosen, corner: LabRadius.note)
    }

    private var tasks: some View {
        VStack(alignment: .leading, spacing: 6) {
            heading("What should it do?")
            Text("One short sentence for each task. It is told nothing else.").font(.lab(.caption)).foregroundStyle(LabColor.muted)
            ForEach(draft.tasks.indices, id: \.self) { index in
                HStack(spacing: 8) {
                    Text("\(index + 1).").font(.lab(.small, .semibold)).monospacedDigit().frame(width: 24, alignment: .trailing)
                        .accessibilityHidden(true)
                    // Wraps, so a long sentence is read whole.
                    TextField("Task \(index + 1)", text: task(index), prompt: Text("Buy the cheapest kettle"), axis: .vertical)
                        .textFieldStyle(.lab(height: 34)).lineLimit(1...3)
                        .accessibilityLabel("Task \(index + 1)")
                    Button { remove(index) } label: { Image(systemName: "xmark").labIcon(11, .semibold) }
                        .buttonStyle(.labPill(.plain, .small, round: true))
                        .unavailable(because: draft.tasks.count == 1 ? "Keep at least one task." : nil)
                        .help("Remove task \(index + 1)")
                        .accessibilityLabel("Remove task \(index + 1)")
                }
            }
            HStack(spacing: 10) {
                Button { draft.tasks.append(""); removed = nil } label: { LabIconLabel(title: "Add a task", symbol: "plus", iconSize: 11) }
                    .buttonStyle(.labPill(.quiet, .small))
                    .unavailable(because: draft.tasks.count >= LabNewbieDraft.maxTasks ? "\(LabNewbieDraft.maxTasks) tasks at most." : nil)
                if let removed {
                    Text("Task removed.").font(.lab(.small)).foregroundStyle(LabColor.muted)
                    Button("Undo") {
                        draft.tasks.insert(removed.text, at: min(removed.index, draft.tasks.count))
                        self.removed = nil
                    }
                    .buttonStyle(.labPill(.plain, .small))
                    .accessibilityLabel("Undo removing the task")
                }
            }
        }
    }

    /// Safe when the row it belongs to has just been removed.
    private func task(_ index: Int) -> Binding<String> {
        Binding(get: { draft.tasks.indices.contains(index) ? draft.tasks[index] : "" },
                set: { if draft.tasks.indices.contains(index) { draft.tasks[index] = $0 } })
    }

    private func remove(_ index: Int) {
        guard draft.tasks.indices.contains(index), draft.tasks.count > 1 else { return }
        let text = draft.tasks.remove(at: index)
        removed = text.isEmpty ? nil : (index, text)
    }

    private var models: some View {
        VStack(alignment: .leading, spacing: 6) {
            heading("Which model plays it?")
            modelRow(.haiku)
            if draft.model == .haiku && !keySaved {
                VStack(alignment: .leading, spacing: 6) {
                    SecureField("Anthropic key", text: $key, prompt: Text("Paste your Anthropic key"))
                        .textFieldStyle(.lab)
                        .accessibilityLabel("Anthropic key")
                    Text("Kept in this Mac\u{2019}s Keychain. It is never written to a log.")
                        .font(.lab(.caption)).foregroundStyle(LabColor.muted)
                }
                .padding(.leading, 26)
                .padding(.bottom, 6)
            }
            ForEach(ollama, id: \.self) { modelRow(.ollama($0)) }
            if ollama.isEmpty {
                Text("No model on this Mac can play yet. Ollama models that see pictures show here.")
                    .font(.lab(.caption)).foregroundStyle(LabColor.muted).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func modelRow(_ model: LabNewbieModel) -> some View {
        let away = model == .haiku
        return choice(LabNewbieWords.modelName(model), detail: LabNewbieWords.modelLine(model),
                      symbol: away ? "arrow.up.right" : "desktopcomputer", tint: away ? LabColor.amber : LabColor.liveText,
                      chosen: draft.model == model) { draft.model = model }
    }

    private var limits: some View {
        VStack(alignment: .leading, spacing: 6) {
            heading("When does it stop?")
            HStack(spacing: 8) {
                Text("After").font(.lab(.small))
                LabPickButton(title: "Step limit", selection: $draft.maxSteps,
                              options: LabNewbieDraft.stepChoices.map { ($0, "\($0) steps") })
                Text("or").font(.lab(.small))
                LabPickButton(title: "Time limit", selection: $draft.maxMinutes,
                              options: LabNewbieDraft.minuteChoices.map { ($0, "\($0) minutes") })
            }
            Text("You can stop it at any time.").font(.lab(.caption)).foregroundStyle(LabColor.muted)
        }
    }
}
