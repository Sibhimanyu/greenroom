//
//  RoomsPressPanel.swift
//  Greenroom Rooms
//
//  A floating panel over other apps (the bar, the menu bar card). A press on its buttons never takes the keyboard:
//  someone presenting presses Mute and the arrow keys still move their slides. It takes it only while something
//  you move in with keys or type in is open (a menu), and closing that gives it back to the app that had it.
//

import AppKit

class RoomsPressPanel: RoomsMadePanel {
    /// What is open now that needs the keyboard.
    private var needs: Set<String> = []

    override var canBecomeKey: Bool { !needs.isEmpty }
    override var canBecomeMain: Bool { false }

    /// Say when something that needs keys opens (`on`) and closes. Nothing else takes the keyboard.
    func needsKeys(_ why: String, _ on: Bool) {
        if on {
            needs.insert(why)
            if canBecomeKey, !isKeyWindow { makeKey() }
        } else if needs.remove(why) != nil, needs.isEmpty, isKeyWindow, isVisible {
            // Ordered out and back, the keyboard returns to where it was.
            orderOut(nil)
            orderFrontRegardless()
        }
    }

    override func orderOut(_ sender: Any?) {
        needs = []
        super.orderOut(sender)
    }
}
