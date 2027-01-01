//
//  RoomVisit.swift
//  Greenroom Rooms
//
//  One visit to a room: what is kept for it, from open to close. Whether there is a room at all is `RoomLife`’s to
//  say. Everything that belongs to one visit is in `RoomVisitState`, replaced whole at each open, so nothing is
//  carried into the next room. Foundation only and compiled into the
//  tests (RoomVisitTests): the engine is behind `RoomEngine`, and `LiveRoomStore` asks this and draws.
//

import Foundation

/// What a room brings with it. nil leaves the Mac's choice as it is.
struct RoomOpening: Equatable {
    var name: String
    var cameraUID: String?
    var micUID: String?
    var speakerUID: String? = nil
    /// "Only you may share your screen", as the room keeps it; nil was never chosen.
    var onlyYouShare: Bool? = nil
    var layoutID: String?
    /// The room opens with the camera off and none is opened: refused, missing or taken by another app.
    var withoutCamera = false
    /// The room\u{2019}s own extra microphones; nil leaves the Mac\u{2019}s list.
    var extraMicUIDs: [String]? = nil
    var countdown: Int? = nil
    var background: RoomBackground? = nil
    /// The saved room: after a crash, only it takes the codes again.
    var roomID = ""

    /// The microphone to set ("" is the Mac\u{2019}s own input), or nil to leave the Settings\u{2019} choice. One that is
    /// away is left out here and stays the room\u{2019}s.
    func micToUse(present: [String]) -> String? {
        micUID.flatMap { $0.isEmpty || present.contains($0) ? $0 : nil }
    }
}

/// What a room's life reads from the engine.
struct RoomEngineFacts: Equatable {
    var isOpen = false
    var isLive = false
    var isCall = false
    /// The session is up and nothing of it is still starting.
    var isSettled = false
    var isRecording = false
    var isStopping = false
    var takeBusy = false
    /// The rolling take's length.
    var seconds = 0
    /// The room just closed is still being saved, or a call is still being added.
    var lastRoomBusy = false

    var isUp: Bool { isLive && (isCall || isSettled) }
}

/// What a room's life asks of the engine (`CoordinatorController+RoomEngine.swift`).
/// What the room\u{2019}s own pictures need of the engine. With nothing said, no chooser opens and nothing is copied.
@MainActor protocol RoomPictureFiles: AnyObject {
    /// The app\u{2019}s own one picture, while there is one.
    var ownBackgroundFile: URL? { get }
    /// The folder rooms.json is in.
    var roomAppData: URL? { get }
    /// The Mac\u{2019}s file chooser; nothing comes back when it is put away.
    func chooseRoomPictureFile(_ done: @escaping @MainActor (URL) -> Void)
}

extension RoomPictureFiles {
    var ownBackgroundFile: URL? { nil }
    var roomAppData: URL? { nil }
    func chooseRoomPictureFile(_ done: @escaping @MainActor (URL) -> Void) {}
}

@MainActor protocol RoomEngine: RoomPictureFiles {
    var roomFacts: RoomEngineFacts { get }
    /// The app\u{2019}s own countdown and background, as they are while no room is open.
    var appCountdown: Int { get }
    var appBackground: RoomBackground { get }
    func openRoom(_ opening: RoomOpening) -> Bool
    /// A take still rolling is saved first.
    func closeRoom()
    /// The room has been closed: at once, nothing more of it is recorded, heard, seen or shared (`RoomLife`).
    func hushRoom()
    var isSavingRecording: Bool { get }
    func recordTake()
    func forgetTakeFailure()
    /// Why the room did not open, said once.
    func takeStartFailure() -> String?
    func retireLink(_ room: UUID)
}

