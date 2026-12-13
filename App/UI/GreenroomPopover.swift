//
//  GreenroomPopover.swift
//
//  Greenroom's one popover, built the way AppKit builds its own. It always
//  hangs below its button and never changes side. A SwiftUI `.popover` is an
//  NSPopover, and NSPopover re-places itself whenever its content size changes
//  and no longer fits, so a popup that grows (a toggle that reveals a slider)
//  jumped above its button. Never use a bare `.popover` for a button.
//
//  Structure (the panel frame is exactly the visible rounded body):
//    Panel           borderless NSPanel, child of the anchor's window; clear and
//                    non-opaque, `hasShadow` on: the WINDOW shadow, which macOS
//                    derives from the drawn pixels, so it follows the rounded
//                    shape. `invalidateShadow()` after every resize.
//      Container     layer-backed, continuous corner radius, masksToBounds
//        Glass       `GreenroomGlassAppKit.makeBacking` (NSGlassEffectView on 26)
//          Scroll    NSScrollView: overlay scroller, elastic, 8 pt insets
//            Document flipped view holding the NSHostingView of the content
//  Scrolling is pure AppKit: moving the clip view never touches SwiftUI. The
//  content is measured (the hosting view's fitting size) only when SwiftUI
//  says its ideal size changed, on the next run-loop turn; panel height =
//  min(content + insets, room below), from `PopoverPlacement`.
//
//  Key window: the panel takes key (so Escape and the first scroll go to it)
//  only when Greenroom is already active and the anchor's window is key, the
//  normal case of a click in our own window. It never activates the app: an
//  activation over another app's full-screen desktop drags windows or jumps
//  Spaces (1.8.3, MeetingMenuPanel). Closing hands key back to the anchor's
//  window.
//
//  Environment: the content is a closure, so what it captures comes along
//  (objects, bindings). Nothing here forwards the call site's
//  `@EnvironmentObject`s (SwiftUI has no way to); a panel that needs one must
//  capture it or take it as a parameter. The panel's appearance is the anchor
//  window's, and the brand tint is applied here.
//
import AppKit
import SwiftUI

extension View {
    func greenroomPopover<Content: View>(
        isPresented: Binding<Bool>,
        @ViewBuilder content: @escaping () -> Content
    ) -> some View {
        background(PopoverAnchor(isPresented: isPresented, content: { AnyView(content()) }))
    }
}

// MARK: - Anchor (the view the popup hangs from)

private struct PopoverAnchor: NSViewRepresentable {
    @Binding var isPresented: Bool
    let content: () -> AnyView

    func makeNSView(context: Context) -> AnchorView { AnchorView() }

    func updateNSView(_ view: AnchorView, context: Context) {
        view.binding = $isPresented
        if !isPresented {
            view.closedWhileTrue = false
            PopoverController.shared.dismiss(anchor: view)
        } else if !view.closedWhileTrue {
            PopoverController.shared.present(anchor: view, content: content())
        }
    }

    static func dismantleNSView(_ view: AnchorView, coordinator: ()) {
        PopoverController.shared.dismiss(anchor: view)
    }
}

final class AnchorView: NSView {
    var binding: Binding<Bool>?
    /// The popup was closed by us (click outside, Escape...) and the binding
    /// has not caught up yet; do not reopen on the next view update.
    var closedWhileTrue = false

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil { PopoverController.shared.dismiss(anchor: self) }
    }

    override func layout() {
        super.layout()
        PopoverController.shared.reposition(anchor: self)
    }

    func closeBinding() {
        let binding = binding
        DispatchQueue.main.async { binding?.wrappedValue = false }
    }
}

// MARK: - Controller (one open at a time)

@MainActor
private final class PopoverController {
    static let shared = PopoverController()

    private static let gap: CGFloat = 8
    private static let margin: CGFloat = 12
    private static let radius: CGFloat = 16
    /// Room above and below the scrolling content (scroll view content insets).
    private static let inset: CGFloat = 8

