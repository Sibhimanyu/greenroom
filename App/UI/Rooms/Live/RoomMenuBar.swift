//
//  RoomMenuBar.swift
//  Greenroom Rooms
//
//  The Room menu as AppKit's own menu, worked out as it opens and again as a key is pressed, so that no row stays
//  greyed, or keeps a key, from an earlier moment. What it says is `RoomTopMenuRules`.
//
//  The bar is SwiftUI's, and at any change of its own commands it takes out what it did not put there. This menu's
//  item is AppKit's alone, so the bar is made one that will not let it go (`RoomKeepingBar`): nothing is watched and
//  nothing is put back. Measured 2026-12-29 (plans/rooms/reports/d29-B.md).
//

import AppKit

@MainActor final class RoomMenuBar: NSObject, NSMenuDelegate {
    let menu = NSMenu(title: "Room")
    private let rows: () -> [RoomMenuRow]
    private let press: (RoomKey) -> Void
    /// It is down on the screen. Moved to another item then, macOS loses hold of it and it never closes.
    private(set) var isOpen = false

    init(rows: @escaping () -> [RoomMenuRow], press: @escaping (RoomKey) -> Void) {
        self.rows = rows
        self.press = press
        super.init()
        menu.autoenablesItems = false
        menu.delegate = self
        // Filled from the start: a menu with no items is never asked for its keys.
        fill(menu, rows())
    }

    func menuWillOpen(_ menu: NSMenu) { isOpen = true }
    func menuDidClose(_ menu: NSMenu) { isOpen = false }

    /// Another app came forward.
    func close() {
        if isOpen { menu.cancelTrackingWithoutAnimation() }
    }

    func menuNeedsUpdate(_ menu: NSMenu) { fill(menu, rows()) }

    /// Every keystroke, before the menus hear it. macOS does not work a menu out again for a key it already holds,
    /// so this does: a row greyed a moment ago must not swallow the key. nil: the press went to a text field.
    func keyDown(_ event: NSEvent, typingIn field: NSTextView?) -> NSEvent? {
        let held = event.modifierFlags.intersection([.command, .shift, .option, .control])
        guard held.contains(.command) || held.contains(.control) else { return event }
        // Command-Right still moves to the end of the line in a field.
        if held == .command, event.keyCode == 124, let field {
            field.moveToRightEndOfLine(nil)
            return nil
        }
        if !isOpen { fill(menu, rows()) }
        return event
    }

    private func fill(_ menu: NSMenu, _ rows: [RoomMenuRow]) {
        menu.removeAllItems()
        for row in rows {
            guard !row.isLine else { menu.addItem(.separator()); continue }
            let item = self.item(row, row.shown)
            menu.addItem(item)
            if !row.rows.isEmpty {
                let inner = NSMenu(title: row.title)
                inner.autoenablesItems = false
                fill(inner, row.rows)
                item.submenu = inner
            }
            if let twin = row.twin {
                let unseen = self.item(row, twin)
                unseen.isHidden = true
                unseen.allowsKeyEquivalentWhenHidden = true
                menu.addItem(unseen)
            }
        }
    }

    private func item(_ row: RoomMenuRow, _ key: RoomMenuKey?) -> NSMenuItem {
        let item = NSMenuItem(title: row.title, action: row.key == nil ? nil : #selector(pressed), keyEquivalent: key?.character ?? "")
        var flags: NSEvent.ModifierFlags = []
        if let modifiers = key?.modifiers {
            if modifiers & KeyCombo.control != 0 { flags.insert(.control) }
            if modifiers & KeyCombo.option != 0 { flags.insert(.option) }
            if modifiers & KeyCombo.shift != 0 { flags.insert(.shift) }
            if modifiers & KeyCombo.command != 0 { flags.insert(.command) }
        }
        item.keyEquivalentModifierMask = flags
        item.target = self
        item.isEnabled = row.enabled
        item.representedObject = row.key?.rawValue
        return item
    }

    @objc private func pressed(_ item: NSMenuItem) {
        if let key = (item.representedObject as? String).flatMap(RoomKey.init(rawValue:)) { press(key) }
    }
}

/// The Room item in the menu bar: the one item `RoomKeepingBar` keeps.
final class RoomBarItem: NSMenuItem {}

/// The menu bar, unable to drop a `RoomBarItem`. It is the bar SwiftUI made, given this class in place, so it may
/// have no stored properties.
final class RoomKeepingBar: NSMenu {
    /// Puts `menu` in `bar` for good, before the Window menu.
    static func put(_ menu: NSMenu, in bar: NSMenu, before window: NSMenu?) {
        if type(of: bar) == NSMenu.self { object_setClass(bar, RoomKeepingBar.self) }
        let item = RoomBarItem(title: menu.title, action: nil, keyEquivalent: "")
        item.submenu = menu
        bar.insertItem(item, at: bar.items.firstIndex { window != nil && $0.submenu === window } ?? bar.items.count)
    }

    override func removeItem(_ item: NSMenuItem) {
        if !(item is RoomBarItem) { super.removeItem(item) }
    }

    override func removeItem(at index: Int) {
        if items.indices.contains(index), items[index] is RoomBarItem { return }
        super.removeItem(at: index)
    }

    override func removeAllItems() {
        for index in items.indices.reversed() where !(items[index] is RoomBarItem) { super.removeItem(at: index) }
    }

    override var items: [NSMenuItem] {
        get { super.items }
        set {
            // Out first, or setting the list would put an item in the menu that is still in it.
            let kept = super.items.filter { $0 is RoomBarItem }
            for item in kept { super.removeItem(at: index(of: item)) }
            super.items = newValue + kept.filter { !newValue.contains($0) }
        }
    }
}
