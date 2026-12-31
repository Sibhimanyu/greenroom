//
//  RoomChanger.swift
//  Greenroom Rooms
//
//  The one thing that changes a room\u{2019}s setup: `preview` says what would happen, `make` does a list of changes as
//  one (one save, one engine update, one redraw) and `undo` takes the last list back. What each change does is
//  `RoomChangeRules`; what the engine is told is here. Foundation only, so the tests drive it with a fake.
//

import Foundation

@MainActor final class RoomChanger {
    /// Holds what the open room is told through, which the store sets after both are made.
    private unowned let presses: RoomSetupPresses
    private var engine: RoomSetupEngine { presses.engine }
    private var visit: RoomVisit { presses.visit }

    /// The last list made, for `undo`.
    private struct Made {
        var id: UUID
        var before: SavedRoom
        var after: SavedRoom
        var facts: RoomChangeFacts
        var swapped: Bool
        /// `RoomVisit.changes` as this was saved.
        var mark: Int
    }
    private var last: Made?

    init(_ presses: RoomSetupPresses) { self.presses = presses }

    /// What the rules need to know of the room now. `page`: what Room settings shows of it, for a chat, which may
    /// only choose what is there; without it the change is taken as a press on a screen is.
    func facts(_ id: UUID, for changes: [RoomChange] = [], page: RoomSetupPage? = nil) -> RoomChangeFacts {
        var facts = page.map(RoomChangeFacts.init(page:)) ?? RoomChangeFacts()
        let room = visit.library.room(id)
        facts.isOpen = id == visit.openID
        // Whichever page it comes from: what the open room uses is told at once.
        facts.onOpenRoom = facts.isOpen
        facts.engineOpen = engine.roomFacts.isOpen
        for case .secondCamera(let uid?) in changes { facts.cameraNames[uid] = engine.roomCameraName(uid) }
        facts.firstCamera = facts.isOpen ? engine.mainCameraUID : room?.cameraUID ?? engine.mainCameraUID
        facts.extraMics = engine.extraMicUIDs
        facts.appCountdown = engine.appCountdown
        facts.appBackground = engine.appBackground
        facts.ownPicture = engine.ownBackgroundPicture
        if page == nil { facts.pictures = RoomPictureStore(appData: visit.library.folder).pictures(of: id) }
        facts.personalLink = engine.roomPersonalLink
        facts.covers = RoomPictureStore.covers(appData: visit.library.folder).pictures(of: id).map(\.id)
        facts.linkWaits = facts.isOpen && (engine.roomLinkInUse || visit.state.guests.inFlight)
        facts.questionsLost = engine.roomQuestionsLostIfOff
        return facts
    }

    /// The result, with nothing done.
    func preview(_ changes: [RoomChange], in named: UUID? = nil, confirmed: Bool = false,
                 page: RoomSetupPage? = nil) -> RoomChangeResult? {
        guard let id = named ?? presses.roomID, let room = visit.library.room(id) else { return nil }
        return RoomChangeRules.apply(changes, to: room, facts(id, for: changes, page: page), confirmed: confirmed)
    }

    /// Nil: there is no room. What was done and refused otherwise; with nothing done, nothing is saved or told.
    @discardableResult
    func make(_ changes: [RoomChange], in named: UUID? = nil, confirmed: Bool = false,
              noScreen: Bool = false, page: RoomSetupPage? = nil) -> RoomChangeResult? {
        guard let id = named ?? presses.roomID, let before = visit.library.room(id) else { return nil }
        let changes = copyingOwnPicture(changes, into: id)
        var facts = facts(id, for: changes, page: page)
        facts.noScreen = noScreen
        var result = RoomChangeRules.apply(changes, to: before, facts, confirmed: confirmed)
        guard !result.done.isEmpty else { return result }

        tellFirst(result.effects, result.room, facts)
        // One person in the open room keeps the link they came by.
        if result.effects.contains(.linkHeld) { holdLink(before, next: result.room.personalLink) }
        // Measured against the room as it is once another copy\u{2019}s writing is taken in.
        var was = before, after = before
        let apply = { (room: inout SavedRoom) in
            was = room
            room = RoomChangeRules.apply(result.done, to: room, facts, confirmed: true).room
            after = room
        }
        if result.done.allSatisfy({ Self.setupOnly.contains($0.kind) }) {
            visit.library.keep(id) { setup in
                // These read nothing of the room but its setup, and the library is busy just now.
                var room = before
                room.setup = setup
                apply(&room)
                setup = room.setup ?? setup
            }
        } else {
            visit.library.update(id, apply)
        }
        visit.changes += 1
        result.mark = visit.changes
        last = Made(id: id, before: was, after: after, facts: facts, swapped: result.effects.contains(.swapScreens),
                    mark: visit.changes)
        tellAfter(result.effects, id, name: result.room.name, swapped: result.effects.contains(.swapScreens))
        return result
    }

