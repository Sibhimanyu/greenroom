//
//  SampleRoomStore.swift
//  Greenroom Rooms
//
//  The mockups as a store: every named state, and presses that move between them as `GR.act` does in
//  mockups.js. Used by the renders, Rooms Sample and the app until the live store (step 3). Nothing here
//  touches a camera, a call, the network or a file.
//

import Combine
import Foundation

@MainActor final class SampleRoomStore: RoomStore {
    @Published private(set) var state: SampleState
    private var audience: RoomAudience?
    @Published private(set) var deleteQuestion: RoomDeleteQuestion?
    let layoutDoor = RoomLayoutDoor()
    private var deleting: (() -> Void)?
    /// Edits made by pressing (a new name, a tint), over the sample rooms.
    @Published private var edited: [String: SavedRoom] = [:]

    init(state name: String = "open-a-few-rooms") {
        self.state = SampleState.named(name) ?? SampleState()
    }

    /// Jumps to a named state. False when there is none by that name.
    @discardableResult func show(_ name: String) -> Bool {
        guard let next = SampleState.named(name) else { return false }
        state = next
        edited = [:]
        deleteQuestion = nil
        return true
    }

    /// The mockups' own dark states.
    var prefersDark: Bool { state.dark == 1 }

    // MARK: RoomStore

    var rooms: [SavedRoom] { SampleData.rooms.map { room($0.key) } }

    var page: RoomsPage {
        switch state.v {
        case "home": return .rooms
        case "recs": return .recordings
        case "set": return .settings
        case "watch": return .watch
        case "past": return .room
        case "rset": return .roomSettings
        case "fold": return .folded
        default: return .room
        }
    }

    func open(_ id: SavedRoom.ID) {
        guard let key = key(for: id) else { return }
        var next = SampleState()
        next.r = key
        next.dark = state.dark
        switch key {
        case "hall": next.ppl = ["you", "phone"]; next.scr = "mac"; next.q = 1
        case "cls": next.scr = "mac"
        default: break
        }
        state = next
    }

    func close() {
        var home = SampleState()
        home.v = "home"; home.dark = state.dark; home.empty = state.empty; home.many = state.many
        state = home
    }

    var list: RoomsList {
        let s = state
        let bigKey = s.empty == 1 ? "mine" : (s.many == 1 ? "cls" : "hall")
        let restKeys = s.empty == 1 ? [] : (s.many == 1 ? ["off", "tut", "mine", "a", "b", "c", "d", "hall"] : ["cls", "off", "tut", "mine"])
        let big = sample(bigKey)
        var tags = big.tags
        if room(bigKey).lastRemote > 0 { tags.append(SampleData.remoteTag) }
        let next = RoomsNext(room: room(bigKey),
                             when: s.empty == 1 ? "" : (s.many == 1 ? "Next, tomorrow at 9:00 AM" : "Next, today at 4:00 PM"),
                             setUp: "Set up the way you left it \(s.many == 1 ? "this morning" : "on 2 December").",
                             tags: tags)
        return RoomsList(isFirstTime: s.empty == 1, isMany: s.many == 1, next: next,
                         cards: restKeys.map { RoomsCard(room: room($0), line: sample($0).line) })
    }

    /// The page of Room settings a press asked for.
    private var askedPart: RoomSetupPart?

    private lazy var confirms = RoomConfirmKeeper(keptGoing: { [weak self] in self?.press { $0.sheet = "" } })
    var current: RoomModel? {
        switch page {
        case .rooms, .recordings, .settings: return nil
        default:
            var shown = model(state)
            (shown.setupAsk, shown.confirm) = (askedPart, confirms.follow(RoomConfirmRules.kind(shown.sheet)))
            return shown
        }
    }

