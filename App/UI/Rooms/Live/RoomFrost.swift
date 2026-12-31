//
//  RoomFrost.swift
//  Greenroom Rooms
//
//  Which of our own windows frost, and when. One truth: whether you are sharing your screen (LiveRoomSharing's
//  flow); a guest's share does not count. The audience and people screens are never touched and stay solid.
//  Others never see these windows: the capture leaves this app out (StageScreenSource), except a popped-out window
//  you have shown to everyone (`seen`), which turns solid.
//

import AppKit
import SwiftUI

@MainActor enum RoomFrost {
    /// What you have shown to everyone, and the share it goes with.
    static let seen: RoomShareSeen = {
        let made = RoomShareSeen(screen: RoomSeenMac())
        // For the life of the app. A turn later: it may be posted from inside a change the owner asked for.
        _ = NotificationCenter.default.addObserver(forName: ShareVisibleWindows.captureDidChange, object: nil,
                                                   queue: .main) { _ in
            DispatchQueue.main.async { MainActor.assumeIsolated { RoomFrost.seen.captureChanged() } }
        }
        return made
    }()

    static func follow(_ share: RoomSeenShare) {
        seen.follow(share)
        for window in RoomsWindows.all(where: { $0.rules.frosts }) { show(window) }
    }

    /// Frost and solid sheet under a window's content, once; `ground` is the sheet's colour.
    static func install(in window: NSWindow, ground: Color) {
        // A window opened during a share is glass from its first frame, not faded to it.
        WindowFrost.install(in: window, solid: NSColor(ground), backdrop: backdrop(window), transparentTitlebar: true)
        // Said outright: unset, macOS lets a press through wherever a window is see-through, so on glass neither Close
        // nor the title could be pressed.
        window.ignoresMouseEvents = false
        warm(window)
        show(window)
    }

    /// The sand, between the blur and the solid sheet.
    private static func warm(_ window: NSWindow) {
        guard let frame = window.contentView?.superview,
              !frame.subviews.contains(where: { $0.identifier == sandID }),
              let blur = frame.subviews.first(where: { $0.identifier?.rawValue == "greenroom.window.frost" }) else { return }
        let sand = NSView(frame: frame.bounds)
        sand.wantsLayer = true
        sand.layer?.backgroundColor = NSColor(RoomsFrost.sand).cgColor   // one colour, light and dark
        sand.identifier = sandID
        sand.autoresizingMask = [.width, .height]
        frame.addSubview(sand, positioned: .above, relativeTo: blur)
    }

    private static let sandID = NSUserInterfaceItemIdentifier("greenroom.rooms.sand")

    static func show(_ window: NSWindow) { WindowFrost.show(backdrop(window), in: window) }

    private static func backdrop(_ window: NSWindow) -> WindowBackdrop {
        // With Reduce Transparency the sheet stays up.
        seen.look(window.windowNumber).glass && !NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
            ? .frosted : .solid
    }
}

/// The display capture's list of our windows it leaves in: the only place rooms adds to it.
@MainActor private final class RoomSeenMac: RoomSeenScreen {
    var now: TimeInterval { ProcessInfo.processInfo.systemUptime }
    var lets: Set<Int> { ShareVisibleWindows.captureLets }
    var mayLet: Set<Int> { ShareVisibleWindows.captureMayLet }
    func askAgain() { ShareVisibleWindows.askAgain() }
    /// Only a window whose kind may be shared.
    func letIn(_ window: Int) { if RoomsWindows.mayShare(number: window) { ShareVisibleWindows.add(window) } }
    func leaveOut(_ window: Int) { ShareVisibleWindows.remove(window) }
    func after(_ seconds: TimeInterval, _ body: @escaping @MainActor () -> Void) {
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { MainActor.assumeIsolated(body) }
    }
}

/// Put behind the rooms window's root.
struct RoomFrostAnchor: NSViewRepresentable {
    private final class Anchor: NSView {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let window else { return }
            MainActor.assumeIsolated { RoomFrost.install(in: window, ground: Brand.ground) }
        }
    }

    func makeNSView(context: Context) -> NSView { Anchor(frame: .zero) }
    func updateNSView(_ view: NSView, context: Context) {}
}
