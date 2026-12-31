//
//  RoomSeenOverlay.swift
//  Greenroom Rooms
//
//  The two sheets over a window everyone sees: its controls, and its honey edge. Windows of their own, never put
//  on the capture's list, so the others' picture has the window without them. Not its child windows: the capture
//  takes a listed window's children with it. `RoomSeenFollow` keeps them on it. They never take the keyboard, and
//  only the controls' own rectangle takes clicks.
//

import AppKit
import SwiftUI

@MainActor final class RoomSeenOverlay {
    private final class Sheet: RoomsMadePanel {
        override var canBecomeKey: Bool { false }
        override var canBecomeMain: Bool { false }
    }

    private final class Host: NSHostingView<AnyView> {
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    }

    private var controls: (Sheet, Host)?
    private var edge: (Sheet, Host)?
    private let following = RoomSeenFollow()

    /// `frame` is in the window's content, from its top left.
    func show(over window: NSWindow, controls page: AnyView, at frame: CGRect) {
        let made = (place(edge, over: window, AnyView(RoomSeenEdge()), "rooms.seenEdge", clicks: false),
                    place(controls, over: window, page, "rooms.seenControls", clicks: true))
        (edge, controls) = made
        following.hold(window, sheets: [made.0.0, made.1.0]) { [made] whole in
            made.0.0.setFrame(whole, display: true)
            made.1.0.setFrame(CGRect(x: whole.minX + frame.minX, y: whole.maxY - frame.maxY,
                                     width: frame.width, height: frame.height), display: true)
        }
    }

    /// The window was brought to the front: its sheets go back over it.
    func follow() { following.follow() }

    func hide() {
        following.end()
        controls = nil
        edge = nil
    }

    private func place(_ made: (Sheet, Host)?, over window: NSWindow, _ page: AnyView,
                       _ identifier: String, clicks: Bool) -> (Sheet, Host) {
        let root = AnyView(page.ignoresSafeArea().roomsMenuHost().roomsBase())
        if let (sheet, host) = made {
            host.rootView = root
            return (sheet, host)
        }
        let sheet = RoomsWindows.make(Sheet.self, clicks ? .shownControls : .shownEdge, contentRect: window.frame,
                                      styleMask: [.borderless, .nonactivatingPanel])
        sheet.identifier = NSUserInterfaceItemIdentifier(identifier)
        sheet.hidesOnDeactivate = false
        sheet.tabbingMode = .disallowed
        sheet.isOpaque = false
        sheet.backgroundColor = .clear
        sheet.hasShadow = false
        sheet.level = window.level
        sheet.collectionBehavior = window.collectionBehavior
        sheet.appearance = NSAppearance(named: .aqua)
        let host = Host(rootView: root)
        host.sizingOptions = []
        sheet.contentView = host
        return (sheet, host)
    }
}