    var roomRecordings: [RoomRecording] { SampleData.recordings(of: state.r) }
    var recordings: [RoomRecording] { SampleData.recordings }
    var watch: RoomWatch? {
        guard state.v == "watch", var recording = recordings.first(where: { $0.id == state.watching }) else { return nil }
        if ["cloudOnly", "downloading"].contains(state.watchProblem) { recording.cloudOnly = true }
        return RoomWatch(recording: recording, size: "1.2 GB", problem: RoomWatchProblem(rawValue: state.watchProblem),
                         canCopyLink: recording.place != "On this Mac", line: "You and Maya. 3 questions.",
                         dots: [RoomWatchDot(seconds: 380, words: "Can we get the slides afterwards?"),
                                RoomWatchDot(seconds: 960, words: "Marked this moment", isMark: true),
                                RoomWatchDot(seconds: 1600, words: "How long does it take?"),
                                RoomWatchDot(seconds: 2300, words: "What about last year?")])
    }
    var send: RoomSend? {
        guard !state.send.isEmpty, let recording = recordings.first(where: { $0.id == state.watching }) else { return nil }
        return Self.sampleSend(RoomSend(name: recording.name), state.send)
    }

    /// The Send card as each of its states looks.
    static func sampleSend(_ base: RoomSend, _ state: String) -> RoomSend {
        var send = base
        switch state {
        case "signedOut": send.stage = .signedOut
        case "connect": send.stage = .connect(waiting: false)
        case "blocked": send.stage = .blocked("This one shares its folder with other recordings, so a link would show them all. Save it as a file instead.")
        case "people", "uploading":
            send.people = [.init(email: "maya@example.com", state: state == "people" ? "Can watch" : "When the copy finishes"),
                           .init(email: "arun@example.com", state: state == "people" ? "Can watch" : "When the copy finishes")]
            send.link = "https://greenroom.example/w/1"
            if state == "uploading" { send.progress = "Uploading to your cloud, 40%. You can leave this page." }
        case "preparing":
            send.people = [.init(email: "maya@example.com", state: "When your edit is ready")]
            send.progress = "Getting your edit ready. You can leave this page."
        case "edited":
            send.note = "They get your edit only. The original stays on this Mac, not in your cloud."
        // The cloud still holds what was there before the edit.
        case "owed", "owedStopped":
            send = sampleSend(send, "people")
            send.note = (state == "owed" ? "Your edit is not in your cloud yet."
                : "You stopped the copy, so your edit is not in your cloud.")
                + " Anyone with the link still sees the earlier version, which may show what you removed."
                + " Press Send your edit to send it."
            send.offersEdit = true
            if state == "owed" { send.problem = "No internet connection." }
        case "several":
            send = sampleSend(send, "people")
            send.stage = .blocked("This folder holds more than one recording, and one has edits, so nothing is sent: the "
                + "whole folder would go, hidden parts too. Save the edited recording as a file to send it, or take its "
                + "edits back. Anyone with a link still sees what was sent before.")
        case "unkept":
            send = sampleSend(send, "preparing")
            send.problem = "They could not be kept on this Mac. Keep Greenroom open until your edit is ready, or free some space."
        case "anyoneStuck":
            send = sampleSend(send, "anyone")
            send.problem = "Could not turn it off. Try again."
        // Every line the card can have at once, for a small window.
        case "full":
            send = sampleSend(sampleSend(send, "edited"), "anyoneOffered")
            send.people = ["maya", "arun", "priya", "sam", "lee"].map {
                .init(email: "\($0)@example.com", state: "When the copy finishes")
            }
            send.link = "https://greenroom.example/w/1"
            send.progress = "Uploading to your cloud, 40%. You can leave this page."
            send.problem = "The email did not go to everyone. Copy the link to them."
        // "Anyone with the link" is offered only when its switch is on; these two show it.
        case "anyoneOffered": send.anyone = .init()
        case "anyone":
            send.anyone = .init(on: true)
            send.link = "https://greenroom.example/watch/#abc"
        default: break
        }
        return send
    }

    // MARK: The model

    private func sample(_ key: String) -> SampleData.Room {
        SampleData.rooms.first { $0.key == key } ?? SampleData.rooms[0]
    }

