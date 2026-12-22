//
//  HelperOverlay.swift
//
//  Everything the helper draws on the tester's screen lives in ONE borderless, click-through, all-spaces, top-level
//  panel the size of the captured display: the control room's marks and laser pointer, the card (pairing, Identify, calibration intro and
//  done), the calibration's dim and dot. The marks are painted by Greenroom's own `AnnotationPainter` from a
//  `ScreenAnnotationModel` (App/Recording/ScreenAnnotation.swift, compiled in place), so pen, highlighter, arrow and eraser
//  look exactly as they do in Greenroom. This replaces Greenroom's `ScreenAnnotationController` canvas, which is an
//  interactive drawing window the helper must not have: here nothing is drawn by the tester and the panel never takes a click.
//
//  One panel, on purpose. The screen capture leaves a window out by its id, and it learns the id when capture starts
//  (HelperScreenCapture). A second window made later (a scrim for the dim, a panel for the card) would be in the recording.
//  So the dim, the dot and the card are views of this panel's canvas, and the panel is created before capture starts.
//
//  The card is a glass view (`HelperCardPresenter`); the dim is a black view at 70 %; the dot is drawn by
//  `CalibrationPainter`. Needs a window server; the helper's logic reaches it only through `OverlayPresenting`. Untested
//  here (no GUI is launched by the build); the rules, the card's content and the mapping it uses are tested and rendered off-screen.
//
import AppKit

final class HelperOverlay: OverlayPresenting {
    private var model: ScreenAnnotationModel!   // created on the main thread in build()
    private var panel: OverlayPanel?
    private var canvas: OverlayCanvas?
    private var cards: CardPresenter?
    private var board = MarkBoard()
    private var trail = PointerTrail()
    private var pointerTimer: Timer?
    private var screenObserver: NSObjectProtocol?
    private var sessionShown = false
    private var cardUp = false
    private var sceneUp = false
    private var displayID: UInt32?

    func setDisplay(_ id: UInt32?) {
        onMain {
            self.displayID = id
            if self.panel?.isVisible == true { self.layout() }
        }
    }

    var windowID: UInt32 {
        var id: UInt32 = 0
        DispatchQueue.main.sync { id = UInt32(panel?.windowNumber ?? 0) }
        return id
    }

    func show() {
        onMain {
            self.sessionShown = true
            self.updatePanel()
        }
    }

    func hide() {
        onMain {
            self.sessionShown = false
            self.board = MarkBoard()
            self.trail = PointerTrail()
            self.animatePointer()
            self.canvas?.setScene(nil, animated: false)
            self.sceneUp = false
            MainActor.assumeIsolated { self.model?.clear() }
            self.updatePanel()
        }
    }

    func presentCard(_ card: TesterCard?) {
        onMain {
            self.cardUp = card != nil
            if card != nil { self.updatePanel() }                  // the panel must be up before the card is added
            self.cards?.present(card)
            if card == nil { self.updatePanel() }                  // the panel goes when the card has finished leaving
        }
    }

    func showCalibration(_ scene: CalibrationScene?) {
        onMain {
            if scene != nil { self.sceneUp = true; self.updatePanel() }
            self.canvas?.setScene(scene, animated: true) { [weak self] in
                if scene == nil { self?.sceneUp = false; self?.updatePanel() }
            }
        }
    }

    /// The panel is up while a session, a card or the dim needs it; it stays until what is leaving has left.
    private func updatePanel() {
        let needed = sessionShown || cardUp || sceneUp || !(cards?.isIdle ?? true)
        if needed {
            if panel == nil { build() }
            panel?.orderFrontRegardless()
            layout()
        } else {
            panel?.orderOut(nil)
        }
    }

    func update(_ board: MarkBoard) {
        onMain {
            self.board = board
            self.redraw()
        }
    }

    func showPointer(_ trail: PointerTrail) {
        onMain {
            self.trail = trail
            self.animatePointer()
        }
    }

    // MARK: main thread

    /// Redraws the pointer 30 times a second while anything of it is on screen.
    private func animatePointer() {
        let now = ProcessInfo.processInfo.systemUptime
        canvas?.pointer.frameToDraw = trail.frame(at: now)
        guard trail.isVisible(at: now) else { pointerTimer?.invalidate(); pointerTimer = nil; return }
        guard pointerTimer == nil else { return }
        let timer = Timer(timeInterval: 1.0 / 30, repeats: true) { [weak self] _ in self?.animatePointer() }
        RunLoop.main.add(timer, forMode: .common)
        pointerTimer = timer
    }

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
        let cards = CardPresenter(container: canvas, displaySize: { [weak canvas] in canvas?.bounds.size ?? CGSize(width: 1440, height: 900) })
        cards.onIdle = { [weak self] in self?.updatePanel() }
        self.panel = panel
        self.canvas = canvas
        self.cards = cards
        screenObserver = NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            self?.layout()
        }
    }

    private func layout() {
        guard let panel, let screen = Self.capturedScreen(displayID) else { return }
        panel.setFrame(screen.frame, display: true)
        redraw()
        cards?.relayout()
    }

    private func redraw() {
        guard let panel else { return }
        MainActor.assumeIsolated { MarkMapping.replay(board, size: panel.frame.size, into: model) }
        canvas?.needsDisplay = true
    }

    /// The NSScreen of the display the helper captures (the main display unless the host chose another).
    static func capturedScreen(_ selected: UInt32? = nil) -> NSScreen? {
        let id = selected ?? CGMainDisplayID()
        return NSScreen.screens.first { ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID) == id } ?? NSScreen.main
    }
}