    /// Whether `undo` of that list would still take it back: nothing has been changed since.
    func canUndo(_ mark: Int) -> Bool { last?.mark == mark && visit.changes == mark }

    /// Takes back the last list made; `mark`: only if it is that one. Nil: there is none, or something else has been
    /// changed since. Turning questions off with some waiting still wants a yes.
    @discardableResult
    func undo(_ mark: Int? = nil, confirmed: Bool = false) -> RoomChangeResult? {
        guard let made = last, canUndo(mark ?? made.mark), let current = visit.library.room(made.id) else { return nil }
        var facts = made.facts
        let now = self.facts(made.id)
        facts.isOpen = now.isOpen
        facts.engineOpen = now.engineOpen
        facts.linkWaits = now.linkWaits
        let room = RoomChangeRules.restore(made.before, made.after, on: current)
        if current.questionsOn, !room.questionsOn, facts.isOpen, !confirmed,
           let question = RoomAskFirst.questionsOff(lost: now.questionsLost) {
            return RoomChangeResult(room: current, refused: [RoomChangeRefusal(change: .questions(false),
                                    reason: RoomChangeRules.needsYes, question: question)])
        }
        last = nil
        let effects = RoomChangeRules.effects(from: current, to: room, facts)
        tellFirst(effects, room, facts)
        if effects.contains(.linkHeld) { holdLink(current, next: room.personalLink) }
        visit.library.update(made.id) { $0 = RoomChangeRules.restore(made.before, made.after, on: $0) }
        var told = effects
        if made.swapped, facts.isOpen { told.formUnion([.screens, .swapScreens]) }
        tellAfter(told, made.id, name: room.name, swapped: told.contains(.swapScreens))
        return RoomChangeResult(room: visit.library.room(made.id) ?? room, effects: told)
    }

    private static let setupOnly: Set<RoomChange.Kind> = [.countdown, .background, .picture, .secondCamera, .callCameras, .audiencePicture,
                                                          .audienceReactions, .recordingReactions, .shownReactions,
                                                          .onePicture, .pictureLayout]

    /// This Mac\u{2019}s own picture, chosen for a room, is copied into it. Failing that, the app\u{2019}s own is used as it is.
    private func copyingOwnPicture(_ changes: [RoomChange], into id: UUID) -> [RoomChange] {
        changes.map { change in
            guard change == .background("own"), engine.ownBackgroundPicture != nil, let file = engine.ownBackgroundFile,
                  case .success(let copy) = RoomPictureStore(appData: visit.library.folder).add(file, to: id)
            else { return change }
            return .background(RoomPictureRules.key(copy))
        }
    }

    /// In the open room a choice of a device or a look acts at once, before it is kept.
    private func tellFirst(_ effects: Set<RoomEffect>, _ room: SavedRoom, _ facts: RoomChangeFacts) {
        let setup = room.setup ?? RoomSetup()
        for effect in effects.sorted() {
            switch effect {
            case .camera:
                if let uid = room.cameraUID { engine.chooseRoomCamera(uid) } else { engine.useSettingsCamera() }
            case .microphone:
                if let uid = room.micUID { engine.chooseRoomMic(uid) } else { engine.useSettingsMic() }
            case .speaker:
                if let uid = room.speakerUID { engine.chooseRoomSpeaker(uid) } else { engine.useSettingsSpeaker() }
            case .alsoRecord: engine.chooseRoomExtraMics(setup.extraMics ?? facts.extraMics)
            case .countdown: engine.chooseRoomCountdown(setup.countdown ?? facts.appCountdown)
            case .background: engine.chooseRoomBackground(setup.background ?? facts.appBackground)
            default: break
            }
        }
    }

    private func holdLink(_ room: SavedRoom, next: RoomGuestLink?) {
        let waits = engine.roomLinkInUse || visit.state.guests.inFlight
        // Who is in the room keeps the link they came by; chosen back, nothing is held.
        let held = waits ? RoomLinkHeld(personal: visit.state.personalInForce(room)) : nil
        visit.state.linkHeld = held.flatMap { $0.personal?.meetingID == next?.meetingID ? nil : $0 }
    }

