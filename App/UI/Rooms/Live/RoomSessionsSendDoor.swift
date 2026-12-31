//
//  RoomSessionsSendDoor.swift
//  Greenroom Rooms
//
//  The sharing `RoomSender` needs, and nothing more of it: `ShareController` in the app, a stand-in in the tests.
//

import Foundation

enum RoomSendConnection: Equatable { case unknown, notSetUp, notConnected, connecting, connected }

/// The sharing this needs, by session folder path.
@MainActor protocol RoomSendBackend: AnyObject {
    var signedIn: Bool { get }
    /// Whose sharing this is, nil when signed out or not yet checked.
    var account: String? { get }
    var connection: RoomSendConnection { get }
    func refreshConnection()
    /// Asks the service now and waits for the answer. The words for why, when it still cannot be told and the
    /// reason is not the internet.
    func lookAgain() async -> String?
    func connect()
    func record(for folder: String) -> ShareRecord?
    /// 0...1 while this folder is being copied.
    func uploading(_ folder: String) -> Double?
    func problem(_ folder: String) -> String?
    func share(folder: URL, title: String, length: Double?, emails: [String])
    func remove(_ email: String, folder: String)
    func turnOff(folder: String)
    func link(sessionID: String) -> String?
    /// A video of its own has to be made before this goes anywhere.
    func isEdited(_ file: URL) -> Bool
    /// The person changed it in the editor. A video made only to draw its reactions is not their edit.
    func hasOwnEdit(_ file: URL) -> Bool
    /// The recording as it is edited now, as a file of its own (the recording itself when nothing is changed).
    func writeEdit(of file: URL, to destination: URL) async throws
    /// The same, saying how far it has got, from 0 to 1.
    func writeEdit(of file: URL, to destination: URL, progress: @escaping @Sendable (Double) -> Void) async throws
    /// Returns once no copy of this folder is going or waiting.
    func whenIdle(_ folder: String) async
    /// Sends what changed in a folder that is already in the cloud. False when that could not be started.
    func update(folder: String) async -> Bool
    /// The link plays the folder's edited video, whatever else has been sent for it.
    func playEdit(folder: String) async
    /// "Anyone with the link" is switched on (`rooms.anyoneLink`).
    var anyoneOffered: Bool { get }
    /// The address anyone can watch this session's video at.
    func anyoneOn(sessionID: String) async throws -> String
    func anyoneOff(sessionID: String) async throws
    /// Who was added to this folder's share: the addresses this Mac knows, and the count the web library gives,
    /// nil when there is a cloud copy and that list has not been read.
    func watchers(folder: String) -> (emails: Set<String>, web: Int?)
    /// Returns once nobody added can watch any more; throws, having changed nothing it need not, when that failed.
    func stopSharing(folder: String) async throws
    /// The recording that is alone in this folder has a new name: the web library and the share take it.
    func rename(folder: URL, to name: String)
    /// Brings the name inside the cloud copy up to date, only when no video would be sent for it.
    func refreshDetails(folder: URL)
    /// The recording is still being recorded or saved.
    func isBeingWritten(_ file: URL) -> Bool
    /// Whether the service has a link open for this session. Nil: it could not be asked.
    func anyoneState(sessionID: String) async -> Bool?
    /// A session folder was moved or renamed: the share record of `session` follows it, when the old folder is
    /// really gone. True when a record was moved.
    func adopt(session: String, folder: String) -> Bool
    /// Who helped in the room of this session. Empty when it could not be asked.
    func team(sessionID: String) async -> [RoomSend.Teammate]
    /// What the service knows was deleted of this folder's copies.
    func gone(folder: String) -> RoomGone
    /// Lets go of the deleted copy, so the next `update` sends everything afresh, to the same people. False when
    /// that cannot be done now.
    func startNewCopy(folder: String, title: String, length: Double?) async -> Bool
    /// Nil unless this folder is a download of somebody\u{2019}s recording that you can edit.
    func sendBack(folder: String) -> RoomSendBack?
    /// Hands your edited video over to go to that recording. False when it may not go now.
    func sendBack(folder: String, take: URL, video: URL, length: Double?) async -> Bool
}

extension RoomSendBackend {
    func gone(folder: String) -> RoomGone { .init() }
    func startNewCopy(folder: String, title: String, length: Double?) async -> Bool { false }
}

extension RoomSendBackend {
    func hasOwnEdit(_ file: URL) -> Bool { isEdited(file) }
    func lookAgain() async -> String? { nil }
    func refreshDetails(folder: URL) {}
    func isBeingWritten(_ file: URL) -> Bool { false }
    func anyoneState(sessionID: String) async -> Bool? { nil }
    func adopt(session: String, folder: String) -> Bool { false }
    func sendBack(folder: String) -> RoomSendBack? { nil }
    func sendBack(folder: String, take: URL, video: URL, length: Double?) async -> Bool { false }
    func team(sessionID: String) async -> [RoomSend.Teammate] { [] }
}

extension RoomSendBackend {
    func writeEdit(of file: URL, to destination: URL, progress: @escaping @Sendable (Double) -> Void) async throws {
        try await writeEdit(of: file, to: destination)
    }
}
