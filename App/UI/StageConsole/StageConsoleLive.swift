//
//  StageConsoleLive.swift
//  Greenroom
//
//  The Stage console's live side (docs/specs/stage-mode.md S10): reads the coordinator, the presentation and the
//  questions session into one `StageConsoleModel`, and turns each press into the coordinator's existing action. It adds no
//  decision of its own (those are in `StageConsoleRules` and the panels' rules); it only polls what has no publisher: the
//  meters (ten times a second).
//
//  One `StageConsoleFeed` serves the console's three live views: the sidebar column (`StageConsoleSidebarLive`), the
//  page (`StageConsolePage`, with the bottom bar). ContentView holds the feed without
//  observing it, so the window does not redraw ten times a second; each live view does.
//
import AppKit
import AVFoundation
import Combine
import SwiftUI

@MainActor
final class StageConsoleFeed: ObservableObject {
    let coordinator: CoordinatorController
    private let presentation = PresentationFeed.shared
    private let questions = QuestionsService.shared
    private let presenterLink = PresenterRTC.shared
    private let notes = SessionNotes.shared
    private let shortcuts = ShortcutStore.shared
    private let slides = OwnSlides.shared

    private(set) var cameras: [LocalDeviceResolver.Camera] = []
    private(set) var microphones: [LocalDeviceResolver.Microphone] = []
    private(set) var levels: [String: Double] = [:]
    private(set) var capNote: String?
    /// The "add a phone" sheet (the same one Home's camera pop-out opens).
    @Published var phonePairing = false

    private var bag: Set<AnyCancellable> = []
    private let localChanges = PassthroughSubject<Void, Never>()

    /// Everything the model reads, as one signal (the meters' 10 Hz ticks are not in it): the console redraws on it, and the
    /// co-host service publishes its snapshot on it (docs/specs/stage-cohost.md C1.3: one source of truth).
    let changes: AnyPublisher<Void, Never>

    init(coordinator: CoordinatorController) {
        self.coordinator = coordinator
        changes = Publishers.MergeMany([
            coordinator.objectWillChange.map { _ in () }.eraseToAnyPublisher(),
            presentation.objectWillChange.map { _ in () }.eraseToAnyPublisher(),
            questions.objectWillChange.map { _ in () }.eraseToAnyPublisher(),
            presenterLink.objectWillChange.map { _ in () }.eraseToAnyPublisher(),
            notes.objectWillChange.map { _ in () }.eraseToAnyPublisher(),
            shortcuts.objectWillChange.map { _ in () }.eraseToAnyPublisher(),
            slides.objectWillChange.map { _ in () }.eraseToAnyPublisher(),
            CoHostService.shared.objectWillChange.map { _ in () }.eraseToAnyPublisher(),
            HopProjector.shared.objectWillChange.map { _ in () }.eraseToAnyPublisher(),
            CrewLink.shared.objectWillChange.map { _ in () }.eraseToAnyPublisher(),
            coordinator.wifiCamera.objectWillChange.map { _ in () }.eraseToAnyPublisher(),
            localChanges.eraseToAnyPublisher(),
        ])
        .receive(on: DispatchQueue.main)
        .eraseToAnyPublisher()
        changes.sink { [weak self] in self?.objectWillChange.send() }.store(in: &bag)
        // The presenter card's live picture redraws the console when a new one is made (about every 3 s).
        PresenterThumbnail.shared.$image.dropFirst().sink { [weak self] _ in self?.localChanges.send() }.store(in: &bag)
        CoHostService.shared.$sectionNow.dropFirst().sink { [weak self] _ in self?.localChanges.send() }.store(in: &bag)
        CoHostService.shared.$sectionQueued.dropFirst().sink { [weak self] _ in self?.localChanges.send() }.store(in: &bag)
        PresenterTiles.shared.$images.dropFirst().sink { [weak self] _ in self?.localChanges.send() }.store(in: &bag)
        // The cameras list is the Record list: a paired phone that appears, connects, drops or is removed, and a camera that is
        // plugged in or unplugged, redraw it (the list was only read when the page opened, so a new phone never showed).
        coordinator.wifiCamera.$state.map(\.devices).removeDuplicates()
            .sink { [weak self] _ in self?.refreshDevices() }.store(in: &bag)
        for name in [AVCaptureDevice.wasConnectedNotification, AVCaptureDevice.wasDisconnectedNotification] {
            NotificationCenter.default.publisher(for: name)
                .sink { [weak self] _ in self?.refreshDevices() }.store(in: &bag)
        }
    }