    private func room(_ key: String) -> SavedRoom {
        var room = edited[key] ?? sample(key).room
        if state.empty == 1 { room.lastUsed = nil }   // the first time, nothing has been used
        return room
    }

    private func key(for id: UUID) -> String? {
        SampleData.rooms.first { $0.room.id == id }?.key
    }

    private func model(_ raw: SampleState) -> RoomModel {
        var s = raw
        var saved = s.name.isEmpty ? room(s.r) : SampleData.newRoom()
        if !s.name.isEmpty { saved.name = s.name }
        saved.audienceScreen = ["mac": AudiencePlace.thisMac, "lap": .presenterLaptop, "hop": .otherLaptop][s.scr]
        saved.questionsOn = s.q == 1

        var people = s.ppl.compactMap { SampleData.people[$0] }
        let sharingYou = s.sh == 1 || s.v == "fold"
        for i in people.indices {
            if people[i].isYou {
                people[i].micOn = s.mic == 1; people[i].cameraOn = s.cam == 1; people[i].isSharing = sharingYou
            } else if people[i].id == "maya" && sharingYou {
                people[i].place = RoomRole.participant.word; people[i].isSharing = false
            }
        }
        var m = RoomModel(room: saved)
        m.people = people
        m.countdownIsOn = s.countdownOn == 1
        m.countdownSeconds = s.countdownOn == 1 ? 3 : 0
        m.phase = s.wait == 2 ? .opening : (people.count > 1 || s.rec == 1 ? .live : .open)
        m.recording = s.rec == 1 ? RoomTake(seconds: s.t) : nil
        if s.rec == 1 {
            let guests = m.onStage.filter { !$0.isYou && !$0.isYourDevice }.map(\.name)
            m.recordingCardOpen = s.what == 1
            m.recordingInfo = RoomRecordingInfo(
                picture: RoomRecordingRules.picture(guests.isEmpty ? .layout(nil) : .everyone, guests: guests),
                sounds: RoomRecordingRules.sounds(mic: .recording(level: 0.6), muted: false, guests: guests,
                                                  guestsRecorded: true, macSound: false, screenSound: nil))
        }
        m.audienceCount = s.aud
        m.micOn = s.mic == 1
        m.cameraOn = s.cam == 1
        m.iAmSharing = sharingYou
        m.micChoices = SampleData.mics.map { RoomDeviceChoice(id: $0.id, name: $0.name, isChosen: $0.id == s.micID) }
        m.cameraChoices = SampleData.cameras.map { RoomDeviceChoice(id: $0.id, name: $0.name, isChosen: $0.id == s.cameraID) }
        m.micName = SampleData.mics.first { $0.id == s.micID }?.short ?? m.micName
        m.cameraName = SampleData.cameras.first { $0.id == s.cameraID }?.short ?? m.cameraName
        m.countdown = s.countdown > 0 ? s.countdown : nil
        m.isBusy = s.busy.isEmpty ? nil : s.busy
        m.recordingsOpen = s.v == "past"
        m.code = SampleData.code

        if s.out == "aud" && !s.scr.isEmpty { m.sample.output = .audienceScreen }
        if s.out == "zoom" && m.hasRemote { m.sample.output = .remote }
        m.sample.recordingLayout = (m.isSolo ? Self.soloLayouts : Self.manyLayouts)[recordingLayout(m, s)]
        m.sample.remoteLayout = Self.remoteLayouts[s.zl]
        m.sample.audienceLayout = Self.audienceLayouts[s.al ?? (s.q == 1 ? 1 : 0)]

        m.tab = ["q": RoomTab.questions, "fb": .feedback, "chat": .chat][s.tab] ?? .people
        m.cardOpen = s.tab != "people" || s.card == 1
        if s.qs != 9 { m.questions = SampleData.questions }
        if s.show == 1, !m.questions.isEmpty { m.questions[0].isOnScreen = true }
        if !m.crew.isEmpty { m.feedback = SampleData.feedback }
        if m.hasRemote { m.chat = SampleData.chat }
        m.chatPanel = RoomChatPanel(unread: s.unread, isOut: s.chatOut == 1)
        m.peopleIsOut = s.peopleOut == 1
        m.windowsOut = Set(s.windows.split(separator: " ").compactMap { RoomPanel(rawValue: String($0)) })

        m.problem = Self.problem(s.warn)
        if s.block == 1 {
            m.notice = RoomCameraTrouble.refused.card
        } else if s.wait == 2 {
            m.notice = RoomPictureNotice(kind: .opening, title: "Opening the room", text: "Starting your camera.")
        } else if s.wait == 1 {
            m.notice = RoomPictureNotice(kind: .waitingForShare, title: "Waiting for Maya to share",
                                         text: "Maya is in. They press Share screen on their laptop.",
                                         button: "Show my camera for now")
        }
        if s.saved > 0 {
            m.justSaved = RoomSavedTake(seconds: s.saved, line: "\(saved.name), today 10:16", id: "r1", still: .you)
        }
        if s.knock == 1 { m.knocks = [RoomKnock(id: "omar", name: "Omar", detail: "From your invite link")] }
        if let panel = ["who": RoomAddPanel.choose, "guest": .participant, "helper": .moderator, "presenter": .presenter,
                        "operator": .operatorRole][s.add] {
            var add = RoomAddState(panel: panel)
            add.guest = s.nozoom == 1 ? .needsAccount
                : (s.wait == 3 ? .gettingLink : .ready(link: SampleData.link, copied: s.copied == 1))
            add.presenter = .code(code: SampleData.code, address: SampleData.address)
            add.helper.rows = s.invited == 1 ? RoomHelperRules.rows(SampleData.helpers) : []
            add.guestBlocked = s.rec == 1 ? "Stop recording to add a participant." : nil
            m.add = add
        }
        if s.wait == 4 { m.callIsOpen = true; m.joinLink = SampleData.link; m.linkCopied = s.copied == 1 }
        if !s.barMenu.isEmpty { m.sample.openBarMenu = s.barMenu }
        m.menuOpen = s.menu == 1
        switch s.sheet {
        case "close": m.sheet = .close
        default: break
        }
        if !s.toast.isEmpty {
            m.toast = RoomToast(text: s.toast, button: s.toast.contains("remember") ? "Only today" : "OK")
        }
        m.audience = audience
        return Self.withPeopleSee(m, s, saved)
    }

