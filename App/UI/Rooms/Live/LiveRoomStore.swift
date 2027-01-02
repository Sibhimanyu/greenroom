//
//  LiveRoomStore.swift
//  Greenroom Rooms
//
//  The rooms screens' live side: rooms saved on disk, and one room open on the engine, alone or as a call.
//  It has the open room read (`RoomFactsReading`), made (`RoomModel.make`) and published, and joins the presses
//  its areas answer; the meters are not read here. The wiring, the listening and the model are in `+Areas`, `+Watch`, `+Model`.
//

import AppKit
import AVFoundation
import Combine
import SwiftUI

@MainActor final class LiveRoomStore: RoomStore {
    /// One for the life of the app: the window can close while a room is open.
    private static var kept: LiveRoomStore?
    static func shared(_ coordinator: CoordinatorController) -> LiveRoomStore {
        if let kept, kept.coordinator === coordinator { return kept }
        let store = LiveRoomStore(coordinator: coordinator)
        kept = store
        return store
    }

    let coordinator: CoordinatorController
    /// The room's life; what follows that reads `visit.state` is one visit's.
    let visit: RoomVisit
    var library: RoomLibrary { get { visit.library } set { visit.library = newValue } }
    /// macOS's answers about the camera and the microphone.
    let permissions = RoomAccessKept(RoomAccessAnswers.fromMacOS)

    @Published var page: RoomsPage = .rooms
    @Published var current: RoomModel?
    @Published var list: RoomsList
    var deleteQuestion: RoomDeleteQuestion? { panels.question }
    /// End and Stop asked in a row: one clock, however many rows draw it.
    lazy var confirms: RoomConfirmKeeper = {
        let keeper = RoomConfirmKeeper(voiceOver: { NSWorkspace.shared.isVoiceOverEnabled })
        keeper.keepGoing = { [weak self] in self?.actions.cancelSheet() }
        return keeper
    }()
    /// The phone's pairing sheet (RoomsRoot shows it).
    @Published var phonePairing = false
    var rooms: [SavedRoom] { library.rooms }
    var roomRecordings: [RoomRecording] { openID.map { shelf.rows(of: $0) } ?? [] }
    var recordings: [RoomRecording] {
        let rows = shelf.rows()
        return largestFirst ? shelf.freed.sorted(rows) : rows
    }
    var recordingsAreRead: Bool { shelf.isRead }
    var watch: RoomWatch? { shelf.watch }
    var send: RoomSend? { shelf.send }
    var report: RoomReport? { shelf.report }
    /// Never while a room is open.
    var adoption: RoomAdoption? { openID == nil ? shelf.adoption : nil }
    /// The web\u{2019}s "Edit in Greenroom".
    func openLibrary(_ id: String) { shelf.openLibrary(id) }
    var youtubeCard: RoomYouTubeCard? { shelf.youtube.card }
    /// Made when a page first asks, so it reads nothing before then.
    lazy var shelf = RoomSessionsReader(coordinator: coordinator, pages: $page.eraseToAnyPublisher(), store: .init(
        rooms: { [weak self] in self?.library.rooms ?? [] },
        page: { [weak self] in self?.page ?? .rooms },
        show: { [weak self] in self?.show($0) },
        ask: { [weak self] in self?.panels.ask($0, then: $1) },
        andStop: { [weak self] in self?.panels.andStop($0) },
        changed: { [weak self] in
            self?.objectWillChange.send()
            if self?.openID != nil { self?.sync() }
        },
        deleted: { [weak self] file in if self?.saved?.file == file { self?.saved = nil } },
        keep: { [weak self] room, folder in
            self?.library.update(room) { if !$0.sessionIDs.contains(folder) { $0.sessionIDs.insert(folder, at: 0) } }
        },
        say: { [weak self] in self?.saying.say($0) },
        unsay: { [weak self] in self?.saying.unsay($0) },
        trashed: { [weak self] in self?.saying.offerTrash(RoomSystemSettings.trash) },
        signIn: { [weak self] in self?.signInHere(then: $0) }))

    /// A session's page was asked for by something outside the rooms screens (a notification, a menu).
    func showFromOutside(_ sessionPage: CoordinatorController.MainPage) {
        show(.recordings)   // Back from the recording goes there, wherever this was asked from
        switch sessionPage {
        case .detail(let path), .report(let path), .editor(let path): shelf.watchFolder(path)
        default: break
        }
    }

