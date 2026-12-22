//
//  LabFullScreen.swift
//
//  Full screen while controlling a tester (docs/specs/lab.md R48): a borderless window of its own on the observer's display,
//  their screen letterboxed at its own shape, every key and the mouse going to them. ⌃⌘F, ⌃⌥ or holding Esc (1.5 s; a
//  shorter press goes to the tester) leaves. Everything is drawn below the notch. The pointer at the top shows a bar with "Exit full screen" and "End control". Ending control, by any route,
//  closes the window. Host only: nothing changes on the tester. While the window is key the menu bar and Dock are hidden and
//  it sits above the menu bar's level (`LabPresentationState`); cursors are `LabCursorRules`.
//
import AppKit
import Combine
import SwiftUI

private final class LabFullScreenWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
    /// AppKit would otherwise push the window below the menu bar it is replacing.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

@MainActor
final class LabFullScreenController {
    private var window: LabFullScreenWindow?
    private var bag = Set<AnyCancellable>()
    private var presentation = LabPresentationState()
    private var observers: [NSObjectProtocol] = []

    var isShowing: Bool { window != nil }

    private var tileID: String?

    func toggle(_ tile: LabTile, model: LabControlRoomModel, screen: NSScreen?) {
        if isShowing { close() } else { show(tile, model: model, on: screen) }
    }

    /// Closes it only if it shows that machine.
    func close(tile id: String) { if tileID == id { close() } }

    private func show(_ tile: LabTile, model: LabControlRoomModel, on wanted: NSScreen?) {
        guard tile.inControl, let screen = wanted ?? NSApp.keyWindow?.screen ?? NSScreen.main else { return }
        tileID = tile.id
        let window = LabFullScreenWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
        let talkID = tile.id
        LabTalkKey.shared.register(window) { [talkID] }
        window.isReleasedWhenClosed = false
        window.backgroundColor = .black
        window.collectionBehavior = [.fullScreenAuxiliary]
        let content = LabFullScreenView(frame: CGRect(origin: .zero, size: screen.frame.size), safeTop: screen.safeAreaInsets.top,
                                        tile: tile, model: model, exit: { [weak self] in self?.close() })
        window.contentView = content
        window.setFrame(screen.frame, display: true)
        self.window = window
        window.makeKeyAndOrderFront(nil)
        hideSystemBars()
        watchKey(window)
        content.capture.startCapture()
        // Control ends (the bar, a lost link, Stop, the room closing): so does full screen.
        tile.$inControl.dropFirst().filter { !$0 }.sink { [weak self] _ in self?.close() }.store(in: &bag)
    }

    private func hideSystemBars() {
        guard let window else { return }
        NSApp.presentationOptions = presentation.hide(current: NSApp.presentationOptions)
        // Above the menu bar too: presentation options alone leave it drawn when the app's own windows reset them.
        window.level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 1)
    }

    private func showSystemBars() {
        window?.level = .normal
        if let options = presentation.restore() { NSApp.presentationOptions = options }
    }

    /// Hidden only while this window has the keyboard, so another app or window is never covered.
    private func watchKey(_ window: NSWindow) {
        let centre = NotificationCenter.default
        func on(_ name: Notification.Name, _ object: Any?, _ act: @escaping @MainActor (LabFullScreenController) -> Void) {
            observers.append(centre.addObserver(forName: name, object: object, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { if let self { act(self) } }
            })
        }
        on(NSWindow.didBecomeKeyNotification, window) { $0.hideSystemBars() }
        on(NSWindow.didResignKeyNotification, window) { $0.showSystemBars() }
        on(NSApplication.didBecomeActiveNotification, nil) { if $0.window?.isKeyWindow == true { $0.hideSystemBars() } }
    }

    func close() {
        guard let window else { return }
        self.window = nil
        tileID = nil
        (window.contentView as? LabFullScreenView)?.capture.tearDown()
        (window.contentView as? LabFullScreenView)?.stopPointing()
        bag.removeAll()
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        showSystemBars()
        window.level = .normal
        window.orderOut(nil)
        window.contentView = nil
    }
}