/// One visit to one room.
struct RoomVisitState {
    /// The engine was asked to open and has not been let go of.
    var engineAsked = false
    var closeAsked = false
    /// Back in the header asked it: that row is the question.
    var closeFromBack = false
    /// Changes waiting for a Save: in the layout editor, and in "Describe changes" of this room.
    var unsavedLayout = false, unsavedBuilder = false
    /// One picture is on and the call\u{2019}s video is small (`RoomIslandDesk` says so).
    var blurry = false
    var unsaved: Bool { unsavedLayout || unsavedBuilder }
    var add: RoomAddPanel?
    var tab = RoomTab.people
    /// "Add a question", half typed: this opening's alone.
    var askDraft = RoomAskDraft()
    var cardOpen = false
    /// `RoomAudience.picking`.
    var pickingDisplay: String?
    /// The page of Room settings a press asked for, until the page takes it.
    var setupAsk: RoomSetupPart?
    /// Those told "Not now": they stay under Waiting, however they came.
    var door = RoomDoor()
    var lettingIn = RoomLettingIn()
    /// Turn away, mute, remove and the other presses that wait for an answer.
    var presses = RoomPressWaits()
    /// "Let people in automatically": who has been asked for, and who was put back in this meeting.
    var straightIn = RoomStraightIn()
    /// "Lock the room": this meeting\u{2019}s only, and the call\u{2019}s own word as last seen.
    var locked = false, callLockSeen = false
    /// "Say it runs on Greenroom": who has been told in this opening.
    var runsOn = RoomRunsOn()
    var trouble = RoomTrouble()
    var battery = RoomBattery()
    /// Why the last try to let guests in failed, in plain words.
    var guestsWhy: String?
    /// The warning before the call\u{2019}s time limit.
    var callWarning = RoomCallWarning()
    /// The call was started again and nobody is in it yet.
    var callAgain = false
    /// The call as this opening has seen it, and the meeting ID just copied.
    var callSeen = RoomCallSeen()
    var callIDCopied = false
    /// The chosen camera's name, kept for after it has gone.
    var cameraName = (id: "", name: "")
    /// A phone was asked for before the room could take it.
    var phone = RoomLater()
    /// A phone asked for where it would be the second camera.
    var phoneForSecond: RoomPhoneForSecond?
    /// Whose card is up.
    var person: String?
    /// Inviting someone to help.
    var helpers = RoomHelperState()
    /// Guests invited by email.
    var guestMail = RoomGuestMailState()
    /// The room\u{2019}s link (or a presenter\u{2019}s way in) was copied this visit.
    var linkHandedOut = false
    /// Copied, or sent by email.
    var sentALink: Bool {
        linkHandedOut || guestMail.copied != nil || guestMail.invites.contains { $0.state == .invited || $0.state == .mailApp }
    }
    var presenterMail = RoomGuestMailState(role: .presenter)
    /// Free up space: Recordings lists the largest first until it is left.
    var largestFirst = false
    var linkCopied = false
    /// Day 26: what this visit goes on with while it differs from what the room keeps.
    var linkHeld: RoomLinkHeld?
    /// The open room's guests. A room that gets them keeps its link.
    var guests = RoomGuests.none
    var peopleWaitedFor = 0
    var lateVideo = RoomPeopleRules.LateVideo()
    var usesCallVideo = false
    var recordingCardOpen = false
    /// The Reactions panel beside the picture, and the card of the host\u{2019}s six.
    var reactionsCardOpen = false
    var reactCardOpen = false
    /// The close question was answered before the window went.
    var closeAnswered = false
    /// The laptop whose screen is shared, and the one lost while it was.
    var sharedLaptop: String?
    /// Who that is (`HotSwitchRules.Presenter.who`), the presenters as last looked at, and words held while one may be back.
    var sharedWho = ""
    var presence = RoomPresenterPresence()
    var heldGone: (words: String, who: String, at: Date)?
    /// The other laptops of that name while it was on screen: none of them is the one that comes back.
    var sharedNamesakes: Set<Int> = []
    /// Laptops whose screens are arriving: which go up by themselves, and which are asked about.
    var laptopShows = RoomLaptopShows()
    /// The guest\u{2019}s screen put up in the room, until it is taken down.
    var shownGuest: RoomLaptopShows.Laptop?
    /// Day 13: which machine the audience screen is plugged into.
    var cable = RoomLaptopCable()
    var saidStillAsking = false
    /// `others`: the slots that were not it, when it was lost.
    var lostLaptop: (name: String, at: Date, others: Set<Int>)?
    var menuOpen = false
    var notice: RoomPictureNotice?
    var toast: RoomToast? {
        didSet { if let toast { toastsSaid += 1; lastToast = toast } }
    }
    private(set) var toastsSaid = 0
    private(set) var lastToast: RoomToast?
    var saved: (take: RoomSavedTake, file: URL)?
    var lastSeconds = 0
    /// The last recording\u{2019}s file plays nothing: it was not saved.
    var notSavedFile: URL?
    var notSaved: Bool { notSavedFile != nil }
    var wasRecording = false
    var deleting: (() -> Void)?
    var stoppingAndDeleting: (() -> Void)?
    /// The open room, deleted: taken off the list once it has closed.
    var deleteOnLeave: UUID?
    var startOverOnLeave: UUID?
    var keptNotes: [RoomFeedbackLine] = []
    var seenFeedback: Set<String> = []
    var hasRecorded = false
}