    // MARK: The model

    private var phase: PresentationRules.Phase {
        presentation.presenterPhase(link: presenterLink.link)
    }

    /// The toolbar's second line.
    var subtitle: String {
        StageConsoleRules.subtitle(sessionName: coordinator.className, questionsOpen: questions.sessionStarted)
    }

    func model() -> StageConsoleModel {
        var m = StageConsoleModel()
        let bindings = shortcuts.shownBindings   // R116: only keys that work
        let coordinator = self.coordinator
        m.sessionName = coordinator.className
        m.recording = coordinator.isRecording
        m.countingDown = coordinator.recordingCountdown != nil
        m.saving = coordinator.isSavingRecording
        m.sessionStarted = questions.sessionStarted
        m.paused = coordinator.isRecordingPaused
        m.elapsed = { coordinator.recordingElapsed(at: $0) }
        m.takeBusy = coordinator.takeBusy
        let roomCall = coordinator.roomIsOpen && coordinator.roomIsCall
        if coordinator.exitAsk == .stopTake || coordinator.exitAsk == .stopStageTake
            || (roomCall && coordinator.exitAsk == .stopRecording) {
            m.endAsk = .init(kind: coordinator.exitAsk == .stopTake ? .endSession : .stopRecording, title: coordinator.exitAskTitle, keep: coordinator.exitAskKeep, confirm: coordinator.exitAskConfirm,
                             detail: coordinator.exitAskDetail, startedAt: coordinator.exitAskStartedAt,
                             timeout: coordinator.exitAskTimeout)
        }
        m.pauseHelp = MeetingBarModel.help(m.paused ? "Resume Recording" : "Pause Recording", .togglePause, bindings)
        m.endHelp = MeetingBarModel.help("End the session", .endSession, bindings)
        m.recordHelp = MeetingBarModel.help(StageSessionRules.recordTitle, .toggleRecording, bindings)
        m.phase = phase
        m.code = questions.code
        m.teamCode = QuestionsRules.shownTeamCode(code: questions.code, teamCode: questions.teamCode)
        m.knock = StageKnockRules.presenters(presenterLink.knocks).first
        m.hopKnock = StageKnockRules.hopDevices(presenterLink.knocks).first
        m.hopPlace = HopProjector.shared.place
        m.hopLink = HopProjector.shared.link
        m.roomDisplay = coordinator.roomDisplayState
        m.projectorWindowOpen = RoomScreen.isOpen
        m.hopCode = questions.teamCode ?? questions.code

        m.layoutCards = roomCall ? [] : coordinator.stageLayoutCards   // S15.8, S17: layouts follow what is on stage
        m.layoutEdited = coordinator.stageLayoutIsEdited
        m.screenOn = coordinator.stageLayoutState.screenOn
        m.arrangeItems = coordinator.stageArrangeItems()
        m.slideCards = OwnSlideRules.cards(slides.items, onAir: slides.onAir,
                                           presenters: HotSwitchRules.tiles(presenterLink.presenters, onAir: presenterLink.onAirSlot),
                                           presenterOnAir: presenterLink.onAirSlot)
        m.presenterImages = PresenterTiles.shared.images
        m.knockAllowTitle = HotSwitchRules.allowTitle(place: HopProjector.shared.place, occupied: Set(presenterLink.presenters.map(\.slot)))
        m.switchHint = HotSwitchRules.laptopHint(place: HopProjector.shared.place, presenterCount: presenterLink.presenters.count)
        m.knockAllowBlock = presenterLink.slotForNextAllow == nil ? HotSwitchRules.fullReason : nil
        m.slideThumbnails = slides.thumbnails
        m.presenterThumbnail = PresenterThumbnail.shared.image
        m.cameraShape = coordinator.recordingCameraShape
        m.sections = SectionConsoleState(now: CoHostService.shared.sectionNow, since: CoHostService.shared.sectionStartMs,
                                         presenters: presenterLink.presenters.map { SectionRules.Presenter(slot: $0.slot, name: $0.name) }, recording: coordinator.isRecording,
                                         queued: CoHostService.shared.sectionQueued?.name,
                                         autoStart: SectionSettings.autoStart)

        m.showJoinCard = questions.showJoinCard
        m.shownQuestion = questions.shown
        m.shownByLine = questions.shownByLine
        m.joinCardByLine = questions.joinCardByLine
        m.slotNote = questions.slotNote

        m.questions = questions.questions
        m.moments = questions.moments
        m.everyoneSees = questions.everyoneSees
        m.questionsProblem = questions.problem
        m.hasQuestionsLink = questions.joinLink != nil
        m.presenterRoomLine = PresentationFeed.shared.roomScreenLine   // audience screen mode
        m.questionsNote = PresentationFeed.shared.cardNote(screenInShot: OwnerShareFollowRules.showsScreen(coordinator.shot))   // S9.9

        m.noteStamp = notes.stampLabel
        m.notesSaved = notes.notes.count
        m.notesBlock = NotesRules.block(coordinator.recordingPhase, tookBefore: CoHostService.shared.takesSoFar > 0)
        m.noteLines = notes.notes.sorted { $0.markedAt < $1.markedAt }.suffix(60).map { NoteByline.line(for: $0, live: true) }
        CrewLink.shared.use(folder: coordinator.sessionFolder)
        m.messages = CrewLink.shared.state(people: CoHostService.shared.panel.people, peopleKnown: CoHostService.shared.panel.ready)
        m.clip = coordinator.clipAvailability

        let share = coordinator.shareTarget
        m.presentation = StageConsoleRules.presentationTile(phase, isSource: share.kind == .presentation)
        let sources = coordinator.recordCameraSources(from: cameras)
        m.cameras = StageConsoleRules.cameraTiles(
            sources: sources,
            selected: RecordCameraRules.selected(coordinator.cameraModeState, off: coordinator.cameraIsOff))
        m.cameraNote = capNote
        m.addressNote = coordinator.wifiCamera.state.addressChanged ? NetworkChangeRules.phoneAddressChangedLine : nil
        m.presenterConnected = StageConsoleRules.presenterConnected(phase, link: presenterLink.link)
        m.presenterStats = PresenterVideoMonitor.shared.quality.map { q in
            PresenterCardRules.line(PresenterCardRules.facts(q, verdict: PresenterVideoMonitor.shared.verdict,
                                                             sharp: PresenterVideoMonitor.shared.sharp, connectionLine: nil))
        }

        m.sounds = soundRows()
        m.levels = levels
        m.microphones = microphones.map { ($0.id, $0.name) }
        m.micSelection = coordinator.micDeviceUID
        m.micName = LookSummary.microphoneText(uid: coordinator.micDeviceUID, microphones: microphones,
                                               system: AVCaptureDevice.default(for: .audio)?.localizedName)
        m.projector = coordinator.projectorButton
        m.cohost = CoHostService.shared.panel
        m.actions = actions
        return m
    }

