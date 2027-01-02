//
//  LabControlViews.swift
//
//  `LabControlCapture` (docs/specs/lab.md R39, docs/specs/lab-machines.md "The machine window"): while a machine is in
//  control, this sits exactly over its picture and turns the mouse and the keyboard into `LabControlInput` in 0 to 1 device
//  coordinates (`LabControlInputRules`, the key names are the session helper's own `HelperKeys`). The keyboard and pointer go
//  to the tester only while CAPTURED: a click on the picture captures; ⌃⌥ pressed and released, a click outside, or the window
//  losing focus releases (`LabCaptureRules`). Captured, every key goes there, ⌘ chords and Esc included; ⌃⌘F stays here
//  (full screen). Full screen (`LabFullScreen.swift`) uses the same view, maps through the letterboxed picture, and starts
//  captured.
//
import AppKit
import Combine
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
        view.onCaptureChange = { [weak tile] captured in MainActor.assumeIsolated { tile?.captured = captured } }
        view.onFullScreen = { [weak model, weak tile, weak view] in
            MainActor.assumeIsolated { if let model, let tile { model.toggleFullScreen(tile, on: view?.window?.screen) } }
        }
        view.connectDrawing(tile: tile, model: model)
        // Here and not in `updateNSView`: taking the keyboard publishes `captured`, which a view update must not.
        view.drawingWatch = tile.$drawing.sink { [weak view] on in MainActor.assumeIsolated { view?.paused = on } }
        return view
    }

    func updateNSView(_ nsView: LabControlCaptureView, context: Context) {}

    static func dismantleNSView(_ nsView: LabControlCaptureView, coordinator: ()) { nsView.tearDown() }
}

final class LabControlCaptureView: NSView, LabControlKeyboard {
    var onInput: ((LabControlInput) -> Void)?
    var onCaptureChange: ((Bool) -> Void)?
    /// A press on the picture while an AI tester drives (Newbie). True: it paused the run, and the press goes nowhere.
    var onStepIn: (() -> Bool)?
    var onFullScreen: (() -> Void)?
    /// The pointer's distance from the top, for full screen's bar.
    var onPointer: ((CGFloat) -> Void)?
    /// Set in full screen: holding Esc calls it, and a shorter press goes to the tester when it is let go.
    var onEscapeExit: (() -> Void)?
    var onEscapeHint: ((Bool) -> Void)?
    /// Control and Option were let go by themselves: the keys are this Mac's again.
    var onKeysChord: (() -> Void)?
    private var escape = LabEscapeHold()
    private var escapeTimers: [DispatchWorkItem] = []
    /// Where the tester's picture is inside this view; nil means the whole of it.
    var pictureRect: (() -> CGRect)?
    /// The Pointer tool is on: the mouse does not go to the tester (tracking areas report moves even when covered).
    var mouseIsPointer = false { didSet { if oldValue, !mouseIsPointer { refreshCursor() } } }
    /// Full screen while only viewing: nothing here is input and the keyboard is never captured.
    var viewOnly = false
    /// A short Esc while the keys are this Mac's: viewing, or drawing in control (held, it is `onEscapeExit` as in control).
    var onEscapeTap: (() -> Void)?
    /// Draw is on while in control: nothing here is input, the pen below has the mouse and this Mac keeps the keys.
    var paused = false { didSet { if paused != oldValue { pausedChanged() } } }
    /// ⇧⌘D: Draw on or off.
    var onDrawChord: (() -> Void)?
    /// Esc pressed here while drawing.
    var onStopDrawing: (() -> Void)?
    var mayResume: () -> Bool = { false }
    /// A seam for tests: an off-screen window is never key.
    var isKey: (NSWindow) -> Bool = { $0.isKeyWindow }
    var drawingWatch: AnyCancellable?
    /// Key downs sent on. A key up goes only after its down, so the Esc or letter that ended drawing sends nothing.
    private var sentDown: Set<String> = []
    private var heldButton: (button: HostMouseButton, x: Double, y: Double)?
    /// Where the last move went: a drag says where it ended before it lets go, even if that move was too soon to send.
    private var lastMove: CGPoint?
    /// The pointer is on a bar or notice that lies over this view.
    private var covered = false
    private var picture: CGRect { pictureRect?() ?? bounds }
    private var throttle = LabControlInputRules.throttle()
    private var capture = LabCaptureRules()
    /// The button-up of the click that captured is not sent either.
    private var swallowUp = false
    private var monitor: Any?
    private var resignObserver: NSObjectProtocol?

