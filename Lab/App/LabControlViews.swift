//
//  LabControlViews.swift
//
//  One small view of M7 (docs/specs/lab.md R39):
//
//   - `LabControlCapture`: while a tile is in control, this sits exactly over the tester's picture and turns the mouse and the
//     keyboard into `LabControlInput` in 0 to 1 device coordinates (`LabControlInputRules`, the key names are the session
//     helper's own `HelperKeys`). Esc gives control back; Shift-Esc sends an Escape to the device. Menu shortcuts (Command-key
//     equivalents) go to the device too, except Quit, Close, Minimise and Hide, so the observer is never locked in.
//
import AppKit
import SwiftUI

struct LabControlCapture: NSViewRepresentable {
    let tile: LabTile
    let model: LabControlRoomModel

    func makeNSView(context: Context) -> LabControlCaptureView {
        let view = LabControlCaptureView()
        view.onInput = { [weak model, weak tile] input in
            guard let model, let tile else { return }
            MainActor.assumeIsolated { model.controlInput(input, on: tile) }
        }
        view.onRelease = { [weak model, weak tile] in
            guard let model, let tile else { return }
            MainActor.assumeIsolated { model.setControl(false, on: tile) }
        }
        DispatchQueue.main.async { view.window?.makeFirstResponder(view) }
        return view
    }

    func updateNSView(_ nsView: LabControlCaptureView, context: Context) {}
}

final class LabControlCaptureView: NSView {
    var onInput: ((LabControlInput) -> Void)?
    var onRelease: (() -> Void)?
    private var throttle = LabControlInputRules.throttle()

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for t in trackingAreas { removeTrackingArea(t) }
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseMoved, .activeInKeyWindow, .inVisibleRect], owner: self, userInfo: nil))
    }

    override func resetCursorRects() { addCursorRect(bounds, cursor: .crosshair) }

    private func unit(_ event: NSEvent) -> (x: Double, y: Double)? {
        LabControlInputRules.unit(convert(event.locationInWindow, from: nil), in: bounds)
    }

    private func button(_ event: NSEvent, _ b: HostMouseButton, _ action: HostButtonAction) {
        window?.makeFirstResponder(self)
        guard let p = unit(event) else { return }
        onInput?(.button(x: p.x, y: p.y, button: b, action: action))
    }

    override func mouseDown(with event: NSEvent) { button(event, .left, .down) }
    override func mouseUp(with event: NSEvent) { button(event, .left, .up) }
    override func rightMouseDown(with event: NSEvent) { button(event, .right, .down) }
    override func rightMouseUp(with event: NSEvent) { button(event, .right, .up) }
    override func otherMouseDown(with event: NSEvent) { button(event, .middle, .down) }
    override func otherMouseUp(with event: NSEvent) { button(event, .middle, .up) }

    private func move(_ event: NSEvent) {
        guard let p = unit(event), throttle.accept(t: event.timestamp, x: p.x, y: p.y) else { return }
        onInput?(.move(x: p.x, y: p.y))
    }

    override func mouseMoved(with event: NSEvent) { move(event) }
    override func mouseDragged(with event: NSEvent) { move(event) }
    override func rightMouseDragged(with event: NSEvent) { move(event) }

    override func scrollWheel(with event: NSEvent) {
        guard let p = unit(event) else { return }
        let lines = LabControlInputRules.scrollLines(deltaX: Double(event.scrollingDeltaX), deltaY: Double(event.scrollingDeltaY), precise: event.hasPreciseScrollingDeltas)
        guard lines.dx != 0 || lines.dy != 0 else { return }
        onInput?(.scroll(x: p.x, y: p.y, dx: lines.dx, dy: lines.dy))
    }

    override func keyDown(with event: NSEvent) { key(event, down: true) }
    override func keyUp(with event: NSEvent) { key(event, down: false) }

    private func key(_ event: NSEvent, down: Bool) {
        let mods = LabControlInputRules.modifiers(rawFlags: event.modifierFlags.rawValue)
        if down, LabControlInputRules.releases(keyCode: event.keyCode, modifiers: mods) { onRelease?(); return }
        if !down, LabControlInputRules.releases(keyCode: event.keyCode, modifiers: mods) { return }
        guard let name = LabControlInputRules.keyName(code: event.keyCode) else { return }
        onInput?(.key(name: name, down: down, modifiers: mods))
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard window?.firstResponder === self, event.type == .keyDown else { return false }
        let mods = LabControlInputRules.modifiers(rawFlags: event.modifierFlags.rawValue)
        if mods == ["command"], let c = event.charactersIgnoringModifiers?.lowercased(), ["q", "w", "m", "h"].contains(c) { return false }
        key(event, down: true)
        return true
    }
}