    private final class Panel: NSPanel {
        override var canBecomeKey: Bool { true }
        override var canBecomeMain: Bool { false }
    }

    /// The hosting view tells us when SwiftUI's ideal size changes; that is
    /// the only time the panel is measured again.
    private final class Host: NSHostingView<AnyView> {
        var onIdealChange: () -> Void = {}
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func invalidateIntrinsicContentSize() {
            super.invalidateIntrinsicContentSize()
            onIdealChange()
        }
        #if DEBUG
        override func layout() {
            PopoverDebug.layoutPasses += 1
            let t = CACurrentMediaTime(); super.layout(); PopoverDebug.layoutTime += CACurrentMediaTime() - t
        }
        #endif
    }

    private final class Scroll: NSScrollView {
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    }

    /// Only the height scrolls: the clip never leaves the left edge (`PopoverPlacement.horizontalOrigin`).
    private final class Clip: NSClipView {
        override func constrainBoundsRect(_ proposedBounds: NSRect) -> NSRect {
            var rect = super.constrainBoundsRect(proposedBounds)
            rect.origin.x = PopoverPlacement.horizontalOrigin(proposed: rect.origin.x,
                                                              documentWidth: documentView?.frame.width ?? 0,
                                                              clipWidth: bounds.width)
            return rect
        }
    }

    private final class Document: NSView {
        override var isFlipped: Bool { true }
    }

    private weak var anchor: AnchorView?
    private weak var anchorWindow: NSWindow?
    private var panel: Panel?
    private var host: Host?
    private var scroll: Scroll?
    /// The content's ideal size plus the vertical insets; zero until measured.
    private var ideal = CGSize.zero
    /// The content's own size as SwiftUI last reported it (changes only when
    /// the content does, never while scrolling).
    private var reported = CGSize.zero
    private var measurePending = false
    /// The person has scrolled or pressed a key in this popup; until then it is held at its top.
    private var userMoved = false
    private var monitors: [Any] = []
    private var observers: [(center: NotificationCenter, token: NSObjectProtocol)] = []
    private var shown = false
    /// Every panel this controller has put on screen and not yet taken down. Normally just the
    /// current one; a second entry means a panel was orphaned (see `present`), and the next
    /// close sweeps it too, so no popup can be left that nothing closes.
    private var onScreen: [Weak] = []
    private struct Weak { weak var panel: Panel? }

    /// The anchor an outside click just closed. While Greenroom is inactive a
    /// press on the anchor reaches the global monitor first and closes the
    /// popup, and then the button's own action would open it again. Within a
    /// moment, that press is the toggle (same rule as MeetingMenuPanel).
    private weak var dismissedAnchor: AnchorView?
    private var dismissedAt = Date.distantPast

    private func justDismissed(_ view: AnchorView) -> Bool {
        defer { dismissedAnchor = nil }
        return dismissedAnchor === view && Date().timeIntervalSince(dismissedAt) < 0.5
    }

    private func root(_ content: AnyView) -> AnyView {
        AnyView(PopoverRoot(content: content) { [weak self] size in self?.contentSized(size) })
    }

    // MARK: Present, update, dismiss

