//
//  LabTalkControl.swift
//
//  The one talk control (card hover bar, selection bar, machine window toolbar) and the "Talking to …" pill. The press
//  is a real `NSView`: SwiftUI's press gesture is swallowed by toolbar items and draggable cards.
//
import AppKit
import SwiftUI

/// A quick click latches talk on until the next click; holding is push to talk.
struct LabTalkButton<Content: View>: View {
    @ObservedObject var fleet: LabControlRoomModel
    let ids: [String]
    let reason: String?
    /// Another tooltip for where the right ⌥ does not work.
    var help: String? = nil
    /// false: the label draws its own filled state.
    var fills = true
    /// `talking`: draw the filled state.
    @ViewBuilder var label: (_ talking: Bool) -> Content

    static var hint: String { "Hold to talk \u{2014} or hold the right \u{2325} key. A click keeps it on." }

    var body: some View {
        let talking = fleet.isTalking(toAnyOf: ids)
        label(talking)
            .background { if talking, fills { RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Brand.buttonFill) } }
            .foregroundStyle(talking ? AnyShapeStyle(Color.white) : AnyShapeStyle(.primary))
            .overlay { if reason == nil { LabPressArea(down: { fleet.talkDown(ids, source: .pointer) }, up: { fleet.talkUp(.pointer, cancelled: $0) }) } }
            .unavailable(because: reason)
            .help(reason ?? (talking ? "Talking. Click to stop." : help ?? Self.hint))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(talking ? "Talking. Stop" : "Talk")
            .accessibilityAddTraits(.isButton)
            // VoiceOver presses once to start and once to stop: a press shorter than the latch time.
            .accessibilityAction { fleet.talkDown(ids, source: .pointer); fleet.talkUp(.pointer) }
    }
}

private struct LabPressArea: NSViewRepresentable {
    let down: () -> Void
    let up: (_ cancelled: Bool) -> Void

    func makeNSView(context: Context) -> LabPressView { LabPressView() }

    func updateNSView(_ view: LabPressView, context: Context) { view.down = down; view.up = up }

    static func dismantleNSView(_ view: LabPressView, coordinator: ()) { view.release(cancelled: true) }
}

/// Press on `mouseDown`, release on `mouseUp`; dragging off, losing the window or going away also releases, once.
final class LabPressView: NSView {
    var down: (() -> Void)?
    var up: ((_ cancelled: Bool) -> Void)?
    private var pressed = false
    private var observer: NSObjectProtocol?

    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        guard !pressed else { return }
        pressed = true
        down?()
    }

    override func mouseUp(with event: NSEvent) { release(cancelled: false) }

    override func mouseDragged(with event: NSEvent) {
        if !bounds.contains(convert(event.locationInWindow, from: nil)) { release(cancelled: true) }
    }

    func release(cancelled: Bool) {
        guard pressed else { return }
        pressed = false
        up?(cancelled)
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        super.viewWillMove(toWindow: newWindow)
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
        guard let newWindow else { release(cancelled: true); return }
        observer = NotificationCenter.default.addObserver(forName: NSWindow.didResignKeyNotification, object: newWindow, queue: .main) { [weak self] _ in
            self?.release(cancelled: true)
        }
    }
}

/// "Talking to …" with the microphone's level, so it is never in doubt who hears you. Click to stop.
struct LabTalkPill: View {
    @ObservedObject var fleet: LabControlRoomModel

    var body: some View {
        if let words = fleet.talkingWords {
            Button { fleet.endTalk() } label: {
                HStack(spacing: 8) {
                    Image(systemName: "mic.fill").foregroundStyle(Brand.green)
                    Text(words)
                    Capsule().fill(.quaternary).frame(width: 54, height: 6)
                        .overlay(alignment: .leading) { Capsule().fill(Brand.green).frame(width: max(6, 54 * fleet.talkLevel), height: 6) }
                    Text("Stop").foregroundStyle(.secondary)
                }
                .labPill(interactive: true)
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .help("Stop talking")
            .accessibilityLabel("\(words). Stop")
        }
    }
}