/// The picture, the capture view over the whole window (it maps through the letterboxed rect) and the top bar.
private final class LabFullScreenView: NSView {
    let capture = LabControlCaptureView()
    /// Over the capture view while the bar's Pointer is on: the mouse points and nothing is clicked. Keys still go.
    private let pointer = LabPointerTrackingView()
    private var pointerWatch: AnyCancellable?
    private weak var model: LabControlRoomModel?
    private let picture: NSHostingView<LabPictureView>
    private let bar: NSHostingView<LabFullScreenBar>
    private let notice = NSHostingView(rootView: LabFullScreenNotice(text: LabEscapeHold.hint))
    /// The height of the notch's strip on this screen, 0 without one.
    private let safeTop: CGFloat
    private static let hintShownKey = "labFullScreenHintShown"
    private weak var tile: LabTile?
    private var aspectWatch: AnyCancellable?
    /// "Not responding · 12 s" over the dimmed picture.
    private let silence = NSHostingView(rootView: LabFullScreenNotice(text: ""))
    private var silenceWatch: AnyCancellable?

    init(frame: CGRect, safeTop: CGFloat, tile: LabTile, model: LabControlRoomModel, exit: @escaping () -> Void) {
        self.safeTop = safeTop
        self.tile = tile
        self.model = model
        picture = NSHostingView(rootView: LabPictureView(port: tile.screenPort))
        bar = NSHostingView(rootView: LabFullScreenBar(tile: tile, label: tile.label, exit: exit, togglePointer: { [weak model, weak tile] in
            MainActor.assumeIsolated { if let model, let tile { model.setPointing(!tile.pointing, on: tile) } }
        }, canPoint: model.canPoint(tile), endControl: { [weak model, weak tile] in
            MainActor.assumeIsolated { if let model, let tile { model.setControl(false, on: tile) } }
        }))
        super.init(frame: frame)
        // Placed below the notch by `layout`, so SwiftUI must not inset them a second time.
        picture.safeAreaRegions = []
        bar.safeAreaRegions = []
        notice.safeAreaRegions = []
        silence.safeAreaRegions = []
        addSubview(picture)
        addSubview(capture)
        addSubview(pointer)
        addSubview(bar)
        pointer.isHidden = true
        pointer.pictureRect = { [weak self] in self?.pictureRect() ?? .zero }
        pointer.connect(tile: tile, model: model)
        pointerWatch = tile.$pointing.sink { [weak self] on in
            self?.pointer.isHidden = !on
            self?.capture.mouseIsPointer = on
        }
        addSubview(notice)
        addSubview(silence)
        silence.isHidden = true
        silenceWatch = tile.$silentSeconds.removeDuplicates().sink { [weak self, weak tile] seconds in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.picture.alphaValue = seconds == nil ? 1 : 0.35
                self.silence.isHidden = seconds == nil
                if let seconds { self.silence.rootView = LabFullScreenNotice(text: LabLivenessRules.label(seconds: seconds, linked: tile?.isConnected ?? false)) }
                self.needsLayout = true
            }
        }
        bar.isHidden = true
        notice.isHidden = true
        capture.onEscapeExit = exit
        capture.onEscapeHint = { [weak self] shown in
            guard let self else { return }
            MainActor.assumeIsolated { self.say(shown ? LabEscapeHold.hint : nil) }
        }
        if !UserDefaults.standard.bool(forKey: Self.hintShownKey) {
            UserDefaults.standard.set(true, forKey: Self.hintShownKey)
            say(LabEscapeHold.firstTimeHint)
            DispatchQueue.main.asyncAfter(deadline: .now() + 6) { [weak self] in
                if self?.notice.rootView.text == LabEscapeHold.firstTimeHint { self?.say(nil) }
            }
        }
        capture.pictureRect = { [weak self] in self?.pictureRect() ?? .zero }
        capture.onInput = { [weak model, weak tile] input in
            MainActor.assumeIsolated { if let model, let tile { model.controlInput(input, on: tile) } }
        }
        capture.onFullScreen = exit
        // ⌃⌥ has nowhere to give the keyboard back to in full screen: it leaves it (control stays on, in the window).
        capture.onCaptureChange = { [weak tile] captured in
            MainActor.assumeIsolated { tile?.captured = captured }
            if !captured { DispatchQueue.main.async { exit() } }
        }
        capture.onPointer = { [weak self] fromTop in
            guard let self else { return }
            self.bar.isHidden = !LabFullScreenRules.showsBar(pointerFromTop: fromTop, barShown: !self.bar.isHidden, safeTop: self.safeTop)
        }
        aspectWatch = tile.$screenAspect.removeDuplicates().receive(on: RunLoop.main).sink { [weak self] _ in self?.needsLayout = true }
    }

    required init?(coder: NSCoder) { nil }

    func stopPointing() { if let model, let tile { model.setPointing(false, on: tile) } }

    override var isFlipped: Bool { true }

    private func pictureRect() -> CGRect {
        MainActor.assumeIsolated { LabFullScreenRules.pictureRect(aspect: tile?.screenAspect ?? 16.0 / 9, in: bounds.size, safeTop: safeTop) }
    }

    private func say(_ text: String?) {
        if let text { notice.rootView = LabFullScreenNotice(text: text) }
        notice.isHidden = text == nil
        needsLayout = true
    }

    override func layout() {
        super.layout()
        picture.frame = pictureRect()
        capture.frame = bounds
        pointer.frame = bounds
        bar.frame = LabFullScreenRules.barFrame(width: bar.fittingSize.width, in: bounds.size, safeTop: safeTop)
        let words = silence.fittingSize
        silence.frame = CGRect(x: (bounds.width - words.width) / 2, y: (bounds.height - words.height) / 2, width: words.width, height: words.height)
        let size = notice.fittingSize
        notice.frame = CGRect(x: (bounds.width - size.width) / 2, y: bounds.height - size.height - 40, width: size.width, height: size.height)
    }
}

