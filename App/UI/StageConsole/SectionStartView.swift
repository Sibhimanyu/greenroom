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
    /// The section running now (and the recording clock, in ms, it began at).
    var now: String?
    var since: Int?
    /// The presenters in the room, for one-click names (slot, name).
    var presenters: [SectionRules.Presenter] = []
    /// A take is running. Not recording: the button queues a section that opens the recording (sections.md SC26).
    var recording = true
    /// The queued section's name (asked for here or on the crew page), while not recording.
    var queued: String?
    var autoStart = true
}

enum SectionConsoleRules {
    static let heading = "Sections"
    static let intro = "Split the recording into parts, like chapters. Each part can be shared on its own."
    static let buttonTitle = "Start new section"
    static let buttonHelp = "Start a new section of the recording now (N). Name it, or leave it for \u{201C}Section 2\u{201D}."
    static let queueHelp = "Name the section the recording opens with (N). It starts when recording starts. Asking again replaces it."
    static let namePrompt = "Name (optional)"
    static let startTitle = "Start section"
    static let presentersLabel = "Presenters"

    /// The button is live before recording too: it queues the section (SC26), the same as on the crew page.
    static func buttonEnabled(_ s: SectionConsoleState) -> Bool { true }

    /// "Now: Section 2 \u{00B7} from 12:04"; before recording the queued name (the crew page's words), else what the button does.
    static func line(_ s: SectionConsoleState) -> String {
        if !s.recording { return s.queued.map { SectionRules.queuedLine($0) } ?? SectionRules.queueHint }
        let since = s.since.map { SectionRules.clock(ms: $0) }
        return SectionRules.nowLine(s.now, since: since) ?? "No section yet."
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
        let enabled = SectionConsoleRules.buttonEnabled(state)
        VStack(alignment: .leading, spacing: 8) {
            Text(SectionConsoleRules.heading.uppercased())
                .font(.system(size: 10, weight: .semibold)).tracking(0.6).foregroundStyle(.secondary)
                .accessibilityAddTraits(.isHeader)
            Text(SectionConsoleRules.intro).font(.system(size: 11)).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Button { open.toggle() } label: {
                Label(SectionConsoleRules.buttonTitle, systemImage: "rectangle.split.1x2")
                    .font(.system(size: 12, weight: .semibold))
                    .padding(.horizontal, 10).padding(.vertical, 6)
                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.primary.opacity(0.08)))
                    .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Color.primary.opacity(0.12), lineWidth: 1))
            }
            .buttonStyle(.plain)
            .keyboardShortcut("n", modifiers: [])
            .unavailable(because: enabled ? nil : SectionConsoleRules.queueHelp)
            .help(state.recording ? SectionConsoleRules.buttonHelp : SectionConsoleRules.queueHelp)
            .accessibilityLabel(SectionConsoleRules.buttonTitle)
            .accessibilityHint(state.recording ? "Starts a new section of the recording" : "Queues a section that starts when recording starts")
            .greenroomPopover(isPresented: $open) {
                SectionNamePopover(presenters: state.presenters) { name, slot in
                    open = false
                    start(name, slot)
                }
            }
            Text(SectionConsoleRules.line(state)).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
            Toggle(isOn: Binding(get: { state.autoStart }, set: setAuto)) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(SectionSettings.title).font(.system(size: 12)).foregroundStyle(.primary)
                    Text(SectionSettings.help).font(.system(size: 11)).foregroundStyle(.secondary)
                }
                .fixedSize(horizontal: false, vertical: true)
            }
            .toggleStyle(.switch).controlSize(.small).tint(Brand.green)
        }
    }
}

/// The name box and the presenters, in the popover below the button.
struct SectionNamePopover: View {
    let presenters: [SectionRules.Presenter]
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