    /// Whether the Mac's sound is switched on (the take records it only when `recordsMacSound` too).
    var macSoundSetting: Bool { coordinator.recordSystemAudio }
    var questionsLink: String? { questions.joinLink }

    /// The console's one set of presses: the buttons call these, and so does every co-host's action (CoHostService).
    var actions: StageConsoleActions {
        let coordinator = self.coordinator
        var a = StageConsoleActions()
        a.togglePause = { coordinator.togglePauseRecording() }
        a.end = { coordinator.requestEnd(.endSession, from: .stageConsole) }
        a.record = {
            // A room with guests records its call (Greenroom Rooms); the Stage takes its own.
            if coordinator.roomIsOpen && coordinator.roomIsCall {
                if !coordinator.isRecording { coordinator.toggleRecording(from: .stageConsole) }
            } else {
                coordinator.startStageTake()
            }
        }
        a.stopRecording = { coordinator.requestEnd(.stopRecording, from: .stageConsole) }
        a.keepRecording = { coordinator.disarmExit() }
        a.pickLayout = { coordinator.chooseStageLayout($0) }
        a.moveBox = { id, rect in coordinator.setStagePiece(id: id, rect: rect) }
        a.resetLayout = { coordinator.resetStageLayout() }
        a.setScreenOn = { coordinator.setStageScreenOn($0) }
        a.pickSlide = { coordinator.pickOwnSlide($0) }
        a.removeSlide = { coordinator.removeOwnSlide($0) }
        a.dropSlides = { OwnSlides.shared.add($0) }
        a.addSlide = { Self.chooseSlideFiles() }
        a.toggleCamera = { [weak self] uid in
            self?.capNote = nil
            if case .full(let note) = coordinator.tapRecordCamera(uid) { withAnimation { self?.capNote = note } }
            self?.objectWillChange.send()
            self?.localChanges.send()
        }
        a.addCamera = { [weak self] in
            guard let self else { return }
            self.phonePairing = true
        }
        a.usePresentation = { [weak self] in coordinator.clearOwnSlide(); self?.pickSource(.presentation) }
        a.stopPresenting = { PresentationFeed.shared.clearDeck() }
        a.removePresenter = { PresenterRTC.shared.removePresenter() }
        a.removePresenterSlot = { PresenterRTC.shared.removePresenter(slot: $0) }
        a.goToSlide = { slide in DispatchQueue.global(qos: .userInitiated).async { PresentationFeed.shared.goTo(slide: slide) } }
        a.setJoinCard = { QuestionsService.shared.showJoinCard = $0 }
        a.clearQuestion = { QuestionsService.shared.clear() }
        a.perform = { QuestionsService.shared.perform($0, on: $1) }
        a.startFresh = { QuestionsService.shared.startFresh() }
        a.allowKnock = { PresenterRTC.shared.allow($0) }
        a.declineKnock = { PresenterRTC.shared.decline($0) }
        a.copyQuestionsLink = {
            guard let link = QuestionsService.shared.joinLink else { return }
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(link, forType: .string)
        }
        a.pickMic = { uid in
            coordinator.micDeviceUID = uid
            coordinator.previewCamerasChanged()
        }
        a.setMacSound = { coordinator.recordSystemAudio = $0 }
        a.commitNote = { SessionNotes.shared.commit() }
        a.sendMessage = { id, text in await CrewLink.shared.send(to: id, text: text) }
        a.markMessagesRead = { CrewLink.shared.markRead($0) }
        a.reactToNote = { id, reaction, on in await CrewLink.shared.react(note: id, reaction: reaction, on: on) }
        a.toggleProjector = { coordinator.toggleProjector() }
        a.setProjectorPlace = { coordinator.chooseRoomScreen($0) }
        a.removeHop = { HopProjector.shared.remove() }
        a.clip = { minutes in await coordinator.clip(minutes: minutes) }
        a.addQuestion = { text in Task { @MainActor in await QuestionsService.shared.addQuestion(text) } }
        a.replyToQuestion = { id, text in Task { @MainActor in await QuestionsService.shared.reply(to: id, text) } }
        a.editQuestion = { id, text in Task { @MainActor in await QuestionsService.shared.editQuestion(id: id, text: text) } }
        a.setEveryoneSees = { on in Task { @MainActor in await QuestionsService.shared.setEveryoneSees(on) } }
        a.cohostAllow = { CoHostService.shared.admit($0, allow: true) }
        a.cohostDecline = { CoHostService.shared.admit($0, allow: false) }
        a.cohostRemove = { CoHostService.shared.remove($0) }
        a.cohostAllowAsOperator = { CoHostService.shared.admit($0, allow: true, makeOperator: true) }
        a.cohostSetRole = { CoHostService.shared.setRole($0, role: $1) }
        a.cohostSetOwnerControl = { CoHostService.shared.setOwnerControl($0) }
        a.newTeamCode = { QuestionsService.shared.newCode() }
        a.newSection = { [weak self] name, slot in coordinator.newSection(named: name, slot: slot); self?.localChanges.send() }
        a.setAutoSection = { [weak self] in SectionSettings.autoStart = $0; self?.localChanges.send() }
        return a
    }

