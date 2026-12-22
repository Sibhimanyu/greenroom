//
//  LabModel.swift
//
//  What the window shows: which screen, the devices (through the hub), the sessions found on
//  disk, the session open (its page, the control room or the player). M2: `openControlRoom` builds the
//  `LabControlRoomModel` (tiles, take lifecycle, LabRecorder); a launch-time pass finishes any take a crash left.
//
import Foundation
import AppKit
import Combine
import SwiftUI

/// The sidebar's three rows: the control room while a session runs, past sessions, and the lab laptops.
enum LabScreen: String, CaseIterable, Identifiable {
    case live, sessions, devices
    var id: String { rawValue }
    var title: String {
        switch self { case .live: return "Live"; case .sessions: return "Sessions"; case .devices: return "Devices" }
    }
    var symbol: String {
        switch self { case .live: return "dot.radiowaves.left.and.right"; case .sessions: return "rectangle.stack"; case .devices: return "display.2" }
    }
}

@MainActor
final class LabModel: ObservableObject {
    @Published var screen: LabScreen
    /// The sheets: New Session, and the three-step setup guide (also from Help).
    @Published var showingNewSession = false
    @Published var showingGuide = false
    /// The Sessions toolbar search.
    @Published var search = ""
    /// A session just moved to the Trash, with what Undo needs.
    @Published private(set) var trashed: LabTrashedSession?
    @Published private(set) var sessions: [LabSessionSummary] = []
    /// The session being looked at: its page, or (with `controlRoom`) its control room.
    @Published var openSession: LabSessionSummary?
    /// The live control room of `openSession`, nil while only its page shows.
    @Published private(set) var controlRoom: LabControlRoomModel?
    @Published var notice: String?

    let hub: LabDeviceHub
    private let sessionStore: LabSessionStore

    private var bag = Set<AnyCancellable>()

    init(hub: LabDeviceHub? = nil, sessionStore: LabSessionStore = LabSessionStore()) {
        let hub = hub ?? LabDeviceHub()
        self.hub = hub
        self.sessionStore = sessionStore
        // A first run with nobody paired opens Devices with the setup guide; otherwise Sessions.
        self.screen = hub.paired.isEmpty ? .devices : .sessions
        reloadSessions()
        // The sidebar's badge and the toolbar follow the hub and the open room.
        hub.objectWillChange.sink { [weak self] _ in DispatchQueue.main.async { self?.objectWillChange.send() } }.store(in: &bag)
        // A take the app never got to end (a crash, a power cut) is finished at launch (R26).
        let root = sessionStore.root
        Task { [weak self] in
            let recovered = await LabCrashRecovery.run(root: root)
            guard !recovered.isEmpty, let self else { return }
            self.notice = recovered.count == 1 ? "A take that was cut short was recovered." : "\(recovered.count) takes that were cut short were recovered."
            self.reloadSessions()
        }
    }

    func sessionFile(_ session: LabSessionSummary) -> LabSessionFile? { sessionStore.file(in: session.folderName) }

    func takeNames(_ session: LabSessionSummary) -> [String] {
        LabTakeRules.takeNames(inFolderNames: (try? FileManager.default.contentsOfDirectory(atPath: sessionStore.folder(session.folderName).path)) ?? [])
    }

    func openControlRoom(_ session: LabSessionSummary) {
        if controlRoom?.session?.folderName == session.folderName { openSession = session; screen = .live; return }
        if let why = openControlRoomBlockReason(session) { notice = why; return }
        guard let file = sessionFile(session) else { notice = "That session's setup file could not be read."; return }
        // The old room lets go of its devices BEFORE the new one takes them: both use the same agents.
        closeControlRoom()
        openSession = session
        adopt(LabControlRoomModel(session: session, file: file, folder: sessionStore.folder(session.folderName), hub: hub, store: sessionStore))
    }

    /// A click on a paired, online device in Devices: it goes live at once, nothing recorded. Returns why it cannot.
    @discardableResult
    func openLive(deviceID: String) -> String? {
        guard let device = hub.paired.first(where: { $0.id == deviceID }) else { return "That device is no longer paired." }
        if let why = LabLiveRules.openBlockReason(name: device.name, link: LabDeviceRules.link(for: hub.statuses[deviceID]),
                                                  alreadyLive: controlRoom?.tiles.contains { $0.id == deviceID } == true,
                                                  liveCount: controlRoom?.tiles.count ?? 0, updating: hub.isUpdating(deviceID)) {
            return why
        }
        if let room = controlRoom {
            room.add(device)
            screen = .live
        } else {
            let room = LabControlRoomModel(live: hub, store: sessionStore)
            room.add(device)
            openSession = nil
            adopt(room)
        }
        return nil
    }

