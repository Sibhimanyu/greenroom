//
//  RoomsFirstPlace.swift
//  Greenroom Rooms
//
//  Where the app's window first comes up: always the main display (the one with the menu bar), whichever one it was
//  closed on. The system keeps the last place; on another display, the window is moved once as the app starts, in the
//  middle and at its own size. After that it is the user's to move.
//

import AppKit

@MainActor enum RoomsFirstPlace {
    /// Once an app start: closed and opened again, the window stays where it was put.
    private static var settled = false

    /// Nil: it is on the main display already, and stays exactly where it was.
    nonisolated static func frame(_ window: CGRect, main: CGRect, visible: CGRect) -> CGRect? {
        guard !main.contains(CGPoint(x: window.midX, y: window.midY)) else { return nil }
        let size = CGSize(width: min(window.width, visible.width), height: min(window.height, visible.height))
        return CGRect(x: (visible.midX - size.width / 2).rounded(), y: (visible.midY - size.height / 2).rounded(),
                      width: size.width, height: size.height)
    }

    /// As the window gets its page, before it is seen, and again once the system has put back the last place.
    static func settle(_ window: NSWindow) {
        guard !settled else { return }
        settled = true
        place(window)
        DispatchQueue.main.async { [weak window] in
            MainActor.assumeIsolated { if let window { place(window) } }
        }
    }

    private static func place(_ window: NSWindow) {
        guard !window.styleMask.contains(.fullScreen), let screen = NSScreen.screens.first,
              let frame = frame(window.frame, main: screen.frame, visible: screen.visibleFrame) else { return }
        window.setFrame(frame, display: false)
    }
}
