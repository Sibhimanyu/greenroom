//
//  RoomSetupPresses.swift
//  Greenroom Rooms
//
//  Room settings’ presses, on the open room or on one over the list: a change is kept with its room, and in the
//  open one is done now. Foundation only, so the tests drive it with a fake.
//

import Foundation

/// Asks the account for its personal meeting link: for Room settings, and as a room that uses it comes up.
@MainActor protocol RoomPersonalLooking: AnyObject {
    func lookUpPersonalLink(for id: UUID?)
}

extension RoomPersonalLooking {
    func lookUpPersonalLink(for id: UUID?) {}
}

@MainActor protocol RoomSetupEngine: RoomPersonalLooking, RoomPictureFiles, RoomPhoneEngine {
    var roomFacts: RoomEngineFacts { get }
    /// The open room\u{2019}s own layouts, at once, so one just saved can be picked; and the editor\u{2019}s draft.
    func takeRoomLayouts(_ layouts: [RoomOwnLayout])
    func setRoomLayoutDraft(_ draft: RoomOwnLayout?)
    func chooseRoomCamera(_ uid: String)
    func useSettingsCamera()
    func chooseRoomSecondCamera(_ uid: String?, call: RoomCallCameras)
    func chooseRoomMic(_ uid: String)
    func useSettingsMic()
    func chooseRoomSpeaker(_ uid: String)
    func useSettingsSpeaker()
    var extraMicUIDs: [String] { get }
    func chooseRoomExtraMics(_ uids: [String])
    var appCountdown: Int { get }
    var appBackground: RoomBackground { get }
    func chooseRoomCountdown(_ seconds: Int)
    /// The open room has a new name; its first take\u{2019}s folder takes it.
    func nameRoomSession(_ name: String)
    func chooseRoomBackground(_ background: RoomBackground)
    /// The name of this Mac\u{2019}s one picture of your own, nil while there is none.
    var ownBackgroundPicture: String? { get }
    /// The connected account\u{2019}s personal meeting link, nil with none or before it is read.
    var roomPersonalLink: RoomGuestLink? { get }
    /// Somebody is in the open room\u{2019}s call, or one is being made: its link does not change under them.
    var roomLinkInUse: Bool { get }
    /// Waiting questions that turning them off now would take away.
    var roomQuestionsLostIfOff: Int { get }
    /// Why questions cannot be had, nil when they can; and whether participants can join a room here.
    var roomQuestionsReason: String? { get }
    var roomGuestsCanWork: Bool { get }
}

extension RoomSetupEngine {
    func takeRoomLayouts(_ layouts: [RoomOwnLayout]) {}
    func setRoomLayoutDraft(_ draft: RoomOwnLayout?) {}
    func nameRoomSession(_ name: String) {}
    func chooseRoomSecondCamera(_ uid: String?, call: RoomCallCameras) {}
    var roomPersonalLink: RoomGuestLink? { nil }
    var roomQuestionsReason: String? { nil }
    var roomGuestsCanWork: Bool { true }
    var roomLinkInUse: Bool { roomFacts.isCall }
    var appLook: RoomAppLook {
        RoomAppLook(countdown: appCountdown, background: appBackground, hasOwnPicture: ownBackgroundPicture != nil,
                    appData: roomAppData)
    }
}

@MainActor final class RoomSetupPresses {
    let engine: RoomSetupEngine
    let visit: RoomVisit
    private let list: RoomListPresses

    /// The room whose settings are up over the list.
    var listSettingsID: UUID?
    /// One short line: on the island with a room open, else over the list.
    var say: (String) -> Void = { _ in }
    /// The page it was asked for at.
    private(set) var listSettingsPart = RoomSetupPart.main

    var page: () -> RoomsPage = { .rooms }
    var open: (UUID) -> Void = { _ in }
    var showRoomSettings: () -> Void = {}
    var publishList: () -> Void = {}
    var ask: (RoomDeleteQuestion, @escaping () -> Void) -> Void = { _, _ in }
    var redraw: () -> Void = {}
    /// The open room's screens and recording layout take the new setup.
    var apply: (RoomSetup, _ swapped: Bool) -> Void = { _, _ in }
    var takeQuestions: (Bool) -> Void = { _ in }
    /// A picture added in the audience panel goes to Next while that screen is up. True: it was taken there.
    var stagePicture: (String) -> Bool = { _ in false }
    /// A short message with one button.
    var offer: (_ words: String, _ button: String, _ run: @escaping () -> Void) -> Void = { _, _, _ in }
    /// The open room\u{2019}s recording layout, only when what is kept of it was changed.
    var applyRecording: (RoomSetup) -> Void = { _ in }

