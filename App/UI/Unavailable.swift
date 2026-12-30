//
//  Unavailable.swift
//  Greenroom
//
//  `.unavailable(because:)`: the one way a button that cannot run right now says why. The owner's rule (2026-12-15):
//  "When a button is disabled and the user tries to press it, the user should be informed what they are missing."
//
//    nil     the button is as it was drawn.
//    reason  it fades, its action cannot run, and a press (a click, Return or Space on it, or its shortcut) opens a
//            small popover under it with the reason. The popover goes after a few seconds or on the next click. The
//            reason is the hover tooltip and the VoiceOver hint; VoiceOver reads the button as dimmed, and its
//            default action speaks the reason.
//
//  Why not `.disabled(true)` alone: it swallows the click, so the person gets a dead button and no word. Here the
//  content is still disabled underneath (no action, no focus, dimmed for VoiceOver) and a transparent layer on top
//  takes the press. The reason string must come from the SAME pure function that guards the action
//  (`ButtonReasons`), never a second copy of the condition.
//
//  Menu items cannot use this (a disabled menu item never receives a click); give them `.help(reason)` where cheap.
//
import SwiftUI

extension View {
    /// nil: a normal button. A sentence: faded, inert, and it explains itself when pressed.
    /// `shortcut` is the button's own keyboard shortcut (for example `.defaultAction`), so that key shows the reason
    /// too while the button is unavailable.
    func unavailable(because reason: String?, shortcut: KeyboardShortcut? = nil) -> some View {
        modifier(UnavailableModifier(reason: reason, shortcut: shortcut))
    }
}

private struct UnavailableModifier: ViewModifier {
    let reason: String?
    let shortcut: KeyboardShortcut?

    @State private var showing = false
    @State private var dismissal: Task<Void, Never>?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// How long the reason stays up when nobody clicks away.
    static let visibleSeconds: UInt64 = 4

    @Environment(\.inRooms) private var inRooms

    func body(content: Content) -> some View {
        content
            .disabled(reason != nil)
            .opacity(reason == nil ? 1 : 0.45)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: reason == nil)
            .overlay {
                if let reason {
                    // The press lands here, not on the inert button below.
                    Color.clear
                        .contentShape(Rectangle())
                        .onTapGesture { show(reason) }
                        .help(inRooms ? "" : reason)
                        .focusable()
                        .focusEffectDisabled()   // a square accent ring round a rounded button reads as a bug; the popover is the feedback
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
            .modifier(SpeaksReason(reason: reason, show: show))
            .greenroomPopover(isPresented: inRooms ? .constant(false) : $showing) {
                UnavailableNote(reason: reason ?? "")
            }
            .overlay(alignment: .bottom) {
                if inRooms && showing, let reason {
                    Text(reason).font(.callout.weight(.semibold)).foregroundStyle(Brand.onAct)
                        .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 12).padding(.vertical, 6)
                        .frame(width: 240)
                        .background(Brand.ink, in: RoundedRectangle(cornerRadius: 12))
                        .alignmentGuide(.bottom) { $0[.top] - 8 }
                        .allowsHitTesting(false)
                }
            }
            .onChange(of: reason) { _, new in if new == nil { hide() } }
            .onDisappear { hide() }
    }

    /// Only an unavailable button gets these: an accessibility action set on an available one replaces the
    /// button's own, and VoiceOver's press then does nothing.
    private struct SpeaksReason: ViewModifier {
        let reason: String?
        let show: (String) -> Void

        @ViewBuilder func body(content: Content) -> some View {
            if let reason {
                content
                    .accessibilityHint(reason)
                    .accessibilityAction(.default) { show(reason) }
            } else {
                content
            }
        }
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

private struct InRoomsKey: EnvironmentKey { static let defaultValue = false }

extension EnvironmentValues {
    /// Set by the rooms screens: the reason shows as their own small label.
    var inRooms: Bool {
        get { self[InRoomsKey.self] }
        set { self[InRoomsKey.self] = newValue }
    }
}