    private func tellAfter(_ effects: Set<RoomEffect>, _ id: UUID, name: String, swapped: Bool) {
        let setup = id == visit.openID ? visit.library.room(id)?.setup : nil
        for effect in effects.sorted() {
            switch effect {
            case .layouts: if let setup { engine.takeRoomLayouts(setup.ownLayouts) }
            case .screens: if let setup { presses.apply(setup, swapped) }
            // Only when what is kept of it changed: else "Record only them", picked for this visit, would go.
            case .recording: if let setup { presses.applyRecording(setup) }
            case .secondCamera:
                if let setup { engine.chooseRoomSecondCamera(setup.secondCamera, call: RoomCallCameras(kept: setup.callCameras)) }
            case .questions:
                presses.takeQuestions(visit.library.room(id)?.questionsOn == true)
            // Read again as it goes on: its waiting room may have changed since the page came up.
            case .personalLinkLookUp: engine.lookUpPersonalLink(for: id)
            case .sessionName: engine.nameRoomSession(name)
            default: break
            }
        }
        presses.publishList()
        presses.redraw()
    }

    // MARK: A press on the open room, or on the list

    /// One change from the bar, the room\u{2019}s own switches and menus, or the list. The press has told the engine what
    /// it has to, and has asked what it has to ask: this only keeps it, and redoes nothing on the screens.
    /// `extraMics`: the microphones ticked now, which that press starts from.
    static func press(_ change: RoomChange, in id: UUID, of visit: RoomVisit, extraMics: [String]? = nil) {
        var facts = RoomChangeFacts()
        facts.isOpen = id == visit.openID
        facts.extraMicsNow = extraMics
        var changed = false
        visit.library.update(id) { room in
            let next = RoomChangeRules.apply([change], to: room, facts, confirmed: true).room
            changed = next != room
            room = next
        }
        if changed { visit.changes += 1 }
    }

    // MARK: Kept with a room, and not a setting

    /// What goes with a removed picture: not a change that can be taken back.
    func forgetPicture(_ picture: String, from id: UUID, _ pictures: [RoomPictureItem]) {
        visit.changes += 1
        visit.library.keep(id) { RoomPictureRules.drop(picture, from: &$0, pictures) }
        if id == visit.openID, let setup = visit.library.room(id)?.setup { presses.apply(setup, false) }
    }

    /// The room\u{2019}s own link, as the service has it.
    func keepName(_ id: UUID, _ link: RoomSimpleLink?) {
        guard visit.library.room(id)?.simpleLink != link else { return }
        visit.library.update(id) { $0.simpleLink = link }
        presses.publishList()
        presses.redraw()
    }

    /// Which of the room\u{2019}s own layouts My display has.
    func keepMine(_ id: UUID, _ layout: String?) {
        guard visit.library.room(id)?.setup?.mineLayout != layout else { return }
        visit.library.keep(id) { $0.mineLayout = layout; $0.settleScreens() }
        presses.publishList()
        presses.redraw()
    }

    /// A closed room\u{2019}s display, from Room settings over the list.
    func keepDisplay(_ id: UUID, _ display: String, _ show: DisplayShow?) {
        visit.library.keep(id) { $0.set(display: display, show) }
        presses.publishList()
        presses.redraw()
    }

    /// A closed room\u{2019}s display, told which screen it is.
    func keepRole(_ id: UUID, _ display: String, _ role: RoomScreenRole) {
        visit.library.keep(id) { $0.give(display: display, role) }
        presses.publishList()
        presses.redraw()
    }

    /// Whether the Gallery window was up.
    func keepGallery(_ id: UUID, _ open: Bool) { visit.library.keep(id) { $0.gallery = open } }
    /// Which of your windows everyone sees.
    func keepSeen(_ id: UUID, _ names: Set<String>) { visit.library.keep(id) { $0.seen = names.sorted() } }
    /// The Faces window\u{2019}s place: nothing on a screen or in a take changes with it.
    func keepFaces(_ id: UUID, _ faces: RoomFacesKept) { visit.library.keep(id) { $0.faces = faces } }

    /// A phone that was asked for has connected: it is kept, and the beat tells the engine.
    static func keepPhone(_ uid: String, name: String?, for id: UUID, in visit: RoomVisit) {
        var facts = RoomChangeFacts()
        facts.cameraNames[uid] = name
        visit.changes += 1
        visit.library.update(id) { $0 = RoomChangeRules.apply([.secondCamera(uid)], to: $0, facts).room }
    }
}