    private static let soloLayouts = ["just-you", "you-and-screen", "screen-only"]
    private static let manyLayouts = ["follow-the-talk", "screen-and-you", "side-by-side", "everyone", "screen-only"]
    private static let audienceLayouts = ["slides", "with-the-code", "code-only", "blank"]
    private static let remoteLayouts = ["kept-separate", "like-the-recording"]

    /// The recording layout in use when none was picked.
    private func recordingLayout(_ m: RoomModel, _ s: SampleState) -> Int {
        if let lay = s.lay { return lay }
        if m.isSolo { return m.sharer != nil ? 1 : 0 }
        return m.sharer != nil ? 1 : (m.hasRemote ? 0 : 2)
    }

    private static func problem(_ warn: String) -> RoomProblem? {
        switch warn {
        case "mirror": return RoomProblem(kind: .mirrored, text: "The big screen is showing your whole Mac.", button: "Show the audience screen")
        case "offline": return RoomProblem(kind: .offline, text: "No internet. You\u{2019}re still recording. Participants can\u{2019}t hear you.", button: "OK")
        case "phone": return RoomProblem(kind: .phoneDropped, text: "Hall phone dropped off the Wi-Fi. Showing your camera until it\u{2019}s back.", button: "OK")
        case "disk": return RoomProblem(kind: .diskNearlyFull, text: RoomRecordingRules.nearlyFullWords(12), button: "Free up space", second: "Later")
        case "zoom": return RoomProblem(kind: .remoteLost, text: "Participants lost the connection. Bringing them back.", button: "OK")
        default: return nil
        }
    }

