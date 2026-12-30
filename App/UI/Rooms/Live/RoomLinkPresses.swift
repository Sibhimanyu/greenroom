//
//  RoomLinkPresses.swift
//  Greenroom Rooms
//
//  A room's link, asked for from the list: copied, or made new. One at a time for each room. Outlives every visit.
//  Foundation only, so the tests drive it with a fake.
//

import Foundation

/// The link a visit keeps to, until the room is next opened: nobody is moved under their feet. Nil personal is the
/// room's own.
struct RoomLinkHeld: Equatable {
    var personal: RoomGuestLink?
    /// The personal link could not be used this time, so this visit goes by the room's own.
    var fellBack = false
}

extension RoomVisitState {
    /// The personal meeting link the open room goes by now, nil while it goes by its own.
    func personalInForce(_ room: SavedRoom) -> RoomGuestLink? { linkHeld.map(\.personal) ?? room.personalLink }
    func linkInForce(_ room: SavedRoom) -> RoomGuestLink? { personalInForce(room) ?? room.guestLink }
}

@MainActor protocol RoomLinkEngine: AnyObject {
    var roomOldLinkStaysWords: String { get }
    /// The room's meeting link, making the meeting if it has none.
    func guestLink(for id: UUID) async throws -> String
    /// The link people are given. Nil when there is only the meeting's.
    func oneLinkPage(for id: UUID) async -> String?
    func shutOneLink(_ id: UUID) async -> Bool
    /// False when the old meeting could not be deleted.
    func makeNewRoomLink(_ id: UUID) async throws -> Bool
    func roomLinkProblem(_ error: Error) -> String
}

@MainActor final class RoomLinkPresses {
    private let engine: RoomLinkEngine
    /// The library is a value: always read where it is kept.
    private let visit: RoomVisit
    private(set) var making: Set<UUID> = []
    /// The one being waited for.
    private(set) var task: Task<Void, Never>?

    var say: (String) -> Void = { _ in }
    var copy: (String) -> Void = { _ in }
    var redraw: () -> Void = {}
    /// The list's question is only asked on the list.
    var onList: () -> Bool = { true }
    /// "Make a new link?": true for yes.
    var confirmNew: () -> Bool = { false }
    var later: (@escaping () -> Void) -> Void = { work in DispatchQueue.main.async { work() } }

    init(engine: RoomLinkEngine, visit: RoomVisit) {
        self.engine = engine
        self.visit = visit
    }

    func copyLink(_ id: UUID) {
        guard !making.contains(id) else { return }
        // Its own link needs no call made first.
        if let own = visit.library.room(id)?.ownLink {
            copy(own)
            visit.handedOutLink(id)
            say("Room link copied.")
            return redraw()
        }
        making.insert(id)
        let had = visit.library.room(id).flatMap(inForce)?.joinURL
        if had == nil { say("Making the room link\u{2026}") }
        task = Task { @MainActor [weak self] in
            guard let self else { return }
            defer { self.making.remove(id) }
            do {
                let call = try await self.engine.guestLink(for: id)
                let link = await self.engine.oneLinkPage(for: id) ?? call   // the same link as in the room
                self.copy(link)
                self.visit.handedOutLink(id)
                self.say(had != nil && had != link ? "New room link copied. The earlier one is no longer this room\u{2019}s."
                         : "Room link copied.")
            } catch {
                self.say(self.engine.roomLinkProblem(error))
            }
            self.redraw()
        }
    }

    func askForNew(_ id: UUID) {
        // A turn later, so the menu has gone before the question is up.
        later { [weak self] in
            // With the personal link on, the room's own is not the one in people's hands, and that one is never ours.
            guard let self, self.onList(), !self.making.contains(id),
                  self.visit.library.room(id)?.personalLink == nil else { return }
            guard self.confirmNew(), self.onList() else { return }
            self.makeNew(id)
        }
    }

    func wire(_ a: inout RoomActions) {
        a.copyGuestLink = { [weak self] in self?.copyLink($0) }
        a.makeNewGuestLink = { [weak self] in self?.askForNew($0) }
    }

    private func inForce(_ room: SavedRoom) -> RoomGuestLink? {
        visit.openID == room.id ? visit.state.linkInForce(room) : room.linkGiven
    }

    private func makeNew(_ id: UUID) {
        making.insert(id)
        say("Making the room link\u{2026}")
        task = Task { @MainActor [weak self] in
            guard let self else { return }
            defer { self.making.remove(id) }
            do {
                // The old one first, whether or not a new call can be made.
                guard await self.engine.shutOneLink(id) else {
                    self.say("The old link could not be shut, so nothing was changed. Check your connection and try again.")
                    return
                }
                let gone = try await self.engine.makeNewRoomLink(id)
                let page = await self.engine.oneLinkPage(for: id)
                if let link = self.visit.library.room(id)?.ownLink ?? page ?? self.visit.library.room(id)?.guestLink?.joinURL {
                    self.copy(link)
                    self.visit.handedOutLink(id)
                }
                self.say(gone ? "New room link copied." : "New link copied. " + self.engine.roomOldLinkStaysWords)
            } catch {
                self.say(self.engine.roomLinkProblem(error))
            }
            self.redraw()
        }
    }
}
