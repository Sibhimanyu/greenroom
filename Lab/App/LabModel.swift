//
//  LabModel.swift
//
//  What the window shows: which screen, the devices (through the hub), the sessions found on
//  disk, the session open (its page, the control room or the player). M2: `openControlRoom` builds the
//  `LabControlRoomModel` (tiles, take lifecycle, LabRecorder); a launch-time pass finishes any take a crash left.
//
import Foundation
import SwiftUI

enum LabScreen: String, CaseIterable, Identifiable {
    case devices, sessions
    var id: String { rawValue }
    var title: String { self == .devices ? "Devices" : "Sessions" }
    var symbol: String { self == .devices ? "display.2" : "rectangle.stack" }
}

@MainActor
final class LabModel: ObservableObject {
    @Published var screen: LabScreen = .sessions
    @Published private(set) var sessions: [LabSessionSummary] = []
    /// The session being looked at: its page, or (with `controlRoom`) its control room.
    @Published var openSession: LabSessionSummary?
    /// The live control room of `openSession`, nil while only its page shows.
    @Published private(set) var controlRoom: LabControlRoomModel?
    @Published var notice: String?

    let hub: LabDeviceHub
    private let sessionStore: LabSessionStore

    init(hub: LabDeviceHub? = nil, sessionStore: LabSessionStore = LabSessionStore()) {
        self.hub = hub ?? LabDeviceHub()
        self.sessionStore = sessionStore
        reloadSessions()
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
        guard let file = sessionFile(session) else { notice = "That session's setup file could not be read."; return }
        openSession = session
        controlRoom = LabControlRoomModel(session: session, file: file, folder: sessionStore.folder(session.folderName), hub: hub)
    }

    func closeControlRoom() {
        controlRoom?.close()
        controlRoom = nil
    }

    func playerModel(session: LabSessionSummary, file: LabSessionFile, take: String) -> LabPlayerModel? {
        LabPlayerModel(session: session, file: file, folder: sessionStore.folder(session.folderName), takeName: take)
    }

    func reloadSessions() { sessions = sessionStore.list() }

    /// Creates the folder, refreshes the list and opens the new session's control room.
    func createSession(_ draft: LabSessionDraft) -> String? {
        switch sessionStore.create(draft, devices: hub.paired) {
        case .success(let summary):
            reloadSessions()
            screen = .sessions
            openSession = summary
            openControlRoom(summary)
            return nil
        case .failure(.blocked(let why)): return why
        case .failure(.disk): return "Could not save the session folder in Documents/\(LabIdentity.folderName)."
        }
    }
}