private final class OverlayPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// The black dim over the whole screen. It fades in and lifts in 200 ms.
private final class CalibrationScrimView: NSView {
    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.backgroundColor = NSColor.black.withAlphaComponent(GazeRules.dimAlpha).cgColor
        alphaValue = 0
    }
    required init?(coder: NSCoder) { nil }
    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

/// The calibration dot and its counter line, drawn by `CalibrationPainter` over the dim.
private final class CalibrationDotView: NSView {
    var scene: CalibrationScene? { didSet { needsDisplay = true } }
    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func draw(_ dirtyRect: NSRect) {
        if let scene { CalibrationPainter.draw(scene, in: bounds.size) }
    }
}

/// The observer's laser pointer: a soft lime dot (`--accent-lime`, a fill) with a white edge so it shows on any picture,
/// a short fading trail, and a ring that opens where they click.
private final class PointerDotView: NSView {
    var frameToDraw = PointerTrail.Frame() { didSet { if frameToDraw != oldValue { needsDisplay = true } } }
    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        let size = bounds.size
        let lime = NSColor(srgbRed: 0x78 / 255.0, green: 0xC0 / 255.0, blue: 0, alpha: 1)
        func at(_ x: Double, _ y: Double) -> CGPoint { MarkMapping.point(UnitPoint(x: x, y: y), size: size) }
        func circle(_ c: CGPoint, _ r: CGFloat) -> NSBezierPath { NSBezierPath(ovalIn: NSRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r)) }
        let trail = frameToDraw.trail
        for (a, b) in zip(trail, trail.dropFirst()) {
            let line = NSBezierPath()
            line.move(to: at(a.x, a.y)); line.line(to: at(b.x, b.y))
            line.lineWidth = 3 + 7 * CGFloat(b.alpha); line.lineCapStyle = .round
            lime.withAlphaComponent(0.55 * CGFloat(a.alpha)).setStroke(); line.stroke()
        }
        for r in frameToDraw.ripples {
            let ring = circle(at(r.x, r.y), 10 + 34 * CGFloat(r.progress))
            ring.lineWidth = 3
            lime.withAlphaComponent(CGFloat(1 - r.progress)).setStroke(); ring.stroke()
        }
        guard let head = frameToDraw.head else { return }
        let c = at(head.x, head.y), alpha = CGFloat(head.alpha)
        lime.withAlphaComponent(0.25 * alpha).setFill(); circle(c, 18).fill()
        lime.withAlphaComponent(0.9 * alpha).setFill(); circle(c, 8).fill()
        let edge = circle(c, 8); edge.lineWidth = 1.5
        NSColor.white.withAlphaComponent(0.85 * alpha).setStroke(); edge.stroke()
    }
}

/// Top-left origin, so the points the painter gets are the display-relative points `MarkMapping` produced. The marks are
/// drawn here; the dim, the dot and the card are subviews above them.
private final class OverlayCanvas: NSView {
    private let model: ScreenAnnotationModel
    private let scrim = CalibrationScrimView(frame: .zero)
    private let dot = CalibrationDotView(frame: .zero)
    let pointer = PointerDotView(frame: .zero)
    private var scrimShown = false

    init(model: ScreenAnnotationModel) {
        self.model = model
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor
        for v in [pointer, scrim, dot] {
            v.autoresizingMask = [.width, .height]
            addSubview(v)
        }
        dot.alphaValue = 0
    }
    required init?(coder: NSCoder) { nil }
    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func layout() {
        super.layout()
        pointer.frame = bounds
        scrim.frame = bounds
        dot.frame = bounds
    }

    override func draw(_ dirtyRect: NSRect) {
        for mark in MainActor.assumeIsolated({ model.marks }) { AnnotationPainter.draw(mark) }
    }

    /// The dim fades in and lifts in 200 ms; the dot moves with the timer (no animation of its own).
    func setScene(_ scene: CalibrationScene?, animated: Bool, completion: (() -> Void)? = nil) {
        if let scene { dot.scene = scene }
        let show = scene != nil
        let change = { (ctx: NSAnimationContext) in
            ctx.duration = animated ? Double(GazeRules.dimMs) / 1000 : 0
            ctx.timingFunction = CAMediaTimingFunction(name: show ? .easeOut : .easeIn)
            self.scrim.animator().alphaValue = show ? 1 : 0
            self.dot.animator().alphaValue = show ? 1 : 0
        }
        if show == scrimShown {
            completion?()
            return
        }
        scrimShown = show
        NSAnimationContext.runAnimationGroup(change, completionHandler: { [weak self] in
            if !show { self?.dot.scene = nil }
            completion?()
        })
    }
}