    /// S15: the Add slide button: pictures and PDFs, several at once. The picker is the system's open panel.
    private static func chooseSlideFiles() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.png, .jpeg, .heic, .pdf]
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.message = "Choose pictures or a PDF. A PDF becomes one slide per page."
        panel.prompt = OwnSlideRules.addTitle
        panel.begin { response in
            if response == .OK { OwnSlides.shared.add(panel.urls) }
        }
    }

    /// The Screen pop-out's tile press: the one decision (`SharePopoutRules.applying`).
    private func pickSource(_ tile: ScreenPanelRules.Tile) {
        guard let next = SharePopoutRules.applying(tile, to: coordinator.shareTarget),
              next.kind != coordinator.shareTarget.kind else { return }
        coordinator.shareTarget = next
    }

    // MARK: Polling

    func refreshDevices() {
        cameras = LocalDeviceResolver.availableCamerasWithPaired()
        microphones = LocalDeviceResolver.availableMicrophones()
        objectWillChange.send()
        localChanges.send()
    }

    /// Where a meter is aiming now, 0...1, from the coordinator's one level source (`liveMicLevelDB`), which keeps the
    /// microphone open while read: it moves before Record and while a take is paused (a sound check). The page smooths
    /// it; the co-host service sends it as it is.
    func meterTarget(_ kind: StageConsoleRules.SoundRow.Kind) -> Double {
        switch kind {
        case .microphone: return LiveLevelRules.target(db: coordinator.liveMicLevelDB())
        case .macSound: return LiveLevelRules.target(db: coordinator.liveMacSoundLevelDB())
        case .phoneMic: return LiveLevelRules.target(db: coordinator.wifiCamera.phoneMic()?.levelDB)   // R122: the same one source, the phone's own
        }
    }

    /// The sound rows now: the microphone, the Mac's sound where recorded, the Wi-Fi phone's microphone while it sends (R122).
    func soundRows() -> [StageConsoleRules.SoundRow] {
        StageConsoleRules.soundRows(recordsMacSound: coordinator.recordsMacSound, phoneMic: coordinator.wifiCamera.phoneMic()?.name)
    }

    /// The meters, ten times a second while the page is up.
    func poll() {
        var next: [String: Double] = [:]
        for row in soundRows() {
            next[row.id] = StageConsoleRules.smoothed(previous: levels[row.id] ?? 0, target: meterTarget(row.kind))
        }
        if next != levels { levels = next; objectWillChange.send() }
    }
}