private struct LabFullScreenNotice: View {
    let text: String

    var body: some View {
        Text(text).font(.system(size: 13, weight: .medium))
            .padding(.horizontal, 16).padding(.vertical, 8)
            .greenroomGlass(in: Capsule())
            .fixedSize()
    }
}

private struct LabFullScreenBar: View {
    @ObservedObject var tile: LabTile
    let label: String
    let exit: () -> Void
    let togglePointer: () -> Void
    let canPoint: Bool
    let endControl: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Circle().strokeBorder(Brand.green, lineWidth: 2).frame(width: 9, height: 9)
            Text(label).font(.system(size: 12, weight: .semibold))
            if canPoint {
                Button(action: togglePointer) { Label("Pointer", systemImage: tile.pointing ? "smallcircle.filled.circle.fill" : "smallcircle.filled.circle") }
                    .labHandCursor()
                    .help(tile.pointing ? "Use its mouse again" : "Point without clicking. Your keys still go to it.")
                    .accessibilityAddTraits(tile.pointing ? .isSelected : [])
            }
            Button("Exit full screen  \u{2303}\u{2318}F", action: exit).labHandCursor()
            Button("End control", action: endControl).labHandCursor()
        }
        .buttonStyle(LabBarButtonStyle())
        .padding(.horizontal, 16)
        .frame(height: LabFullScreenRules.barHeight - 8)
        .greenroomGlass(in: Capsule())
        .labArrowCursor()
        .padding(.top, 6)
        .fixedSize()
    }
}

private struct LabBarButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { Highlight(configuration: configuration) }

    private struct Highlight: View {
        let configuration: ButtonStyleConfiguration
        @State private var hovering = false

        var body: some View {
            configuration.label.font(.system(size: 12, weight: .medium))
                .padding(.horizontal, 10).padding(.vertical, 5)
                .background(Capsule().fill(Color.primary.opacity(configuration.isPressed ? 0.26 : hovering ? 0.18 : 0.08)))
                .contentShape(Capsule())
                .onHover { hovering = $0 }
        }
    }
}