    var isCaptured: Bool { capture.captured }
    var hasTesterKeyboard: Bool { capture.captured }
    /// A menu that had the keyboard has closed.
    func takeKeyboardBack() { if let window, isKey(window) { startCapture() } }

    func connectDrawing(tile: LabTile, model: LabControlRoomModel) {
        onDrawChord = { [weak model, weak tile] in MainActor.assumeIsolated { if let model, let tile { model.setDrawing(!tile.drawing, on: tile) } } }
        onStopDrawing = { [weak model, weak tile] in MainActor.assumeIsolated { if let model, let tile { model.closeDrawing(on: tile) } } }
        onStepIn = { [weak model, weak tile] in MainActor.assumeIsolated { if let model, let tile { return model.newbieStepIn(on: tile) } else { return false } } }
        mayResume = { [weak tile] in MainActor.assumeIsolated { tile?.inControl == true } }
    }

    private func pausedChanged() {
        if paused {
            // A button held into the pause must not stay down there.
            if let held = heldButton { onInput?(.button(x: held.x, y: held.y, button: held.button, action: .up)) }
            heldButton = nil
            swallowUp = false
            releaseCapture()
        } else if let window, LabDrawControlRules.resumesCapture(inControl: mayResume(), windowIsKey: isKey(window)) {
            startCapture()
        }
    }

    /// Gives the tester the keyboard. Not while drawing.
    func startCapture() {
        guard !paused else { return }
        window?.makeFirstResponder(self)
        note(capture.clickedInside())
    }

    func releaseCapture() {
        cancelEscape()
        note(capture.release())
    }

    private func cancelEscape() {
        escapeTimers.forEach { $0.cancel() }
        escapeTimers = []
        escape.reset()
        onEscapeHint?(false)
    }

    private func holdEscape(at now: Double) {
        guard escape.down(at: now) else { return }
        escapeTimers = [LabEscapeHold.hintAfter, LabEscapeHold.exitAfter].map { after in
            let item = DispatchWorkItem { [weak self] in self?.escapeTick(at: now + after) }
            DispatchQueue.main.asyncAfter(deadline: .now() + after, execute: item)
            return item
        }
    }

    func escapeTick(at now: Double) {
        switch escape.tick(at: now) {
        case .none: break
        case .hint: onEscapeHint?(true)
        case .exit:
            onEscapeHint?(false)
            onEscapeExit?()
        }
    }

    private func note(_ outcome: LabCaptureRules.Outcome) {
        if outcome != .none {
            onCaptureChange?(capture.captured)
            refreshCursor()
        }
    }

    /// The local cursor for where the pointer is. Over host controls it is set once, on arrival, so their own cursor stays.
    private func applyCursor(at windowPoint: NSPoint) {
        guard !mouseIsPointer, !paused else { return }   // the pointer view or the pen has it
        let over = labIsCovered(at: windowPoint)
        defer { covered = over }
        if over, covered { return }
        let point = convert(windowPoint, from: nil)
        LabCursorRules.cursor(.control(captured: capture.captured), overPicture: bounds.contains(point) && picture.contains(point),
                              overHostUI: over).nsCursor.set()
    }

