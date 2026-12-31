//
//  RoomStore.swift
//  Greenroom Rooms
//
//  What the screens read. SampleRoomStore serves the mockups' data; the live store (step 3) reads the engine.
//

import Combine
import Foundation

@MainActor protocol RoomStore: ObservableObject {
    var rooms: [SavedRoom] { get }
    var current: RoomModel? { get }
    var actions: RoomActions { get }
    func open(_ id: SavedRoom.ID)
    func close()

    var page: RoomsPage { get }
    var list: RoomsList { get }
    /// The current room's recordings, newest first.
    var roomRecordings: [RoomRecording] { get }
    /// Every recording, newest first.
    var recordings: [RoomRecording] { get }
    /// The list has been read; false only while the first read is under way.
    var recordingsAreRead: Bool { get }
    /// Drives with recordings on them that are not connected, by name.
    var recordingsAway: [String] { get }
    /// The recording on the Watch page.
    var watch: RoomWatch? { get }
    /// The Send card, over whichever page is up.
    var send: RoomSend? { get }
    /// Set while a delete is being asked about, over whichever page is up.
    var deleteQuestion: RoomDeleteQuestion? { get }
    /// The layout editor, while it is up.
    var layoutDoor: RoomLayoutDoor { get }
    /// The "Past questions" panel, over whichever page is up.
    var pastQuestions: RoomPastPage? { get }
}

extension RoomStore {
    var pastQuestions: RoomPastPage? { nil }
    var recordingsAreRead: Bool { true }
    var recordingsAway: [String] { [] }
}
