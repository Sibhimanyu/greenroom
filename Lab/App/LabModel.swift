//
//  LabModel.swift
//
//  What the app shows (docs/specs/lab-machines.md): the Machines grid or Sessions in the main window, how the grid is
//  arranged and what is selected, the fleet (`LabControlRoomModel`, which outlives the windows so a recording does too) and
//  the sessions found on disk. A launch-time pass finishes any take a crash left.
//
import Foundation
import AppKit
import Combine
import SwiftUI

/// The main window's three places. Admin is a lab's owner's and admins' only.
enum LabTab: String, CaseIterable, Identifiable {
    case today, recordings, admin
    var id: String { rawValue }
    var title: String {
        switch self {
        case .today: return "Today"
        case .recordings: return "Recordings"
        case .admin: return "Admin"
        }
    }
}

/// The main window's sheets for labs, bookings and paired laptops.
enum LabAppSheet: Identifiable, Equatable {
    case book(String?), cancelBooking(request: String, booking: String, what: String), cancelRequest(LabMyBooking), refuse(String), leaveLab
    /// The laptops paired with this Mac by code (LA14).
    case paired
    case start([LabStartLaptop])
    /// It is about the chosen lab, so it closes when that lab goes.
    var isOfTheLab: Bool {
        switch self {
        case .book, .cancelBooking, .cancelRequest, .leaveLab, .start: return true
        case .refuse, .paired: return false
        }
    }
    var id: String {
        switch self {
        case .book: return "book"
        case .cancelBooking: return "cancelBooking"
        case .paired: return "paired"
        case .cancelRequest: return "cancel"
        case .refuse: return "refuse"
        case .leaveLab: return "leave"
        case .start: return "start"
        }
    }
}

/// Settings' recording option.
enum LabRecordingPrefs {
    static let recordCamera = "labRecordCamera"
    static let recordMic = "labRecordMic"
    static func options(_ defaults: UserDefaults = .standard) -> LabSessionOptions {
        let camera = defaults.object(forKey: recordCamera) as? Bool ?? true
        return LabSessionOptions(recordCamera: camera, recordMic: defaults.object(forKey: recordMic) as? Bool ?? true)
    }
}

