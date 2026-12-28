//
//  LabTopBar.swift
//
//  The top of Lab's windows: a white bar 68 high in place of the system's toolbar, with the window's own three dots
//  in it (`labWindowChrome`). Its empty parts drag the window; a double click there does what the title bar would.
//

import AppKit
import SwiftUI

private struct LabWindowDotsKey: EnvironmentKey { static let defaultValue = false }

extension EnvironmentValues {
    /// Draw the three dots, where there is no window to give them (off-screen renders).
    var labWindowDots: Bool {
        get { self[LabWindowDotsKey.self] }
        set { self[LabWindowDotsKey.self] = newValue }
    }
}

/// Leading things, a centred thing and trailing things. When the three do not fit with the middle one centred, it
/// takes the room between the other two.
struct LabTopBar<Leading: View, Center: View, Trailing: View>: View {
    var fullScreen = false
    @ViewBuilder var leading: Leading
    @ViewBuilder var center: Center
    @ViewBuilder var trailing: Trailing
    @Environment(\.labWindowDots) private var dots

    var body: some View {
        LabBarLayout(spacing: 14) {
            HStack(spacing: 14) {
                if !fullScreen {
                    // Room for the window's three dots, which sit here.
                    HStack(spacing: 9) {
                        if dots { ForEach(0..<3, id: \.self) { _ in Circle().fill(LabColor.quietDeep).frame(width: 14, height: 14) } }
                    }
                    .frame(width: 66, alignment: .leading)
                }
                leading
            }
            HStack(spacing: 10) { center }
            HStack(spacing: 10) { trailing }
        }
        .padding(.leading, 20)
        .padding(.trailing, 18)
        .frame(height: LabSpace.topBar)
        .frame(maxWidth: .infinity)
        .background { LabDragArea() }
        .background(LabColor.surface)
    }
}

/// Three subviews: the first at the left, the third at the right, the second centred on the whole width or, when that
/// would overlap, centred in what is left.
private struct LabBarLayout: Layout {
    let spacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let ideal = subviews.map { $0.sizeThatFits(.unspecified) }
        let width = proposal.width ?? ideal.map(\.width).reduce(0, +) + spacing * 2
        return CGSize(width: width, height: proposal.height ?? ideal.map(\.height).max() ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard subviews.count == 3 else { return }
        let trailing = subviews[2].sizeThatFits(.unspecified).width
        let middle = subviews[1].sizeThatFits(.unspecified).width
        // The leading side is the one that gives way (its title shortens).
        let leading = min(subviews[0].sizeThatFits(.unspecified).width,
                          max(0, bounds.width - trailing - middle - (middle > 0 ? spacing * 2 : spacing)))
        subviews[0].place(at: CGPoint(x: bounds.minX, y: bounds.midY), anchor: .leading,
                          proposal: ProposedViewSize(width: leading, height: bounds.height))
        subviews[2].place(at: CGPoint(x: bounds.maxX, y: bounds.midY), anchor: .trailing,
                          proposal: ProposedViewSize(width: trailing, height: bounds.height))
        let low = bounds.minX + leading + spacing + middle / 2
        let high = bounds.maxX - trailing - spacing - middle / 2
        let x = max(low, min(bounds.midX, high))
        subviews[1].place(at: CGPoint(x: x, y: bounds.midY), anchor: .center,
                          proposal: ProposedViewSize(width: middle, height: bounds.height))
    }
}

/// The bar's empty parts move the window.
private struct LabDragArea: NSViewRepresentable {
    final class Area: NSView {
        override func mouseDown(with event: NSEvent) {
            guard event.clickCount == 2 else { window?.performDrag(with: event); return }
            switch UserDefaults.standard.string(forKey: "AppleActionOnDoubleClick") {
            case "Minimize": window?.performMiniaturize(nil)
            case "None": break
            default: window?.performZoom(nil)
            }
        }
    }
    func makeNSView(context: Context) -> Area { Area() }
    func updateNSView(_ view: Area, context: Context) {}
}

extension View {
    /// Put on the root of a window that draws a `LabTopBar`: no system title bar, and the three dots centred in the bar.
    func labWindowChrome() -> some View {
        ignoresSafeArea(.container, edges: .top)
            .toolbarBackground(.hidden, for: .windowToolbar)
            .background(LabWindowChrome())
    }
}

private struct LabWindowChrome: NSViewRepresentable {
    final class Probe: NSView {
        private var observers: [NSObjectProtocol] = []

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            observers.forEach(NotificationCenter.default.removeObserver)
            observers = []
            guard let window else { return }
            window.styleMask.insert(.fullSizeContentView)
            window.titlebarAppearsTransparent = true
            window.titleVisibility = .hidden
            window.titlebarSeparatorStyle = .none
            // AppKit puts the dots back on its own at these times.
            for name in [NSWindow.didUpdateNotification, NSWindow.didResizeNotification, NSWindow.didExitFullScreenNotification] {
                observers.append(NotificationCenter.default.addObserver(forName: name, object: window, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated { self?.centreDots() }
                })
            }
            centreDots()
        }

        deinit { observers.forEach(NotificationCenter.default.removeObserver) }

        private func centreDots() {
            guard let window, !window.styleMask.contains(.fullScreen),
                  let close = window.standardWindowButton(.closeButton),
                  let holder = close.superview?.superview, let frame = holder.superview else { return }
            let height = LabSpace.topBar
            if holder.frame.height != height {
                holder.frame = NSRect(x: holder.frame.minX, y: frame.bounds.height - height, width: holder.frame.width, height: height)
            }
            let buttons: [NSWindow.ButtonType] = [.closeButton, .miniaturizeButton, .zoomButton]
            for (index, type) in buttons.enumerated() {
                guard let button = window.standardWindowButton(type), let row = button.superview else { continue }
                let y = (row.frame.height - button.frame.height) / 2
                let x = 22 + CGFloat(index) * 23
                if button.frame.origin != NSPoint(x: x, y: y) { button.setFrameOrigin(NSPoint(x: x, y: y)) }
            }
        }
    }

    func makeNSView(context: Context) -> Probe { Probe() }
    func updateNSView(_ view: Probe, context: Context) {}
}