    func present(anchor view: AnchorView, content: AnyView) {
        if anchor === view, panel != nil {
            host?.rootView = root(content)
            return
        }
        guard let window = view.window, view.bounds.width > 0 else { return }
        if justDismissed(view) {
            view.closedWhileTrue = true
            view.closeBinding()
            return
        }
        closeCurrent(reason: .replaced)

        anchor = view
        anchorWindow = window
        shown = false
        userMoved = false
        ideal = .zero
        reported = .zero

        let host = Host(rootView: root(content))
        // The hosting view never sizes the window or itself: `measure()` and
        // `layout()` do, so the scroll view knows what does not fit.
        host.sizingOptions = [.intrinsicContentSize]
        // No safe area: with one, every scroll step re-derived it against the
        // window and laid the content out again (measured: 4x the passes).
        host.safeAreaRegions = []
        host.translatesAutoresizingMaskIntoConstraints = true
        host.setAccessibilityRole(.popover)
        host.onIdealChange = { [weak self] in self?.scheduleMeasure() }

        let document = Document()
        document.addSubview(host)

        let scroll = Scroll()
        scroll.contentView = Clip()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = false
        scroll.scrollerStyle = .overlay
        scroll.autohidesScrollers = true
        scroll.verticalScrollElasticity = .allowed
        scroll.horizontalScrollElasticity = .none
        scroll.automaticallyAdjustsContentInsets = false
        scroll.contentInsets = NSEdgeInsets(top: Self.inset, left: 0, bottom: Self.inset, right: 0)
        scroll.contentView.drawsBackground = false
        scroll.documentView = document

        let container = NSView()
        container.wantsLayer = true
        container.layer?.cornerRadius = Self.radius
        container.layer?.cornerCurve = .continuous
        container.layer?.masksToBounds = true
        let glass = GreenroomGlassAppKit.makeBacking(cornerRadius: Self.radius, content: scroll)
        glass.frame = container.bounds
        glass.autoresizingMask = [.width, .height]
        container.addSubview(glass)

        let panel = Panel(contentRect: CGRect(x: 0, y: 0, width: 320, height: 200),
                          styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.level = NSWindow.Level(rawValue: window.level.rawValue + 1)
        // Stays on the anchor window's Space as its child; never joins all Spaces.
        panel.collectionBehavior = [.fullScreenAuxiliary, .ignoresCycle]
        GreenroomGlassAppKit.prepare(panel)
        panel.hasShadow = true
        panel.appearance = window.effectiveAppearance
        panel.contentView = container
        panel.alphaValue = 0
        self.host = host
        self.scroll = scroll
        self.panel = panel

        measure()
        // Measuring asks SwiftUI for the content's size, which can run a view update that
        // presents for another anchor (a button that moved mid-animation, like Layouts'
        // "Everyone sees this" changing display). That replaced this panel already; showing it
        // now would leave a popup nothing tracks, deaf to clicks outside and Escape.
        guard self.panel === panel else {
            panel.contentView = nil
            return
        }
        window.addChildWindow(panel, ordered: .above)
        panel.orderFront(nil)
        onScreen.append(Weak(panel: panel))
        if NSApp.isActive && window.isKeyWindow { panel.makeKey() }
        #if DEBUG
        NSLog("greenroomPopover: shown, panel.isKeyWindow=%@ (app active %@)",
              "\(panel.isKeyWindow)", "\(NSApp.isActive)")
        #endif
        watch(window)
    }

    func dismiss(anchor view: AnchorView) {
        guard anchor === view else { return }
        closeCurrent(reason: .binding)
    }

    private enum Reason { case binding, user, replaced }

    private func closeCurrent(reason: Reason) {
        sweepOrphans()
        guard let panel else { return }
        let wasKey = panel.isKeyWindow
        let anchorView = anchor
        for monitor in monitors { NSEvent.removeMonitor(monitor) }
        monitors = []
        for item in observers { item.center.removeObserver(item.token) }
        observers = []
        anchorWindow?.removeChildWindow(panel)
        panel.orderOut(nil)
        panel.contentView = nil
        self.panel = nil
        host = nil
        scroll = nil
        anchor = nil
        shown = false
        if reason != .binding, let anchorView {
            anchorView.closedWhileTrue = true
            anchorView.closeBinding()
        }
        if wasKey { anchorWindow?.makeKey() }
        anchorWindow = nil
    }

    /// Takes down any panel still on screen that is not the current one.
    private func sweepOrphans() {
        for item in onScreen {
            guard let orphan = item.panel, orphan !== panel else { continue }
            orphan.parent?.removeChildWindow(orphan)
            orphan.orderOut(nil)
            orphan.contentView = nil
        }
        onScreen = onScreen.filter { $0.panel != nil && $0.panel === panel }
    }

    func reposition(anchor view: AnchorView) {
        guard anchor === view else { return }
        layout()
    }

    // MARK: Measure (only when the content's ideal size changes)

    private func scheduleMeasure() {
        guard !measurePending else { return }
        measurePending = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.measurePending = false
            self.measure()
        }
    }

