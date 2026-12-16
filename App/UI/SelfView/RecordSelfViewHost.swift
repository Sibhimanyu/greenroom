//
//  RecordSelfViewHost.swift
//  Greenroom
//
//  Record mode's self view, drawn (decisions: App/RecordSelfViewRules.swift; wiring: CoordinatorController+SelfView.swift).
//  Two forms of the same picture:
//   - a floating, circular bubble: non-activating, above other apps, on every Space, draggable, resizable (120-360 pt),
//     position and size remembered. On hover a small glass button turns it into the window.
//   - a window styled like the meeting's view windows (dark, transparent title bar, frost) with the eye in its title bar;
//     it starts hidden from the recording (`ShareableWindow.selfView`). Closing it hides the self view.
//  View-only: the picture is the camera channel with the Look applied (`PreviewModeFeeds`, as Home uses), started only while
//  the self view is on screen. It never drives the recorded picture. Neither form is registered in `ShareVisibleWindows`
//  except through the window's own eye, so the recording's screen filter keeps the bubble out. No `sharingType` is set.
//
import AppKit
import SwiftUI

/// Shared by both forms: the mirror choice and whether the pointer is over the bubble.
@MainActor
final class SelfViewModel: ObservableObject {
    @Published var mirror = true
    @Published var hovering = false
}

/// The camera picture. `fill`: crop to the shape (the bubble); otherwise letterbox (the window).
private struct SelfViewPicture: View {
    @ObservedObject var feeds: PreviewModeFeeds
    @ObservedObject var model: SelfViewModel
    let fill: Bool

    var body: some View {
        ZStack {
            if fill { Color.black }
            if let image = feeds.camera {
                Image(nsImage: image)
                    .resizable()
                    .aspectRatio(contentMode: fill ? .fill : .fit)
                    .scaleEffect(x: model.mirror ? -1 : 1, y: 1)
            }
        }
        .accessibilityLabel("Your camera")
    }
}

private struct SelfBubbleView: View {
    @ObservedObject var feeds: PreviewModeFeeds
    @ObservedObject var model: SelfViewModel
    let openAsWindow: () -> Void

    var body: some View {
        SelfViewPicture(feeds: feeds, model: model, fill: true)
            .clipShape(Circle())
            .overlay(alignment: .bottom) {
                if model.hovering {
                    Button(action: openAsWindow) {
                        Image(systemName: "macwindow")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(Color.primary)
                            .frame(width: 30, height: 30)
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .greenroomGlass(in: Circle(), interactive: true)
                    .help(RecordSelfViewRules.openAsWindow)
                    .accessibilityLabel(RecordSelfViewRules.openAsWindow)
                    .padding(.bottom, 14)
                    .transition(.opacity)
                }
            }
            .animation(.easeOut(duration: 0.12), value: model.hovering)
    }
}

/// Takes the first click on a non-activating panel and says when the pointer is over it.
private final class SelfBubbleHost<Content: View>: NSHostingView<Content> {
    var onHover: ((Bool) -> Void)?
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.activeAlways, .mouseEnteredAndExited, .inVisibleRect], owner: self))
    }
    override func mouseEntered(with event: NSEvent) { onHover?(true) }
    override func mouseExited(with event: NSEvent) { onHover?(false) }
}

private final class SelfBubblePanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

@MainActor
final class RecordSelfViewHost: NSObject, NSWindowDelegate {
    static let bubbleFrameKey = "selfView.bubbleFrame"
    static let windowFrameName = "SelfViewWindow"

    /// The bubble's "Open as window".
    var onOpenAsWindow: (() -> Void)?
    /// The person closed the window with its red button.
    var onWindowClosed: (() -> Void)?

    private let feeds = PreviewModeFeeds()
    private let model = SelfViewModel()
    private var bubble: SelfBubblePanel?
    private var window: MeetingViewPanel?
    private var closingByCode = false
    /// The last frame this host set itself (a placement, a restore): a move notification that reports it is not the person's.
    private var programmaticFrame: CGRect?
    private var defaultWindowFrame: CGRect?
    private var lastPlacementSerial = 0
    private var bubbleObservers: [NSObjectProtocol] = []

    /// Shows `form` (nil: nothing) over a live camera picture from `stage`, or lets everything go.
    /// `windowFrame`: a workspace's Self view piece puts the window there for this session (not saved, unlike a frame
    /// the person gives it by moving or resizing).
    func apply(_ form: RecordSelfViewRules.Form?, stage: StageCompositor?, mirror: Bool, windowFrame: CGRect? = nil, placementSerial: Int = 0) {
        model.mirror = mirror
        guard let form, let stage else {
            closeBubble(); closeWindow()
            feeds.stop()
            return
        }
        feeds.sync(stage: stage, needsCamera: true, needsScreen: false)
        switch form {
        case .bubble: closeWindow(); showBubble()
        case .window: closeBubble(); showWindow(placedAt: windowFrame, serial: placementSerial)
        }
    }

    // MARK: Bubble

