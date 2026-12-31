//
//  RoomLeftovers.swift
//  Greenroom Rooms
//
//  Keeps `RoomLeftoverRules.Leftover` while a room is open, and acts on the rules. Storage, the close call and the clock
//  are passed in (`RoomLeftovers+Live` wires them), so a test runs it with no Keychain and no network.
//
import Foundation

@MainActor
final class RoomLeftovers {
    typealias Leftover = RoomLeftoverRules.Leftover

    private(set) var held: Leftover?
    /// The open room, nil with none.
    private(set) var room: String?
    /// The questions service holds the codes, so its own close ends them.
    private var inUse = false
    private var asked = (laptop: false, crew: false)
    private var beating: Task<Void, Never>?

    private let setSecret: (String?) -> Void
    private let setAlive: (Date?) -> Void
    private let close: (Leftover) -> Void
    private let now: () -> Date
    private let wait: (TimeInterval) async -> Void

    /// The last-alive time is kept apart from the secret: it is written every few seconds.
    init(secret: String?, setSecret: @escaping (String?) -> Void, alive: Date?, setAlive: @escaping (Date?) -> Void,
         close: @escaping (Leftover) -> Void, now: @escaping () -> Date = Date.init,
         wait: @escaping (TimeInterval) async -> Void = { try? await Task.sleep(nanoseconds: UInt64($0 * 1e9)) }) {
        self.setSecret = setSecret; self.setAlive = setAlive; self.close = close; self.now = now; self.wait = wait
        held = RoomLeftoverRules.decode(secret)
        if let alive, let was = held?.lastAlive { held?.lastAlive = max(was, alive) }
    }

    /// The app has opened. With a leftover and no room opened in time, it is closed when its window is up.
    @discardableResult
    func launched() -> Task<Void, Never>? {
        guard held != nil else { return nil }
        return Task { [weak self] in
            while let self, self.room == nil, let leftover = self.held {
                if RoomLeftoverRules.step(leftover, opening: nil, now: self.now()) == .closeOld { return self.closeOld() }
                await self.wait(RoomLeftoverRules.wait(leftover, now: self.now()))
            }
        }
    }

    /// A room has opened. True when it takes the leftover's codes again.
    @discardableResult
    func opening(_ id: String) -> Bool {
        room = id; inUse = false; asked = (false, false)
        switch RoomLeftoverRules.step(held, opening: id, now: now()) {
        case .reuse: return true
        case .closeOld: closeOld()
        case .nothing: break
        }
        return false
    }

    /// What the crashed room had asked for, to be asked for again.
    var toCarryOn: (laptop: Bool, crew: Bool) {
        guard let held, held.room == room else { return (false, false) }
        return (held.laptop, held.crew)
    }

    /// The codes the open room is to use instead of new ones.
    func take() -> Leftover? {
        guard let held, held.room == room else { return nil }
        inUse = true
        keepAlive()
        return held
    }

    /// The service gave the open room codes, or changed its team code.
    func made(code: String, hostKey: String, teamCode: String) {
        guard let room else { return }
        let had = toCarryOn
        held = Leftover(room: room, code: code, hostKey: hostKey, teamCode: teamCode, lastAlive: now(),
                        laptop: asked.laptop || had.laptop, crew: asked.crew || had.crew)
        inUse = true
        save()
        keepAlive()
    }

    func asked(laptop: Bool = false, crew: Bool = false) {
        asked = (asked.laptop || laptop, asked.crew || crew)
        guard var next = held, next.room == room else { return }
        next.laptop = next.laptop || laptop
        next.crew = next.crew || crew
        if next != held { held = next; save() }
    }

    /// The service no longer takes these codes.
    func refused(code: String) {
        guard let held, held.code == code,
              RoomLeftoverRules.step(held, opening: room, now: now(), answer: .refused) == .closeOld else { return }
        closeOld()
    }

    /// Closed the usual way (the close itself is the caller's, and is kept until the service has it).
    func ended(code: String) {
        if held?.code == code { forget() }
    }

    /// The room closed, or the app is quitting with it open. Codes taken from a crash and never used are closed here.
    func roomClosed() {
        guard let room else { return }
        if !inUse && held?.room == room { closeOld() }
        self.room = nil; inUse = false; asked = (false, false)
        beating?.cancel(); beating = nil
    }

    /// Still here with the room.
    func beat() {
        guard inUse, room != nil, held != nil else { return }
        held?.lastAlive = now()
        setAlive(held?.lastAlive)
    }

    private func keepAlive() {
        beat()
        guard beating == nil else { return }
        beating = Task { [weak self, wait] in
            while !Task.isCancelled {
                await wait(RoomLeftoverRules.beat)
                guard !Task.isCancelled, let self else { return }
                self.beat()
            }
        }
    }

    private func closeOld() {
        guard let old = held else { return }
        forget()
        close(old)
    }

    private func forget() {
        beating?.cancel(); beating = nil
        held = nil
        setSecret(nil); setAlive(nil)
    }

    private func save() {
        guard let held else { return }
        setSecret(RoomLeftoverRules.encode(held))
        setAlive(held.lastAlive)
    }
}
