//
//  RoomSlideShow.swift
//  Greenroom Rooms
//
//  One shared window and a slide show that opens in another. The share never moves by itself: the room offers the new
//  window once, and after "Show it" goes back to the first when the show ends. Pure; the live side feeds it window lists.
//

import CoreGraphics
import Foundation

enum RoomSlideShowWords {
    static let opened = "The slide show opened in another window."
    static let show = "Show it"
    static let keep = "Not now"
}

struct RoomSlideShow: Equatable {
    /// The window lists of one look: what is on screen front to back, and every window that exists.
    struct Look {
        var onScreen: [SlideShowFollow.Window]
        var all: [SlideShowFollow.Window]
        var displays: [CGRect] = []
        var insets: [CGRect: CGFloat] = [:]
    }

    /// Looks a show's window must be off screen, with the first one showing, before the share goes back (3 seconds).
    static let awayLooks = 6
    /// A window this new when the shared one goes may be its replacement.
    static let newLooks = 6

    /// The window being offered, nil for no question.
    private(set) var offer: CGWindowID?
    private var shared: CGWindowID = 0
    private var pid: pid_t = 0
    private var born: [CGWindowID: Int] = [:]
    private var looks = 0
    private var asked: Set<CGWindowID> = []
    private var pending: CGWindowID?
    private var away = 0

    /// One look while `shared` is in the picture (0: none). `first` is the window to go back to while a show is shown.
    /// True: go back to it now.
    mutating func look(shared now: CGWindowID, first: CGWindowID?, _ look: Look) -> Bool {
        looks += 1
        if let offer, !look.all.contains(where: { $0.id == offer }) { self.offer = nil }
        guard now != 0 else { return false }
        if now != shared {
            shared = now
            offer = nil; pending = nil; away = 0
        }
        if let owner = look.all.first(where: { $0.id == now })?.pid, owner != pid {
            pid = owner
            born = Dictionary(look.all.filter { $0.pid == owner }.map { ($0.id, -Self.newLooks - 1) }, uniquingKeysWith: { a, _ in a })
        }
        for window in look.all where window.pid == pid && born[window.id] == nil { born[window.id] = looks }
        let exists = look.all.contains { $0.id == now }
        if let first {
            let back = look.all.contains { $0.id == first }
            guard exists else { return back }
            let onScreen = { (id: CGWindowID) in look.onScreen.contains { $0.id == id } }
            away = !onScreen(now) && onScreen(first) ? away + 1 : 0
            guard away >= Self.awayLooks, back else { return false }
            asked.remove(now)   // it may come back, and is then offered again
            away = 0
            return true
        }
        guard offer == nil, exists else { return false }
        let known = Set(born.filter { $0.value + 1 < looks }.keys)
        let found = SlideShowFollow.slideShowWindow(onScreenFrontToBack: look.onScreen, original: now, pid: pid,
                                                    displayFrames: look.displays, notchInsets: look.insets, knownWindowIDs: known)
        guard let found, !asked.contains(found) else { pending = nil; return false }
        // Seen twice before it is asked about, so a window that flashes by is not.
        if pending == found { ask(found) } else { pending = found }
        return false
    }

    /// The shared window went away. A new window of the same app is offered; true when one is.
    mutating func closed(_ look: Look) -> Bool {
        let gone = shared
        shared = 0
        offer = nil; pending = nil
        guard gone != 0, pid != 0 else { return false }
        looks += 1
        let new = look.all.filter { window in
            window.id != gone && window.pid == pid && window.layer == 0 && !asked.contains(window.id)
                && window.frame.width >= 200 && window.frame.height >= 150
                && looks - (born[window.id] ?? looks) <= Self.newLooks
        }
        let order = look.onScreen.map(\.id)
        let full = new.first { SlideShowFollow.isFullScreen(frame: $0.frame, displayFrames: look.displays,
                                                            notchInsets: look.insets, allowNotchGap: true) }
        guard let found = full ?? new.min(by: { (order.firstIndex(of: $0.id) ?? .max) < (order.firstIndex(of: $1.id) ?? .max) })
        else { return false }
        ask(found.id)
        return true
    }

    private mutating func ask(_ window: CGWindowID) {
        offer = window
        asked.insert(window)
        pending = nil
    }

    /// "Show it": the window to switch to.
    mutating func accept() -> CGWindowID? {
        defer { offer = nil }
        return offer
    }

    /// "Not now". This show is not asked about again.
    mutating func keep() { offer = nil }
}
