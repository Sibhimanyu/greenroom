//
//  LabAnnotationCanvas.swift
//
//  Greenroom's pen tools, pointed at a tile (docs/specs/lab.md R24). The canvas is `AnnotationCanvasView`
//  (App/Recording/ScreenAnnotationController.swift), the same view the real-screen drawing uses; the toolbar is Lab's
//  `LabDrawBar`. What changes is the surface: instead of a panel over
//  the whole screen with global points, the canvas sits over a tile's picture in a fixed reference space
//  (`LabMarkRules.referenceSize`) and is scaled onto the picture by its own bounds, so a mark keeps its place when the tile
//  is resized. The hover box (move, resize, delete) is `AnnotationChromeView` in a click-through panel, as the controller
//  builds it.
//
import AppKit
import SwiftUI

struct LabAnnotationCanvas: NSViewRepresentable {
    let tile: LabTile
    let reference: CGSize
    let active: Bool
    let done: () -> Void

    func makeNSView(context: Context) -> LabCanvasHost {
        let host = LabCanvasHost(model: tile.annotation)
        host.reference = reference
        tile.canvas = host.canvas
        return host
    }

    func updateNSView(_ host: LabCanvasHost, context: Context) {
        host.reference = reference
        tile.canvas = host.canvas
        host.canvas.onDone = done   // Esc
        if !active { host.closeChrome() }
        if active { DispatchQueue.main.async { host.window?.makeFirstResponder(host.canvas) } }
        host.canvas.needsDisplay = true
    }

    static func dismantleNSView(_ host: LabCanvasHost, coordinator: ()) { host.closeChrome() }
}

final class LabCanvasHost: NSView {
    let canvas: AnnotationCanvasView
    private let model: ScreenAnnotationModel
    var reference: CGSize = CGSize(width: LabMarkRules.referenceWidth, height: 562) { didSet { if oldValue != reference { needsLayout = true } } }
    private var chromePanel: NSPanel?
    private var chromeView: AnnotationChromeView?

    init(model: ScreenAnnotationModel) {
        self.model = model
        canvas = AnnotationCanvasView(model: model)
        super.init(frame: .zero)
        addSubview(canvas)
        canvas.onChrome = { [weak self] box in self?.showChrome(box) }
        // The Lab has no whiteboard and no "outside the shared window": those hooks stay unset.
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var isFlipped: Bool { true }

    override func layout() {
        super.layout()
        // Frame first, then bounds: the view draws and takes the mouse in reference points whatever size it is shown at.
        canvas.setFrameSize(bounds.size)
        canvas.setFrameOrigin(.zero)
        canvas.setBoundsSize(reference)
        canvas.needsDisplay = true
    }

    // The canvas has its own cursor rect, which reaches under the draw bar. The bar sets the arrow and the hand; coming
    // back onto the canvas AppKit sees no edge crossed, so the drawing cursor is put back here.
    private var covered = false

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for t in trackingAreas { removeTrackingArea(t) }
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseMoved, .activeInKeyWindow, .inVisibleRect], owner: self, userInfo: nil))
    }

    override func mouseMoved(with event: NSEvent) {
        let over = canvas.labIsCovered(at: event.locationInWindow)
        if covered, !over, MainActor.assumeIsolated({ model.tool != .pointer }) {
            LabCursorRules.cursor(.draw, overPicture: true).nsCursor.set()
            window?.invalidateCursorRects(for: canvas)   // the eraser's own cursor
        }
        covered = over
    }

    private func showChrome(_ box: NSRect?) {
        guard let box, let window else { chromePanel?.orderOut(nil); chromeView?.box = nil; return }
        if chromePanel == nil {
            let panel = NSPanel(contentRect: .zero, styleMask: [.nonactivatingPanel, .borderless], backing: .buffered, defer: false)
            panel.isReleasedWhenClosed = false
            panel.level = .floating
            panel.isOpaque = false
            panel.backgroundColor = .clear
            panel.hasShadow = false
            panel.ignoresMouseEvents = true
            panel.hidesOnDeactivate = false
            let view = AnnotationChromeView()
            panel.contentView = view
            chromePanel = panel; chromeView = view
        }
        // Above the window the canvas is in (full screen sits above the menu bar).
        chromePanel?.level = NSWindow.Level(rawValue: max(NSWindow.Level.floating.rawValue, window.level.rawValue + 1))
        if let screen = window.screen { chromePanel?.setFrame(screen.frame, display: false) }
        chromePanel?.orderFrontRegardless()
        chromeView?.box = box
    }

    func closeChrome() {
        chromePanel?.orderOut(nil)
        chromeView?.box = nil
        chromePanel = nil; chromeView = nil
    }
}