    // MARK: Presses

    /// Changes the state in one press.
    private func showAudience(_ change: (inout RoomAudience) -> Void) {
        var next = audience ?? RoomAudience(lit: [.room], offered: [.room, .sharedScreen, .people, .chat, .questions, .code],
                                            displays: [RoomAudienceDisplay(id: "lg", name: "LG UltraFine")])
        change(&next)
        audience = next
        press { _ in }
    }

    func press(_ change: (inout SampleState) -> Void) {
        var next = state
        change(&next)
        state = next
    }

    private func askToDelete(_ question: RoomDeleteQuestion, then delete: @escaping () -> Void) {
        deleting = delete
        deleteQuestion = question
    }

    private func go(_ page: String) {
        press { $0.v = page; $0.menu = 0; if page == "fold" { $0.sh = 1 } }
    }

    private func editRoom(_ key: String, _ change: (inout SavedRoom) -> Void) {
        var saved = room(key)
        change(&saved)
        edited[key] = saved
    }

    private func startRecording() {
        press { s in
            if s.rec == 1 {
                s.rec = 0; s.saved = max(1, s.t); s.show = 0; s.sheet = ""
                if s.tab == "fb" { s.tab = "people" }
            } else {
                s.rec = 1; s.t = 0; s.saved = 0
            }
        }
    }

