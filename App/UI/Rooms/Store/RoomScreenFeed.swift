//
//  RoomScreenFeed.swift
//  Greenroom Rooms
//
//  The Mac's screens as `RoomScreens` takes them: which one the room is on, and which can be used. Foundation only.
//

import Foundation

/// One display of a mirror set, and the set\u{2019}s main display.
struct ScreenMirror: Equatable {
    var id: String
    var main: String
    var builtIn = false
}

enum RoomScreenFeed {
    /// Which screen the room is on: its window, else the bar it folded into, else where it was last if that screen
    /// is still there, else the laptop's own, else the first. Never a guess that lands on the projector.
    /// The room or the bar dragged onto a screen in use does not make it the room's, while another is free.
    static func roomScreen(window: String?, bar: String?, last: String?, builtIn: String?, present: [String],
                           used: [String] = []) -> String {
        let another = present.contains { !used.contains($0) }
        // Every one of several in use (the lid shut): each keeps its picture, and the window goes in front of it.
        if !another && present.count > 1 { return "" }
        func free(_ id: String?) -> String? { id.flatMap { another && used.contains($0) ? nil : $0 } }
        if let shown = free(window) ?? free(bar) { return shown }
        if let last = free(last), present.contains(last) { return last }
        return free(builtIn) ?? present.first { free($0) != nil } ?? ""
    }

    /// "Unplugged" is said only when the display the picture was on is gone.
    static func unplugged(was: String?, on: String?, present: [String], mirrored: Bool) -> Bool {
        guard let was, on == nil, !mirrored else { return false }
        return !present.contains(was)
    }

    /// The audience screen went because the laptop\u{2019}s lid was shut and its display is the one screen left.
    static func lidShut(was: String?, on: String?, present: [String], builtIn: String?, hadLaptop: Bool) -> Bool {
        guard let was, on == nil, hadLaptop, builtIn == nil else { return false }
        return present == [was]
    }

    /// The mirrored displays that are a screen like any other (a set with neither the laptop\u{2019}s own nor the
    /// room\u{2019}s screen in it), and those of them not to be listed: each such set is its main display, once.
    static func freeMirrors(_ mirrors: [ScreenMirror], roomScreen: String) -> (free: Set<String>, unlisted: Set<String>) {
        let held = Set(mirrors.filter { $0.builtIn || $0.id == roomScreen }.map(\.main))
        let free = mirrors.filter { !held.contains($0.main) }
        return (Set(free.map(\.id)), Set(free.filter { $0.id != $0.main }.map(\.id)))
    }

    /// The world from the screens as the Mac lists them. Mirrored screens are left out, and only they; the
    /// laptop's own screen is never one to put anything on.
    static func world(_ screens: [ScreenSeen], roomScreen: String, builtIn: String?, mirrored: Set<String>) -> ScreenWorld {
        let usable = screens.filter { $0.id == roomScreen || ($0.id != builtIn && !mirrored.contains($0.id)) }
        let none = !usable.contains { $0.id != roomScreen }
        return ScreenWorld(screens: usable, roomScreen: roomScreen, mirrored: !mirrored.isEmpty && none,
                           someMirrored: !mirrored.isEmpty && !none)
    }

    /// Which pages draw the question card themselves: all but the folded bar, which has its own.
    static func pageAsks(_ page: String) -> Bool { page != "folded" }

    /// Whether the audience screen's window is where it was chosen to be. A window that will not go full screen
    /// on the right display is left after a few goes, not reopened for ever.
    static func misplaced(wanted: String, open: Bool, on: String?, fullScreen: Bool, goes: Int) -> Bool {
        guard open, on == wanted else { return true }
        return !fullScreen && goes < 3
    }

    /// The wake notice can be missed: screens that are lit mean the Mac is awake.
    static func missedWake(asleep: Bool, mainDisplayAsleep: Bool) -> Bool { asleep && !mainDisplayAsleep }
}
