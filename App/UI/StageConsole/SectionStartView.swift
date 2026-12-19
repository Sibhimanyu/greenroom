//
//  SectionStartView.swift
//  Greenroom
//
//  The Stage console's "New section" (docs/specs/sections.md SC5 to SC8): a button, key N while the console has focus, a name popover (a text
//  field and the room's presenters) and a "Now: <name>" line. Plain values in, closures out, so the off-screen render draws the real thing
//  (scripts/render/sections.sh). Tokens only: green is `Brand.green` / `Brand.text`.
//
import SwiftUI

/// What the section card shows, as plain values.
struct SectionConsoleState: Equatable {
    /// The section running now, and one waiting for the next take.
    var now: String?
    var held: String?
    /// The presenters in the room, for one-click names (slot, name).
    var presenters: [SectionRules.Presenter] = []
    /// A take is running (the button says what happens when it is not).
    var recording = true
    var autoStart = true
}

enum SectionConsoleRules {
    static let buttonTitle = "New section"
    static let buttonHelp = "Start a new section of the recording now (N). Name it, or leave it for \u{201C}Section 2\u{201D}."
    static let namePrompt = "Name (optional)"
    static let startTitle = "Start section"
    static let presentersLabel = "Presenters"

    /// The second line under the button: what is running, or what waits.
    static func line(_ s: SectionConsoleState) -> String? {
        if let held = s.held { return "\u{201C}\(held)\u{201D} \u{00B7} \(SectionRules.heldLine)" }
        if let now = SectionRules.nowLine(s.now) { return now }
        return s.recording ? nil : "Sections start with the recording."
    }

    /// One-click names: the presenters by their own names.
    static func presenterNames(_ list: [SectionRules.Presenter]) -> [(slot: Int, name: String)] {
        list.sorted { $0.slot < $1.slot }.map { ($0.slot, SectionRules.presenterName($0)) }
    }
}

struct SectionStartCard: View {
    let state: SectionConsoleState
    var start: (String, Int?) -> Void = { _, _ in }
    var setAuto: (Bool) -> Void = { _ in }
    /// The render opens the popover at once.
    @State private var open: Bool

    init(state: SectionConsoleState, open: Bool = false, start: @escaping (String, Int?) -> Void = { _, _ in },
         setAuto: @escaping (Bool) -> Void = { _ in }) {
        self.state = state; self.start = start; self.setAuto = setAuto
        _open = State(initialValue: open)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Button { open.toggle() } label: {
                    Label(SectionConsoleRules.buttonTitle, systemImage: "rectangle.split.1x2")
                        .font(.system(size: 12, weight: .semibold))
                        .padding(.horizontal, 10).padding(.vertical, 6)
                        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.primary.opacity(0.08)))
                        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Color.primary.opacity(0.12), lineWidth: 1))
                }
                .buttonStyle(.plain)
                .keyboardShortcut("n", modifiers: [])
                .help(SectionConsoleRules.buttonHelp)
                .accessibilityLabel(SectionConsoleRules.buttonTitle)
                .accessibilityHint("Starts a new section of the recording")
                .greenroomPopover(isPresented: $open) {
                    SectionNamePopover(presenters: state.presenters, held: !state.recording) { name, slot in
                        open = false
                        start(name, slot)
                    }
                }
                if let now = state.held == nil ? SectionRules.nowLine(state.now) : nil {
                    Text(now).font(.system(size: 12, weight: .medium)).foregroundStyle(Brand.text).lineLimit(1)
                        .accessibilityLabel(now)
                }
                Spacer(minLength: 0)
            }
            if let line = SectionConsoleRules.line(state), state.held != nil || state.now == nil {
                Text(line).font(.system(size: 12, weight: .medium)).foregroundStyle(Brand.text)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityLabel(line)
            }
            Toggle(isOn: Binding(get: { state.autoStart }, set: setAuto)) {
                Text(SectionSettings.title).font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            .toggleStyle(.switch).controlSize(.small).tint(Brand.green)
            .help(SectionSettings.help)
        }
    }
}

/// The name box and the presenters, in the popover below the button.
struct SectionNamePopover: View {
    let presenters: [SectionRules.Presenter]
    var held = false
    var start: (String, Int?) -> Void
    @State private var name = ""
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(SectionConsoleRules.buttonTitle).font(.system(size: 13, weight: .semibold))
            TextField(SectionConsoleRules.namePrompt, text: $name)
                .textFieldStyle(.roundedBorder).focused($focused)
                .onSubmit { start(name, nil) }
                .onChange(of: name) { name = String(name.prefix(SectionRules.maxName)) }
                .accessibilityLabel("Section name")
            let names = SectionConsoleRules.presenterNames(presenters)
            if !names.isEmpty {
                Text(SectionConsoleRules.presentersLabel.uppercased())
                    .font(.system(size: 10, weight: .semibold)).tracking(0.6).foregroundStyle(.secondary)
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(names, id: \.slot) { p in
                        Button { start(p.name, p.slot) } label: {
                            HStack(spacing: 6) {
                                Image(systemName: "person.fill").font(.system(size: 10))
                                Text(p.name).font(.system(size: 12)).lineLimit(1)
                                Spacer(minLength: 0)
                            }
                            .padding(.horizontal, 8).padding(.vertical, 5)
                            .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color.primary.opacity(0.07)))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            if held { Text(SectionRules.heldLine).font(.system(size: 11)).foregroundStyle(.secondary) }
            HStack {
                Spacer(minLength: 0)
                Button(SectionConsoleRules.startTitle) { start(name, nil) }
                    .buttonStyle(.borderedProminent).tint(Brand.labelFill).controlSize(.small)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(14)
        .frame(width: 260)
        .onAppear { focused = true }
    }
}
