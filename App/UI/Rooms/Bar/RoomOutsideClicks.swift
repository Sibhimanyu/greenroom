//
//  RoomOutsideClicks.swift
//  Greenroom Rooms
//
//  A press in another app closes what is open over it: the bar's own windows never hear that press.
//

import AppKit

@MainActor final class RoomOutsideClicks {
    typealias Add = (@escaping () -> Void) -> Any?
    private let add: Add
    private let remove: (Any) -> Void
    private var monitor: Any?
    var close: () -> Void = {}

    init(add: @escaping Add = { pressed in
        NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { _ in
            MainActor.assumeIsolated { pressed() }
        }
    }, remove: @escaping (Any) -> Void = { NSEvent.removeMonitor($0) }) {
        (self.add, self.remove) = (add, remove)
    }

    /// Listening only while a menu is open.
    func follow(open: Bool) {
        if open, monitor == nil {
            monitor = add { [weak self] in self?.close() }
        } else if !open, let held = monitor {
            remove(held)
            monitor = nil
        }
    }
}
