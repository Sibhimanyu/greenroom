//
//  HelperOverlay.swift
//
//  Where the control room's marks appear on the tester's screen: one borderless, click-through, all-spaces,
//  top-level panel the size of the captured display. The marks are painted by Greenroom's own `AnnotationPainter`
//  from a `ScreenAnnotationModel` (App/Recording/ScreenAnnotation.swift, compiled in place), so pen, highlighter,
//  arrow and eraser look exactly as they do in Greenroom. This replaces Greenroom's `ScreenAnnotationController`
//  canvas, which is an interactive drawing window (toolbar, mouse handling, share-window follow) the helper must
//  not have: here nothing is drawn by the tester and the panel never takes a click.
//
//  The panel is excluded from the screen capture by window id (HelperScreenCapture), so the stream never shows
//  its own marks.
//
//  Needs a window server; the helper's logic reaches it only through `OverlayPresenting`. Untested here (no GUI
//  is launched by the build); the mapping and replay it uses are unit-tested (HelperMarkRules).
//
import AppKit

final class HelperOverlay: OverlayPresenting {
    private var model: ScreenAnnotationModel!   // created on the main thread in build()
    private var panel: OverlayPanel?
    private var canvas: OverlayCanvas?
    private var board = MarkBoard()
    private var screenObserver: NSObjectProtocol?

    var windowID: UInt32 {
        var id: UInt32 = 0
        DispatchQueue.main.sync { id = UInt32(panel?.windowNumber ?? 0) }
        return id
    }

    func show() {
        onMain {
            if self.panel == nil { self.build() }
            self.panel?.orderFrontRegardless()
            self.layout()
        }
    }

    func hide() {
        onMain {
            self.board = MarkBoard()
            MainActor.assumeIsolated { self.model?.clear() }
            self.panel?.orderOut(nil)
        }
    }

    func update(_ board: MarkBoard) {
        onMain {
            self.board = board
            self.redraw()
        }
    }

    // MARK: main thread

    private func onMain(_ work: @escaping () -> Void) {
        if Thread.isMainThread { work() } else { DispatchQueue.main.sync(execute: work) }
    }

    private func build() {
        let panel = OverlayPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true                  // click-through
        panel.level = .screenSaver                       // above full-screen apps and menus
        panel.isFloatingPanel = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        model = MainActor.assumeIsolated { ScreenAnnotationModel() }
        let canvas = OverlayCanvas(model: model)
        panel.contentView = canvas
        MainActor.assumeIsolated { model.onMarksChanged = { [weak canvas] in canvas?.needsDisplay = true } }
        self.panel = panel
        self.canvas = canvas
        screenObserver = NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            self?.layout()
        }
    }

    private func layout() {
        guard let panel, let screen = Self.capturedScreen() else { return }
        panel.setFrame(screen.frame, display: true)
        redraw()
    }

    private func redraw() {
        guard let panel else { return }
        MainActor.assumeIsolated { MarkMapping.replay(board, size: panel.frame.size, into: model) }
        canvas?.needsDisplay = true
    }

    /// The NSScreen of the display the helper captures (the main display).
    static func capturedScreen() -> NSScreen? {
        let id = CGMainDisplayID()
        return NSScreen.screens.first { ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID) == id } ?? NSScreen.main
    }
}

private final class OverlayPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// Top-left origin, so the points the painter gets are the display-relative points `MarkMapping` produced.
private final class OverlayCanvas: NSView {
    private let model: ScreenAnnotationModel
    init(model: ScreenAnnotationModel) {
        self.model = model
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor
    }
    required init?(coder: NSCoder) { nil }
    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        for mark in MainActor.assumeIsolated({ model.marks }) { AnnotationPainter.draw(mark) }
    }
}