@MainActor final class RoomVisit {
    let engine: RoomEngine
    var library: RoomLibrary { didSet { libraryChanged?() } }
    /// Rooms on the web (`RoomCardBeside`): told of every change, and asked for by a press on Share.
    var libraryChanged: (() -> Void)?
    var shareRoom: ((UUID) -> Void)?
    var cards: AnyObject?
    let life: RoomLife
    var openID: UUID? { life.room }
    var state = RoomVisitState()
    /// Unsaved work of no visit: a room half set up, or the editor with no room open. It outlives visits and the window.
    var draft = false, draftLayout = false
    var layoutDiscarded = false
    /// The app\u{2019}s one, for Quit.
    private(set) static weak var live: RoomVisit?

    /// Something not saved that the window going, or Quit, would lose.
    var unsavedWork: Bool {
        draft || draftLayout || openID != nil && state.unsaved
    }

    func discardDrafts() {
        draft = false; draftLayout = false; layoutDiscarded = true
    }
    /// Counts the changes `RoomChanger` has saved, to any room: an Undo offered before the last one is out of date.
    var changes = 0
    /// What was saved as the room closed, said on Rooms.
    /// The room deleted last, until its note on the Rooms page is put away.
    var justDeleted: UUID?
    var listSaved: (take: RoomSavedTake, file: URL, words: String)?
    /// Outlives every visit: a file can land after its room has closed.
    private var owners = RoomRecordingOwners()
    /// Links copied from the list, which counts for the visit that follows.
    private var copiedBeforeOpen: Set<UUID> = []

    func handedOutLink(_ room: UUID?) {
        guard let room else { return }
        if room == openID { state.linkHandedOut = true } else { copiedBeforeOpen.insert(room) }
    }

    /// What is being waited for, timed for the log.
    let waits = RoomWaits()
    let stalls = RoomStallWatch(cpu: RoomStallWatch.threadSeconds)
    /// The service is asked early, so it is awake by the time it is needed (`RoomServiceWake`).
    var wakeService: () -> Void = {}

    init(engine: RoomEngine, library: RoomLibrary) {
        self.engine = engine
        self.library = library
        life = RoomLife(engine: engine)
        Self.live = self
    }

    /// False with a room already open, the last one still holding the engine, or none of that id.
    func open(_ id: SavedRoom.ID) -> Bool {
        guard library.room(id) != nil, life.open(id) else { return false }
        waits.begin(.open)
        wakeService()
        library.openRoom = id
        state = RoomVisitState()
        state.linkHandedOut = copiedBeforeOpen.remove(id) != nil
        listSaved = nil; justDeleted = nil
        engine.forgetTakeFailure()
        library.update(id) { $0.opened(at: Date()) }
        return true
    }

    /// Asks the engine for the picture. False while the room before this one is still being saved: ask again.
    func start(_ room: SavedRoom) -> Bool {
        guard !engine.roomFacts.lastRoomBusy, !engine.isSavingRecording else { return false }
        state.notice = nil
        life.comingUp()
        // A room from before, or a new one: it starts from what the app has now, and keeps it.
        var setup = room.setup ?? RoomSetup()
        if setup.countdown == nil || setup.background == nil {
            setup.countdown = setup.countdown ?? engine.appCountdown
            setup.background = setup.background ?? engine.appBackground
            library.update(room.id) { $0.setup = setup }
        }
        setup = settlePictures(room.id, setup)
        let opened = engine.openRoom(RoomOpening(name: room.name, cameraUID: room.withoutCamera ? nil : room.cameraUID,
                                                 micUID: room.micUID, speakerUID: room.speakerUID,
                                                 onlyYouShare: room.onlyYouShare,
                                                 layoutID: room.layoutID,
                                                 withoutCamera: room.withoutCamera,
                                                 extraMicUIDs: setup.extraMics,
                                                 countdown: setup.countdown, background: setup.background,
                                                 roomID: room.id.uuidString))
        if opened {
            state.engineAsked = true
        } else {
            state.notice = RoomPictureNotice(kind: .failed, title: "Greenroom is busy",
                                             text: "Finish what is running, then try again.", button: "Try again")
        }
        return true
    }

