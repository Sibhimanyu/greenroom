//
//  LabModel.swift
//
//  What the window shows: which screen, the devices (through the hub), the sessions found on
//  disk, and the session open in the control room. M2's control room and LabRecorder hang off
//  `openSession` and `hub`; M1 only lists, creates and opens.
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
    /// The session whose control room is showing (M1: an empty state).
    @Published var openSession: LabSessionSummary?
    @Published var notice: String?

    let hub: LabDeviceHub
    private let sessionStore: LabSessionStore

    init(hub: LabDeviceHub? = nil, sessionStore: LabSessionStore = LabSessionStore()) {
        self.hub = hub ?? LabDeviceHub()
        self.sessionStore = sessionStore
        reloadSessions()
    }

    func reloadSessions() { sessions = sessionStore.list() }

    /// Creates the folder, refreshes the list and opens the new session's control room.
    func createSession(_ draft: LabSessionDraft) -> String? {
        switch sessionStore.create(draft, devices: hub.paired) {
        case .success(let summary):
            reloadSessions()
            screen = .sessions
            openSession = summary
            return nil
        case .failure(.blocked(let why)): return why
        case .failure(.disk): return "Could not save the session folder in Documents/\(LabIdentity.folderName)."
        }
    }
}
