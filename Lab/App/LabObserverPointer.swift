//
//  LabObserverPointer.swift
//
//  The Pointer tool (PROTOCOL.md 6.18): the control room's side. The observer's cursor over a machine's picture is sent
//  as a laser pointer (`pointer.move|click|hide`), never as input: no click reaches the tester. Also here: the view that
//  takes the mouse while the tool is on, the toolbar button, and the player's redraw of the dot.
//
import AppKit
import SwiftUI

extension LabControlRoomModel {
    /// Why the tool cannot be turned on in a machine window now, nil when it can. (Full screen has its own bar: it points
    /// while viewing, and in Control its button pauses the mouse going to the tester.)
    func pointerBlockReason(for tile: LabTile) -> String? {
        if !tile.isConnected { return "\(tile.label) is not connected." }
        if !tile.hasScreen { return "There is no picture to point at yet." }
        if !canPoint(tile) { return "\(tile.label) cannot show a pointer. Its agent may need an update." }
        if tile.inControl || tile.controlPending { return "Switch to View to point. In Control your own mouse is on its screen." }
        return nil
    }

    func setPointing(_ on: Bool, on tile: LabTile) {
        guard tile.pointing != on else { return }
        if on {
            guard canPoint(tile) else { return }
            closeDrawing(on: tile)
        }
        tile.pointing = on
        tile.pointerSend.reset()
        LabLog.log("pointer \(on ? "on" : "off"): \(tile.label) [\(tile.id)] mode=\(tile.inControl ? "control" : "view")")
        if !on { connection(of: tile)?.send(.pointer(.pointerHide)) }
        if tile.recorded { log(LabEventRules.pointer(on ? .pointerOn : .pointerOff, at: nowMs(), device: tile.id)) }
    }

    func pointerMoved(x: Double, y: Double, on tile: LabTile) {
        guard tile.pointing else { return }
        switch tile.pointerSend.offer(CGPoint(x: x, y: y), at: ProcessInfo.processInfo.systemUptime) {
        case .send(let p): sendPointer(p, on: tile)
        case .wait(let delay):
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self, weak tile] in
                MainActor.assumeIsolated {
                    guard let self, let tile, tile.pointing, let p = tile.pointerSend.flush(at: ProcessInfo.processInfo.systemUptime) else { return }
                    self.sendPointer(p, on: tile)
                }
            }
        case .held: break
        }
    }

    /// "Look here": a ripple on their screen. Never a click there.
    func pointerClicked(x: Double, y: Double, on tile: LabTile) {
        guard tile.pointing else { return }
        tile.pointerSend.reset()
        connection(of: tile)?.send(.pointer(.pointerClick(x: x, y: y)))
        guard tile.recorded, state.isRunning, reaches(tile) else { return }
        let ms = nowMs()
        pointerLog?.click(device: tile.id, atMs: ms, x: x, y: y)
        log(LabEventRules.pointer(.pointerClick, at: ms, device: tile.id, x: x, y: y))
    }

    /// What is sent to a machine that is not answering does not arrive, so the take does not say it did.
    private func reaches(_ tile: LabTile) -> Bool { tile.isConnected && tile.silentSeconds == nil }

    private func sendPointer(_ p: CGPoint, on tile: LabTile) {
        connection(of: tile)?.send(.pointer(.pointerMove(x: Double(p.x), y: Double(p.y))))
        if tile.recorded, state.isRunning, reaches(tile) { pointerLog?.move(device: tile.id, atMs: nowMs(), x: Double(p.x), y: Double(p.y)) }
    }
}

// MARK: The mouse while the tool is on