// MARK: - The three live views

/// The sidebar column's content while the console page is up.
struct StageConsoleSidebarLive: View {
    @ObservedObject var feed: StageConsoleFeed

    var body: some View {
        StageConsoleSidebar(model: feed.model())
            .navigationSplitViewColumnWidth(min: StageConsoleRules.sidebarWidth.lowerBound,
                                            ideal: StageConsoleRules.sidebarIdeal,
                                            max: StageConsoleRules.sidebarWidth.upperBound)
    }
}

/// The page itself: the program, the layouts, the questions and the notes, and the bar of controls along the bottom.
struct StageConsolePage: View {
    @ObservedObject var feed: StageConsoleFeed
    @ObservedObject private var notes = SessionNotes.shared

    private let tick = Timer.publish(every: 0.1, on: .main, in: .common).autoconnect()

    var body: some View {
        let model = feed.model()
        VStack(spacing: 0) {
            StageConsoleContent(model: model, program: feed.coordinator.consolePreview.feed,
                                draft: Binding(get: { notes.draft }, set: { notes.draft = $0 }))
            StageConsoleBar(model: model)   // S10.9: the labelled controls along the bottom
        }
            .onAppear {
                OwnSlides.shared.loadIfNeeded()
                feed.refreshDevices()
                feed.coordinator.setProgramViewer(.console, present: true)
                notes.setInConsole(true)
                PresenterThumbnail.shared.want("console", true)
                PresenterTiles.shared.want("console", true)
            }
            .onDisappear {
                feed.coordinator.setProgramViewer(.console, present: false)
                notes.setInConsole(false)
                PresenterThumbnail.shared.want("console", false)
                PresenterTiles.shared.want("console", false)
            }
            .onReceive(tick) { _ in feed.poll() }
            .phonePairingSheet(isPresented: $feed.phonePairing, coordinator: feed.coordinator)
    }
}