    /// SwiftUI reported the content's natural size (PopoverRoot).
    private func contentSized(_ size: CGSize) {
        guard size.width > 0, size.height > 0 else { return }
        reported = size
        scheduleMeasure()
    }

    private func measure() {
        guard let host else { return }
        // The reported size first: `fittingSize` can answer with the host's
        // current frame once it has one, so it misses content that grew.
        let fit = reported.width > 0 ? reported : host.fittingSize
        let size = CGSize(width: ceil(fit.width), height: ceil(fit.height) + 2 * Self.inset)
        if abs(size.width - ideal.width) > 0.5 || abs(size.height - ideal.height) > 0.5 {
            ideal = size
        }
        layout()
    }

    // MARK: Geometry (the top never moves; only the height and width change)

    private func layout() {
        guard let panel, let host, let scroll, let anchor, let window = anchor.window else { return }
        let target = window.convertToScreen(anchor.convert(anchor.bounds, to: nil))
        // The screen the anchor's window is on (visibleFrame: no Dock, no menu bar).
        let screen = window.screen
            ?? NSScreen.screens.first { $0.frame.contains(CGPoint(x: target.midX, y: target.midY)) }
            ?? NSScreen.main
        guard let area = screen?.visibleFrame else { return }
        let ready = ideal.width > 0 && ideal.height > 0
        let frame = PopoverPlacement.frame(anchor: target, contentSize: ideal, visible: area,
                                           gap: Self.gap, margin: Self.margin).panelFrame

        let docSize = CGSize(width: frame.width, height: max(0, ideal.height - 2 * Self.inset))
        if host.frame.size != docSize {
            host.frame = CGRect(origin: .zero, size: docSize)
            scroll.documentView?.frame = host.frame
        }
        if abs(panel.frame.minX - frame.minX) > 0.5 || abs(panel.frame.minY - frame.minY) > 0.5
            || abs(panel.frame.width - frame.width) > 0.5 || abs(panel.frame.height - frame.height) > 0.5 {
            panel.setFrame(frame, display: true)
            panel.invalidateShadow()
        }
        keepScrollInRange(scroll, top: !shown)
        if ready, !shown {
            shown = true
            panel.invalidateShadow()
            let reduce = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
            NSAnimationContext.runAnimationGroup { context in
                context.duration = reduce ? 0.001 : 0.14
                panel.animator().alphaValue = 1
            } completionHandler: { [weak panel] in
                // The shadow is taken from what is drawn: take it again once opaque.
                MainActor.assumeIsolated { panel?.invalidateShadow() }
            }
        }
    }

    /// After a resize the clip's origin may sit outside the new range (or the
    /// popup is just opening): clamp it, so the very top (-inset) and the very
    /// bottom row are both reachable. Growth keeps the top where it was.
    private func keepScrollInRange(_ scroll: NSScrollView, top: Bool) {
        let clip = scroll.contentView
        guard let document = scroll.documentView else { return }
        // Until the person scrolls or arrows, the top stays put: a focus scroll or a resize while it
        // opened must never leave the first row cut off (layouts-builder R52.4).
        let y = PopoverPlacement.scrollY(current: clip.bounds.origin.y, pinnedToTop: top || !userMoved,
                                         topInset: Self.inset, documentHeight: document.frame.height,
                                         clipHeight: clip.bounds.height)
        if abs(y - clip.bounds.origin.y) > 0.5 || top {
            clip.scroll(to: NSPoint(x: 0, y: y))
            scroll.reflectScrolledClipView(clip)
        }
    }

    // MARK: Dismissal sources

