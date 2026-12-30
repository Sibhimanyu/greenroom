//
//  RoomCloseGuard.swift
//  Greenroom Rooms
//
//  Asks before the room window goes, not after: it stands in front of the window's own delegate and passes
//  everything else on to it.
//

import AppKit

@MainActor final class RoomCloseGuard: NSObject, NSWindowDelegate {
    /// Weak, as the window's own hold on it is.
    nonisolated(unsafe) private weak var own: (any NSWindowDelegate)?
    /// False keeps the window.
    var mayClose: () -> Bool = { true }

    func stand(before window: NSWindow) {
        guard window.delegate !== self else { return }
        own = window.delegate
        window.delegate = self
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        mayClose() && (own?.windowShouldClose?(sender) ?? true)
    }

    nonisolated override func responds(to selector: Selector!) -> Bool {
        super.responds(to: selector) || (own?.responds(to: selector) ?? false)
    }

    nonisolated override func forwardingTarget(for selector: Selector!) -> Any? { own }
}

extension LiveRoomStore {
    /// With a room open, or one half set up: the window asks before it goes.
    func guardWindow() {
        guard let window = RoomsWindows.main else { return }
        closeGuard.mayClose = { [weak self] in self?.closer.mayCloseWindow() ?? true }
        closeGuard.stand(before: window)
    }
}