    init(engine: RoomSetupEngine, visit: RoomVisit, list: RoomListPresses) {
        self.engine = engine
        self.visit = visit
        self.list = list
    }

    /// The open room on its settings page: what is chosen there acts at once.
    private var onOpenRoom: Bool { page() == .roomSettings }
    var roomID: UUID? { onOpenRoom ? visit.openID : listSettingsID }

    /// Every change to a room goes through this (`RoomChanger`).
    private(set) lazy var changer = RoomChanger(self)

    /// The room the press is on, as it is now.
    private var current: SavedRoom? { roomID.flatMap { visit.library.room($0) } }
    private var setupNow: RoomSetup { current?.setup ?? RoomSetup() }

    private func make(_ change: RoomChange) { changer.make([change]) }

    private func openFor(_ id: UUID, at part: RoomSetupPart = .main) {
        if visit.openID == id {
            open(id)
            showRoomSettings()
            if part != .main { visit.state.setupAsk = part; redraw() }
            return
        }
        listSettingsID = id
        listSettingsPart = part
        publishList()
    }

    /// My display holds exactly these.
    private func arrangeMine(_ pieces: [SecondPiece], _ own: String?, in id: UUID) {
        changer.keepMine(id, own)
        let had = visit.library.room(id)?.setup?.uses?.pieces ?? SecondPiece.first
        let changes = SecondPiece.allCases.filter { had.contains($0) != pieces.contains($0) }
            .map { RoomChange.secondPiece($0, on: pieces.contains($0)) }
        if !changes.isEmpty { changer.make(changes, in: id) }
    }

    /// A tile: on, or off again.
    private func pressTile(_ part: RoomAudiencePart) {
        make(.audiencePart(part, on: !RoomSetupRules.lit(setupNow).contains(part)))
    }

    /// Turning them off with some waiting is asked first.
    private func toggleQuestions() {
        guard let id = roomID, let room = visit.library.room(id) else { return }
        let change = RoomChange.questions(!room.questionsOn)
        guard let question = changer.preview([change])?.needsYes else { make(change); return }
        ask(question) { [weak self] in
            guard let self, self.roomID == id else { return }
            self.changer.make([change], confirmed: true)
        }
        redraw()
    }

    private func extraMic(_ uid: String, _ on: Bool) { make(.alsoRecord(mic: uid, on: on)) }

    /// Room settings\u{2019} countdown and background, and Settings\u{2019} own while a room is open: kept with the room, and in
    /// the open one done at once.
    var lookID: UUID? { page() == .settings ? visit.openID : roomID }

    private func countdown(_ seconds: Int) {
        guard let id = lookID else { return }
        changer.make([.countdown(seconds)], in: id)
    }

    /// `choice`: "normal", "blur", "own" for this Mac\u{2019}s picture, or a preset\u{2019}s name.
    private func background(_ choice: String, in id: UUID?) {
        guard let id else { return }
        changer.make([.background(choice)], in: id)
    }

    /// The open room\u{2019}s, for the camera menu: the built-in ones, this Mac\u{2019}s own picture and the room\u{2019}s.
    private func looks() -> [RoomDeviceChoice] {
        guard let id = visit.openID, let room = visit.library.room(id) else { return [] }
        var page = RoomSetupPage(room: room)
        page.hasOwnPicture = engine.ownBackgroundPicture != nil
        let pictures = RoomPictureStore(appData: visit.library.folder).pictures(of: id)
        let all = RoomSetupRules.backgrounds(page) + pictures.enumerated().map {
            (id: RoomPictureRules.key($0.element.id), name: RoomPictureRules.name($0.offset))
        }
        let chosen = RoomSetupRules.backgroundChosen(room.setup?.background ?? engine.appBackground)
        return all.map { RoomDeviceChoice(id: $0.id, name: $0.name, isChosen: $0.id == chosen) }
    }

