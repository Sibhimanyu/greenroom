//
//  LiveRoomScreenCover.swift
//  Greenroom Rooms
//
//  Watches for the room in full screen on the display it shares, and puts the card in that screen's place. The rule
//  is Store/RoomScreenCoverRules; the card in the program is Stage/StageScreenCover.
//

import AppKit

@MainActor final class LiveRoomScreenCover {
    private(set) var covered = false
    /// It changed: the room is drawn again.
    var changed: () -> Void = {}
    private var clock = RoomScreenFilledClock()
    private var observers: [(NotificationCenter, NSObjectProtocol)] = []
    private var leaving = false
    private weak var coordinator: CoordinatorController?

    func check(_ coordinator: CoordinatorController) {
        self.coordinator = coordinator
        watch()
        look()
    }

    func end() {
        observers.forEach { $0.0.removeObserver($0.1) }
        observers = []
        clock = RoomScreenFilledClock()
        leaving = false
        set(false)
    }

    private func watch() {
        guard observers.isEmpty else { return }
        func add(_ center: NotificationCenter, _ name: Notification.Name, _ then: @escaping @MainActor (LiveRoomScreenCover, Any?) -> Void) {
            observers.append((center, center.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                let object = note.object
                MainActor.assumeIsolated { if let self { then(self, object) } }
            }))
        }
        add(NSWorkspace.shared.notificationCenter, NSWorkspace.activeSpaceDidChangeNotification) { me, _ in me.look() }
        add(.default, NSWindow.willExitFullScreenNotification) { me, window in
            guard (window as? NSWindow).map(MainWindow.matches) == true else { return }
            me.leaving = true
            me.look()
        }
        for name in [NSWindow.didExitFullScreenNotification, NSWindow.didEnterFullScreenNotification] {
            add(.default, name) { me, window in
                guard (window as? NSWindow).map(MainWindow.matches) == true else { return }
                me.leaving = false
                me.look()
            }
        }
    }

    private func look() {
        guard let coordinator else { return }
        let hides = RoomScreenFilled.hides(Self.facts(coordinator, leaving: leaving))
        let now = ProcessInfo.processInfo.systemUptime
        let next = clock.follow(hides, at: now)
        // The room's own beat is slower than the wait.
        if hides && !next {
            DispatchQueue.main.asyncAfter(deadline: .now() + RoomScreenFilledClock.wait) { [weak self] in
                MainActor.assumeIsolated { self?.look() }
            }
        }
        set(next)
    }

    private func set(_ next: Bool) {
        // Told every time: a capture started again has a new compositor.
        coordinator?.stage?.setScreenCovered(next)
        guard next != covered else { return }
        covered = next
        changed()
    }

    private static func facts(_ coordinator: CoordinatorController, leaving: Bool) -> RoomScreenFilled.Facts {
        guard coordinator.roomIsOpen, coordinator.shareTarget.kind == .display,
              let shared = coordinator.stage?.capturedDisplayUUID,
              let room = RoomsWindows.main,
              let screen = room.screen else { return RoomScreenFilled.Facts() }
        let window = DisplayResolver.displayID(of: screen).flatMap(DisplayResolver.uuidString(for:))
        return RoomScreenFilled.Facts(shared: shared, window: window, fullScreen: room.styleMask.contains(.fullScreen),
                                      visible: room.isVisible && !room.isMiniaturized, inFront: room.isOnActiveSpace,
                                      fills: room.frame.width >= screen.frame.width * 0.95, leaving: leaving)
    }
}