    // The open room.
    var openID: UUID? { visit.openID }
    var add: RoomAddPanel? { get { visit.state.add } set { visit.state.add = newValue } }
    /// Zoom's people and who is at the door, read on the clock's beat.
    var roster: [ZoomMeetingSDKClient.RosterEntry] = []
    var waiting: [(id: UInt32, name: String)] = []
    var door: RoomDoor { get { visit.state.door } set { visit.state.door = newValue } }
    var trouble: RoomTrouble { get { visit.state.trouble } set { visit.state.trouble = newValue } }
    var battery: RoomBattery { get { visit.state.battery } set { visit.state.battery = newValue } }
    var cameraName: (id: String, name: String) { get { visit.state.cameraName } set { visit.state.cameraName = newValue } }
    private var phone: RoomLater { get { visit.state.phone } set { visit.state.phone = newValue } }
    var person: String? { get { visit.state.person } set { visit.state.person = newValue } }
    var listSaved: (take: RoomSavedTake, file: URL, words: String)? { get { visit.listSaved } set { visit.listSaved = newValue } }
    private var largestFirst: Bool { get { visit.state.largestFirst } set { visit.state.largestFirst = newValue } }
    var linkCopied: Bool { get { visit.state.linkCopied } set { visit.state.linkCopied = newValue } }
    var lateVideo: RoomPeopleRules.LateVideo { get { visit.state.lateVideo } set { visit.state.lateVideo = newValue } }
    var usesCallVideo: Bool { get { visit.state.usesCallVideo } set { visit.state.usesCallVideo = newValue } }
    var recordingCardOpen: Bool { get { visit.state.recordingCardOpen } set { visit.state.recordingCardOpen = newValue } }
    lazy var laptops: RoomLaptops = makeLaptops()
    lazy var entrance: RoomEntrance = makeEntrance()
    lazy var panels: RoomPanels = makePanels()
    lazy var closer: RoomClosing = makeCloser()
    private lazy var linkPresses: RoomLinkPresses = {
        let made = RoomLinkPresses(engine: coordinator, visit: visit)
        made.say = { [weak self] in self?.saying.say($0) }
        made.copy = { [weak self] in self?.put($0) }
        made.redraw = { [weak self] in self?.objectWillChange.send(); self?.sync() }
        made.onList = { [weak self] in self.map { $0.openID == nil } ?? false }
        made.confirmNew = { RoomAskFirst.newLink.run() == 0 }
        return made
    }()
    lazy var lists: RoomListPresses = makeLists()
    lazy var setup: RoomSetupPresses = makeSetup()
    lazy var cameraAccess: RoomCameraAccess = {
        let made = RoomCameraAccess(coordinator: coordinator, visit: visit, permissions: permissions)
        made.willChange = { [weak self] in self?.objectWillChange.send() }
        made.redraw = { [weak self] in self?.sync() }
        made.started = { [weak self] in self?.roster = []; self?.waiting = [] }
        visit.life.own(made)
        return made
    }()
    lazy var bar: RoomBarPresses = makeBar()
    lazy var saying: RoomSaying = makeSaying()
    /// Emoji and raised hands (day 28).
    lazy var reacting: RoomReacting = {
        let made = RoomReacting(coordinator)
        visit.life.own(made)
        return made
    }()
    private lazy var questions: RoomQuestionPresses = {
        let made = RoomQuestionPresses(engine: coordinator, visit: visit)
        made.redraw = { [weak self] in self?.sync() }
        made.say = { [weak self] in self?.saying.say($0) }; made.sayUndo = { [weak self] in self?.saying.sayUndo($0, undo: $1) }
        return made
    }()
    lazy var past: RoomPastPresses = makePast()
    /// People’s pictures, in memory while the room is open.
    lazy var faces: RoomFaceLoader = {
        let made = RoomFaceLoader(coordinator: coordinator)
        made.changed = { [weak self] in self?.objectWillChange.send(); self?.sync() }
        visit.life.own(made)
        return made
    }()
    lazy var taking: RoomTaking = {
        let made = RoomTaking(engine: coordinator, visit: visit)
        made.redraw = { [weak self] in self?.sync() }
        made.shown = { [weak self] in self?.current }
        made.publishList = { [weak self] in self?.publishList() }
        made.hideList = { [weak self] in self?.shelf.hideList() }
        made.showWarningAgain = { [weak self] in self?.island.showAgain() ?? [] }
        made.watch = { [weak self] in self?.shelf.watch(justSaved: $0) }
        made.openSend = { [weak self] in self?.actions.openSend($0) }
        made.edit = { RoomsEditorDoor.shared.editing = $0.path }
        return made
    }()
    lazy var shareKept: LiveRoomShareKept = {
        let made = LiveRoomShareKept(coordinator, visit, redraw: { [unowned self] in sync() }, taken: { [unowned self] in audience.usedScreens }) { [unowned self] in actions }
        visit.life.own(made)
        return made
    }()
    /// Step 13: the bar while you share.
    let sharingBar = LiveRoomSharing()
    /// The room\u{2019}s news and questions, on the island at the top of the screen.
    let island = LiveRoomIsland()
    /// Step 20 C: the chat, in the card and its own window.
    lazy var chat: LiveRoomChat = {
        let made = LiveRoomChat(coordinator: coordinator); made.helpers = helpers.talk; made.presenters = helpers.presenters; made.ways.add(helpers.presenterFiles); helpers.serviceFiles.presenterTakes = { [weak desk = helpers.presenterFiles] in desk?.canSend(to: $0) == true }; made.ways.add(helpers.serviceFiles)
        made.changed = { [weak self] in self?.sync() }
        visit.life.own(made)
        made.roomFolded = { [weak self] in
            self?.page == .folded || MainWindow.current?.isMiniaturized == true
        }
        return made
    }()
    /// Day 4 B: the people in their own window.
    lazy var panelWindows: LiveRoomPanelWindows = {
        let made = LiveRoomPanelWindows()
        visit.life.own(made)
        made.changed = { [weak self] in self?.sync() }
        return made
    }()
    lazy var peopleWindow: LiveRoomPeopleWindow = {
        let made = LiveRoomPeopleWindow(coordinator: coordinator)
        visit.life.own(made)
        made.changed = { [weak self] in self?.sync() }
        return made
    }()
    /// Day 5: a separate recording layout and its panel.
    lazy var recordingView: LiveRoomRecordingView = {
        let made = LiveRoomRecordingView(coordinator: coordinator)
        visit.life.own(made)
        made.talking = { [weak self] in
            Set((self?.roster.filter(\.isTalking) ?? []).map { "zoom:\($0.id)" }).union(self?.coordinator.oneLinkTalking ?? [])
        }
        made.changed = { [weak self] in self?.sync() }; made.say = { [weak self] in self?.saying.say($0) }
        made.setup = { [weak self] in self?.library.room($0)?.setup ?? RoomSetup() }
        made.keep = { [weak self] id, change in self?.library.keep(id, change) }
        return made
    }()
    /// Guests are invited by email with the room's own link.
    private lazy var guestMail: LiveRoomGuestMail = makeGuestMail()

