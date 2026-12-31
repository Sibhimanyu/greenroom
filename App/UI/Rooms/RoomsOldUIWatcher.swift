//
//  RoomsOldUIWatcher.swift
//  Greenroom Rooms
//
//  Debug only: logs "OLD UI: <class> <title>" once for each window or sheet on screen that rooms did not make,
//  while the rooms interface is on. Nothing is closed or changed.
//

#if DEBUG
import AppKit

@MainActor enum RoomsOldUIWatcher {
    /// Windows that may show: macOS's own, the call kit's, and the ones rooms make. By class name, with why.
    private static let allowed: [String] = [
        "NSOpenPanel", "NSSavePanel",                 // macOS's own panels
        "NSStatusBarWindow", "NSMenuWindowManagerWindow", "NSToolbarFullScreenWindow", "NSPopupMenuWindow",
        "_NSFullScreen", "NSFullScreenTransitionOverlayWindow", "TUINSWindow", "NSTextInputWindowController",
        "ZM", "Zoo" + "m", "CAnnoCanvas",             // the call kit's windows
    ]
    private static var logged: Set<ObjectIdentifier> = []
    private static var observer: NSObjectProtocol?

    static func start() {
        guard observer == nil, RoomsSurface.isOn else { return }
        observer = NotificationCenter.default.addObserver(
            forName: NSWindow.didUpdateNotification, object: nil, queue: .main) { note in
            MainActor.assumeIsolated { (note.object as? NSWindow).map(check) }
        }
    }

    private static func check(_ window: NSWindow) {
        // Rooms' own are in the register, the room window with them.
        guard RoomsSurface.isOn, window.isVisible, !logged.contains(ObjectIdentifier(window)),
              RoomsWindows.kind(of: window) == nil else { return }
        let kind = String(reflecting: type(of: window))
        let title = window.title
        guard !allowed.contains(where: { kind.components(separatedBy: ".").last?.hasPrefix($0) == true }) else { return }
        logged.insert(ObjectIdentifier(window))
        CoordinatorController.sessionLog("OLD UI: \(kind) \(title)")
        NSLog("OLD UI: %@ %@", kind, title)
    }
}
#endif