    // MARK: The personal meeting link

    /// Asks first whenever somebody may hold the link that stops being the room\u{2019}s.
    private func togglePersonalLink() {
        guard let id = roomID, let room = visit.library.room(id) else { return }
        let change = RoomChange.personalLink(room.personalLink == nil)
        guard let result = changer.preview([change]) else { return }
        guard let question = result.needsYes else { changer.make([change]); return }
        ask(question) { [weak self] in
            // Read again: the account may have gone while the question was up.
            guard let self else { return }
            if self.changer.make([change], in: id, confirmed: true)?.done.isEmpty != false { self.redraw() }
        }
    }

    private func duplicate() {
        guard let id = roomID else { return }
        listSettingsID = nil
        list.duplicate(id)
    }

    // MARK: Reset layout

    /// Asked first. What changes is read again on the yes, and goes as every other press does.
    private func resetLayouts(in id: UUID?) {
        guard let id, let setup = visit.library.room(id)?.setup else { return }
        let recording = id == visit.openID && engine.roomFacts.isRecording
        ask(RoomLayoutReset.question(setup, recordingNow: recording)) { [weak self] in
            guard let self, let setup = self.visit.library.room(id)?.setup else { return }
            // One list, so the screens and the deletions are one change to the room.
            let changes = RoomLayoutReset.changes(setup)
            if !changes.isEmpty { self.changer.make(changes, in: id, confirmed: true) }
            // "Only them", picked for this visit, is not in the room\u{2019}s setup: the recording is put as it is kept now.
            if id == self.visit.openID, let now = self.visit.library.room(id)?.setup { self.applyRecording(now) }
            self.say(RoomLayoutReset.done)
            self.redraw()
        }
        redraw()
    }

    // MARK: Own layouts

    /// `id`: which room\u{2019}s, asked as the press is made.
    private func own(_ id: @escaping () -> UUID?) -> RoomOwnActions {
        var a = RoomOwnActions()
        func change(_ made: RoomChange) {
            guard let room = id() else { return }
            changer.make([made], in: room)
        }
        a.save = { change(.saveLayout($0)) }
        a.rename = { change(.renameLayout(id: $0, name: $1)) }
        a.duplicate = { change(.duplicateLayout(id: $0, as: UUID().uuidString)) }
        a.delete = { [weak self] layout in
            guard let self, let room = id(),
                  let question = self.changer.preview([.deleteLayout(layout)], in: room)?.needsYes else { return }
            self.ask(question) { [weak self] in self?.changer.make([.deleteLayout(layout)], in: room, confirmed: true) }
            self.redraw()
        }
        a.draft = { [weak self] draft in self?.engine.setRoomLayoutDraft(draft) }
        return a
    }

    /// "Saved: \u{2026}" with the button that picks it on the other side. Read again as it is pressed.
    private func saved(_ layout: RoomOwnLayout, fromAudience: Bool) {
        guard let id = roomID ?? visit.openID, let room = visit.library.room(id),
              // Saved in this same press: the room may not list it yet.
              let offer = RoomAudienceLayouts.offer(layout, fromAudience: fromAudience, room.setup ?? RoomSetup()) else { return }
        self.offer(offer.words, offer.button) { [weak self] in
            guard let self else { return }
            self.changer.make(fromAudience ? [.separateRecording(true), .recordingLayout(layout.mode)]
                                           : [.audienceLayout(.own(layout.id))], in: id)
            self.redraw()
        }
    }

    /// Over the list, a display\u{2019}s choice is that room\u{2019}s; otherwise it is the open room\u{2019}s engine\u{2019}s.
    private func wireDisplays(_ a: inout RoomActions) {
        let showOn = a.audience.showOn, forget = a.audience.forgetDisplay, give = a.audience.give
        a.audience.give = { [weak self] id, role in
            if self?.keepRole(id, role) != true { give(id, role) }
        }
        a.audience.editScreen = { [weak self] edit in
            guard let self else { return }
            // From the open room\u{2019}s own Displays too, where Room settings is not the page.
            let inRoom = [RoomsPage.room, .folded, .settings, .roomSettings].contains(self.page())
            guard let id = inRoom ? self.visit.openID : self.roomID, let room = self.visit.library.room(id) else { return }
            let had = (room.setup ?? RoomSetup()).myScreens
            var list = had
            RoomScreenRoles.apply(edit, to: &list)
            if list != had { self.changer.make([.myScreens(list)], in: id) }
        }
        a.audience.showOn = { [weak self] id, show in
            if self?.keepDisplay(id, show) != true { showOn(id, show) }
        }
        a.audience.forgetDisplay = { [weak self] id in
            if self?.keepDisplay(id, nil) != true { forget(id) }
        }
    }

