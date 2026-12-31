//
//  RoomListPresses.swift
//  Greenroom Rooms
//
//  The rooms themselves: opened, started, renamed, copied, deleted (asked first), brought back or deleted for good; your own room
//  started over.
//  Foundation only, so the tests drive it with a fake.
//

import Foundation

@MainActor protocol RoomListEngine: AnyObject {
    var roomFacts: RoomEngineFacts { get }
    var roomPeopleHere: RoomPeopleHere { get }
    var roomMeetingIsOpen: Bool { get }
    /// The open room's recordings folder takes the room's name.
    func nameRoomSession(_ name: String)
    func roomLinkIsOurs(_ link: RoomGuestLink) -> Bool
    func retireLink(_ room: UUID)
}

@MainActor final class RoomListPresses {
    private let engine: RoomListEngine
    private let visit: RoomVisit

    var open: (UUID) -> Void = { _ in }
    /// The open room's Close, which saves what is rolling first.
    var close: () -> Void = {}
    var redraw: () -> Void = {}
    var publishList: () -> Void = {}
    var turnToRoom: () -> Void = {}
    /// Every recording of a room, wherever it was saved.
    var files: (SavedRoom) -> [URL] = { _ in [] }
    /// Drives that are away and may hold some of this room's recordings.
    var away: (SavedRoom) -> [String] = {
        RoomsFolderRules.awayDrives(holding: $0.sessionIDs, in: AppIdentity.allRecordingsFolders)
    }
    var watched: ([URL]) -> RoomStillWatched = { _ in RoomStillWatched() }
    var stopSharing: ([URL], @escaping () -> Void) -> Void = { _, _ in }
    var ask: (RoomDeleteQuestion, @escaping () -> Void) -> Void = { _, _ in }
    var andStop: (@escaping () -> Void) -> Void = { _ in }

    init(engine: RoomListEngine, visit: RoomVisit) {
        self.engine = engine
        self.visit = visit
    }

    private func start(_ typed: String) {
        guard visit.openID == nil else { return }
        let name = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        let room = visit.library.add(name: name.isEmpty ? "New room" : name)
        open(room.id)
    }

    private func rename(_ id: UUID, _ name: String) {
        // The first take's folder takes the room's name.
        if visit.openID == id { engine.nameRoomSession(name) }
        RoomChanger.press(.name(name), in: id, of: visit)
        redraw()
        if visit.openID == nil { publishList() }
    }

    func duplicate(_ id: UUID) {
        visit.library.duplicate(id)
        publishList()
        if visit.openID != nil {
            turnToRoom()
            visit.state.toast = RoomToast(text: "A copy of this room is in Rooms.", button: "OK", passes: true)
        }
        redraw()
    }

    func askToStartOver(_ id: UUID) {
        guard let room = visit.library.room(id), room.isPersonal else { return }
        visit.state.menuOpen = false
        let inUse = visit.openID == id
        ask(RoomAskFirst.startOver(room.name, closes: inUse, records: inUse && engine.roomFacts.isRecording)) { [weak self] in
            guard let self else { return }
            if self.visit.openID == id {
                self.visit.state.startOverOnLeave = id
                self.close()
            } else {
                self.visit.library.startOver(id)
                self.publishList()
            }
        }
        redraw()
    }

    func askToDelete(_ id: UUID) {
        // Your own room is never deleted.
        guard let room = visit.library.room(id), !room.isPersonal else { return }
        let delete: () -> Void = { [weak self] in
            guard let self else { return }
            if self.visit.openID == id {
                self.visit.state.deleteOnLeave = id
                self.close()
            } else {
                self.engine.retireLink(id)
                self.visit.library.delete(id)
                self.visit.justDeleted = id
                self.publishList()
            }
        }
        visit.state.menuOpen = false
        let inUse = visit.openID == id
        let others = inUse ? engine.roomPeopleHere.names : []
        let files = files(room)
        var question = RoomAskFirst.deleteRoom(
            room.name,
            text: RoomLibrary.deleteWords(
                // The personal meeting link goes on working.
                linkStops: room.personalLink == nil && room.guestLink.map(engine.roomLinkIsOurs) == true,
                recordings: files.count,
                stops: inUse && engine.roomFacts.isRecording,
                ends: inUse && (engine.roomMeetingIsOpen || visit.state.guests.inFlight), disconnects: others))
        // It can be brought back, so the line that the setup goes is not said.
        if RoomPictureStore(appData: visit.library.folder).hasAny(id) {
            question.text += " " + RoomPictureRules.deleteLine
        }
        question.text += " You can bring it back for 30 days."
        let still = watched(files).deletingARoom(recordings: files.count)
        if let still {
            question.text += "\n\n" + still
            question.button = RoomStillWatched.keepSharingButton
            question.stopButton = RoomStillWatched.stopButton
        }
        let drives = away(room)
        if !drives.isEmpty { question.text += "\n\n" + RoomRecordingRules.awayDeleteLine(drives) }
        ask(question, delete)
        if still != nil {
            andStop { [weak self] in self?.stopSharing(files) { delete() } }
        }
        redraw()
    }

    // MARK: For good

    /// Asked first. What goes is what the question named: nothing deleted since.
    private func askToDeleteForGood(_ ids: [UUID], all: Bool) {
        guard let question = visit.library.forGoodQuestion(ids, all: all) else { return }
        ask(question) { [weak self] in
            guard let self else { return }
            self.visit.library.deleteForGood(ids)
            if let just = self.visit.justDeleted, ids.contains(just) { self.visit.justDeleted = nil }
            self.retireGone()
            self.publishList()
            self.redraw()
        }
        redraw()
    }

    /// Each room\u{2019}s own address at the service, shut for the rooms gone for good. One the service did not hear of
    /// is still kept, so it is asked again the next time.
    func retireGone() {
        for id in visit.library.goneIDs { engine.retireLink(id) }
    }

    // MARK: The presses

    func wire(_ a: inout RoomActions) {
        a.openRoom = { [weak self] in self?.open($0) }
        a.startRoom = { [weak self] in self?.start($0) }
        a.renameRoom = { [weak self] in self?.rename($0, $1) }
        a.duplicateRoom = { [weak self] in self?.duplicate($0) }
        a.deleteRoom = { [weak self] in self?.askToDelete($0) }
        a.startOverRoom = { [weak self] in self?.askToStartOver($0) }
        a.shareRoom = { [weak self] in self?.visit.shareRoom?($0) }
        a.restoreRoom = { [weak self] id in
            self?.visit.library.restore(id)
            if self?.visit.justDeleted == id { self?.visit.justDeleted = nil }
            self?.publishList()
        }
        a.deleteForGood = { [weak self] in self?.askToDeleteForGood([$0], all: false) }
        a.deleteAllForGood = { [weak self] in
            guard let self else { return }
            self.askToDeleteForGood(self.visit.library.offeredDeleted.map(\.room.id), all: true)
        }
        a.dismissDeleted = { [weak self] in
            self?.visit.justDeleted = nil
            self?.publishList()
        }
    }
}
