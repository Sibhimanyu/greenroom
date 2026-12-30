//
//  MeetingSheetWindow.swift
//  Greenroom
//
//  The Personal room, Edit meeting and New scheduled meeting panels, each in a
//  window of their own, centred on Home and kept on screen, like the setup
//  guide (OnboardingWindow.swift). As sheets they hung from Home's top and ran
//  down past the Dock; moving Home up to centre them was not liked either
//  (owner, 2026-11-29: "you could go for something like this", pointing at the
//  setup window). Home never moves. One panel at a time: opening another
//  brings the open one forward. Spec: meeting-edit-sheets R1.5.
//
import AppKit
import SwiftUI

private struct CloseMeetingWindowKey: EnvironmentKey {
    static let defaultValue: @MainActor () -> Void = {}
}

extension EnvironmentValues {
    /// Closes the panel's window (Cancel, after Save). In a panel window
    /// SwiftUI's `dismiss` does nothing, so the window hands this in.
    var closeMeetingWindow: @MainActor () -> Void {
        get { self[CloseMeetingWindowKey.self] }
        set { self[CloseMeetingWindowKey.self] = newValue }
    }
}

@MainActor
final class MeetingSheetWindowController: NSObject, NSWindowDelegate {
    static let shared = MeetingSheetWindowController()

    private var window: NSWindow?
    /// The person dragged the panel: stop re-centring it.
    private var movedByPerson = false
    private var placing = false

    func open<Content: View>(title: String, coordinator: CoordinatorController, @ViewBuilder content: () -> Content) {
        if let window {
            window.makeKeyAndOrderFront(nil)
            return
        }
        let root = content()
            .environmentObject(coordinator)
            .environment(\.closeMeetingWindow, { [weak self] in self?.close() })
            .tint(Brand.green)
        let host = NSHostingView(rootView: root)
        host.sizingOptions = [.preferredContentSize]
        let made = NSWindow(contentRect: NSRect(origin: .zero, size: host.fittingSize),
                            styleMask: [.titled, .closable], backing: .buffered, defer: false)
        made.contentView = host
        made.title = title
        made.titleVisibility = .hidden // the panel's own header carries the name
        made.titlebarAppearsTransparent = true
        made.isReleasedWhenClosed = false
        RoomsWindows.add(made, .everyday)
        made.delegate = self
        WindowFrost.install(in: made, solid: .windowBackgroundColor)
        window = made
        movedByPerson = false
        place(made)
        made.makeKeyAndOrderFront(nil)
    }

    /// Centred on Home and inside the screen at its current size. The panel
    /// measures its scroll area after it appears and grows, so this runs again
    /// on every resize until the person moves it (it once opened small, then
    /// grew down past the Dock).
    private func place(_ w: NSWindow) {
        let main = MainWindow.current
        let anchor = main?.isVisible == true ? main?.frame : nil
        guard let visible = (main?.screen ?? NSScreen.main)?.visibleFrame else { w.center(); return }
        let target = OnboardingPlacement.frame(size: w.frame.size, anchor: anchor, visible: visible)
        guard target != w.frame else { return }
        placing = true
        w.setFrame(target, display: true)
        placing = false
    }

    func windowDidResize(_ notification: Notification) {
        guard let w = notification.object as? NSWindow, w == window, !movedByPerson else { return }
        place(w)
    }

    func windowDidMove(_ notification: Notification) {
        guard let w = notification.object as? NSWindow, w == window, !placing else { return }
        // setFrame from SwiftUI's own resize also moves the origin; only a drag counts.
        if NSEvent.pressedMouseButtons != 0 { movedByPerson = true }
    }

    func close() {
        guard let window else { return }
        self.window = nil
        window.delegate = nil
        window.close()
    }

    func windowWillClose(_ notification: Notification) {
        guard let closing = notification.object as? NSWindow, closing == window else { return }
        window = nil
    }
}