/// Lies over the picture: moves point, a click ripples, nothing goes through to what is under it. It takes no keyboard.
final class LabPointerTrackingView: NSView {
    var onMove: ((Double, Double) -> Void)?
    var onClick: ((Double, Double) -> Void)?
    /// Where the picture is inside this view; nil means the whole of it.
    var pictureRect: (() -> CGRect)?
    private var picture: CGRect { pictureRect?() ?? bounds }

    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    /// The area is there from the moment the view is in a window, without waiting for AppKit to ask.
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        updateTrackingAreas()
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for t in trackingAreas { removeTrackingArea(t) }
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseMoved, .mouseEnteredAndExited, .cursorUpdate, .activeInKeyWindow, .inVisibleRect], owner: self, userInfo: nil))
    }

    /// The pointer is on a bar or notice that lies over this view.
    private var covered = false

    private func applyCursor(_ event: NSEvent) {
        guard !isHidden else { return }
        let over = labIsCovered(at: event.locationInWindow)
        defer { covered = over }
        if over, covered { return }
        LabCursorRules.cursor(.pointer, overPicture: picture.contains(convert(event.locationInWindow, from: nil)), overHostUI: over).nsCursor.set()
    }

    override func cursorUpdate(with event: NSEvent) { applyCursor(event) }
    override func mouseEntered(with event: NSEvent) { applyCursor(event) }
    override func mouseExited(with event: NSEvent) {
        covered = false
        if !isHidden { NSCursor.arrow.set() }
    }
    override func viewWillMove(toWindow newWindow: NSWindow?) {
        super.viewWillMove(toWindow: newWindow)
        if newWindow == nil, window != nil { NSCursor.arrow.set() }
    }

    private func unit(_ event: NSEvent) -> (x: Double, y: Double)? {
        LabObserverPointerRules.unit(convert(event.locationInWindow, from: nil), picture: picture)
    }

    override func mouseMoved(with event: NSEvent) { applyCursor(event); if let p = unit(event) { onMove?(p.x, p.y) } }
    override func mouseDragged(with event: NSEvent) { if let p = unit(event) { onMove?(p.x, p.y) } }
    override func mouseDown(with event: NSEvent) { if let p = unit(event) { onClick?(p.x, p.y) } }
    override func mouseUp(with event: NSEvent) {}
    override func rightMouseDown(with event: NSEvent) {}
    override func scrollWheel(with event: NSEvent) {}

    func connect(tile: LabTile, model: LabControlRoomModel) {
        onMove = { [weak model, weak tile] x, y in MainActor.assumeIsolated { if let model, let tile { model.pointerMoved(x: x, y: y, on: tile) } } }
        onClick = { [weak model, weak tile] x, y in MainActor.assumeIsolated { if let model, let tile { model.pointerClicked(x: x, y: y, on: tile) } } }
    }
}

struct LabPointerCapture: NSViewRepresentable {
    let tile: LabTile
    let model: LabControlRoomModel

    func makeNSView(context: Context) -> LabPointerTrackingView {
        let view = LabPointerTrackingView()
        view.connect(tile: tile, model: model)
        return view
    }

    func updateNSView(_ nsView: LabPointerTrackingView, context: Context) {}
}

/// The toolbar's Pointer button, next to Draw.
struct LabPointerButton: View {
    @ObservedObject var fleet: LabControlRoomModel
    @ObservedObject var tile: LabTile

    var body: some View {
        let why = tile.pointing ? nil : fleet.pointerBlockReason(for: tile)
        Button { fleet.setPointing(!tile.pointing, on: tile) } label: {
            LabToolLabel("Pointer", "cursorarrow.rays", on: tile.pointing)
        }
        .unavailable(because: why.map { "Pointer: \($0)" })
        .help(why.map { "Pointer: \($0)" } ?? (tile.pointing ? "Stop pointing (L)" : "Point at its screen; a click says look here. Nothing is clicked there. (L)"))
        .accessibilityAddTraits(tile.pointing ? .isSelected : [])
    }
}

// MARK: The player's redraw

/// The dot and its trail as they were on the tester's screen, over the picture.
struct LabObserverPointerOverlay: View {
    let track: LabPointerTrack
    let offs: [Int]
    /// The time to draw, read at each frame.
    let ms: () -> Int
    let playing: Bool

    var body: some View {
        TimelineView(.animation(paused: !playing)) { _ in
            let now = ms()
            let frame = LabObserverPointerRules.trail(track, offs: offs, atMs: now).frame(at: Double(now) / 1000)
            Canvas { context, size in
                func at(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: x * size.width, y: y * size.height) }
                func circle(_ c: CGPoint, _ r: CGFloat) -> Path { Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r)) }
                for (a, b) in zip(frame.trail, frame.trail.dropFirst()) {
                    var line = Path(); line.move(to: at(a.x, a.y)); line.addLine(to: at(b.x, b.y))
                    context.stroke(line, with: .color(LabColor.live.opacity(0.55 * a.alpha)), style: StrokeStyle(lineWidth: 2 + 5 * b.alpha, lineCap: .round))
                }
                for r in frame.ripples {
                    context.stroke(circle(at(r.x, r.y), 7 + 22 * r.progress), with: .color(LabColor.live.opacity(1 - r.progress)), lineWidth: 2)
                }
                if let head = frame.head {
                    let c = at(head.x, head.y)
                    context.fill(circle(c, 12), with: .color(LabColor.live.opacity(0.25 * head.alpha)))
                    context.fill(circle(c, 6), with: .color(LabColor.live.opacity(0.95 * head.alpha)))
                    context.stroke(circle(c, 6), with: .color(LabColor.surface.opacity(0.85 * head.alpha)), lineWidth: 1)
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
