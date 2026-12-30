//
//  RoomKeyCommands.swift
//  Greenroom Rooms
//
//  The one owner of the Room menu in the menu bar: builds it (`RoomMenuBar`), places it once at launch, and hands it
//  every keystroke. Nothing else in the app names the bar, and SwiftUI declares no Room menu of its own.
//

import AppKit
import Combine

@MainActor enum RoomKeyCommands {
    private static var room: RoomMenuBar?
    private static var monitor: Any?
    private static var leaving: AnyCancellable?

    /// The bar is SwiftUI's and may be a turn behind the app delegate.
    static func install(tries: Int = 50) {
        guard room == nil else { return }
        guard let bar = NSApp.mainMenu else {
            if tries > 0 { DispatchQueue.main.async { install(tries: tries - 1) } }
            return
        }
        let made = RoomMenuBar(rows: rows, press: { key in
            // Keys typed in a screen of yours are its window\u{2019}s, never the room\u{2019}s or the call\u{2019}s.
            if NSApp.currentEvent?.type == .keyDown, let typedIn = NSApp.keyWindow,
               RoomsWindows.kind(of: typedIn) == .myScreen { return }
            guard let coordinator = CoordinatorController.shared else { return }
            LiveRoomStore.shared(coordinator).press(key)
        })
        room = made
        RoomKeepingBar.put(made.menu, in: bar, before: NSApp.windowsMenu)
        leaving = NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)
            .sink { _ in MainActor.assumeIsolated { made.close() } }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            MainActor.assumeIsolated { made.keyDown(event, typingIn: NSApp.keyWindow?.firstResponder as? NSTextView) }
        }
    }

    private static func rows() -> [RoomMenuRow] {
        let store = CoordinatorController.shared.map { LiveRoomStore.shared($0) }
        let shortcuts = RoomShortcuts.shared
        let keys = RoomMenuKeys(map: shortcuts.map, off: shortcuts.off, anywhere: shortcuts.anywhere && !shortcuts.voiceOver)
        return RoomTopMenuRules.rows(store?.current, keys: keys, blocked: store?.roomKeyBlocked == true)
    }
}
