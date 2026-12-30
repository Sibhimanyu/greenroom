//
//  RoomShareSeen.swift
//  Greenroom Rooms
//
//  Which popped-out windows you have shown to everyone. The room keeps your answer for each kind of window: hidden and
//  shown again, or in the next share or meeting, it goes back to it. Never answered is "Only you". The rules are `RoomSeenRules`; the Mac's side (the capture's list) is behind
//  `RoomSeenScreen`. Foundation only, so the tests drive it.
//

import Foundation

@MainActor protocol RoomSeenScreen: AnyObject {
    var now: TimeInterval { get }
    /// What the running captures have confirmed is in the picture, and what is or may be.
    var lets: Set<Int> { get }
    var mayLet: Set<Int> { get }
    /// On and off the list of our windows the display capture is asked to leave in.
    func letIn(_ window: Int)
    func leaveOut(_ window: Int)
    /// The capture builds its filter again at its next look.
    func askAgain()
    func after(_ seconds: TimeInterval, _ body: @escaping @MainActor () -> Void)
}

@MainActor final class RoomShareSeen {
    private struct Window {
        var told: RoomSeenLook?
        let tell: (RoomSeenLook) -> Void
        /// Taken off and still held: when it is said to be still showing.
        var patience: TimeInterval?
        /// Just gone from the capture: solid until then.
        var settling: TimeInterval?
        /// Which press put it on: an older one's wait does nothing.
        var turn = 0
        /// Which of the windows it is, by name; nil keeps no answer.
        var name: String? = nil
        /// Kept as shown to everyone, and not put back there yet in this share.
        var due = false
    }

    private let screen: RoomSeenScreen
    private(set) var share = RoomSeenShare()
    private var windows: [Int: Window] = [:]
    /// Shown to everyone by a press.
    private(set) var chosen: Set<Int> = []
    /// The answers of the open room: the windows everyone sees.
    private(set) var kept: Set<String> = []
    private var room: UUID?
    private var keep: (Set<String>) -> Void = { _ in }

    init(screen: RoomSeenScreen) { self.screen = screen }

    func look(_ number: Int) -> RoomSeenLook {
        let window = windows[number]
        let late = window?.patience.map { screen.now >= $0 } ?? false
        return RoomSeenRules.look(share, RoomSeenRules.Facts(
            offers: window != nil, chosen: chosen.contains(number), lets: screen.lets.contains(number),
            held: screen.mayLet.contains(number) || window?.settling != nil, late: late))
    }

    /// A window with a pill came up. `tell` is how it hears how it is drawn, now and at each change.
    func opened(_ number: Int, name: String? = nil, tell: @escaping (RoomSeenLook) -> Void) {
        forget(number)
        windows[number] = Window(tell: tell, name: name, due: name.map(kept.contains) ?? false)
        notify()
    }

    /// The open room and what it keeps; said at each beat, and taken only when it is another room.
    func follow(room id: UUID?, kept answers: [String], keep: @escaping (Set<String>) -> Void) {
        guard id != room else { return }
        (room, kept, self.keep) = (id, Set(answers), keep)
        remind()
        notify()
    }

    /// Off the share for now, such as for a private line: the answer that is kept stays.
    func setAside(_ number: Int) {
        windows[number]?.due = false
        guard chosen.contains(number) else { return }
        hide(number)
        notify()
    }

    private func remind() {
        for number in windows.keys where !chosen.contains(number) {
            let due = windows[number]?.name.map(kept.contains) ?? false
            windows[number]?.due = due
        }
    }

    private func answer(_ number: Int, everyone: Bool) {
        guard let name = windows[number]?.name, kept.contains(name) != everyone else { return }
        if everyone { kept.insert(name) } else { kept.remove(name) }
        keep(kept)
    }

    /// Closed or put back: off the list, and gone from the screen, so nothing to wait for.
    func closed(_ number: Int) {
        forget(number)
        windows[number] = nil
    }

    func press(_ number: Int) {
        guard let window = windows[number] else { return }
        windows[number]?.due = false
        if chosen.contains(number) {
            answer(number, everyone: false)
            hide(number)
            notify()
        } else if let patience = window.patience {
            // While it says "Hiding\u{2026}" a second click does nothing; "Still showing" tries again.
            guard screen.now >= patience else { return }
            windows[number]?.patience = nil
            screen.leaveOut(number)
            screen.askAgain()
            notify()
        } else if window.settling == nil, share.offered {
            answer(number, everyone: true)
            show(number)
            notify()
        }
    }

    /// Whoever calls tells the windows next: a window draws without its controls before the capture may take it.
    private func show(_ number: Int) {
        guard let window = windows[number] else { return }
        chosen.insert(number)
        windows[number]?.due = false
        windows[number]?.turn += 1
        let turn = window.turn + 1
        screen.after(RoomSeenRules.before) { [weak self] in
            guard let self, self.chosen.contains(number), self.windows[number]?.turn == turn else { return }
            self.screen.letIn(number)
        }
    }

    func follow(_ new: RoomSeenShare) {
        guard new != share else { return }
        let another = new.display != share.display
        share = new
        // Off the list; each stays solid for as long as the capture still has it.
        // Another display is a new share.
        if !new.offered || another {
            chosen.forEach(hide)
            remind()
        }
        notify()
    }

    /// What the captures have changed.
    func captureChanged() { notify() }

    private func forget(_ number: Int) {
        if chosen.remove(number) != nil { screen.leaveOut(number) }
    }

    private func hide(_ number: Int) {
        chosen.remove(number)
        screen.leaveOut(number)
    }

    /// Starts and ends the waits of a window that is off the list, from what the capture holds now.
    private func wait(_ number: Int) {
        guard var window = windows[number] else { return }
        if screen.mayLet.contains(number) {
            window.settling = nil
            if chosen.contains(number) {
                window.patience = nil
            } else if window.patience == nil {
                window.patience = screen.now + RoomSeenRules.patience
                screen.after(RoomSeenRules.patience) { [weak self] in self?.notify() }
            }
        } else if window.patience != nil {
            window.patience = nil
            let until = screen.now + RoomSeenRules.settle
            window.settling = until
            screen.after(RoomSeenRules.settle) { [weak self] in
                guard let self, self.windows[number]?.settling == until else { return }
                self.windows[number]?.settling = nil
                self.notify()
            }
        }
        windows[number] = window
    }

    private func notify() {
        for number in windows.keys.sorted() {
            wait(number)
            // Gone from the last share before it is put in this one.
            if let window = windows[number], window.due, share.offered, !chosen.contains(number), window.patience == nil,
               window.settling == nil, !screen.mayLet.contains(number) { show(number) }
            let look = look(number)
            guard let window = windows[number], window.told != look else { continue }
            windows[number]?.told = look
            window.tell(look)
        }
    }
}