    private func refreshCursor() {
        guard let window, window.isKeyWindow else { NSCursor.arrow.set(); return }
        let point = window.mouseLocationOutsideOfEventStream
        if bounds.contains(convert(point, from: nil)) { applyCursor(at: point) }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        tearDownObservers()
        guard let window else { return }
        // A click anywhere else (the toolbar, the inspector) gives the keyboard back.
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] event in
            guard let self, self.capture.captured else { return event }
            if event.window !== self.window || !self.bounds.contains(self.convert(event.locationInWindow, from: nil)) { self.releaseCapture() }
            return event
        }
        resignObserver = NotificationCenter.default.addObserver(forName: NSWindow.didResignKeyNotification, object: window, queue: .main) { [weak self] _ in
            self?.releaseCapture()
        }
    }

    private func tearDownObservers() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        if let resignObserver { NotificationCenter.default.removeObserver(resignObserver) }
        monitor = nil; resignObserver = nil
    }

    func tearDown() {
        releaseCapture()
        tearDownObservers()
        NSCursor.arrow.set()
    }

    override func resignFirstResponder() -> Bool {
        releaseCapture()
        return super.resignFirstResponder()
    }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for t in trackingAreas { removeTrackingArea(t) }
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseMoved, .mouseEnteredAndExited, .cursorUpdate, .activeInKeyWindow, .inVisibleRect], owner: self, userInfo: nil))
    }

    override func cursorUpdate(with event: NSEvent) { applyCursor(at: event.locationInWindow) }
    override func mouseEntered(with event: NSEvent) { applyCursor(at: event.locationInWindow) }
    override func mouseExited(with event: NSEvent) {
        covered = false
        if !mouseIsPointer, !paused { NSCursor.arrow.set() }
    }

    /// nil on the black bars of full screen.
    private func unit(_ event: NSEvent, clamped: Bool = false) -> (x: Double, y: Double)? {
        let point = convert(event.locationInWindow, from: nil)
        guard clamped || picture.contains(point) || pictureRect == nil else { return nil }
        return LabControlInputRules.unit(point, in: picture)
    }

    private func button(_ event: NSEvent, _ b: HostMouseButton, _ action: HostButtonAction) {
        guard !viewOnly, !paused else { return }
        capture.used()
        if action == .up, swallowUp { swallowUp = false; return }
        // Before the capture: the first click only takes the keyboard and is never forwarded.
        if action == .down, unit(event) != nil, onStepIn?() == true { swallowUp = true; return }
        if !capture.captured {
            if action == .down { swallowUp = true; startCapture() }
            return
        }
        window?.makeFirstResponder(self)
        // A button let go on a black bar must still go up on the tester.
        guard let p = unit(event, clamped: action == .up) else { return }
        if action == .up, heldButton != nil, lastMove != CGPoint(x: p.x, y: p.y), heldButton.map({ $0.x != p.x || $0.y != p.y }) == true {
            onInput?(.move(x: p.x, y: p.y))
        }
        lastMove = nil
        heldButton = action == .down ? (b, p.x, p.y) : nil
        onInput?(.button(x: p.x, y: p.y, button: b, action: action))
    }

    override func mouseDown(with event: NSEvent) { button(event, .left, .down) }
    override func mouseUp(with event: NSEvent) { button(event, .left, .up) }
    override func rightMouseDown(with event: NSEvent) { button(event, .right, .down) }
    override func rightMouseUp(with event: NSEvent) { button(event, .right, .up) }
    override func otherMouseDown(with event: NSEvent) { button(event, .middle, .down) }
    override func otherMouseUp(with event: NSEvent) { button(event, .middle, .up) }

    private func move(_ event: NSEvent) {
        onPointer?(convert(event.locationInWindow, from: nil).y)
        applyCursor(at: event.locationInWindow)
        guard !mouseIsPointer, capture.captured, let p = unit(event), throttle.accept(t: event.timestamp, x: p.x, y: p.y) else { return }
        lastMove = CGPoint(x: p.x, y: p.y)
        onInput?(.move(x: p.x, y: p.y))
    }

    override func mouseMoved(with event: NSEvent) { move(event) }
    override func mouseDragged(with event: NSEvent) { drag(event) }
    override func rightMouseDragged(with event: NSEvent) { drag(event) }
    override func otherMouseDragged(with event: NSEvent) { drag(event) }

    /// A drag that leaves the picture stays at its edge.
    private func drag(_ event: NSEvent) {
        guard capture.captured, !swallowUp, let p = unit(event, clamped: true), throttle.accept(t: event.timestamp, x: p.x, y: p.y) else { return }
        lastMove = CGPoint(x: p.x, y: p.y)
        onInput?(.move(x: p.x, y: p.y))
    }

    override func scrollWheel(with event: NSEvent) {
        guard capture.captured, let p = unit(event) else { super.scrollWheel(with: event); return }
        let lines = LabControlInputRules.scrollLines(deltaX: Double(event.scrollingDeltaX), deltaY: Double(event.scrollingDeltaY), precise: event.hasPreciseScrollingDeltas)
        guard lines.dx != 0 || lines.dy != 0 else { return }
        onInput?(.scroll(x: p.x, y: p.y, dx: lines.dx, dy: lines.dy))
    }

    override func flagsChanged(with event: NSEvent) {
        var held = Set<LabCaptureRules.Modifier>()
        let flags = event.modifierFlags
        if flags.contains(.control) { held.insert(.control) }
        if flags.contains(.option) { held.insert(.option) }
        if flags.contains(.command) { held.insert(.command) }
        if flags.contains(.shift) { held.insert(.shift) }
        let outcome = capture.flags(held)
        note(outcome)
        if outcome == .released { onKeysChord?() }
        super.flagsChanged(with: event)
    }

    override func keyDown(with event: NSEvent) {
        if !key(event, down: true) { super.keyDown(with: event) }
    }

    override func keyUp(with event: NSEvent) {
        if !key(event, down: false) { super.keyUp(with: event) }
    }

    /// False: not the tester's (the keyboard is not captured), let the responder chain have it.
    @discardableResult
    private func key(_ event: NSEvent, down: Bool) -> Bool {
        capture.used()
        let mods = LabControlInputRules.modifiers(rawFlags: event.modifierFlags.rawValue)
        if LabControlInputRules.isFullScreenChord(keyCode: event.keyCode, modifiers: mods) {
            if down, !event.isARepeat { onFullScreen?() }
            return true
        }
        if !viewOnly, LabControlInputRules.isDrawChord(keyCode: event.keyCode, modifiers: mods) {
            if down, !event.isARepeat { onDrawChord?() }
            return true
        }
        if paused {
            guard event.keyCode == LabControlInputRules.escapeKeyCode else { return false }
            if down, !event.isARepeat { onStopDrawing?() }
            return true
        }
        guard capture.captured else { return false }
        if onEscapeExit != nil, handledEscape(event, down: down, modifiers: mods) { return true }
        if let name = LabControlInputRules.keyName(code: event.keyCode) { forwardKey(name, down: down, modifiers: mods) }
        return true
    }

    private func forwardKey(_ name: String, down: Bool, modifiers: [String]) {
        if down { sentDown.insert(name) } else if sentDown.remove(name) == nil { return }
        onInput?(.key(name: name, down: down, modifiers: modifiers))
    }

    /// The Esc of full screen while only viewing.
    func viewEscape(_ event: NSEvent, down: Bool) {
        if down { holdEscape(at: event.timestamp); return }
        let up = escape.up(at: event.timestamp)
        guard up != .notOurs else { return }
        cancelEscape()
        if up == .tap { onEscapeTap?() }
    }

    /// True: the Esc is being held back (or was the exit). Another key pressed meanwhile sends the held Esc first.
    private func handledEscape(_ event: NSEvent, down: Bool, modifiers: [String]) -> Bool {
        guard event.keyCode == LabControlInputRules.escapeKeyCode else {
            if down, escape.since != nil, let esc = LabControlInputRules.keyName(code: LabControlInputRules.escapeKeyCode) {
                cancelEscape()
                forwardKey(esc, down: true, modifiers: [])
            }
            return false
        }
        if down {
            // ⌘⌥Esc and the like are the tester's at once.
            guard modifiers.isEmpty else { return false }
            holdEscape(at: event.timestamp)
            return true
        }
        let up = escape.up(at: event.timestamp)
        guard up != .notOurs else { return false }
        cancelEscape()
        if up == .tap, let esc = LabControlInputRules.keyName(code: event.keyCode) {
            onInput?(.key(name: esc, down: true, modifiers: []))
            onInput?(.key(name: esc, down: false, modifiers: []))
        }
        return true
    }

    override func hitTest(_ point: NSPoint) -> NSView? { paused ? nil : super.hitTest(point) }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        // ⇧⌘D works whoever in this window has the keys: the tester, the pen or a field.
        if !viewOnly, event.type == .keyDown,
           LabControlInputRules.isDrawChord(keyCode: event.keyCode, modifiers: LabControlInputRules.modifiers(rawFlags: event.modifierFlags.rawValue)) {
            if !event.isARepeat { onDrawChord?() }
            return true
        }
        if viewOnly {
            let mods = LabControlInputRules.modifiers(rawFlags: event.modifierFlags.rawValue)
            guard event.type == .keyDown, LabControlInputRules.isFullScreenChord(keyCode: event.keyCode, modifiers: mods) else { return false }
            if !event.isARepeat { onFullScreen?() }
            return true
        }
        guard window?.firstResponder === self, event.type == .keyDown, key(event, down: true) else { return false }
        let mods = LabControlInputRules.modifiers(rawFlags: event.modifierFlags.rawValue)
        // AppKit swallows the key-up of a ⌘ key, which would leave it held down on the tester.
        if mods.contains("command"), !LabControlInputRules.isFullScreenChord(keyCode: event.keyCode, modifiers: mods) { key(event, down: false) }
        return true
    }
}