    private func keepRole(_ display: String, _ role: RoomScreenRole) -> Bool {
        guard !onOpenRoom, visit.openID == nil, let room = listSettingsID else { return false }
        changer.keepRole(room, display, role)
        return true
    }

    private func keepDisplay(_ display: String, _ show: DisplayShow?) -> Bool {
        guard !onOpenRoom, visit.openID == nil, let room = listSettingsID else { return false }
        changer.keepDisplay(room, display, show)
        return true
    }

    // MARK: The presses

    func wire(_ a: inout RoomActions) {
        wireDisplays(&a)
        wirePictures(&a)
        wireBuilder(&a)
        a.resetLayouts = { [weak self] in self?.resetLayouts(in: self?.visit.openID) }
        a.setup.resetLayouts = { [weak self] in self?.resetLayouts(in: self?.roomID) }
        a.own = own { [weak self] in self?.visit.openID }
        a.setup.own = own { [weak self] in self?.roomID }
        a.setup.openFor = { [weak self] in self?.openFor($0) }
        a.setup.changePicture = { [weak self] in self?.openFor($0, at: .picture) }
        a.setup.picture = { [weak self] in self?.make(.picture($0)) }
        // Only kept: nothing on a screen or in a take changes with it.
        a.faces.keep = { [weak self] id, kept in self?.changer.keepFaces(id, kept) }
        a.gallery.keep = { [weak self] id, open in self?.changer.keepGallery(id, open) }
        a.keepSeen = { [weak self] id, names in self?.changer.keepSeen(id, names) }
        a.setup.close = { [weak self] in
            self?.listSettingsID = nil
            self?.publishList()
        }
        a.setup.use = { [weak self] use, on in self?.make(.screenUse(use, on: on)) }
        a.setup.part = { [weak self] in self?.pressTile($0) }
        a.setup.audienceLayout = { [weak self] in self?.make(.audienceLayout($0)) }
        // The audience screen\u{2019}s own panel, on the open room.
        a.audience.choose = { [weak self] layout in
            guard let self, let id = self.visit.openID else { return }
            self.changer.make([.audienceLayout(layout)], in: id)
        }
        // What Next got ready, put up in one go (`RoomAudienceNext`).
        a.audience.put = { [weak self] choice in
            guard let self, let id = self.visit.openID else { return }
            let picture = choice.picture.map { [RoomChange.audiencePicture($0)] } ?? []
            self.changer.make(picture + [.audienceLayout(choice.layout)], in: id)
        }
        // The web\u{2019}s "Same as recording" goes the same way as the tile, so the two never follow each other.
        let press = a.audience.press
        a.audience.press = { [weak self] part in
            guard part == .recording, let self, let id = self.visit.openID else { return press(part) }
            let follows = self.visit.library.room(id)?.setup?.audience.layout == .recording
            self.changer.make([.audienceLayout(follows ? .room : .recording)], in: id)
        }
        a.audience.savedLayout = { [weak self] in self?.saved($0, fromAudience: $1) }
        a.setup.piece = { [weak self] piece in
            guard let self else { return }
            self.make(.secondPiece(piece, on: !(self.setupNow.uses ?? RoomScreenUses()).pieces.contains(piece)))
        }
        a.audience.pieces = { [weak self] in if let self, let id = self.visit.openID { self.arrangeMine($0, $1, in: id) } }
        a.setup.pieces = { [weak self] in if let self, let id = self.roomID { self.arrangeMine($0, $1, in: id) } }
        a.setup.swap = { [weak self] in self?.make(.swapScreens) }
        a.setup.guests = { [weak self] in
            guard let self, let room = self.current else { return }
            self.make(.guests(room.remotePeople == .nobody))
        }
        a.setup.questions = { [weak self] in self?.toggleQuestions() }
        a.setup.recordOnOpen = { [weak self] in
            guard let self, let room = self.current else { return }
            self.make(.recordOnOpen(!room.recordOnOpen))
        }
        a.setup.autoAdmit = { [weak self] in
            guard let self, let room = self.current else { return }
            self.make(.autoAdmit(room.autoAdmit != true))
        }
        a.setup.saysRunsOn = { [weak self] in
            guard let self, let room = self.current else { return }
            self.make(.saysRunsOn(room.saysRunsOn != true))
        }
        a.chooseAutoAdmit = { [weak self] in self?.changer.make([.autoAdmit($0)], in: self?.visit.openID) }
        a.setup.keepsLastFive = { [weak self] in
            guard let self, let room = self.current else { return }
            self.make(.keepsLastFive(room.keepsLastFive == false))
        }
        a.setup.shareOnOpen = { [weak self] in
            guard let self else { return }
            self.make(.shareOnOpen(self.setupNow.share?.on != true))
        }
        a.setup.webControl = { [weak self] in
            guard let self, let room = self.current else { return }
            self.make(.webControl(room.webControl == false))
        }
        a.setup.separate = { [weak self] on in self?.make(.separateRecording(on)) }
        a.setup.layout = { [weak self] mode in self?.make(.recordingLayout(mode)) }
        a.setup.includeMe = { [weak self] in
            guard let self else { return }
            self.make(.includeMe(!self.setupNow.alwaysIncludeMe))
        }
        // Day 28: kept with the room, nothing asked. The panels\u{2019} switches are the open room\u{2019}s.
        a.setup.audienceReactions = { [weak self] in self?.make(.audienceReactions($0)) }
        a.setup.recordingReactions = { [weak self] in self?.make(.recordingReactions($0)) }
        a.setup.shownReactions = { [weak self] in self?.make(.shownReactions($0)) }
        // Day 29: "Participants see". The menu\u{2019}s is the open room\u{2019}s.
        a.setup.onePicture = { [weak self] in self?.make(.onePicture($0)) }
        a.setup.pictureLayout = { [weak self] in self?.make(.pictureLayout($0)) }
        a.chooseOnePicture = { [weak self] in self?.changer.make([.onePicture($0)], in: self?.visit.openID) }
        a.choosePictureLayout = { [weak self] in self?.changer.make([.pictureLayout($0)], in: self?.visit.openID) }
        a.setAudienceReactions = { [weak self] in self?.changer.make([.audienceReactions($0)], in: self?.visit.openID) }
        a.setRecordingReactions = { [weak self] in self?.changer.make([.recordingReactions($0)], in: self?.visit.openID) }
        a.setShownReactions = { [weak self] in self?.changer.make([.shownReactions($0)], in: self?.visit.openID) }
        a.setup.camera = { [weak self] in self?.make(.camera($0)) }
        wireSecondCamera(&a)
        a.setup.mic = { [weak self] in self?.make(.microphone($0)) }
        a.setup.speaker = { [weak self] in self?.make(.speaker($0)) }
        a.setup.extraMic = { [weak self] in self?.extraMic($0, $1) }
        a.setup.countdown = { [weak self] in self?.countdown($0) }
        a.setup.background = { [weak self] in self?.background($0, in: self?.lookID) }
        a.looks = { [weak self] in self?.looks() ?? [] }
        a.chooseLook = { [weak self] in self?.background($0, in: self?.visit.openID) }
        a.setup.askAbout = { [weak self] in self?.make(.askAboutScreen($0)) }
        a.setup.laptop = { [weak self] on in self?.make(.presenterLaptop(on)) }
        a.setup.personalLink = { [weak self] in self?.togglePersonalLink() }
        a.setup.lookUpPersonalLink = { [weak self] in
            guard let self else { return }
            self.engine.lookUpPersonalLink(for: self.roomID)
        }
        a.setup.duplicate = { [weak self] in self?.duplicate() }
        a.setup.delete = { [weak self] in
            guard let self, let id = self.roomID else { return }
            self.list.askToDelete(id)
        }
        a.setup.startOver = { [weak self] in
            guard let self, let id = self.roomID else { return }
            self.list.askToStartOver(id)
        }
    }
}