    private func showBubble() {
        if bubble == nil { bubble = makeBubble() }
        guard let bubble, !bubble.isVisible else { return }
        let areas = NSScreen.screens.map(\.visibleFrame)
        let home = (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
        let saved = UserDefaults.standard.string(forKey: Self.bubbleFrameKey).map(NSRectFromString)
        let area = saved.flatMap { s in areas.first { $0.intersects(s) } } ?? home
        bubble.setFrame(RecordSelfViewRules.restoredBubbleFrame(saved: saved, in: area), display: true)
        bubble.orderFrontRegardless()
    }

    private func makeBubble() -> SelfBubblePanel {
        let side = RecordSelfViewRules.bubbleDefaultSize
        let panel = SelfBubblePanel(contentRect: NSRect(x: 0, y: 0, width: side, height: side),
                                    styleMask: [.borderless, .nonactivatingPanel, .resizable],
                                    backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.level = .floating
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.isMovableByWindowBackground = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.contentAspectRatio = NSSize(width: 1, height: 1)
        let range = RecordSelfViewRules.bubbleSizeRange
        panel.contentMinSize = NSSize(width: range.lowerBound, height: range.lowerBound)
        panel.contentMaxSize = NSSize(width: range.upperBound, height: range.upperBound)
        panel.allowsToolTipsWhenApplicationIsInactive = true
        let host = SelfBubbleHost(rootView: SelfBubbleView(feeds: feeds, model: model) { [weak self] in self?.onOpenAsWindow?() })
        host.onHover = { [weak self] in self?.model.hovering = $0 }
        host.frame = NSRect(origin: .zero, size: NSSize(width: side, height: side))
        panel.contentView = host
        let center = NotificationCenter.default
        for name in [NSWindow.didMoveNotification, NSWindow.didEndLiveResizeNotification] {
            bubbleObservers.append(center.addObserver(forName: name, object: panel, queue: .main) { [weak panel] _ in
                MainActor.assumeIsolated {
                    guard let panel, panel.isVisible else { return }
                    UserDefaults.standard.set(NSStringFromRect(panel.frame), forKey: Self.bubbleFrameKey)
                }
            })
        }
        return panel
    }

    private func closeBubble() {
        model.hovering = false
        bubble?.orderOut(nil)
    }

    // MARK: Window

    private func showWindow(placedAt placed: CGRect?, serial: Int) {
        if window == nil { window = makeWindow() }
        guard let window else { return }
        // Each placing pass (Get ready, Snap Back) has its own serial, so it puts the window back even at the same frame.
        if let placed, serial != lastPlacementSerial {
            lastPlacementSerial = serial
            setProgrammatically(placed, on: window)
        } else if placed == nil, lastPlacementSerial != 0 {
            // The placement cleared: the person's own saved frame comes back.
            lastPlacementSerial = 0
            if let saved = savedWindowFrame() { setProgrammatically(saved, on: window) }
            else if let home = defaultWindowFrame { setProgrammatically(home, on: window) }
        }
        guard !window.isVisible else { return }
        // Shown fresh: hidden from the recording again, each time.
        WindowShareController.existing(for: window)?.set(ShareableWindow.selfView.startsShown)
        window.comeToThisDesktop(settledBehavior: [.canJoinAllSpaces, .fullScreenAuxiliary])
    }

    private func setProgrammatically(_ frame: CGRect, on window: NSWindow) {
        window.setFrame(frame, display: true)
        programmaticFrame = window.frame
    }

    /// The frame the person gave the window (saved by hand), without applying it.
    private func savedWindowFrame() -> CGRect? {
        guard let s = UserDefaults.standard.string(forKey: "NSWindow Frame \(Self.windowFrameName)") else { return nil }
        // "x y w h screenX screenY screenW screenH": the window's rectangle is the first four numbers.
        let n = s.split(separator: " ").compactMap { Double($0) }
        guard n.count >= 4 else { return nil }
        return CGRect(x: n[0], y: n[1], width: n[2], height: n[3])
    }

    private func makeWindow() -> MeetingViewPanel {
        let style: NSWindow.StyleMask = [.titled, .closable, .resizable, .nonactivatingPanel, .fullSizeContentView]
        let home = (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
        let size = NSSize(width: 360, height: 240)
        let frame = NSRect(x: home.minX + 40, y: home.minY + 40, width: size.width, height: size.height)
        let panel = MeetingViewPanel(contentRect: frame, styleMask: style, backing: .buffered, defer: false, screen: nil)
        panel.allowsToolTipsWhenApplicationIsInactive = true
        panel.title = RecordSelfViewRules.title
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.appearance = NSAppearance(named: .darkAqua)     // like the meeting's view windows
        panel.titlebarAppearsTransparent = true
        panel.titleVisibility = .visible
        panel.backgroundColor = MeetingTheme.windowNS
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.minSize = NSSize(width: 240, height: 135 + MeetingViewContentView.titleInset)
        panel.delegate = self
        let content = NSHostingView(rootView: SelfViewPicture(feeds: feeds, model: model, fill: false))
        content.autoresizingMask = [.width, .height]
        panel.contentView = content
        // The eye, in the title bar: off (hidden from the recording) each time the window is made.
        WindowShareController.attach(to: panel, dark: true, accessory: true).set(ShareableWindow.selfView.startsShown)
        WindowFrost.install(in: panel, solid: MeetingTheme.windowNS)
        // The person's own frame is saved by hand (not by autosave), so a placed frame is never written over it.
        defaultWindowFrame = frame
        if !panel.setFrameUsingName(Self.windowFrameName) { panel.setFrame(frame, display: false) }
        programmaticFrame = panel.frame
        let center = NotificationCenter.default
        for name in [NSWindow.didMoveNotification, NSWindow.didEndLiveResizeNotification] {
            bubbleObservers.append(center.addObserver(forName: name, object: panel, queue: .main) { [weak self, weak panel] _ in
                MainActor.assumeIsolated {
                    guard let self, let panel, panel.isVisible else { return }
                    if let mine = self.programmaticFrame, panel.frame.equalTo(mine) { return }
                    self.programmaticFrame = nil
                    panel.saveFrame(usingName: Self.windowFrameName)
                }
            })
        }
        return panel
    }

    private func closeWindow() {
        guard let window, window.isVisible else { return }
        closingByCode = true
        window.orderOut(nil)
        closingByCode = false
    }

    func windowWillClose(_ notification: Notification) {
        if !closingByCode { onWindowClosed?() }
    }
}