@MainActor
final class LabModel: ObservableObject {
    @Published var tab: LabTab = .today { didSet { publishVisibility() } }
    @Published var sheet: LabAppSheet?
    /// The Admin page to open next ("Open laptops").
    @Published var adminGoTo: LabAdminTab?
    /// The session's one owner (`LabLiveSession`).
    let live: LabLiveSession
    /// The laptop the session window shows.
    var shownMachine: String? { get { live.shown } set { live.shown = newValue } }
    /// The running session's name, for "Live now".
    var liveName: String { laptops.snapshot?.name ?? live.name(recorded: fleet.session?.title) }
    /// The toolbar search (recordings).
    @Published var search = ""
    /// The server's side of the Recordings place.
    private(set) lazy var recordings: LabRecordingsStore = {
        let store = LabRecordingsStore(cloud: cloud)
        store.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }.store(in: &bag)
        return store
    }()
    /// The row of a WorkDrive recording being watched (a session on this Mac is `openSession`).
    @Published var openCloud: String?
    @Published var selection = Set<String>()
    @Published var arrangement: LabArrangement { didSet { if arrangement != oldValue { save() } } }
    /// "Not now" on the ready-to-pair banner.
    @Published var dismissedPairing = Set<String>()
    /// A session just moved to the Trash, with what Undo needs.
    @Published private(set) var trashed: LabTrashedSession?
    @Published private(set) var sessions: [LabSessionSummary] = []
    /// The session being looked at, nil for the Sessions grid.
    @Published var openSession: LabSessionSummary? { didSet { publishVisibility() } }
    /// News for the Today page: how long it stays is `LabNoticeBoard`'s.
    @Published private(set) var noticeBoard = LabNoticeBoard()
    var notice: String? {
        get { noticeBoard.text }
        set {
            guard let newValue else { return noticeBoard.clear() }
            noticeBoard.say(newValue, now: LabTakeClock.hostNow())
            LabAnnounce.post(newValue)
            watchNotice()
        }
    }
    private var noticeWatch: Task<Void, Never>?

    func hoverNotice(_ over: Bool) { noticeBoard.hovered = over }

    private func watchNotice() {
        guard noticeWatch == nil else { return }
        noticeWatch = Task { [weak self] in
            while self?.noticeBoard.text != nil {
                try? await Task.sleep(nanoseconds: 500_000_000)
                self?.noticeBoard.tick(now: LabTakeClock.hostNow()) { _ in true }
            }
            self?.noticeWatch = nil
        }
    }

    let hub: LabDeviceHub
    let fleet: LabControlRoomModel
    /// The Greenroom account, uploads and sharing (docs/specs/lab-web.md).
    let cloud: LabCloud
    /// Sessions on the lab's laptops without a pairing code (CR39); the screens observe it.
    let laptops: LabLaptopSessions
    /// The labs of this account, their laptops and my bookings.
    let labs: LabLabsStore
    private let sessionStore: LabSessionStore
    private var mainWindowVisible = false
    /// The card menus' and action bar's commands, their sheets and the result toast.
    private(set) lazy var actions = LabActions(hub: hub, fleet: fleet)

    private var bag = Set<AnyCancellable>()
    private static let arrangementKey = "labMachinesArrangement"

    /// `preview`: off-screen renders, whose fleet is filled by hand (`LabControlRoomModel.applyPreview`).
    init(hub: LabDeviceHub? = nil, sessionStore: LabSessionStore = LabSessionStore(), cloud: LabCloud? = nil, preview: Bool = false) {
        let hub = hub ?? LabDeviceHub(thisMac: .bundled())
        self.hub = hub
        self.sessionStore = sessionStore
        self.cloud = cloud ?? .live()
        self.laptops = LabLaptopSessions(account: self.cloud.account, hub: hub)
        self.labs = LabLabsStore(account: self.cloud.account)
        self.live = LabLiveSession(connections: laptops)
        self.fleet = LabControlRoomModel(hub: hub, store: sessionStore, preview: preview, options: { LabRecordingPrefs.options() })
        laptops.onLeaving = { [weak fleet] id, why in fleet?.laptopLeaving(id, why) }
        hub.inUse = { [weak fleet] id in fleet.map { f in MainActor.assumeIsolated { f.isTaking(id) } } ?? false }
        fleet.savedOnLaptop = { [weak laptops] id in laptops.map { l in MainActor.assumeIsolated { l.records(id) } } ?? false }
        fleet.laptopCard = { [weak fleet] tile, state in
            guard let fleet else { return AnyView(EmptyView()) }
            return AnyView(LabFullScreenLaptop(model: fleet, tile: tile, state: state).labBase())
        }
        fleet.labSections = { [weak laptops] tile in
            MainActor.assumeIsolated {
                let row = tile.id
                guard let laptops, laptops.records(row), let laptop = laptops.laptopID(row) else { return nil }
                let recording = laptops.$snapshot.map { s in s?.laptops.contains { $0.laptop == laptop && ($0.rec?.state ?? "off") != "off" } == true }
                    .removeDuplicates().eraseToAnyPublisher()
                return (AnyView(LabLiveFullScreenBar(sessions: laptops, row: row)), recording)
            }
        }
        fleet.onTakeSaved = { LabTranscriptQueue.shared.enqueue(takeName: $0, session: $1, deviceFolders: $2) }
        self.arrangement = (UserDefaults.standard.data(forKey: Self.arrangementKey))
            .flatMap { try? JSONDecoder().decode(LabArrangement.self, from: $0) } ?? LabArrangement()
        fleet.bookingEnds = { [weak self] id in MainActor.assumeIsolated { self?.bookingEnds(id) } }
        live.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }.store(in: &bag)
        reloadSessions()
        labs.onGone = { [weak self] name in self?.labGone(name) }
        // The grid and the menu bar follow the hub and the fleet (not the 10 Hz clock: that is read where it is shown).
        hub.objectWillChange.sink { [weak self] _ in DispatchQueue.main.async { self?.objectWillChange.send() } }.store(in: &bag)
        fleet.take.$state.removeDuplicates().sink { [weak self] state in
            // Uploads stop before anything records, and go on after.
            self?.cloud.uploads.setRecording(state != .idle)
            DispatchQueue.main.async { self?.objectWillChange.send() }
        }.store(in: &bag)
        fleet.$tiles.sink { [weak self] tiles in
            DispatchQueue.main.async { self?.selection.formIntersection(tiles.map(\.id)); self?.objectWillChange.send() }
        }.store(in: &bag)
        fleet.take.$session.compactMap { $0 }.sink { [weak self] session in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.nameSession(session) } }
        }.store(in: &bag)
        fleet.take.$lastSaved.compactMap { $0 }.sink { [weak self] _ in
            DispatchQueue.main.async { self?.reloadSessions() }
        }.store(in: &bag)
        fleet.open()
        LabNewbieService(fleet: fleet).connect(to: .shared)   // Newbie's screens, and its engine (R53)
        // A take the app never got to end (a crash, a power cut) is finished at launch (R26).
        let root = sessionStore.root
        Task { [laptops] in await laptops.refresh() }
        Task { [weak self] in
            let recovered = await LabCrashRecovery.run(root: root)
            // After recovery, so a resumed upload reads finished files.
            self?.cloud.start()
            guard !recovered.isEmpty, let self else { return }
            self.notice = recovered.count == 1 ? "A take that was cut short was recovered." : "\(recovered.count) takes that were cut short were recovered."
            self.reloadSessions()
        }
    }

    private func save() {
        if let data = try? JSONEncoder().encode(arrangement) { UserDefaults.standard.set(data, forKey: Self.arrangementKey) }
    }

    /// The main window came on screen or left it: the grid's previews run only while it can be seen.
    func setMainWindowVisible(_ visible: Bool) {
        mainWindowVisible = visible
        publishVisibility()
    }

    /// The chosen lab is no longer there (deleted, or not mine any more): its page gives way to Today, with one line.
    private func labGone(_ name: String) {
        if tab == .admin { tab = .today }
        if sheet?.isOfTheLab == true { sheet = nil }
        notice = LabLaptopsRules.goneLine(name)
    }

    private func publishVisibility() {
        let showing = mainWindowVisible && tab == .today
        if showing { hub.devicesOpened() }
        fleet.setGridVisible(showing)
    }

    // MARK: The session (drawings 11 to 17)

    func startSession(name: String, website: String, ids: [String], crew: [LabCrewInvite] = []) {
        live.start(name: name, website: website, ids: ids, crew: crew)
    }

    /// "Design lab · hosted by Ada", under the session's name.
    func sessionHost() -> String {
        [laptops.snapshot?.lab ?? labs.current?.name, (laptops.snapshot?.host.name ?? cloud.account.profile?.name).map { "hosted by \($0)" }].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " \u{00B7} ")
    }

    /// "Checkout test · Design lab".
    func sessionSubtitle() -> String { live.title(recorded: fleet.session?.title, lab: labs.current?.name) }

    private func nameSession(_ session: LabSessionSummary) {
        guard let name = live.claimName() else { return }
        if sessionStore.rename(session.folderName, to: name) { reloadSessions() }
    }

    /// What is wrong with the session's website on this laptop, nil when it has none or it is open (CR44).
    func websiteProblem(_ id: String) -> String? {
        let test = fleet.web.tests[id]
        return LabSessionRailRules.website(wanted: test != nil || live.wantsWebsite(on: id),
                                           open: test?.state == .open, line: test == nil ? nil : fleet.web.line(id))
    }

    func openPendingWebsite(on id: String) {
        let refused = live.openWebsite(on: id, canOpen: fleet.web.openBlockReason([id]) == nil) { fleet.web.open($0, on: [id]).first }
        if let refused { notice = refused }
    }

    /// The lab's id of the laptop behind a hub id.
    func labLaptopID(_ id: String) -> String? { laptops.rows.first { $0.id == id }?.lab?.laptop }

    /// When my time on this laptop is over, in ms.
    func bookingEnds(_ id: String) -> Double? {
        guard let row = laptops.rows.first(where: { $0.id == id }), let lab = row.lab else { return nil }
        let now = LabLaptopsRules.milliseconds(Date())
        if let span = LabLaptopsRules.current(labs.allSpans, now: now).first(where: { $0.laptops.contains(lab.laptop) }) { return span.ends }
        return lab.until > 0 ? lab.until : nil
    }

    func noteUsed(_ id: String) { arrangement.lastUsed[id] = Date().timeIntervalSince1970 }

    /// Records here what this Mac records, and orders the lab's laptops to record themselves (CR46).
    func record(_ ids: [String]) {
        ids.forEach(noteUsed)
        let theirs = ids.filter(laptops.records), mine = ids.filter { !laptops.records($0) }
        if !mine.isEmpty { fleet.record(mine) }
        let server = theirs.compactMap(laptops.laptopID)
        if !server.isEmpty {
            let options = LabRecordingPrefs.options()
            Task { await laptops.record(server, on: true, camera: options.recordCamera, microphone: options.recordMic) }
        }
    }

    /// Record all: what this Mac records, and the laptops that could start.
    var recordAllIDs: [String] { fleet.recordAllIDs.filter { !laptops.records($0) } + laptops.startableRows }

    var recordAllBlockReason: String? {
        if !laptops.startableRows.isEmpty { return nil }
        let mine = fleet.recordAllIDs.filter { !laptops.records($0) }
        return mine.isEmpty && laptops.sessionID != nil ? "Nothing can start recording now." : fleet.recordBlockReason(mine)
    }

    /// ⌘. in a session whose laptop records itself: the window asks about the shown one.
    @Published var stopAsked = false

    func askToStop(in place: LabStopPlace) {
        if fleet.state.canStop { return fleet.askToStop(in: place) }
        if laptops.mayRecord, shownMachine.flatMap(laptops.laptop(row:))?.rec?.state == "on" { stopAsked = true }
    }

    func sessionFile(_ session: LabSessionSummary) -> LabSessionFile? { sessionStore.file(in: session.folderName) }

    func sessionFolder(_ session: LabSessionSummary) -> URL { sessionStore.folder(session.folderName) }

    func takeNames(_ session: LabSessionSummary) -> [String] {
        LabTakeRules.takeNames(inFolderNames: (try? FileManager.default.contentsOfDirectory(atPath: sessionStore.folder(session.folderName).path)) ?? [])
    }

    // MARK: Names (kept in the session's `session.json`; no folder or file is renamed)

    func takeTitle(_ session: LabSessionSummary, take: String) -> String {
        SessionMetadata.load(in: sessionStore.folder(session.folderName)).names?[take] ?? take
    }

    func rename(_ session: LabSessionSummary, to typed: String) {
        guard let name = LabRenameRules.cleaned(typed) else { return }
        guard sessionStore.rename(session.folderName, to: name) else { notice = "The new name could not be saved."; return }
        reloadSessions()
        if openSession?.folderName == session.folderName { openSession = sessions.first { $0.folderName == session.folderName } }
    }

    func rename(_ session: LabSessionSummary, take: String, to typed: String) {
        guard let name = LabRenameRules.cleaned(typed) else { return }
        if !sessionStore.rename(take: take, in: session.folderName, to: name) { notice = "The new name could not be saved." }
        objectWillChange.send()
    }

    // MARK: Off-screen renders only (nothing in the app calls these)

    /// A player to show on the session page instead of opening a take from disk.
    @Published var previewPlayer: LabPlayerModel?

    // MARK: Session files

    /// Sessions that match the toolbar search.
    var visibleSessions: [LabSessionSummary] {
        sessions.filter { LabSessionBrowseRules.matches(query: search, title: $0.title, testers: $0.testerLabels, notes: $0.notesText) }
    }

    func showInFinder(_ session: LabSessionSummary) {
        NSWorkspace.shared.activateFileViewerSelecting([sessionStore.folder(session.folderName)])
    }

    /// Writes every take's events as CSV, or as JSON when the name ends in ".json". nil when it was saved.
    func exportLog(_ session: LabSessionSummary, to destination: URL) -> String? {
        let folder = sessionStore.folder(session.folderName)
        let file = sessionStore.file(in: session.folderName)
        let notes = ScreenroomNotesFile.load(in: folder)
        let takes = takeNames(session).map { name in
            (take: name, events: LabEventStore.load(for: LabTakeFiles.takeURL(name: name, in: folder)), notes: LabNoteRules.notes(notes, take: name))
        }
        let names = Dictionary(uniqueKeysWithValues: (file?.devices ?? []).map { ($0.id, $0.name) })
        let rows = LabLogExport.rows(takes: takes, deviceNames: names, marks: LabNotesFile.marks(in: folder))
        let json = destination.pathExtension.lowercased() == "json"
        do {
            try (json ? LabLogExport.json(rows) : Data(LabLogExport.csv(rows).utf8)).write(to: destination, options: .atomic)
            return nil
        } catch { return "The log could not be saved: \(error.localizedDescription)" }
    }

    func export(_ session: LabSessionSummary, to destination: URL) async -> String? {
        let source = sessionStore.folder(session.folderName)
        let hidden = sessionStore.file(in: session.folderName)?.hiddenFilePatterns ?? []
        return await Task.detached { LabSessionZip.export(source, hidden: hidden, to: destination) }.value
    }

    /// To the Trash, with Undo (`undoTrash`).
    func trash(_ session: LabSessionSummary) {
        let folder = sessionStore.folder(session.folderName)
        var result: NSURL?
        do { try FileManager.default.trashItem(at: folder, resultingItemURL: &result) } catch {
            notice = "The session could not be moved to the Trash."; return
        }
        cloud.uploads.sessionTrashed(folder.path)
        trashed = LabTrashedSession(session: session, original: folder, inTrash: result as URL?)
        if openSession?.folderName == session.folderName { openSession = nil }
        reloadSessions()
    }

    func undoTrash() {
        guard let t = trashed, let from = t.inTrash else { trashed = nil; return }
        do { try FileManager.default.moveItem(at: from, to: t.original) } catch { notice = "Undo did not work. The session is still in the Trash." }
        trashed = nil
        reloadSessions()
    }

    func dismissTrashBar() { trashed = nil }

    func playerModel(session: LabSessionSummary, file: LabSessionFile, take: String) -> LabPlayerModel? {
        let player = LabPlayerModel(session: session, file: file, folder: sessionStore.folder(session.folderName), takeName: take)
        let path = sessionStore.folder(session.folderName).path
        player.viewChanged = { [weak self] in self?.cloud.uploads.hiddenChanged(path) }
        // Before its first tester is opened: screens are never looked for while a recording runs.
        player.screens.follow(recording: fleet.take.$state.map { $0 != .idle })
        return player
    }

    func reloadSessions() {
        sessions = sessionStore.list()
        loadDetails()
    }

    // MARK: What the browse grid needs from the recordings (first screens, length), read in the background

    @Published private(set) var details: [String: LabSessionDetail] = [:]
    private var loadingDetails = Set<String>()

    private func loadDetails() {
        for session in sessions where details[session.folderName] == nil && !loadingDetails.contains(session.folderName) {
            guard let file = sessionStore.file(in: session.folderName) else { continue }
            let folder = sessionStore.folder(session.folderName)
            let takes = takeNames(session)
            loadingDetails.insert(session.folderName)
            let key = session.folderName
            Task { [weak self] in
                let detail = await LabSessionDetailLoader.load(folder: folder, file: file, takes: takes)
                guard let self else { return }
                self.details[key] = detail
                self.loadingDetails.remove(key)
            }
        }
    }
}


/// What Undo needs after a session was moved to the Trash.
struct LabTrashedSession: Equatable {
    var session: LabSessionSummary
    var original: URL
    var inTrash: URL?
}