    /// Day 9: someone to help is invited by email.
    lazy var helpers: LiveRoomHelpers = {
        let made = LiveRoomHelpers(coordinator: coordinator)
        visit.life.own(made)
        made.read = { [weak self] in
            guard let self, let id = self.openID, let room = self.library.room(id) else { return nil }
            return (id, room.name, self.visit.state.helpers)
        }
        made.write = { [weak self] in self?.visit.state.helpers = $0 }
        made.changed = { [weak self] in self?.sync() }
        return made
    }()
    let closeGuard = RoomCloseGuard(); var presenterChat: RoomPresenterChat { helpers.presenters }
    private var menuOpen: Bool { get { visit.state.menuOpen } set { visit.state.menuOpen = newValue } }
    var notice: RoomPictureNotice? { get { visit.state.notice } set { visit.state.notice = newValue } }
    var toast: RoomToast? { get { visit.state.toast } set { visit.state.toast = newValue } }
    var saved: (take: RoomSavedTake, file: URL)? { get { visit.state.saved } set { visit.state.saved = newValue } }
    var cameras: [LocalDeviceResolver.Camera] = []
    var microphones: [LocalDeviceResolver.Microphone] = []
    var bag: Set<AnyCancellable> = []
    /// Night 2: keys, "Which window?", marks and microphone levels.
    lazy var controls: LiveRoomControls = {
        let made = LiveRoomControls()
        visit.life.own(made)
        made.redraw = { [weak self] in self?.sync() }
        made.say = { [weak self] text, button in self?.toast = RoomToast(text: text, button: button); self?.sync() }
        made.unsay = { [weak self] match in if let text = self?.toast?.text, match(text) { self?.toast = nil } }
        made.sharingStopped = { [weak self] in self?.sharingBar.youStopped() }
        return made
    }()
    private var clock: AnyCancellable?
    lazy var audience: LiveRoomAudience = makeAudience()

    static let notYet: Set<RoomExtra> = [.fold, .selfBubble, .sections, .invite, .schedule]

