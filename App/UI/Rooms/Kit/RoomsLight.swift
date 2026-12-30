//
//  RoomsLight.swift
//  Greenroom Rooms
//
//  What keeps the main thread free: a long panel list makes only the rows in view, and what moves by itself does so
//  only while its window can be seen. No engine, and test-compiled.
//

import AppKit
import SwiftUI

/// The long list inside a panel\u{2019}s scrolling page. 40 people or 30 questions made all at once held the main
/// thread for about 40 ms at every opening.
struct RoomsLazyRows<Rows: View>: View {
    var alignment: HorizontalAlignment = .leading
    var spacing: CGFloat = 0
    @ViewBuilder var rows: Rows

    var body: some View { LazyVStack(alignment: alignment, spacing: spacing) { rows } }
}

/// `.symbolEffect(.pulse)`, stopped while the window is hidden or covered: there macOS runs the pulse as fast as the
/// main thread goes, and the room window is taken out while you share with the take still running.
struct RoomsSeenPulse: ViewModifier {
    let isActive: Bool
    @State private var seen = false

    func body(content: Content) -> some View {
        // Taken off, not only switched off: `isActive: false` does not stop one already running unseen.
        Group {
            if isActive && seen { content.symbolEffect(.pulse) } else { content }
        }
        .background(RoomsWindowSeen(seen: $seen))
    }
}

/// For what moves many times a second: `seen` is false while the window is hidden or covered, and a `TimelineView`
/// must rest then. There one with a short step runs as fast as the main thread goes: a whole core.
struct RoomsWhileSeen<Content: View>: View {
    @ViewBuilder var content: (_ seen: Bool) -> Content
    @State private var seen = false

    var body: some View { content(seen).background(RoomsWindowSeen(seen: $seen)) }
}

/// Live pictures in a window of their own: made only while it can be seen (uncovered, and on a screen that is there),
/// and at once as it is seen again. Never for the audience screen itself (`RoomScreen`), which is never stopped.
@MainActor final class RoomsSeenTicks {
    private weak var window: NSWindow?
    private let tick: () -> Void
    private let unseen: () -> Void
    private var timer: Timer?
    private var watch: NSObjectProtocol?

    static func isSeen(_ window: NSWindow?) -> Bool { window?.occlusionState.contains(.visible) == true }

    /// `unseen`: called instead at each step while it can\u{2019}t be seen, for what has to go on.
    init(_ window: NSWindow, every: TimeInterval = 0.1, unseen: @escaping () -> Void = {}, tick: @escaping () -> Void) {
        self.window = window
        self.unseen = unseen
        self.tick = tick
        // The clock runs on and looks each time, so a notice that never comes costs a tenth of a second, not the pictures.
        timer = Timer.scheduledTimer(withTimeInterval: every, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tickIfSeen() }
        }
        watch = NotificationCenter.default.addObserver(forName: NSWindow.didChangeOcclusionStateNotification,
                                                       object: window, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.tickIfSeen() }
        }
    }

    private func tickIfSeen() { if Self.isSeen(window) { tick() } else { unseen() } }

    func stop() {
        timer?.invalidate()
        timer = nil
        if let watch { NotificationCenter.default.removeObserver(watch) }
        watch = nil
    }
}

/// Says whether its window can be seen, as it changes.
private struct RoomsWindowSeen: NSViewRepresentable {
    @Binding var seen: Bool

    func makeNSView(context: Context) -> Watch { Watch() }

    func updateNSView(_ view: Watch, context: Context) {
        view.say = { if seen != $0 { seen = $0 } }
        view.tell()
    }

    final class Watch: NSView {
        var say: (Bool) -> Void = { _ in }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            NotificationCenter.default.removeObserver(self)
            if let window {
                NotificationCenter.default.addObserver(self, selector: #selector(tell),
                                                       name: NSWindow.didChangeOcclusionStateNotification, object: window)
            }
            tell()
        }

        /// A turn later: it is asked for while the view is being drawn.
        @objc func tell() {
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.say(self.window?.occlusionState.contains(.visible) == true)
            }
        }
    }
}