    /// A room on the app\u{2019}s own picture gets a copy of its own; a choice whose picture is gone falls back, said once.
    private func settlePictures(_ id: UUID, _ had: RoomSetup) -> RoomSetup {
        var setup = had
        let store = RoomPictureStore(appData: library.folder)
        store.reload(id)
        if setup.background?.kind == "image", setup.background?.picture.hasPrefix("custom") == true,
           let file = engine.ownBackgroundFile, case .success(let picture) = store.add(file, to: id) {
            setup.background = RoomBackground(kind: "image", picture: RoomPictureRules.key(picture))
        }
        if let words = RoomPictureRules.settle(&setup, store.pictures(of: id)) {
            state.toast = RoomToast(text: words, button: "OK")
        }
        if setup != had { library.update(id) { $0.setup = setup } }
        return setup
    }

    enum Step: Equatable { case carryOn, gone, start }

    /// The engine changed: the room did not open, has gone, or can now be started.
    func engineChanged(access: RoomAccessAsk, undetermined: Bool) -> Step {
        if state.engineAsked, let failure = engine.takeStartFailure() {
            state.engineAsked = false
            state.notice = RoomPictureNotice(kind: .failed, title: "The room didn\u{2019}t open", text: failure, button: "Try again")
        }
        let facts = engine.roomFacts
        // Closed here, or ended from somewhere else (the menu bar).
        // Or the meeting of a room that was up is being ended: that is said the moment it starts, not once it is done.
        if state.engineAsked && (!facts.isOpen || facts.isStopping && life.isUp) { return .gone }
        // Waiting for the room before this one to be saved.
        if RoomPeopleRules.opensNow(asked: state.engineAsked, failed: state.notice != nil, access: access,
                                    undetermined: undetermined, roomIsOpen: facts.isOpen,
                                    lastRoomBusy: facts.lastRoomBusy || engine.isSavingRecording) {
            return .start
        }
        return .carryOn
    }

    /// The rolling take's length.
    func settle() {
        let facts = engine.roomFacts
        if facts.isRecording {
            // A take that started by itself: what the last one said is over, or its "Saved" would stand for this one.
            if !state.wasRecording { state.saved = nil; state.notSavedFile = nil }
            state.lastSeconds = engine.roomFacts.seconds
            state.hasRecorded = true
            waits.end(.record)
        }
        state.wasRecording = facts.isRecording
    }

    /// The Record press. False while the room is not up.
    @discardableResult
    func record() -> Bool {
        guard openID != nil, engine.roomFacts.isUp else { return false }
        state.saved = nil; state.notSavedFile = nil
        engine.forgetTakeFailure()
        engine.recordTake()
        return true
    }

    /// The room has gone, however it went: its word for the list is kept, and `RoomLife` takes it from the screen.
    func leave(_ why: RoomClosingWhy = .asked) {
        guard let id = openID else { return }
        if let saved = state.saved, let room = library.room(id) { listSaved = Self.listLine(saved, room.name) }
        if let file = state.notSavedFile, let room = library.room(id) { listSaved = Self.unsavedLine(file, room.name) }
        library.openRoom = nil
        let (delete, startOver) = (state.deleteOnLeave, state.startOverOnLeave)
        state.deleteOnLeave = nil; state.startOverOnLeave = nil
        state.engineAsked = false; state.closeAsked = false; state.add = nil; state.cardOpen = false; state.menuOpen = false
        state.reactionsCardOpen = false; state.reactCardOpen = false
        state.guests = .none
        state.notice = nil; state.toast = nil; state.saved = nil; state.notSavedFile = nil
        // A question ("Remove Maya?") goes with its room, and so does what a press on it would have done.
        state.deleting = nil; state.stoppingAndDeleting = nil
        life.close(why)
        // Once the meeting is over: a link can't be shut, nor its meeting deleted, while the room is still in it.
        guard delete != nil || startOver != nil else { return }
        life.whenFinished { [weak self] in
            guard let self else { return }
            if let delete {
                self.engine.retireLink(delete)
                self.library.delete(delete)
                self.justDeleted = delete
            }
            if let startOver { self.library.startOver(startOver) }
        }
    }

