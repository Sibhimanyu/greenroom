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
//  its own marks. The pairing card (PairingCardRules) is drawn on the same panel: a centred white card with the code in
//  large type and a countdown. It is part of the overlay, so it is click-through and (while capture runs) not in the picture.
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
    private var sessionShown = false
    private var card: PairingCard?
    private var cardTimer: Timer?
    private var gazeDot: GazeDisplay?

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
            self.gazeDot = nil
            MainActor.assumeIsolated { self.model?.clear() }
            self.updatePanel()
        }
    }

    func showPairing(_ card: PairingCard) {
        onMain {
            self.card = card
            self.cardTimer?.invalidate()
            self.cardTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in self?.canvas?.needsDisplay = true }
            self.updatePanel()
        }
    }

    func hidePairing() {
        onMain {
            self.card = nil
            self.cardTimer?.invalidate(); self.cardTimer = nil
            self.updatePanel()
        }
    }

    /// One calibration dot (experimental gaze, R44), or none. It rides on the session's panel.
    func showGaze(_ dot: GazeDisplay?) {
        onMain {
            self.gazeDot = dot
            if dot != nil, self.panel == nil { self.updatePanel() }
            self.canvas?.needsDisplay = true
        }
    }

    /// The panel is up while a session or a pairing card needs it.
    private func updatePanel() {
        if sessionShown || card != nil {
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
        canvas.cardProvider = { [weak self] in self?.card }
        canvas.gazeProvider = { [weak self] in self?.gazeDot }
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
    var cardProvider: () -> PairingCard? = { nil }
    var gazeProvider: () -> GazeDisplay? = { nil }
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
        if let card = cardProvider() { drawCard(card) }
        if let dot = gazeProvider() { drawGazeDot(dot) }
    }

    /// A calibration dot: a white ring with a dark halo (it reads on white and on black), an ink disc, a lime centre, and an
    /// outer ring that closes in over the dot's time so the tester knows it is about to move. Always opaque.
    private func drawGazeDot(_ dot: GazeDisplay) {
        typealias P = GazeRules.Palette
        let r = CGFloat(GazeRules.dotRadius(displayWidth: Double(bounds.width)))
        let c = CGPoint(x: bounds.width * dot.x, y: bounds.height * dot.y)
        func circle(_ radius: CGFloat) -> NSBezierPath { NSBezierPath(ovalIn: NSRect(x: c.x - radius, y: c.y - radius, width: radius * 2, height: radius * 2)) }
        let closing = r * (1 + 1.6 * CGFloat(1 - dot.progress))
        let halo = circle(closing + 3); halo.lineWidth = 8; Self.colour(P.ink).setStroke(); halo.stroke()
        let ring = circle(closing); ring.lineWidth = 4; Self.colour(P.ring).setStroke(); ring.stroke()
        Self.colour(P.ring).setFill(); circle(r + 4).fill()
        Self.colour(P.ink).setFill(); circle(r).fill()
        Self.colour(P.centre).setFill(); circle(max(4, r * 0.22)).fill()
    }

    private static func colour(_ rgb: Int) -> NSColor {
        NSColor(srgbRed: CGFloat((rgb >> 16) & 0xFF) / 255, green: CGFloat((rgb >> 8) & 0xFF) / 255, blue: CGFloat(rgb & 0xFF) / 255, alpha: 1)
    }

    /// Top-left origin (isFlipped), so the frame from `PairingCardRules.cardFrame` is used as it is.
    private func drawCard(_ card: PairingCard) {
        typealias P = PairingCardRules.Palette
        let frame = PairingCardRules.cardFrame(display: bounds.size)
        let width = frame.width
        let path = NSBezierPath(roundedRect: frame, xRadius: PairingCardRules.cornerRadius, yRadius: PairingCardRules.cornerRadius)
        NSGraphicsContext.saveGraphicsState()
        let shadow = NSShadow()
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.28)
        shadow.shadowBlurRadius = 28
        shadow.shadowOffset = NSSize(width: 0, height: -8)      // flipped view: negative is down
        shadow.set()
        Self.colour(P.surface).setFill()
        path.fill()
        NSGraphicsContext.restoreGraphicsState()
        Self.colour(P.line).setStroke()
        path.lineWidth = 1
        path.stroke()

        let pad = (width * 0.07).rounded()
        let inner = frame.insetBy(dx: pad, dy: pad)
        func draw(_ text: String, size: CGFloat, weight: NSFont.Weight, mono: Bool = false, colour: Int, kern: CGFloat = 0, at y: CGFloat, centred: Bool = false) -> CGFloat {
            let font = mono ? NSFont.monospacedSystemFont(ofSize: size, weight: weight) : NSFont.systemFont(ofSize: size, weight: weight)
            let style = NSMutableParagraphStyle()
            style.alignment = centred ? .center : .left
            style.lineBreakMode = .byTruncatingTail
            let attributed = NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: Self.colour(colour), .kern: kern, .paragraphStyle: style])
            let h = ceil(font.ascender - font.descender + font.leading)
            attributed.draw(in: NSRect(x: inner.minX, y: y, width: inner.width, height: h))
            return h
        }
        let small = PairingCardRules.smallFontSize(cardWidth: width)
        var y = inner.minY
        y += draw(PairingCardRules.eyebrow, size: small - 1, weight: .semibold, mono: true, colour: P.faint, kern: 0.8, at: y) + 6
        y += draw(PairingCardRules.title(hostName: card.hostName), size: PairingCardRules.titleFontSize(cardWidth: width), weight: .bold, colour: P.ink, at: y)
        let codeSize = PairingCardRules.codeFontSize(cardWidth: width)
        let codeHeight = ceil(codeSize * 1.2)
        let codeY = frame.midY - codeHeight / 2 + small
        _ = draw(PairingCardRules.groupedCode(card.code), size: codeSize, weight: .semibold, mono: true, colour: P.ink, kern: 2, at: codeY, centred: true)
        _ = draw(PairingCardRules.hint, size: small, weight: .regular, colour: P.body, at: inner.maxY - small * 2.9)
        let left = PairingCardRules.secondsLeft(expiresAt: card.expiresAt, now: Date())
        _ = draw(PairingCardRules.countdownLine(secondsLeft: left), size: small, weight: .medium, mono: true, colour: P.body, at: inner.maxY - small * 1.4)
    }
}
