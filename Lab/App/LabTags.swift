//
//  LabTags.swift
//
//  The screens of the moment tags (`LabTagRules.swift`): the names the observer chose, the colour of each tag, the keys
//  in every window of this app, the pill with Undo, and the small menu beside the note fields.
//
import AppKit
import SwiftUI

extension LabTag {
    /// DESIGN.md tokens, for glyphs, dots and ticks. Words beside them stay in the text colour.
    var color: Color {
        switch self {
        case .confused: return LabColor.amber
        case .bug: return LabColor.red
        case .quote: return LabColor.ink
        case .delight: return LabColor.liveText
        case .moment: return LabColor.muted
        }
    }
}

/// The observer's names for the four tags.
@MainActor
final class LabTagNames: ObservableObject {
    static let key = "labTagNames"
    static let shared = LabTagNames()

    @Published private(set) var stored: [String: String]
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        stored = defaults.dictionary(forKey: Self.key) as? [String: String] ?? [:]
    }

    func name(_ tag: LabTag) -> String { LabTagRules.name(of: tag, in: stored) }
    func mark(_ tag: LabTag) -> LabNoteMark { LabNoteMark(tag: tag, name: name(tag)) }

    /// Kept as typed; `name` cleans it up, so a field can be empty while it is being retyped.
    func set(_ typed: String, for tag: LabTag) {
        stored[tag.rawValue] = typed.isEmpty || typed == tag.defaultName ? nil : String(typed.prefix(LabTagRules.maxNameLength))
        defaults.set(stored, forKey: Self.key)
    }

    func reset() {
        stored = [:]
        defaults.removeObject(forKey: Self.key)
    }
}

// MARK: Keys

/// 1 to 4 and 0 in every window that says which machines it is about. The keys go through untouched when no take runs,
/// while a text field has the cursor, and while the tester has the keyboard.
@MainActor
final class LabMarkKeys {
    static let shared = LabMarkKeys()

    private struct Entry {
        weak var window: NSWindow?
        let captured: () -> Bool
        let scope: () -> LabMarkScope?
        let fleet: () -> LabControlRoomModel?
        /// In a lab's session a tag is a note on the server. False: this window is not in one.
        let lab: ((LabTag, _ check: Bool) -> Bool)?
    }
    private var entries: [ObjectIdentifier: Entry] = [:]
    private var monitor: Any?

    /// `captured`: the tester has this window's keyboard, so the bare digit keys are theirs. The menu bar still means this
    /// window's machines. `scope` nil: there is nothing to mark here.
    func register(_ window: NSWindow, fleet: LabControlRoomModel, captured: @escaping () -> Bool = { false },
                  lab: ((LabTag, Bool) -> Bool)? = nil, scope: @escaping () -> LabMarkScope?) {
        entries = entries.filter { $0.value.window != nil }
        entries[ObjectIdentifier(window)] = Entry(window: window, captured: captured, scope: scope, fleet: { [weak fleet] in fleet }, lab: lab)
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            MainActor.assumeIsolated { self?.take(event) == true ? nil : event }
        }
    }

    /// The scope of the window being typed into, for the menu bar's items.
    func keyScope() -> LabMarkScope? { NSApp.keyWindow.flatMap(scope(for:)) }

    func scope(for window: NSWindow) -> LabMarkScope? {
        guard let entry = entries[ObjectIdentifier(window)], entry.window === window else { return nil }
        return entry.scope()
    }

    private func take(_ event: NSEvent) -> Bool {
        guard let window = event.window, let entry = entries[ObjectIdentifier(window)], entry.window === window,
              window.attachedSheet == nil, !LabMenus.shared.isOpen(in: window), let fleet = entry.fleet() else { return false }
        if entry.captured() || (window.firstResponder as? LabControlCaptureView)?.isCaptured == true { return false }
        let flags = event.modifierFlags.intersection([.command, .control, .option, .shift])
        let inLab = entry.lab?(.moment, true) == true
        guard let tag = LabTagRules.key(characters: event.charactersIgnoringModifiers ?? "", command: flags.contains(.command),
                                        otherModifiers: !flags.subtracting(.command).isEmpty,
                                        recording: inLab || fleet.state.isRunning, typing: window.firstResponder is NSText),
              let scope = entry.scope() else { return false }
        if inLab { if !event.isARepeat { _ = entry.lab?(tag, false) }; return true }
        if !event.isARepeat { fleet.mark(tag, scope: scope) }
        return true
    }
}

// MARK: The pill

/// "Marked: Confused · Lab-01 · 3:12" with Undo, for as long as it can be undone.
struct LabMarkPill: View {
    @ObservedObject var fleet: LabControlRoomModel

    var body: some View {
        if let receipt = fleet.lastMark {
            HStack(spacing: 8) {
                Image(systemName: receipt.mark.tag.symbol).labIcon(13, .semibold)
                    .foregroundStyle(receipt.mark.tag.color).accessibilityHidden(true)
                Text(receipt.text).lineLimit(1).monospacedDigit()
                Button("Undo") { fleet.undoMark() }
                    .buttonStyle(.labPill(.quiet, .mini)).labHandCursor()
            }
            .labPill(trailing: LabPill.inset)
            .fixedSize()
            .labArrowCursor()
            .accessibilityElement(children: .contain)
        }
    }
}

// MARK: The menu

/// The choices: the four tags with their keys, then Mark moment.
struct LabTagList: View {
    @ObservedObject var names = LabTagNames.shared
    /// Whom the mark is about, "Lab-01" or "all machines".
    let who: String
    let choose: (LabTag) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("Mark \(who)").font(.lab(.caption, .semibold)).foregroundStyle(LabColor.muted).lineLimit(1)
                .padding(.horizontal, 8).padding(.bottom, 4)
            ForEach(LabTag.named, id: \.self) { row($0, names.name($0)) }
            Rectangle().fill(LabColor.line).frame(height: 1).padding(.vertical, 4)
            row(.moment, "Mark moment")
            HStack {
                Spacer()
                SettingsLink { Text("Rename tags\u{2026}") }.buttonStyle(.plain).labLink(.caption)
            }
            .padding(.horizontal, 8).padding(.top, 8)
        }
        .padding(8)
        .frame(width: 230)
        .labPopover()
    }

    private func row(_ tag: LabTag, _ title: String) -> some View {
        LabTagRow(tag: tag, title: title) { choose(tag) }
    }
}

private struct LabTagRow: View {
    let tag: LabTag
    let title: String
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: tag.symbol).labIcon(13, .semibold).foregroundStyle(tag.color).frame(width: 16)
                    .accessibilityHidden(true)
                Text(title).font(.lab(.small, .semibold)).lineLimit(1)
                Spacer(minLength: 8)
                Text(tag.keyLabel).font(.system(size: 12, design: .monospaced)).foregroundStyle(LabColor.muted)
            }
            .padding(.horizontal, 10).frame(height: 32)
            .background(Capsule().fill(hovering ? LabColor.quiet : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}
