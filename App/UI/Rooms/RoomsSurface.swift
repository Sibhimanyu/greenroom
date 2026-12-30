//
//  RoomsSurface.swift
//  Greenroom Rooms
//
//  The hidden switch between the new rooms interface and the old one (plans/rooms/PLAN.md, "One window, one
//  hidden switch"). A development build's only: a Release build is always rooms. Read once at launch, so changing it needs a relaunch and the two never share a running
//  session. Old views never ask about it: only the window's root and the places that open a floating window.
//  Foundation only, so the tests compile it.
//
import Foundation

enum RoomsSurface {
    static let key = "rooms.newInterface"

    /// Always on in Release. In Debug what was set wins, and with nothing set it is on.
    static func decide(stored: Bool?, debug: Bool) -> Bool { debug ? stored ?? true : true }

    #if DEBUG
    static let isDebugBuild = true
    #else
    static let isDebugBuild = false
    #endif

    static let isOn: Bool = {
        let defaults = UserDefaults.standard
        // `bool(forKey:)` also reads a launch argument's "YES"; `object` only says whether anything is set.
        let stored: Bool? = defaults.object(forKey: key) == nil ? nil : defaults.bool(forKey: key)
        return decide(stored: stored, debug: isDebugBuild)
    }()
}
