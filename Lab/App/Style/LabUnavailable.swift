//
//  LabUnavailable.swift
//
//  `.unavailable(because:)`: a button that cannot run now says why. nil leaves it as drawn; a reason fades it, stops
//  its action, and a press (click, Return, Space or its shortcut) opens a note with the reason, which goes by itself.
//  The reason is also the tooltip and the VoiceOver hint. The reason must come from the function that guards the
//  action, never a second copy of the condition. A menu row takes it as
//  `LabMenuRow.unavailable` and shows it under the title.
//

import SwiftUI

extension View {
    func unavailable(because reason: String?, shortcut: KeyboardShortcut? = nil) -> some View {
        modifier(LabUnavailableModifier(reason: reason, shortcut: shortcut))
    }
}

private struct LabUnavailableModifier: ViewModifier {
    let reason: String?
    let shortcut: KeyboardShortcut?

    @State private var showing = false
    @State private var dismissal: Task<Void, Never>?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let visibleSeconds: UInt64 = 4

    func body(content: Content) -> some View {
        content
            .disabled(reason != nil)
            .opacity(reason == nil ? 1 : 0.6)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: reason == nil)
            .overlay {
                if let reason {
                    // The press lands here, not on the inert button below.
                    Color.clear
                        .contentShape(Rectangle())
                        .onTapGesture { show(reason) }
                        .help(reason)
                        .focusable()
                        .focusEffectDisabled()
                        .onKeyPress(.return) { show(reason); return .handled }
                        .onKeyPress(.space) { show(reason); return .handled }
                        .accessibilityHidden(true)
                }
            }
            .background {
                if let reason, let shortcut {
                    Button("") { show(reason) }
                        .keyboardShortcut(shortcut)
                        .opacity(0).frame(width: 0, height: 0).allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
            .accessibilityHint(reason ?? "")
            .accessibilityAction(.default) { if let reason { show(reason) } }
            .labCardPopover(isPresented: $showing) { LabUnavailableNote(reason: reason ?? "") }
            .onChange(of: reason) { _, new in if new == nil { hide() } }
            .onDisappear { hide() }
    }

    private func show(_ reason: String) {
        showing = true
        AccessibilityNotification.Announcement(reason).post()
        dismissal?.cancel()
        dismissal = Task { @MainActor in
            try? await Task.sleep(nanoseconds: Self.visibleSeconds * 1_000_000_000)
            if !Task.isCancelled { showing = false }
        }
    }

    private func hide() {
        dismissal?.cancel()
        showing = false
    }
}

struct LabUnavailableNote: View {
    let reason: String

    var body: some View {
        Text(reason)
            .font(.lab(.small))
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
            .frame(width: 230, alignment: .leading)
            .padding(14)
            .labPopover()
    }
}
