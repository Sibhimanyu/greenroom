//
//  RoomsDialogs.swift
//  Greenroom Rooms
//
//  `NSAlert.runRoomsModal()`: the same question, answered the same way and just as blocking (a quit still
//  waits), drawn as the rooms dialog over a dimmed window while the rooms interface is on. With it off this is
//  `runModal()`.
//

import AppKit
import SwiftUI

extension NSButton {
    private static var kindKey: UInt8 = 0

    /// What this button does, for the rooms dialog that draws the alert: its colour, place and keys. macOS\u{2019}s own
    /// alert never reads it.
    var roomsKind: RoomPressKind? {
        get { (objc_getAssociatedObject(self, &Self.kindKey) as? String).flatMap(RoomPressKind.init) }
        set { objc_setAssociatedObject(self, &Self.kindKey, newValue?.rawValue, .OBJC_ASSOCIATION_COPY_NONATOMIC) }
    }
}

extension RoomPrompt {
    /// The question in the rooms dialog, waiting for its answer: a place in `presses`.
    @MainActor func run() -> Int { RoomsDialogs.run(self) }
}

extension NSAlert {
    @MainActor func runRoomsModal() -> NSApplication.ModalResponse {
        guard RoomsSurface.isOn else { return runModal() }
        return RoomsDialogs.run(self)
    }
}

@MainActor private enum RoomsDialogs {
    private final class Panel: RoomsMadePanel {
        override var canBecomeKey: Bool { true }
    }

    private struct Holder: View {
        let prompt: RoomPrompt
        let field: NSTextField?
        let keys: [String]?
        @State var words: String
        let pick: (Int) -> Void

        var body: some View {
            RoomsDialogCard(prompt,
                            field: field.map { field in
                                Binding(get: { words }, set: { words = $0; field.stringValue = $0 })
                            },
                            fieldName: field?.placeholderString, keys: keys, pick: pick)
                .padding(40)
                .shadow(color: Brand.shadow, radius: 24, y: 14)
                .roomsMenuHost()
                .roomsBase()
        }
    }

    static func run(_ alert: NSAlert) -> NSApplication.ModalResponse {
        let titles = alert.buttons.isEmpty ? ["OK"] : alert.buttons.map(\.title)
        // A lone OK that was never added still answers Return.
        let keys = alert.buttons.isEmpty ? ["\r"] : alert.buttons.map(\.keyEquivalent)
        let kinds = RoomPrompt.kinds(alert.buttons.isEmpty ? [nil] : alert.buttons.map(\.roomsKind))
        let prompt = RoomPrompt(title: alert.messageText, text: alert.informativeText,
                                presses: zip(titles, kinds).map { RoomPress($0, $1) })
        let index = show(prompt, field: alert.accessoryView as? NSTextField, keys: keys)
        return NSApplication.ModalResponse(rawValue: NSApplication.ModalResponse.alertFirstButtonReturn.rawValue + index)
    }

    static func run(_ prompt: RoomPrompt) -> Int { show(prompt, field: nil, keys: nil) }

    private static func show(_ prompt: RoomPrompt, field: NSTextField?, keys: [String]?) -> Int {
        NSApp.activate(ignoringOtherApps: true)
        let host = NSHostingView(rootView: Holder(
            prompt: prompt, field: field, keys: keys, words: field?.stringValue ?? "") { index in
                NSApp.stopModal(withCode: NSApplication.ModalResponse(rawValue: index))
            })
        let size = host.fittingSize
        let panel = RoomsWindows.make(Panel.self, .dialog, contentRect: NSRect(origin: .zero, size: size),
                                      styleMask: .borderless)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.appearance = NSAppearance(named: .aqua)
        panel.title = prompt.title
        panel.identifier = NSUserInterfaceItemIdentifier("rooms.dialog")
        panel.contentView = host

        // The page behind is dimmed, when the app's window is there to dim.
        let room = RoomsWindows.mains.first { $0.isVisible }
        var dim: NSWindow?
        if let room {
            let shade = RoomsWindows.window(.dialogShade, contentRect: room.frame, styleMask: .borderless)
            shade.identifier = NSUserInterfaceItemIdentifier("rooms.dialogShade")
            shade.isOpaque = false
            shade.hasShadow = false
            shade.backgroundColor = NSColor.black.withAlphaComponent(0.28)
            shade.contentView?.wantsLayer = true
            shade.contentView?.layer?.cornerRadius = 12
            room.addChildWindow(shade, ordered: .above)
            dim = shade
            panel.setFrameOrigin(NSPoint(x: room.frame.midX - size.width / 2, y: room.frame.midY - size.height / 2))
        } else {
            panel.center()
        }
        defer {
            dim.map { room?.removeChildWindow($0); $0.orderOut(nil) }
            panel.orderOut(nil)
        }
        panel.makeKeyAndOrderFront(nil)
        let answer = NSApp.runModal(for: panel)
        // Its room went while it waited (`RoomsWindows.roomGone`): no button was pressed, and none is assumed.
        return answer == .abort ? -1 : answer.rawValue
    }
}

/// The one question before an edit that can't be read is set aside (`RoomOldEdit.startAgain`).
@MainActor enum RoomsStartAgain {
    static func ask() -> Bool { RoomAskFirst.startAgain.run() == 0 }
}