    private func adopt(_ room: LabControlRoomModel) {
        controlRoom = room
        screen = .live
        roomBag.removeAll()
        // The devices in the room are not offered an update.
        room.$tiles.sink { [weak self] tiles in self?.hub.sessionDevices = Set(tiles.map(\.id)) }.store(in: &roomBag)
        // The Session menu and the sidebar's red dot follow the room, republished only when they change.
        room.$commandContext.removeDuplicates().sink { [weak self] _ in self?.objectWillChange.send() }.store(in: &roomBag)
        room.$state.removeDuplicates().sink { [weak self] _ in self?.objectWillChange.send() }.store(in: &roomBag)
        // Record in a live room makes the session.
        room.$session.dropFirst().compactMap { $0 }.sink { [weak self] summary in
            DispatchQueue.main.async { self?.reloadSessions(); self?.openSession = summary }
        }.store(in: &roomBag)
        room.open()
    }

    private var roomBag = Set<AnyCancellable>()

    // MARK: Off-screen renders only (nothing in the app calls these)

    /// A player to show on the session page instead of opening a take from disk.
    @Published var previewPlayer: LabPlayerModel?

    func adoptPreviewRoom(_ room: LabControlRoomModel) {
        openSession = room.session; controlRoom = room; screen = .live   // never opened: a preview room has no links
        room.$commandContext.removeDuplicates().sink { [weak self] _ in self?.objectWillChange.send() }.store(in: &roomBag)
    }

    func closeControlRoom() {
        controlRoom?.close()
        controlRoom = nil
        hub.sessionDevices = []
        roomBag.removeAll()
    }

    /// The tile's close button: the device is returned. The last one closes the room.
    func closeLive(_ tile: LabTile) {
        guard let room = controlRoom else { return }
        room.remove(tile)
        if room.tiles.isEmpty { endSession() }
    }

    /// End Session (only while no take runs): closes the room and shows the session's page, or Devices when
    /// nothing was recorded.
    func endSession() {
        guard let room = controlRoom, room.state == .idle else { return }
        let session = room.session
        closeControlRoom()
        guard let session else { screen = .devices; return }
        reloadSessions()
        openSession = sessions.first { $0.folderName == session.folderName } ?? session
        screen = .sessions
    }

    /// The sidebar's red dot: a take is recording.
    var isRecording: Bool { controlRoom?.state == .recording }

    /// Why New Session cannot open now, nil when it can.
    var newSessionBlockReason: String? {
        controlRoom.flatMap { $0.state.isRunning ? LabShortcutRules.reason(.newSession, $0.commandContext) : nil }
    }

    /// Why a session's control room cannot be opened now (another one has a take running), nil when it can.
    func openControlRoomBlockReason(_ session: LabSessionSummary) -> String? {
        guard let room = controlRoom, room.session?.folderName != session.folderName, room.state.isRunning else { return nil }
        return "Stop the take in the other session first."
    }

    /// New Session: asks to close a room that is open and idle.
    func beginNewSession() {
        guard newSessionBlockReason == nil else { return }
        showingNewSession = true
    }

    // MARK: Session files

    /// Sessions that match the toolbar search.
    var visibleSessions: [LabSessionSummary] {
        sessions.filter { LabSessionBrowseRules.matches(query: search, title: $0.title, testers: $0.testerLabels, notes: $0.notesText) }
    }

    func showInFinder(_ session: LabSessionSummary) {
        NSWorkspace.shared.activateFileViewerSelecting([sessionStore.folder(session.folderName)])
    }

    /// Zips the session folder to `destination` (`ditto`, which keeps the folder as the zip's top level).
    func export(_ session: LabSessionSummary, to destination: URL) async -> String? {
        let source = sessionStore.folder(session.folderName)
        return await Task.detached {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
            p.arguments = ["-c", "-k", "--keepParent", source.path, destination.path]
            let err = Pipe(); p.standardError = err
            do { try p.run() } catch { return "The session could not be exported: \(error.localizedDescription)" }
            p.waitUntilExit()
            return p.terminationStatus == 0 ? nil : "The session could not be exported."
        }.value
    }

    /// To the Trash, with Undo (`undoTrash`).
    func trash(_ session: LabSessionSummary) {
        let folder = sessionStore.folder(session.folderName)
        var result: NSURL?
        do { try FileManager.default.trashItem(at: folder, resultingItemURL: &result) } catch {
            notice = "The session could not be moved to the Trash."; return
        }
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
        LabPlayerModel(session: session, file: file, folder: sessionStore.folder(session.folderName), takeName: take)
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

    /// Creates the folder, refreshes the list and opens the new session's control room.
    func createSession(_ draft: LabSessionDraft) -> String? {
        switch sessionStore.create(draft, devices: hub.paired) {
        case .success(let summary):
            reloadSessions()
            // A room that is open and idle gives way to the new one.
            closeControlRoom()
            openControlRoom(summary)
            return nil
        case .failure(.blocked(let why)): return why
        case .failure(.disk): return "Could not save the session folder in Documents/\(LabIdentity.folderName)."
        }
    }
}


/// What Undo needs after a session was moved to the Trash.
struct LabTrashedSession: Equatable {
    var session: LabSessionSummary
    var original: URL
    var inTrash: URL?
}
