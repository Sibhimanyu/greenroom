//
//  RoomsWindowChrome.swift
//  Greenroom Rooms
//
//  The rooms window has no title bar of its own: the page's 68-point bar is it, and holds the window's
//  buttons. One piece for the app's window and Rooms Sample's, so the sample's pictures show what the app does.
//
//  In the app the window is SwiftUI's, which writes its appearance and title bar again on every update of the
//  scene, undoing anything set on the NSWindow: that was the grey strip. So the root declares them
//  (`roomsWindowStyle`) and SwiftUI writes our values itself; `apply` covers only what it leaves alone.
//

import AppKit
import os
import SwiftUI

extension View {
    /// On the rooms window's root: light also when macOS is dark, and no title bar drawn over the page.
    @ViewBuilder func roomsWindowStyle() -> some View {
        let styled = preferredColorScheme(.light).toolbarBackground(.hidden, for: .windowToolbar)
        if #available(macOS 15, *) {
            styled.toolbar(removing: .title)
        } else {
            styled
        }
    }
}

/// Put behind the window's root.
struct RoomsWindowChrome: NSViewRepresentable {
    /// The bar the window\u{2019}s buttons are centred in.
    var height: CGFloat = RoomsLayout.titleBar
    /// The app\u{2019}s own window: it first comes up on the main display (`RoomsFirstPlace`).
    var startsOnMain = false

    func makeNSView(context: Context) -> NSView {
        let probe = Probe(frame: .zero)
        probe.height = height
        probe.startsOnMain = startsOnMain
        return probe
    }
    func updateNSView(_ view: NSView, context: Context) { (view as? Probe)?.keep() }

    private final class Probe: NSView {
        var height = RoomsLayout.titleBar
        var startsOnMain = false
        private var watching: [NSObjectProtocol] = []
        private var observed: [NSKeyValueObservation] = []
        #if DEBUG
        private var check: Timer?
        private var reported = "unchecked"
        #endif

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            watching.forEach(NotificationCenter.default.removeObserver)
            watching = []
            observed = []
            #if DEBUG
            check?.invalidate()
            check = nil
            #endif
            guard let window else { return }
            if startsOnMain { RoomsFirstPlace.settle(window) }
            keep()
            // An inactive window processes no events, so what SwiftUI sets after this is seen as it is set.
            let again: () -> Void = { [weak self] in DispatchQueue.main.async { MainActor.assumeIsolated { self?.keep() } } }
            observed = [
                window.observe(\.titlebarAppearsTransparent) { _, _ in again() },
                window.observe(\.styleMask) { _, _ in again() },
                window.observe(\.titleVisibility) { _, _ in again() },
                window.observe(\.toolbar) { _, _ in again() },
            ]
            // And once the window has settled, for what none of these tell.
            for delay in [0.0, 0.3, 1.5] {
                DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in MainActor.assumeIsolated { self?.keep() } }
            }
            // The system resizes the buttons' holder and moves them on its own, also in a window nobody is using.
            let holder = window.standardWindowButton(.closeButton)?.superview?.superview
            for view in [holder, window.standardWindowButton(.closeButton)].compactMap({ $0 }) {
                view.postsFrameChangedNotifications = true
                watching.append(NotificationCenter.default.addObserver(forName: NSView.frameDidChangeNotification,
                                                                       object: view, queue: nil) { _ in again() })
            }
            #if DEBUG
            // Says in the log when the grey strip is over the page, and when it goes: a later check reads this.
            check = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] timer in
                MainActor.assumeIsolated {
                    guard let self, let window = self.window else { return timer.invalidate() }
                    // Nothing can be over a page nobody sees.
                    guard window.occlusionState.contains(.visible) else { return }
                    let now = RoomsWindowChrome.strip(in: window) ?? ""
                    guard now != self.reported else { return }
                    self.reported = now
                    let words = now.isEmpty ? "rooms title bar: clear" : "rooms title bar: GREY STRIP, \(now)"
                    Logger(subsystem: "rooms", category: "titlebar").error("\(words, privacy: .public)")
                    FileHandle.standardError.write(Data((words + "\n").utf8))
                }
            }
            check?.tolerance = 0.5
            #endif
            // SwiftUI puts its own title bar back when a page or its toolbar changes: seen and undone at once.
            for name in [NSWindow.didUpdateNotification, NSWindow.didResizeNotification,
                         NSWindow.didExitFullScreenNotification, NSWindow.didEnterFullScreenNotification] {
                watching.append(NotificationCenter.default.addObserver(forName: name, object: window, queue: nil) { [weak self] _ in
                    MainActor.assumeIsolated { self?.keep() }
                })
            }
        }

        func keep() {
            guard let window else { return }
            RoomsWindowChrome.apply(to: window, height: height)
        }
    }

    /// The window as the rooms pages need it. Cheap when nothing has changed.
    static func apply(to window: NSWindow, height: CGFloat = RoomsLayout.titleBar) {
        if !window.styleMask.contains(.fullSizeContentView) { window.styleMask.insert(.fullSizeContentView) }
        if !window.titlebarAppearsTransparent { window.titlebarAppearsTransparent = true }
        if window.titleVisibility != .hidden { window.titleVisibility = .hidden }
        if window.titlebarSeparatorStyle != .none { window.titlebarSeparatorStyle = .none }
        // A toolbar left empty by a page that has gone would still take the clicks on our bar.
        if let toolbar = window.toolbar, toolbar.isVisible == toolbar.items.isEmpty { toolbar.isVisible = !toolbar.items.isEmpty }
        centreButtons(in: window, height: height)
    }

    /// Why the system's strip would be drawn over the page, or the buttons cut off; nil when all is well.
    static func strip(in window: NSWindow) -> String? {
        guard !window.styleMask.contains(.fullScreen) else { return nil }
        var wrong: [String] = []
        if !window.styleMask.contains(.fullSizeContentView) { wrong.append("the page stops under the title bar") }
        if !window.titlebarAppearsTransparent { wrong.append("the title bar is opaque") }
        if window.titleVisibility != .hidden { wrong.append("the window's title shows") }
        if window.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) != .aqua { wrong.append("the window is dark") }
        if window.toolbar?.items.isEmpty != false, let button = window.standardWindowButton(.closeButton),
           let bar = button.superview, !bar.bounds.contains(button.frame) {
            wrong.append("the window's buttons are cut off")
        }
        return wrong.isEmpty ? nil : wrong.joined(separator: "; ")
    }

    /// The red, yellow and green buttons, centred in our bar where the sample draws its dots. The system puts
    /// them back on a resize, so this runs on every update. Full screen has its own strip: left alone.
    private static func centreButtons(in window: NSWindow, height: CGFloat) {
        let buttons = [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton]
            .compactMap(window.standardWindowButton)
        // With a system toolbar (the Sessions pages) the system places them, beside its own items.
        guard !window.styleMask.contains(.fullScreen), buttons.count == 3, window.toolbar?.items.isEmpty != false,
              let holder = buttons[0].superview?.superview else { return }
        var frame = holder.frame
        if frame.height != height || frame.maxY != window.frame.height {
            frame.size.height = height
            frame.origin.y = window.frame.height - height
            holder.frame = frame
        }
        for (index, button) in buttons.enumerated() {
            let wanted = NSPoint(x: 22 + CGFloat(index) * 20, y: ((height - button.frame.height) / 2).rounded())
            if button.frame.origin != wanted { button.setFrameOrigin(wanted) }
        }
    }
}