    /// Something asked for in a room is still answered there: false once it has closed or another is open.
    func isStillOpen(_ room: UUID?) -> Bool { openID == room }

    /// A recording has started (or was saved): it goes in the room it was started in, never a later one.
    func keep(_ folder: URL) {
        let name = folder.lastPathComponent
        guard let id = owners.room(for: name, open: life.closingRoom ?? openID) else { return }
        library.update(id) { room in
            if !room.sessionIDs.contains(name) { room.sessionIDs.insert(name, at: 0) }
        }
    }

    /// Where a finished file is said: nowhere, on Rooms, in another room, or in its own.
    enum Took: Equatable { case nothing, onRooms, elsewhere, saved }

    /// `seconds` is what the file plays: one that failed early is kept in its room's folder and never called saved.
    func took(_ file: URL, seconds: Double = .infinity, now: Date = Date()) -> Took {
        let folder = file.deletingLastPathComponent()
        guard RoomTakeRules.plays(seconds) else {
            keep(folder)
            let owner = owners.room(for: folder.lastPathComponent, open: life.closingRoom ?? openID)
            if openID == nil {
                // Found after the room had closed: said on Rooms, where a saved one would be.
                guard let room = owner.flatMap({ library.room($0) }) else { return .nothing }
                listSaved = Self.unsavedLine(file, room.name)
                return .onRooms
            }
            if let owner, owner != openID {
                guard let other = library.room(owner) else { return .nothing }
                state.toast = RoomToast(text: "\(other.name): \(RoomShownRules.notSavedLine)", button: "OK")
                return .elsewhere
            }
            state.saved = nil; state.notSavedFile = file; state.cardOpen = false
            return .nothing
        }
        guard openID != nil else {
            // The file finished after the room had closed: said on Rooms.
            guard let id = owners.room(for: folder.lastPathComponent, open: life.closingRoom),
                  let room = library.room(id) else { return .nothing }
            keep(folder)
            listSaved = Self.listLine((RoomSavedTake(seconds: state.lastSeconds, line: room.name, id: file.path), file), room.name)
            return .onRooms
        }
        keep(folder)
        state.notSavedFile = nil
        if let id = owners.room(for: folder.lastPathComponent, open: openID), id != openID {
            guard let other = library.room(id) else { return .nothing }
            state.toast = RoomToast(text: RoomRecordingRules.savedElsewhere(other.name), button: "OK", passes: true)
            return .elsewhere
        }
        let name = openID.flatMap { library.room($0) }?.name ?? "Room"
        let when = RoomSessions.when(now, now: now, calendar: .current)
        // How long it plays, so two takes are told apart and a long one is seen to be whole.
        let long = seconds.isFinite ? ", " + RoomsClock.mmss(Int(seconds.rounded())) : ""
        state.saved = (RoomSavedTake(seconds: state.lastSeconds, line: "\(name), \(when.prefix(1).lowercased() + when.dropFirst())" + long,
                                     id: file.path), file)
        state.cardOpen = false
        return .saved
    }

    private static func unsavedLine(_ file: URL, _ room: String) -> (take: RoomSavedTake, file: URL, words: String) {
        (RoomSavedTake(seconds: 0, problem: .damaged, title: RoomShownRules.notSavedTitle, line: room, id: file.path,
                       failed: true), file, "\(room): \(RoomShownRules.notSavedLine)")
    }

    private static func listLine(_ saved: (take: RoomSavedTake, file: URL), _ room: String)
        -> (take: RoomSavedTake, file: URL, words: String) {
        (saved.take, saved.file, RoomPeopleRules.savedWords(room: room, seconds: saved.take.seconds))
    }
}