    private init(coordinator: CoordinatorController) {
        StartSteps.shared.reach("rooms begin")
        self.coordinator = coordinator
        visit = RoomVisit(engine: coordinator, library: RoomLibrary(folder: AppIdentity.supportFolder, firstName: RoomLibrary.firstRoomName(
            account: AccountStore.shared.profile.flatMap(AccountRules.hostName), user: NSFullUserName()),
            alsoFirstNames: [RoomLibrary.firstRoomName(user: NSFullUserName())]))
        visit.library.adoptSetups { RoomSetup.read($0, from: coordinator.defaults) }
        var first = visit.library.list
        first.hides = Self.notYet
        list = first
        StartSteps.shared.reach("rooms read")
        // What holds a piece of the open room is told when it goes. The lazy ones own themselves as they are made.
        visit.life.own(self)
        visit.life.own(sharingBar)
        followLife()
        linkRooms()
        listen()
        followPast()
        startWaits()
        StartSteps.shared.reach("rooms ready")
    }

    // MARK: Opening and closing

    lazy var ending = makeEnding()
    /// Not while a still is on its way into the list.
    func turnToRoom() { if !ending.holdsPage { page = .room } }
    func putCloseQuestionAway() { visit.state.closeAsked = false; visit.state.menuOpen = false; sharingBar.youStopped(); sync() }
    func turnToList() { past.close(); past.keeper.flush(); publishList(); withTransaction(\.disablesAnimations, true) { page = .rooms } }

    func close() { closer.close() }

    /// The closing\u{2019}s words on the list, its next room, and every window of the room put away (`RoomLife`).
    private func followLife() {
        let life = visit.life
        life.first = { work in DispatchQueue.main.async { MainActor.assumeIsolated(work) } }
        life.windowsGo = {
            RoomsStatusPanel.close()
            RoomsWindows.roomGone()
        }
        life.changed = { [weak self] in self?.publishList() }
        life.openNext = { [weak self] in self?.open($0) }
        RoomsWindows.roomIsGoing = { [weak life] in life?.isClosing == true }
    }

    func open(_ id: SavedRoom.ID) {
        if openID != nil {
            if openID == id { show(.room) }
            return
        }
        // Opened when the last one lets go of the engine; the list says so.
        if visit.life.holdsEngine { return visit.life.openWhenFree(id) }
        guard visit.open(id) else { return }
        ending.drop(); ending = makeEnding()
        setup.listSettingsID = nil
        past.close()
        page = .room
        roster = []; waiting = []
        panels.dropQuestion(); phonePairing = false
        saying.forget()
        shelf.hideList()
        readDevices()
        plugged = (Set(cameras.map(\.id)), Set(microphones.map(\.id)))
        permissions.readAgain()
        // A little room to move, so this wake-up can go with others.
        clock = Timer.publish(every: 0.5, tolerance: 0.1, on: .main, in: .common).autoconnect()
            .sink { [weak self] _ in
                self?.readCall()
                self?.coordinator.followRoomCallMute()
                self?.noticeLateVideo()
                if let self { self.controls.look(self.coordinator) }
                self?.sync()
            }
        cameraAccess.startEngine()
        RoomShortcuts.shared.roomOpened { [weak self] in self?.press($0, anywhere: true) }
    }

    /// What the store itself holds of a room that has gone. `RoomLife` tells every owner, this one among them.
    func roomGone() {
        RoomShortcuts.shared.roomClosed()
        shownHold = RoomShownHold()
        island.clear()
        // A sign-in asked for from this room's card puts nothing up in the next.
        signInWatch = nil
        phonePairing = false
        roster = []; waiting = []
        clock = nil
        PresenterRTC.shared.setLaptopScreen(nil)
        current = nil
        _ = confirms.follow(nil)
        page = .rooms
        publishList()
    }

    // MARK: Following the engine

    var plugged: (cameras: Set<String>, mics: Set<String>) = ([], [])

    /// A camera or microphone came or went. One of the room\u{2019}s that is back is used again.
    func devicesChanged() {
        LiveRoomDevices.shared.forget(); readDevices()
        let now = (cameras: Set(cameras.map(\.id)), mics: Set(microphones.map(\.id)))
        let new = (now.cameras.subtracting(plugged.cameras), now.mics.subtracting(plugged.mics))
        plugged = now
        bar.cameBack(cameras: new.0, mics: new.1)
    }

    var isUp: Bool { coordinator.roomFacts.isUp }

    func sync() {
        beat.run()
        noteEnergy()
    }