    var actions: RoomActions {
        var a = RoomActions()
        a.showRooms = { [weak self] in self?.close() }
        a.showRecordings = { [weak self] in self?.go("recs") }
        a.editLayout = { [weak self] in self?.layoutDoor.open($0) }
        a.editedLayout = { [weak self] in self?.layoutDoor.editor?.request.layout.id }
        a.showRoom = { [weak self] in self?.go("room") }
        a.showPastSessions = { [weak self] in self?.go("past") }
        a.showRoomSettings = { [weak self] in self?.askedPart = .main; self?.go("rset") }
        a.showRoomSettingsAt = { [weak self] in self?.askedPart = $0; self?.go("rset") }
        a.chooseBackground = { [weak self] in self?.askedPart = .you; self?.go("rset") }
        a.setup.tookAsk = { [weak self] in self?.askedPart = nil }
        a.showSettings = { [weak self] in self?.go("set") }

        a.openRoom = { [weak self] in self?.open($0) }
        a.inviteToRoom = { [weak self] id in self?.open(id); self?.press { $0.add = "who" } }
        a.startRoom = { [weak self] typed in
            let name = typed.trimmingCharacters(in: .whitespacesAndNewlines)
            self?.press { s in let dark = s.dark; s = SampleState(); s.dark = dark; s.name = name.isEmpty ? "New room" : name }
        }
        a.renameRoom = { [weak self] id, name in
            guard let self else { return }
            if let key = self.key(for: id) { self.editRoom(key) { $0.name = name } }
            else { self.press { $0.name = name } }
        }

        a.fold = { [weak self] in self?.go("fold") }
        a.unfold = { [weak self] in self?.press { $0.v = "room"; $0.sh = 0 } }
        a.toggleMenu = { [weak self] in self?.press { $0.menu = 1 - $0.menu } }
        a.closeMenu = { [weak self] in self?.press { $0.menu = 0 } }
        a.askToClose = { [weak self] in self?.press { $0.sheet = "close"; $0.menu = 0 } }
        a.confirmClose = { [weak self] in self?.close() }
        a.cancelSheet = { [weak self] in self?.deleteQuestion = nil; self?.press { $0.sheet = "" } }

        a.dismissProblem = { [weak self] in self?.press { $0.warn = "" } }
        a.fixProblem = { [weak self] in self?.press { $0.warn = "" } }; a.showClosedWarning = { [weak self] in self?.press { _ in } }
        a.retryOpen = a.fixProblem
        a.retryGuest = a.fixProblem
        a.openCameraSettings = { [weak self] in self?.press { $0.block = 0 } }
        a.showMyCamera = { [weak self] in self?.press { $0.wait = 0 } }
        a.watchSaved = { [weak self] in self?.press { $0.saved = 0; $0.v = "watch"; $0.watching = "r1" } }
        a.watch = { [weak self] id in self?.press { $0.v = "watch"; $0.watching = id; $0.watchProblem = "" } }
        a.leaveWatch = { [weak self] in self?.go("recs") }
        a.closeRecordings = { [weak self] in self?.go("room") }
        a.openSend = { [weak self] id in self?.press { $0.watching = id; $0.send = "new" } }
        a.closeSend = { [weak self] in self?.press { $0.send = "" } }
        a.sendAdd = { [weak self] _ in self?.press { $0.send = "uploading" } }
        a.sendTurnOff = { [weak self] in self?.press { $0.send = "new" } }
        a.sendAnyone = { [weak self] on in self?.press { $0.send = on ? "anyone" : "anyoneOffered" } }
        a.dismissSaved = { [weak self] in self?.press { $0.saved = 0 } }
        a.toastButton = { [weak self] in self?.press { $0.toast = "" } }; a.dismissMessage = a.toastButton

        a.setMic = { [weak self] on in self?.press { $0.mic = on ? 1 : 0 } }
        a.setCamera = { [weak self] on in self?.press { $0.cam = on ? 1 : 0 } }
        a.chooseMic = { [weak self] id in self?.press { $0.micID = id; $0.mic = 1 } }
        a.chooseCamera = { [weak self] id in self?.press { $0.cameraID = id; $0.cam = 1 } }
        a.cancelCountdown = { [weak self] in self?.press { $0.countdown = 0 } }
        a.share = { [weak self] in self?.press { $0.sh = 1; $0.lay = 1 } }
        a.stopShare = { [weak self] in self?.press { $0.sh = 0; $0.lay = 0 } }
        a.toggleAudienceScreen = { [weak self] in
            self?.showAudience { $0.isCardOpen = true; $0.asked = true }
        }
        a.audience.openCard = a.toggleAudienceScreen
        a.audience.closeCard = { [weak self] in self?.showAudience { $0.isCardOpen = false; $0.asked = false } }
        a.audience.dismissQuestion = { [weak self] in self?.showAudience { $0.ask = nil; $0.saysMirrored = false; $0.isCardOpen = false } }
        a.audience.displayLater = { [weak self] in self?.showAudience { $0.ask = nil } }; a.audience.pickDisplay = { [weak self] id in self?.showAudience { $0.picking = id } }
        a.audience.displayNotNow = { [weak self] _ in self?.showAudience { $0.ask = nil } }
        a.audience.showOn = { [weak self] _, _ in self?.showAudience { $0.ask = nil } }; a.audience.give = { [weak self] _, _ in self?.showAudience { $0.ask = nil } }
        a.showDoor = { [weak self] in self?.press { $0.card = 0; $0.add = ""; $0.tab = "people"; $0.v = "room" } }
        a.audience.press = { [weak self] part in
            self?.showAudience {
                var now = RoomAudienceNow(blank: $0.lit.isEmpty)
                RoomAudienceRules.press(part, &$0.show, &now, there: Set($0.offered))
                $0.lit = RoomAudienceRules.shown($0.show.wanted, Set($0.offered), now)
            }
        }
        a.audience.blank = { [weak self] in self?.showAudience { $0.lit = [] } }; a.audience.setJoinCard = { [weak self] on in self?.showAudience { $0.joinCard = on } }
        a.audience.turnOn = { [weak self] id in self?.showAudience { $0.isOn = true; $0.displayID = id } }
        a.audience.turnOff = { [weak self] in self?.showAudience { $0.isOn = false } }
        a.toggleQuestions = { [weak self] in self?.press { $0.q = 1 - $0.q; $0.tab = $0.q == 1 ? "q" : "people"; $0.add = ""; $0.card = 0 } }
        a.switchQuestions = { [weak self] in
            self?.press { $0.q = 1 - $0.q; if $0.q == 0 && $0.tab == "q" { $0.tab = "people"; $0.card = 0 } }
        }
        a.record = { [weak self] in if self?.state.rec == 0 { self?.startRecording() } }
        a.stop = { [weak self] in if self?.state.rec == 1 { self?.startRecording() } }
        a.confirmStop = a.stop

        a.chooseTab = { [weak self] tab in
            self?.press { $0.tab = tab == .questions ? "q" : (tab == .feedback ? "fb" : tab.rawValue); $0.card = 1; $0.add = ""; $0.menu = 0 }
        }
        a.openAdd = { [weak self] panel in
            self?.press {
                $0.add = panel == .choose ? "who" : panel.rawValue
                $0.copied = 0
            }
        }
        a.closeAdd = { [weak self] in self?.press { $0.add = "" } }
        a.closeCard = { [weak self] in self?.press { $0.card = 0; $0.tab = "people" } }
        a.chatPopOut = { [weak self] in self?.press { $0.chatOut = 1; $0.unread = 0; $0.menu = 0 } }
        a.chatBringBack = { [weak self] in self?.press { $0.chatOut = 0 } }
        a.peoplePopOut = { [weak self] in self?.press { $0.peopleOut = 1; $0.menu = 0 } }
        a.peopleBringBack = { [weak self] in self?.press { $0.peopleOut = 0 } }
        a.chatSeen = {}
        a.panelPopOut = { [weak self] panel in
            self?.press { $0.windows += " " + panel.rawValue; $0.menu = 0 }
        }
        a.panelBringBack = { [weak self] panel in
            self?.press { $0.windows = $0.windows.replacingOccurrences(of: panel.rawValue, with: "") }
        }
        a.toggleRecordingCard = { [weak self] in self?.press { $0.what = 1 - $0.what; $0.card = 0 } }
        a.closeRecordingCard = { [weak self] in self?.press { $0.what = 0 } }
        a.letIn = { [weak self] id in self?.press { s in s.knock = 0; if !s.ppl.contains(id) { s.ppl.append(id) } } }
        a.notNow = { [weak self] _ in self?.press { $0.knock = 0 } }
        a.copyLink = { [weak self] in self?.press { $0.copied = 1 } }
        a.sendInvite = { [weak self] _ in self?.press { $0.invited = 1 } }
        a.helperWithdraw = { [weak self] _ in self?.press { $0.invited = 0 } }
        a.copyLaptopCode = { [weak self] in self?.press { $0.copied = 1 } }
        a.addLaptop = { [weak self] in self?.press { $0.add = "presenter" } }
        a.connectZoom = { [weak self] in self?.press { $0.nozoom = 0 } }

        a.putOnScreen = { [weak self] _ in self?.press { $0.show = 1 } }
        a.takeDown = { [weak self] in self?.press { $0.show = 0 } }

        a.toggleCountdown = { [weak self] in self?.press { $0.countdownOn = 1 - $0.countdownOn } }
        a.chooseCountdown = { [weak self] seconds in self?.press { $0.countdownOn = seconds > 0 ? 1 : 0 } }
        a.deleteRecording = { [weak self] id in
            guard let self, let found = self.recordings.first(where: { $0.id == id }) else { return }
            self.askToDelete(RoomDeleteQuestion(
                title: "Delete this recording?",
                text: "\(found.name), \(found.when). It goes to the Trash, with everything saved with it.",
                button: "Delete")) {}
        }
        a.confirmDeleteAndStop = { [weak self] in
            let delete = self?.deleting
            self?.deleteQuestion = nil
            delete?()
        }
        a.confirmDelete = { [weak self] in
            let delete = self?.deleting
            self?.deleteQuestion = nil
            delete?()
        }
        return withPicture(a)
    }
}
