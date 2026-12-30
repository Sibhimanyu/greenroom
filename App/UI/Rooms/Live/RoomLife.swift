//
//  RoomLife.swift
//  Greenroom Rooms
//
//  The one truth for whether a room is there: closed, opening, open or closing. Nothing else decides it, and only
//  this changes it. Every way out goes through `close`: in that one turn the room is gone from the screen (every
//  owner told, every window of the room put away, camera, microphone and share off). What takes time (the take's
//  file, the call, the services) goes on behind, followed from here, and no window waits for it.
//  Foundation only and compiled into the tests (RoomLifeTests): the engine is behind `RoomEngine`.
//

import Foundation

/// Holds a piece of the open room (a window, a timer, a list). Registered once with `RoomLife.own`, where it is
/// made; told the moment the room has gone.
@MainActor protocol RoomOwned: AnyObject { func roomGone() }

enum RoomClosingWhy: Equatable {
    /// A press: the room's Close, the bar's, a key, the window, an operator, Delete or Start over.
    case asked
    /// The engine let go, or began to, with nobody here asking: the meeting ended from somewhere else.
    case elsewhere
    /// The app is quitting: it finishes what is left itself, and nothing is brought back.
    case quit
}

@MainActor final class RoomLife {
    enum State: Equatable {
        case closed
        case opening(UUID)
        case open(UUID)
        case closing(UUID, RoomClosingWhy)
    }

    /// A room that has gone and is still being finished.
    private struct Behind {
        let room: UUID
        let why: RoomClosingWhy
        var since: Date
        let call: Bool
        /// The engine has had its first ask: nothing is asked of it before the press is on screen.
        var asked = false
    }

    private struct Owner { weak var value: RoomOwned? }

    private let engine: RoomEngine
    private var there: (room: UUID, up: Bool)?
    private var behind: Behind?
    private var owners: [Owner] = []
    private var after: [@MainActor () -> Void] = []
    private var ticking = false
    /// The visit's number: work started for a room keeps it, and `isStill` says whether that room is still there.
    private(set) var mark = 0
    /// What is still being done, once it has taken more than a moment; nil otherwise.
    private(set) var words: String?
    /// The room would not close: said with a way to try again.
    private(set) var stuck = false
    /// The room asked for while the last one still holds the engine.
    private(set) var next: UUID?

    /// The words changed, or what was behind is finished.
    var changed: () -> Void = {}
    /// Every window of the room out of sight (`RoomsWindows.roomGone`).
    var windowsGo: () -> Void = {}
    /// The engine is free: the room that was asked for meanwhile.
    var openNext: (UUID) -> Void = { _ in }
    /// The first ask of the engine. The app takes the next turn, so the press is on screen before the engine works.
    var first: (@escaping @MainActor () -> Void) -> Void = { $0() }
    var later: (TimeInterval, @escaping @MainActor () -> Void) -> Void = { delay, work in
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { MainActor.assumeIsolated(work) }
    }
    var now: () -> Date = Date.init

    /// Nothing is said before this long.
    static let moment: TimeInterval = 1
    /// With nothing being saved, a room still open after this long did not close.
    static let longest: TimeInterval = 20
    static let step: TimeInterval = 0.25

    init(engine: RoomEngine) { self.engine = engine }

    var state: State {
        if let there { return there.up ? .open(there.room) : .opening(there.room) }
        if let behind { return .closing(behind.room, behind.why) }
        return .closed
    }

    /// The room there is, opening or open. nil from the moment it is closed.
    var room: UUID? { there?.room }
    var isUp: Bool { there?.up == true }
    /// A room has gone, none has taken its place, and it is still being finished.
    var isClosing: Bool { there == nil && behind != nil }
    /// The room being finished, whether or not another is there by now: a take's folder that turns up is its.
    var closingRoom: UUID? { behind?.room }
    /// The engine still has the room that has gone: the next one can't be asked for yet.
    var holdsEngine: Bool { isClosing && (engine.roomFacts.isOpen || engine.roomFacts.lastRoomBusy) }
    func isStill(_ mark: Int) -> Bool { there != nil && mark == self.mark }

    func own(_ owner: RoomOwned) {
        owners.removeAll { $0.value == nil || $0.value === owner }
        owners.append(Owner(value: owner))
    }

    // MARK: In

    /// False with a room already there.
    func open(_ id: UUID) -> Bool {
        guard there == nil, !holdsEngine else { return false }
        mark += 1
        there = (id, false)
        next = nil
        return true
    }

    func cameUp() { there?.up = true }
    /// The picture is asked for again.
    func comingUp() { there?.up = false }

    /// Asked for while the last room still holds the engine: opened the moment it lets go.
    func openWhenFree(_ id: UUID) {
        next = id
        say()
        changed()
    }

    // MARK: Out

    /// The one way out. False with no room there.
    @discardableResult
    func close(_ why: RoomClosingWhy) -> Bool {
        guard let id = there?.room else { return false }
        let call = engine.roomFacts.isCall
        there = nil   // first: nothing asked from here on sees a room
        behind = Behind(room: id, why: why, since: now(), call: call)
        engine.hushRoom()
        if why != .quit { for owner in owners { owner.value?.roomGone() } }
        windowsGo()
        if why != .quit {
            first { [weak self] in
                self?.behind?.asked = true
                self?.follow()
            }
        }
        return true
    }

    /// Runs once nothing is behind: at once when nothing is.
    func whenFinished(_ work: @escaping @MainActor () -> Void) {
        if behind == nil { work() } else { after.append(work) }
    }

    func tryAgain() {
        guard behind != nil else { return }
        behind?.since = now()
        follow()
    }

    /// Where the closing stands: asks the engine again, and says what is left. From its own steps and the beat.
    func follow() {
        guard let going = behind, going.asked else { return }
        // With another room there, what is open is that room's: only the old take's file is waited for.
        if there == nil {
            let facts = engine.roomFacts
            if facts.isOpen && !facts.isStopping {
                engine.hushRoom()
                // Refused while a take is just starting: asked again on the next step.
                engine.closeRoom()
            }
        }
        let facts = engine.roomFacts
        if behind != nil, !engine.isSavingRecording, there != nil || !facts.isOpen && !facts.lastRoomBusy {
            return finish()
        }
        let had = (words, stuck)
        say()
        if had != (words, stuck) { changed() }
        guard !ticking else { return }
        ticking = true
        later(Self.step) { [weak self] in
            self?.ticking = false
            self?.follow()
        }
    }

    private func say() {
        guard let behind else { return (words, stuck) = (nil, false) }
        let facts = engine.roomFacts
        let saving = facts.isRecording || engine.isSavingRecording
        let age = now().timeIntervalSince(behind.since)
        stuck = !saving && age >= Self.longest && facts.isOpen && there == nil
        guard stuck || next != nil || age >= Self.moment else { return words = nil }
        if stuck { words = behind.call ? "The meeting didn\u{2019}t end." : "The room didn\u{2019}t close." }
        else if saving { words = "Saving the recording\u{2026}" }
        else { words = behind.call ? "Ending the meeting\u{2026}" : "Closing the room\u{2026}" }
    }

    private func finish() {
        behind = nil
        (words, stuck) = (nil, false)
        let waiting = after
        after = []
        for work in waiting { work() }
        if let id = next {
            next = nil
            openNext(id)
        }
        changed()
    }
}