    private lazy var beat: RoomBeat = {
        let made = RoomBeat(engine: coordinator, visit: visit, laptops: laptops, entrance: entrance)
        made.draw = { [unowned self] in model($0) }
        made.access = { [unowned self] in (cameraAccess.access, permissions.answers.undetermined) }
        made.noRoom = { [weak self] in self?.faces.clear(); self?.publishList() }
        made.gone = { [weak self] in self?.closer.leave() }
        made.start = { [weak self] in self?.cameraAccess.startEngine() }
        made.say = { [weak self] in self?.saying.say($0) }
        made.sayBriefly = { [weak self] in self?.saying.sayBriefly($0) }
        made.ask = { [weak self] question, then in
            self?.panels.ask(question) { then(); self?.sync() }
        }
        made.readCall = { [weak self] in self?.readCall() }
        made.inCall = { [weak self] in self.map { $0.waiting.count + $0.roster.count } ?? 0 }
        made.callEnded = { [weak self] in self?.roster = []; self?.waiting = [] }
        made.helpersWaiting = { [weak self] in self?.helpers.isWaiting == true }
        made.followHelpers = { [weak self] in self?.helpers.follow(pageIsUp: $0) }
        made.page = { [weak self] in self?.page ?? .rooms }
        made.turnToRoom = { [weak self] in self?.turnToRoom() }
        made.publish = { [weak self] in self?.publish($0) }
        made.offersShare = { [unowned self] in shareKept.open($0) }
        return made
    }()

    // MARK: Only what is there (day 19)

    var shownHold = RoomShownHold()

    func keep(_ folder: URL) { visit.keep(folder) }

    func tookOne(_ file: URL) {
        Task { @MainActor [weak self] in
            let length = await CoordinatorController.playableSeconds(file)
            self?.taking.took(file, seconds: length)
        }
    }

    // MARK: Presses

    func show(_ page: RoomsPage) {
        menuOpen = false
        if largestFirst, !RoomShownRules.keepsLargestFirst(page) { (largestFirst, _) = (false, shelf.freed.drop()) }
        self.page = page
        sync()
    }

    func change(_ body: () -> Void) {
        body()
        sync()
    }

    /// Each area answers its own presses (`wire`); this only joins them.
    var actions: RoomActions {
        var a = RoomActions()
        a.showRecordings = { [weak self] in self?.show(.recordings) }
        a.showRoom = { [weak self] in self?.show(.room) }
        lists.wire(&a)
        closer.wire(&a)
        saying.wire(&a)
        linkPresses.wire(&a)
        bar.wire(&a)
        shareKept.wire(&a)
        wireCallEnd(&a)
        taking.wire(&a)
        wireSignIn(&a)
        // After `saying`: it adds to the message's button.
        controls.wire(&a, coordinator, share: { [weak self] in self?.laptops.forget() })
        LiveRoomDrawing.wire(&a, coordinator)
        questions.wire(&a)
        past.wire(&a)
        entrance.wire(&a)
        chat.wire(&a)
        peopleWindow.wire(&a)
        recordingView.wire(&a)
        helpers.wire(&a)
        // After the helpers: it takes the rows that are guests.
        guestMail.wire(&a)
        a.audience = audience.actions
        laptops.wire(&a)
        panelWindows.wire(&a)
        setup.wire(&a)
        audience.wireNext(&a, setup)
        shelf.fill(&a)
        panels.wire(&a)
        reacting.wire(&a, saying)
        // Last, over every way in: a panel with a window of its own is only ever there.
        return a.keepingOut(folded: { [weak self] in self?.sharingBar.isBar == true }) { [weak self] in self?.current?.isOut($0) == true }
    }

    // MARK: - Settings and first run (W-settings)

    var askingAccess: Bool { cameraAccess.access == .card }
    func allowAccess() { cameraAccess.allow() }
    /// What was asked for on the Settings page from outside.
    @Published var settingsPart: RoomsSettingsPart?
    private var settingsFrom = RoomsPage.rooms
    /// Waiting for a sign-in that was asked for from a card (`signInHere`).
    var signInWatch: AnyCancellable?

    /// The Settings page, over whatever is up: a room, its share and its recording carry on.
    func showSettings(_ part: RoomsSettingsPart? = nil) {
        signInWatch = nil
        if page != .settings { settingsFrom = page }
        settingsPart = part
        show(.settings)
        keepPicture()
    }

    func leaveSettings() {
        signInWatch = nil
        settingsPart = nil
        show(RoomPeopleRules.afterSettings(from: settingsFrom, roomOpen: openID != nil))
        keepPicture()
    }

    /// The page that leaves takes the picture's viewer with it, after the new one asked: asked again once it has gone.
    private func keepPicture() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
            guard let self, self.openID != nil, self.page == .room || self.page == .settings else { return }
            self.coordinator.setProgramViewer(.console, present: true)
        }
    }

    func put(_ link: String) {
        roomsCopy(link)
    }

}

/// A link or a code, put where Paste finds it.
func roomsCopy(_ text: String) {
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setString(text, forType: .string)
}
