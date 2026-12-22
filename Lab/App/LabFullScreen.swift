//
//  LabFullScreen.swift
//
//  Full screen while controlling a tester (docs/specs/lab.md R48): a borderless window of its own on the observer's display,
//  their screen letterboxed at its own shape, every key and the mouse going to them. ⌃⌘F or ⌃⌥ leaves; Esc is NOT reserved (it goes to
//  the tester). The pointer at the top edge shows a bar with "Exit full screen" and "End control". Ending control, by any route,
//  closes the window. Host only: nothing changes on the tester.
//
import AppKit
import Combine
import SwiftUI

private final class LabFullScreenWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

@MainActor
final class LabFullScreenController {
    private var window: LabFullScreenWindow?
    private var bag = Set<AnyCancellable>()
    private var presentation: NSApplication.PresentationOptions = []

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
        window.isReleasedWhenClosed = false
        window.backgroundColor = .black
        window.collectionBehavior = [.fullScreenAuxiliary]
        let content = LabFullScreenView(frame: CGRect(origin: .zero, size: screen.frame.size), tile: tile, model: model,
                                        exit: { [weak self] in self?.close() })
        window.contentView = content
        window.setFrame(screen.frame, display: true)
        presentation = NSApp.presentationOptions
        NSApp.presentationOptions = [.hideDock, .hideMenuBar]
        self.window = window
        window.makeKeyAndOrderFront(nil)
        content.capture.startCapture()
        // Control ends (the bar, a lost link, Stop, the room closing): so does full screen.
        tile.$inControl.dropFirst().filter { !$0 }.sink { [weak self] _ in self?.close() }.store(in: &bag)
    }

    func close() {
        guard let window else { return }
        self.window = nil
        tileID = nil
        (window.contentView as? LabFullScreenView)?.capture.tearDown()
        (window.contentView as? LabFullScreenView)?.stopPointing()
        bag.removeAll()
        NSApp.presentationOptions = presentation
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
    private weak var tile: LabTile?
    private var aspectWatch: AnyCancellable?

    init(frame: CGRect, tile: LabTile, model: LabControlRoomModel, exit: @escaping () -> Void) {
        self.tile = tile
        self.model = model
        picture = NSHostingView(rootView: LabPictureView(port: tile.screenPort))
        bar = NSHostingView(rootView: LabFullScreenBar(tile: tile, label: tile.label, exit: exit, togglePointer: { [weak model, weak tile] in
            MainActor.assumeIsolated { if let model, let tile { model.setPointing(!tile.pointing, on: tile) } }
        }, canPoint: model.canPoint(tile), endControl: { [weak model, weak tile] in
            MainActor.assumeIsolated { if let model, let tile { model.setControl(false, on: tile) } }
        }))
        super.init(frame: frame)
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
        bar.isHidden = true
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
            self.bar.isHidden = !LabFullScreenRules.showsBar(pointerFromTop: fromTop, barShown: !self.bar.isHidden)
        }
        aspectWatch = tile.$screenAspect.removeDuplicates().receive(on: RunLoop.main).sink { [weak self] _ in self?.needsLayout = true }
    }

    required init?(coder: NSCoder) { nil }

    func stopPointing() { if let model, let tile { model.setPointing(false, on: tile) } }

    override var isFlipped: Bool { true }

    private func pictureRect() -> CGRect {
        MainActor.assumeIsolated { LabFullScreenRules.pictureRect(aspect: tile?.screenAspect ?? 16.0 / 9, in: bounds.size) }
    }

    override func layout() {
        super.layout()
        picture.frame = pictureRect()
        capture.frame = bounds
        pointer.frame = bounds
        let width = min(bounds.width, bar.fittingSize.width)
        bar.frame = CGRect(x: (bounds.width - width) / 2, y: 0, width: width, height: LabFullScreenRules.barHeight)
        window?.invalidateCursorRects(for: capture)
        window?.invalidateCursorRects(for: pointer)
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
                    .help(tile.pointing ? "Use its mouse again" : "Point without clicking. Your keys still go to it.")
                    .accessibilityAddTraits(tile.pointing ? .isSelected : [])
            }
            Button("Exit full screen  \u{2303}\u{2318}F", action: exit)
            Button("End control", action: endControl)
        }
        .padding(.horizontal, 16)
        .frame(height: LabFullScreenRules.barHeight - 8)
        .greenroomGlass(in: Capsule())
        .padding(.top, 6)
        .fixedSize()
    }
}
