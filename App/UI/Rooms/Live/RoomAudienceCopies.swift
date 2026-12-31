//
//  RoomAudienceCopies.swift
//  Greenroom Rooms
//
//  The audience screen's other windows: the copies on further audience displays, and the card's live view. Both show
//  the last picture put on the audience screen; a copy just made is not seen until that picture was made for it
//  (`RoomRevealGate`).
//

import AppKit
import CoreVideo
import SwiftUI

/// The other audience displays: each a window filling it with the Projector\u{2019}s own picture.
@MainActor final class RoomAudienceCopies {
    private var windows: [String: NSWindow] = [:]

    func keepLevel() { for window in windows.values { window.level = RoomAudienceCover.level } }
    func show(on ids: [String], revision: Int, groundAtOnce: Set<String>, log: (String) -> Void) {
        defer { keepLevel() }
        for (id, window) in windows where !ids.contains(id) {
            window.orderOut(nil)
            window.contentView = nil
            windows[id] = nil
        }
        for id in ids {
            guard let screen = DisplayResolver.screen(forUUID: id) else { continue }
            if let window = windows[id] {
                if window.frame != screen.frame {
                    window.setFrame(screen.frame, display: true)
                    log("had to put a copy of the audience screen right")
                }
                continue
            }
            let window = RoomsWindows.window(.audienceCopy, contentRect: screen.frame, styleMask: .borderless)
            window.identifier = NSUserInterfaceItemIdentifier("rooms.audienceCopy")
            // Over the menu bar and the Dock (the table's level): the whole display is the audience\u{2019}s.
            window.backgroundColor = .black
            let view = AudiencePreviewView(frame: NSRect(origin: .zero, size: screen.frame.size), every: 1.0 / 30)
            view.hold = (RoomRevealGate(needed: revision, since: ProcessInfo.processInfo.systemUptime,
                                        groundAtOnce: groundAtOnce.contains(id)))
            window.alphaValue = 0
            window.contentView = view
            window.setFrame(screen.frame, display: false)
            window.orderFrontRegardless()
            windows[id] = window
        }
    }
}

/// The card's live view: the last picture put on the audience screen.
struct AudiencePreview: NSViewRepresentable {
    func makeNSView(context: Context) -> AudiencePreviewView { AudiencePreviewView() }
    func updateNSView(_ view: AudiencePreviewView, context: Context) {}
}

final class AudiencePreviewView: NSView {
    private var timer: Timer?
    private var every: TimeInterval = 0.1
    /// A copy\u{2019}s window is not seen until the picture made for it is there; nil once it is.
    var hold: RoomRevealGate?

    private func look() {
        if let gate = hold {
            switch gate.seen(drawn: RoomAudienceFeed.shared.drawnRevision, now: ProcessInfo.processInfo.systemUptime) {
            case .hidden: return
            case .ground: window?.alphaValue = 1; return
            case .picture: hold = nil; show(); window?.alphaValue = 1; return
            }
        }
        // A copy rests while unseen; the Projector itself never does.
        if RoomsSeenTicks.isSeen(window) { show() }
    }

    private func show() {
        guard let frame = RoomAudienceFeed.shared.lastFrame else { layer?.contents = nil; return }
        guard let surface = CVPixelBufferGetIOSurface(frame)?.takeUnretainedValue() else { return }
        layer?.contents = surface
    }

    convenience init(frame: NSRect, every: TimeInterval) {
        self.init(frame: frame)
        self.every = every
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        wantsLayer = true
        // A copy still waiting shows the page\u{2019}s own plain ground.
        layer?.backgroundColor = (hold == nil ? nil : RoomScreen.edge) ?? NSColor.black.cgColor
        layer?.contentsGravity = .resizeAspect
        timer?.invalidate()
        guard window != nil else { timer = nil; return }
        timer = Timer.scheduledTimer(withTimeInterval: every, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.look() }
        }
        // Ready already: seen in the same turn.
        if hold != nil { look() }
    }
}