    private func owns(_ window: NSWindow?) -> Bool {
        guard let window, let panel else { return false }
        if window === panel || window.parent === panel { return true }
        // Menus and pickers opened from inside the content.
        return window.level.rawValue >= NSWindow.Level.popUpMenu.rawValue
    }

    private func watch(_ window: NSWindow) {
        let clicks: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        if let global = NSEvent.addGlobalMonitorForEvents(matching: clicks, handler: { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.dismissedAnchor = self.anchor
                self.dismissedAt = Date()
                self.closeCurrent(reason: .user)
            }
        }) { monitors.append(global) }
        if let local = NSEvent.addLocalMonitorForEvents(matching: clicks, handler: { [weak self] event in
            MainActor.assumeIsolated {
                guard let self, !self.owns(event.window) else { return }
                // A press on the anchor is the toggle: the button's own action closes it.
                if let anchor = self.anchor, event.window === anchor.window,
                   anchor.bounds.contains(anchor.convert(event.locationInWindow, from: nil)) { return }
                self.closeCurrent(reason: .user)
            }
            return event
        }) { monitors.append(local) }
        if let local = NSEvent.addLocalMonitorForEvents(matching: .keyDown, handler: { [weak self] event in
            guard let self, self.panel != nil else { return event }
            guard event.keyCode == 53 else { self.userMoved = true; return event }
            MainActor.assumeIsolated { self.closeCurrent(reason: .user) }
            return nil
        }) { monitors.append(local) }

        if let wheel = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel, handler: { [weak self] event in
            MainActor.assumeIsolated { if event.window === self?.panel { self?.userMoved = true } }
            return event
        }) { monitors.append(wheel) }
        if let scroll {
            observers.append((NotificationCenter.default, NotificationCenter.default.addObserver(
                forName: NSScrollView.willStartLiveScrollNotification, object: scroll, queue: .main
            ) { [weak self] _ in MainActor.assumeIsolated { self?.userMoved = true } }))
        }
        let space = NSWorkspace.shared.notificationCenter
        observers.append((space, space.addObserver(
            forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in MainActor.assumeIsolated { self?.closeCurrent(reason: .user) } }))
        let center = NotificationCenter.default
        for name in [NSWindow.willCloseNotification, NSWindow.didMiniaturizeNotification,
                     NSWindow.didChangeOcclusionStateNotification] {
            observers.append((center, center.addObserver(forName: name, object: window, queue: .main) { [weak self] note in
                MainActor.assumeIsolated {
                    guard let self, let gone = note.object as? NSWindow else { return }
                    if note.name == NSWindow.didChangeOcclusionStateNotification, gone.isVisible { return }
                    self.closeCurrent(reason: .user)
                }
            }))
        }
        for name in [NSWindow.didResizeNotification, NSWindow.didMoveNotification,
                     NSWindow.didChangeScreenNotification] {
            observers.append((center, center.addObserver(forName: name, object: window, queue: .main) {
                [weak self] _ in MainActor.assumeIsolated { self?.layout() }
            }))
        }
    }
}

/// The content at its ideal size on both axes, drawn from the top left; it
/// reports that size to the controller.
private struct PopoverRoot: View {
    let content: AnyView
    let onSize: (CGSize) -> Void
    var body: some View {
        #if DEBUG
        let _ = PopoverDebug.bodyPasses += 1
        #endif
        content.fixedSize()
            // The content's own size, read before the filling frame: it
            // changes when the content grows or shrinks, never on scroll.
            .onGeometryChange(for: CGSize.self) { $0.size } action: { onSize($0) }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .tint(Brand.green)
    }
}

#if DEBUG
/// Work the open popup's SwiftUI content does, for the tour's `popupScroll`:
/// hosting-view layout passes (and their time) and root body evaluations.
@MainActor enum PopoverDebug {
    static var layoutPasses = 0
    static var layoutTime: Double = 0
    static var bodyPasses = 0
}
#endif
